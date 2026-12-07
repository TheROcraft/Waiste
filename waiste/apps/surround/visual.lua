--- Live-Anzeige auf Full-Res Screens / LED-Panels von CC: Infrastructure.
--
-- Zeigt den Raum von oben: Wände (vorne orange), Hörer, alle Speaker-Gruppen in ihrer Kanalfarbe.
-- Während der Wiedergabe leuchten die Gruppen je nach Lautstärke, und ein Pfeil am Hörer zeigt,
-- aus welcher Richtung der Ton gerade kommt. Beim Speaker-Test blinkt die getestete Gruppe.
-- Alles wird an die Pixelgröße jedes Bildschirms angepasst. Antippen einer Gruppe = Testton.

local room = require "apps.surround.room"
local ui = require "core.ui"

local Visual = {}
Visual.__index = Visual

local TYPES = { fullres_screen = true, led_panel = true }

--- Kanalfarben als 0xRRGGBB
local RGB = {
    left = 0x3B82F6, right = 0xEF4444, center = 0x22C55E, lfe = 0xA855F7,
    side_left = 0x06B6D4, side_right = 0xF59E0B, rear_left = 0x93C5FD, rear_right = 0xF9A8D4,
    mono = 0xA16207,
}
local BG, FLOOR, GRID, WALL, FRONT = 0x0B0F17, 0x161C27, 0x1E2633, 0x6B7280, 0xF97316
local TEXT, DIM, LISTENER, ARROW = 0xE5E7EB, 0x6B7280, 0xFACC15, 0xFFFFFF

local function scaleColor(c, f)
    local r = math.floor(c / 65536) % 256
    local g = math.floor(c / 256) % 256
    local b = c % 256
    local function m(v) return math.max(0, math.min(255, math.floor(v * f + 0.5))) end
    return m(r) * 65536 + m(g) * 256 + m(b)
end

local function mix(a, b, f)
    local function ch(c, s) return math.floor(c / s) % 256 end
    local out = 0
    for _, s in ipairs({ 65536, 256, 1 }) do
        out = out + math.floor(ch(a, s) * (1 - f) + ch(b, s) * f + 0.5) * s
    end
    return out
end

------------------------------------------------------------------------------------------------
-- 3x5-Pixelschrift
------------------------------------------------------------------------------------------------

local GLYPHS = {
    A = "010101111101101", B = "110101110101110", C = "011100100100011", D = "110101101101110",
    E = "111100110100111", F = "111100110100100", G = "011100101101011", H = "101101111101101",
    I = "111010010010111", J = "001001001101010", K = "101101110101101", L = "100100100100111",
    M = "101111111101101", N = "110101101101101", O = "010101101101010", P = "110101110100100",
    Q = "010101101110011", R = "110101110101101", S = "011100010001110", T = "111010010010010",
    U = "101101101101111", V = "101101101101010", W = "101101111111101", X = "101101010101101",
    Y = "101101010010010", Z = "111001010100111",
    ["0"] = "111101101101111", ["1"] = "010110010010111", ["2"] = "110001010100111", ["3"] = "110001010001110",
    ["4"] = "101101111001001", ["5"] = "111100110001110", ["6"] = "011100111101111", ["7"] = "111001010010010",
    ["8"] = "111101111101111", ["9"] = "111101111001110",
    [":"] = "000010000010000", ["/"] = "001001010100100", ["-"] = "000000111000000", ["."] = "000000000000010",
    ["%"] = "101001010100101", ["("] = "010100100100010", [")"] = "010001001001010", ["!"] = "010010010000010",
    ["+"] = "000010111010000", ["_"] = "000000000000111", [","] = "000000000010100", ["'"] = "010010000000000",
    ["?"] = "110001010000010", ["&"] = "010101010101011",
}

local function upper(s)
    s = ui.latin(s)
    s = s:gsub("\196", "AE"):gsub("\214", "OE"):gsub("\220", "UE"):gsub("\228", "AE"):gsub("\246", "OE")
        :gsub("\252", "UE"):gsub("\223", "SS")
    return s:upper()
end

------------------------------------------------------------------------------------------------
-- Ein Bildschirm
------------------------------------------------------------------------------------------------

local Screen = {}
Screen.__index = Screen

local function newScreen(name)
    return setmetatable({ name = name, p = peripheral.wrap(name), cells = {}, dirty = true }, Screen)
end

