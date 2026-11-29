--[[
Numbers worked out on the Kindle itself, so the lock screen is right even
when it hasn't synced: reading days this week and the current streak.
A day counts when it has at least 5 minutes of reading (Life Ops' default).
]]
local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")

local LocalStats = {}
local DB = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
local MIN_SECONDS = 5 * 60

-- seconds read per local day ("YYYY-MM-DD") over the last `days` days
function LocalStats.perDay(days)
    local out = {}
    if lfs.attributes(DB, "mode") ~= "file" then return out end
    local since = os.time() - days * 86400
    pcall(function()
        local conn = SQ3.open(DB)
        local stmt = conn:prepare("SELECT start_time, duration FROM page_stat_data WHERE start_time >= ?;")
        stmt:reset():bind(since)
        local row = stmt:step()
        while row do
            local d = os.date("%Y-%m-%d", tonumber(row[1]))
            out[d] = (out[d] or 0) + (tonumber(row[2]) or 0)
            row = stmt:step()
        end
        stmt:close()
        conn:close()
    end)
    return out
end

-- Monday..Sunday of this week: true when that day counts
function LocalStats.weekDots(per_day, now)
    now = now or os.time()
    local t = os.date("*t", now)
    local wd = (t.wday + 5) % 7 -- Monday = 0
    local dots = {}
    for i = 0, 6 do
        local ts = now + (i - wd) * 86400
        local d = os.date("%Y-%m-%d", ts)
        dots[i + 1] = { read = (per_day[d] or 0) >= MIN_SECONDS, future = i > wd, today = i == wd }
    end
    return dots
end

-- consecutive counting days back from today (from yesterday if today isn't there yet)
function LocalStats.streak(per_day, now)
    now = now or os.time()
    local n, ts = 0, now
    if (per_day[os.date("%Y-%m-%d", ts)] or 0) < MIN_SECONDS then ts = ts - 86400 end
    while (per_day[os.date("%Y-%m-%d", ts)] or 0) >= MIN_SECONDS do
        n = n + 1
        ts = ts - 86400
    end
    return n
end

return LocalStats
