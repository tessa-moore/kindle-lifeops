--[[
Pure logic for the Life Ops sync. No KOReader requires in here, so it can be
unit-tested on a computer with plain LuaJIT.

Times: KOReader's statistics store Unix seconds (UTC). Highlights store local
Kindle time without a zone ("2026-11-29 21:12:00"). Life Ops wants ISO 8601
with a zone, so everything goes out as UTC with a trailing Z.
]]

local Core = {}

Core.SESSION_GAP = 5 * 60 -- a pause longer than 5 minutes starts a new sitting
Core.OVERLAP = 24 * 60 * 60 -- resend a day of overlap (the server dedupes)

-- Day parts in local (London) time, as [start hour, end hour)
Core.PARTS = { morning = 5, daytime = 10, night = 21 }

function Core.iso(ts)
    return os.date("!%Y-%m-%dT%H:%M:%SZ", ts)
end

-- now, to the millisecond, so taps in the same second keep their order
-- (Life Ops applies habit ticks in written_at order; the last one wins)
local last_ms = 0
function Core.isoNow()
    local ok, socket = pcall(require, "socket")
    local t = ok and socket.gettime and socket.gettime() or os.time()
    local ms = math.floor(t * 1000)
    if ms <= last_ms then ms = last_ms + 1 end
    last_ms = ms
    local secs = math.floor(ms / 1000)
    return os.date("!%Y-%m-%dT%H:%M:%S", secs) .. string.format(".%03dZ", ms % 1000)
end

-- "2026-11-29 21:12:00" (local, no zone) -> Unix seconds -> ISO UTC
function Core.localStampToIso(s)
    if type(s) ~= "string" then return nil end
    local y, mo, d, h, mi, se = s:match("^(%d+)%-(%d+)%-(%d+)[ T](%d+):(%d+):?(%d*)")
    if not y then return nil end
    local ts = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
        hour = tonumber(h), min = tonumber(mi), sec = tonumber(se) or 0, isdst = nil })
    return Core.iso(ts)
end

--[[
rows: page_stat_data rows for ONE book, any order:
  { page = n, start_time = unix, duration = seconds }
Returns sittings: { started_at = unix, duration_seconds = n, pages_read = n }
A new sitting starts when the gap between the end of one page view and the
start of the next is longer than SESSION_GAP.
]]
function Core.sessionize(rows, gap)
    gap = gap or Core.SESSION_GAP
    table.sort(rows, function(a, b) return a.start_time < b.start_time end)
    local out, cur, pages = {}, nil, nil
    for _, r in ipairs(rows) do
        local dur = math.max(0, tonumber(r.duration) or 0)
        if cur and (r.start_time - cur.last_end) <= gap then
            cur.duration_seconds = cur.duration_seconds + dur
            cur.last_end = math.max(cur.last_end, r.start_time + dur)
            if not pages[r.page] then pages[r.page] = true; cur.pages_read = cur.pages_read + 1 end
        else
            if cur then table.insert(out, cur) end
            pages = { [r.page] = true }
            cur = { started_at = r.start_time, duration_seconds = dur, pages_read = 1,
                last_end = r.start_time + dur }
        end
    end
    if cur then table.insert(out, cur) end
    for _, s in ipairs(out) do s.last_end = nil end
    return out
end

-- KOReader's sidecar status words -> Life Ops words
local STATUS = { reading = "reading", complete = "finished", abandoned = "dnf", new = "want_to_read" }
function Core.status(s) return STATUS[s or ""] or "reading" end

function Core.splitAuthors(a)
    if type(a) == "table" then return a end
    local list = {}
    for name in tostring(a or ""):gmatch("[^\n]+") do
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        if name ~= "" then table.insert(list, name) end
    end
    return list
end

