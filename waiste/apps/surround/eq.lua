--- Equalizer: Bass, Mitten, Höhen (Biquad-Filter nach dem "Audio EQ Cookbook").
--
-- Läuft in Lua auf jedem Sample, deshalb nur aktiv, wenn ein Band nicht auf 0 dB steht.
-- Damit Anheben nicht übersteuert (die Speaker schneiden über 100% hart ab), wird das ganze Signal
-- vorher um die größte Anhebung leiser gemacht. "Mehr Bass" heißt also: alles andere etwas leiser.

local eq = {}

eq.bands = {
    { id = "bass",   name = "Bass",   kind = "lowshelf",  freq = 100,  q = 0.707, hint = "unter ~150 Hz" },
    { id = "mid",    name = "Mitten", kind = "peak",      freq = 1000, q = 0.8,   hint = "um 1 kHz (Stimmen)" },
    { id = "treble", name = "Höhen",  kind = "highshelf", freq = 6000, q = 0.707, hint = "über ~5 kHz" },
}
eq.MIN, eq.MAX, eq.STEP = -12, 12, 1

eq.presets = {
    { name = "Flach",   bass = 0,  mid = 0,  treble = 0 },
    { name = "Bass+",   bass = 6,  mid = 0,  treble = 1 },
    { name = "Bass++",  bass = 10, mid = -1, treble = 2 },
    { name = "Sprache", bass = -3, mid = 4,  treble = 2 },
    { name = "Hell",    bass = 0,  mid = 0,  treble = 5 },
}

--- Koeffizienten (normalisiert auf a0 = 1).
local function coeffs(kind, freq, q, gainDb, rate)
    local A = 10 ^ (gainDb / 40)
    local w0 = 2 * math.pi * freq / rate
    local cw, sw = math.cos(w0), math.sin(w0)
    local alpha = sw / (2 * q)
    local b0, b1, b2, a0, a1, a2
    if kind == "peak" then
        b0, b1, b2 = 1 + alpha * A, -2 * cw, 1 - alpha * A
        a0, a1, a2 = 1 + alpha / A, -2 * cw, 1 - alpha / A
    elseif kind == "lowshelf" then
        local sa = 2 * math.sqrt(A) * alpha
        b0 = A * ((A + 1) - (A - 1) * cw + sa)
        b1 = 2 * A * ((A - 1) - (A + 1) * cw)
        b2 = A * ((A + 1) - (A - 1) * cw - sa)
        a0 = (A + 1) + (A - 1) * cw + sa
        a1 = -2 * ((A - 1) + (A + 1) * cw)
        a2 = (A + 1) + (A - 1) * cw - sa
    else -- highshelf
        local sa = 2 * math.sqrt(A) * alpha
        b0 = A * ((A + 1) + (A - 1) * cw + sa)
        b1 = -2 * A * ((A - 1) + (A + 1) * cw)
        b2 = A * ((A + 1) + (A - 1) * cw - sa)
        a0 = (A + 1) - (A - 1) * cw + sa
        a1 = 2 * ((A - 1) - (A + 1) * cw)
        a2 = (A + 1) - (A - 1) * cw - sa
    end
    return { b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 }
end
eq.coeffs = coeffs

--- Ist der EQ an (mindestens ein Band ungleich 0)?
function eq.active(settings)
    if not settings then return false end
    for _, b in ipairs(eq.bands) do
        if (settings[b.id] or 0) ~= 0 then return true end
    end
    return false
end

function eq.key(settings)
    local parts = {}
    for _, b in ipairs(eq.bands) do parts[#parts + 1] = tostring(settings and settings[b.id] or 0) end
    return table.concat(parts, ",")
end

local formats = {}
local function fmt(n)
    local f = formats[n]
    if not f then
        f = "<" .. ("h"):rep(n)
        formats[n] = f
    end
    return f
end

--- Erzeugt einen EQ für `channels` Kanäle. Gibt nil zurück, wenn alles auf 0 steht.
function eq.new(settings, channels, rate)
    if not eq.active(settings) then return nil end
    rate = rate or 48000
    local filters = {}
    local boost = 0
    for _, b in ipairs(eq.bands) do
        local g = settings[b.id] or 0
        if g ~= 0 then
            filters[#filters + 1] = coeffs(b.kind, b.freq, b.q, g, rate)
            if g > boost then boost = g end
        end
    end
    local self = {
        filters = filters,
        channels = channels,
        pre = 10 ^ (-boost / 20),
        state = {},
    }
    for c = 1, channels do
        self.state[c] = {}
        for i = 1, #filters do self.state[c][i] = { 0, 0, 0, 0 } end
    end
    return setmetatable(self, { __index = eq })
end

--- Filtert einen Block verschachtelter 16-Bit-Frames.
function eq:process(pcm)
    local count = self.channels
    local frames = math.floor(#pcm / (2 * count))
    local per = math.max(1, math.floor(480 / count))
    local out, res = {}, {}
    local pos, done = 1, 0
    local filters, pre = self.filters, self.pre
    local nf = #filters
    local floor = math.floor
    while done < frames do
        local n = math.min(per, frames - done)
        local total = n * count
        local vals = { string.unpack(fmt(total), pcm, pos) }
        for c = 1, count do
            local st = self.state[c]
            -- erstes Filter
            local f, s = filters[1], st[1]
            local b0, b1, b2, a1, a2 = f[1] * pre, f[2] * pre, f[3] * pre, f[4], f[5]
            local x1, x2, y1, y2 = s[1], s[2], s[3], s[4]
            for i = c, total, count do
                local x = vals[i]
                local y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2, x1, y2, y1 = x1, x, y1, y
                res[i] = y
            end
            s[1], s[2], s[3], s[4] = x1, x2, y1, y2
            -- weitere Filter
            for k = 2, nf do
                f, s = filters[k], st[k]
                b0, b1, b2, a1, a2 = f[1], f[2], f[3], f[4], f[5]
                x1, x2, y1, y2 = s[1], s[2], s[3], s[4]
                for i = c, total, count do
                    local x = res[i]
                    local y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                    x2, x1, y2, y1 = x1, x, y1, y
                    res[i] = y
                end
                s[1], s[2], s[3], s[4] = x1, x2, y1, y2
            end
            for i = c, total, count do
                local y = floor(res[i] + 0.5)
                if y > 32767 then y = 32767 elseif y < -32768 then y = -32768 end
                res[i] = y
            end
        end
        out[#out + 1] = string.pack(fmt(total), table.unpack(res, 1, total))
        pos = pos + total * 2
        done = done + n
    end
    return table.concat(out)
end

return eq
