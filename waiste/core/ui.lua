--- Kleines UI-Toolkit für Waiste-Apps (Maus + Tastatur, Advanced Computer).
--
-- Jedes Frame wird komplett neu gezeichnet. Beim Zeichnen werden klickbare Bereiche registriert;
-- ui:hit(x, y) findet später den obersten Bereich unter dem Mauszeiger.
--
--     local ui = require "core.ui"
--     local screen = ui.new(term.current())
--     screen:begin()
--     screen:button(2, 2, "Hallo", { onClick = function() ... end })
--     screen:finish()

local ui = {}

--- Wandelt UTF-8-Umlaute (ä, ö, ü, ß, ...) in den Zeichensatz von ComputerCraft um.
function ui.latin(s)
    s = tostring(s)
    s = s:gsub("\195([\128-\191])", function(c) return string.char(c:byte() + 64) end)
    s = s:gsub("\194([\160-\191])", "%1")
    return s
end

--- Kürzt einen Text auf `width` Zeichen (mit ".." am Ende).
function ui.fit(s, width, pad)
    s = ui.latin(s)
    if width <= 0 then return "" end
    if #s > width then
        if width <= 2 then return s:sub(1, width) end
        s = s:sub(1, width - 2) .. ".."
    end
    if pad and #s < width then s = s .. (" "):rep(width - #s) end
    return s
end

function ui.formatTime(seconds)
    if not seconds or seconds ~= seconds or seconds < 0 then return "--:--" end
    seconds = math.floor(seconds)
    local h = math.floor(seconds / 3600)
    local m = math.floor(seconds / 60) % 60
    local s = seconds % 60
    if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
    return ("%02d:%02d"):format(m, s)
end

local Screen = {}
Screen.__index = Screen

--- Erstellt einen Bildschirm (gepuffert über ein unsichtbares Fenster, damit nichts flackert).
function ui.new(parent)
    local w, h = parent.getSize()
    local self = setmetatable({
        parent = parent,
        win = window.create(parent, 1, 1, w, h, false),
        regions = {},
        w = w, h = h,
    }, Screen)
    return self
end

function Screen:resize()
    local w, h = self.parent.getSize()
    if w ~= self.w or h ~= self.h then
        self.w, self.h = w, h
        self.win.reposition(1, 1, w, h)
    end
end

function Screen:begin(bg)
    self:resize()
    self.regions = {}
    self.cursor = nil
    self.win.setVisible(false)
    self.win.setBackgroundColor(bg or colors.black)
    self.win.clear()
end

function Screen:finish()
    self.win.setVisible(true)
    self.win.redraw()
    if self.cursor then
        self.win.setCursorPos(self.cursor[1], self.cursor[2])
        self.win.setTextColor(self.cursor[3] or colors.white)
        self.win.setCursorBlink(true)
    else
        self.win.setCursorBlink(false)
    end
end

function Screen:text(x, y, s, fg, bg)
    s = ui.latin(s)
    if y < 1 or y > self.h then return end
    self.win.setCursorPos(x, y)
    if fg then self.win.setTextColor(fg) end
    if bg then self.win.setBackgroundColor(bg) end
    self.win.write(s)
end

function Screen:fill(x, y, w, h, bg, char, fg)
    if w <= 0 or h <= 0 then return end
    local line = (char or " "):rep(w)
    self.win.setBackgroundColor(bg)
    if fg then self.win.setTextColor(fg) end
    for yy = y, y + h - 1 do
        if yy >= 1 and yy <= self.h then
            self.win.setCursorPos(x, yy)
            self.win.write(line)
        end
    end
end

