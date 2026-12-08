--- Waiste Surround: Surround-System mit den Advanced Speakern von CC: Infrastructure.
--
-- Tabs:
--   Raum      Speaker aus der Seitenleiste in den Raum ziehen, Gruppen (übereinander) bilden,
--             Kanal und Frequenzbereich (Subwoofer/Hochtöner) einstellen.
--   Sounds    Sounds aus dem Repo (Ordner sounds/), lokale Dateien und eigene URLs abspielen.
--   Optionen  Raumgröße, Vorne, Reichweite, Autostart, Updates.

local ui = require "core.ui"
local store = require "core.store"
local updater = require "core.updater"
local room = require "apps.surround.room"
local library = require "apps.surround.library"
local Player = require "apps.surround.player"
local Visual = require "apps.surround.visual"
local eq = require "apps.surround.eq"

local APP_ID = "surround"
local SB = 16 -- Breite der Seitenleiste

local DEFAULTS = {
    room = { w = 12, l = 10 },
    listener = { x = 6, z = 5 },
    front = "north",
    groups = {},
    nextId = 1,
    volume = 1,
    crossover = true,
    upmix = "ambient",
    distance = true,
    screen = true,
    eq = { sub = 0, bass = 0, mid = 0, presence = 0, treble = 0 },
    subGain = 6,
    range = 0,
    loop = "off",
    custom = {},
    queue = {},
    queueIndex = 1,
}

local cfg = store.defaults(store.load("surround", {}), DEFAULTS)
room.clampAll(cfg)

local function save() store.save("surround", cfg) end

local player = Player.new(cfg)
player.onSave = save
local visual = Visual.new(cfg, player)

local state = updater.loadState()

local S = {
    tab = "room",
    selSpeaker = nil, selGroup = nil,
    pressed = nil, drag = nil, hover = nil,
    listScroll = 0, groupScroll = 0, libScroll = 0, queueScroll = 0,
    speakers = {}, online = {},
    tracks = {}, libStatus = "",
    jobs = {},
    updateInfo = nil, updateStatus = "",
    quit = nil,
}

local screen = ui.new(term.current())
local W, H = screen.w, screen.h
local G = {} -- Geometrie des Raum-Rasters (wird beim Zeichnen berechnet)

------------------------------------------------------------------------------------------------
-- Hilfen
------------------------------------------------------------------------------------------------

local function redraw() os.queueEvent("waiste_redraw") end

local LOG = "/waiste/data/surround.log"

--- Fehler mit Uhrzeit in eine Datei schreiben (die Leiste unten schneidet lange Meldungen ab).
-- Ansehen am Computer: edit /waiste/data/surround.log
local function logError(text)
    pcall(function()
        if fs.exists(LOG) and fs.getSize(LOG) > 16 * 1024 then fs.delete(LOG) end
        local h = fs.open(LOG, "a")
        if not h then return end
        local stamp = os.date and os.date("!%Y-%m-%d %H:%M:%S") or tostring(os.clock())
        h.writeLine(stamp .. "  " .. text)
        h.close()
    end)
end

local function toast(text, color)
    S.toast = text
    S.toastColor = color or colors.white
    -- Fehler länger stehen lassen
    S.toastUntil = os.clock() + (color == colors.red and 12 or 4)
    if color == colors.red then logError(text) end
    redraw()
end
player.onMessage = toast

