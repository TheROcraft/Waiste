--- Raum-Modell: Raumgröße, Hörerposition, Speaker-Gruppen und automatische Kanalzuweisung.
--
-- Koordinaten: x = 1..Breite (links -> rechts auf dem Bildschirm),
--              z = 1..Länge  (oben -> unten auf dem Bildschirm). Oben = Norden.
-- Eine Gruppe steht auf genau einem Feld und kann mehrere Speaker enthalten (z.B. 4 Speaker
-- übereinander in der Wand). Alle Speaker einer Gruppe spielen denselben Kanal.

local room = {}

--- Alle Kanäle mit Kurzname (2 Zeichen), Langname und Farbe.
room.channels = {
    left       = { short = "FL", tiny = "L", name = "Vorne links",       color = colors.blue },
    right      = { short = "FR", tiny = "R", name = "Vorne rechts",      color = colors.red },
    center     = { short = "C ", tiny = "C", name = "Center",            color = colors.green },
    lfe        = { short = "SW", tiny = "B", name = "Subwoofer (LFE)",   color = colors.purple },
    side_left  = { short = "SL", tiny = "S", name = "Seite links",       color = colors.cyan },
    side_right = { short = "SR", tiny = "S", name = "Seite rechts",      color = colors.orange },
    rear_left  = { short = "RL", tiny = "H", name = "Hinten links",      color = colors.lightBlue },
    rear_right = { short = "RR", tiny = "H", name = "Hinten rechts",     color = colors.pink },
    mono       = { short = "MO", tiny = "M", name = "Mono (alle Kanäle)", color = colors.brown },
}

--- Reihenfolge für Menüs und den Speaker-Test (einmal im Uhrzeigersinn um den Hörer).
room.order = { "left", "center", "right", "side_right", "rear_right", "rear_left", "side_left", "lfe", "mono" }

--- Frequenzbereiche, die die Advanced Speaker können (Trennfrequenz fest 120 Hz in der Mod).
room.modes = {
    full = { name = "Vollbereich", short = "Voll", hint = "alle Frequenzen" },
    low  = { name = "Subwoofer",   short = "Sub",  hint = "nur Bass < 120 Hz" },
    high = { name = "Hochtöner",   short = "Hoch", hint = "nur > 120 Hz" },
}
room.modeOrder = { "full", "low", "high" }

room.fronts = {
    north = { name = "Nord", dx = 0,  dz = -1, arrow = "\24" },
    east  = { name = "Ost",  dx = 1,  dz = 0,  arrow = "\26" },
    south = { name = "Süd",  dx = 0,  dz = 1,  arrow = "\25" },
    west  = { name = "West", dx = -1, dz = 0,  arrow = "\27" },
}
room.frontOrder = { "north", "east", "south", "west" }

room.MAX_SIZE = 64

local atan2 = math.atan2 or math.atan

--- Winkel einer Position relativ zum Hörer: 0 = vorne, +90 = rechts, -90 = links, ±180 = hinten.
function room.angle(cfg, x, z)
    local f = room.fronts[cfg.front] or room.fronts.north
    local rx, rz = -f.dz, f.dx -- "rechts" = Blickrichtung im Uhrzeigersinn gedreht
    local dx, dz = x - cfg.listener.x, z - cfg.listener.z
    if dx == 0 and dz == 0 then return nil end
    local forward = dx * f.dx + dz * f.dz
    local right = dx * rx + dz * rz
    return math.deg(atan2(right, forward))
end

--- Welcher Kanal passt zur Position einer Gruppe?
function room.autoChannel(cfg, g)
    local a = room.angle(cfg, g.x, g.z)
    if not a then return "center" end
    local abs = math.abs(a)
    if abs <= 20 then return "center" end
    local side = a > 0 and "right" or "left"
    if abs <= 70 then return side end
    if abs <= 115 then return "side_" .. side end
    return "rear_" .. side
end

--- Der tatsächlich benutzte Kanal einer Gruppe.
function room.channelOf(cfg, g)
    if g.channel and g.channel ~= "auto" then return g.channel end
    if g.mode == "low" then return "lfe" end -- "Das ist ein Subwoofer" -> spielt den Bass-Kanal
    return room.autoChannel(cfg, g)
end

function room.hasSub(cfg)
    for _, g in ipairs(cfg.groups) do
        if room.channelOf(cfg, g) == "lfe" then return true end
    end
    return false
end

--- Der tatsächlich benutzte Frequenzbereich einer Gruppe ("full", "low" oder "high").
function room.modeOf(cfg, g)
    if g.mode and g.mode ~= "auto" then return g.mode end
    if room.channelOf(cfg, g) == "lfe" then return "low" end
    if cfg.crossover and room.hasSub(cfg) then return "high" end
    return "full"
end

function room.groupAt(cfg, x, z)
    for _, g in ipairs(cfg.groups) do
        if g.x == x and g.z == z then return g end
    end
end