--- Registriert einen klickbaren Bereich. Spätere Bereiche liegen oben.
-- handler: { onClick(x, y, button), onScroll(dir, x, y), onDrag(x, y), onDrop(x, y), data = ... }
function Screen:region(x, y, w, h, handler)
    handler.x, handler.y, handler.w, handler.h = x, y, w, h
    self.regions[#self.regions + 1] = handler
    return handler
end

function Screen:hit(x, y, field)
    for i = #self.regions, 1, -1 do
        local r = self.regions[i]
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h and (not field or r[field]) then
            return r
        end
    end
end

--- Zeichnet einen Button "[ label ]" bzw. " label " und registriert ihn.
-- opts: fg, bg, width, onClick, disabled
function Screen:button(x, y, label, opts)
    opts = opts or {}
    local text = " " .. ui.latin(label) .. " "
    if opts.width then text = ui.fit(text, opts.width, true) end
    local bg = opts.bg or colors.gray
    local fg = opts.fg or colors.white
    if opts.disabled then fg = colors.lightGray; bg = opts.disabledBg or colors.gray end
    self:text(x, y, text, fg, bg)
    if not opts.disabled and opts.onClick then
        self:region(x, y, #text, 1, { onClick = opts.onClick, tooltip = opts.tooltip })
    end
    return x + #text
end

--- Zeigt ein Popup-Menü an und wartet auf eine Auswahl.
-- @param items Liste von { label = "...", value = ..., fg = color }
-- @return value der Auswahl oder nil
function ui.menu(target, x, y, items, title)
    local w, h = target.getSize()
    local width = title and #ui.latin(title) + 2 or 4
    for _, item in ipairs(items) do width = math.max(width, #ui.latin(item.label) + 2) end
    width = math.min(width, w)
    local height = #items + (title and 1 or 0)
    local maxRows = h - 2
    local scroll = 0
    if height > maxRows then height = maxRows end
    if x + width - 1 > w then x = w - width + 1 end
    if y + height - 1 > h then y = h - height + 1 end
    if x < 1 then x = 1 end
    if y < 1 then y = 1 end
    local listTop = y + (title and 1 or 0)
    local visible = height - (title and 1 or 0)

    local function draw()
        if title then
            target.setCursorPos(x, y)
            target.setBackgroundColor(colors.gray)
            target.setTextColor(colors.yellow)
            target.write(ui.fit(" " .. title, width, true))
        end
        for i = 1, visible do
            local item = items[i + scroll]
            target.setCursorPos(x, listTop + i - 1)
            target.setBackgroundColor(colors.lightGray)
            target.setTextColor(item and item.fg or colors.black)
            target.write(ui.fit(item and (" " .. item.label) or "", width, true))
        end
    end

    target.setCursorBlink(false)
    while true do
        draw()
        local ev, a, b, c = os.pullEvent()
        if ev == "mouse_click" or ev == "monitor_touch" then
            local mx, my = b, c
            if mx >= x and mx < x + width and my >= listTop and my < listTop + visible then
                local item = items[my - listTop + 1 + scroll]
                if item then return item.value end
            elseif not (mx >= x and mx < x + width and my == y) then
                return nil
            end
        elseif ev == "mouse_scroll" then
            scroll = math.max(0, math.min(#items - visible, scroll + a))
        elseif ev == "key" and a == keys.escape then
            return nil
        end
    end
end

--- Fragt einen Text ab (Dialogfenster in der Mitte).
-- @return eingegebener Text oder nil bei Abbruch (leere Eingabe)
function ui.prompt(target, title, default, hint)
    local w, h = target.getSize()
    local bw = math.min(w - 2, math.max(30, #ui.latin(title) + 4))
    local bh = hint and 6 or 5
    local bx = math.floor((w - bw) / 2) + 1
    local by = math.floor((h - bh) / 2) + 1
    local win = window.create(target, bx, by, bw, bh)
    win.setBackgroundColor(colors.gray)
    win.clear()
    win.setCursorPos(2, 2)
    win.setTextColor(colors.yellow)
    win.write(ui.fit(title, bw - 2))
    if hint then
        win.setCursorPos(2, bh - 1)
        win.setTextColor(colors.lightGray)
        win.write(ui.fit(hint, bw - 2))
    end
    local input = window.create(win, 2, 4, bw - 2, 1)
    input.setBackgroundColor(colors.black)
    input.setTextColor(colors.white)
    input.clear()
    local old = term.redirect(input)
    input.setCursorPos(1, 1)
    local ok, result = pcall(read, nil, nil, nil, default)
    term.redirect(old)
    if not ok then error(result, 0) end
    if result == nil or result == "" then return nil end
    return result
end

--- Zeigt eine Meldung an, bis eine Taste/Klick kommt.
function ui.alert(target, title, lines)
    local w, h = target.getSize()
    if type(lines) == "string" then lines = { lines } end
    local wrapped = {}
    local bw = math.min(w - 2, 44)
    for _, line in ipairs(lines) do
        line = ui.latin(line)
        while #line > bw - 2 do
            local cut = line:sub(1, bw - 2):match("^.*() ") or (bw - 1)
            wrapped[#wrapped + 1] = line:sub(1, cut - 1)
            line = line:sub(cut):gsub("^ +", "")
        end
        wrapped[#wrapped + 1] = line
    end
    local bh = math.min(h - 2, #wrapped + 4)
    local bx = math.floor((w - bw) / 2) + 1
    local by = math.floor((h - bh) / 2) + 1
    local win = window.create(target, bx, by, bw, bh)
    win.setBackgroundColor(colors.gray)
    win.clear()
    win.setCursorPos(2, 2)
    win.setTextColor(colors.yellow)
    win.write(ui.fit(title, bw - 2))
    win.setTextColor(colors.white)
    for i = 1, bh - 4 do
        win.setCursorPos(2, 2 + i)
        win.write(wrapped[i] or "")
    end
    win.setCursorPos(bw - 5, bh)
    win.setBackgroundColor(colors.lightGray)
    win.setTextColor(colors.black)
    win.write(" OK ")
    while true do
        local ev = os.pullEvent()
        if ev == "mouse_click" or ev == "key" or ev == "monitor_touch" then return end
    end
end

--- Ja/Nein-Frage.
function ui.confirm(target, title, text)
    local items = {
        { label = "Ja", value = true, fg = colors.green },
        { label = "Nein", value = false, fg = colors.red },
    }
    local w, h = target.getSize()
    return ui.menu(target, math.floor(w / 2) - 8, math.floor(h / 2) - 1, items, title .. (text and (": " .. text) or "")) == true
end

return ui
