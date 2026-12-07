--- Waiste Updater: installiert und aktualisiert Waiste und seine Apps direkt aus dem GitHub-Repo.
--
-- Wird sowohl vom Installer (install.lua) als auch von den Apps benutzt. Braucht keine anderen
-- Module, damit der Installer es direkt laden kann.
--
-- Ablauf:
--   1. Neuesten Commit des Branches holen (Git-Schnittstelle, sonst GitHub-API). So umgehen wir den
--      Cache von raw.githubusercontent.com. Klappt beides nicht, wird der Branchname benutzt.
--   2. manifest.json laden: Welche Apps gibt es, welche Version, welche Dateien.
--   3. Alle Dateien in den Speicher laden und erst dann schreiben (kein halbes Update).

local updater = {}

updater.ROOT = "/waiste"
updater.STATE_FILE = "/waiste/data/installed.json"
updater.DEFAULT_REPO = "TheROcraft/Waiste"
updater.DEFAULT_BRANCH = "main"
updater.STARTUP_MARKER = "-- waiste-autostart"

local function log(opts, msg)
    if opts and opts.log then opts.log(msg) end
end

local function readJSON(path)
    if not fs.exists(path) then return nil end
    local h = fs.open(path, "r")
    if not h then return nil end
    local text = h.readAll()
    h.close()
    local ok, data = pcall(textutils.unserializeJSON, text)
    if ok and type(data) == "table" then return data end
    return nil
end

local function writeFile(path, content, binary)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
    local h, err = fs.open(path, binary and "wb" or "w")
    if not h then error("Kann " .. path .. " nicht schreiben: " .. tostring(err), 0) end
    h.write(content)
    h.close()
end

--- Liest den gespeicherten Installationszustand (welche Apps, welche Versionen, welches Repo).
function updater.loadState()
    local state = readJSON(updater.STATE_FILE) or {}
    state.repo = state.repo or updater.DEFAULT_REPO
    state.branch = state.branch or updater.DEFAULT_BRANCH
    state.apps = state.apps or {}
    return state
end

function updater.saveState(state)
    writeFile(updater.STATE_FILE, textutils.serializeJSON(state))
end

--- HTTP GET, gibt den Inhalt zurück oder nil + Fehlermeldung.
function updater.get(url, headers, binary)
    if not http then return nil, "HTTP ist auf diesem Server deaktiviert" end
    local h, err, errHandle = http.get { url = url, headers = headers, binary = binary }
    if not h then
        local code = errHandle and errHandle.getResponseCode and errHandle.getResponseCode()
        if errHandle then errHandle.close() end
        return nil, (err or "Fehler") .. (code and (" (" .. code .. ")") or ""), code
    end
    local body = h.readAll()
    h.close()
    return body or ""
end

function updater.rawUrl(repo, ref, path)
    return ("https://raw.githubusercontent.com/%s/%s/%s"):format(repo, ref, path)
end

--- Neuester Commit-Hash des Branches, oder der Branchname, wenn nichts klappt.
-- Zuerst über die Git-Schnittstelle (dieselbe wie bei "git clone"): Die hat kein Anfrage-Limit.
-- Die GitHub-API erlaubt nur 60 Anfragen pro Stunde pro IP - auf einem Minecraft-Server teilen sich
-- alle Computer eine IP. Mit dem Branchnamen liefert raw.githubusercontent.com bis zu 5 Minuten alte
-- Dateien, deshalb ist der Hash wichtig.
function updater.latestRef(repo, branch)
    local body = updater.get(("https://github.com/%s.git/info/refs?service=git-upload-pack"):format(repo), nil, true)
    if body then
        local want = "refs/heads/" .. branch
        for sha, ref in body:gmatch("(%x+) (refs/[^%s%c]+)") do
            if ref == want and #sha >= 40 then return sha:sub(-40) end
        end
    end
    body = updater.get(
        ("https://api.github.com/repos/%s/commits/%s"):format(repo, branch),
        { Accept = "application/vnd.github.sha" }
    )
    if body then
        local sha = body:match("^%s*(%x+)%s*$")
        if sha and #sha >= 40 then return sha end
    end
    return branch
end

--- Lädt das Manifest. Gibt manifest, ref zurück.
function updater.fetchManifest(state)
    state = state or updater.loadState()
    local ref = updater.latestRef(state.repo, state.branch)
    local body, err = updater.get(updater.rawUrl(state.repo, ref, "manifest.json"))
    if not body then return nil, "Manifest nicht ladbar: " .. tostring(err) end
    local ok, manifest = pcall(textutils.unserializeJSON, body)
    if not ok or type(manifest) ~= "table" or type(manifest.apps) ~= "table" then
        return nil, "Manifest ist ungültig"
    end
    return manifest, ref
end

--- Vergleicht installierte mit verfügbaren Versionen.
-- @return {core = {installed, latest, update}, apps = {id = {...}}, any = bool}, manifest, ref
function updater.check(state)
    state = state or updater.loadState()
    local manifest, ref = updater.fetchManifest(state)
    if not manifest then return nil, ref end
    local result = { apps = {}, any = false }
    local core = manifest.core or {}
    result.core = { installed = state.core, latest = core.version }
    result.core.update = state.core ~= core.version
    if result.core.update then result.any = true end
    for id, app in pairs(manifest.apps) do
        local installed = state.apps[id] and state.apps[id].version
        local entry = {
            id = id, name = app.name or id, description = app.description,
            installed = installed, latest = app.version,
        }
        entry.update = installed ~= nil and installed ~= app.version
        if entry.update then result.any = true end
        result.apps[id] = entry
    end
    return result, manifest, ref
