--- Kleine Hilfsfunktionen zum Speichern von Einstellungen als JSON unter /waiste/data.
local store = {}

store.DIR = "/waiste/data"

local function path(name)
    return fs.combine(store.DIR, name .. ".json")
end

--- Liest eine gespeicherte Tabelle. Gibt `default` zurück, wenn nichts gespeichert ist.
function store.load(name, default)
    local p = path(name)
    if not fs.exists(p) then return default end
    local h = fs.open(p, "r")
    if not h then return default end
    local text = h.readAll()
    h.close()
    local ok, data = pcall(textutils.unserializeJSON, text)
    if not ok or type(data) ~= "table" then return default end
    return data
end

--- Speichert eine Tabelle (erst in eine Temp-Datei, damit nichts kaputtgeht).
function store.save(name, data)
    if not fs.exists(store.DIR) then fs.makeDir(store.DIR) end
    local p = path(name)
    local tmp = p .. ".tmp"
    local h = assert(fs.open(tmp, "w"))
    h.write(textutils.serializeJSON(data))
    h.close()
    if fs.exists(p) then fs.delete(p) end
    fs.move(tmp, p)
end

--- Füllt fehlende Felder in `t` mit Werten aus `defaults` (rekursiv).
function store.defaults(t, defaults)
    if type(t) ~= "table" then t = {} end
    for k, v in pairs(defaults) do
        if t[k] == nil then
            if type(v) == "table" then
                t[k] = store.defaults({}, v)
            else
                t[k] = v
            end
        elseif type(v) == "table" and type(t[k]) == "table" and next(v) ~= nil and v[1] == nil then
            store.defaults(t[k], v)
        end
    end
    return t
end

return store
