--- Waiste Launcher: startet Apps, zeigt ein Menü, installiert/aktualisiert Apps.
--
--   waiste             Menü
--   waiste <app>       App starten (z.B. waiste surround)
--   waiste update      Alles aktualisieren
--   waiste autostart   Wird von /startup.lua benutzt

local ROOT = "/waiste"
local makeRequire = require("cc.require").make

local function newEnv()
    local env = setmetatable({ shell = shell, multishell = multishell }, { __index = _G })
    env.require, env.package = makeRequire(env, ROOT)
    return env
end

local env = newEnv()
local updater = env.require("core.updater")
local ui = env.require("core.ui")

local args = { ... }

--- Startet eine App. Gibt die App "restart" zurück (z.B. nach einem Update), wird sie neu geladen.
local function runApp(id, ...)
    while true do
        local state = updater.loadState()
        local app = state.apps[id]
        if not app or not app.main then
            printError("App '" .. tostring(id) .. "' ist nicht installiert.")
            return false
        end
        local appEnv = newEnv()
        local fn, err = loadfile("/" .. app.main, nil, appEnv)
        if not fn then
            printError(err)
            return false
        end
        local ok, result = pcall(fn, ...)
        term.redirect(term.native())
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.white)
        term.clear()
        term.setCursorPos(1, 1)
        if not ok then
            if result == "Terminated" then return true end
            printError("Die App ist abgestuerzt:")
            printError(result)
            print()
            print("Taste druecken, um sie neu zu starten (Strg+T zum Beenden).")
            os.pullEvent("key")
        elseif result ~= "restart" then
            return true
        end
    end
end

local function cliUpdate()
    print("Waiste wird aktualisiert...")
    local ok, err = updater.install({}, { log = print })
    if not ok then printError(err) else print("Fertig.") end
end

local function menu()
    local screen = ui.new(term.current())
    local status = ""
    local check = nil
    while true do
        local state = updater.loadState()
        local ids = {}
        for id in pairs(state.apps) do ids[#ids + 1] = id end
        table.sort(ids)

        screen:begin(colors.black)
        screen:fill(1, 1, screen.w, 1, colors.gray)
        screen:text(2, 1, "Waiste", colors.yellow, colors.gray)
        screen:text(9, 1, "v" .. tostring(state.core), colors.lightGray, colors.gray)
        screen:button(screen.w - 2, 1, "x", { bg = colors.red, onClick = function() return "quit" end })

        screen:text(2, 3, "Installierte Apps:", colors.white, colors.black)
        local y = 4
        for _, id in ipairs(ids) do
            local app = state.apps[id]
            local info = check and check.apps[id]
            screen:button(2, y, app.name or id, { width = 20, bg = colors.blue, onClick = function() return "run", id end })
            local v = "v" .. tostring(app.version)
            if info and info.update then v = v .. " -> v" .. tostring(info.latest) end
            screen:text(24, y, v, info and info.update and colors.orange or colors.lightGray, colors.black)
            y = y + 1
        end
        if #ids == 0 then
            screen:text(2, y, "(keine)", colors.lightGray, colors.black)
            y = y + 1
        end

        if check then
            local more = {}
            for id, info in pairs(check.apps) do
                if not info.installed then more[#more + 1] = info end
            end
            table.sort(more, function(a, b) return a.id < b.id end)
            if #more > 0 then
                y = y + 1
                screen:text(2, y, "Weitere Apps im Repo:", colors.white, colors.black)
                y = y + 1
                for _, info in ipairs(more) do
                    screen:button(2, y, "+ " .. info.name, { width = 20, bg = colors.green, onClick = function() return "install", info.id end })
                    screen:text(24, y, ui.fit(info.description or "", screen.w - 24), colors.lightGray, colors.black)
                    y = y + 1
                end
            end
        end

        local by = screen.h - 2
        local x = screen:button(2, by, "Nach Updates suchen", { onClick = function() return "check" end })
        if check and check.any then
            screen:button(x + 1, by, "Aktualisieren", { bg = colors.orange, onClick = function() return "update" end })
        end
        screen:text(2, screen.h, ui.fit(status, screen.w - 2), colors.lightGray, colors.black)
        screen:finish()

        local ev, a, b, c = os.pullEvent()
        local action, arg
        if ev == "mouse_click" then
            local r = screen:hit(b, c, "onClick")
            if r then action, arg = r.onClick(b, c, a) end
        elseif ev == "key" and a == keys.q then
            action = "quit"
        end

        if action == "quit" then
            term.setBackgroundColor(colors.black)
            term.clear()
            term.setCursorPos(1, 1)
            return
        elseif action == "run" then
            runApp(arg)
            screen = ui.new(term.current())
        elseif action == "check" then
            status = "Suche nach Updates..."
            screen:text(2, screen.h, ui.fit(status, screen.w - 2, true), colors.lightGray, colors.black)
            local result, err = updater.check()
            check = result
            status = result and (result.any and "Updates verfuegbar." or "Alles aktuell.") or ("Fehler: " .. tostring(err))
        elseif action == "update" or action == "install" then
            local ok, err = updater.install(action == "install" and { arg } or {}, {
                log = function(msg)
                    status = msg
                    screen:text(2, screen.h, ui.fit(msg, screen.w - 2, true), colors.lightGray, colors.black)
                end,
            })
            if not ok then
                status = "Fehler: " .. tostring(err)
            else
                status = "Installiert. Launcher wird neu geladen..."
                return "restart"
            end
            check = updater.check()
        end
    end
end

local cmd = args[1]
if cmd == "update" then
    cliUpdate()
elseif cmd == "autostart" then
    local state = updater.loadState()
    if state.autostart and state.apps[state.autostart] then
        runApp(state.autostart)
    else
        if menu() == "restart" then shell.run("/waiste.lua") end
    end
elseif cmd and cmd ~= "" then
    runApp(cmd, table.unpack(args, 2))
else
    if menu() == "restart" then shell.run("/waiste.lua") end
end
