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

library.CACHE = "/waiste/data/library_cache.json"

--- GET-Anfrage. Bei Fehlern: nil, Meldung, Minuten bis das GitHub-API-Limit wieder frei ist (falls erreicht).
local function get(url, headers)
    if not http then return nil, "HTTP deaktiviert" end
    local h, err, eh = http.get { url = url, headers = headers }
    if not h then
        local limitMin
        if eh then
            local code = eh.getResponseCode and eh.getResponseCode()
            local hd = {}
            for k, v in pairs(eh.getResponseHeaders and eh.getResponseHeaders() or {}) do hd[k:lower()] = v end
            if (code == 403 or code == 429) and hd["x-ratelimit-remaining"] == "0" then
                local reset = tonumber(hd["x-ratelimit-reset"])
                local nowS = os.epoch and os.epoch("utc") / 1000 or 0
                limitMin = reset and math.max(1, math.ceil((reset - nowS) / 60)) or 60
                err = "GitHub-API-Limit erreicht"
            end
            eh.close()
        end
        return nil, err, limitMin
    end
    local body = h.readAll()
    h.close()
    return body
end

--- Sounds im Repo über die GitHub-API (aktuell, aber max. 60 Anfragen/Stunde pro Server-IP).
local function fromApi(repo, branch)
    local body, err, limit = get(("https://api.github.com/repos/%s/contents/%s?ref=%s"):format(repo, library.FOLDER, branch),
        { Accept = "application/vnd.github+json" })
    if not body then return nil, err, limit end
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
    local body, err, limit = get(("https://api.github.com/repos/%s/releases?per_page=20"):format(repo),
        { Accept = "application/vnd.github+json" })
    if not body then return nil, err, limit end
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
        if type(s) == "table" and type(s.file) == "string" then
            tracks[#tracks + 1] = {
                name = s.name or stripExt(s.file), file = s.file, size = s.size,
                source = s.url and "release" or "repo",
                duration = s.duration, channels = s.channels, problem = s.problem,
                url = s.url or ("https://raw.githubusercontent.com/%s/%s/%s/%s"):format(repo, branch, library.FOLDER, library.encodePath(s.file)),
            }
        end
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

local function readCache()
    if not fs.exists(library.CACHE) then return nil end
    local h = fs.open(library.CACHE, "r")
    if not h then return nil end
    local ok, data = pcall(textutils.unserializeJSON, h.readAll())
    h.close()
    if ok and type(data) == "table" and type(data.tracks) == "table" then return data end
    return nil
end

local function writeCache(repo, branch, tracks)
    local list = {}
    for _, t in ipairs(tracks) do
        list[#list + 1] = { name = t.name, file = t.file, size = t.size, source = t.source, url = t.url,
            duration = t.duration, channels = t.channels, problem = t.problem }
    end
    if not fs.exists("/waiste/data") then fs.makeDir("/waiste/data") end
    local h = fs.open(library.CACHE, "w")
    if h then
        h.write(textutils.serializeJSON({ repo = repo, branch = branch, tracks = list }))
        h.close()
    end
end

--- Lädt alle Sounds.
-- Grundlage ist sounds/index.json (über raw.githubusercontent.com, ohne Limit), die eine GitHub Action
-- pflegt – auch für die Dateien an Releases. Die GitHub-API (60 Anfragen/Stunde pro Server-IP, die
-- sich oft viele Server teilen) wird nur mit `opts.api` gefragt (Knopf "Neu"), um ganz frische Uploads
-- zu finden. Was die API zuletzt geliefert hat, wird lokal gespeichert.
-- @param repo "Owner/Repo"
-- @param branch Branch
-- @param custom Liste { name, url } aus den Einstellungen
-- @param opts { api = true } um auch die GitHub-API zu fragen
-- @return Liste von Tracks, Statusmeldung
function library.load(repo, branch, custom, opts)
    opts = opts or {}
    local tracks = {}
    local notes = {}

    -- Alles, was wir über Repo und Releases wissen, nach Datei zusammenführen
    local byKey, order = {}, {}
    local function add(t, override)
        local k = (t.source == "release" and "r:" or "s:") .. (t.file or t.name)
        local old = byKey[k]
        if not old then
            byKey[k] = t
            order[#order + 1] = k
        else
            for field, v in pairs(t) do
                if override or old[field] == nil then old[field] = v end
            end
            -- Metadaten aus index.json gelten nur, wenn die Größe noch passt
            if override and old.size ~= t.size then old.duration, old.channels, old.problem = nil, nil, nil end
        end
    end

    local index, indexErr = fromIndex(repo, branch)
    for _, t in ipairs(index or {}) do add(t) end

    local cache = readCache()
    if cache and cache.repo == repo and cache.branch == branch then
        for _, t in ipairs(cache.tracks) do add(t) end
    end

    -- Die API nur auf Wunsch ("Neu") fragen - oder wenn es weder index.json noch Cache gibt
    if opts.api or (not index and #order == 0) then
        local api, apiErr, limit = fromApi(repo, branch)
        local rel, relErr, limit2 = nil, nil, nil
        if api then rel, relErr, limit2 = fromReleases(repo) end
        limit = limit or limit2
        if api then
            for _, t in ipairs(api) do add(t, true) end
            for _, t in ipairs(rel or {}) do add(t, true) end
            if rel then
                -- Nur was die API wirklich gemeldet hat, ist aktuell: Gelöschtes fällt aus der Liste
                local fresh = {}
                for _, t in ipairs(api) do fresh["s:" .. t.file] = true end
                for _, t in ipairs(rel) do fresh["r:" .. t.file] = true end
                local kept = {}
                for _, k in ipairs(order) do
                    if fresh[k] then kept[#kept + 1] = k else byKey[k] = nil end
                end
                order = kept
                local list = {}
                for _, k in ipairs(order) do list[#list + 1] = byKey[k] end
                writeCache(repo, branch, list)
            end
        end
        if limit then
            notes[#notes + 1] = ("GitHub-Limit: neue Uploads erst in ~%d Min"):format(limit)
        elseif not api or not rel then
            notes[#notes + 1] = "GitHub-API: " .. tostring(apiErr or relErr)
        end
    end
    if not index and #order == 0 then
        notes[#notes + 1] = "Repo-Sounds nicht ladbar: " .. tostring(indexErr)
    end

    local repoTracks, released = {}, {}
    for _, k in ipairs(order) do
        local t = byKey[k]
        if t.source == "release" then released[#released + 1] = t else repoTracks[#repoTracks + 1] = t end
    end
    local function byName(a, b) return a.name:lower() < b.name:lower() end
    table.sort(repoTracks, byName)
    table.sort(released, byName)
    for _, t in ipairs(repoTracks) do tracks[#tracks + 1] = t end
    for _, t in ipairs(released) do tracks[#tracks + 1] = t end

    local disk = fromDisk()
    table.sort(disk, byName)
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
