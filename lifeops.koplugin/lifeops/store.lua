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

-- JSON nulls arrive as a special value that is "true" in Lua; turn them into nil.
-- Decoded tables also carry a hidden "this was a JSON object/array" tag, and the
-- JSON writer obeys it: a list that was saved empty ({}) comes back tagged as an
-- object, and anything added to it later is silently dropped when it's saved
-- again. That is what emptied the outgoing queue. So the tag comes off here.
local function denull(v)
    if v == rapidjson.null then return nil end
    if type(v) == "table" then
        setmetatable(v, nil)
        for k, x in pairs(v) do v[k] = denull(x) end
    end
    return v
end

-- Before saving: lists with gaps (line 2 typed, line 1 empty) would also be
-- dropped by the JSON writer, so fill the gaps with false.
local function tidy(v, depth)
    if type(v) ~= "table" or (depth or 0) > 20 then return v end
    setmetatable(v, nil)
    local max, ints, other = 0, 0, false
    for k in pairs(v) do
        if type(k) == "number" and k >= 1 and k == math.floor(k) then
            ints = ints + 1
            if k > max then max = k end
        else
            other = true
        end
    end
    if ints > 0 and not other and max ~= ints and max <= 10000 then
        for i = 1, max do if v[i] == nil then v[i] = false end end
    end
    for k, x in pairs(v) do v[k] = tidy(x, (depth or 0) + 1) end
    return v
end
Store.tidy = tidy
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
    local okj, text = pcall(rapidjson.encode, tidy(data))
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
    local list = {}
    for _, e in ipairs(Store.queue()) do list[#list + 1] = e end
    list[#list + 1] = entry
    Store.write("queue", { entries = list })
end

function Store.dropSent(ids)
    local done = {}
    for _, id in ipairs(ids) do done[id] = true end
    local keep = {}
    for _, e in ipairs(Store.queue()) do if not done[e.id] then keep[#keep + 1] = e end end
    Store.write("queue", { entries = keep })
end

return Store
