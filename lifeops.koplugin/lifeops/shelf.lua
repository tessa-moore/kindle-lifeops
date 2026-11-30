--[[
The reading pages, one widget with a back stack. Follows the final boards:
  stats    SP_Stats         "2026 so far": goal, streak, this week, monthly summaries
  month    MS_Final1 / 2    "November in numbers" and "November in covers" (swipe between)
  book     BD_Book          a book's page: progress, time, sittings, blurb, series, author
  finish   NX1_End / NX2    "You finished…" with what's next
  author   NX3_Author       every book by an author, what she's read and what's next
  series   NX4_SeriesPage   a series in order, read and up next
  finished all finished books
]]
local DocSettings = require("docsettings")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local Library = require("lifeops/library")
local RS = require("lifeops/readstats")
local Store = require("lifeops/store")

local px = Canvas.px
local TRACK, LIGHT, GREY = Canvas.TRACK, Canvas.LIGHT, Canvas.GREY
local Blitbuffer = require("ffi/blitbuffer")
local COVERGREY = Blitbuffer.gray(10 / 15)

local Shelf = Canvas:extend{
    name = "lifeops_shelf",
}

local NAMED = { amp = "&", nbsp = " ", quot = '"', apos = "'", lt = "<", gt = ">", rsquo = "’", lsquo = "‘",
    ldquo = "“", rdquo = "”", mdash = "—", ndash = "–", hellip = "…", eacute = "é", bull = "•", middot = "·" }
