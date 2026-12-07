--- Equalizer (5 Bänder) + Verstärkung + Limiter.
--
-- Biquad-Filter nach dem "Audio EQ Cookbook". Läuft in Lua auf jedem Sample, deshalb nur aktiv, wenn
-- ein Band nicht auf 0 dB steht oder die Lautstärke über 100% geht. Sonst wird nichts verändert.
--
-- Lauter als 100%: Die Speaker der Mod schneiden alles über Vollaussteuerung hart ab (klingt kaputt).
-- Deshalb verstärken wir hier selbst und ein Limiter regelt Spitzen sanft herunter, statt sie abzuschneiden.

local eq = {}

eq.bands = {
    { id = "sub",      name = "Tiefbass", kind = "lowshelf",  freq = 70,    q = 0.707, hint = "70 Hz  Wumms, Kick, Explosion" },
    { id = "bass",     name = "Bass",     kind = "peak",      freq = 200,   q = 0.9,   hint = "200 Hz  Fülle, Bassgitarre" },
    { id = "mid",      name = "Mitten",   kind = "peak",      freq = 1000,  q = 0.9,   hint = "1 kHz  Stimmen, Körper" },
    { id = "presence", name = "Präsenz",  kind = "peak",      freq = 3500,  q = 1.0,   hint = "3,5 kHz  Deutlichkeit" },
    { id = "treble",   name = "Höhen",    kind = "highshelf", freq = 10000, q = 0.707, hint = "10 kHz  Glanz, Becken" },
}
eq.MIN, eq.MAX, eq.STEP = -12, 12, 1
eq.MAX_VOLUME = 3 -- 300%

eq.presets = {
    { name = "Flach",   sub = 0,  bass = 0,  mid = 0,  presence = 0, treble = 0 },
    { name = "Bass+",   sub = 4,  bass = 4,  mid = 0,  presence = 0, treble = 1 },
    { name = "Bass++",  sub = 8,  bass = 7,  mid = -1, presence = 0, treble = 2 },
    { name = "Kino",    sub = 6,  bass = 3,  mid = 0,  presence = 2, treble = 2 },
    { name = "Sprache", sub = -4, bass = -2, mid = 2,  presence = 4, treble = 1 },
    { name = "Hell",    sub = 0,  bass = 0,  mid = 0,  presence = 3, treble = 5 },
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

--- Größte Anhebung in dB (0, wenn nichts angehoben wird).
function eq.maxBoost(settings)
    local boost = 0
    for _, b in ipairs(eq.bands) do
        local g = settings and settings[b.id] or 0
        if g > boost then boost = g end
    end
    return boost
end

--- Wie stark das Signal vor dem EQ abgesenkt wird: die halbe größte Anhebung.
-- Den Rest fängt der Limiter ab. So wird "mehr Bass" nicht leiser, übersteuert aber auch nicht.
function eq.preGain(settings)
    return 10 ^ (-eq.maxBoost(settings) / 2 / 20)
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

local CEILING = 32767 * 0.89 -- -1 dB, etwas Luft für den Opus-Codec der Mod
local RELEASE_SECONDS = 0.15

--- Erzeugt einen Prozessor für `channels` Kanäle.
-- @param gain Verstärkung (1 = 100%). Gibt nil zurück, wenn es nichts zu tun gibt (EQ flach, gain <= 1).
function eq.new(settings, channels, rate, gain)
    gain = gain or 1
    if not eq.active(settings) and gain <= 1 then return nil end
    rate = rate or 48000
    local filters = {}
    for _, b in ipairs(eq.bands) do
        local g = settings and settings[b.id] or 0
        if g ~= 0 then filters[#filters + 1] = coeffs(b.kind, b.freq, b.q, g, rate) end
    end
    local self = {
        filters = filters,
        channels = channels,
        pre = eq.preGain(settings),
        gain = gain,
        env = 1,
        release = 1 - math.exp(-1 / (RELEASE_SECONDS * rate)),
        state = {},
        limited = 0,
    }
    for c = 1, channels do
        self.state[c] = {}
        for i = 1, #filters do self.state[c][i] = { 0, 0, 0, 0 } end
    end
    return setmetatable(self, { __index = eq })
end

--- Lautstärke ändern, ohne den Filterzustand zu verlieren (kein Knacken).
function eq:setGain(gain)
    self.gain = gain or 1
end

--- Filtert einen Block verschachtelter 16-Bit-Frames.
function eq:process(pcm)
    local count = self.channels
    local frames = math.floor(#pcm / (2 * count))
    local per = math.max(1, math.floor(480 / count))
    local out, res = {}, {}
    local pos, done = 1, 0
    local filters = self.filters
    local nf = #filters
    local total0 = self.pre * self.gain
    local env, release = self.env, self.release
    local limited = 0
    local floor, abs = math.floor, math.abs
    while done < frames do
        local n = math.min(per, frames - done)
        local total = n * count
        local vals = { string.unpack(fmt(total), pcm, pos) }
        if nf == 0 then
            for i = 1, total do res[i] = vals[i] * total0 end
        end
        for c = 1, count do
            local st = self.state[c]
            for k = 1, nf do
                local f, s = filters[k], st[k]
                local b0, b1, b2, a1, a2 = f[1], f[2], f[3], f[4], f[5]
                local src = vals
                if k == 1 then
                    b0, b1, b2 = b0 * total0, b1 * total0, b2 * total0
                else
                    src = res
                end
                local x1, x2, y1, y2 = s[1], s[2], s[3], s[4]
                for i = c, total, count do
                    local x = src[i]
                    local y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                    x2, x1, y2, y1 = x1, x, y1, y
                    res[i] = y
                end
                s[1], s[2], s[3], s[4] = x1, x2, y1, y2
            end
        end
        -- Limiter: gemeinsame Regelung für alle Kanäle (das Klangbild verschiebt sich nicht).
        -- Sofort leiser bei einer Spitze, dann langsam (150 ms) wieder lauter.
        local i = 1
        for _ = 1, n do
            local peak = 0
            for j = i, i + count - 1 do
                local a = abs(res[j])
                if a > peak then peak = a end
            end
            local target = 1
            if peak > CEILING then target = CEILING / peak end
            if target < env then
                env = target
                limited = limited + 1
            else
                env = env + (target - env) * release
            end
            for j = i, i + count - 1 do
                local y = floor(res[j] * env + 0.5)
                if y > 32767 then y = 32767 elseif y < -32768 then y = -32768 end
                res[j] = y
            end
            i = i + count
        end
        out[#out + 1] = string.pack(fmt(total), table.unpack(res, 1, total))
        pos = pos + total * 2
        done = done + n
    end
    self.env = env
    self.limited = limited
    return table.concat(out)
end

return eq
