--[[
Small JSON files in koreader/settings/lifeops/:
  state.json   last sync times
  stats.json   last kindle-stats answer
  today-<part>.json   last kindle-today answer for that part
  queue.json   entries written on the Kindle, waiting to be sent
]]
local DataStorage = require("datastorage")
local rapidjson = require("rapidjson")
local lfs = require("libs/libkoreader-lfs")

local Store = {}
Store.DIR = DataStorage:getSettingsDir() .. "/lifeops"

-- JSON nulls arrive as a special value that is "true" in Lua; turn them into nil
local function denull(v)
    if v == rapidjson.null then return nil end
    if type(v) == "table" then
        for k, x in pairs(v) do v[k] = denull(x) end
    end
    return v
end
Store.denull = denull

local function path(name) return Store.DIR .. "/" .. name .. ".json" end

function Store.read(name, default)
    local f = io.open(path(name), "r")
    if not f then return default end
    local text = f:read("*a")
    f:close()
    local ok, data = pcall(rapidjson.decode, text)
    if ok and type(data) == "table" then return denull(data) end
    return default
end

function Store.write(name, data)
    if lfs.attributes(Store.DIR, "mode") ~= "directory" then lfs.mkdir(Store.DIR) end
    local tmp = path(name) .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    f:write(rapidjson.encode(data))
    f:close()
    return os.rename(tmp, path(name))
end

-- the entry queue: add now, drop only once Life Ops confirms
function Store.queue() return Store.read("queue", { entries = {} }).entries or {} end

function Store.enqueue(entry)
    local q = Store.read("queue", { entries = {} })
    q.entries = q.entries or {}
    table.insert(q.entries, entry)
    Store.write("queue", q)
end

function Store.dropSent(ids)
    local done = {}
    for _, id in ipairs(ids) do done[id] = true end
    local q = Store.read("queue", { entries = {} })
    local keep = {}
    for _, e in ipairs(q.entries or {}) do if not done[e.id] then table.insert(keep, e) end end
    q.entries = keep
    Store.write("queue", q)
end

return Store
