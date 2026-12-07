--- Audio-Hilfen: WAV-Header lesen, Kanäle zuordnen, Kanäle mischen und Dateien/URLs streamen.
--
-- Unterstützt: WAV mit 1-8 Kanälen. Die Speaker brauchen 48000 Hz / 16 Bit; andere Abtastraten
-- (z.B. 44100 Hz) und Formate (8/24/32 Bit, Float) werden beim Abspielen umgerechnet.
-- Große Dateien werden per HTTP-Range-Anfragen in Stücken geladen, damit auch lange Songs gehen.

local audio = {}

audio.RATE = 48000
--- Verzögerung (Samples) für hinten/Seite, wenn sie aus Stereo erzeugt werden: 15 ms.
audio.UPMIX_DELAY = 720
local CENTER_MIX = 0.35
audio.MAX_SAMPLES = 131072 -- Limit der Advanced Speaker pro Aufruf
audio.HEADER_BYTES = 65536

--- Kanalreihenfolge in WAV-Dateien je Kanalanzahl.
audio.layouts = {
    [1] = { "mono" },
    [2] = { "left", "right" },
    [3] = { "left", "right", "center" },
    [4] = { "left", "right", "rear_left", "rear_right" },
    [5] = { "left", "right", "center", "rear_left", "rear_right" },
    [6] = { "left", "right", "center", "lfe", "rear_left", "rear_right" },
    [8] = { "left", "right", "center", "lfe", "rear_left", "rear_right", "side_left", "side_right" },
}

