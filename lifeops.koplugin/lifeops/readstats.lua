--[[
Reading numbers worked out on the Kindle from KOReader's statistics database,
so the stats, monthly summary and book pages work offline. Life Ops' own
numbers (kindle-stats, kindle-month) are used on top when they've synced,
because they also count books read elsewhere (Fable, Readest).

A reading day is a London day with at least 5 minutes read.
]]
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")

local Core = require("lifeops/core")

local RS = {}
local DB = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
local MIN_DAY = 5 * 60

local function day(ts) return os.date("%Y-%m-%d", ts) end
RS.day = day

local function ts(date, hour)
    local y, m, d = date:match("(%d+)%-(%d+)%-(%d+)")
    return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = hour or 12 })
end
RS.ts = ts

-- every page view since `since`: { md5, title, authors, page, start, dur }
local cache = { at = 0 }
local function rows(since)
    if cache.since and cache.since <= since and os.time() - cache.at < 30 then return cache.rows, cache.books end
    local out, books = {}, {}
    if lfs.attributes(DB, "mode") ~= "file" then return out, books end
    pcall(function()
        local conn = SQ3.open(DB)
        local res = conn:exec("SELECT id, title, authors, md5, pages FROM book;")
        local by_id = {}
        if res then
            for i = 1, #res[1] do
                local title = tostring(res[2][i] or "")
                if not title:find("^The Daily Edition ·") then
                    by_id[tonumber(res[1][i])] = { md5 = res[4][i], title = title, authors = res[3][i], pages = tonumber(res[5][i]) }
                    books[res[4][i] or ""] = by_id[tonumber(res[1][i])]
                end
            end
        end
        local stmt = conn:prepare("SELECT id_book, page, start_time, duration FROM page_stat_data WHERE start_time >= ? ORDER BY start_time;")
        stmt:reset():bind(math.floor(since))
        local r = stmt:step()
        while r do
            local b = by_id[tonumber(r[1])]
            if b then
                table.insert(out, { md5 = b.md5, page = tonumber(r[2]), start = tonumber(r[3]), dur = tonumber(r[4]) or 0 })
            end
            r = stmt:step()
        end
        stmt:close()
        conn:close()
    end)
    cache = { since = since, at = os.time(), rows = out, books = books }
    return out, books
end

-- per day: minutes, pages, and seconds per book
function RS.days(since)
    local list = rows(since)
    local out = {}
    local seen = {}
    for _, r in ipairs(list) do
        local d = day(r.start)
        local e = out[d] or { secs = 0, pages = 0, books = {} }
        out[d] = e
        e.secs = e.secs + r.dur
        local key = d .. ":" .. (r.md5 or "") .. ":" .. r.page
        if not seen[key] then seen[key] = true; e.pages = e.pages + 1 end
        e.books[r.md5 or ""] = (e.books[r.md5 or ""] or 0) + r.dur
    end
    for _, e in pairs(out) do e.minutes = math.floor(e.secs / 60 + 0.5) end
    return out
end

local function counts(e) return e and e.secs >= MIN_DAY end