local function utf8char(n)
    if n < 0x80 then return string.char(n) end
    if n < 0x800 then return string.char(0xC0 + math.floor(n / 64), 0x80 + n % 64) end
    if n < 0x10000 then return string.char(0xE0 + math.floor(n / 4096), 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64) end
    return string.char(0xF0 + math.floor(n / 262144), 0x80 + math.floor(n / 4096) % 64, 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
end
-- Calibre's blurb is HTML: strip the tags and turn &#160; and friends back into characters
local function plain(html)
    local t = html:gsub("<[^>]+>", " ")
    t = t:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
    t = t:gsub("&#(%d+);", function(d) return utf8char(tonumber(d)) end)
    t = t:gsub("&(%a+);", function(n) return NAMED[n] or ("&" .. n .. ";") end)
    t = t:gsub("\194\160", " "):gsub("%s+", " "):gsub("^%s+", "")
    return t
end

local function hm(mins)
    mins = math.floor((mins or 0) + 0.5)
    if mins < 60 then return mins .. " min" end
    return math.floor(mins / 60) .. "h " .. string.format("%02d", mins % 60) .. "m"
end
local function hmShort(mins)
    mins = math.floor((mins or 0) + 0.5)
    if mins < 60 then return mins .. "m" end
    return math.floor(mins / 60) .. "h " .. (mins % 60) .. "m"
end
local function monthName(ym)
    local first = RS.monthBounds(ym)
    return os.date("%B", first)
end
local function shortDate(d)
    if not d then return "" end
    return tonumber(d:sub(9, 10)) .. " " .. os.date("%b", RS.ts(d))
end

function Shelf:setup()
    self.stack = self.stack or {}
    self.route = self.route or { name = "stats" }
    self:loadBooks()
end

function Shelf:loadBooks()
    self.books, self.by_md5 = RS.library()
end

function Shelf:push(route)
    table.insert(self.stack, self.route)
    self.route = route
    self:refresh(true)
end

function Shelf:back()
    local r = table.remove(self.stack)
    if r then self.route = r; self:loadBooks(); self._months = nil; self:refresh(true) else self:close() end
end

function Shelf:onCloseWidget()
    Canvas.onCloseWidget(self)
    if self.on_close_cb then pcall(self.on_close_cb) end
end

-- ---------- bits ----------

function Shelf:header(back_label)
    local x, w = px(24), self.W - px(48)
    local y = px(22)
    local label = "‹ " .. (back_label or (#self.stack > 0 and "Back" or "Home"))
    self:text(label, self.F.small, x, y)
    self:hit(0, 0, px(160), px(56), function() self:back() end)
    self:textRight(Core.clock(os.time()), self.F.small, x + w, y, self:grey())
    return y + px(28)
end

function Shelf:bigTitle(kicker, title, x, y, w, size)
    if kicker then self:kicker(kicker, x, y); y = y + px(14) end
    local f = Canvas.face("CormorantGaramond-SemiBold.ttf", size or 38)
    local h = self:para(title, f, x, y - px(4), w, nil, 2)
    return y + h + px(2)
end

-- a book's cover (image if there is one, else a plain grey cover with the title)
function Shelf:cover(b, x, y, w, h, align_bottom)
    local cbb = b and b.file and Library.cover(b.file)
    if not cbb and b and b.fable and b.key then
        cbb = Library.imageFile(require("lifeops/fixes").fableCover(b.key))
    end
    if not cbb and b and b.md5 then
        local png = Store.DIR .. "/covers/" .. b.md5 .. ".png"
        if lfs.attributes(png, "mode") == "file" then
            local ok, img = pcall(RenderImage.renderImageFile, RenderImage, png, false)
            if ok then cbb = img end
        end
    end
    if cbb then
        local s = math.min(w / cbb:getWidth(), h / cbb:getHeight())
        local sw, sh = math.max(1, math.floor(cbb:getWidth() * s)), math.max(1, math.floor(cbb:getHeight() * s))
        local sc = RenderImage:scaleBlitBuffer(cbb, sw, sh, true)
        if G_reader_settings:isTrue("night_mode") then sc:invertRect(0, 0, sw, sh) end
        local ix, iy = x + math.floor((w - sw) / 2), align_bottom and (y + h - sh) or y
        self.bb:blitFrom(sc, ix, iy, 0, 0, sw, sh)
        self.bb:paintBorder(ix, iy, sw, sh, math.max(1, px(0.5)), Canvas.BLACK)
        sc:free()
        return
    end
    self.bb:paintRect(x, y, w, h, COVERGREY)
    self.bb:paintBorder(x, y, w, h, math.max(1, px(0.5)), Canvas.BLACK)
    if w > px(60) and b and b.title then
        local f = Canvas.face("CormorantGaramond-SemiBold.ttf", w > px(140) and 20 or 15)
        local pad = px(9)
        -- light text on the grey cover
        self:para(b.title, f, x + pad, y + h - pad - px(44), w - 2 * pad, Canvas.WHITE, 3)
    end
end

function Shelf:pill(label, right, y, filled)
    local f = self.F.small
    local w = self:width(label, f) + px(18)
    local h = px(22)
    local x = right - w
    if filled then self:fillBox(x, y, w, h, self:fg(), 11) else self:box(x, y, w, h, self:fg(), 11) end
    self:textCenter(label, f, x, w, y + math.floor((h - self:lineHeight(f)) / 2), filled and self:bg() or self:fg())
end

function Shelf:row(label, y, fn, right)
    local x, w = px(24), self.W - px(48)
    local h = px(40)
    self:text(label, self.F.body, x, y + px(11))
    self:textRight(right or "›", self.F.body, x + w, y + px(11), self:grey())
    self:rule(x, y + h - 1, w, self:fg())
    self:hit(x, y, w, h, fn)
    return y + h
end

-- four numbers in a row with small labels under them
function Shelf:numbers(items, x, y, w)
    local n = #items
    local cw = math.floor(w / n)
    for i, it in ipairs(items) do
        local cx = x + (i - 1) * cw
        self:text(tostring(it[1]), self.F.numbig, cx, y, self:fg(), cw - px(8))
        local yy = y + px(32)
        for k = 2, #it do
            if it[k] and it[k] ~= "" then
                self:text(it[k], self.F.small, cx, yy, self:grey(), cw - px(8)); yy = yy + px(15)
            end
        end
    end
    return y + px(32) + px(32)
end

-- ---------- stats (SP_Stats) ----------

function Shelf:goal()
    local st = Store.read("stats", {})
    local g = type(st.goal) == "table" and st.goal or {}
    local finished = tonumber(g.finished)
    if not finished then
        finished = 0
        local y = os.date("%Y")
        for _, b in pairs(self.by_md5) do if b.finished_on and b.finished_on:sub(1, 4) == y then finished = finished + 1 end end
    end
    return finished, tonumber(g.target)
end

function Shelf:drawStats()
    local x, w = px(24), self.W - px(48)
    local y = self:header("Home")
    local year = os.date("%Y")
    y = self:bigTitle("Your reading", year .. " so far", x, y, w)
    local finished, target = self:goal()
    y = y + px(8)
    self:text(target and (finished .. " of " .. target .. " books") or (finished .. (finished == 1 and " book" or " books")), self.F.num, x, y)
    if target then
        local t = os.date("*t")
        local days_in_year = (t.year % 4 == 0) and 366 or 365
        local expected = math.floor(target * t.yday / days_in_year)
        local diff = finished - expected
        local note = diff > 0 and (diff .. (diff == 1 and " book" or " books") .. " ahead of pace")
            or (diff < 0 and (-diff .. (diff == -1 and " book" or " books") .. " behind pace") or "right on pace")
        self:textRight(note, self.F.small, x + w, y + px(4), self:grey())
        y = y + px(26)
        self.bb:paintRect(x, y, w, px(5), TRACK)
        self.bb:paintRect(x, y, math.floor(w * math.min(1, finished / target)), px(5), self:fg())
        y = y + px(5)
    else
        y = y + px(26)
        self:text("Set a yearly goal in Life Ops to see your pace.", self.F.small, x, y, self:grey())
        y = y + px(16)
    end
    y = y + px(16)
    self:rule(x, y, w)
    y = y + px(16)
    local days = RS.days(os.time() - 400 * 86400)
    local cur, best = RS.streaks(days)
    local week = RS.week(days)
    local wmin, wpages = 0, 0
    for _, d in ipairs(week) do wmin = wmin + d.minutes; wpages = wpages + d.pages end
    local lastweek = RS.week(days, os.time() - 7 * 86400)
    local lmin = 0
    for _, d in ipairs(lastweek) do lmin = lmin + d.minutes end
    local delta = wmin - lmin
    y = self:numbers({
        { cur, "day streak", "best: " .. math.max(best, cur) },
        { wmin, "min this week", delta ~= 0 and ((delta > 0 and "↑ " or "↓ ") .. math.abs(delta) .. " min") or "" },
        { wpages, "pages this week" },
        { RS.yearHours() .. "h", "read in " .. year },
    }, x, y, w) + px(4)
    self:rule(x, y, w)
    y = y + px(16)
    self:kicker("This week, minutes a day", x, y)
    y = y + px(22)
    -- bar chart
    local ch = px(150)
    local maxm = 1
    for _, d in ipairs(week) do maxm = math.max(maxm, d.minutes) end
    local gap = px(12)
    local bw = math.floor((w - 6 * gap) / 7)
    local letters = { "M", "T", "W", "T", "F", "S", "S" }
    for i, d in ipairs(week) do
        local bx = x + (i - 1) * (bw + gap)
        local bh = d.minutes > 0 and math.max(px(3), math.floor((ch - px(20)) * d.minutes / maxm)) or 0
        if bh > 0 then
            self.bb:paintRect(bx, y + ch - bh, bw, bh, d.today and COVERGREY or self:fg())
            self:textCenter(tostring(d.minutes), self.F.small, bx, bw, y + ch - bh - px(16))
        elseif not d.future then
            self.bb:paintRect(bx, y + ch - px(1), bw, px(1), LIGHT)
        end
        self:textCenter(letters[i], self.F.small, bx, bw, y + ch + px(6), self:grey())
    end
    y = y + ch + px(30)
    self:kicker("Monthly summaries", x, y)
    y = y + px(16)
    local ym = os.date("%Y-%m")
    for _ = 1, 3 do
        local m = self:monthData(ym)
        local thisym = ym
        local right = m.books_finished .. (m.books_finished == 1 and " book" or " books") .. " · " .. hmShort(m.minutes) .. "  ›"
        local rh = px(42)
        self:text(monthName(ym), Canvas.face("CormorantGaramond-SemiBold.ttf", 20), x, y + px(8))
        self:textRight(right, self.F.small, x + w, y + px(15), self:grey())
        self:rule(x, y + rh - 1, w, self:fg())
        self:hit(x, y, w, rh, function() self:push({ name = "month", ym = thisym, sub = 1 }) end)
        y = y + rh
        ym = RS.prevMonth(ym)
    end
    y = y + px(14)
    y = self:row("Reading calendar", y, function() self:push({ name = "month", ym = os.date("%Y-%m"), sub = 2 }) end)
    self:row("All finished books", y, function() self:push({ name = "finished", page = 1 }) end)
end

-- Life Ops' month (it also counts books finished in other apps), else the Kindle's own
function Shelf:monthData(ym)
    self._months = self._months or {}
    if self._months[ym] then return self._months[ym] end
    local m = RS.month(ym)
    local srv = Store.read("month-" .. ym, nil)
    if type(srv) == "table" and srv.month == ym then
        for _, k in ipairs({ "books_finished", "books_finished_prev", "favourite_time", "longest_session_minutes", "average_session_minutes" }) do
            if srv[k] ~= nil then m[k] = srv[k] end
        end
        if type(srv.most_read_author) == "table" then m.most_read_author = srv.most_read_author end
        if type(srv.finished) == "table" and #srv.finished > #m.finished then
            -- books finished elsewhere: show them too (matched to Kindle files by title when possible)
            local by_title = {}
            for _, b in ipairs(self.books) do by_title[(b.title or ""):lower()] = b end
            local list = {}
            for _, f in ipairs(srv.finished) do
                local local_b = by_title[(f.title or ""):lower()]
                table.insert(list, {
                    title = f.title, author = type(f.authors) == "table" and f.authors[1] or (local_b and local_b.author) or "",
                    file = local_b and local_b.file, md5 = local_b and local_b.md5,
                    finished_on = type(f.finished_at) == "string" and f.finished_at:sub(1, 10) or nil,
                })
            end
            m.finished = list
        end
    end
    self._months[ym] = m
    return m
end

-- ---------- monthly summary (MS_Final1, MS_Final2) ----------

function Shelf:drawMonth()
    local r = self.route
    local m = self:monthData(r.ym)
    local x, w = px(24), self.W - px(48)
    local y = self:header("Stats")
    local name = monthName(r.ym)
    if r.sub == 2 then return self:drawCalendar(m, name, x, y, w) end
    y = self:bigTitle("Monthly summary", name .. " in numbers", x, y, w)
    self:rule(x, y + px(4), w)
    y = y + px(18)
    local prev = monthName(RS.prevMonth(r.ym))
    local dmin = m.minutes - (m.minutes_prev or 0)
    y = self:numbers({
        { m.books_finished, "books finished", (m.books_finished_prev or 0) .. " in " .. prev },
        { m.days_read, "days read", "of " .. m.days_in_month_so_far .. " so far" },
        { hmShort(m.minutes), "reading time", dmin ~= 0 and ((dmin > 0 and "↑ " or "↓ ") .. hmShort(math.abs(dmin))) or "" },
        { (m.pages >= 1000 and (math.floor(m.pages / 1000) .. "," .. string.format("%03d", m.pages % 1000)) or tostring(m.pages)), "pages", "≈ " .. m.pages_per_day .. " a day" },
    }, x, y, w)
    self:rule(x, y, w)
    y = y + px(16)
    self:kicker("Reading time by week", x, y)
    y = y + px(20)
    local maxw = 1
    for _, wk in ipairs(m.by_week) do maxw = math.max(maxw, wk.minutes) end
    local lw, vw = px(80), px(70)
    for _, wk in ipairs(m.by_week) do
        self:text(wk.label, self.F.small, x, y + px(5))
        local bx, bw = x + lw, w - lw - vw
        self.bb:paintRect(bx, y, bw, px(22), TRACK)
        self.bb:paintRect(bx, y, math.floor(bw * wk.minutes / maxw), px(22), self:fg())
        self:textRight(hmShort(wk.minutes), self.F.bodym, x + w, y + px(3))
        y = y + px(30)
    end
    y = y + px(6)
    self:rule(x, y, w)
    local finished, target = self:goal()
    local ls = m.longest_streak or {}
    local cells = {
        { "Longest streak", (ls.days or 0) .. (ls.days == 1 and " day" or " days") }, { "Longest session", hmShort(m.longest_session_minutes or 0) },
        { "Favourite time", m.favourite_time or "–" }, { "Average session", (m.average_session_minutes or 0) .. " min" },
        { "Most read author", m.most_read_author and m.most_read_author.name or "–" },
        { os.date("%Y") .. " goal", target and (finished .. "/" .. target) or tostring(finished) },
    }
    local half = math.floor(w / 2)
    for i, c in ipairs(cells) do
        local col = (i - 1) % 2
        local rowy = y + math.floor((i - 1) / 2) * px(32)
        local cx = x + col * half + (col == 1 and px(12) or 0)
        local cw = half - px(12)
        self:text(c[1], self.F.body, cx, rowy + px(8))
        self:textRight(c[2], self.F.bodym, cx + cw, rowy + px(8))
        if col == 0 then self:rule(x, rowy + px(31), w, self:fg()) end
    end
    self.bb:paintRect(x + half, y, math.max(1, px(0.5)), px(96), self:fg())
    y = y + px(96) + px(16)
    self:kicker("Finished", x, y)
    y = y + px(18)
    local cw, ch = px(88), px(130)
    local colw = math.floor(w / 3)
    if #m.finished == 0 then
        self:text("No books finished yet this month.", self.F.ital, x, y + px(10), self:grey())
    end
    for i = 1, math.min(3, #m.finished) do
        local b = m.finished[i]
        local cx = x + (i - 1) * colw
        self:cover(b, cx, y, cw, ch)
        self:text(b.title or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 15), cx, y + ch + px(6), self:fg(), colw - px(10))
        self:text((b.author or "") .. (b.finished_on and (" · " .. shortDate(b.finished_on)) or ""), self.F.small, cx, y + ch + px(26), self:grey(), colw - px(10))
        if b.file then self:hit(cx, y, colw, ch + px(40), function() self:push({ name = "book", file = b.file }) end) end
    end
    self:dots(1, "Swipe for the calendar")
end

function Shelf:dots(on, label)
    local y = self.H - px(28)
    local tw = self:width(label, self.F.small)
    local total = px(26) + tw
    local x = math.floor((self.W - total) / 2)
    for i = 1, 2 do
        local c = i == on and self:fg() or LIGHT
        self:fillBox(x + (i - 1) * px(12), y + px(3), px(7), px(7), c, 3)
    end
    self:text(label, self.F.small, x + px(26), y, self:grey())
    self:hit(0, y - px(16), self.W, px(44), function() self:onPageSwipe(on == 1 and "west" or "east") end)
end

function Shelf:drawCalendar(m, name, x, y, w)
    y = self:bigTitle("Monthly summary", name .. " in covers", x, y, w)
    y = y + px(10)
    local gap = px(6)
    local cw = math.floor((w - 6 * gap) / 7)
    local ch = math.floor(cw * 1.08)
    local letters = { "M", "T", "W", "T", "F", "S", "S" }
    for i = 1, 7 do self:textCenter(letters[i], self.F.small, x + (i - 1) * (cw + gap), cw, y, self:grey()) end
    y = y + px(22)
    local first = m.calendar[1] and RS.ts(m.calendar[1].date) or os.time()
    local offset = (os.date("*t", first).wday + 5) % 7
    local nf = Canvas.face("DMSans-SemiBold.ttf", 9, "ffont")
    local rowsn = 0
    for d, cell in ipairs(m.calendar) do
        local idx = offset + d - 1
        local r, c = math.floor(idx / 7), idx % 7
        rowsn = math.max(rowsn, r + 1)
        local cx, cy = x + c * (cw + gap), y + r * (ch + gap)
        local read = cell.minutes >= 5
        if cell.finished then
            self.bb:paintRect(cx, cy, cw, ch, self:fg())
            self:text("DONE", nf, cx + px(5), cy + ch - px(16), self:bg())
        elseif read then
            if cell.book then
                -- crop the cover into the square
                self:cover(cell.book, cx, cy, cw, ch)
            else
                self.bb:paintRect(cx, cy, cw, ch, COVERGREY)
            end
        elseif not cell.future then
            for k = 0, cw - 1, px(6) do
                self.bb:paintRect(cx + k, cy, math.min(px(3), cw - k), 1, LIGHT)
                self.bb:paintRect(cx + k, cy + ch - 1, math.min(px(3), cw - k), 1, LIGHT)
            end
            for k = 0, ch - 1, px(6) do
                self.bb:paintRect(cx, cy + k, 1, math.min(px(3), ch - k), LIGHT)
                self.bb:paintRect(cx + cw - 1, cy + k, 1, math.min(px(3), ch - k), LIGHT)
            end
        end
        if not cell.future or read then
            local lw = self:width(tostring(d), nf) + px(6)
            if read or cell.finished then self.bb:paintRect(cx + px(3), cy + px(3), lw, px(14), self:bg()) end
            self:text(tostring(d), nf, cx + px(6), cy + px(5), self:fg())
        end
        if cell.book and cell.book.file then
            local file = cell.book.file
            self:hit(cx, cy, cw, ch, function() self:push({ name = "book", file = file }) end)
        end
    end
    y = y + rowsn * (ch + gap) + px(8)
    self.bb:paintRect(x, y + px(2), px(10), px(10), COVERGREY)
    self:text("Read that day (shows that day's cover)", self.F.small, x + px(16), y, self:grey())
    local lx = x + px(16) + self:width("Read that day (shows that day's cover)", self.F.small) + px(24)
    self.bb:paintRect(lx, y + px(2), px(10), px(10), self:fg())
    self:text("Finished a book", self.F.small, lx + px(16), y, self:grey())
    y = y + px(26)
    self:rule(x, y, w)
    y = y + px(14)
    local ls = m.longest_streak or {}
    local month_abbr = os.date("%b", RS.ts(m.calendar[1] and m.calendar[1].date or os.date("%Y-%m-%d")))
    self:numbers({
        { m.days_read, "days read", "of " .. m.days_in_month_so_far .. " so far" },
        { ls.days or 0, "day streak", ls.from and (ls.from .. " to " .. ls.to .. " " .. month_abbr) or "" },
        { m.days_missed or 0, "days missed", (m.longest_gap or 0) <= 1 and "no gap longer than 1 day" or ("longest gap " .. m.longest_gap .. " days") },
    }, x, y, w)
    self:dots(2, "Swipe for the numbers")
end

-- ---------- all finished books ----------

function Shelf:drawFinished()
    local x, w = px(24), self.W - px(48)
    local y = self:header("Stats")
    y = self:bigTitle("Your reading", "Finished books", x, y, w)
    -- finished on the Kindle (newest first), then her Fable list for the rest
    local list, have = {}, {}
    local Fable = require("lifeops/finished")
    for _, b in ipairs(self.books or {}) do
        if b.status == "complete" then
            table.insert(list, b); have[Fable.key(b.title)] = true
            local f = b.fable and Fable.match(b.title, b.authors)
            if f then have[Fable.key(f.title)] = true end
        end
    end
    table.sort(list, function(a, b)
        if (a.finished_on ~= nil) ~= (b.finished_on ~= nil) then return a.finished_on ~= nil end
        if a.finished_on then return a.finished_on > b.finished_on end
        return (a.title or "") < (b.title or "")
    end)
    for _, f in ipairs(Fable.books()) do
        if not have[f.key] then table.insert(list, f) end
    end
    local rh = px(64)
    local per = math.floor((self.H - px(60) - y) / rh)
    local pages = math.max(1, math.ceil(#list / per))
    self.route.page = math.min(self.route.page or 1, pages)
    self.route.pages = pages
    if #list == 0 then self:text("Books you finish will show here.", self.F.ital, x, y + px(10), self:grey()) end
    for i = (self.route.page - 1) * per + 1, math.min(#list, self.route.page * per) do
        local b = list[i]
        self:cover(b, x, y + px(4), px(36), px(54))
        self:text(b.title or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 18), x + px(50), y + px(8), self:fg(), w - px(50))
        self:text((b.author or "") .. (b.finished_on and (" · " .. shortDate(b.finished_on) .. " " .. b.finished_on:sub(1, 4)) or ""), self.F.small, x + px(50), y + px(34), self:grey(), w - px(50))
        self:rule(x, y + rh - 1, w, self:line())
        local file = b.file
        if file then self:hit(x, y, w, rh, function() self:push({ name = "book", file = file }) end) end
        y = y + rh
    end
    if pages > 1 then self:textCenter("‹   Page " .. self.route.page .. " of " .. pages .. "   ›", self.F.small, x, w, self.H - px(32), self:grey()) end
end

-- ---------- a book (BD_Book) ----------

function Shelf:findBook(file)
    for _, b in ipairs(self.books) do if b.file == file then return b end end
end

function Shelf:open(file)
    if not file then return end
    self:close()
    for _, wgt in ipairs(UIManager._window_stack or {}) do
        if wgt.widget and (wgt.widget.name == "lifeops_home") then wgt.widget:close() end
    end
    local ReaderUI = require("apps/reader/readerui")
    local rui = ReaderUI.instance
    if rui and rui.document then
        if rui.document.file ~= file then rui:switchDocument(file) end
    else
        ReaderUI:showReader(file)
    end
end

local function pace()
    local ok, s = pcall(require("lifeops/localstats").summary)
    return ok and s and s.pace or {}
end

function Shelf:minutesLeft(b)
    if not (b.pages and b.pct) then return nil end
    local left = b.pages - math.floor(b.pct * b.pages + 0.5)
    local p = b.md5 and pace()[b.md5]
    if not p then
        -- her usual pace across books, else a minute and a half a page
        local all, n = 0, 0
        for _, v in pairs(pace()) do all = all + v; n = n + 1 end
        p = n > 0 and all / n or 90
    end
    return math.floor(left * p / 60 + 0.5)
end

function Shelf:setStatus(b, status)
    if not b.file then return end
    local ok, ds = pcall(DocSettings.open, DocSettings, b.file)
    if not ok or not ds then return end
    local s = ds:readSetting("summary") or {}
    s.status = status
    s.modified = os.date("%Y-%m-%d")
    ds:saveSetting("summary", s)
    ds:flush()
    b.status = status
    b.finished_on = status == "complete" and s.modified or nil
end

function Shelf:drawBook()
    local b = self:findBook(self.route.file)
    local x, w = px(24), self.W - px(48)
    local y = self:header(self.route.back or "Library")
    if not b then self:text("This book isn't on the Kindle any more.", self.F.ital, x, y + px(20), self:grey()); return end
    local cw, ch = px(172), px(258)
    self:cover(b, x, y, cw, ch)
    local tx, tw = x + cw + px(16), w - cw - px(16)
    local ty = y + px(4)
    if b.series then
        self:kicker(b.series .. (b.series_index and (" · book " .. (b.series_index % 1 == 0 and string.format("%d", b.series_index) or b.series_index)) or ""), tx, ty)
        ty = ty + px(16)
    end
    ty = ty + self:para(b.title or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 28), tx, ty, tw, nil, 3) + px(4)
    self:text(b.author or "", self.F.ital, tx, ty, self:grey(), tw)
    ty = ty + px(20)
    local pages = b.pages or b.pages_meta
    local mins_left = self:minutesLeft(b)
    local total_mins = (pages and mins_left and b.pct and b.pct < 1 and b.pct > 0) and math.floor(mins_left / (1 - b.pct)) or nil
    if pages then
        self:text(pages .. " pages" .. (total_mins and (" · about " .. math.floor(total_mins / 60 + 0.5) .. "h") or ""), self.F.small, tx, ty, self:grey(), tw)
    end
    -- progress along the bottom of the cover
    local py = y + ch - px(30)
    local pct = b.pct or 0
    self.bb:paintRect(tx, py, tw, px(4), TRACK)
    self.bb:paintRect(tx, py, math.floor(tw * pct), px(4), self:fg())
    if pages then self:text("Page " .. math.max(1, math.floor(pct * pages + 0.5)) .. " of " .. pages, self.F.small, tx, py + px(10), self:grey()) end
    self:textRight(math.floor(pct * 100 + 0.5) .. "%", self.F.small, tx + tw, py + px(10), self:grey())
    y = y + ch + px(14)
    local label = b.status == "complete" and "Read it again" or ((b.status == "new" or pct == 0) and "Start reading" or "Continue reading")
    local sub = (b.status ~= "complete" and mins_left and mins_left > 0) and (hm(mins_left) .. " left") or nil
    local file = b.file
    y = y + self:bigButton(label, sub, y, function() self:open(file) end) + px(16)
    self:rule(x, y, w)
    y = y + px(16)
    local st = RS.book(b.md5)
    y = self:numbers({
        { st.days, "days so far", st.started_at and ("started " .. shortDate(st.started_at)) or "" },
        { hmShort(st.minutes), "read" },
        { st.sessions, "sessions" },
        { st.pages_per_hour or "–", "pages an hour" },
    }, x, y, w)
    self:rule(x, y, w)
    y = y + px(16)
    local blurb = b.description and plain(b.description) or nil
    if blurb and blurb ~= "" then
        self:kicker("About this book", x, y)
        y = y + px(18)
        local top = y
        y = y + self:para(blurb, Canvas.face("DMSans-Regular.ttf", 13, "ffont"), x, y, w, self:grey(), 4) + px(14)
        self:hit(x, top, w, y - top, function()
            UIManager:show(require("ui/widget/textviewer"):new{ title = b.title, text = blurb, justified = false })
        end)
    end
    local rows_y = math.max(y, self.H - px(150))
    if b.series then
        local in_series, read = 0, 0
        for _, o in ipairs(self.books) do
            if o.series == b.series then in_series = in_series + 1; if o.status == "complete" then read = read + 1 end end
        end
        local series = b.series
        rows_y = self:row(series .. " series · " .. read .. " of " .. in_series .. " read", rows_y, function() self:push({ name = "series", series = series }) end)
    end
    if b.author ~= "" then
        local author = b.author
        rows_y = self:row("More by " .. author, rows_y, function() self:push({ name = "author", author = author }) end)
    end
    if b.status == "complete" then
        rows_y = self:row("Mark as not finished", rows_y, function() self:setStatus(b, "reading"); self:refresh() end)
    else
        rows_y = self:row("Mark as finished", rows_y, function()
            self:setStatus(b, "complete")
            self:push({ name = "finish", file = b.file })
        end)
    end
    local file = b.file
    self:row("Fix the title, author or cover", rows_y, function() self:push({ name = "fix", file = file }) end)
end

-- ---------- fix a book's title, author or cover (kept on the Kindle only) ----------

function Shelf:drawFix()
    local Fixes = require("lifeops/fixes")
    local r = self.route
    local b = self:findBook(r.file)
    local x, w = px(24), self.W - px(48)
    local y = self:header("Book")
    if not b then self:text("This book isn't on the Kindle any more.", self.F.ital, x, y + px(20), self:grey()); return end
    y = self:bigTitle("Your library", "Fix this book", x, y, w, 32) + px(6)
    local f = Fixes.get(b.file) or {}
    local fh = px(46)
    self:kicker("Title", x, y); y = y + px(16)
    self:field("fix_title", x, y, w, fh, b.title or "", "Title", function(text)
        Fixes.set(b.file, { title = (text ~= "" and text ~= Fixes.clean(b.raw_title)) and text or false })
        self:loadBooks()
    end, { nospell = true })
    y = y + fh + px(14)
    self:kicker("Author", x, y); y = y + px(16)
    self:field("fix_author", x, y, w, fh, b.author or "", "Author", function(text)
        Fixes.set(b.file, { author = text ~= "" and text or false })
        self:loadBooks()
    end, { nospell = true })
    y = y + fh + px(20)
    -- cover: the current one, then choices from Open Library
    self:kicker("Cover", x, y); y = y + px(18)
    local cw, ch = px(92), px(138)
    self:cover(b, x, y, cw, ch)
    local tx = x + cw + px(16)
    local msg = r.msg or (f.cover and "Your chosen cover." or "From the book file or Calibre.")
    self:para(msg, self.F.small, tx, y + px(4), w - cw - px(16), self:grey(), 3)
    self:button(r.searching and "Looking…" or "Find the right cover", tx, y + ch - px(44), px(220), px(40), nil, function()
        if r.searching then return end
        self:findCovers(b)
    end, self.F.btn, 10)
    y = y + ch + px(16)
    if r.choices and #r.choices > 0 then
        local n = #r.choices
        local gap = px(10)
        local cw2 = math.floor((w - gap * 3) / 4)
        local ch2 = math.floor(cw2 * 1.5)
        for i, c in ipairs(r.choices) do
            if i > 8 then break end
            local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
            local cx, cy = x + col * (cw2 + gap), y + row * (ch2 + gap)
            local img = require("lifeops/library").imageFile(c.path)
            if img then
                local sc = math.min(cw2 / img:getWidth(), ch2 / img:getHeight())
                local sw, sh = math.max(1, math.floor(img:getWidth() * sc)), math.max(1, math.floor(img:getHeight() * sc))
                local RenderImage = require("ui/renderimage")
                local scaled = RenderImage:scaleBlitBuffer(img, sw, sh, true)
                if G_reader_settings:isTrue("night_mode") then scaled:invertRect(0, 0, sw, sh) end
                self.bb:blitFrom(scaled, cx + math.floor((cw2 - sw) / 2), cy, 0, 0, sw, sh)
                self.bb:paintBorder(cx + math.floor((cw2 - sw) / 2), cy, sw, sh, math.max(1, px(0.5)), Canvas.BLACK)
                scaled:free()
            end
            self:hit(cx, cy, cw2, ch2, function()
                local keep = Store.DIR .. "/covers/mine-" .. tostring(b.md5 or os.time()) .. "-" .. c.id .. ".jpg"
                os.rename(c.path, keep)
                local old = Fixes.get(b.file)
                if old and old.cover and old.cover ~= keep then os.remove(old.cover) end
                Fixes.set(b.file, { cover = keep })
                for _, o in ipairs(r.choices) do if o ~= c then os.remove(o.path) end end
                r.choices, r.msg = nil, "Cover changed. It shows everywhere on the Kindle."
                self:loadBooks()
                self:refresh(true)
            end)
        end
        y = y + math.ceil(math.min(n, 8) / 4) * (ch2 + gap) + px(4)
        self:text("Tap the right one.", self.F.small, x, y, self:grey())
        y = y + px(24)
    end
    if next(f) then
        self:row("Undo my changes to this book", y, function()
            Fixes.clear(b.file)
            r.choices, r.msg = nil, "Back to how Calibre sent it."
            self:loadBooks()
            self:refresh(true)
        end)
    end
end

function Shelf:findCovers(b)
    local r = self.route
    r.searching, r.choices, r.msg = true, nil, "Connecting to Wi-Fi to look on Open Library…"
    self:refresh()
    local NetworkMgr = require("ui/network/manager")
    local done = false
    NetworkMgr:runWhenOnline(function()
        local Lookup = require("lifeops/booklookup")
        local ok, found = pcall(Lookup.search, b.title, b.author, 8)
        local choices = {}
        if ok then
            for _, c in ipairs(found) do
                local p = Store.DIR .. "/covers/choice-" .. c.id .. ".jpg"
                if pcall(Lookup.cover, c.id, p, "M") and lfs.attributes(p, "mode") == "file" then
                    table.insert(choices, { id = c.id, path = p })
                end
            end
        end
        done = true
        if self.route ~= r then return end
        r.searching, r.choices = nil, choices
        r.msg = #choices > 0 and "Found " .. #choices .. (#choices == 1 and " cover." or " covers.")
            or "No covers found. Fix the title or author above, then try again."
        self:refresh(true)
    end)
    UIManager:scheduleIn(60, function()
        if not done and self.route == r and r.searching then
            r.searching, r.msg = nil, "Couldn't get online. Try again when Wi-Fi is on."
            self:refresh()
        end
    end)
end

-- ---------- what's next: shared lookups ----------

-- an author's books: on the Kindle, plus anything Life Ops knows about (not in library yet)
function Shelf:authorBooks(author)
    local list, by_title = {}, {}
    for _, b in ipairs(self.books) do
        if b.author == author then
            local e = { title = b.title, book = b, status = b.status == "complete" and "read" or (b.status == "reading" and "reading" or "in_library"),
                year = b.pubdate and tostring(b.pubdate):match("^(%d%d%d%d)"), series = b.series, number = b.series_index }
            table.insert(list, e)
            by_title[(b.title or ""):lower()] = e
        end
    end
    local srv = Store.read("author-" .. author, nil)
    local items = type(srv) == "table" and (srv.books or srv.items or srv.list) or nil
    if type(items) == "table" then
        for _, it in ipairs(items) do
            local key = (it.title or ""):lower()
            local e = by_title[key]
            if e then
                e.year = e.year or it.year
                if it.status == "read" then e.status = "read" end
            else
                table.insert(list, { title = it.title, year = it.year, status = it.status or "not_in_library", series = it.series, number = it.number })
            end
        end
    end
    return list
end

function Shelf:seriesBooks(series)
    local list, by_title = {}, {}
    for _, b in ipairs(self.books) do
        if b.series == series then
            local e = { title = b.title, book = b, number = b.series_index,
                status = b.status == "complete" and "read" or (b.status == "reading" and "reading" or "in_library") }
            table.insert(list, e)
            by_title[(b.title or ""):lower()] = e
        end
    end
    local srv = Store.read("series-" .. series, nil)
    local items = type(srv) == "table" and (srv.books or srv.items or srv.list) or nil
    if type(items) == "table" then
        for _, it in ipairs(items) do
            local e = by_title[(it.title or ""):lower()]
            if e then
                e.number = e.number or tonumber(it.number)
                if it.status == "read" then e.status = "read" end
            else
                table.insert(list, { title = it.title, number = tonumber(it.number), year = it.year, status = it.status or "not_in_library" })
            end
        end
    end
    table.sort(list, function(a, b) return (a.number or 999) < (b.number or 999) end)
    return list
end

local STATUS = { read = "Read", reading = "Reading", in_library = "In library", want_to_read = "Want to read", not_in_library = "Not in library" }

local function numStr(n)
    if not n then return "" end
    return n % 1 == 0 and string.format("%d", n) or tostring(n)
end

-- ---------- you finished (NX1_End, NX2_Series) ----------

function Shelf:drawFinish()
    local b = self:findBook(self.route.file)
    local x, w = px(24), self.W - px(48)
    local y = self:header("Home")
    if not b then return end
    -- next in the series: the lowest-numbered one not read yet
    local nxt
    if b.series then
        for _, e in ipairs(self:seriesBooks(b.series)) do
            if e.status ~= "read" and e.title ~= b.title and (e.number or 0) > (b.series_index or 0) then nxt = e; break end
        end
    end
    local kick = "You finished" .. ((b.series and b.series_index) and (" book " .. numStr(b.series_index)) or "")
    self:textCenter(kick:upper(), self.F.kick, x, w, y + px(4))
    y = y + px(20)
    local tf = Canvas.face("CormorantGaramond-SemiBold.ttf", 36)
    y = y + self:para(b.title or "", tf, x, y, w, nil, 2, "center") + px(2)
    self:textCenter((b.author or "") .. (b.series and (" · " .. b.series) or ""), self.F.ital, x, w, y, self:grey())
    y = y + px(26)
    self:rule(x, y, w)
    y = y + px(14)
    if nxt then
        self:textCenter("NEXT IN THE SERIES", self.F.kick, x, w, y)
        y = y + px(22)
        local cw, ch = px(180), px(270)
        self:cover(nxt.book or { title = nxt.title }, x + math.floor((w - cw) / 2), y, cw, ch)
        y = y + ch + px(14)
        y = y + self:para(nxt.title or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 26), x, y, w, nil, 2, "center") + px(4)
        local total = #self:seriesBooks(b.series)
        local meta = "Book " .. numStr(nxt.number) .. (total > 0 and (" of " .. total) or "") .. " · " .. (nxt.book and "in your library" or "not in your library yet")
        if nxt.book and (nxt.book.pages or nxt.book.pages_meta) then meta = meta .. " · " .. (nxt.book.pages or nxt.book.pages_meta) .. " pages" end
        self:textCenter(meta, self.F.small, x, w, y, self:grey())
        local by = self.H - px(110)
        if nxt.book then
            local file = nxt.book.file
            self:bigButton("Start book " .. numStr(nxt.number), nil, by + px(6), function() self:open(file) end)
        end
        self:link("Not yet, back to my library", by + px(78), function() self:close() end)
        return
    end
    -- standalone: the numbers, then next by the author
    local st = RS.book(b.md5)
    local finished, target = self:goal()
    local items = { { st.days, "days" }, { hmShort(st.minutes), "read" }, { st.sessions, "sessions" },
        { target and (finished .. "/" .. target) or finished, "books in " .. os.date("%Y") } }
    local cw4 = math.floor(w / 4)
    for i, it in ipairs(items) do
        self:textCenter(tostring(it[1]), self.F.num, x + (i - 1) * cw4, cw4, y)
        self:textCenter(it[2], self.F.small, x + (i - 1) * cw4, cw4, y + px(22), self:grey())
    end
    y = y + px(44)
    self:rule(x, y, w)
    y = y + px(16)
    local books = self:authorBooks(b.author)
    local nb
    for _, e in ipairs(books) do
        if e.title ~= b.title and e.status == "in_library" then nb = e; break end
    end
    if nb then
        self:kicker("Next by " .. b.author, x, y)
        y = y + px(18)
        local cw, ch = px(140), px(210)
        self:cover(nb.book, x, y, cw, ch)
        local tx, tw = x + cw + px(16), w - cw - px(16)
        local th = self:para(nb.title, Canvas.face("CormorantGaramond-SemiBold.ttf", 24), tx, y, tw, nil, 3)
        local pages = nb.book.pages or nb.book.pages_meta
        self:text("In your library" .. (pages and (" · " .. pages .. " pages") or ""), self.F.small, tx, y + th + px(4), self:grey(), tw)
        local file = nb.book.file
        self:fillBox(tx, y + ch - px(46), tw, px(46), self:fg(), 12)
        self:textCenter("Start reading", self.F.btn, tx, tw, y + ch - px(46) + math.floor((px(46) - self:lineHeight(self.F.btn)) / 2), self:bg())
        self:hit(tx, y + ch - px(46), tw, px(46), function() self:open(file) end)
        y = y + ch + px(16)
    end
    local also = {}
    for _, e in ipairs(books) do if e.title ~= b.title and e ~= nb then table.insert(also, e) end end
    if #also > 0 then
        self:kicker("Also by " .. b.author, x, y)
        y = y + px(16)
        for i = 1, math.min(#also, math.max(1, math.floor((self.H - px(60) - y) / px(64)))) do
            y = self:bookRow(also[i], x, y, w)
        end
    end
    self:text("Marked finished. Life Ops updates at the next sync.", self.F.small, x, self.H - px(32), self:grey())
end

-- one book in a list: small cover, title, a line under it, status pill
function Shelf:bookRow(e, x, y, w, sub, pill_filled)
    local rh = px(64)
    self:cover(e.book or { title = "" }, x, y + px(4), px(38), px(56))
    self:text(e.title or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 18), x + px(50), y + px(10), self:fg(), w - px(170))
    local parts = {}
    if e.year then table.insert(parts, tostring(e.year)) end
    if e.status == "reading" and e.book and e.book.pct then table.insert(parts, math.floor(e.book.pct * 100 + 0.5) .. "%") end
    local line = sub or table.concat(parts, " · ")
    self:text(line, self.F.small, x + px(50), y + px(36), self:grey(), w - px(170))
    self:pill(STATUS[e.status] or e.status, x + w, y + px(20), pill_filled)
    self:rule(x, y + rh - 1, w, self:fg())
    if e.book then
        local file = e.book.file
        self:hit(x, y, w, rh, function() self:push({ name = "book", file = file }) end)
    end
    return y + rh
end

-- ---------- an author (NX3_Author) ----------

function Shelf:drawAuthor()
    local a = self.route.author
    local x, w = px(24), self.W - px(48)
    local y = self:header("Authors")
    local books = self:authorBooks(a)
    local read, reading, unread = 0, 0, 0
    for _, e in ipairs(books) do
        if e.status == "read" then read = read + 1 elseif e.status == "reading" then reading = reading + 1 else unread = unread + 1 end
    end
    y = self:bigTitle("Author", a, x, y, w, 40)
    self:text(#books .. " books · " .. read .. " read · " .. reading .. " reading · " .. unread .. " unread", self.F.small, x, y, self:grey())
    y = y + px(22)
    local filter = self.route.filter or "unread"
    local cx = x
    for _, f in ipairs({ { "unread", "Not read yet" }, { "all", "All" }, { "read", "Read" } }) do
        local fw = self:width(f[2], self.F.small) + px(20)
        self:button(f[2], cx, y, fw, px(24), filter == f[1], function() self.route.filter = f[1]; self:refresh() end, self.F.small, 12)
        cx = cx + fw + px(6)
    end
    y = y + px(36)
    local first_unread_seen = false
    local function list(filter_fn, title)
        local any = false
        for _, e in ipairs(books) do
            if filter_fn(e) and y < self.H - px(70) then
                if title and not any then self:kicker(title, x, y + px(4)); y = y + px(20) end
                any = true
                local sub
                if e.status == "in_library" and not first_unread_seen then sub = (e.year and (e.year .. " · ") or "") .. "next up"; first_unread_seen = true end
                y = self:bookRow(e, x, y, w, sub, e.status == "in_library")
            end
        end
    end
    -- in library first, then reading, then not in library
    table.sort(books, function(p, q)
        local order = { in_library = 1, reading = 2, want_to_read = 3, not_in_library = 4, read = 5 }
        if order[p.status] ~= order[q.status] then return (order[p.status] or 9) < (order[q.status] or 9) end
        return (tonumber(p.year) or 0) < (tonumber(q.year) or 0)
    end)
    if filter ~= "read" then list(function(e) return e.status ~= "read" end) end
    if filter ~= "unread" then list(function(e) return e.status == "read" end, filter == "all" and "Read" or nil) end
    if #books == 0 then self:text("No books by " .. a .. " yet.", self.F.ital, x, y, self:grey()) end
end

-- ---------- a series (NX4_SeriesPage) ----------

function Shelf:drawSeries()
    local name = self.route.series or ""
    local x, w = px(24), self.W - px(48)
    local y = self:header("Series")
    local books = self:seriesBooks(name)
    local read, nxt = 0, nil
    for _, e in ipairs(books) do
        if e.status == "read" then read = read + 1 elseif not nxt then nxt = e end
    end
    y = self:bigTitle("Series", name, x, y, w, 40)
    local author = books[1] and books[1].book and books[1].book.author or ""
    if author ~= "" then self:text(author, self.F.ital, x, y, self:grey()); y = y + px(20) end
    self:text(#books .. " books · " .. read .. " read" .. (nxt and (" · next: book " .. numStr(nxt.number)) or ""), self.F.small, x, y, self:grey())
    y = y + px(24)
    -- the first three (or the three around "next") as covers
    local start = 1
    if nxt then
        for i, e in ipairs(books) do if e == nxt then start = math.max(1, math.min(i - 1, #books - 2)) end end
    end
    local gap = px(12)
    local cw = math.floor((w - 2 * gap) / 3)
    local ch = math.floor(cw * 1.5)
    for k = 0, 2 do
        local e = books[start + k]
        if e then
            local cx = x + k * (cw + gap)
            self:cover(e.book or { title = e.title }, cx, y, cw, ch)
            local cap = "Book " .. numStr(e.number) .. " · " .. (e.status == "read" and "read" or (e == nxt and "up next" or (STATUS[e.status] or ""):lower()))
            self:text(cap, self.F.small, cx, y + ch + px(6), self:grey(), cw)
            if e.book then local f = e.book.file; self:hit(cx, y, cw, ch, function() self:push({ name = "book", file = f }) end) end
        end
    end
    y = y + ch + px(28)
    self.bb:paintRect(x, y, w, px(4), TRACK)
    if #books > 0 then self.bb:paintRect(x, y, math.floor(w * read / #books), px(4), self:fg()) end
    y = y + px(16)
    for _, e in ipairs(books) do
        if y > self.H - px(150) then break end
        self:text(numStr(e.number), self.F.num, x, y + px(20))
        local sub
        if e.status == "read" and e.book and e.book.finished_on then sub = "Finished in " .. os.date("%B", RS.ts(e.book.finished_on))
        elseif e.book then sub = "In your library" .. ((e.book.pages or e.book.pages_meta) and (" · " .. (e.book.pages or e.book.pages_meta) .. " pages") or "") end
        local row_e = e
        if e == nxt then row_e = {}; for k, v in pairs(e) do row_e[k] = v end; row_e.status = "up_next" end
        STATUS.up_next = "Up next"
        self:bookRow(row_e, x + px(28), y, w - px(28), sub, e == nxt)
        y = y + px(64)
    end
    if nxt and nxt.book then
        local file = nxt.book.file
        self:bigButton("Start book " .. numStr(nxt.number), nil, self.H - px(80), function() self:open(file) end)
    end
end

-- ---------- page turns and drawing ----------

function Shelf:onPageSwipe(dir)
    local r = self.route
    if r.name == "month" then
        if dir == "west" and r.sub == 1 then r.sub = 2; self:refresh(true)
        elseif dir == "east" and r.sub == 2 then r.sub = 1; self:refresh(true)
        elseif dir == "east" and r.sub == 1 then self:back() end
    elseif r.name == "finished" then
        if dir == "west" and (r.page or 1) < (r.pages or 1) then r.page = r.page + 1; self:refresh(true)
        elseif dir == "east" and (r.page or 1) > 1 then r.page = r.page - 1; self:refresh(true) end
    elseif dir == "east" then
        self:back()
    end
end

function Shelf:draw()
    local n = self.route.name
    if n == "month" then return self:drawMonth() end
    if n == "book" then return self:drawBook() end
    if n == "finish" then return self:drawFinish() end
    if n == "author" then return self:drawAuthor() end
    if n == "series" then return self:drawSeries() end
    if n == "finished" then return self:drawFinished() end
    if n == "fix" then return self:drawFix() end
    return self:drawStats()
end

return Shelf
