--- Sound-Bibliothek: Sounds aus dem sounds/-Ordner im Repo, aus GitHub-Releases (für große Dateien bis 2 GB),
-- lokale Dateien und eigene URLs.
local library = {}

library.FOLDER = "sounds"
library.LOCAL_PATTERNS = { "/sounds/*.wav", "/waiste/sounds/*.wav", "/disk*/*.wav", "/disk*/sounds/*.wav" }

--- URL-kodiert einen Pfad (Leerzeichen -> %20 usw., "/" bleibt).
function library.encodePath(path)
    return (path:gsub("[^%w%-%._~/]", function(c) return ("%%%02X"):format(c:byte()) end))
end

local function stripExt(name)
    return (name:gsub("%.[wW][aA][vV]$", ""))
end

local function isWav(name)
    return name:lower():sub(-4) == ".wav"
end

local function get(url, headers)
    if not http then return nil, "HTTP deaktiviert" end
    local h, err, eh = http.get { url = url, headers = headers }
    if not h then
        if eh then eh.close() end
        return nil, err
    end
    local body = h.readAll()
    h.close()
    return body
end

--- Sounds im Repo über die GitHub-API (aktuell, aber max. 60 Anfragen/Stunde pro Server-IP).
local function fromApi(repo, branch)
    local body, err = get(("https://api.github.com/repos/%s/contents/%s?ref=%s"):format(repo, library.FOLDER, branch),
        { Accept = "application/vnd.github+json" })
    if not body then return nil, err end
    local ok, list = pcall(textutils.unserializeJSON, body)
    if not ok or type(list) ~= "table" then return nil, "Antwort der GitHub-API unlesbar" end
    local tracks = {}
    for _, item in ipairs(list) do
        if item.type == "file" and isWav(item.name) then
            tracks[#tracks + 1] = {
                name = stripExt(item.name), file = item.name, size = item.size, source = "repo",
                url = ("https://raw.githubusercontent.com/%s/%s/%s"):format(repo, branch, library.encodePath(item.path)),
            }
        end
    end
    return tracks
end

--- WAV-Dateien, die an GitHub-Releases hängen. Für große Dateien: im Repo sind max. 100 MB erlaubt
-- (im Browser 25 MB), an einem Release bis 2 GB. Gestreamt wird in Stücken (Range), CC folgt der
-- Weiterleitung von github.com zum Download-Server und schickt den Range-Header mit.
local function fromReleases(repo)
    local body, err = get(("https://api.github.com/repos/%s/releases?per_page=20"):format(repo),
        { Accept = "application/vnd.github+json" })
    if not body then return nil, err end
    local ok, list = pcall(textutils.unserializeJSON, body)
    if not ok or type(list) ~= "table" then return nil, "Releases unlesbar" end
    local tracks, seen = {}, {}
    for _, rel in ipairs(list) do
        if type(rel) == "table" and not rel.draft and type(rel.assets) == "table" then
            for _, a in ipairs(rel.assets) do
                if type(a) == "table" and type(a.name) == "string" and isWav(a.name)
                    and type(a.browser_download_url) == "string" and not seen[a.name] then
                    seen[a.name] = true
                    tracks[#tracks + 1] = {
                        name = stripExt(a.name):gsub("[._]", " "), file = a.name, size = a.size, source = "release",
                        url = a.browser_download_url,
                    }
                end
            end
        end
    end
    return tracks
end

--- sounds/index.json (wird von der GitHub Action erzeugt): Dauer, Kanäle, Probleme.
local function fromIndex(repo, branch)
    local body, err = get(("https://raw.githubusercontent.com/%s/%s/%s/index.json"):format(repo, branch, library.FOLDER))
    if not body then return nil, err end
    local ok, data = pcall(textutils.unserializeJSON, body)
    if not ok or type(data) ~= "table" or type(data.sounds) ~= "table" then return nil, "index.json unlesbar" end
    local tracks = {}
    for _, s in ipairs(data.sounds) do
        tracks[#tracks + 1] = {
            name = s.name or stripExt(s.file), file = s.file, size = s.size, source = "repo",
            duration = s.duration, channels = s.channels, problem = s.problem,
            url = ("https://raw.githubusercontent.com/%s/%s/%s/%s"):format(repo, branch, library.FOLDER, library.encodePath(s.file)),
        }
    end
    return tracks
end

local function fromDisk()
    local tracks, seen = {}, {}
    for _, pattern in ipairs(library.LOCAL_PATTERNS) do
        for _, path in ipairs(fs.find(pattern)) do
            path = "/" .. path
            if not seen[path] and not fs.isDir(path) then
                seen[path] = true
                tracks[#tracks + 1] = {
                    name = stripExt(fs.getName(path)), path = path, size = fs.getSize(path), source = "local",
                }
            end
        end
    end
    return tracks
end

--- Lädt alle Sounds.
-- @param repo "Owner/Repo"
-- @param branch Branch
-- @param custom Liste { name, url } aus den Einstellungen
-- @return Liste von Tracks, Statusmeldung
function library.load(repo, branch, custom)
    local tracks = {}
    local notes = {}

    local repoTracks, apiErr = fromApi(repo, branch)
    local index = fromIndex(repo, branch)
    if not repoTracks then
        repoTracks = index
        if repoTracks then
            notes[#notes + 1] = "GitHub-API nicht erreichbar, nutze index.json"
        else
            notes[#notes + 1] = "Repo-Sounds nicht ladbar: " .. tostring(apiErr)
        end
    elseif index then
        local meta = {}
        for _, t in ipairs(index) do meta[t.file] = t end
        for _, t in ipairs(repoTracks) do
            local m = meta[t.file]
            if m and m.size == t.size then
                t.duration, t.channels, t.problem = m.duration, m.channels, m.problem
            end
        end
    end
    repoTracks = repoTracks or {}
    table.sort(repoTracks, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, t in ipairs(repoTracks) do tracks[#tracks + 1] = t end

    local released, relErr = fromReleases(repo)
    if released then
        table.sort(released, function(a, b) return a.name:lower() < b.name:lower() end)
        for _, t in ipairs(released) do tracks[#tracks + 1] = t end
    elseif repoTracks[1] == nil then
        notes[#notes + 1] = "Releases nicht ladbar: " .. tostring(relErr)
    end

    local disk = fromDisk()
    table.sort(disk, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, t in ipairs(disk) do tracks[#tracks + 1] = t end

    for i, c in ipairs(custom or {}) do
        tracks[#tracks + 1] = { name = c.name, url = c.url, source = "url", customIndex = i }
    end

    local status = ("%d Sounds"):format(#tracks)
    if #notes > 0 then status = status .. " - " .. table.concat(notes, "; ") end
    return tracks, status
end

--- Eindeutiger Schlüssel eines Tracks.
function library.key(t)
    return t.url or t.path or t.name
end

--- Kopie eines Tracks, die man speichern kann (für die Warteschlange).
function library.persist(t)
    return { name = t.name, url = t.url, path = t.path, source = t.source, size = t.size, duration = t.duration }
end

return library
