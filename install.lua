--- Waiste Installer
--
-- Auf einem (Advanced) Computer ausführen:
--   wget run https://raw.githubusercontent.com/TheROcraft/Waiste/main/install.lua
--
-- Optional mit anderem Branch:
--   wget run https://raw.githubusercontent.com/TheROcraft/Waiste/main/install.lua <branch>
--
-- Danach wird alles in der App selbst aktualisiert (Optionen -> Updates) oder mit "waiste update".

local REPO = "TheROcraft/Waiste"
local args = { ... }
local branch = args[1] or "main"

local function color(c)
    if term.isColor() then term.setTextColor(c) end
end

term.clear()
term.setCursorPos(1, 1)
color(colors.yellow)
print("Waiste Installer")
color(colors.lightGray)
print("Repo: " .. REPO .. " (" .. branch .. ")")
color(colors.white)
print()

if not http then
    printError("HTTP ist auf diesem Server deaktiviert.")
    return
end

-- Updater laden (der macht die eigentliche Arbeit)
local url = ("https://raw.githubusercontent.com/%s/%s/waiste/core/updater.lua"):format(REPO, branch)
local h, err = http.get(url)
if not h then
    printError("Konnte den Updater nicht laden: " .. tostring(err))
    return
end
local code = h.readAll()
h.close()
local fn, loadErr = load(code, "@updater.lua", "t", _ENV)
if not fn then
    printError(loadErr)
    return
end
local updater = fn()

-- Repo/Branch merken, damit spätere Updates von derselben Stelle kommen
local state = updater.loadState()
state.repo = REPO
state.branch = branch
if not fs.exists(updater.ROOT .. "/data") then fs.makeDir(updater.ROOT .. "/data") end
updater.saveState(state)

local manifest, mErr = updater.fetchManifest(state)
if not manifest then
    printError(mErr)
    return
end

-- Apps auswählen
local ids = {}
for id in pairs(manifest.apps) do ids[#ids + 1] = id end
table.sort(ids)
print("Verfuegbare Apps:")
for i, id in ipairs(ids) do
    local app = manifest.apps[id]
    color(colors.lime)
    write(("  %d) %s"):format(i, app.name or id))
    color(colors.lightGray)
    print(app.description and (" - " .. app.description) or "")
end
color(colors.white)
write("Welche installieren? (Nummern, Enter = alle): ")
local answer = read()
local chosen = {}
if answer:match("%d") then
    for n in answer:gmatch("%d+") do
        local id = ids[tonumber(n)]
        if id then chosen[#chosen + 1] = id end
    end
else
    chosen = ids
end
if #chosen == 0 then
    printError("Keine App ausgewaehlt.")
    return
end

print()
local ok, iErr = updater.install(chosen, {
    state = state,
    log = function(msg)
        color(colors.lightGray)
        print(msg)
        color(colors.white)
    end,
})
if not ok then
    printError("Installation fehlgeschlagen: " .. tostring(iErr))
    return
end

-- Autostart
print()
local first = chosen[1]
local firstName = manifest.apps[first].name or first
write(("%s beim Hochfahren automatisch starten? [J/n]: "):format(firstName))
local auto = read():lower()
if auto == "" or auto == "j" or auto == "y" or auto == "ja" then
    local aok, msg = updater.setAutostart(first)
    if not aok then
        color(colors.orange)
        print(msg)
        color(colors.white)
    end
end

print()
color(colors.lime)
print("Fertig!")
color(colors.white)
print("Starten mit:  waiste " .. first)
print("Menue:        waiste")
print("Update:       waiste update  (oder in der App)")
print()
write("Jetzt starten? [J/n]: ")
local start = read():lower()
if start == "" or start == "j" or start == "y" or start == "ja" then
    shell.run("/waiste.lua", first)
end
