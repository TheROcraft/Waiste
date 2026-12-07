--- Audio-Hilfen: WAV-Header lesen, Kanäle zuordnen, Kanäle mischen und Dateien/URLs streamen.
--
-- Unterstützt: WAV, 48000 Hz, 16 Bit PCM, 1-8 Kanäle.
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
    if upmix == "ambient" then return { { idx[side], 0.5 }, { idx[other], -0.5 }, delay = true } end
    return nil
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
        elseif id == "data" then
            info.dataOffset = pos + 7
            info.dataBytes = size
            break
        end
        pos = pos + 8 + size + size % 2
    end
    if not info.channels then return nil, "WAV ohne Format-Angabe" end
    if not info.dataOffset then return nil, "WAV-Kopf zu groß oder ohne Daten" end
    if info.format ~= 1 and info.format ~= 0xFFFE then return nil, "WAV muss unkomprimiert (PCM) sein" end
    if info.rate ~= audio.RATE then
        return nil, ("WAV hat %d Hz, braucht 48000 Hz (tools/convert.sh)"):format(info.rate)
    end
    if info.bits ~= 16 then return nil, ("WAV hat %d Bit, braucht 16 Bit"):format(info.bits) end
    if not audio.layouts[info.channels] then return nil, info.channels .. " Kanäle werden nicht unterstützt" end
    -- Streams ohne Längenangabe (0 oder 0xFFFFFFFF) laufen bis zum Dateiende
    if totalSize and (info.dataBytes == 0 or info.dataBytes == 0xFFFFFFFF or info.dataOffset + info.dataBytes > totalSize) then
        info.dataBytes = totalSize - info.dataOffset
    end
    info.frameBytes = 2 * info.channels
    info.frames = info.dataBytes and math.floor(info.dataBytes / info.frameBytes)
    info.duration = info.frames and info.frames / audio.RATE
    return info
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

--- HTTP-Quelle. `wait` ist eine Funktion, die auf das nächste Event wartet (und dabei :poll aufruft).
function audio.httpSource(url, wait)
    if not http then return nil, "HTTP ist auf diesem Server deaktiviert" end
    return setmetatable({
        url = url, wait = wait,
        buf = "", pos = 1, nextFetch = 0, limit = math.huge, pending = nil, eof = false,
        chunk = 1024 * 1024,
    }, HttpSource)
end

local function lowerHeaders(h)
    local out = {}
    for k, v in pairs(h.getResponseHeaders and h.getResponseHeaders() or {}) do out[k:lower()] = v end
    return out
end

function HttpSource:start(from, to)
    self.pending = { from = from, to = to }
    local ok, err = http.request {
        url = self.url, binary = true,
        headers = { Range = ("bytes=%d-%d"):format(from, to) },
    }
    if ok == false then
        self.pending = nil
        error("Download fehlgeschlagen: " .. tostring(err), 0)
    end
end

--- Verarbeitet http_success / http_failure für unsere Anfrage.
function HttpSource:poll(ev)
    if not self.pending or ev[2] ~= self.url then return end
    if ev[1] == "http_success" then
        local h = ev[3]
        local code = h.getResponseCode()
        local headers = lowerHeaders(h)
        local range = headers["content-range"]
        local start = range and tonumber(range:match("bytes%s+(%d+)%-"))
        if code == 206 and start ~= self.pending.from then
            h.close() -- Antwort auf eine alte Anfrage (z.B. vor dem Spulen)
            return
        end
        local body = h.readAll() or ""
        h.close()
        local total = range and tonumber(range:match("/(%d+)"))
        if code == 206 then
            self.size = total or self.size
        else
            -- Server kann keine Range-Anfragen: ganze Datei bekommen
            self.size = #body
            self.whole = body
            body = body:sub(self.pending.from + 1)
        end
        local from = self.pending.from
        self.pending = nil
        self.response = { from = from, body = body }
        self.buf = self.buf:sub(self.pos) .. body
        self.pos = 1
        self.nextFetch = from + #body
        if self.whole or #body == 0 or self.nextFetch >= math.min(self.limit, self.size or math.huge) then
            self.eof = true
        end
    elseif ev[1] == "http_failure" then
        local h = ev[4]
        local code = h and h.getResponseCode and h.getResponseCode()
        if h then h.close() end
        self.pending = nil
        if code == 416 then
            self.eof = true
        else
            error("Download fehlgeschlagen: " .. tostring(ev[3]) .. (code and (" (" .. code .. ")") or ""), 0)
        end
    end
end

local function waitFor(self, check)
    while not check() do self.wait() end
end

function HttpSource:header()
    self.buf, self.pos, self.eof, self.response = "", 1, false, nil
    self:start(0, audio.HEADER_BYTES - 1)
    waitFor(self, function() return self.response ~= nil or self.eof end)
    local body = self.response and self.response.body or ""
    -- Git-LFS: statt der Datei liegt nur ein Zeiger im Repo -> echte Datei von media.githubusercontent.com
    if body:sub(1, 30):find("version https://git-lfs", 1, true) and not self.lfs then
        local media = self.url:gsub("^https://raw%.githubusercontent%.com/", "https://media.githubusercontent.com/media/")
        if media ~= self.url then
            self.url = media
            self.lfs = true
            return self:header()
        end
    end
    return body
end

function HttpSource:setLimit(limit) self.limit = limit end

function HttpSource:seek(offset)
    self.pending = nil
    self.response = nil
    if self.whole then
        self.buf, self.pos, self.eof = self.whole:sub(1, self.limit), offset + 1, true
        return
    end
    self.buf, self.pos, self.eof, self.nextFetch = "", 1, false, offset
end

function HttpSource:fetchNext()
    local last = math.min(self.limit, self.size or math.huge) - 1
    if self.nextFetch > last then
        self.eof = true
        return
    end
    self:start(self.nextFetch, math.min(self.nextFetch + self.chunk - 1, last))
end

function HttpSource:read(n)
    while #self.buf - self.pos + 1 < n and not self.eof do
        if not self.pending then self:fetchNext() end
        if self.pending then self.wait() end
    end
    local data = self.buf:sub(self.pos, self.pos + n - 1)
    self.pos = self.pos + #data
    -- Schon mal das nächste Stück laden, solange noch genug im Puffer ist
    if not self.pending and not self.eof and #self.buf - self.pos + 1 < self.chunk then
        self:fetchNext()
    end
    if #data == 0 then return nil end
    return data
end

function HttpSource:close()
    self.pending = nil
    self.buf = ""
    self.whole = nil
end

return audio