--[[
Build the kindle-sync body.
books: list of { md5, title, authors, series, series_index, language, total_pages,
                 current_page, percent (0-1), status (sidecar word), last_open (unix) }
stat_rows: map md5 -> list of page_stat_data rows (already filtered by time)
highlights: list of { md5, text, note, chapter, page, datetime (local string) }
]]
function Core.buildSync(books, stat_rows, highlights, now, device)
    local body = { device = device or "kindle-pw6", sent_at = Core.iso(now),
        books = {}, sessions = {}, highlights = {} }
    for _, b in ipairs(books) do
        if b.md5 and b.title and b.title ~= "" then
            local pct = tonumber(b.percent)
            if pct and pct > 1 then pct = pct / 100 end
            table.insert(body.books, {
                koreader_md5 = b.md5, title = b.title, authors = Core.splitAuthors(b.authors),
                series = b.series, series_index = tonumber(b.series_index),
                language = b.language, total_pages = tonumber(b.total_pages),
                current_page = tonumber(b.current_page),
                percent_finished = pct and math.max(0, math.min(1, pct)) or nil,
                status = Core.status(b.status),
                last_opened_at = b.last_open and Core.iso(b.last_open) or nil,
            })
        end
    end
    for md5, rows in pairs(stat_rows or {}) do
        for _, s in ipairs(Core.sessionize(rows)) do
            if s.duration_seconds > 0 then
                table.insert(body.sessions, { koreader_md5 = md5, started_at = Core.iso(s.started_at),
                    duration_seconds = math.min(86400, s.duration_seconds), pages_read = s.pages_read })
            end
        end
    end
    for _, h in ipairs(highlights or {}) do
        local when = Core.localStampToIso(h.datetime)
        if h.md5 and h.text and h.text ~= "" and when then
            table.insert(body.highlights, { koreader_md5 = h.md5, text = h.text, note = h.note,
                chapter = h.chapter, page = tonumber(h.page) and math.floor(tonumber(h.page)) or nil,
                highlighted_at = when })
        end
    end
    return body
end

-- a random id for each entry written on the Kindle (Life Ops dedupes on it)
local seeded = false
function Core.uuid()
    if not seeded then
        local f = io.open("/dev/urandom", "rb")
        local extra = 0
        if f then local b = f:read(4) or ""; f:close(); for i = 1, #b do extra = extra * 256 + b:byte(i) end end
        math.randomseed((os.time() + math.floor((os.clock() * 1e6)) + extra) % 2147483647)
        seeded = true
    end
    return (("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(c)
        local v = c == "x" and math.random(0, 15) or math.random(8, 11)
        return string.format("%x", v)
    end))
end

-- The "logical day": 00:00-04:59 belongs to the day before (Life Ops' rule)
function Core.logicalDate(ts)
    local t = os.date("*t", ts)
    if t.hour < 5 then t = os.date("*t", ts - 6 * 3600) end
    return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

-- Life Ops' settings.parts: { morning = "05:00", daytime = "10:00", night = "21:00" }
function Core.setParts(parts)
    if type(parts) ~= "table" then return end
    local out = {}
    for _, k in ipairs({ "morning", "daytime", "night" }) do
        local h, m = tostring(parts[k] or ""):match("^(%d+):(%d+)")
        if not h then return end
        out[k] = tonumber(h) + tonumber(m) / 60
    end
    if out.morning < out.daytime and out.daytime < out.night then Core.PARTS = out end
end

function Core.part(ts, parts)
    parts = parts or Core.PARTS
    local t = os.date("*t", ts)
    local h = t.hour + t.min / 60
    if h >= parts.night or h < parts.morning then return "night" end
    if h >= parts.daytime then return "daytime" end
    return "morning"
end

--[[
Is a sync due on wake? state holds the last successful fetches:
  state.last_sync (unix), state.fetched = { ["<date>:<part>"] = unix }
Rules:
  - the bundle for the current part of the day hasn't been fetched yet
  - in the daytime, the 14:00 refresh hasn't happened since 14:00
  - otherwise at most every 3 hours, to keep stats fresh
]]
function Core.isDue(state, now)
    state = state or {}
    local fetched = state.fetched or {}
    local part = Core.part(now)
    local key = Core.logicalDate(now) .. ":" .. part
    if not fetched[key] then return true, part end
    if part == "daytime" then
        local t = os.date("*t", now)
        if t.hour >= 14 then
            local t14 = os.time({ year = t.year, month = t.month, day = t.day, hour = 14, min = 0, sec = 0 })
            if fetched[key] < t14 then return true, part end
        end
    end
    if not state.last_sync or now - state.last_sync > 3 * 3600 then return true, part end
    return false, part
end

-- ---------- reader chrome ----------

-- Front and back matter that shouldn't get a chapter number
local SKIP = { "cover", "title", "copyright", "dedication", "contents", "epigraph", "prologue",
    "epilogue", "acknowledg", "about the author", "also by", "praise", "author's note",
    "author’s note", "note to the reader", "preface", "foreword", "introduction", "afterword",
    "bonus", "extended epilogue", "playlist", "content warning", "trigger warning", "map" }
local WORDS = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9,
    ten = 10, eleven = 11, twelve = 12, thirteen = 13, fourteen = 14, fifteen = 15, sixteen = 16,
    seventeen = 17, eighteen = 18, nineteen = 19, twenty = 20, thirty = 30, forty = 40, fifty = 50,
    sixty = 60, seventy = 70, eighty = 80, ninety = 90 }

