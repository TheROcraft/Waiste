--- Wiedergabe-Engine: Warteschlange, Streaming, Verteilung der Kanäle auf die Speaker-Gruppen.
--
-- Läuft als eigene Coroutine (parallel zur Oberfläche). Die Oberfläche schickt Befehle mit
-- player:command{...}. Alles Warten läuft über player:wait(), damit ein neuer Befehl die
-- laufende Wiedergabe sofort unterbrechen kann.

local audio = require "apps.surround.audio"
local room = require "apps.surround.room"
local library = require "apps.surround.library"
local eq = require "apps.surround.eq"

local Player = {}
Player.__index = Player

local INTERRUPT = setmetatable({}, { __tostring = function() return "interrupt" end })

local function isSpeaker(name)
    if peripheral.hasType then return peripheral.hasType(name, "advanced_speaker") == true end
    return peripheral.getType(name) == "advanced_speaker"
end
Player.isSpeaker = isSpeaker

function Player.new(cfg)
    return setmetatable({
        cfg = cfg,
        status = "stopped", -- stopped | loading | playing | paused | testing
        queue = cfg.queue or {},
        index = cfg.queueIndex or 1,
        routes = {},
        sent = 0,
        trackBase = 0,
        pausedAt = 0,
        infoCache = {},
        dirty = true,
        cmd = nil,
        busy = false,
        syncGroup = "waiste_" .. os.getComputerID(),
        onMessage = function() end,
    }, Player)
end

function Player:notify()
    os.queueEvent("waiste_redraw")
end

function Player:message(text, color)
    self.onMessage(text, color)
    self:notify()
end

--- Befehl von der Oberfläche. op: play, toggle, pause, resume, stop, seek, next, prev, test
function Player:command(cmd)
    self.cmd = cmd
    os.queueEvent("waiste_player")
end

--- Wartet auf das nächste Event. Wirft INTERRUPT, wenn ein neuer Befehl ansteht.
function Player:wait()
    local ev = table.pack(os.pullEvent())
    if self.src then self.src:poll(ev) end
    if self.busy and self.cmd then error(INTERRUPT, 0) end
    return ev
end

function Player:sleep(seconds)
    local timer = os.startTimer(seconds)
    while true do
        local ev = self:wait()
        if ev[1] == "timer" and ev[2] == timer then return end
    end
end

function Player:current()
    return self.queue[self.index]
end

function Player:saveQueue()
    local q = {}
    for i, t in ipairs(self.queue) do q[i] = library.persist(t) end
    self.cfg.queue = q
    self.cfg.queueIndex = self.index
    if self.onSave then self.onSave() end
end