function Screen:call(method, ...)
    local fn = self.p[method]
    if not fn then return false end
    local ok, a, b = pcall(fn, ...)
    if not ok then
        self.error = a
        return false
    end
    return true, a, b
end

function Screen:rect(x, y, w, h, c)
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if x < 1 then w, x = w + x - 1, 1 end
    if y < 1 then h, y = h + y - 1, 1 end
    if x + w - 1 > self.w then w = self.w - x + 1 end
    if y + h - 1 > self.h then h = self.h - y + 1 end
    if w <= 0 or h <= 0 then return end
    self:call("fillRect", x, y, w, h, c)
end

--- Gefüllter Kreis aus waagrechten Streifen.
function Screen:disc(cx, cy, r, c)
    if r < 1 then
        self:rect(cx - 0.5, cy - 0.5, 1, 1, c)
        return
    end
    local rr = r * r
    local y0 = math.floor(cy - r)
    for y = y0, math.ceil(cy + r) do
        local dy = y + 0.5 - cy
        if dy * dy <= rr then
            local dx = math.sqrt(rr - dy * dy)
            self:rect(math.floor(cx - dx + 0.5), y, math.max(1, math.floor(2 * dx + 0.5)), 1, c)
        end
    end
end

--- Text in der Pixelschrift. size = Pixel pro Schrift-Pixel.
function Screen:text(x, y, s, size, c)
    s = upper(s)
    for i = 1, #s do
        local g = GLYPHS[s:sub(i, i)]
        if g then
            for row = 0, 4 do
                local col = 0
                while col < 3 do
                    if g:sub(row * 3 + col + 1, row * 3 + col + 1) == "1" then
                        local run = 1
                        while col + run < 3 and g:sub(row * 3 + col + run + 1, row * 3 + col + run + 1) == "1" do run = run + 1 end
                        self:rect(x + col * size, y + row * size, run * size, size, c)
                        col = col + run
                    else
                        col = col + 1
                    end
                end
            end
        end
        x = x + 4 * size
    end
end

local function textWidth(s, size) return #upper(s) * 4 * size - size end

------------------------------------------------------------------------------------------------
-- Visual
------------------------------------------------------------------------------------------------

function Visual.new(cfg, player)
    return setmetatable({ cfg = cfg, player = player, screens = {}, layoutKey = nil }, Visual)
end

function Visual:scan()
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
        local ok = false
        for t in pairs(TYPES) do
            if peripheral.hasType and peripheral.hasType(name, t) then ok = true end
        end
        if not peripheral.hasType and TYPES[peripheral.getType(name)] then ok = true end
        if ok then found[name] = self.screens[name] or newScreen(name) end
    end
    self.screens = found
    for _, s in pairs(found) do s.dirty = true end
end

function Visual:count()
    local n = 0
    for _ in pairs(self.screens) do n = n + 1 end
    return n
end

--- Layout für einen Bildschirm berechnen (Raum so groß wie möglich, Blöcke quadratisch).
function Visual:layout(s)
    local ok, w, h = s:call("getSize")
    if not ok or not w then return false end
    s.w, s.h = w, h
    local cfg = self.cfg
    local short = math.min(w, h)
    s.font = math.max(1, math.floor(short / 90))
    local header = (h >= 48 and w >= 128) and (9 * s.font) or 0
    local footer = (h >= 32) and (2 * s.font + 3) or 0
    s.header, s.footer = header, footer
    local margin = math.max(2, math.floor(short / 40))
    local availW = w - 2 * margin
    local availH = h - header - footer - 2 * margin
    local b = math.min(availW / cfg.room.w, availH / cfg.room.l)
    s.b = math.max(0.5, b)
    local rw, rh = cfg.room.w * s.b, cfg.room.l * s.b
    s.rx = math.floor((w - rw) / 2) + 1
    s.ry = header + margin + math.floor((availH - rh) / 2) + 1
    s.rw, s.rh = rw, rh
    -- Pixelgeometrie für den Kachel-Hintergrund (gleiche Rundung wie Screen:rect)
    local function r(v) return math.floor(v + 0.5) end
    local geo = { x1 = r(s.rx), y1 = r(s.ry), gridX = {}, gridY = {}, t = math.max(1, math.floor(s.b / 4)) }
    geo.x2 = geo.x1 + r(rw) - 1
    geo.y2 = geo.y1 + r(rh) - 1
    if s.b >= 6 then
        for x = 1, cfg.room.w - 1 do geo.gridX[r(s.rx + x * s.b)] = true end
        for z = 1, cfg.room.l - 1 do geo.gridY[r(s.ry + z * s.b)] = true end
    end
    local function wall(side) return cfg.front == side and FRONT or WALL end
    geo.north, geo.south, geo.west, geo.east = wall("north"), wall("south"), wall("west"), wall("east")
    s.geo = geo
    s.shown, s.cache, s.cacheSize = {}, {}, 0
    return true