local function job(name)
    S.jobs[#S.jobs + 1] = name
    os.queueEvent("waiste_job")
end

local function changed()
    save()
    player.dirty = true
end

local function shortName(name)
    local n = name:match("^advanced_speaker_(%d+)$")
    if n then return "Spk " .. n end
    return name
end

local function natural(a, b)
    local pa, na = a:match("^(.-)(%d*)$")
    local pb, nb = b:match("^(.-)(%d*)$")
    if pa ~= pb then return pa < pb end
    return (tonumber(na) or -1) < (tonumber(nb) or -1)
end

local function scanSpeakers()
    local list, online = {}, {}
    for _, name in ipairs(peripheral.getNames()) do
        if Player.isSpeaker(name) then
            list[#list + 1] = name
            online[name] = true
        end
    end
    table.sort(list, natural)
    S.speakers, S.online = list, online
end

--- Alle Speaker für die Seitenleiste: gefundene + platzierte, die gerade offline sind.
local function sidebarItems()
    local items, seen = {}, {}
    for _, n in ipairs(S.speakers) do
        items[#items + 1] = n
        seen[n] = true
    end
    local missing = {}
    for _, g in ipairs(cfg.groups) do
        for _, n in ipairs(g.speakers) do
            if not seen[n] then
                missing[#missing + 1] = n
                seen[n] = true
            end
        end
    end
    table.sort(missing, natural)
    for _, n in ipairs(missing) do items[#items + 1] = n end
    return items
end

local function clamp(v, lo, hi)
    if hi < lo then return lo end
    return math.max(lo, math.min(hi, v))
end

local function channelInfo(g)
    return room.channels[room.channelOf(cfg, g)] or room.channels.center
end

local function darkText(color)
    return color == colors.lightBlue or color == colors.pink or color == colors.orange
        or color == colors.cyan or color == colors.yellow or color == colors.white or color == colors.lightGray
end

------------------------------------------------------------------------------------------------
-- Tests
------------------------------------------------------------------------------------------------

local function isOnline(name) return S.online[name] == true end

local function groupSet(g)
    return { id = g.id, speakers = room.activeSpeakers(g, isOnline), low = room.modeOf(cfg, g) == "low" }
end

local function testGroup(g)
    player:command { op = "test", sets = { groupSet(g) } }
end

local function testSpeaker(name)
    local g = room.groupOf(cfg, name)
    player:command { op = "test", sets = { { id = g and g.id, speakers = { name }, low = g and room.modeOf(cfg, g) == "low" } } }
end

local function testAll()
    local rank = {}
    for i, id in ipairs(room.order) do rank[id] = i end
    local groups = {}
    for _, g in ipairs(cfg.groups) do groups[#groups + 1] = g end
    table.sort(groups, function(a, b)
        return (rank[room.channelOf(cfg, a)] or 99) < (rank[room.channelOf(cfg, b)] or 99)
    end)
    local sets = {}
    for _, g in ipairs(groups) do sets[#sets + 1] = groupSet(g) end
    if #sets == 0 then
        toast("Noch keine Speaker im Raum platziert", colors.orange)
        return
    end
    player:command { op = "test", sets = sets }
end

------------------------------------------------------------------------------------------------
-- Raum: Platzieren, Verschieben, Hörer
------------------------------------------------------------------------------------------------

local function isListener(cx, cz)
    return cfg.listener.x == cx and cfg.listener.z == cz
end

local function placeSpeaker(name, cx, cz)
    if isListener(cx, cz) then
        toast("Da sitzt der Hörer", colors.orange)
        return
    end
    local g = room.place(cfg, name, cx, cz)
    changed()
    local info = channelInfo(g)
    if #g.speakers > 1 then
        toast(shortName(name) .. " -> Gruppe " .. info.short .. " (" .. #g.speakers .. " Speaker)", colors.lime)
    else
        toast(shortName(name) .. " -> " .. info.name, colors.lime)
    end
end

local function drop(item, cx, cz)
    if item.kind == "speaker" then
        placeSpeaker(item.name, cx, cz)
        S.selSpeaker = nil
    elseif item.kind == "group" then
        local g = room.groupById(cfg, item.id)
        if not g then return end
        if isListener(cx, cz) then
            toast("Da sitzt der Hörer", colors.orange)
            return
        end
        local target = room.moveGroup(cfg, g, cx, cz)
        S.selGroup = target.id
        if target ~= g then toast("Gruppen zusammengelegt (" .. #target.speakers .. " Speaker)", colors.lime) end
        changed()
    elseif item.kind == "listener" then
        if room.groupAt(cfg, cx, cz) then
            toast("Dort steht schon ein Speaker", colors.orange)
            return
        end
        cfg.listener.x, cfg.listener.z = cx, cz
        changed()
    end
end

--- Raster-Feld unter dem Mauszeiger (ein Feld kann bei großen Räumen mehrere Blöcke zeigen).
local function regionAt(x, y)
    if not G.x0 then return nil end
    if x < G.x0 or x >= G.x0 + G.cols * G.cw or y < G.y0 or y >= G.y0 + G.rows * G.ch then return nil end
    return math.floor((x - G.x0) / G.cw) + 1, math.floor((y - G.y0) / G.ch) + 1
end

--- Welche Blöcke zeigt ein Feld?
local function regionBlocks(c, r)
    local x1, z1 = (c - 1) * G.kx + 1, (r - 1) * G.kz + 1
    return x1, math.min(cfg.room.w, x1 + G.kx - 1), z1, math.min(cfg.room.l, z1 + G.kz - 1)
end

local function listenerIn(x1, x2, z1, z2)
    local l = cfg.listener
    return l.x >= x1 and l.x <= x2 and l.z >= z1 and l.z <= z2
end

--- Zielblock, wenn etwas auf ein Feld gelegt wird.
local function pickBlock(c, r, item)
    local x1, x2, z1, z2 = regionBlocks(c, r)
    if item.kind ~= "listener" then
        local own
        for _, g in ipairs(room.groupsIn(cfg, x1, x2, z1, z2)) do
            if item.kind == "group" and g.id == item.id then
                own = g
            else
                return g.x, g.z -- auf eine vorhandene Gruppe = stapeln
            end
        end
        if own then return own.x, own.z end
    end
    local mx, mz = (x1 + x2) / 2, (z1 + z2) / 2
    local bx, bz, best
    for x = x1, x2 do
        for z = z1, z2 do
            local free = not isListener(x, z) and not room.groupAt(cfg, x, z)
            if free then
                local d = (x - mx) ^ 2 + (z - mz) ^ 2
                if not best or d < best then bx, bz, best = x, z, d end
            end
        end
    end
    return bx, bz
end

local function gridClick(x, y, button)
    local c, r = regionAt(x, y)
    if not c then
        S.selGroup = nil
        return
    end
    local x1, x2, z1, z2 = regionBlocks(c, r)
    local g = room.groupsIn(cfg, x1, x2, z1, z2)[1]
    if button == 2 then
        if g then testGroup(g) end
        return
    end
    if S.selSpeaker then
        local bx, bz = pickBlock(c, r, { kind = "speaker" })
        if bx then placeSpeaker(S.selSpeaker, bx, bz) else toast("Da ist kein Platz", colors.orange) end
        S.selSpeaker = nil
        return
    end
    if not g and listenerIn(x1, x2, z1, z2) then
        S.pressed = { kind = "listener" }
        return
    end
    if g then
        S.selGroup = g.id
        S.groupScroll = 0
        S.pressed = { kind = "group", id = g.id }
    else
        S.selGroup = nil
    end
end

--- Verschiebt die ausgewählte Gruppe um einen Block (Pfeile im Gruppen-Menü / Pfeiltasten).
local function nudge(g, dx, dz)
    local x = math.max(1, math.min(cfg.room.w, g.x + dx))
    local z = math.max(1, math.min(cfg.room.l, g.z + dz))
    if x == g.x and z == g.z then return end
    if isListener(x, z) then
        toast("Da sitzt der Hörer", colors.orange)
    elseif room.groupAt(cfg, x, z) then
        toast("Dort steht schon eine Gruppe (zum Stapeln ziehen)", colors.orange)
    else
        g.x, g.z = x, z
        changed()
    end
end

------------------------------------------------------------------------------------------------
-- Zeichnen: Kopfzeile
------------------------------------------------------------------------------------------------

local TABS = {
    { id = "room", label = "Raum" },
    { id = "sounds", label = "Sounds" },
    { id = "options", label = "Optionen" },
    { id = "eq", label = "EQ" },
}

local function drawHeader()
    screen:fill(1, 1, W, 1, colors.gray)
    screen:text(2, 1, "Surround", colors.yellow, colors.gray)
    local x = 11
    for _, tab in ipairs(TABS) do
        local active = S.tab == tab.id
        x = screen:button(x, 1, tab.label, {
            bg = active and colors.black or colors.gray,
            fg = active and colors.yellow or colors.lightGray,
            onClick = function() S.tab = tab.id end,
        })
    end
    if S.updateInfo and S.updateInfo.any then
        screen:button(x + 1, 1, "\24Update", { bg = colors.orange, fg = colors.black, onClick = function() S.tab = "options" end })
    end
    screen:button(W - 2, 1, "x", { bg = colors.red, onClick = function() S.quit = "exit" end })
end

------------------------------------------------------------------------------------------------
-- Zeichnen: Raum-Tab
------------------------------------------------------------------------------------------------

local function drawSpeakerList()
    local items = sidebarItems()
    screen:fill(1, 2, SB, H - 3, colors.gray)
    screen:text(1, 2, ui.fit(" Speaker (" .. #S.speakers .. ")", SB, true), colors.yellow, colors.gray)
    local top, rows = 3, H - 6
    S.listScroll = clamp(S.listScroll, 0, #items - rows)
    local testing = {}
    for _, n in ipairs(player.testingSpeakers or {}) do testing[n] = true end

    screen:region(1, top, SB, rows, { onScroll = function(dir) S.listScroll = S.listScroll + dir end })
    for i = 1, rows do
        local name = items[i + S.listScroll]
        if not name then break end
        local y = top + i - 1
        local g = room.groupOf(cfg, name)
        local selected = S.selSpeaker == name
        local bg = selected and colors.lightGray or colors.gray
        local fg = selected and colors.black or (S.online[name] and colors.white or colors.red)
        local label = (testing[name] and "\14" or " ") .. shortName(name)
        if not S.online[name] then label = label .. " (weg)" end
        screen:text(1, y, ui.fit(label, SB - 3, true), fg, bg)
        if g then
            local info = channelInfo(g)
            screen:text(SB - 2, y, info.short, darkText(info.color) and colors.black or colors.white, info.color)
            screen:text(SB, y, #g.speakers > 1 and "\186" or " ", colors.yellow, bg)
        else
            screen:text(SB - 2, y, "   ", fg, bg)
        end
        screen:region(1, y, SB, 1, {
            onClick = function(_, _, button)
                if button == 2 then
                    testSpeaker(name)
                    return
                end
                S.selGroup = nil
                if S.selSpeaker == name then
                    S.selSpeaker = nil
                else
                    S.selSpeaker = name
                    S.pressed = { kind = "speaker", name = name }
                end
            end,
        })
    end
    if #items == 0 then
        screen:text(1, top, ui.fit(" Keine gefunden.", SB), colors.lightGray, colors.gray)
        screen:text(1, top + 1, ui.fit(" Modem dran?", SB), colors.lightGray, colors.gray)
    end

    if S.selSpeaker then
        local name = S.selSpeaker
        local x = screen:button(1, H - 3, "Test", { bg = colors.blue, onClick = function() testSpeaker(name) end })
        if room.groupOf(cfg, name) then
            screen:button(x + 1, H - 3, "Raus", { bg = colors.red, onClick = function()
                room.removeSpeaker(cfg, name)
                S.selSpeaker = nil
                changed()
            end })
        end
    end
end

local function drawGroupPanel(g)
    local info = channelInfo(g)
    local mode = room.modeOf(cfg, g)
    screen:fill(1, 2, SB, H - 3, colors.gray)
    screen:text(1, 2, ui.fit(" Gruppe " .. info.short, SB - 3, true), colors.yellow, colors.gray)
    screen:button(SB - 2, 2, "x", { bg = colors.gray, fg = colors.lightGray, onClick = function() S.selGroup = nil end })

    -- Kanal
    screen:text(1, 3, " Kanal:", colors.lightGray, colors.gray)
    local chLabel = g.channel == "auto" and ("Auto (" .. info.short:gsub(" ", "") .. ")") or info.name
    screen:button(1, 4, chLabel, {
        width = SB, bg = info.color, fg = darkText(info.color) and colors.black or colors.white,
        onClick = function()
            local items = { { label = "Auto (nach Position)", value = "auto" } }
            for _, id in ipairs(room.order) do
                items[#items + 1] = { label = room.channels[id].name, value = id }
            end
            local v = ui.menu(screen.parent, 2, 4, items, "Kanal")
            if v then
                g.channel = v
                changed()
            end
        end,
    })

    -- Frequenzbereich
    screen:text(1, 5, " Frequenz:", colors.lightGray, colors.gray)
    local modeLabel = g.mode == "auto" and ("Auto: " .. room.modes[mode].short) or room.modes[mode].name
    local modeColor = mode == "low" and colors.purple or mode == "high" and colors.cyan or colors.lightGray
    screen:button(1, 6, modeLabel, {
        width = SB, bg = modeColor, fg = mode == "low" and colors.white or colors.black,
        onClick = function()
            local items = { { label = "Auto", value = "auto" } }
            for _, id in ipairs(room.modeOrder) do
                items[#items + 1] = { label = room.modes[id].name .. " (" .. room.modes[id].hint .. ")", value = id }
            end
            local v = ui.menu(screen.parent, 2, 6, items, "Frequenzbereich")
            if v then
                g.mode = v
                changed()
            end
        end,
    })

    -- Lautstärke
    screen:text(1, 7, " Vol", colors.lightGray, colors.gray)
    local function setVol(delta)
        g.volume = clamp(math.floor(((g.volume or 1) + delta) * 10 + 0.5) / 10, 0, 1)
        changed()
    end
    screen:button(5, 7, "-", { bg = colors.black, onClick = function() setVol(-0.1) end })
    screen:text(8, 7, ("%4d%%"):format(math.floor((g.volume or 1) * 100 + 0.5)), colors.white, colors.gray)
    screen:button(13, 7, "+", { bg = colors.black, onClick = function() setVol(0.1) end })

    -- Position (feinjustieren)
    screen:text(1, 8, ui.fit((" Pos %d,%d"):format(g.x, g.z), SB - 4, true), colors.lightGray, colors.gray)
    local arrows = { { "\27", -1, 0 }, { "\26", 1, 0 }, { "\24", 0, -1 }, { "\25", 0, 1 } }
    for i, a in ipairs(arrows) do
        local ax = SB - 4 + i
        screen:text(ax, 8, a[1], colors.white, colors.black)
        screen:region(ax, 8, 1, 1, { onClick = function() nudge(g, a[2], a[3]) end })
    end

    -- Wie viele spielen?
    screen:text(1, 9, " Spielt:", colors.lightGray, colors.gray)
    screen:button(9, 9, g.play == "all" and "Alle" or "Einer", {
        width = 7, bg = g.play == "all" and colors.orange or colors.black,
        fg = g.play == "all" and colors.black or colors.white,
        onClick = function()
            g.play = g.play == "all" and "one" or "all"
            changed()
            if g.play == "all" then toast("Alle spielen: lauter, kann hohl klingen", colors.orange) end
        end,
    })

    -- Speaker in der Gruppe
    screen:text(1, 10, ui.fit(" Speaker (" .. #g.speakers .. "):", SB, true), colors.lightGray, colors.gray)
    local playing = {}
    for _, n in ipairs(room.activeSpeakers(g, isOnline)) do playing[n] = true end
    local top, rows = 11, H - 14
    S.groupScroll = clamp(S.groupScroll, 0, #g.speakers - rows)
    screen:region(1, top, SB, rows, { onScroll = function(dir) S.groupScroll = S.groupScroll + dir end })
    for i = 1, rows do
        local name = g.speakers[i + S.groupScroll]
        if not name then break end
        local y = top + i - 1
        local fg = S.online[name] and colors.white or colors.red
        screen:text(1, y, ui.fit((playing[name] and " \14" or "  ") .. shortName(name), SB - 2, true), fg, colors.gray)
        screen:region(1, y, SB - 2, 1, { onClick = function() testSpeaker(name) end })
        screen:text(SB - 1, y, "x", colors.red, colors.gray)
        screen:region(SB - 2, y, 3, 1, { onClick = function()
            room.removeSpeaker(cfg, name)
            if not room.groupById(cfg, g.id) then S.selGroup = nil end
            changed()
        end })
    end

    local x = screen:button(1, H - 3, "Test", { bg = colors.blue, onClick = function() testGroup(g) end })
    screen:button(x + 1, H - 3, "Löschen", { bg = colors.red, onClick = function()
        room.deleteGroup(cfg, g)
        S.selGroup = nil
        changed()
    end })
end

--- Berechnet, wie der Raum ins Raster passt: Zeichen pro Block (cw x ch) oder Blöcke pro Feld (kx x kz).
local function layoutGrid()
    local ax, ay = SB + 2, 3
    local iw, ih = W - SB - 3, H - 7 -- Innenfläche ohne Wände
    local w, l = cfg.room.w, cfg.room.l
    local kx, kz = math.max(1, math.ceil(w / iw)), math.max(1, math.ceil(l / ih))
    local cols, rows = math.ceil(w / kx), math.ceil(l / kz)
    local cw = clamp(math.floor(iw / cols), 1, 4)
    local ch = clamp(math.floor(ih / rows), 1, 3)
    -- Ein Zeichen ist ca. 1,5x so hoch wie breit: Blöcke ungefähr quadratisch halten
    cw = math.min(cw, math.max(1, math.floor(ch * 1.5 + 0.5)))
    ch = math.min(ch, math.max(1, math.floor(cw / 1.5 + 0.5)))
    local offX = math.floor((iw - cols * cw) / 2)
    local offY = math.floor((ih - rows * ch) / 2)
    G = { cols = cols, rows = rows, cw = cw, ch = ch, kx = kx, kz = kz, x0 = ax + 1 + offX, y0 = ay + 1 + offY }
end

local function centered(text, width)
    text = ui.latin(text)
    if #text > width then text = text:sub(1, width) end
    local left = math.floor((width - #text) / 2)
    return (" "):rep(left) .. text .. (" "):rep(width - #text - left)
end

local function drawRoom()
    layoutGrid()
    screen:fill(SB + 1, 2, W - SB, H - 3, colors.black)
    screen:fill(SB + 1, 2, 1, H - 3, colors.gray)

    local front = room.fronts[cfg.front] or room.fronts.north
    local hint, hintColor = nil, colors.gray
    local active = 0
    for _, g in ipairs(cfg.groups) do active = active + #room.activeSpeakers(g, isOnline) end
    if S.drag then
        hint = "Loslassen zum Ablegen"
    elseif S.selSpeaker then
        hint = "Feld klicken: " .. shortName(S.selSpeaker) .. " platzieren"
    elseif S.selGroup then
        local g = room.groupById(cfg, S.selGroup)
        hint = ("%d Speaker | ziehen/Pfeiltasten = bewegen"):format(g and #g.speakers or 0)
    elseif active > 8 then
        -- Minecraft spielt ohne Mod höchstens 8 Streams gleichzeitig; mod/ im Repo hebt das auf
        hint, hintColor = ("%d Speaker: Client-Mod surroundstreams noetig"):format(active), colors.orange
    elseif active == 8 then
        hint, hintColor = "8 Speaker: MC-Musik aus (oder surroundstreams)", colors.orange
    elseif #cfg.groups > 0 then
        hint = "Beim Hören zur orangen Wand schauen"
    else
        hint = "Links Speaker, dann Feld klicken"
    end
    local info = ("%dx%d  Vorne: %s"):format(cfg.room.w, cfg.room.l, front.name)
    if G.kx > 1 or G.kz > 1 then
        info = info .. ("  1 Feld=%dx%d"):format(G.kx, G.kz)
    else
        info = info .. "  \2=Hörer"
    end
    screen:text(SB + 3, 2, ui.fit(info, W - SB - 3, true), colors.lightGray, colors.black)

    -- Wände, die vordere ist orange
    local cw, ch = G.cw, G.ch
    local fx0, fy0 = G.x0 - 1, G.y0 - 1
    local fw, fh = G.cols * cw + 2, G.rows * ch + 2
    local function wall(side) return cfg.front == side and colors.orange or colors.lightGray end
    screen:fill(fx0, fy0, fw, 1, wall("north"))
    screen:fill(fx0, fy0 + fh - 1, fw, 1, wall("south"))
    screen:fill(fx0, fy0, 1, fh, wall("west"))
    screen:fill(fx0 + fw - 1, fy0, 1, fh, wall("east"))

    local hoverC, hoverR
    if S.drag and S.hover then hoverC, hoverR = S.hover[1], S.hover[2] end
    local mid = math.floor((ch - 1) / 2)
    for r = 1, G.rows do
        for c = 1, G.cols do
            local x1, x2, z1, z2 = regionBlocks(c, r)
            local px, py = G.x0 + (c - 1) * cw, G.y0 + (r - 1) * ch
            local groups = room.groupsIn(cfg, x1, x2, z1, z2)
            local g = groups[1]
            local label, fg, bg
            if hoverC == c and hoverR == r then
                label, fg, bg = "+", colors.black, colors.white
            elseif g then
                local info = channelInfo(g)
                label = cw >= 2 and info.short:gsub(" ", "") or info.tiny
                fg, bg = darkText(info.color) and colors.black or colors.white, info.color
                local offline = 0
                for _, n in ipairs(g.speakers) do if not S.online[n] then offline = offline + 1 end end
                if #groups > 1 then label = tostring(#groups) end
                if #g.speakers > 1 and #groups == 1 then fg = darkText(info.color) and colors.gray or colors.yellow end
                if offline == #g.speakers then label, fg = "!", colors.red end
                if S.selGroup == g.id then fg, bg = info.color, colors.white end
                if player.testing == g.id then label, fg, bg = "\14", colors.black, colors.yellow end
            elseif listenerIn(x1, x2, z1, z2) then
                label, fg, bg = cw >= 2 and ("\2" .. front.arrow) or "\2", colors.black, colors.yellow
            else
                label, fg, bg = "\183", colors.gray, colors.black
            end
            screen:fill(px, py, cw, ch, bg)
            screen:text(px, py + mid, centered(label, cw), fg, bg)
        end
    end

    screen:region(fx0, fy0, fw, fh, { onClick = gridClick })
    screen:text(SB + 3, H - 2, ui.fit(hint, W - SB - 3, true), hintColor, colors.black)
end

local function drawRoomTab()
    local g = S.selGroup and room.groupById(cfg, S.selGroup)
    if not g then S.selGroup = nil end
    if g then drawGroupPanel(g) else drawSpeakerList() end
    drawRoom()
end

------------------------------------------------------------------------------------------------
-- Zeichnen: Sounds-Tab
------------------------------------------------------------------------------------------------

local function sizeText(t)
    if t.duration then return ui.formatTime(t.duration) end
    if t.size then
        if t.size >= 1024 * 1024 then return ("%.0fMB"):format(t.size / 1024 / 1024) end
        return ("%.0fKB"):format(t.size / 1024)
    end
    return ""
end

local function playTrack(t)
    local key = library.key(t)
    for i, q in ipairs(player.queue) do
        if library.key(q) == key then
            player:command { op = "play", index = i }
            return
        end
    end
    player.queue[#player.queue + 1] = library.persist(t)
    player:command { op = "play", index = #player.queue }
end

local function enqueue(t)
    player.queue[#player.queue + 1] = library.persist(t)
    player:saveQueue()
    toast("+ " .. t.name, colors.lime)
end

local function removeFromQueue(i)
    if i == player.index and (player.status == "playing" or player.status == "loading" or player.status == "paused") then
        player:command { op = "stop" }
    end
    table.remove(player.queue, i)
    if i < player.index then player.index = player.index - 1 end
    player.index = clamp(player.index, 1, #player.queue)
    player:saveQueue()
end

local function addUrl()
    local url = ui.prompt(screen.parent, "URL der WAV-Datei:", nil, "48 kHz, 16 Bit WAV")
    if not url then return end
    local default = url:match("([^/]+)%.[wW][aA][vV]") or "Sound"
    local name = ui.prompt(screen.parent, "Name:", default)
    if not name then return end
    cfg.custom[#cfg.custom + 1] = { name = name, url = url }
    save()
    job("library")
end

local LOOP_LABELS = { off = "Loop: Aus", all = "Loop: Alle", one = "Loop: 1" }

local function drawSoundsTab()
    local LW = W - 18
    local QX = LW + 2
    local QW = W - QX + 1
    screen:fill(1, 2, W, H - 3, colors.black)

    -- Bibliothek
    screen:fill(1, 2, LW, 1, colors.gray)
    screen:text(1, 2, " Sounds", colors.yellow, colors.gray)
    screen:button(LW - 11, 2, "Neu", { onClick = function() job("library_api") end, bg = colors.gray })
    screen:button(LW - 5, 2, "+URL", { onClick = addUrl, bg = colors.blue })

    local top, rows = 3, H - 6
    S.libScroll = clamp(S.libScroll, 0, #S.tracks - rows)
    screen:region(1, top, LW, rows, { onScroll = function(dir) S.libScroll = S.libScroll + dir end })
    local current = player:current()
    local currentKey = current and library.key(current)
    for i = 1, rows do
        local t = S.tracks[i + S.libScroll]
        if not t then break end
        local y = top + i - 1
        local fg = t.source == "local" and colors.lightBlue or t.source == "url" and colors.cyan or colors.white
        if t.problem then fg = colors.red end
        local playing = currentKey == library.key(t) and player.status ~= "stopped"
        if playing then fg = colors.lime end
        screen:text(1, y, ui.fit((playing and "\16" or " ") .. t.name, LW - 8, true), fg, colors.black)
        screen:text(LW - 7, y, ui.fit(("%6s"):format(sizeText(t)), 6, true), colors.gray, colors.black)
        screen:region(1, y, LW - 2, 1, { onClick = function(_, _, button)
            if button == 2 then
                local items = {
                    { label = "Abspielen", value = "play" },
                    { label = "Zur Warteschlange", value = "queue" },
                }
                if t.source == "url" then items[#items + 1] = { label = "Entfernen", value = "delete", fg = colors.red } end
                if t.problem then items[#items + 1] = { label = "Problem anzeigen", value = "problem" } end
                local v = ui.menu(screen.parent, 3, y, items, t.name)
                if v == "play" then playTrack(t)
                elseif v == "queue" then enqueue(t)
                elseif v == "problem" then ui.alert(screen.parent, t.name, t.problem)
                elseif v == "delete" and t.customIndex then
                    table.remove(cfg.custom, t.customIndex)
                    save()
                    job("library")
                end
            else
                playTrack(t)
            end
        end })
        screen:text(LW - 1, y, "+ ", colors.lime, colors.black)
        screen:region(LW - 1, y, 2, 1, { onClick = function() enqueue(t) end })
    end
    if #S.tracks == 0 then
        screen:text(2, top, ui.fit(S.libStatus ~= "" and "Keine Sounds gefunden." or "Lade...", LW - 2), colors.lightGray, colors.black)
        screen:text(2, top + 1, ui.fit("WAV-Dateien in den Ordner sounds/", LW - 2), colors.gray, colors.black)
        screen:text(2, top + 2, ui.fit("im Repo hochladen.", LW - 2), colors.gray, colors.black)
    end
    screen:text(1, H - 3, ui.fit(" Klick=Play  +=Anhängen  R=Menü", LW, true), colors.gray, colors.black)
    screen:text(1, H - 2, ui.fit(" " .. S.libStatus, LW, true), colors.lightGray, colors.black)

    -- Warteschlange
    screen:fill(QX - 1, 2, 1, H - 3, colors.gray)
    screen:fill(QX, 2, QW, 1, colors.gray)
    screen:text(QX, 2, ui.fit(" Warteschlange", QW, true), colors.yellow, colors.gray)
    local qrows = H - 5
    S.queueScroll = clamp(S.queueScroll, 0, #player.queue - qrows)
    screen:region(QX, top, QW, qrows, { onScroll = function(dir) S.queueScroll = S.queueScroll + dir end })
    for i = 1, qrows do
        local idx = i + S.queueScroll
        local t = player.queue[idx]
        if not t then break end
        local y = top + i - 1
        local isCur = idx == player.index
        local bg = isCur and colors.gray or colors.black
        local fg = isCur and colors.lime or colors.white
        screen:text(QX, y, ui.fit(("%d %s"):format(idx, t.name), QW - 2, true), fg, bg)
        screen:region(QX, y, QW - 2, 1, { onClick = function() player:command { op = "play", index = idx } end })
        screen:text(W - 1, y, "x ", colors.red, bg)
        screen:region(W - 1, y, 2, 1, { onClick = function() removeFromQueue(idx) end })
    end
    if #player.queue == 0 then
        screen:text(QX + 1, top, "(leer)", colors.gray, colors.black)
    end
    local x = screen:button(QX, H - 2, LOOP_LABELS[cfg.loop] or LOOP_LABELS.off, {
        bg = cfg.loop == "off" and colors.gray or colors.blue,
        onClick = function()
            cfg.loop = cfg.loop == "off" and "all" or cfg.loop == "all" and "one" or "off"
            save()
        end,
    })
    if x + 1 <= W - 3 then
        screen:button(W - 2, H - 2, "x", { bg = colors.red, onClick = function()
            player:command { op = "stop" }
            for i = #player.queue, 1, -1 do player.queue[i] = nil end
            player.index = 1
            player:saveQueue()
        end })
    end
end

------------------------------------------------------------------------------------------------
-- Zeichnen: Optionen-Tab
------------------------------------------------------------------------------------------------

local function askNumber(title, current, lo, hi)
    local v = ui.prompt(screen.parent, title, tostring(current), ("%d bis %d"):format(lo, hi))
    v = tonumber(v)
    if not v then return nil end
    return clamp(math.floor(v), lo, hi)
end

local function stepper(x, y, value, onChange, onEdit)
    x = screen:button(x, y, "-", { bg = colors.black, onClick = function() onChange(-1) end })
    local text = (" %s "):format(value)
    screen:text(x, y, text, colors.white, colors.gray)
    if onEdit then screen:region(x, y, #text, 1, { onClick = onEdit }) end
    x = x + #text
    return screen:button(x, y, "+", { bg = colors.black, onClick = function() onChange(1) end })
end

local function drawOptionsTab()
    screen:fill(1, 2, W, H - 3, colors.black)
    local y = 2
    local L = 2
    local C = 15

    screen:text(L, y, "Raum", colors.yellow, colors.black)
    y = y + 1
    screen:text(L, y, "Breite:", colors.lightGray, colors.black)
    local x = stepper(C, y, ("%2d"):format(cfg.room.w), function(d)
        cfg.room.w = cfg.room.w + d
        room.clampAll(cfg)
        changed()
    end, function()
        local v = askNumber("Breite in Blöcken:", cfg.room.w, 1, room.MAX_SIZE)
        if v then cfg.room.w = v; room.clampAll(cfg); changed() end
    end)
    screen:text(x + 2, y, "Länge:", colors.lightGray, colors.black)
    stepper(x + 9, y, ("%2d"):format(cfg.room.l), function(d)
        cfg.room.l = cfg.room.l + d
        room.clampAll(cfg)
        changed()
    end, function()
        local v = askNumber("Länge in Blöcken:", cfg.room.l, 1, room.MAX_SIZE)
        if v then cfg.room.l = v; room.clampAll(cfg); changed() end
    end)
    y = y + 1

    screen:text(L, y, "Vorne:", colors.lightGray, colors.black)
    local front = room.fronts[cfg.front] or room.fronts.north
    x = screen:button(C, y, front.arrow .. " " .. front.name, { bg = colors.orange, fg = colors.black, width = 8, onClick = function()
        for i, id in ipairs(room.frontOrder) do
            if id == cfg.front then
                cfg.front = room.frontOrder[i % #room.frontOrder + 1]
                break
            end
        end
        changed()
    end })
    screen:button(x + 1, y, "Hörer in die Mitte", { onClick = function()
        local cx, cz = math.ceil(cfg.room.w / 2), math.ceil(cfg.room.l / 2)
        if room.groupAt(cfg, cx, cz) then
            toast("In der Mitte steht ein Speaker", colors.orange)
        else
            cfg.listener.x, cfg.listener.z = cx, cz
            changed()
        end
    end })
    y = y + 1

    screen:text(L, y, "Ton", colors.yellow, colors.black)
    y = y + 1
    screen:text(L, y, "Bass-Trennung:", colors.lightGray, colors.black)
    x = screen:button(C + 2, y, cfg.crossover and "An" or "Aus", {
        bg = cfg.crossover and colors.green or colors.gray, width = 5,
        onClick = function() cfg.crossover = not cfg.crossover; changed() end,
    })
    screen:text(x + 1, y, ui.fit("Mit Sub: andere nur >120 Hz", W - x - 1), colors.gray, colors.black)
    y = y + 1
    local UPMIX = { ambient = "Raum", copy = "Kopie", off = "Aus" }
    local UPMIX_HINT = { ambient = "Stereo: hinten nur Raumanteil", copy = "Stereo: hinten = vorne", off = "Stereo: hinten stumm" }
    screen:text(L, y, "Stereo-Upmix:", colors.lightGray, colors.black)
    x = screen:button(C + 2, y, UPMIX[cfg.upmix] or "Raum", { width = 7, bg = colors.blue, onClick = function()
        cfg.upmix = cfg.upmix == "ambient" and "copy" or cfg.upmix == "copy" and "off" or "ambient"
        changed()
    end })
    screen:text(x + 1, y, ui.fit(UPMIX_HINT[cfg.upmix] or "", W - x - 1), colors.gray, colors.black)
    y = y + 1
    screen:text(L, y, "Abstand ausgl.:", colors.lightGray, colors.black)
    x = screen:button(C + 2, y, cfg.distance ~= false and "An" or "Aus", {
        bg = cfg.distance ~= false and colors.green or colors.gray, width = 5,
        onClick = function() cfg.distance = cfg.distance == false; changed() end,
    })
    screen:text(x + 1, y, ui.fit("Nahe Speaker leiser", W - x - 1), colors.gray, colors.black)
    y = y + 1
    screen:text(L, y, "Reichweite:", colors.lightGray, colors.black)
    x = stepper(C, y, cfg.range > 0 and ("%3d"):format(cfg.range) or "Std", function(d)
        cfg.range = math.max(0, cfg.range + d * 4)
        changed()
    end, function()
        local v = askNumber("Reichweite in Blöcken (0 = Standard):", cfg.range, 0, 256)
        if v then cfg.range = v; changed() end
    end)
    screen:text(x + 1, y, "Blöcke", colors.gray, colors.black)
    y = y + 1
    screen:text(L, y, "Lautstärke:", colors.lightGray, colors.black)
    stepper(C, y, ("%3d%%"):format(math.floor(cfg.volume * 100 + 0.5)), function(d)
        cfg.volume = clamp(math.floor((cfg.volume + d * 0.1) * 10 + 0.5) / 10, 0, eq.MAX_VOLUME)
        save()
    end)
    y = y + 1
    x = screen:button(L, y, "Alle Speaker testen", { bg = colors.blue, onClick = testAll })
    screen:button(x + 1, y, "Kanäle auf Auto", { onClick = function()
        for _, g in ipairs(cfg.groups) do g.channel = "auto"; g.mode = "auto" end
        changed()
        toast("Alle Gruppen: Kanal + Frequenz = Auto", colors.lime)
    end })
    y = y + 1

    screen:text(L, y, "System", colors.yellow, colors.black)
    y = y + 1
    local st = updater.loadState()
    screen:text(L, y, "Autostart:", colors.lightGray, colors.black)
    local auto = st.autostart == APP_ID
    x = screen:button(C + 2, y, auto and "An" or "Aus", { bg = auto and colors.green or colors.gray, width = 5, onClick = function()
        local ok, msg = updater.setAutostart(not auto and APP_ID or nil)
        if not ok then ui.alert(screen.parent, "Autostart", msg) end
    end })
    local screens = visual:count()
    screen:text(x + 2, y, "Bildschirm:", colors.lightGray, colors.black)
    x = screen:button(x + 14, y, cfg.screen ~= false and "An" or "Aus", {
        bg = cfg.screen ~= false and colors.green or colors.gray, width = 5,
        onClick = function()
            cfg.screen = cfg.screen == false
            save()
            if cfg.screen then
                os.queueEvent("waiste_visual_reset")
            else
                for _, sc in pairs(visual.screens) do sc:call("clear", 0) end
            end
        end,
    })
    screen:text(x + 1, y, screens == 0 and "keiner" or ("%d gefunden"):format(screens), colors.gray, colors.black)
    y = y + 1
    local app = st.apps[APP_ID]
    local version = ("Waiste %s, Surround %s"):format(tostring(st.core), tostring(app and app.version))
    screen:text(L, y, ui.fit("Version: " .. version, W - 2), colors.lightGray, colors.black)
    y = y + 1
    x = screen:button(L, y, "Updates suchen", { onClick = function() job("check") end })
    if S.updateInfo and S.updateInfo.any then
        x = screen:button(x + 1, y, "Aktualisieren", { bg = colors.orange, fg = colors.black, onClick = function() job("update") end })
    end
    screen:button(x + 1, y, "Neu laden", { bg = colors.gray, fg = colors.lightGray, onClick = function()
        if ui.confirm(screen.parent, "Alles neu laden?") then job("reinstall") end
    end })
    y = y + 1
    screen:text(L, y, ui.fit(S.updateStatus, W - 2), colors.lightGray, colors.black)
    y = y + 1
    screen:text(L, y, ui.fit(("Repo: %s (%s)"):format(st.repo, st.branch), W - 2), colors.gray, colors.black)
end

------------------------------------------------------------------------------------------------
-- Zeichnen: EQ-Tab
------------------------------------------------------------------------------------------------

local function setBand(id, value)
    cfg.eq[id] = clamp(math.floor(value + 0.5), eq.MIN, eq.MAX)
    save()
end

local function drawEqTab()
    screen:fill(1, 2, W, H - 3, colors.black)
    local on = eq.active(cfg.eq)
    screen:text(2, 2, "Equalizer", colors.yellow, colors.black)
    screen:text(13, 2, on and "an" or "aus (alles 0 dB)", on and colors.lime or colors.gray, colors.black)
    -- Rechenlast: der EQ läuft in Lua auf jedem Sample
    if player.eqPaused then
        screen:text(W - 20, 2, "pausiert: zu langsam", colors.orange, colors.black)
    elseif player.dspLoad then
        local pct = math.floor(player.dspLoad * 100 + 0.5)
        screen:text(W - 9, 2, ("Last %3d%%"):format(pct), pct > 35 and colors.orange or colors.gray, colors.black)
    end

    local barX, steps = 14, eq.MAX - eq.MIN + 1
    local y = 4
    for _, band in ipairs(eq.bands) do
        local v = cfg.eq[band.id] or 0
        screen:text(2, y, band.name, colors.white, colors.black)
        screen:button(barX - 3, y, "-", { bg = colors.gray, onClick = function() setBand(band.id, v - eq.STEP) end })
        for i = 1, steps do
            local db = eq.MIN + i - 1
            local bg = colors.gray
            if db == 0 then bg = colors.lightGray end
            if (v > 0 and db > 0 and db <= v) then bg = colors.lime end
            if (v < 0 and db < 0 and db >= v) then bg = colors.red end
            screen:text(barX + i - 1, y, " ", colors.white, bg)
        end
        screen:region(barX, y, steps, 1, {
            onClick = function(cx) setBand(band.id, eq.MIN + (cx - barX)) end,
            onScroll = function(dir) setBand(band.id, v - dir) end,
        })
        screen:button(barX + steps, y, "+", { bg = colors.gray, onClick = function() setBand(band.id, v + eq.STEP) end })
        screen:text(barX + steps + 4, y, ("%+d dB"):format(v), v == 0 and colors.gray or colors.white, colors.black)
        screen:text(barX, y + 1, ui.fit(band.hint, W - barX), colors.gray, colors.black)
        y = y + 2
    end

    -- Voreinstellungen
    local x = 2
    for _, p in ipairs(eq.presets) do
        local active = true
        for _, b in ipairs(eq.bands) do
            if (cfg.eq[b.id] or 0) ~= (p[b.id] or 0) then active = false end
        end
        x = screen:button(x, y, p.name, {
            bg = active and colors.blue or colors.gray,
            onClick = function()
                for _, b in ipairs(eq.bands) do cfg.eq[b.id] = p[b.id] or 0 end
                save()
            end,
        }) + 1
    end
    y = y + 1

    -- Zeile mit - Wert + und Hinweis
    local function stepRow(label, value, text, color, set, hint, hintColor)
        screen:text(2, y, label, colors.white, colors.black)
        local sx = screen:button(barX - 3, y, "-", { bg = colors.gray, onClick = function() set(-1) end }) + 1
        screen:text(sx, y, text, color, colors.black)
        screen:region(sx, y, #text, 1, { onScroll = function(dir) set(-dir) end })
        sx = screen:button(sx + #text + 1, y, "+", { bg = colors.gray, onClick = function() set(1) end }) + 2
        screen:text(sx, y, ui.fit(hint, W - sx), hintColor or colors.gray, colors.black)
        y = y + 1
    end

    local volume = cfg.volume or 1
    stepRow("Lautst.", volume, ("%d%%"):format(math.floor(volume * 100 + 0.5)),
        volume > 1 and colors.orange or colors.white,
        function(d)
            cfg.volume = clamp(math.floor((volume + d * 0.1) * 10 + 0.5) / 10, 0, eq.MAX_VOLUME)
            save()
        end,
        volume > 1 and "Boost mit Limiter" or "bis 300% möglich")

    local sub = clamp(tonumber(cfg.subGain) or 0, 0, 12)
    local hasSub = false
    for _, g in ipairs(cfg.groups) do
        if room.modeOf(cfg, g) == "low" then hasSub = true break end
    end
    stepRow("Sub-Pegel", sub, ("%+d dB"):format(sub), colors.white,
        function(d) cfg.subGain = clamp(sub + d, 0, 12); save() end,
        hasSub and "nur Speaker auf Subwoofer" or "kein Subwoofer im Raum")

    screen:text(2, y, ui.fit("Jedes Band kostet Rechenzeit (7.1: wenige Bänder).", W - 2), colors.gray, colors.black)
end

------------------------------------------------------------------------------------------------
-- Zeichnen: Player-Leiste
------------------------------------------------------------------------------------------------

local function drawPlayer()
    local y1, y2 = H - 1, H
    screen:fill(1, y1, W, 2, colors.gray)
    local t = player:current()
    local st = player.status
    local pos, dur = player:position(), player:duration()

    local icon = ({ playing = "\16", paused = "||", loading = "..", testing = "\14" })[st] or "\7"
    local title = t and t.name or "Nichts in der Warteschlange"
    if st == "testing" then title = "Speaker-Test" end
    local time = ("%s/%s"):format(ui.formatTime(pos), ui.formatTime(dur))
    if S.toast and os.clock() < S.toastUntil then
        screen:text(1, y1, ui.fit(" " .. S.toast, W - #time - 2, true), S.toastColor, colors.gray)
    else
        screen:text(1, y1, ui.fit(" " .. icon .. " " .. title, W - #time - 2, true),
            st == "playing" and colors.lime or colors.white, colors.gray)
    end
    screen:text(W - #time, y1, time, colors.lightGray, colors.gray)

    local x = 1
    x = screen:button(x, y2, "\17\17", { bg = colors.gray, onClick = function()
        if player:position() > 3 then
            player:command { op = "seek", pos = 0 }
        else
            player:command { op = "prev" }
        end
    end })
    x = screen:button(x, y2, (st == "playing" or st == "loading") and "||" or "\16", {
        bg = colors.green, fg = colors.black, onClick = function()
            if #player.queue == 0 then
                S.tab = "sounds"
                toast("Wähle einen Sound aus", colors.orange)
                return
            end
            player:command { op = "toggle" }
        end,
    })
    x = screen:button(x, y2, "\16\16", { bg = colors.gray, onClick = function() player:command { op = "next" } end })
    x = screen:button(x, y2, "\7", { bg = colors.gray, fg = colors.red, onClick = function() player:command { op = "stop" } end })

    -- Fortschritt (anklicken = spulen)
    local bx, bw = x + 1, W - x - 12
    if bw > 2 then
        local frac = (dur and dur > 0) and clamp(pos / dur, 0, 1) or 0
        local filled = math.floor(frac * bw + 0.5)
        screen:fill(bx, y2, bw, 1, colors.black, "\140", colors.gray)
        screen:fill(bx, y2, filled, 1, colors.lime, " ")
        screen:region(bx, y2, bw, 1, { onClick = function(cx)
            if dur and dur > 0 and #player.queue > 0 then
                player:command { op = "seek", pos = (cx - bx) / bw * dur }
            end
        end })
    end

    -- Lautstärke
    local vx = W - 10
    local function vol(d)
        cfg.volume = clamp(math.floor((cfg.volume + d) * 10 + 0.5) / 10, 0, eq.MAX_VOLUME)
        save()
    end
    vx = screen:button(vx, y2, "-", { bg = colors.gray, onClick = function() vol(-0.1) end })
    -- über 100%: orange (Verstärkung mit Limiter), rot wenn der Limiter gerade stark arbeitet
    local vcol = cfg.volume > 1 and (player.limiting and colors.red or colors.orange) or colors.white
    screen:text(vx, y2, ("%4d%%"):format(math.floor(cfg.volume * 100 + 0.5)), vcol, colors.gray)
    screen:button(vx + 5, y2, "+", { bg = colors.gray, onClick = function() vol(0.1) end })
    screen:region(W - 10, y2, 11, 1, { onScroll = function(dir) vol(-dir * 0.05) end })
end

local function draw()
    W, H = screen.parent.getSize()
    screen:begin(colors.black)
    W, H = screen.w, screen.h
    drawHeader()
    if S.tab == "room" then drawRoomTab()
    elseif S.tab == "sounds" then drawSoundsTab()
    elseif S.tab == "eq" then drawEqTab()
    else drawOptionsTab() end
    drawPlayer()
    screen:finish()
end

------------------------------------------------------------------------------------------------
-- Ereignisse
------------------------------------------------------------------------------------------------

local function onKey(key)
    if key == keys.space then
        if #player.queue > 0 then player:command { op = "toggle" } end
    elseif key == keys.escape then
        S.selSpeaker, S.selGroup = nil, nil
    elseif key == keys.tab then
        for i, tab in ipairs(TABS) do
            if tab.id == S.tab then
                S.tab = TABS[i % #TABS + 1].id
                break
            end
        end
    elseif S.tab == "room" then
        local g = S.selGroup and room.groupById(cfg, S.selGroup)
        if g and key == keys.up then nudge(g, 0, -1)
        elseif g and key == keys.down then nudge(g, 0, 1)
        elseif g and key == keys.left then nudge(g, -1, 0)
        elseif g and key == keys.right then nudge(g, 1, 0)
        elseif key == keys.delete or key == keys.backspace then
            if S.selSpeaker then
                room.removeSpeaker(cfg, S.selSpeaker)
                S.selSpeaker = nil
                changed()
            elseif S.selGroup then
                local g = room.groupById(cfg, S.selGroup)
                if g then room.deleteGroup(cfg, g) end
                S.selGroup = nil
                changed()
            end
        end
    end
end

local REDRAW = {
    mouse_click = true, mouse_drag = true, mouse_up = true, mouse_scroll = true, key = true,
    waiste_redraw = true, peripheral = true, peripheral_detach = true, term_resize = true,
}

local function uiLoop()
    local timer = os.startTimer(0.5)
    draw()
    while true do
        local ev = table.pack(os.pullEvent())
        local e = ev[1]
        if e == "timer" and ev[2] == timer then
            timer = os.startTimer(player.status == "playing" and 0.5 or 1)
            draw()
        elseif REDRAW[e] then
            if e == "mouse_click" then
                S.pressed = nil
                local r = screen:hit(ev[3], ev[4], "onClick")
                if r then r.onClick(ev[3], ev[4], ev[2]) end
            elseif e == "mouse_drag" then
                if S.pressed then
                    S.drag = S.pressed
                    local c, r = regionAt(ev[3], ev[4])
                    S.hover = c and { c, r } or nil
                end
            elseif e == "mouse_up" then
                if S.drag and S.tab == "room" then
                    local c, r = regionAt(ev[3], ev[4])
                    if c then
                        local bx, bz = pickBlock(c, r, S.drag)
                        if bx then drop(S.drag, bx, bz) else toast("Da ist kein Platz", colors.orange) end
                    end
                end
                S.drag, S.pressed, S.hover = nil, nil, nil
            elseif e == "mouse_scroll" then
                local r = screen:hit(ev[3], ev[4], "onScroll")
                if r then r.onScroll(ev[2], ev[3], ev[4]) end
            elseif e == "key" then
                onKey(ev[2])
            elseif e == "peripheral" or e == "peripheral_detach" then
                scanSpeakers()
                player.dirty = true
            end
            if S.quit then return end
            draw()
        end
        if S.quit then return end
    end
end

--- Hintergrundaufgaben (Downloads), damit die Oberfläche nicht hängt.
local function worker()
    while true do
        if #S.jobs == 0 then os.pullEvent("waiste_job") end
        local name = table.remove(S.jobs, 1)
        if name == "library" or name == "library_api" then
            S.libStatus = "Lade Sounds..."
            redraw()
            local st = updater.loadState()
            local ok, tracks, status = pcall(library.load, st.repo, st.branch, cfg.custom,
                { api = name == "library_api" })
            if ok then
                S.tracks, S.libStatus = tracks, status
            else
                S.libStatus = "Fehler: " .. tostring(tracks)
            end
            redraw()
        elseif name == "check" then
            S.updateStatus = "Suche nach Updates..."
            redraw()
            local info, err = updater.check()
            S.updateInfo = info
            if not info then
                S.updateStatus = "Fehler: " .. tostring(err)
            elseif info.any then
                local parts = {}
                if info.core.update then parts[#parts + 1] = "Waiste " .. tostring(info.core.latest) end
                for _, a in pairs(info.apps) do
                    if a.update then parts[#parts + 1] = a.name .. " " .. tostring(a.latest) end
                end
                S.updateStatus = "Update verfügbar: " .. table.concat(parts, ", ")
            else
                S.updateStatus = "Alles aktuell."
            end
            redraw()
        elseif name == "update" or name == "reinstall" then
            player:command { op = "stop" }
            local ok, err = updater.install({ APP_ID }, {
                force = name == "reinstall",
                log = function(msg)
                    S.updateStatus = msg
                    redraw()
                end,
            })
            if ok then
                S.updateStatus = "Fertig - starte neu..."
                redraw()
                sleep(0.5)
                S.quit = "restart"
                redraw()
            else
                S.updateStatus = "Fehler: " .. tostring(err)
                redraw()
            end
        end
    end
end

------------------------------------------------------------------------------------------------
-- Start
------------------------------------------------------------------------------------------------

scanSpeakers()
job("library")
job("check")

local ok, err = pcall(parallel.waitForAny, uiLoop, function() player:run() end, worker, function()
    visual:run(function() return cfg.screen ~= false end, function(g)
        testGroup(g)
        redraw()
    end)
end)
player:stopSpeakers()
save()

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)

if not ok then error(err, 0) end
if S.quit == "restart" then return "restart" end
