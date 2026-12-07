--- Wiedergabe-Engine: Warteschlange, Streaming, Verteilung der Kanäle auf die Speaker-Gruppen.
--
-- Läuft als eigene Coroutine (parallel zur Oberfläche). Die Oberfläche schickt Befehle mit
-- player:command{...}. Alles Warten läuft über player:wait(), damit ein neuer Befehl die
-- laufende Wiedergabe sofort unterbrechen kann.

local audio = require "apps.surround.audio"
local room = require "apps.surround.room"
local library = require "apps.surround.library"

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
    for _, g in ipairs(cfg.groups) do
        local channel = room.channelOf(cfg, g)
        local mode = room.modeOf(cfg, g)
        for _, name in ipairs(g.speakers) do
            if isSpeaker(name) then
                local sp = peripheral.wrap(name)
                pcall(sp.setGroup, self.syncGroup)
                pcall(sp.setMode, mode)
                if cfg.range and cfg.range > 0 then pcall(sp.setRange, cfg.range) end
                routes[#routes + 1] = { speaker = sp, name = name, channel = channel, group = g }
            end
        end
    end
    self.routes = routes
    self.dirty = false
    return routes
end

function Player:stopSpeakers()
    for _, g in ipairs(self.cfg.groups) do
        for _, name in ipairs(g.speakers) do
            if isSpeaker(name) then pcall(peripheral.call, name, "stop") end
        end
    end
end

--- Sekunden, die noch in den Speakern warten.
function Player:queued()
    local r = self.routes[1]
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

--- Schickt einen Block an alle Speaker und wartet, bis alle ihn angenommen haben.
function Player:send(data, count)
    if self.dirty then self:applySpeakers() end
    if #self.routes == 0 then error("Keine Speaker im Raum platziert (oder alle offline)", 0) end
    local master = self.cfg.volume or 1
    local mixes = {}
    local pending = {}
    for _, r in ipairs(self.routes) do
        local list = audio.route(r.channel, count)
        local vol = math.max(0, math.min(3, master * (r.group.volume or 1)))
        local sp = r.speaker
        if #list == 1 then
            local index = list[1]
            pending[#pending + 1] = { r = r, fn = function() return sp.playChannel(data, count, index, vol) end }
        else
            local key = table.concat(list, ",")
            if not mixes[key] then mixes[key] = audio.mixdown(data, count, list) end
            local mono = mixes[key]
            pending[#pending + 1] = { r = r, fn = function() return sp.playAudio(mono, vol) end }
        end
    end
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

function Player:playTrack(track, startPos)
    local src, err = self:openSource(track)
    if not src then error(err, 0) end
    self.src = src
    local header = src:header()
    local info, perr = audio.parseWav(header, src.size)
    if not info then error(perr, 0) end
    self.infoCache[library.key(track)] = info
    track.duration = info.duration

    local frameBytes = info.frameBytes
    local startFrame = math.max(0, math.min(info.frames - 1, math.floor((startPos or 0) * audio.RATE)))
    if src.chunk then
        src.chunk = math.max(512 * 1024, math.min(4 * 1024 * 1024, frameBytes * audio.RATE * 4))
    end
    src:setLimit(info.dataOffset + info.dataBytes)
    src:seek(info.dataOffset + startFrame * frameBytes)

    self:applySpeakers()
    self.trackBase = startFrame / audio.RATE
    self.sent = 0
    self.status = "playing"
    self:notify()

    local chunkFrames = math.min(24000, math.floor(audio.MAX_SAMPLES / info.channels))
    while true do
        local data = src:read(chunkFrames * frameBytes)
        if not data or #data < frameBytes then break end
        data = data:sub(1, #data - #data % frameBytes)
        self:send(data, info.channels)
        self.sent = self.sent + #data / frameBytes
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
            self:message(track.name .. ": " .. tostring(err), colors.red)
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