--- Alle Gruppen in einem Rechteck (für das verkleinerte Raster).
function room.groupsIn(cfg, x1, x2, z1, z2)
    local list = {}
    for _, g in ipairs(cfg.groups) do
        if g.x >= x1 and g.x <= x2 and g.z >= z1 and g.z <= z2 then list[#list + 1] = g end
    end
    return list
end

function room.groupById(cfg, id)
    for _, g in ipairs(cfg.groups) do
        if g.id == id then return g end
    end
end

--- Gruppe, in der ein Speaker steckt.
function room.groupOf(cfg, name)
    for _, g in ipairs(cfg.groups) do
        for i, n in ipairs(g.speakers) do
            if n == name then return g, i end
        end
    end
end

--- Welche Speaker einer Gruppe spielen wirklich?
-- Standard ("one"): nur einer (der mittlere). Gestapelte Speaker stehen fast an derselben Stelle;
-- spielen alle dasselbe, wird die Seite viel lauter, es kann hohl klingen und Minecraft kann nur
-- 8 Speaker gleichzeitig abspielen. "all": alle spielen.
function room.activeSpeakers(g, isOnline)
    local online = {}
    for _, n in ipairs(g.speakers) do
        if not isOnline or isOnline(n) then online[#online + 1] = n end
    end
    if g.play == "all" or #online <= 1 then return online end
    return { online[math.ceil(#online / 2)] }
end

--- Lautstärke-Ausgleich für den Abstand zum Hörer.
-- Minecraft macht Speaker linear leiser: Lautstärke = 1 - Abstand / Reichweite.
-- Nähere Gruppen werden so weit leiser gemacht, dass beim Hörer alle gleich laut ankommen.
-- @return Tabelle Gruppe -> Faktor (0..1), und Liste der Gruppen außer Reichweite
function room.distanceGains(cfg, range)
    local att, minAtt = {}, 1
    local outOfRange = {}
    for _, g in ipairs(cfg.groups) do
        local dx, dz = g.x - cfg.listener.x, g.z - cfg.listener.z
        local d = math.sqrt(dx * dx + dz * dz)
        local a = 1 - d / range
        if a < 0.1 then
            outOfRange[#outOfRange + 1] = g
            a = 0.1
        end
        att[g] = a
        if a < minAtt then minAtt = a end
    end
    local gains = {}
    for g, a in pairs(att) do gains[g] = minAtt / a end
    return gains, outOfRange
end

local function deleteGroup(cfg, group)
    for i, g in ipairs(cfg.groups) do
        if g == group then
            table.remove(cfg.groups, i)
            return
        end
    end
end
room.deleteGroup = deleteGroup

function room.removeSpeaker(cfg, name)
    local g, i = room.groupOf(cfg, name)
    if not g then return end
    table.remove(g.speakers, i)
    if #g.speakers == 0 then deleteGroup(cfg, g) end
end

local function newGroup(cfg, x, z)
    cfg.nextId = (cfg.nextId or 1)
    local g = { id = cfg.nextId, x = x, z = z, speakers = {}, channel = "auto", mode = "auto", volume = 1, play = "one" }
    cfg.nextId = cfg.nextId + 1
    cfg.groups[#cfg.groups + 1] = g
    return g
end

--- Setzt einen Speaker auf ein Feld. Steht dort schon eine Gruppe, kommt er dazu (übereinander).
function room.place(cfg, name, x, z)
    local old = room.groupOf(cfg, name)
    if old and old.x == x and old.z == z then return old end
    room.removeSpeaker(cfg, name)
    local g = room.groupAt(cfg, x, z) or newGroup(cfg, x, z)
    g.speakers[#g.speakers + 1] = name
    return g
end

--- Verschiebt eine Gruppe. Liegt dort schon eine, werden beide zusammengelegt.
function room.moveGroup(cfg, g, x, z)
    if g.x == x and g.z == z then return g end
    local target = room.groupAt(cfg, x, z)
    if target then
        for _, n in ipairs(g.speakers) do target.speakers[#target.speakers + 1] = n end
        deleteGroup(cfg, g)
        return target
    end
    g.x, g.z = x, z
    return g
end

local function clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi end
    return v
end

--- Nach Änderung der Raumgröße alles in den Raum zurückholen.
function room.clampAll(cfg)
    cfg.room.w = clamp(math.floor(cfg.room.w), 1, room.MAX_SIZE)
    cfg.room.l = clamp(math.floor(cfg.room.l), 1, room.MAX_SIZE)
    cfg.listener.x = clamp(cfg.listener.x, 1, cfg.room.w)
    cfg.listener.z = clamp(cfg.listener.z, 1, cfg.room.l)
    local groups = cfg.groups
    cfg.groups = {}
    for _, g in ipairs(groups) do
        local x, z = clamp(g.x, 1, cfg.room.w), clamp(g.z, 1, cfg.room.l)
        local target = room.groupAt(cfg, x, z)
        if target then
            for _, n in ipairs(g.speakers) do target.speakers[#target.speakers + 1] = n end
        else
            g.x, g.z = x, z
            cfg.groups[#cfg.groups + 1] = g
        end
    end
end

return room