-- streaks: current (from today, or yesterday if today isn't there yet) and best ever
function RS.streaks(days)
    local cur, t = 0, os.time()
    if not counts(days[day(t)]) then t = t - 86400 end
    while counts(days[day(t)]) do cur = cur + 1; t = t - 86400 end
    local list = {}
    for d, e in pairs(days) do if counts(e) then table.insert(list, d) end end
    table.sort(list)
    local best, run, prev = 0, 0, nil
    local best_from, best_to, run_from
    for _, d in ipairs(list) do
        if prev and ts(d) - ts(prev) < 1.5 * 86400 then run = run + 1 else run = 1; run_from = d end
        if run > best then best, best_from, best_to = run, run_from, d end
        prev = d
    end
    return cur, best, best_from, best_to
end

-- Monday..Sunday of this week
function RS.week(days, now)
    now = now or os.time()
    local t = os.date("*t", now)
    local wd = (t.wday + 5) % 7
    local out = {}
    for i = 0, 6 do
        local d = day(now + (i - wd) * 86400)
        local e = days[d]
        out[i + 1] = { date = d, minutes = e and e.minutes or 0, pages = e and e.pages or 0, today = i == wd, future = i > wd }
    end
    return out
end

-- the books she's opened on the Kindle, keyed by md5, with file, status and when finished
function RS.library()
    local Library = require("lifeops/library")
    local ok, books = pcall(Library.load)
    books = ok and books or {}
    local by_md5 = {}
    for _, b in ipairs(books) do
        if b.md5 then
            by_md5[b.md5] = b
            if b.status == "complete" and DocSettings:hasSidecarFile(b.file) then
                local ok2, ds = pcall(DocSettings.open, DocSettings, b.file)
                if ok2 and ds then
                    local s = ds:readSetting("summary") or {}
                    b.finished_on = s.modified
                end
            end
        end
    end
    return books, by_md5
end

local function monthBounds(ym)
    local y, m = ym:match("(%d+)%-(%d+)")
    y, m = tonumber(y), tonumber(m)
    local first = os.time({ year = y, month = m, day = 1, hour = 0 })
    local ny, nm = y, m + 1
    if nm > 12 then ny, nm = y + 1, 1 end
    local last = os.time({ year = ny, month = nm, day = 1, hour = 0 }) - 1
    return first, last, y, m
end
RS.monthBounds = monthBounds

function RS.prevMonth(ym)
    local y, m = ym:match("(%d+)%-(%d+)")
    y, m = tonumber(y), tonumber(m) - 1
    if m < 1 then y, m = y - 1, 12 end
    return string.format("%04d-%02d", y, m)
end

local function label3h(h)
    local names = {
        [0] = "after midnight", [3] = "in the small hours", [6] = "before 9 AM", [9] = "mid-morning",
        [12] = "at lunchtime", [15] = "in the afternoon", [18] = "in the early evening", [21] = "after 9 PM",
    }
    return names[h] or ""
end

-- everything on the two monthly summary pages, worked out locally
function RS.month(ym)
    local first, last, y, m = monthBounds(ym)
    local pfirst = monthBounds(RS.prevMonth(ym))
    local list, books = rows(pfirst)
    local days = RS.days(pfirst)
    local now = os.time()
    local upto = math.min(last, now)
    local out = { month = ym, days_read = 0, minutes = 0, minutes_prev = 0, pages = 0, calendar = {}, by_week = {} }
    out.days_in_month_so_far = tonumber(os.date("%d", upto))
    if upto < first then out.days_in_month_so_far = 0 end
    -- days, minutes, pages
    local hours = {}
    for _, r in ipairs(list) do
        if r.start >= first and r.start <= last then
            local h = tonumber(os.date("%H", r.start))
            local block = h - h % 3
            hours[block] = (hours[block] or 0) + r.dur
        elseif r.start >= pfirst and r.start < first then
            out.minutes_prev = out.minutes_prev + r.dur
        end
    end
    out.minutes_prev = math.floor(out.minutes_prev / 60 + 0.5)
    local best_block, best_secs = nil, 0
    for b, s in pairs(hours) do if s > best_secs then best_block, best_secs = b, s end end
    out.favourite_time = best_block and label3h(best_block) or nil

    local _, by_md5 = RS.library()
    local author_secs = {}
    for d = 1, 31 do
        local t = os.time({ year = y, month = m, day = d, hour = 12 })
        if t > last then break end
        local key = day(t)
        local e = days[key]
        local cell = { date = key, minutes = e and e.minutes or 0, future = t > now + 43200 }
        if e then
            out.minutes = out.minutes + e.secs
            out.pages = out.pages + e.pages
            if counts(e) then out.days_read = out.days_read + 1 end
            local top, top_s = nil, 0
            for md5, s in pairs(e.books) do
                if s > top_s then top, top_s = md5, s end
                local bk = by_md5[md5] or books[md5]
                local a = bk and (bk.author or (bk.authors and tostring(bk.authors):match("^[^\n]+"))) or nil
                if a and a ~= "" then
                    a = require("lifeops/library").niceName(a)
                    author_secs[a] = (author_secs[a] or 0) + s
                end
            end
            cell.md5 = top
            cell.book = by_md5[top]
        end
        out.calendar[d] = cell
    end
    out.minutes = math.floor(out.minutes / 60 + 0.5)
    out.pages_per_day = out.days_in_month_so_far > 0 and math.floor(out.pages / out.days_in_month_so_far + 0.5) or 0
    -- weeks, Monday to Sunday, only days inside the month
    local wk
    for d, cell in ipairs(out.calendar) do
        local t = ts(cell.date)
        local wd = (os.date("*t", t).wday + 5) % 7
        if not wk or wd == 0 then
            wk = { from = d, to = d, minutes = 0 }
            table.insert(out.by_week, wk)
        end
        wk.to = d
        wk.minutes = wk.minutes + cell.minutes
    end
    local mon = os.date("%b", first)
    for _, w in ipairs(out.by_week) do
        w.label = (w.from == w.to) and (w.from .. " " .. mon) or (w.from .. "–" .. w.to .. (w == out.by_week[1] and (" " .. mon) or ""))
    end
    -- finished this month and last
    out.finished = {}
    out.books_finished_prev = 0
    local prev_ym = RS.prevMonth(ym)
    for _, b in pairs(by_md5) do
        if b.status == "complete" and b.finished_on then
            if b.finished_on:sub(1, 7) == ym then table.insert(out.finished, b)
            elseif b.finished_on:sub(1, 7) == prev_ym then out.books_finished_prev = out.books_finished_prev + 1 end
        end
    end
    table.sort(out.finished, function(a, b) return a.finished_on < b.finished_on end)
    out.books_finished = #out.finished
    for _, b in ipairs(out.finished) do
        local d = tonumber(b.finished_on:sub(9, 10))
        if out.calendar[d] then out.calendar[d].finished = true; out.calendar[d].book = out.calendar[d].book or b end
    end
    -- most read author
    local ba, bs = nil, 0
    for a, s in pairs(author_secs) do if s > bs then ba, bs = a, s end end
    if ba then out.most_read_author = { name = ba, minutes = math.floor(bs / 60 + 0.5) } end
    -- streaks within the month, sessions
    local run, best, best_from, best_to, run_from = 0, 0, nil, nil, nil
    for d, cell in ipairs(out.calendar) do
        if counts(days[cell.date]) then
            run = run + 1
            if run == 1 then run_from = d end
            if run > best then best, best_from, best_to = run, run_from, d end
        else run = 0 end
    end
    out.longest_streak = { days = best, from = best_from, to = best_to, ongoing = best_to and best_to == out.days_in_month_so_far }
    -- missed days and the longest gap
    -- today isn't missed until it's over
    local judged = out.days_in_month_so_far
    local today_key = day(now)
    if out.calendar[judged] and out.calendar[judged].date == today_key and not counts(days[today_key]) then judged = judged - 1 end
    out.days_missed = math.max(0, judged - out.days_read)
    local gap, longest_gap = 0, 0
    for d = 1, judged do
        if counts(days[out.calendar[d].date]) then gap = 0 else gap = gap + 1; longest_gap = math.max(longest_gap, gap) end
    end
    out.longest_gap = longest_gap
    local sessions = {}
    local per_book = {}
    for _, r in ipairs(list) do
        if r.start >= first and r.start <= last then
            per_book[r.md5 or ""] = per_book[r.md5 or ""] or {}
            table.insert(per_book[r.md5 or ""], { page = r.page, start_time = r.start, duration = r.dur })
        end
    end
    for _, rs in pairs(per_book) do
        for _, s in ipairs(Core.sessionize(rs)) do table.insert(sessions, s.duration_seconds) end
    end
    local total, longest = 0, 0
    for _, s in ipairs(sessions) do total = total + s; longest = math.max(longest, s) end
    out.longest_session_minutes = math.floor(longest / 60 + 0.5)
    out.average_session_minutes = #sessions > 0 and math.floor(total / #sessions / 60 + 0.5) or 0
    return out
end

-- one book's numbers (BD_Book): days, started, time, sittings, pages an hour
function RS.book(md5)
    local out = { days = 0, minutes = 0, sessions = 0, pages_per_hour = nil }
    if not md5 then return out end
    local list = rows(os.time() - 3 * 365 * 86400)
    local mine, seen_day, pages = {}, {}, {}
    for _, r in ipairs(list) do
        if r.md5 == md5 then
            table.insert(mine, { page = r.page, start_time = r.start, duration = r.dur })
            local d = day(r.start)
            if not seen_day[d] then seen_day[d] = true; out.days = out.days + 1; out.started_at = out.started_at or d end
            out.minutes = out.minutes + r.dur
            pages[r.page] = true
        end
    end
    local np = 0
    for _ in pairs(pages) do np = np + 1 end
    out.sessions = #Core.sessionize(mine)
    if out.minutes >= 600 then out.pages_per_hour = math.floor(np / (out.minutes / 3600) + 0.5) end
    out.secs = out.minutes
    out.minutes = math.floor(out.minutes / 60 + 0.5)
    return out
end

-- hours read this calendar year
function RS.yearHours()
    local y = tonumber(os.date("%Y"))
    local days = RS.days(os.time({ year = y, month = 1, day = 1, hour = 0 }))
    local s = 0
    for _, e in pairs(days) do s = s + e.secs end
    return math.floor(s / 3600 + 0.5)
end

return RS
