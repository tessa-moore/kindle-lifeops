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

-- the last thing that went wrong saving a file (shown in Sync details, and once on screen)
Store.last_error = nil
local warned = false
local function failed(what, err)
    Store.last_error = what .. ": " .. tostring(err)
    require("logger").err("LifeOps store:", Store.last_error)
    if not warned then
        warned = true
        pcall(function()
            local UIManager = require("ui/uimanager")
            UIManager:show(require("ui/widget/infomessage"):new{
                text = "Life Ops couldn't save to the Kindle's storage:\n" .. Store.last_error, timeout = 8 })
        end)
    end
    return false
end

function Store.write(name, data)
    if lfs.attributes(Store.DIR, "mode") ~= "directory" then
        local ok, err = lfs.mkdir(Store.DIR)
        if not ok then return failed("make folder " .. Store.DIR, err) end
    end
    local okj, text = pcall(rapidjson.encode, data)
    if not okj or not text then return failed("encode " .. name, text) end
    local tmp = path(name) .. ".tmp"
    local f, err = io.open(tmp, "w")
    if not f then return failed("open " .. tmp, err) end
    local okw, werr = f:write(text)
    f:close()
    if not okw then return failed("write " .. tmp, werr) end
    local okr, rerr = os.rename(tmp, path(name))
    if not okr then
        -- some file systems won't rename over an existing file: remove it first
        os.remove(path(name))
        okr, rerr = os.rename(tmp, path(name))
        if not okr then return failed("rename " .. tmp, rerr) end
    end
    return true
end

-- can we write here at all? (for Sync details)
function Store.selfTest()
    local out = {}
    table.insert(out, "Folder: " .. Store.DIR .. " (full path " .. (lfs.currentdir() or "?") .. ")")
    local p = Store.DIR .. "/selftest.tmp"
    local f, err = io.open(p, "w")
    if not f then
        table.insert(out, "Storage: NOT writable (" .. tostring(err) .. ")")
    else
        f:write("ok"); f:close()
        local r = io.open(p, "r")
        local back = r and r:read("*a"); if r then r:close() end
        os.remove(p)
        table.insert(out, "Storage: " .. (back == "ok" and "writable" or "wrote but couldn't read back"))
    end
    local pipe = io.popen("df -k " .. Store.DIR .. " 2>/dev/null | tail -1")
    if pipe then
        local line = pipe:read("*a") or ""
        pipe:close()
        local avail = tonumber(line:match("%S+%s+%d+%s+%d+%s+(%d+)"))
        if avail then table.insert(out, "Free space: " .. math.floor(avail / 1024) .. " MB") end
        if line:find("ro,") then table.insert(out, "The storage is read-only") end
    end
    local m = io.popen("grep ' /mnt/us ' /proc/mounts 2>/dev/null")
    if m then
        local line = m:read("*a") or ""
        m:close()
        if line:match("%s(ro)[,%s]") then table.insert(out, "WARNING: /mnt/us is mounted read-only") end
    end
    if Store.last_error then table.insert(out, "Last save error: " .. Store.last_error) end
    return table.concat(out, "\n")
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