end

--- Mittelpunkt eines Blocks in Pixeln.
function Visual:pos(s, x, z)
    return s.rx + (x - 0.5) * s.b, s.ry + (z - 0.5) * s.b
end

--- Wie groß darf das Feld einer Gruppe / des Hörers sein, ohne Nachbarn zu überdecken?
function Visual:sizes()
    local cfg = self.cfg
    local pts = { { x = cfg.listener.x, z = cfg.listener.z, listener = true } }
    for _, g in ipairs(cfg.groups) do pts[#pts + 1] = { x = g.x, z = g.z, g = g } end
    local minD = {}
    for i, a in ipairs(pts) do
        local m = math.huge
        for j, b in ipairs(pts) do
            if i ~= j then m = math.min(m, math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)) end
        end
        minD[i] = m
    end
    local out = {}
    for i, p in ipairs(pts) do
        -- Radius in Blöcken: höchstens halber Abstand zum nächsten Nachbarn
        local r = math.max(0.45, math.min(1.6, minD[i] / 2 - 0.02))
        out[p.listener and "listener" or p.g] = r
    end
    return out
end

function Visual:drawStatic(s)
    local cfg = self.cfg
    s:call("clear", BG)
    -- Boden mit Blockraster
    s:rect(s.geo.x1, s.geo.y1, s.geo.x2 - s.geo.x1 + 1, s.geo.y2 - s.geo.y1 + 1, FLOOR)
    if s.b >= 6 then
        for x = 1, cfg.room.w - 1 do s:rect(s.rx + x * s.b, s.ry, 1, s.rh, GRID) end
        for z = 1, cfg.room.l - 1 do s:rect(s.rx, s.ry + z * s.b, s.rw, 1, GRID) end
    end
    -- Wände
    local t = s.geo.t
    local function wall(side) return cfg.front == side and FRONT or WALL end
    local g = s.geo
    local ww, hh = g.x2 - g.x1 + 1, g.y2 - g.y1 + 1
    s:rect(g.x1 - t, g.y1, t, hh, wall("west"))
    s:rect(g.x2 + 1, g.y1, t, hh, wall("east"))
    s:rect(g.x1 - t, g.y1 - t, ww + 2 * t, t, wall("north"))
    s:rect(g.x1 - t, g.y2 + 1, ww + 2 * t, t, wall("south"))
    if s.header > 0 then
        s:text(3 * s.font, 2 * s.font, "Waiste Surround", s.font, DIM)
    end
    s.shown = {}
    s.titleKey, s.footKey = nil, nil
end

------------------------------------------------------------------------------------------------
-- Kacheln: Gruppen und Hörer werden als fertiges Bild (blit) gezeichnet und zwischengespeichert.
-- Das spart sehr viele Einzelbefehle an den Bildschirm.
------------------------------------------------------------------------------------------------

local byteCache = {}
local function bytes(c)
    local s = byteCache[c]
    if not s then
        s = string.char(math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256)
        byteCache[c] = s
    end
    return s
end

--- Hintergrundfarbe eines Pixels (Boden, Raster, Wand oder außen).
function Visual:bgAt(s, px, py)
    local g = s.geo
    if px >= g.x1 and px <= g.x2 and py >= g.y1 and py <= g.y2 then
        if g.gridX[px] or g.gridY[py] then return GRID end
        return FLOOR
    end
    if px >= g.x1 - g.t and px <= g.x2 + g.t and py >= g.y1 - g.t and py <= g.y2 + g.t then
        if py < g.y1 then return g.north end
        if py > g.y2 then return g.south end
        if px < g.x1 then return g.west end
        return g.east
    end
    return BG
end

