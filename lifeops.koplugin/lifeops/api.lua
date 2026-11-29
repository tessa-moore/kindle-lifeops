--[[
Talks to Life Ops. Tokens come from a file Tessa copies onto the Kindle
herself (koreader/lifeops_tokens.txt), so they never pass through a chat:

    write=lof_...
    read=lof_...
(sync= / stats= also work, as in the Mac test file ~/.life-ops-kindle-tokens)
]]
local DataStorage = require("datastorage")
local http = require("socket.http")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socket = require("socket")
local socketutil = require("socketutil")
local logger = require("logger")

local Api = {}

Api.BASE = "https://drraofygcujhcrjugllo.supabase.co/functions/v1/"
Api.TOKEN_FILE = DataStorage:getDataDir() .. "/lifeops_tokens.txt"

-- keys whose value is always a JSON list, even when empty
local LIST_KEYS = { books = true, sessions = true, highlights = true, entries = true, authors = true,
    lines = true, items = true, steps_done = true, steps_skipped = true }

local function prep(v, key)
    if type(v) ~= "table" then return v end
    local n = #v
    if n > 0 or (key and LIST_KEYS[key] and next(v) == nil) then
        local arr = {}
        for i = 1, n do arr[i] = prep(v[i]) end
        return rapidjson.array(arr)
    end
    local obj = {}
    for k, val in pairs(v) do obj[k] = prep(val, k) end
    return obj
end

function Api.tokens()
    local f = io.open(Api.TOKEN_FILE, "r")
    if not f then return nil end
    local t = {}
    for line in f:lines() do
        local k, v = line:match("^%s*(%w+)%s*=%s*(%S+)")
        if k then t[k:lower()] = v end
    end
    f:close()
    -- the Mac test file uses sync= / stats= for the same two tokens
    t.write = t.write or t.sync
    t.read = t.read or t.stats
    if not (t.write and t.read) then return nil end
    return t
end

-- a short log of every request (status codes only, never what was written),
-- kept in settings/lifeops/sync-log.txt for "Sync details"
function Api.log(line)
    local DS = require("datastorage")
    local p = DS:getSettingsDir() .. "/lifeops/sync-log.txt"
    local lines = {}
    local f = io.open(p, "r")
    if f then for l in f:lines() do table.insert(lines, l) end f:close() end
    table.insert(lines, os.date("%H:%M:%S ") .. line)
    while #lines > 60 do table.remove(lines, 1) end
    Api.memlog = Api.memlog or {}
    table.insert(Api.memlog, lines[#lines])
    local err
    f, err = io.open(p, "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close()
    else Api.log_error = tostring(err) end
end

function Api.readLog()
    local DS = require("datastorage")
    local f = io.open(DS:getSettingsDir() .. "/lifeops/sync-log.txt", "r")
    local t = f and f:read("*a") or ""
    if f then f:close() end
    if t == "" and Api.memlog and #Api.memlog > 0 then
        -- the file couldn't be written: show this session's requests from memory
        t = "(log file couldn't be saved: " .. tostring(Api.log_error) .. ")\n" .. table.concat(Api.memlog, "\n")
    end
    return t
end

local function call(method, path, token, body)
    if not token then Api.log(method .. " " .. path:match("^[^?]+") .. " → no token in lifeops_tokens.txt"); return nil, "no token" end
    local sink = {}
    local payload = body and rapidjson.encode(prep(body)) or nil
    local req = {
        url = Api.BASE .. path, method = method, sink = ltn12.sink.table(sink),
        headers = { ["Authorization"] = "Bearer " .. token, ["Accept"] = "application/json" },
    }
    if payload then
        req.source = ltn12.source.string(payload)
        req.headers["Content-Type"] = "application/json"
        req.headers["Content-Length"] = tostring(#payload)
    end
    socketutil:set_timeout(15, 60)
    local code, headers, status = socket.skip(1, http.request(req))
    socketutil:reset_timeout()
    local short = path:match("^[^?]+")
    if headers == nil then
        logger.warn("LifeOps:", path, "network error", status or code)
        Api.log(method .. " " .. short .. " → network error: " .. tostring(status or code))
        return nil, "network"
    end
    local text = table.concat(sink)
    local ok, data = pcall(rapidjson.decode, text)
    local n = tonumber(code)
    if not n or n < 200 or n >= 300 then
        local msg = ok and type(data) == "table" and data.error or ("HTTP " .. tostring(code))
        logger.warn("LifeOps:", path, code, msg)
        Api.log(method .. " " .. short .. " → " .. tostring(code) .. " " .. tostring(msg))
        return nil, msg, code
    end
    Api.log(method .. " " .. short .. " → " .. tostring(code) .. (payload and (" (" .. #payload .. " bytes sent)") or ""))
    if not ok then return nil, "bad answer" end
    return require("lifeops/store").denull(data)
end

function Api.sync(body) local t = Api.tokens() or {} return call("POST", "kindle-sync", t.write, body) end
function Api.entries(body) local t = Api.tokens() or {} return call("POST", "kindle-entries", t.write, body) end
function Api.stats() local t = Api.tokens() or {} return call("GET", "kindle-stats?tz=Europe/London", t.read) end
function Api.today(part, have)
    local t = Api.tokens() or {}
    local q = "kindle-today?tz=Europe/London&for=" .. part
    if have then q = q .. "&have=" .. tostring(have) end
    return call("GET", q, t.read)
end

local function enc(v)
    return (tostring(v):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end
function Api.month(ym) local t = Api.tokens() or {} return call("GET", "kindle-month?tz=Europe/London&month=" .. enc(ym), t.read) end
function Api.author(name) local t = Api.tokens() or {} return call("GET", "kindle-author?tz=Europe/London&name=" .. enc(name), t.read) end
function Api.series(name) local t = Api.tokens() or {} return call("GET", "kindle-series?tz=Europe/London&name=" .. enc(name), t.read) end

return Api
