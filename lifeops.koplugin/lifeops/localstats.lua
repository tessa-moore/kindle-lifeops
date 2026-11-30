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

-- minutes and pages for today, this week (Monday start) and this month, plus pace per book
function LocalStats.summary(now)
    now = now or os.time()
    local out = { min_today = 0, min_week = 0, min_month = 0, pages_today = 0, pages_week = 0, pages_month = 0, pace = {} }
    if lfs.attributes(DB, "mode") ~= "file" then return out end
    local t = os.date("*t", now)
    local today0 = os.time({ year = t.year, month = t.month, day = t.day, hour = 0 })
    local week0 = today0 - ((t.wday + 5) % 7) * 86400
    local month0 = os.time({ year = t.year, month = t.month, day = 1, hour = 0 })
    pcall(function()
        local conn = SQ3.open(DB)
        local stmt = conn:prepare("SELECT id_book, page, start_time, duration FROM page_stat_data WHERE start_time >= ?;")
        stmt:reset():bind(math.min(week0, month0))
        local seen_t, seen_w, seen_m = {}, {}, {}
        local row = stmt:step()
        while row do
            local id, page, st, dur = tonumber(row[1]), tonumber(row[2]), tonumber(row[3]), tonumber(row[4]) or 0
            local key = id .. ":" .. page
            if st >= month0 then
                out.min_month = out.min_month + dur
                if not seen_m[key] then seen_m[key] = true; out.pages_month = out.pages_month + 1 end
            end
            if st >= week0 then
                out.min_week = out.min_week + dur
                if not seen_w[key] then seen_w[key] = true; out.pages_week = out.pages_week + 1 end
            end
            if st >= today0 then
                out.min_today = out.min_today + dur
                if not seen_t[key] then seen_t[key] = true; out.pages_today = out.pages_today + 1 end
            end
            row = stmt:step()
        end
        stmt:close()
        local res = conn:exec("SELECT md5, total_read_time, total_read_pages FROM book;")
        if res then
            for i = 1, #res[1] do
                local secs, pages = tonumber(res[2][i]) or 0, tonumber(res[3][i]) or 0
                if res[1][i] and secs >= 600 and pages >= 10 then out.pace[res[1][i]] = secs / pages end
            end
        end
        conn:close()
    end)
    out.min_today = math.floor(out.min_today / 60 + 0.5)
    out.min_week = math.floor(out.min_week / 60 + 0.5)
    out.min_month = math.floor(out.min_month / 60 + 0.5)
    return out
end

return LocalStats