--- Konfiguriert alle Speaker (Sync-Gruppe, Frequenzbereich, Reichweite) und baut die Routen.
function Player:applySpeakers()
    local routes = {}
    local cfg = self.cfg
    local range = (cfg.range and cfg.range > 0) and cfg.range or nil
    local actualRange
    for _, g in ipairs(cfg.groups) do
        local channel = room.channelOf(cfg, g)
        local mode = room.modeOf(cfg, g)
        local active = {}
        for _, name in ipairs(room.activeSpeakers(g, isSpeaker)) do active[name] = true end
        for _, name in ipairs(g.speakers) do
            if isSpeaker(name) then
                local sp = peripheral.wrap(name)
                pcall(sp.setGroup, self.syncGroup)
                pcall(sp.setMode, mode)
                if range then pcall(sp.setRange, range) end
                if active[name] then
                    if not actualRange then
                        local ok, r = pcall(sp.getRange)
                        if ok and tonumber(r) then actualRange = tonumber(r) end
                    end
                    routes[#routes + 1] = { speaker = sp, name = name, channel = channel, mode = mode, group = g, gain = 1 }
                else
                    pcall(sp.stop)
                    if self.primed then self.primed[name] = nil end
                end
            end
        end
    end
    -- Abstand ausgleichen: alle Gruppen kommen beim Hörer gleich laut an
    if cfg.distance ~= false then
        local gains = room.distanceGains(cfg, range or actualRange or 24)
        for _, r in ipairs(routes) do r.gain = gains[r.group] or 1 end
    end
    local refName = self.ref and self.ref.name
    self.ref = nil
    for _, r in ipairs(routes) do
        if r.name == refName then self.ref = r end
    end
    self.routes = routes
    self.dirty = false
    return routes
end

function Player:stopSpeakers()
    self.meter = nil
    self.primed = {}
    for _, g in ipairs(self.cfg.groups) do
        for _, name in ipairs(g.speakers) do
            if isSpeaker(name) then pcall(peripheral.call, name, "stop") end
        end
    end
end

--- Sekunden, die noch in den Speakern warten.
function Player:queued()
    local r = self.ref or self.routes[1]
    if not r then return 0 end
    local ok, q = pcall(r.speaker.getQueued)
    return ok and tonumber(q) or 0
end

--- Aktuelle Position im Track in Sekunden.
function Player:position()
    if self.status == "paused" then return self.pausedAt end
    if self.status == "playing" then
        return math.max(0, self.trackBase + self.sent / audio.RATE - self:queued())
    end
    if self.status == "loading" then return self.trackBase end
    return 0
end

function Player:duration()
    local t = self:current()
    if not t then return nil end
    local info = self.infoCache[library.key(t)]
    return info and info.duration or t.duration
end

--- Pegel pro Gruppe für die Bildschirm-Anzeige. Wird zeitlich so abgelegt, wie es zu hören ist
-- (die Speaker spielen ca. 1 Sekunde später, als die Daten geschickt werden).
function Player:measure(data, count, upmix, delay)
    local SEG = 5
    local frames = #data / (2 * count)
    local levels = audio.levels(data, count, SEG)
    local start = os.clock() + delay
    local segLen = frames / audio.RATE / SEG
    self.meter = self.meter or {}
    for s = 1, SEG do
        local byGroup = {}
        for _, r in ipairs(self.routes) do
            local weights = audio.route(r.channel, count, upmix)
            if weights then
                local lvl = 0
                for _, w in ipairs(weights) do lvl = lvl + levels[s][w[1]] * math.abs(w[2]) end
                lvl = math.min(1, lvl) * math.max(0, math.min(1, r.group.volume or 1))
                byGroup[r.group.id] = math.max(byGroup[r.group.id] or 0, lvl)
            end
        end
        self.meter[#self.meter + 1] = { t = start + (s - 1) * segLen, groups = byGroup }
    end
    while #self.meter > 60 do table.remove(self.meter, 1) end
end

--- Aktuell hörbare Pegel (Gruppen-ID -> 0..1).
function Player:currentLevels()
    if self.status ~= "playing" or not self.meter then return nil end
    local now = os.clock()
    local current
    for _, m in ipairs(self.meter) do
        if m.t <= now then current = m else break end
    end
    return current and current.groups
end

--- Schickt einen Block an alle Speaker und wartet, bis alle ihn angenommen haben.
function Player:send(data, count)
    if self.dirty then self:applySpeakers() end
    if #self.routes == 0 then error("Keine Speaker im Raum platziert (oder alle offline)", 0) end

    -- Aussetzer erkennen: sind die Speaker leergelaufen, kam der Nachschub zu spät
    if self.sent > 0 and self.ref and self:queued() < 0.02 then
        self.underruns = (self.underruns or 0) + 1
        self.needRebuffer = true
        if os.clock() - (self.lastUnderrunMsg or -100) > 15 then
            self.lastUnderrunMsg = os.clock()
            local src = self.src
            local rate = src and src.rate and src:rate()
            local need = src and src.byteRate
            if rate and need and rate < need * 1.2 then
                self:message(("Download zu langsam: %d KB/s, braucht %d KB/s"):format(
                    math.floor(rate / 1024), math.floor(need / 1024)), colors.orange)
            elseif rate then
                self:message(("Aussetzer (Download %d KB/s) - Server/Computer ausgelastet?"):format(
                    math.floor(rate / 1024)), colors.orange)
            else
                self:message("Aussetzer: Nachschub zu langsam (Download/Server)", colors.orange)
            end
        end
    end

    -- Lautstärke über 100% würde in der Mod hart übersteuern (Samples werden abgeschnitten)
    local master = math.max(0, math.min(1, self.cfg.volume or 1))
    local upmix = self.cfg.upmix or "ambient"
    -- Subwoofer lauter: mit Bass-Trennung spielt nur noch er den Bass statt aller Speaker.
    -- Die Lautstärke wirkt in der Mod nach dem Tiefpass, also wird wirklich nur der Bass angehoben.
    local subGain = 10 ^ ((tonumber(self.cfg.subGain) or 0) / 20)
    self.primed = self.primed or {}
    local mixes = {}
    local pending = {}
    local mirror = self.mirror and next(self.mirror) and self.mirror
    for _, r in ipairs(self.routes) do
        local weights = audio.route(r.channel, count, upmix)
        if weights and mirror then
            -- Gegenphasig gespiegeltes Paar: rechts spielt den linken Kanal (= rechts mit richtiger Polarität)
            local fixed = { delay = weights.delay }
            for i, w in ipairs(weights) do fixed[i] = { mirror[w[1]] or w[1], w[2] } end
            weights = fixed
        end
        local vol = master * math.max(0, math.min(1, r.group.volume or 1)) * (r.gain or 1)
        if r.mode == "low" then vol = vol * subGain end
        local sp = r.speaker
        -- Verzögerung nur ganz am Anfang (danach hängt die Mod alles lückenlos an)
        local delay = weights and weights.delay and not self.primed[r.name] and audio.UPMIX_DELAY or 0
        if not weights then
            -- Speaker hat für diese Datei nichts zu spielen
        elseif #weights == 1 then
            local index = weights[1][1]
            local v = math.min(3, vol * math.abs(weights[1][2]))
            local d = data
            if delay > 0 then d = string.rep("\0", delay * 2 * count) .. data end
            pending[#pending + 1] = { r = r, delay = delay, fn = function() return sp.playChannel(d, count, index, v) end }
        else
            local parts = {}
            for _, w in ipairs(weights) do parts[#parts + 1] = w[1] .. ":" .. w[2] end
            local key = table.concat(parts, ",")
            if not mixes[key] then mixes[key] = audio.mixdown(data, count, weights) end
            local mono = mixes[key]
            if delay > 0 then mono = string.rep("\0", delay * 2) .. mono end
            local v = math.min(3, vol)
            pending[#pending + 1] = { r = r, delay = delay, fn = function() return sp.playAudio(mono, v) end }
        end
    end
    if #pending == 0 then
        error("Kein platzierter Speaker spielt diese Datei (Stereo-Upmix aus?)", 0)
    end
    local wasRef = self.ref
    self.ref = pending[1].r
    if self.meterOn then self:measure(data, count, upmix, wasRef and self:queued() or 0.75) end
    local started = os.clock()
    while #pending > 0 do
        for i = #pending, 1, -1 do
            local p = pending[i]
            local ok, res
            if not isSpeaker(p.r.name) then
                ok, res = false, "nicht mehr verbunden"
            elseif os.clock() - started > 5 then
                ok, res = false, "reagiert nicht"
            else
                ok, res = pcall(p.fn)
            end
            if not ok then
                table.remove(pending, i)
                self:message(p.r.name .. ": " .. tostring(res), colors.red)
                -- Speaker fällt aus (z.B. "No power") -> für den Rest des Tracks ignorieren
                for j, r in ipairs(self.routes) do
                    if r == p.r then table.remove(self.routes, j) break end
                end
            elseif res then
                table.remove(pending, i)
                if p.delay > 0 then self.primed[p.r.name] = true end
            end
        end
        if #pending > 0 then
            local timer = os.startTimer(0.5)
            while true do
                local ev = self:wait()
                if ev[1] == "speaker_audio_empty" or (ev[1] == "timer" and ev[2] == timer) then break end
            end
        end
    end
end

function Player:openSource(track)
    if track.path then return audio.fileSource(track.path) end
    if track.url then
        return audio.httpSource(track.url, function() return self:wait() end)
    end
    return nil, "Track ohne Quelle"
end

--- Wanduhr in Sekunden (os.clock zählt in CC nicht die echte Zeit).
local function wallClock()
    if os.epoch then return os.epoch("utc") / 1000 end
    return os.clock()
end
--- Höchstens so viel der Zeit darf der EQ rechnen, sonst wird er für diesen Track pausiert.
local EQ_MAX_LOAD = 0.45

function Player:playTrack(track, startPos)
    self.eqPaused = nil
    self.dspLoad = nil
    local src, err = self:openSource(track)
    if not src then error(err, 0) end
    self.src = src
    local header = src:header()
    local info, perr = audio.parseWav(header, src.size)
    if not info then error(perr, 0) end
    self.infoCache[library.key(track)] = info
    track.duration = info.duration

    -- frameBytes/startFrame im Format der Datei; was an die Speaker geht, ist immer 48 kHz / 16 Bit
    local frameBytes = info.frameBytes
    local outFrameBytes = 2 * info.channels
    local conv = audio.converter(info)
    local startFrame = math.max(0, math.min(info.frames - 1, math.floor((startPos or 0) * info.rate)))
    if src.setByteRate then src:setByteRate(frameBytes * info.rate) end
    src:setLimit(info.dataOffset + info.dataBytes)
    src:seek(info.dataOffset + startFrame * frameBytes)
    -- Bei Downloads erst ein paar Sekunden vorladen, sonst stockt es gleich am Anfang
    if src.prebuffer then src:prebuffer(3) end
    self.needRebuffer = false

    self:applySpeakers()
    self.trackBase = startFrame / info.rate
    self.sent = 0
    self.status = "playing"
    self:notify()

    local chunkFrames = math.min(24000, math.floor(audio.MAX_SAMPLES / info.channels))
    -- so viele Frames aus der Datei lesen, dass nach dem Umrechnen höchstens chunkFrames herauskommen
    local readFrames = math.max(1, math.floor((chunkFrames - 2) * info.rate / audio.RATE))
    local eqKey, eqProc = nil, nil
    -- Gegenphasige Paare hinten/Seite erkennen (nur bis es entschieden ist, kostet dann nichts mehr)
    self.mirror = {}
    local mirrorPending = info.channels >= 4 and audio.mirrorPairs(info.channels) or {}
    while true do
        -- Nach einem Aussetzer einmal richtig puffern statt ständig kurz zu stocken
        if self.needRebuffer and src.prebuffer then
            self.needRebuffer = false
            src:prebuffer(5)
        end
        local data = src:read(readFrames * frameBytes)
        if not data or #data < frameBytes then break end
        data = data:sub(1, #data - #data % frameBytes)
        if conv then
            data = conv:process(data)
            if #data < outFrameBytes then data = nil end
        end
        if data and #mirrorPending > 0 then
            local res = audio.checkMirror(data, info.channels, mirrorPending)
            local open, found = {}, false
            for i, p in ipairs(mirrorPending) do
                if res[i] == true then
                    self.mirror[p[2]] = p[1]
                    found = true
                elseif res[i] == nil then
                    open[#open + 1] = p
                end
            end
            mirrorPending = open
            if found then self:message("Hinten gegenphasig abgemischt - korrigiert", colors.lime) end
        end
        if data then
        -- Equalizer + Verstärkung über 100% mit Limiter (nur wenn nötig; Änderungen gelten ab dem nächsten Block)
        local boost = math.max(1, math.min(eq.MAX_VOLUME, tonumber(self.cfg.volume) or 1))
        local userKey = eq.key(self.cfg.eq)
        if self.eqPaused and self.eqPaused ~= userKey then self.eqPaused = nil end -- EQ geändert: neu versuchen
        local settings = self.eqPaused and {} or self.cfg.eq
        local key = eq.key(settings) .. (boost > 1 and "|boost" or "")
        if key ~= eqKey then
            eqKey = key
            eqProc = eq.new(settings, info.channels, audio.RATE, boost)
            self.dspLoad = nil
        end
        if eqProc then
            eqProc:setGain(boost)
            local t0 = wallClock()
            data = eqProc:process(data)
            local load = (wallClock() - t0) / ((#data / outFrameBytes) / audio.RATE)
            self.dspLoad = self.dspLoad and (self.dspLoad * 0.6 + load * 0.4) or load
            self.limiting = eqProc.limited > 0
            -- Schutz: braucht der EQ zu viel Rechenzeit, hängt sonst alles (Ton, Bildschirm, Bedienung)
            if not self.eqPaused and eq.active(self.cfg.eq) and self.dspLoad > EQ_MAX_LOAD then
                self.eqPaused = userKey
                self:message(("EQ pausiert: Computer zu langsam (%d%% Last)"):format(
                    math.floor(self.dspLoad * 100 + 0.5)), colors.orange)
            end
        else
            self.limiting = false
            self.dspLoad = nil
        end
        self:send(data, info.channels)
        self.sent = self.sent + #data / outFrameBytes
        end
    end
end

function Player:closeSource()
    if self.src then self.src:close() end
    self.src = nil
end

--- Spielt ab `index`/`startPos` und danach die Warteschlange weiter.
function Player:playLoop(startPos)
    self:stopSpeakers()
    local pos = startPos or 0
    local failures = 0
    while true do
        local track = self:current()
        if not track then
            self.status = "stopped"
            self:notify()
            return
        end
        self.status = "loading"
        self.trackBase = pos
        self.err = nil
        self:notify()
        local ok, err = pcall(self.playTrack, self, track, pos)
        self:closeSource()
        if not ok then
            if err == INTERRUPT then error(INTERRUPT, 0) end
            failures = failures + 1
            self.err = tostring(err)
            -- Grund zuerst: die Leiste ist schmal und schneidet hinten ab
            self:message(tostring(err) .. " - " .. track.name, colors.red)
            if failures >= #self.queue then
                self.status = "stopped"
                self:notify()
                return
            end
        else
            failures = 0
        end
        pos = 0
        local loop = self.cfg.loop or "off"
        if loop == "one" then
            -- gleicher Track nochmal (bei Fehler anhalten statt endlos zu wiederholen)
            if not ok then
                self.status = "stopped"
                self:notify()
                return
            end
        elseif self.index < #self.queue then
            self.index = self.index + 1
        elseif loop == "all" then
            self.index = 1
        else
            -- Ende: warten, bis die Speaker fertig sind
            while self:queued() > 0.05 do self:sleep(0.25) end
            self.status = "stopped"
            self.trackBase, self.sent = 0, 0
            self:saveQueue()
            self:notify()
            return
        end
        self:saveQueue()
    end
end

--- Testton auf einer oder mehreren Gruppen nacheinander.
-- sets: Liste von { speakers = {namen}, id = gruppenId, low = bool }
function Player:test(sets)
    self:stopSpeakers()
    self:applySpeakers()
    self.status = "testing"
    local beep = audio.beep(440, 0.6)
    local low = audio.beep(60, 0.8, 120)
    for _, set in ipairs(sets) do
        self.testing = set.id
        self.testingSpeakers = set.speakers
        self:notify()
        for _, name in ipairs(set.speakers) do
            if isSpeaker(name) then
                local sp = peripheral.wrap(name)
                pcall(sp.setGroup, self.syncGroup)
                local ok, err = pcall(sp.playAudio, set.low and low or beep, 1)
                if not ok then self:message(name .. ": " .. tostring(err), colors.red) end
            end
        end
        self:sleep(#sets > 1 and 1.2 or 0.9)
    end
    self.testing = nil
    self.testingSpeakers = nil
    self.status = "stopped"
    self:notify()
end

function Player:handle(cmd)
    local op = cmd.op
    local function run(fn, ...)
        self.busy = true
        local ok, err = pcall(fn, self, ...)
        self.busy = false
        self:closeSource()
        if not ok and err ~= INTERRUPT then
            self.status = "stopped"
            self.err = tostring(err)
            self:message(tostring(err), colors.red)
        end
    end

    if op == "toggle" then
        if self.status == "playing" or self.status == "loading" then op = "pause"
        elseif self.status == "paused" then op = "resume"
        else op = "play" end
    end

    if op == "play" then
        if cmd.index then self.index = cmd.index end
        self.pausedAt = 0
        self:saveQueue()
        run(self.playLoop, cmd.pos or 0)
    elseif op == "pause" then
        if self.status == "playing" or self.status == "loading" then
            self.pausedAt = self:position()
            self:stopSpeakers()
            self.status = "paused"
            self:notify()
        end
    elseif op == "resume" then
        run(self.playLoop, self.pausedAt or 0)
    elseif op == "stop" then
        self:stopSpeakers()
        self.status = "stopped"
        self.pausedAt = 0
        self.trackBase, self.sent = 0, 0
        self:notify()
    elseif op == "seek" then
        if self.status == "paused" then
            self.pausedAt = cmd.pos
            self:notify()
        else
            run(self.playLoop, cmd.pos)
        end
    elseif op == "next" or op == "prev" then
        local n = #self.queue
        if n == 0 then return end
        if op == "next" then
            self.index = self.index % n + 1
        else
            self.index = (self.index - 2) % n + 1
        end
        if self.status == "stopped" or self.status == "paused" then
            self.status = "stopped"
            self.pausedAt = 0
            self:saveQueue()
            self:notify()
        else
            self:saveQueue()
            run(self.playLoop, 0)
        end
    elseif op == "test" then
        local wasPlaying = self.status == "playing" or self.status == "loading"
        if wasPlaying then
            self.pausedAt = self:position()
        end
        run(self.test, cmd.sets)
        if wasPlaying then
            self.status = "paused"
            self:notify()
        end
    end
end

--- Hauptschleife der Player-Coroutine.
function Player:run()
    while true do
        if self.cmd then
            local cmd = self.cmd
            self.cmd = nil
            self:handle(cmd)
        else
            os.pullEvent()
        end
    end
end

return Player