local function trim(s) return (s or ""):gsub("^%s+", ""):gsub("%s+$", "") end

local function isMatter(title)
    local t = trim(title):lower()
    for _, w in ipairs(SKIP) do if t:sub(1, #w) == w then return true end end
    return false
end

-- "Nine" / "Twenty-One" / "21" -> 21
local function parseNumber(s)
    s = trim(s):lower()
    if tonumber(s) then return tonumber(s) end
    local total = 0
    for part in s:gmatch("[^%s%-]+") do
        local n = WORDS[part]
        if not n then return nil end
        total = total + n
    end
    return total > 0 and total or nil
end

--[[
toc: list of { title = "...", depth = n } (KOReader's TOC), idx: current entry.
Returns the label for the top line, e.g. "Chapter 9: The Dock".
]]
function Core.chapterLabel(toc, idx)
    if not toc or not idx or not toc[idx] then return "" end
    local title = trim(toc[idx].title)
    -- "Chapter Nine: The Dock" / "Chapter 9 - The Dock" / "CHAPTER 9"
    local num, rest = title:match("^[Cc][Hh][Aa][Pp][Tt][Ee][Rr]%s+([%w%-]+)%s*[:%.%-–—]?%s*(.*)$")
    if num and parseNumber(num) then
        rest = trim(rest)
        return "Chapter " .. parseNumber(num) .. (rest ~= "" and (": " .. rest) or "")
    end
    -- "9. The Dock" / "9 The Dock" / "9"
    local n2, rest2 = title:match("^(%d+)%s*[:%.%-–—]?%s*(.*)$")
    if n2 then
        rest2 = trim(rest2)
        return "Chapter " .. n2 .. (rest2 ~= "" and (": " .. rest2) or "")
    end
    -- a word number on its own: "Nine"
    if parseNumber(title) then return "Chapter " .. parseNumber(title) end
    -- named chapters ("The Dock"): count chapters at this depth, skipping front/back matter
    if isMatter(title) then return title end
    local depth, count = toc[idx].depth or 1, 0
    for i = 1, idx do
        if (toc[i].depth or 1) == depth and not isMatter(toc[i].title) then count = count + 1 end
    end
    return "Chapter " .. count .. ": " .. title
end

-- "7:24 AM"
function Core.clock(ts)
    return (os.date("%I:%M %p", ts):gsub("^0", ""))
end

-- minutes left in the chapter, from pages left and seconds per page
function Core.minutesLeft(pages_left, secs_per_page)
    if not pages_left or not secs_per_page or secs_per_page ~= secs_per_page or secs_per_page <= 0 then return nil end
    return math.max(1, math.ceil(pages_left * secs_per_page / 60))
end

return Core