--- Pixelmaske für Text (Schlüssel y * 100000 + x -> true), linke obere Ecke bei (x, y).
local function textMask(mask, x, y, text, size)
    text = upper(text)
    for i = 1, #text do
        local g = GLYPHS[text:sub(i, i)]
        if g then
            for row = 0, 4 do
                for col = 0, 2 do
                    if g:sub(row * 3 + col + 1, row * 3 + col + 1) == "1" then
                        for yy = 0, size - 1 do
                            for xx = 0, size - 1 do
                                mask[(math.floor(y) + row * size + yy) * 100000 + math.floor(x) + col * size + xx] = true
                            end
                        end
                    end
                end
            end
        end
        x = x + 4 * size
    end
end

--- Rastert eine Kachel. shapes: { kind = "disc"|"seg"|"mask", ... , color }, unten zuerst.
function Visual:raster(s, x0, y0, w, h, shapes)
    local out = {}
    local n = 0
    for py = y0, y0 + h - 1 do
        local fy = py + 0.5
        for px = x0, x0 + w - 1 do
            local fx = px + 0.5
            local c = nil
            for i = #shapes, 1, -1 do
                local sh = shapes[i]
                local hit
                if sh.kind == "disc" then
                    local dx, dy = fx - sh.x, fy - sh.y
                    hit = dx * dx + dy * dy <= sh.rr
                elseif sh.kind == "seg" then
                    local vx, vy = sh.x2 - sh.x1, sh.y2 - sh.y1
                    local len2 = vx * vx + vy * vy
                    local tt = len2 > 0 and ((fx - sh.x1) * vx + (fy - sh.y1) * vy) / len2 or 0
                    if tt < 0 then tt = 0 elseif tt > 1 then tt = 1 end
                    local dx, dy = fx - (sh.x1 + tt * vx), fy - (sh.y1 + tt * vy)
                    hit = dx * dx + dy * dy <= sh.ww
                else
                    hit = sh.mask[py * 100000 + px]
                end
                if hit then
                    c = sh.color
                    break
                end
            end
            n = n + 1
            out[n] = bytes(c or self:bgAt(s, px, py))
        end
    end
    return table.concat(out)
end

--- Zeichnet eine Kachel (mit Zwischenspeicher). Der Bereich wird auf die Raumfläche begrenzt.
function Visual:tile(s, id, key, cx, cy, R, build)
    local g = s.geo
    local x0, y0 = math.floor(cx - R), math.floor(cy - R)
    local x1, y1 = math.ceil(cx + R), math.ceil(cy + R)
    x0, y0 = math.max(x0, g.x1 - g.t, 1), math.max(y0, g.y1 - g.t, 1)
    x1, y1 = math.min(x1, g.x2 + g.t, s.w), math.min(y1, g.y2 + g.t, s.h)
    local w, h = x1 - x0 + 1, y1 - y0 + 1
    if w <= 0 or h <= 0 then return end
    local full = key .. "|" .. x0 .. "," .. y0 .. "," .. w .. "," .. h
    if s.shown[id] == full then return end
    local data = s.cache[full]
    if not data then
        data = self:raster(s, x0, y0, w, h, build())
        s.cacheSize = (s.cacheSize or 0) + 1
        if s.cacheSize > 400 then
            s.cache, s.cacheSize = {}, 0
        end
        s.cache[full] = data
    end
    -- alte Kachel an anderer Stelle (Gruppe verschoben) wird über das Layout neu gezeichnet
    s:call("blit", x0, y0, w, data)
    s.shown[id] = full
end