end

local function fileList(component)
    local files = {}
    for _, f in ipairs(component.files or {}) do files[#files + 1] = f end
    return files
end

--- Pfad im Repo -> Pfad auf dem Computer. Alles unter "waiste/" landet unter /waiste/.
local function target(path)
    return "/" .. path
end

--- Schreibt das Startprogramm /waiste.lua.
local function writeLauncherStub()
    writeFile("/waiste.lua", [[
-- Waiste Startprogramm (wird vom Updater erzeugt)
-- Aufruf: waiste            -> Menue
--         waiste <app>      -> App starten, z.B. "waiste surround"
--         waiste update     -> alles aktualisieren
shell.run("/waiste/launcher.lua", ...)
]])
end

--- Richtet den Autostart ein (oder entfernt ihn mit appId = nil).
-- @return true oder false + Meldung, falls schon eine fremde startup.lua existiert.
function updater.setAutostart(appId)
    local state = updater.loadState()
    state.autostart = appId
    updater.saveState(state)
    local path = "/startup.lua"
    local ours = false
    if fs.exists(path) then
        local h = fs.open(path, "r")
        local text = h and h.readAll() or ""
        if h then h.close() end
        ours = text:find(updater.STARTUP_MARKER, 1, true) ~= nil
        if not ours then
            if appId then
                return false, "/startup.lua existiert schon. Fuege dort ein: shell.run(\"/waiste.lua\", \"autostart\")"
            end
            return true
        end
    end
    if appId then
        writeFile(path, updater.STARTUP_MARKER .. "\nshell.run(\"/waiste.lua\", \"autostart\")\n")
    elseif ours then
        fs.delete(path)
    end
    return true
end

--- Installiert bzw. aktualisiert den Kern und die angegebenen Apps.
-- @tparam table ids Liste von App-IDs. Bereits installierte Apps werden immer mit aktualisiert.
-- @tparam[opt] table opts { force = true (alles neu laden), log = function(msg), state = ... }
-- @return true oder nil + Fehlermeldung
function updater.install(ids, opts)
    opts = opts or {}
    local state = opts.state or updater.loadState()
    log(opts, "Lade Manifest von " .. state.repo .. " (" .. state.branch .. ")...")
    local manifest, ref = updater.fetchManifest(state)
    if not manifest then return nil, ref end

    -- Welche Komponenten?
    local wanted = {}
    for _, id in ipairs(ids or {}) do wanted[id] = true end
    for id in pairs(state.apps) do wanted[id] = true end

    local jobs = {} -- { key, version, files, remove }
    local core = manifest.core or { version = "0", files = {} }
    if opts.force or state.core ~= core.version then
        jobs[#jobs + 1] = { key = "core", version = core.version, files = fileList(core), old = state.coreFiles }
    end
    for id in pairs(wanted) do
        local app = manifest.apps[id]
        if not app then
            log(opts, "App '" .. id .. "' gibt es nicht mehr im Repo, uebersprungen.")
        else
            local installed = state.apps[id]
            if opts.force or not installed or installed.version ~= app.version then
                jobs[#jobs + 1] = {
                    key = id, version = app.version, files = fileList(app),
                    old = installed and installed.files, app = app,
                }
            end
        end
    end

    if #jobs == 0 then
        log(opts, "Alles ist aktuell.")
        return true, false
    end

    -- 1. Alles herunterladen
    local downloaded = {}
    local total = 0
    for _, job in ipairs(jobs) do total = total + #job.files end
    local count = 0
    for _, job in ipairs(jobs) do
        for _, file in ipairs(job.files) do
            count = count + 1
            log(opts, ("[%d/%d] %s"):format(count, total, file))
            local body, err = updater.get(updater.rawUrl(state.repo, ref, file), nil, true)
            if not body then return nil, file .. ": " .. tostring(err) end
            downloaded[file] = body
        end
    end

    -- 2. Schreiben + alte Dateien entfernen, die nicht mehr gebraucht werden
    for _, job in ipairs(jobs) do
        local keep = {}
        for _, file in ipairs(job.files) do
            keep[file] = true
            writeFile(target(file), downloaded[file], true)
        end
        for _, file in ipairs(job.old or {}) do
            if not keep[file] and fs.exists(target(file)) then fs.delete(target(file)) end
        end
        if job.key == "core" then
            state.core = job.version
            state.coreFiles = job.files
        else
            state.apps[job.key] = {
                version = job.version, files = job.files,
                name = job.app.name, main = job.app.main,
            }
        end
        log(opts, (job.key == "core" and "Waiste" or (job.app.name or job.key)) .. " " .. tostring(job.version) .. " installiert.")
    end
    state.ref = ref
    writeLauncherStub()
    updater.saveState(state)
    return true, true
end

--- Entfernt eine App.
function updater.uninstall(id)
    local state = updater.loadState()
    local app = state.apps[id]
    if not app then return false end
    for _, file in ipairs(app.files or {}) do
        if fs.exists(target(file)) then fs.delete(target(file)) end
    end
    state.apps[id] = nil
    if state.autostart == id then
        updater.saveState(state)
        updater.setAutostart(nil)
        state = updater.loadState()
    end
    updater.saveState(state)
    return true
end

return updater