--- Welche Kanäle der Datei bekommt ein Speaker-Kanal, und wie laut?
--
-- Hat die Datei den Kanal nicht (z.B. "Hinten links" bei einer Stereo-Datei), entscheidet `upmix`:
--   "ambient" (Raumklang): hinten/seitlich nur der Raumanteil (L - R bzw. R - L). Klingt räumlich und
--                          vermeidet, dass mehrere Speaker exakt dasselbe spielen (das klingt hohl/hallig).
--   "copy":                einfach die Seite kopieren (L bzw. R) - lauter, aber kann hohl klingen.
--   "off":                 diese Speaker bleiben bei Stereo stumm.
--
-- @return Liste von { kanalNummer, faktor } oder nil (= Speaker bleibt stumm)
function audio.route(channel, count, upmix)
    upmix = upmix or "ambient"
    local layout = audio.layouts[count]
    local idx = {}
    for i, name in ipairs(layout) do idx[name] = i end

    if channel == "mono" then
        local list = {}
        for i, name in ipairs(layout) do
            if name ~= "lfe" then list[#list + 1] = i end
        end
        local out = {}
        for _, i in ipairs(list) do out[#out + 1] = { i, 1 / #list } end
        return out
    end
    if idx[channel] then return { { idx[channel], 1 } } end

    if count == 1 then
        if channel == "left" or channel == "right" or channel == "center" or channel == "lfe" then
            return { { 1, 1 } }
        end
        if upmix == "copy" then return { { 1, 1 }, delay = true } end
        return nil
    end

    if channel == "center" then
        -- L+R gemischt, aber -3 dB: L/R spielen die Mitte ja schon, sonst klingt alles mittig-dumpf
        return { { idx.left, CENTER_MIX }, { idx.right, CENTER_MIX } }
    elseif channel == "lfe" then
        if idx.center then return { { idx.left, 1 / 3 }, { idx.right, 1 / 3 }, { idx.center, 1 / 3 } } end
        return { { idx.left, 0.5 }, { idx.right, 0.5 } }
    end

    local kind, side = channel:match("^(%a+)_(%a+)$")
    if not kind then return nil end
    local other = side == "left" and "right" or "left"
    -- Seite fehlt, aber es gibt hinten: Mischung aus vorne und hinten derselben Seite
    if kind == "side" and idx["rear_" .. side] then
        return { { idx[side], 0.5 }, { idx["rear_" .. side], 0.5 } }
    end
    if kind == "rear" and idx["side_" .. side] then
        return { { idx["side_" .. side], 1 } }
    end
    -- Stereo/3 Kanäle: nichts für Seiten/hinten in der Datei
    -- delay = true: der Speaker spielt etwas später (audio.UPMIX_DELAY). Das Gehör ortet den Ton dann
    -- weiter vorne (Präzedenz-Effekt, machen echte Surround-Decoder genauso), statt dass vorne und hinten
    -- gleichzeitig dasselbe spielen und es verschmiert klingt.
    if upmix == "copy" then return { { idx[side], 0.7 }, delay = true } end
    -- Raumanteil (L-R) links UND rechts mit derselben Polarität (wie Dolby Surround). Mit R-L auf der
    -- rechten Seite würden sich die Speaker beim Hörer gegenseitig auslöschen (hohl, wässrig).
    if upmix == "ambient" then return { { idx.left, 0.5 }, { idx.right, -0.5 }, delay = true } end
    return nil
end

--- Links/rechts-Paare hinten und an der Seite (Kanalnummern), z.B. { {5, 6}, {7, 8} } bei 7.1.
function audio.mirrorPairs(count)
    local layout = audio.layouts[count]
    local idx = {}
    for i, name in ipairs(layout or {}) do idx[name] = i end
    local pairs_ = {}
    for _, kind in ipairs({ "rear", "side" }) do
        local l, r = idx[kind .. "_left"], idx[kind .. "_right"]
        if l and r then pairs_[#pairs_ + 1] = { l, r } end
    end
    return pairs_
end

--- Sind Kanalpaare gegenphasig gespiegelt (rechts = -links)?
-- Das machen manche Stereo->Surround-Umwandlungen. Zwei Speaker, die dasselbe mit umgekehrter
-- Polarität spielen, löschen sich beim Hörer teilweise aus: klingt hohl, wässrig, "wie niedrige Bitrate".
-- @return pro Paar true (gespiegelt), false (normal) oder nil (zu leise, um es zu sagen)
function audio.checkMirror(pcm, count, pairs_, step)
    step = step or 16
    local frameBytes = 2 * count
    local frames = math.floor(#pcm / frameBytes)
    local unpack = string.unpack
    local out = {}
    for i, p in ipairs(pairs_) do
        local offL, offR = (p[1] - 1) * 2 + 1, (p[2] - 1) * 2 + 1
        local sum, diff, n = 0, 0, 0
        for f = 0, frames - 1, step do
            local base = f * frameBytes
            local a = unpack("<h", pcm, base + offL)
            local b = unpack("<h", pcm, base + offR)
            local s, d = a + b, a - b
            sum = sum + (s < 0 and -s or s)
            diff = diff + (d < 0 and -d or d)
            n = n + 1
        end
        if n == 0 or diff / n < 60 then
            out[i] = nil
        else
            out[i] = sum < diff * 0.02
        end
    end
    return out
end

local formats = {}
local function fmt(count)
    local f = formats[count]
    if not f then
        f = "<" .. ("h"):rep(count)
        formats[count] = f
    end
    return f
end

--- Mischt Kanäle eines Blocks mit Faktoren zu einem Mono-Signal.
-- @tparam string pcm verschachtelte 16-Bit-Frames
-- @tparam number count Kanäle pro Frame
-- @tparam table weights Liste von { kanalNummer, faktor }
-- @treturn string Mono, 16 Bit little endian
function audio.mixdown(pcm, count, weights)
    local frameBytes = 2 * count
    local frames = math.floor(#pcm / frameBytes)
    local per = math.max(1, math.floor(480 / count))
    local k = #weights
    local ch, gain = {}, {}
    for j, w in ipairs(weights) do ch[j], gain[j] = w[1], w[2] end
    local out = {}
    local pos = 1
    local done = 0
    local res = {}
    local floor = math.floor
    while done < frames do
        local n = math.min(per, frames - done)
        local vals = { string.unpack(fmt(n * count), pcm, pos) }
        for f = 0, n - 1 do
            local base = f * count
            local s = 0
            for j = 1, k do s = s + vals[base + ch[j]] * gain[j] end
            s = floor(s + 0.5)
            if s > 32767 then s = 32767 elseif s < -32768 then s = -32768 end
            res[f + 1] = s
        end
        out[#out + 1] = string.pack(fmt(n), table.unpack(res, 1, n))
        pos = pos + n * frameBytes
        done = done + n
    end
    return table.concat(out)
end

--- Misst grob die Lautstärke jedes Kanals in `segments` Abschnitten (für die Anzeige).
-- Es wird nur jedes `step`-te Frame angeschaut, das reicht für eine Pegelanzeige.
-- @return Liste (pro Abschnitt) von Listen (pro Kanal) mit Pegel 0..1
function audio.levels(pcm, count, segments, step)
    step = step or 64
    local frameBytes = 2 * count
    local frames = math.floor(#pcm / frameBytes)
    local per = math.max(1, math.floor(frames / segments))
    local unpack, sqrt, log = string.unpack, math.sqrt, math.log
    local out = {}
    for s = 0, segments - 1 do
        local sums, n = {}, 0
        for c = 1, count do sums[c] = 0 end
        local f = s * per
        local last = math.min(frames, (s + 1) * per) - 1
        while f <= last do
            local pos = f * frameBytes + 1
            for c = 1, count do
                local v = unpack("<h", pcm, pos + (c - 1) * 2)
                sums[c] = sums[c] + v * v
            end
            n = n + 1
            f = f + step
        end
        local lv = {}
        for c = 1, count do
            local rms = n > 0 and sqrt(sums[c] / n) / 32768 or 0
            -- -48 dB .. 0 dB -> 0 .. 1
            local db = rms > 0 and 20 * log(rms, 10) or -100
            lv[c] = math.max(0, math.min(1, (db + 48) / 48))
        end
        out[#out + 1] = lv
    end
    return out
end

--- Erzeugt einen kurzen Testton (Tabelle mit 8-Bit-Samples für playAudio).
function audio.beep(freq, seconds, amp)
    local n = math.floor(audio.RATE * (seconds or 0.5))
    local fadeLen = math.floor(n / 10)
    local t = {}
    for i = 1, n do
        local fade = math.min(1, i / fadeLen, (n - i) / fadeLen)
        t[i] = math.floor(math.sin(i * 2 * math.pi * freq / audio.RATE) * (amp or 100) * fade)
    end
    return t
end

--- Liest den Kopf einer WAV-Datei.
-- @treturn table { channels, rate, bits, dataOffset (0-basiert), dataBytes } oder nil + Fehler
function audio.parseWav(header, totalSize)
    if #header < 12 or header:sub(1, 4) ~= "RIFF" or header:sub(9, 12) ~= "WAVE" then
        return nil, "Keine WAV-Datei"
    end
    local pos = 13
    local info = {}
    while pos + 7 <= #header do
        local id = header:sub(pos, pos + 3)
        local size = string.unpack("<I4", header, pos + 4)
        if id == "fmt " then
            local format, channels, rate = string.unpack("<I2I2I4", header, pos + 8)
            info.format, info.channels, info.rate = format, channels, rate
            info.bits = string.unpack("<I2", header, pos + 8 + 14)
            -- WAVE_FORMAT_EXTENSIBLE: das eigentliche Format steht im Subformat-GUID
            if format == 0xFFFE and size >= 40 and pos + 8 + 25 <= #header then
                info.format = string.unpack("<I2", header, pos + 8 + 24)
            end
        elseif id == "data" then
            info.dataOffset = pos + 7
            info.dataBytes = size
            break
        end
        pos = pos + 8 + size + size % 2
    end
    if not info.channels then return nil, "WAV ohne Format-Angabe" end
    if not info.dataOffset then return nil, "WAV-Kopf zu groß oder ohne Daten" end
    if info.format == 3 then
        info.float = true
        if info.bits ~= 32 and info.bits ~= 64 then return nil, ("Float-WAV mit %d Bit nicht unterstützt"):format(info.bits) end
    elseif info.format == 1 then
        if info.bits ~= 8 and info.bits ~= 16 and info.bits ~= 24 and info.bits ~= 32 then
            return nil, ("WAV mit %d Bit nicht unterstützt"):format(info.bits)
        end
    else
        return nil, "WAV ist komprimiert - bitte als PCM speichern (tools/convert.sh)"
    end
    if info.rate < 4000 or info.rate > 384000 then return nil, ("Abtastrate %d Hz?"):format(info.rate) end
    if not audio.layouts[info.channels] then return nil, info.channels .. " Kanäle werden nicht unterstützt" end
    -- Streams ohne Längenangabe (0 oder 0xFFFFFFFF) laufen bis zum Dateiende
    if totalSize and (info.dataBytes == 0 or info.dataBytes == 0xFFFFFFFF or info.dataOffset + info.dataBytes > totalSize) then
        info.dataBytes = totalSize - info.dataOffset
    end
    info.frameBytes = info.bits / 8 * info.channels
    info.frames = info.dataBytes and math.floor(info.dataBytes / info.frameBytes)
    info.duration = info.frames and info.frames / info.rate
    info.native = info.rate == audio.RATE and info.bits == 16 and not info.float
    return info
end

------------------------------------------------------------------------------------------------
-- Umrechnen in das Format der Speaker (48000 Hz, 16 Bit)
------------------------------------------------------------------------------------------------

local Converter = {}
Converter.__index = Converter

local DECODE = {
    -- Format-Zeichen, Faktor auf 16-Bit-Skala, Verschiebung (8 Bit ist vorzeichenlos)
    [8] = { "B", 256, -128 }, [16] = { "h", 1, 0 }, [24] = { "i3", 1 / 256, 0 }, [32] = { "i4", 1 / 65536, 0 },
}
local DECODE_FLOAT = { [32] = { "f", 32767, 0 }, [64] = { "d", 32767, 0 } }

--- Erzeugt einen Umrechner für das Format in `info` (aus parseWav), oder nil, wenn nichts zu tun ist.
-- Abtastrate: lineare Interpolation (läuft über Blockgrenzen weiter, keine Knackser).
function audio.converter(info)
    if info.native then return nil end
    local d = (info.float and DECODE_FLOAT or DECODE)[info.bits]
    return setmetatable({
        c = info.channels, code = d[1], scale = d[2], shift = d[3], bytes = info.bits / 8,
        step = info.rate / audio.RATE, resample = info.rate ~= audio.RATE, t = 0, prev = nil,
        fmts = {},
    }, Converter)
end

function Converter:fmt(n)
    local f = self.fmts[n]
    if not f then
        f = "<" .. self.code:rep(n)
        self.fmts[n] = f
    end
    return f
end

--- Wandelt verschachtelte Frames im Quellformat in 16-Bit-Frames mit 48000 Hz um.
function Converter:process(raw)
    local c = self.c
    local n = math.floor(#raw / (c * self.bytes))
    local total = n * c
    local scale, shift = self.scale, self.shift
    local vals = {}
    local pos, i = 1, 0
    local per = math.max(c, math.floor(480 / c) * c)
    while i < total do
        local k = math.min(per, total - i)
        local part = { string.unpack(self:fmt(k), raw, pos) }
        for j = 1, k do vals[i + j] = (part[j] + shift) * scale end
        i = i + k
        pos = pos + k * self.bytes
    end

    local out
    if not self.resample then
        out = vals
    else
        out = {}
        local prev = self.prev
        local off = prev and 1 or 0
        local frames = n + off
        local t, step = self.t, self.step
        local m = 0
        local floor = math.floor
        while t < frames - 1 do
            local fi = floor(t)
            local f = t - fi
            local ia = fi - off
            local baseA, baseB = ia * c, (ia + 1) * c
            for ch = 1, c do
                local a = ia < 0 and prev[ch] or vals[baseA + ch]
                local b = vals[baseB + ch]
                m = m + 1
                out[m] = a + (b - a) * f
            end
            t = t + step
        end
        self.t = t - (frames - 1)
        if n > 0 then
            local last = {}
            for ch = 1, c do last[ch] = vals[(n - 1) * c + ch] end
            self.prev = last
        end
    end

    -- auf 16 Bit runden und begrenzen
    local parts = {}
    local m = #out
    local floor = math.floor
    local j = 0
    while j < m do
        local k = math.min(480, m - j)
        local block = {}
        for q = 1, k do
            local v = floor(out[j + q] + 0.5)
            if v > 32767 then v = 32767 elseif v < -32768 then v = -32768 end
            block[q] = v
        end
        parts[#parts + 1] = string.pack("<" .. ("h"):rep(k), table.unpack(block, 1, k))
        j = j + k
    end
    return table.concat(parts)
end

------------------------------------------------------------------------------------------------
-- Quellen. Alle haben: :header() -> string, :seek(offset), :setLimit(endOffset),
-- :read(n) -> string|nil, :poll(event), :close(), .size
------------------------------------------------------------------------------------------------

local FileSource = {}
FileSource.__index = FileSource

function audio.fileSource(path)
    local h, err = fs.open(path, "rb")
    if not h then return nil, err or ("Datei nicht gefunden: " .. path) end
    return setmetatable({ h = h, size = fs.getSize(path), offset = 0, limit = fs.getSize(path) }, FileSource)
end

function FileSource:header()
    self.h.seek("set", 0)
    return self.h.read(audio.HEADER_BYTES) or ""
end

function FileSource:setLimit(limit) self.limit = math.min(limit, self.size) end

function FileSource:seek(offset)
    self.offset = offset
    self.h.seek("set", offset)
end

function FileSource:read(n)
    n = math.min(n, self.limit - self.offset)
    if n <= 0 then return nil end
    local data = self.h.read(n)
    if not data or #data == 0 then return nil end
    self.offset = self.offset + #data
    return data
end

function FileSource:poll() end

function FileSource:close()
    if self.h then self.h.close() end
    self.h = nil
end

local HttpSource = {}
HttpSource.__index = HttpSource

local function now()
    if os.epoch then return os.epoch("utc") / 1000 end
    return os.clock()
end

--- HTTP-Quelle, die in Stücken (Range-Anfragen) streamt.
-- Mehrere Anfragen laufen parallel und es wird weit vorausgeladen, damit eine langsame Anfrage
-- (z.B. die Weiterleitung von github.com) nicht gleich zu einem Aussetzer führt.
-- `wait` ist eine Funktion, die auf das nächste Event wartet (und dabei :poll aufruft).
function audio.httpSource(url, wait)
    if not http then return nil, "HTTP ist auf diesem Server deaktiviert" end
    local self = setmetatable({
        url = url, wait = wait, gen = 0,
        base = url, -- wohin die Anfragen gehen (bei Releases direkt zum Datei-Server, siehe resolve)
        chunk = 1024 * 1024, maxInFlight = 4, ahead = 8 * 1024 * 1024,
        limit = math.huge, retries = 6, waiting = {},
        bytes = 0, busy = 0, busySince = nil,
    }, HttpSource)
    self:reset(0)
    return self
end

--- Puffer leeren und ab `offset` neu beginnen. Laufende Anfragen werden ignoriert (andere Generation).
function HttpSource:reset(offset)
    self.gen = self.gen + 1
    self.reqs = {}
    self.waiting = {} -- Wiederholungen, die auf ihren Timer warten
    self.inflight = 0
    self.ready = {}
    self.pieces, self.head, self.tail, self.avail = {}, 1, 0, 0
    self.have = offset     -- Ende der lückenlos vorhandenen Daten
    self.readPos = offset  -- nächstes Byte, das read() liefert
    self.nextFetch = offset
    self.done = false
    if self.busySince then
        self.busy = self.busy + (now() - self.busySince)
        self.busySince = nil
    end
end

--- Wie schnell der Download wirklich ist (Bytes/s, gemessen während Anfragen liefen).
function HttpSource:rate()
    local busy = self.busy + (self.busySince and (now() - self.busySince) or 0)
    if busy < 1 or self.bytes < 256 * 1024 then return nil end
    return self.bytes / busy
end

--- Wie viele Bytes pro Sekunde abgespielt werden -> Stückgröße und Vorlauf passend wählen.
function HttpSource:setByteRate(bps)
    self.byteRate = bps
    self.chunk = math.max(256 * 1024, math.min(2 * 1024 * 1024, math.floor(bps * 1.5)))
    self.ahead = math.max(4 * 1024 * 1024, math.min(24 * 1024 * 1024, math.floor(bps * 15)))
end

function HttpSource:endPos()
    return math.min(self.limit, self.size or math.huge)
end

-- CC bricht Anfragen sonst nach 30 s ab - bei langsamer Leitung zu knapp. 60 s ist das Maximum,
-- das CC erlaubt (mehr ist ein Fehler).
local TIMEOUT = 60

--- http.request, das auch mit CC-Versionen klappt, die `timeout` nicht kennen oder anders begrenzen.
local timeoutOk = true
local function request(opts)
    if not timeoutOk then opts.timeout = nil end
    local okc, ok, err = pcall(http.request, opts)
    if not okc and opts.timeout then
        timeoutOk = false
        opts.timeout = nil
        okc, ok, err = pcall(http.request, opts)
    end
    if not okc then return false, ok end
    return ok, err
end

function HttpSource:issue(from, to, tries)
    local base = self.base
    local sep = base:find("?", 1, true) and "&" or "?"
    local rurl = ("%s%swr=%d-%d"):format(base, sep, self.gen, from)
    local ok, err = request {
        url = rurl, binary = true, timeout = TIMEOUT,
        headers = { Range = ("bytes=%d-%d"):format(from, to) },
    }
    if ok == false then
        if tostring(err):find("Too many", 1, true) then return false end -- später nochmal
        error("Download fehlgeschlagen: " .. tostring(err), 0)
    end
    self.reqs[rurl] = { from = from, to = to, tries = tries or 0 }
    self.inflight = self.inflight + 1
    if not self.busySince then self.busySince = now() end
    return true
end

--- Neue Anfragen starten, solange Platz ist.
function HttpSource:pump()
    if self.whole then return end
    local last = self:endPos()
    while self.inflight < self.maxInFlight and self.nextFetch < last
        and self.nextFetch - self.readPos < self.ahead do
        local to = math.min(self.nextFetch + self.chunk, last) - 1
        if not self:issue(self.nextFetch, to) then break end
        self.nextFetch = to + 1
    end
end

function HttpSource:finished()
    return self.done or self.have >= self:endPos()
end

local function lowerHeaders(h)
    local out = {}
    for k, v in pairs(h.getResponseHeaders and h.getResponseHeaders() or {}) do out[k:lower()] = v end
    return out
end

function HttpSource:append(body)
    if #body == 0 then return end
    self.tail = self.tail + 1
    self.pieces[self.tail] = body
    self.avail = self.avail + #body
    self.have = self.have + #body
end

--- Fertige Stücke in der richtigen Reihenfolge an den Puffer hängen.
function HttpSource:assemble()
    while true do
        local body = self.ready[self.have]
        if not body then break end
        self.ready[self.have] = nil
        if #body == 0 then self.done = true break end
        self:append(body)
    end
end

function HttpSource:finishReq(r)
    self.inflight = self.inflight - 1
    if self.inflight == 0 and self.busySince then
        self.busy = self.busy + (now() - self.busySince)
        self.busySince = nil
    end
end

--- Verarbeitet http_success / http_failure für unsere Anfragen.
function HttpSource:poll(ev)
    if ev[1] == "timer" then
        local r = self.waiting[ev[2]]
        if r then
            self.waiting[ev[2]] = nil
            if not self:issue(r.from, r.to, r.tries) then self:later(r, 1) end
        end
        return
    end
    if ev[1] ~= "http_success" and ev[1] ~= "http_failure" then return end
    local url = ev[2]
    -- Nur unsere Anfragen tragen "wr=" (Generation-Start) - Antworten alter Generationen werden geschlossen
    if type(url) ~= "string" or not url:find("[?&]wr=%d+%-%d+$") then return end
    local r = self.reqs[url]
    local handle = ev[1] == "http_success" and ev[3] or ev[4]
    if not r then
        -- Antwort auf eine alte Anfrage (z.B. vor dem Spulen)
        if type(handle) == "table" and handle.close then handle.close() end
        return
    end
    self.reqs[url] = nil
    self:finishReq(r)

    if ev[1] == "http_success" then
        local code = handle.getResponseCode()
        local headers = lowerHeaders(handle)
        local body = handle.readAll() or ""
        handle.close()
        self.bytes = self.bytes + #body
        local range = headers["content-range"]
        if code == 206 then
            self.size = tonumber(range and range:match("/(%d+)")) or self.size
            local start = tonumber(range and range:match("bytes%s+(%d+)%-"))
            if start and start ~= r.from then
                self:retry(r, "falsches Stück")
                return
            end
            self.ready[r.from] = body
            -- Server hat weniger geschickt als angefragt (und es ist nicht das Dateiende): Rest nachholen
            local got = r.from + #body
            if #body > 0 and got <= r.to and got < self:endPos() then
                self.ready[got] = nil
                local rest = { from = got, to = r.to, tries = r.tries }
                if not self:issue(got, r.to, r.tries) then self:later(rest, 1) end
            end
            self:assemble()
        else
            -- Server kann keine Range-Anfragen: ganze Datei bekommen
            self.size = #body
            self.whole = body
            for k in pairs(self.reqs) do self.reqs[k] = nil end
            self.inflight = 0
            local from = self.have
            self.pieces, self.head, self.tail, self.avail = {}, 1, 0, 0
            self.have = from
            self:append(body:sub(from + 1, self:endPos()))
            self.done = true
        end
    else
        local code = type(handle) == "table" and handle.getResponseCode and handle.getResponseCode()
        if type(handle) == "table" and handle.close then handle.close() end
        if code == 416 then
            self.ready[r.from] = ""
            self:assemble()
        else
            -- Direkter Link zum Datei-Server abgelaufen (403/404): wieder über github.com gehen
            if self.base ~= self.url and (code == 403 or code == 404 or code == 400) then
                self.base = self.url
                self.direct = nil
            end
            self:retry(r, tostring(ev[3]) .. (code and (" (" .. code .. ")") or ""))
        end
    end
end

--- Stück nach `seconds` Sekunden nochmal anfragen.
function HttpSource:later(r, seconds)
    self.waiting[os.startTimer(seconds)] = r
end

--- Netzprobleme (Zeitüberschreitung, GitHub kurz überlastet, 429/5xx): mit wachsender Pause
-- (1, 2, 4, 8 ... s) nochmal anfragen, erst nach mehreren Fehlschlägen aufgeben.
function HttpSource:retry(r, why)
    r.tries = r.tries + 1
    self.lastProblem = why
    if r.tries > self.retries then
        self.err = "Download: " .. why
        return
    end
    self:later({ from = r.from, to = r.to, tries = r.tries }, math.min(16, 2 ^ (r.tries - 1)))
end

--- GitHub-Release-Links leiten auf einen Datei-Server weiter (Link gilt ca. eine Stunde).
-- Den einmal nachschlagen und direkt dort laden: halb so viele Anfragen, keine Last auf github.com.
function HttpSource:resolve()
    if not self.url:find("^https://github%.com/[^/]+/[^/]+/releases/download/") then return end
    local rurl = self.url .. (self.url:find("?", 1, true) and "&" or "?") .. "wr=0-0"
    local ok = request { url = rurl, binary = true, redirect = false, timeout = 30,
        headers = { Range = "bytes=0-0" } }
    if not ok then return end
    local deadline = os.startTimer(30)
    while true do
        local ev = table.pack(os.pullEvent())
        if (ev[1] == "http_success" or ev[1] == "http_failure") and ev[2] == rurl then
            local h = ev[1] == "http_success" and ev[3] or ev[4]
            if type(h) == "table" then
                local code = h.getResponseCode and h.getResponseCode()
                local loc = lowerHeaders(h).location
                h.close()
                if code and code >= 300 and code < 400 and type(loc) == "string" and loc:find("^https://") then
                    self.base, self.direct = loc, loc
                end
            end
            return
        elseif ev[1] == "timer" and ev[2] == deadline then
            return
        end
    end
end

local function waitFor(self, check)
    while not check() do
        if self.err then error(self.err, 0) end
        self.wait()
    end
    if self.err then error(self.err, 0) end
end

--- Holt die ersten Bytes (WAV-Kopf). Gibt sie zurück, ohne die Leseposition zu ändern.
function HttpSource:header()
    if not self.lfs and self.base == self.url then self:resolve() end
    self:reset(0)
    -- Beim Kopf nicht so lange warten: nur 3 Wiederholungen (ca. 7 s)
    self:issue(0, audio.HEADER_BYTES - 1, self.retries - 3)
    self.nextFetch = audio.HEADER_BYTES
    waitFor(self, function() return self.avail > 0 or self:finished() end)
    local body = table.concat(self.pieces, "", self.head, self.tail)
    -- Git-LFS: statt der Datei liegt nur ein Zeiger im Repo -> echte Datei von media.githubusercontent.com
    if body:sub(1, 30):find("version https://git-lfs", 1, true) and not self.lfs then
        local media = self.url:gsub("^https://raw%.githubusercontent%.com/", "https://media.githubusercontent.com/media/")
        if media ~= self.url then
            self.url, self.base = media, media
            self.lfs = true
            return self:header()
        end
    end
    return body:sub(1, audio.HEADER_BYTES)
end

function HttpSource:setLimit(limit) self.limit = limit end

function HttpSource:seek(offset)
    if self.whole then
        self:reset(offset)
        self:append(self.whole:sub(offset + 1, self:endPos()))
        self.done = true
        return
    end
    self:reset(offset)
end

--- Wie viele Sekunden Ton schon geladen bereitliegen.
function HttpSource:buffered()
    return self.byteRate and self.avail / self.byteRate or 0
end

--- Wartet, bis `seconds` Sekunden geladen sind (oder die Datei zu Ende ist).
function HttpSource:prebuffer(seconds)
    local want = (self.byteRate or 192000) * seconds
    self:pump()
    waitFor(self, function()
        self:pump()
        return self.avail >= want or self:finished()
    end)
end

function HttpSource:read(n)
    self:pump()
    waitFor(self, function()
        self:pump()
        return self.avail >= n or self:finished()
    end)
    if self.avail == 0 then return nil end
    -- n Bytes aus den Stücken zusammensetzen
    local parts, need = {}, math.min(n, self.avail)
    local got = 0
    while got < need do
        local piece = self.pieces[self.head]
        local take = math.min(#piece, need - got)
        if take == #piece then
            parts[#parts + 1] = piece
            self.pieces[self.head] = nil
            self.head = self.head + 1
        else
            parts[#parts + 1] = piece:sub(1, take)
            self.pieces[self.head] = piece:sub(take + 1)
        end
        got = got + take
    end
    self.avail = self.avail - got
    self.readPos = self.readPos + got
    self:pump()
    return table.concat(parts)
end

function HttpSource:close()
    self:reset(0)
    self.whole = nil
end

return audio