function Visual:drawGroup(s, g, radius, level, testing, blink)
    local cfg = self.cfg
    local channel = room.channelOf(cfg, g)
    local base = RGB[channel] or 0x888888
    local cx, cy = self:pos(s, g.x, g.z)
    local R = radius * s.b
    local state = testing and (blink and "T1" or "T0") or (level and ("L%.1f"):format(level) or "idle")
    local key = ("g%s|%s|%d|%.1f"):format(channel, state, #g.speakers, R)
    self:tile(s, g, key, cx, cy, R, function()
        local shapes = {}
        local function disc(r, c) shapes[#shapes + 1] = { kind = "disc", x = cx, y = cy, rr = r * r, color = c } end
        if testing then
            disc(R, blink and 0xFFFFFF or LISTENER)
            disc(R * 0.55, base)
        elseif level then
            local lv = math.max(0, math.min(1, level))
            disc(R * (0.55 + 0.45 * lv), scaleColor(base, 0.35 + 0.65 * lv))
            disc(R * 0.5, mix(base, 0xFFFFFF, lv * 0.6))
        else
            disc(R * 0.75, scaleColor(base, 0.55))
            disc(R * 0.5, base)
        end
        local mask = {}
        local label = room.channels[channel] and room.channels[channel].short:gsub(" ", "") or "?"
        local fs = math.max(1, math.floor(R * 0.5 / 5))
        if R >= 6 then
            textMask(mask, cx - textWidth(label, fs) / 2, cy - 2.5 * fs, label, fs)
            shapes[#shapes + 1] = { kind = "mask", mask = mask, color = 0x000000 }
        end
        if #g.speakers > 1 and R >= 10 then
            local m2 = {}
            local n = tostring(#g.speakers)
            textMask(m2, cx + R * 0.55, cy + R * 0.55 - 5 * fs, n, fs)
            shapes[#shapes + 1] = { kind = "mask", mask = m2, color = TEXT }
        end
        return shapes
    end)
end

--- Hörer mit Blickrichtung und Pfeil, aus welcher Richtung der Ton kommt.
function Visual:drawListener(s, radius, angle, strength)
    local cfg = self.cfg
    local cx, cy = self:pos(s, cfg.listener.x, cfg.listener.z)
    local R = radius * s.b
    local key = ("L%s|%s|%.1f|%.1f"):format(cfg.front, tostring(angle), strength or 0, R)
    self:tile(s, "listener", key, cx, cy, R, function()
        local shapes = {}
        local head = math.max(1, R * 0.32)
        local f = room.fronts[cfg.front] or room.fronts.north
        local nose = math.max(0.8, head * 0.4)
        shapes[#shapes + 1] = { kind = "disc", x = cx + f.dx * head, y = cy + f.dz * head, rr = nose * nose, color = FRONT }
        shapes[#shapes + 1] = { kind = "disc", x = cx, y = cy, rr = head * head, color = LISTENER }
        if angle and strength and strength > 0 then
            local dx, dy = math.cos(angle), math.sin(angle)
            local len = R * (0.45 + 0.5 * math.min(1, strength))
            local ex, ey = cx + dx * len, cy + dy * len
            local thick = math.max(0.7, R / 14)
            shapes[#shapes + 1] = { kind = "seg", x1 = cx, y1 = cy, x2 = ex, y2 = ey, ww = thick * thick, color = ARROW }
            local tip = math.max(1.2, thick * 2.2)
            shapes[#shapes + 1] = { kind = "disc", x = ex, y = ey, rr = tip * tip, color = ARROW }
        end
        return shapes
    end)
end

function Visual:drawHeader(s, title, sub)
    if s.header <= 0 then return end
    local key = title .. "|" .. sub
    if s.titleKey == key then return end
    s.titleKey = key
    local fs = s.font
    local x = 3 * fs + textWidth("Waiste Surround", fs) + 6 * fs
    s:rect(x, 1, s.w - x + 1, s.header - 1, BG)
    local maxChars = math.floor((s.w - x - textWidth(sub, fs) - 6 * fs) / (4 * fs))
    if maxChars > 3 then
        local t = upper(title)
        if #t > maxChars then t = t:sub(1, maxChars - 2) .. ".." end
        s:text(x, 2 * fs, t, fs, TEXT)
    end
    s:text(s.w - textWidth(sub, fs) - 3 * fs, 2 * fs, sub, fs, DIM)
end

function Visual:drawFooter(s, frac)
    if s.footer <= 0 then return end
    local key = ("%.3f"):format(frac or -1)
    if s.footKey == key then return end
    s.footKey = key
    local y = s.h - s.footer + 2
    s:rect(1, y, s.w, s.footer - 1, BG)
    if frac then
        local w = s.w - 6 * s.font
        s:rect(3 * s.font, y, w, 2 * s.font, GRID)
        s:rect(3 * s.font, y, math.floor(w * frac + 0.5), 2 * s.font, 0x22C55E)
    end
end

--- Zeichnet ein Frame auf alle Bildschirme.
function Visual:frame(clock)
    local cfg, player = self.cfg, self.player
    -- Layout geändert? (Raumgröße, Gruppen, Hörer, Vorne)
    local parts = { cfg.room.w, cfg.room.l, cfg.listener.x, cfg.listener.z, cfg.front }
    for _, g in ipairs(cfg.groups) do parts[#parts + 1] = g.id .. "@" .. g.x .. "," .. g.z end
    local layoutKey = table.concat(parts, ";")
    if layoutKey ~= self.layoutKey then
        self.layoutKey = layoutKey
        for _, s in pairs(self.screens) do s.dirty = true end
    end

    local levels = player:currentLevels()
    local testing = player.testing
    local blink = math.floor(clock * 4) % 2 == 0
    local sizes = self:sizes()

    -- Richtung, aus der der Ton kommt (Bass zählt nicht, der ist ungerichtet)
    local sx, sz, sum = 0, 0, 0
    if levels or testing then
        for _, g in ipairs(cfg.groups) do
            local lv = testing and (g.id == testing and 1 or 0) or (levels[g.id] or 0)
            local dx, dz = g.x - cfg.listener.x, g.z - cfg.listener.z
            local d = math.sqrt(dx * dx + dz * dz)
            if d > 0 and room.channelOf(cfg, g) ~= "lfe" and lv > 0 then
                local w = lv * lv
                sx, sz, sum = sx + dx / d * w, sz + dz / d * w, sum + w
            end
        end
    end
    local strength, angle = 0, nil
    if sum > 0 then
        local m = math.sqrt(sx * sx + sz * sz)
        strength = m / sum
        if m > 0 then
            -- auf 16 Richtungen runden (weniger Neuzeichnen)
            local a = math.atan2 and math.atan2(sz, sx) or math.atan(sz, sx)
            angle = math.floor(a / (math.pi / 8) + 0.5) * (math.pi / 8)
        end
    end

    local track = player:current()
    local title, sub = "", ""
    if player.status == "testing" then
        local g = testing and room.groupById(cfg, testing)
        title = "Test: " .. (g and room.channels[room.channelOf(cfg, g)].name or "Speaker")
    elseif track and player.status ~= "stopped" then
        title = track.name
        sub = ui.formatTime(player:position()) .. " / " .. ui.formatTime(player:duration())
    else
        title = "Bereit"
    end
    local dur = player:duration()
    local frac = (dur and dur > 0 and player.status ~= "stopped" and player.status ~= "testing") and math.min(1, player:position() / dur) or nil

    for name, s in pairs(self.screens) do
        if s.dirty then
            s.dirty = false
            if self:layout(s) then
                self:drawStatic(s)
                s.listenerKey, s.listenerCell = nil, nil
            end
        end
        if s.w then
            for _, g in ipairs(cfg.groups) do
                local lv = levels and (levels[g.id] or 0) or nil
                self:drawGroup(s, g, sizes[g] or 0.5, lv and math.floor(lv * 10 + 0.5) / 10, testing == g.id, blink)
            end
            self:drawListener(s, sizes.listener or 0.5, angle, math.floor(strength * 5 + 0.5) / 5)
            self:drawHeader(s, title, sub)
            self:drawFooter(s, frac and math.floor(frac * 200) / 200)
        end
    end
end

--- Antippen: Gruppe unter dem Finger testen.
function Visual:touch(name, x, y, onTest)
    local s = self.screens[name]
    if not s or not s.b then return end
    local sizes = self:sizes()
    for _, g in ipairs(self.cfg.groups) do
        local cx, cy = self:pos(s, g.x, g.z)
        local R = math.max((sizes[g] or 0.5) * s.b, 3)
        if (x - cx) ^ 2 + (y - cy) ^ 2 <= R * R then
            onTest(g)
            return
        end
    end
end

--- Coroutine: zeichnet ca. 6 Bilder pro Sekunde, solange Bildschirme da sind.
function Visual:run(enabled, onTest)
    self:scan()
    self.player.meterOn = true
    local timer = os.startTimer(0.1)
    while true do
        local ev, a, b, c = os.pullEvent()
        if ev == "timer" and a == timer then
            if enabled() and next(self.screens) then
                local ok, err = pcall(self.frame, self, os.clock())
                if not ok then self.lastError = err end
            end
            timer = os.startTimer(0.16)
        elseif ev == "peripheral" or ev == "peripheral_detach" then
            self:scan()
        elseif ev == "screen_resize" then
            if self.screens[a] then self.screens[a].dirty = true end
        elseif ev == "screen_touch" then
            if enabled() then self:touch(a, b, c, onTest) end
        elseif ev == "waiste_visual_reset" then
            for _, s in pairs(self.screens) do s.dirty = true end
        end
    end
end

return Visual
