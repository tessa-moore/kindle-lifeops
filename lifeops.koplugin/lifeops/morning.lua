--[[
The Morning Edition: the page that greets Tessa when she wakes the Kindle
between 5 and 10 AM, then the morning, one page per step. Follows the
final boards: E_AM_Today (front), D2_Checkins (check-ins), T_AM_Time,
T_AM_Puzzle + T_AM_Sudoku (and the other puzzles), T_AM_Word, E_AM_Good,
T_AM_Day, T_AM_Grat, T_AM_Affirm, then the book with the timer (T_AM_Read).

Every step can be skipped. Swipe right to go back a step. Anything typed is
queued and sent to Life Ops at the next sync.
]]
local UIManager = require("ui/uimanager")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local Games = require("lifeops/games")
local LocalStats = require("lifeops/localstats")
local Lock = require("lifeops/lockscreen")
local Puzzles = require("lifeops/puzzles")
local Store = require("lifeops/store")
local Timer = require("lifeops/timer")
local Today = require("lifeops/today")
local Weather = require("lifeops/weather")

local px = Canvas.px
local TRACK = Canvas.TRACK

local Morning = Canvas:extend{
    name = "lifeops_morning",
    light_corner = true,
}

-- how long she has (T_AM_Time)
local PLANS = {
    { mins = 10, puzzle = 2, read = 3, text = "Quick puzzle · word · good thing · your day · gratitude · affirmations · 3 min reading" },
    { mins = 15, puzzle = 5, read = 6, text = "Puzzle · word · good thing · your day · gratitude · affirmations · 6 min reading" },
    { mins = 25, puzzle = 10, read = 12, text = "Longer puzzle · everything · 12 min reading" },
}

-- "09:30" -> "9:30 AM"
local function ampm(hhmm)
    local h, m = tostring(hhmm or ""):match("(%d+):(%d+)")
    if not h then return hhmm or "" end
    h = tonumber(h)
    local suffix = h >= 12 and "PM" or "AM"
    h = h % 12
    if h == 0 then h = 12 end
    return h .. ":" .. m .. " " .. suffix
end

function Morning:setup()
    self.now = os.time()
    self.bundle = Today.bundle(self.now)
    self.s = Today.state(self.now)
    local s = self.s
    s.pending = s.pending or {}
    s.notes = s.notes or {}
    s.plan = s.plan or PLANS[2]
    self.steps = Today.steps(self.bundle, s.plan)
    self.page = s.page or "front"
    self.ci_page = 1
    self:enterPage()
end

function Morning:saveMorning() Today.save(self.s) end

-- the morning's check-ins, unless they're switched off in Life Ops' morning steps
function Morning:dueCheckins()
    if not Today.checkinsOn() then return {} end
    return Today.checkins(self.bundle, self.s)
end

-- new bundle from a sync: redraw with it
function Morning:reload()
    self.bundle = Today.bundle(os.time())
    self.steps = Today.steps(self.bundle, self.s.plan)
    if self.shown then self:refresh(true) end
end

function Morning:stepIndex(id)
    if id == "play" then id = "puzzle" end
    if id == "readpick" or id == "readlist" then id = "reading" end
    for i, s in ipairs(self.steps) do if s.id == id then return i end end
end

function Morning:minutesLeft(from)
    local m = 0
    for i = from or 1, #self.steps do
        local st = self.steps[i]
        if not self.s.steps[st.id] then m = m + st.mins end
    end
    return m
end

function Morning:go(page)
    if self.editing then self:stopEdit() end
    self:leavePage()
    self.page = page
    self.s.page = page
    Today.save(self.s)
    self:enterPage()
    self:refresh(true)
end

-- time spent on the puzzle counts only while it's on screen
function Morning:enterPage()
    if self.page == "play" then self.play_t0 = os.time() end
end
function Morning:leavePage()
    if self.page == "play" and self.play_t0 and self.s.pz and not self.s.pz.finished then
        self.s.pz.secs = (self.s.pz.secs or 0) + (os.time() - self.play_t0)
    end
    self.play_t0 = nil
end
function Morning:puzzleSecs()
    local p = self.s.pz or {}
    if p.finished then return p.secs or 0 end
    return (p.secs or 0) + (self.play_t0 and (os.time() - self.play_t0) or 0)
end

-- a puzzle just ended (solved, or answer shown)
function Morning:puzzleEnded(solved, result)
    local p = self.s.pz
    local secs = self:puzzleSecs()
    p.secs, self.play_t0 = secs, nil
    self.s.puzzle = { type = p.kind, difficulty = p.level or "", solved = solved, seconds = secs, result = result }
    -- the full result for Life Ops' puzzle progress (times, accuracy, mistakes, hints)
    pcall(function()
        local r = { date = self.s.date, game = p.kind, difficulty = p.level or "", solved = solved and true or false,
            seconds = secs, result = result, part = self.is_night and "night" or "morning" }
        if p.kind == "sudoku" then r.mistakes = 3 - (p.mistakes or 3); r.hints = p.hints or 0 end
        if p.kind == "five" then r.guesses = p.guesses and #p.guesses or nil end
        if p.kind == "sprint" then
            r.answered, r.correct = p.n or 0, p.right or 0
            r.accuracy = (p.n and p.n > 0) and math.floor((p.right or 0) / p.n * 100 + 0.5) / 100 or nil
            r.seconds = p.length or secs
        end
        Today.queue("puzzle_result", r)
    end)
    local hist = Store.read("puzzles", { list = {} })
    hist.list = hist.list or {}
    table.insert(hist.list, 1, { date = self.s.date, kind = p.kind, result = result, solved = solved })
    while #hist.list > 60 do table.remove(hist.list) end
    Store.write("puzzles", hist)
    Today.mark(self.s, "puzzle", "done")
end

-- the next step in her order (self.steps follows Life Ops' morning_steps)
function Morning:nextAfter(id)
    local seen = false
    for _, st in ipairs(self.steps) do
        if seen and st.id ~= "reading" then return st.id end
        if st.id == id then seen = true end
    end
    return "reading"
end

function Morning:advance(how)
    local id = self.page == "play" and "puzzle" or self.page
    if how and not (id == "puzzle" and self.s.steps.puzzle == "done") then Today.mark(self.s, id, how) end
    local nxt = self:nextAfter(id)
    if nxt == "reading" then return self:startReading() end
    self:go(nxt)
end

function Morning:onPageSwipe(dir)
    if self.page == "habits" and self:habitsSwipe(dir) then return end
    if self.editing or dir ~= "east" then return end
    local order = { "front", "time" }
    for _, st in ipairs(self.steps) do if st.id ~= "reading" then order[#order + 1] = st.id end end
    local cur = self.page == "play" and "puzzle" or self.page
    for i = #order, 2, -1 do
        if order[i] == cur then
            for j = i - 1, 1, -1 do
                if order[j] == "front" or order[j] == "time" or self:stepIndex(order[j]) then return self:go(order[j]) end
            end
        end
    end
end

-- ---------- shared bits ----------

-- T_AM header: progress bar, "Step 2 of 7 · Word of the day", minutes left
function Morning:stepHeader(x, y, w, label)
    local i = self:stepIndex(self.page) or 1
    local n = #self.steps
    local gap = px(4)
    local segw = (w - (n - 1) * gap) / n
    for k = 1, n do
        local sx = math.floor(x + (k - 1) * (segw + gap))
        self.bb:paintRect(sx, y, math.floor(segw), px(3), k <= i and self:fg() or self:line())
    end
    y = y + px(10)
    self:text("Step " .. i .. " of " .. n .. " · " .. (label or self.steps[i].title), self.F.small, x, y, self:grey())
    local close = "Close"
    local cw = self:width(close, self.F.small)
    self:text(close, self.F.small, x + w - cw, y, self:fg())
    self:rule(x + w - cw, y + self:lineHeight(self.F.small), cw)
    self:hit(x + w - cw - px(20), y - px(12), cw + px(40), px(36), function() self:leave() end)
    local left = "≈ " .. self:minutesLeft(i) .. " min left   ·   "
    self:textRight(left, self.F.small, x + w - cw, y, self:grey())
    -- light button, just before the time left
    local r = px(7)
    local mx = x + w - cw - self:width(left, self.F.small) - px(14)
    local my = y + math.floor(self:lineHeight(self.F.small) / 2)
    self:moon(mx, my, r)
    self:hit(mx - px(22), y - px(12), px(44), px(36), function() self:openLight() end)
    return y + px(24)
end

-- kicker + note on the right, big title, heavy rule under it
function Morning:titleBlock(kicker, note, title, x, y, w, title_face)
    self:kicker(kicker, x, y)
    if note then self:textRight(note, self.F.small, x + w, y, self:grey()) end
    y = y + px(14)
    local f = title_face or Canvas.face("CormorantGaramond-Medium.ttf", 34)
    local h = self:lineHeight(f)
    self:text(title, f, x, y - px(2), nil, w)
    y = y + h + px(2)
    self:rule(x, y, w, self:fg(), px(1.5))
    return y + px(14)
end

function Morning:footer(label, fn, skip_label, skip_fn)
    local by = self.H - px(110)
    self:bigButton(label, nil, by + px(6), fn)
    if skip_label then self:link(skip_label, by + px(78), skip_fn) end
end

-- ---------- check-ins ----------

local CAPTION = {
    scale = "Scale · tap one", choice = "Tap one", multi = "Pick several · tap again to undo",
    counter = "Counter · tap + or −", yesno = "Yes / no", text = "Short text · keyboard opens",
}

-- every tap is saved at once, so an answer survives sleep or leaving the page
function Morning:pendChanged()
    Today.save(self.s)
    self:refresh()
end

-- anything ticked but not yet sent goes to Life Ops (page closing, or found on the next open)
function Morning:commitPending()
    if not (self.s and self.s.pending and next(self.s.pending)) then return end
    local due = Today.checkins(self.bundle or {}, self.s)
    self:commitCheckins(due)
end

function Morning:onCloseWidget()
    pcall(self.commitPending, self)
    if Canvas.onCloseWidget then return Canvas.onCloseWidget(self) end
end

function Morning:commitCheckins(list)
    for _, c in ipairs(list or {}) do
        local v = self.s.pending[c.id]
        if v ~= nil then Today.answer(self.s, c, v) end
        self.s.pending[c.id] = nil
    end
    Today.save(self.s)
end

-- one check-in question with its answer controls; returns the height used
-- every question type Life Ops uses on the phone, mapped onto the Kindle's controls
local TYPE_ALIASES = {
    number = "counter", count = "counter", stepper = "counter", integer = "counter", duration = "counter",
    rating = "scale", slider = "scale", range = "scale",
    boolean = "yesno", bool = "yesno", checkbox = "yesno", toggle = "yesno",
    choice = "single", select = "single", radio = "single", dropdown = "single",
    tags = "multi", multiselect = "multi", multi_select = "multi", checklist = "multi",
    textarea = "text", note = "text", long_text = "text", short_text = "text",
    clock = "time",
}
function Morning.checkinType(c)
    local t = tostring(c.type or ""):lower()
    t = TYPE_ALIASES[t] or t
    if t == "counter" or t == "scale" or t == "yesno" or t == "single" or t == "multi" or t == "text" or t == "time" then return t end
    if type(c.options) == "table" and #c.options > 0 then return "single" end
    if tonumber(c.min) and tonumber(c.max) then return "scale" end
    return "text"
end

local function clockAdd(hhmm, mins)
    local h, m = tostring(hhmm or ""):match("^(%d+):(%d+)")
    local total = (tonumber(h) or 22) * 60 + (tonumber(m) or 0) + mins
    total = total % (24 * 60)
    return string.format("%02d:%02d", math.floor(total / 60), total % 60)
end

local function clockLabel(hhmm)
    local h, m = tostring(hhmm):match("^(%d+):(%d+)")
    h, m = tonumber(h), tonumber(m)
    if not h then return hhmm end
    local ap = h >= 12 and "PM" or "AM"
    local h12 = h % 12 == 0 and 12 or h % 12
    return string.format("%d:%02d %s", h12, m, ap)
end

function Morning:checkin(c, x, y, w, caption)
    local pend = self.s.pending
    local t = Morning.checkinType(c)
    local y0 = y
    local opts = type(c.options) == "table" and c.options or {}
    if t == "yesno" and #opts == 0 then opts = { "Yes", "No" } end
    if t == "scale" and #opts == 0 then
        local lo, hi = tonumber(c.min) or 1, tonumber(c.max) or 5
        if hi - lo > 9 then hi = lo + 9 end
        for v = lo, hi do opts[#opts + 1] = tostring(v) end
    end
    local qf = Canvas.face("CormorantGaramond-SemiBold.ttf", 19)

    if t == "time" then
        -- a clock time (bedtime, wake time): −/+ 15 minutes from Life Ops' default
        local bw = px(50)
        local v = pend[c.id] or c.default or c.from or "22:30"
        local lh = self:lineHeight(qf)
        self:para(c.question or "", qf, x, y + math.floor((bw - lh) / 2), w - 3 * bw - px(60))
        local right = x + w
        self:button("+", right - bw, y, bw, bw, nil, function() pend[c.id] = clockAdd(v, 15); self:pendChanged() end, self.F.numbig)
        self:button("−", right - 3 * bw - px(50), y, bw, bw, nil, function() pend[c.id] = clockAdd(v, -15); self:pendChanged() end, self.F.numbig)
        local mid = right - 2 * bw - px(45)
        self:textCenter(clockLabel(v), self.F.num, mid - px(10), bw + px(60), y + px(12))
        if not pend[c.id] then
            self:textCenter("tap ± to set", self.F.small, mid - px(10), bw + px(60), y + bw - px(4), self:grey())
        end
        return bw + px(10)
    end

    if t == "counter" then
        local bw = px(50)
        local step = tonumber(c.step) or 1
        local lo, hi = tonumber(c.min) or 0, tonumber(c.max)
        local v = pend[c.id] or tonumber(c.value) or c.from or c.default or lo
        local lh = self:lineHeight(qf)
        self:para(c.question or "", qf, x, y + math.floor((bw - lh) / 2), w - 3 * bw - px(20))
        local right = x + w
        self:button("+", right - bw, y, bw, bw, nil, function()
            local nv = v + step
            if hi then nv = math.min(hi, nv) end
            pend[c.id] = nv; self:pendChanged()
        end, self.F.numbig)
        self:button("−", right - 3 * bw - px(10), y, bw, bw, nil, function() pend[c.id] = math.max(lo, v - step); self:pendChanged() end, self.F.numbig)
        local mid = right - 2 * bw - px(5)
        local shown = (math.floor(v) == v) and tostring(math.floor(v)) or tostring(v)
        self:textCenter(shown, self.F.numbig, mid - px(10), bw + px(20), y + px(2))
        if c.unit then self:textCenter(c.unit, self.F.small, mid - px(10), bw + px(20), y + px(32), self:grey()) end
        y = y + bw
        if caption then self:text(CAPTION.counter, self.F.small, x, y + px(10), self:grey()); y = y + px(26) end
        return y - y0
    end

    y = y + self:para(c.question or "", qf, x, y, w) + px(8)

    if t == "text" then
        self:field("ci:" .. c.id, x, y, w, px(44), pend[c.id], "Tap to write", function(txt)
            pend[c.id] = txt ~= "" and txt or nil
            Today.save(self.s)
        end)
        y = y + px(44)
        if caption then self:text(CAPTION.text, self.F.small, x, y + px(8), self:grey()); y = y + px(24) end
        return y - y0
    end

    local per = (#opts <= 5) and math.max(#opts, 1) or 4
    if t == "yesno" then per = 2 end
    local gap = px(8)
    local bh = px(t == "yesno" and 42 or 40)
    local bw = math.floor((w - (per - 1) * gap) / per)
    -- long labels ("Heavy screen use late") get fewer per row instead of being cut off
    local widest = 0
    for _, o in ipairs(opts) do widest = math.max(widest, self:width("✓ " .. tostring(o), self.F.btn) + px(20)) end
    if type(c.groups) == "table" then for _, gp in ipairs(c.groups) do for _, o in ipairs(type(gp) == "table" and gp.options or {}) do
        widest = math.max(widest, self:width("✓ " .. tostring(o), self.F.btn) + px(20)) end end end
    while per > 2 and widest > bw do
        per = per - 1
        bw = math.floor((w - (per - 1) * gap) / per)
    end
    -- pick-several: what's already ticked on the phone shows ticked; grouped lists get their headings
    local preticked = {}
    if type(c.selected) == "table" then for _, v in ipairs(c.selected) do preticked[#preticked + 1] = tostring(v) end end
    local sections = {}
    if t == "multi" and type(c.groups) == "table" and #c.groups > 0 then
        for _, gp in ipairs(c.groups) do
            if type(gp) == "table" and type(gp.options) == "table" and #gp.options > 0 then
                sections[#sections + 1] = { label = gp.label, options = gp.options }
            end
        end
    end
    if #sections == 0 then sections = { { options = opts } } end
    for si, sec in ipairs(sections) do
        if sec.label then
            self:kicker(sec.label, x, y + px(2))
            y = y + px(20)
        end
        for i, o in ipairs(sec.options) do
            local r, col = math.floor((i - 1) / per), (i - 1) % per
            local bx, by = x + col * (bw + gap), y + r * (bh + gap)
            if t == "multi" then
                local sel = type(pend[c.id]) == "table" and pend[c.id] or preticked
                local on = false
                for _, v in ipairs(sel) do if v == o then on = true end end
                self:button((on and "✓ " or "") .. o, bx, by, bw, bh, on, function()
                    local cur = type(pend[c.id]) == "table" and pend[c.id] or { unpack(preticked) }
                    local out, found = {}, false
                    for _, v in ipairs(cur) do if v == o then found = true else table.insert(out, v) end end
                    if not found then table.insert(out, o) end
                    pend[c.id] = out
                    self:pendChanged()
                end)
            else
                self:button(tostring(o), bx, by, bw, bh, pend[c.id] == o, function()
                    pend[c.id] = (pend[c.id] == o) and nil or o
                    self:pendChanged()
                end)
            end
        end
        local rows = math.ceil(#sec.options / per)
        y = y + rows * bh + (rows - 1) * gap
        if si < #sections then y = y + px(12) end
    end
    if caption then self:text(CAPTION[t] or "", self.F.small, x, y + px(8), self:grey()); y = y + px(24) end
    return y - y0
end

-- how many check-ins fit on one page
function Morning:checkinPages(due)
    local pages, cur, used = {}, {}, 0
    local room = px(600)
    for _, c in ipairs(due) do
        local ct = Morning.checkinType(c)
        local nopts = type(c.options) == "table" and #c.options or 2
        local per = nopts <= 5 and 5 or 3
        local est = (ct == "counter" or ct == "time") and px(86) or (ct == "text" and px(106)
            or (px(70) + math.ceil(nopts / per) * px(48) - px(8)))
        if type(c.groups) == "table" and #c.groups > 0 then
            -- each heading, plus a part-filled row per group
            est = est + #c.groups * (px(32) + px(24))
        end
        if used + est > room and #cur > 0 then table.insert(pages, cur); cur, used = {}, 0 end
        table.insert(cur, c)
        used = used + est + px(30)
        if c.type ~= "counter" then used = used + px(0) end
    end
    if #cur > 0 then table.insert(pages, cur) end
    return pages
end

function Morning:drawCheckins()
    local x, w = px(24), self.W - px(48)
    local y = px(22)
    local due = self:dueCheckins()
    if #due == 0 then return self:go("time") end
    local pages = self:checkinPages(due)
    local n = #pages
    self.ci_page = self.ci_page or 1
    if self.ci_page == 1 or not self.ci_total then self.ci_total = n + self.ci_page - 1 end
    local list = pages[1] -- answered ones drop out, so the next page is always the first
    self:text("Morning check-in · page " .. self.ci_page .. " of " .. self.ci_total, self.F.small, x, y, self:grey())
    self:textRight(Core.clock(os.time()), self.F.small, x + w, y, self:grey())
    y = y + px(26)
    self:kicker("Check-in", x, y)
    y = y + px(16)
    self:text("How are you starting today?", Canvas.face("CormorantGaramond-SemiBold.ttf", 34), x, y - px(4), nil, w)
    y = y + px(60)
    for _, c in ipairs(list) do
        y = y + self:checkin(c, x, y, w, true) + px(12)
        self:rule(x, y, w, self:line())
        y = y + px(18)
    end
    local last = n == 1
    local by = self.H - px(110)
    self:bigButton(last and "Save check-in" or "Next", nil, by + px(6), function()
        if self.editing then self:stopEdit() end
        self:commitCheckins(list)
        -- anything left unanswered on this page counts as dismissed for today
        Today.dismiss(self.s, list)
        Today.save(self.s)
        if last or #self:dueCheckins() == 0 then self:go("time")
        else self.ci_page = self.ci_page + 1; self:refresh(true) end
    end)
    self:link("Dismiss for today", by + px(78), function()
        Today.dismiss(self.s, due)
        self.s.checkins_dismissed = true
        Today.save(self.s)
        self:go("time")
    end)
end

-- ---------- habits (midday and night) ----------
-- From Life Ops' "habits" list in the bundle. Tap to tick one off; counted habits
-- (water, say) go up with each tap, and the "−" on the left takes one off.
-- Every tap is sent to Life Ops as a habit_check entry; the latest one wins.

-- today's ticks, shared by the morning, midday and night pages (and kept after a
-- sync, so what she ticked stays ticked even before Life Ops has caught up)
local function ticks(date)
    local t = Store.read("habit-ticks", {})
    if t.date ~= date then t = { date = date, ticks = {} } end
    t.ticks = t.ticks or {}
    return t
end

function Morning:habitState(h)
    local t = ticks(self.s.date).ticks[h.id]
    if t then return { done = t.done == true, count = tonumber(t.count) or 0 } end
    return { done = h.done == true, count = tonumber(h.count) or 0 }
end

function Morning:setHabit(h, st)
    local t = ticks(self.s.date)
    t.ticks[h.id] = { done = st.done, count = st.count, name = h.name, target = h.target, unit = h.unit }
    Store.write("habit-ticks", t)
    local fields = { habit_id = h.id, date = self.s.date }
    if h.target then fields.count = st.count; fields.done = st.count >= tonumber(h.target) else fields.done = st.done end
    Today.queue("habit_check", fields)
    require("lifeops/api").log("habit tick queued: " .. tostring(h.id) .. " (" .. #Store.queue() .. " waiting)")
    self:refresh()
end

function Morning:habitsBox(x, y, w, max_rows)
    local list = type(self.bundle.habits) == "table" and self.bundle.habits or {}
    if #list == 0 then return y end
    local done_n = 0
    for _, h in ipairs(list) do
        local st = self:habitState(h)
        if (h.target and st.count >= tonumber(h.target)) or (not h.target and st.done) then done_n = done_n + 1 end
    end
    local top = y + px(8)
    local ix, iw = x + px(14), w - px(28)
    local yy = top + px(18)
    local gap = px(8)
    local pw = math.floor((iw - gap) / 2)
    local ph = px(36)
    local ordered = self:habitList("all")
    local shown = math.min(#ordered, (max_rows or 4) * 2)
    for i = 1, shown do
        local h = ordered[i]
        local st = self:habitState(h)
        local r, c = math.floor((i - 1) / 2), (i - 1) % 2
        local bx, by = ix + c * (pw + gap), yy + r * (ph + gap)
        if h.target then
            local target = tonumber(h.target)
            local full = st.count >= target
            local label = h.name .. "  " .. st.count .. "/" .. target .. (h.unit and (" " .. h.unit) or "")
            self:button(label, bx, by, pw, ph, full, function()
                self:setHabit(h, { count = st.count + 1, done = st.count + 1 >= target })
            end, self.F.small, 18)
            -- the minus on the left
            local mw = px(34)
            self:text("−", self.F.btn, bx + px(12), by + math.floor((ph - self:lineHeight(self.F.btn)) / 2), full and self:bg() or self:fg())
            self:hit(bx, by, mw, ph, function()
                if st.count > 0 then self:setHabit(h, { count = st.count - 1, done = st.count - 1 >= target }) end
            end)
        else
            self:button((st.done and "✓ " or "") .. (h.name or ""), bx, by, pw, ph, st.done, function()
                self:setHabit(h, { done = not st.done, count = st.count })
            end, self.F.small, 18)
        end
    end
    local rows = math.ceil(shown / 2)
    yy = yy + rows * (ph + gap) - gap + px(12)
    if #list > shown then
        local more = "See all " .. #list .. " ›"
        self:textRight(more, self.F.smallm or self.F.small, ix + iw, yy - px(4))
        self:hit(ix + iw - px(160), yy - px(14), px(170), px(36), function() self:openHabits() end)
        yy = yy + px(14)
    end
    self:legendBox("Habits · " .. done_n .. " of " .. #list .. " done", x, top, w, yy - top)
    return yy + px(14)
end

-- the full list, a page at a time (there can be dozens): not done first
-- all of today's habits in Life Ops' order (plus any she ticked that Life Ops has
-- since dropped from the list), filtered by All / To do / Done
function Morning:habitList(filter)
    local list = {}
    local seen = {}
    for _, h in ipairs(type(self.bundle.habits) == "table" and self.bundle.habits or {}) do
        list[#list + 1] = h
        seen[h.id] = true
    end
    for id, t in pairs(ticks(self.s.date).ticks) do
        if not seen[id] and t.name then list[#list + 1] = { id = id, name = t.name, done = t.done, target = t.target, unit = t.unit } end
    end
    local done_n, out = 0, {}
    for _, h in ipairs(list) do
        local st = self:habitState(h)
        local d = (h.target and st.count >= tonumber(h.target)) or (not h.target and st.done)
        if d then done_n = done_n + 1 end
        if not filter or filter == "all" or (filter == "done" and d) or (filter == "todo" and not d) then out[#out + 1] = h end
    end
    return out, done_n, #list
end

function Morning:openHabits()
    self.hab_page, self.hab_filter = 1, "all"
    self.habits_from = self.page
    self:go("habits")
end

function Morning:habitsSwipe(dir)
    if dir == "west" and (self.hab_page or 1) < (self.hab_pages or 1) then self.hab_page = self.hab_page + 1; self:refresh(true); return true end
    if dir == "east" and (self.hab_page or 1) > 1 then self.hab_page = self.hab_page - 1; self:refresh(true); return true end
    return false
end

function Morning:drawHabitsPage()
    local x, w = px(24), self.W - px(48)
    local in_flow = self.steps and self:stepIndex("habits")
    local y
    if in_flow then
        y = self:stepHeader(x, px(22), w)
    else
        y = px(22)
        local back = "‹ Back"
        self:text(back, self.F.small, x, y)
        self:hit(x - px(10), y - px(10), self:width(back, self.F.small) + px(40), px(40), function() self:go(self.habits_from or "front") end)
        self:textRight(Core.clock(os.time()), self.F.small, x + w, y, self:grey())
        y = y + px(26)
    end
    self.hab_filter = self.hab_filter or "all"
    local list, ndone, total = self:habitList(self.hab_filter)
    y = self:titleBlock("Today's habits", ndone .. " of " .. total .. " done", in_flow and "How did today go?" or "Your habits", x, y, w)
    local cx = x
    for _, f in ipairs({ { "all", "All " .. total }, { "todo", "To do " .. (total - ndone) }, { "done", "Done " .. ndone } }) do
        local fw = self:width(f[2], self.F.small) + px(22)
        self:button(f[2], cx, y - px(4), fw, px(26), self.hab_filter == f[1], function()
            self.hab_filter, self.hab_page = f[1], 1
            self:refresh()
        end, self.F.small, 13)
        cx = cx + fw + px(8)
    end
    y = y + px(32)
    local rh = px(50)
    local room = self.H - px(130) - y - px(30)
    local per = math.max(1, math.floor(room / rh))
    self.hab_pages = math.max(1, math.ceil(#list / per))
    self.hab_page = math.min(self.hab_page or 1, self.hab_pages)
    local first = (self.hab_page - 1) * per
    for i = first + 1, math.min(#list, first + per) do
        local h = list[i]
        local st = self:habitState(h)
        local done = h.target and st.count >= tonumber(h.target) or (not h.target and st.done)
        local bs = px(26)
        local by = y + math.floor((rh - bs) / 2)
        if done then
            self:fillBox(x, by, bs, bs, self:fg(), 5)
            self:textCenter("✓", self.F.bodym, x, bs, by + px(3), self:bg())
        else
            self:box(x, by, bs, bs, self:fg(), 5, px(1.5))
        end
        self:text(h.name or "", self.F.btn, x + bs + px(16), y + math.floor((rh - self:lineHeight(self.F.btn)) / 2), done and self:grey() or self:fg(), w - px(220))
        if h.target then
            local target = tonumber(h.target)
            local bw = px(44)
            local right = x + w
            self:button("+", right - bw, y + px(6), bw, rh - px(12), nil, function()
                self:setHabit(h, { count = st.count + 1, done = st.count + 1 >= target })
            end, self.F.btn)
            self:textCenter(st.count .. "/" .. target, self.F.num, right - bw - px(76), px(70), y + px(13))
            self:button("−", right - 2 * bw - px(80), y + px(6), bw, rh - px(12), nil, function()
                if st.count > 0 then self:setHabit(h, { count = st.count - 1, done = st.count - 1 >= target }) end
            end, self.F.btn)
        else
            self:hit(x, y, w, rh, function() self:setHabit(h, { done = not st.done, count = st.count }) end)
        end
        self:rule(x, y + rh - 1, w, self:line())
        y = y + rh
    end
    if self.hab_pages > 1 then
        local label = "‹   Page " .. self.hab_page .. " of " .. self.hab_pages .. "   ›"
        self:textCenter(label, self.F.small, x, w, y + px(10), self:grey())
        self:hit(x, y, math.floor(w / 2), px(40), function() self:habitsSwipe("east") end)
        self:hit(x + math.floor(w / 2), y, math.floor(w / 2), px(40), function() self:habitsSwipe("west") end)
    end
    if in_flow then
        local nxt = self:nextAfter("habits")
        local label = nxt == "brain_dump" and "Next: brain dump" or "Next"
        self:footer(label, function() self:advance("done") end, "Skip this one", function() self:advance("skipped") end)
    else
        self:footer("Done", function() self:go(self.habits_from or "front") end)
    end
end

-- ---------- front page (E_AM_Today) ----------

function Morning:masthead(x, y, w, title, right_text)
    local fg, grey = self:fg(), self:grey()
    self:text("TESSA'S EDITION", self.F.kick, x, y, grey)
    self:textRight("VOL. I · NO. " .. tonumber(os.date("%j", self.now)), self.F.kick, x + w, y, grey)
    y = y + px(14)
    local mh = self:lineHeight(self.F.mast)
    self:textCenter(title, self.F.mast, x, w, y - px(4))
    y = y + mh - px(6)
    self:rule(x, y, w)
    local date = os.date("%A, %B ", self.now):upper() .. tonumber(os.date("%d", self.now)) .. os.date(", %Y", self.now)
    self:text(date, self.F.kick, x, y + px(6), fg)
    self:textCenter("LONDON", self.F.kick, x, w, y + px(6), fg)
    local wx = Weather.today()
    local right = right_text or (wx and wx.temp and (wx.temp .. "° " .. (wx.sky or ""):upper())) or Core.clock(os.time())
    self:textRight(right, self.F.kick, x + w, y + px(6), fg)
    y = y + px(22)
    self:doubleRule(x, y, w)
    return y + px(4)
end

function Morning:glance(x, y, w)
    local colw = math.floor((w - px(32)) / 3)
    local cols = {}
    local wx = Weather.today()
    table.insert(cols, wx and { "Weather", wx.temp .. "°, " .. (wx.sky or ""), wx.outlook or "" }
        or { "Weather", "–", "Arrives with the next sync" })
    local day = type(self.bundle.your_day) == "table" and self.bundle.your_day or nil
    local events = day and type(day.events) == "table" and day.events or {}
    if day then
        table.insert(cols, { "Calendar", #events == 0 and "A clear day" or (#events .. (#events == 1 and " event" or " events")),
            events[1] and ("First at " .. ampm(events[1].start)) or "" })
    else
        table.insert(cols, { "Calendar", "–", "Arrives with the next sync" })
    end
    local streak = LocalStats.streak(LocalStats.perDay(400))
    local b = Lock.currentBooks()[1]
    table.insert(cols, { "Reading", streak .. "-day streak",
        b and ((b.title or "") .. " · " .. math.floor((b.pct or 0) * 100 + 0.5) .. "%") or "" })
    for i, c in ipairs(cols) do
        local cx = x + (i - 1) * (colw + px(16))
        self:kicker(c[1], cx, y)
        self:text(c[2], self.F.num, cx, y + px(15), self:fg(), colw)
        self:text(c[3], self.F.small, cx, y + px(37), self:grey(), colw)
        if i > 1 then self.bb:paintRect(cx - px(8), y, math.max(1, px(0.5)), px(50), self:line()) end
    end
    return y + px(54)
end

function Morning:drawFront()
    local x, w = px(24), self.W - px(48)
    local y = self:masthead(x, px(22), w, "The Morning Edition")
    y = y + px(12)
    self:text("Good morning, Tessa. Here's your quiet start.", self.F.ital, x, y, self:grey(), w)
    y = y + px(26)

    local due = self:dueCheckins()
    self.front_checkins = { due[1], due[2] }
    -- check-ins on the front only when they fit above the glance and the step list;
    -- otherwise one row that opens them on their own page
    local fit_limit = self.H - px(110) - px(300)
    local hits_before, y_before = #self.hits, y
    if due[1] then
        local top = y
        local ix, iw = x + px(14), w - px(28)
        local yy = top + px(12)
        self:kicker("Before you begin · check-in", ix, yy)
        yy = yy + px(20)
        for i = 1, math.min(2, #due) do
            yy = yy + self:checkin(due[i], ix, yy, iw) + px(14)
        end
        local dw = self:width("Dismiss", self.F.small)
        self:text("Dismiss", self.F.small, ix + iw - dw, yy - px(4), self:fg())
        self:rule(ix + iw - dw, yy - px(4) + self:lineHeight(self.F.small), dw)
        self:hit(ix + iw - dw - px(20), yy - px(14), dw + px(40), px(34), function()
            Today.dismiss(self.s, { due[1], due[2] })
            Today.save(self.s)
            self:refresh(true)
        end)
        yy = yy + px(16)
        if yy > fit_limit then
            -- too tall: wipe what was drawn and offer it as a row instead
            for k = #self.hits, hits_before + 1, -1 do table.remove(self.hits, k) end
            self.bb:paintRect(0, y_before - px(2), self.W, yy - y_before + px(20), self:bg())
            self.front_checkins = {}
            y = y_before
            local n = #due
            local rh0 = px(44)
            self:box(x, y, w, rh0, self:fg())
            self:kicker("Before you begin · check-in", x + px(14), y + px(8))
            self:text(n .. (n == 1 and " question" or " questions"), self.F.body, x + px(14), y + px(20), self:fg())
            self:textRight("Answer ›", self.F.small, x + w - px(14), y + px(22), self:grey())
            self:hit(x, y, w, rh0, function() self:go("checkins") end)
            y = y + rh0 + px(16)
        else
            self:box(x, top, w, yy - top, self:fg())
            y = yy + px(16)
        end
    end

    y = self:glance(x, y, w) + px(8)
    self:rule(x, y, w, self:line())
    y = y + px(12)

    self:kicker("Inside this morning", x, y)
    y = y + px(20)
    local rh = px(28)
    -- one row per step, in her order (gratitude and affirmations share a row when they're next to each other)
    local LABELS = { puzzle = "Puzzle: Sudoku, word, logic or maths", word = "Word of the day", good_thing = "One good thing",
        day = "Your day", gratitude = "Gratitude", affirmations = "Affirmations", reading = "Reading" }
    local rows = {}
    local i = 1
    while i <= #self.steps do
        local id = self.steps[i].id
        local nxt = self.steps[i + 1] and self.steps[i + 1].id
        if id == "gratitude" and nxt == "affirmations" then
            rows[#rows + 1] = { "Gratitude & affirmations", { "gratitude", "affirmations" }, "gratitude" }
            i = i + 2
        else
            rows[#rows + 1] = { LABELS[id] or id, { id }, id }
            i = i + 1
        end
    end
    local hl = type(self.bundle.habits) == "table" and self.bundle.habits or {}
    if #hl > 0 then
        local _, nd, tot = self:habitList()
        table.insert(rows, 1, { "Habits · " .. nd .. " of " .. tot .. " done", {}, "habits" })
    end
    local row_limit = self.H - px(110) - rh
    for _, row in ipairs(rows) do
        if y > row_limit then break end
        local mins, present, all_done, any_skip = 0, false, true, false
        for _, id in ipairs(row[2]) do
            local i = self:stepIndex(id)
            if i then
                present = true
                mins = mins + self.steps[i].mins
                local how = self.s.steps[id]
                if how ~= "done" then all_done = false end
                if how == "skipped" then any_skip = true end
            end
        end
        if #row[2] == 0 then
            self:text(row[1], self.F.body, x, y + px(6), self:fg())
            self:textRight("tick off ›", self.F.small, x + w, y + px(8), self:grey())
            self:rule(x, y + rh - px(1), w, TRACK)
            self:hit(x, y, w, rh, function() self:commitCheckins(self.front_checkins); self:openHabits() end)
            y = y + rh
        elseif present then
            local how = all_done and "done" or (any_skip and "skipped" or nil)
            self:text(row[1], self.F.body, x, y + px(6), how and self:grey() or self:fg())
            local right = how == "done" and "✓ done" or (how == "skipped" and "skipped" or (mins .. " min"))
            self:textRight(right, self.F.small, x + w, y + px(8), self:grey())
            self:rule(x, y + rh - px(1), w, TRACK)
            local target = row[3]
            self:hit(x, y, w, rh, function()
                self:commitCheckins(self.front_checkins)
                if target == "reading" then self:startReading() else self:go(target) end
            end)
            y = y + rh
        end
    end
    if not self.bundle.date and y < self.H - px(160) then
        y = y + px(10)
        self:para("Word of the day, one good thing and your calendar are on their way.", self.F.ital, x, y, w, self:grey())
    end

    local by = self.H - px(110)
    local mins = 0
    for _, st in ipairs(self.steps) do if not self.s.steps[st.id] then mins = mins + st.mins end end
    local remaining = 0
    for _, st in ipairs(self.steps) do if not self.s.steps[st.id] then remaining = remaining + 1 end end
    local rui = require("apps/reader/readerui").instance
    if self.s.started and remaining == 0 then
        -- all done (back here after the reading timer)
        self:bigButton("Your morning is done", "Go to my library", by, function() self:leave() end)
        return
    end
    self:bigButton(self.s.started and "Carry on with my morning" or "Begin my morning",
        "About " .. mins .. " minutes · skip anything", by, function() self:begin() end)
    self:link((rui and rui.document) and "Back to my book" or "Go to my library", by + px(78), function() self:leave() end)
end

function Morning:begin()
    self:commitCheckins(self.front_checkins)
    if self.s.started then
        for _, st in ipairs(self.steps) do
            local id = st.id
            if id ~= "reading" and not self.s.steps[id] then
                return self:go(id == "puzzle" and self.s.pz and not self.s.pz.finished and "play" or id)
            end
        end
        return self:startReading()
    end
    if #self:dueCheckins() > 0 then return self:go("checkins") end
    self:go("time")
end

-- leave for the library (or the book): don't pop up again this morning
function Morning:leave()
    if self.editing then self:stopEdit() end
    self:commitCheckins(self.front_checkins)
    self.s.closed = true
    self:leavePage()
    Today.save(self.s)
    self:close()
    if self.on_leave then self.on_leave() end
end

-- ---------- how long do you have (T_AM_Time) ----------

function Morning:drawTime()
    local x, w = px(24), self.W - px(48)
    local y = px(22)
    self:kicker("Your morning", x, y)
    self:textRight(Core.clock(os.time()) .. " · " .. os.date("%a ", self.now) .. tonumber(os.date("%d", self.now)) .. os.date(" %b", self.now),
        self.F.small, x + w, y, self:grey())
    y = y + px(14)
    local tf = Canvas.face("CormorantGaramond-Medium.ttf", 34)
    self:text("How long do you have?", tf, x, y - px(2))
    y = y + self:lineHeight(tf) + px(2)
    self:rule(x, y, w, self:fg(), px(1.5))
    y = y + px(16)
    self:text("Everything adjusts to fit. Skip any step, any time.", self.F.small, x, y, self:grey())
    y = y + px(32)
    for _, plan in ipairs(PLANS) do
        local on = self.s.plan.mins == plan.mins
        local h = px(46)
        self:legendBox(plan.mins .. " minutes", x, y, w, h, on and px(2) or nil)
        self:text(plan.text, self.F.small, x + px(14), y + px(15), self:fg(), w - px(28))
        self:hit(x, y - px(8), w, h + px(8), function()
            self.s.plan = plan
            self.steps = Today.steps(self.bundle, plan)
            Today.save(self.s)
            self:refresh()
        end)
        y = y + h + px(22)
    end
    local by = self.H - px(110)
    self:bigButton("Start · " .. self.s.plan.mins .. " minutes", nil, by + px(40), function()
        self.s.started = true
        Today.save(self.s)
        local first = self.steps[1] and self.steps[1].id or "reading"
        if first == "reading" then return self:startReading() end
        self:go(first)
    end)
end

-- ---------- today's puzzle (T_AM_Puzzle) ----------

local function dayTs(d)
    local y, m, dd = tostring(d):match("(%d+)%-(%d+)%-(%d+)")
    if not y then return os.time() end
    return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })
end

local function dayLabel(date, today)
    local diff = math.floor((dayTs(today) - dayTs(date)) / 86400 + 0.5)
    if diff == 0 then return "Today" end
    if diff == 1 then return "Yesterday" end
    return os.date("%a", dayTs(date))
end

function Morning:puzzleStreak(hist)
    local days = {}
    for _, h in ipairs(hist) do days[h.date] = true end
    local n, t = 0, dayTs(self.s.date)
    if not days[os.date("%Y-%m-%d", t)] then t = t - 86400 end
    while days[os.date("%Y-%m-%d", t)] do n = n + 1; t = t - 86400 end
    return n
end

local THE = { sudoku = "a Sudoku", five = "the word puzzle", sprint = "a maths sprint", number = "Make the number", logic = "a logic grid" }

function Morning:why(kind, mins, hist)
    local last, week = nil, {}
    for i, h in ipairs(hist) do
        if h.kind == kind and not last then last = h.date end
        if i <= 7 then week[h.kind] = (week[h.kind] or 0) + 1 end
    end
    local text = "Why this one: it fits your " .. mins .. " minutes"
    if last then
        local gap = math.floor((dayTs(self.s.date) - dayTs(last)) / 86400 + 0.5)
        if gap <= 1 then text = text .. ", and it's been a favourite lately."
        else text = text .. ", and you haven't done " .. THE[kind] .. " in " .. gap .. " days." end
    else
        text = text .. ", and you haven't tried it yet."
    end
    for k, n in pairs(week) do
        if k ~= kind and n >= 2 then
            text = text .. " You've had " .. Puzzles.NAMES[k] .. " " .. (n == 2 and "twice" or (n .. " times")) .. " this week, so that one is resting."
            break
        end
    end
    return text
end

function Morning:drawPuzzlePick()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    local hist = Store.read("puzzles", { list = {} }).list or {}
    y = self:titleBlock("Puzzle", "Puzzle streak: " .. self:puzzleStreak(hist), "Today's puzzle", x, y, w)
    self:text("How much time do you have?", self.F.bodym, x, y)
    y = y + px(24)
    local choices = { 2, 5, 10, 15 }
    self.s.pz_mins = self.s.pz_mins or self.s.plan.puzzle
    local gap = px(8)
    local bw = math.floor((w - 3 * gap) / 4)
    for i, m in ipairs(choices) do
        self:button(m .. (m == 15 and "+ min" or " min"), x + (i - 1) * (bw + gap), y, bw, px(40), self.s.pz_mins == m, function()
            self.s.pz_mins, self.s.pz_skip = m, nil
            Today.save(self.s); self:refresh()
        end)
    end
    y = y + px(58)
    local kind = Puzzles.pick(self.s.pz_mins, hist, self.s.pz_skip)
    local name = Puzzles.NAMES[kind] .. (kind == "sudoku" and (" · " .. Puzzles.sudokuLevel(self.s.pz_mins)) or "")
    local top = y
    local ix, iw = x + px(16), w - px(32)
    local yy = top + px(16)
    local nf = Canvas.face("CormorantGaramond-Medium.ttf", 28)
    self:text(Puzzles.NAMES[kind], nf, ix, yy)
    yy = yy + self:lineHeight(nf) + px(4)
    local about = Puzzles.ABOUT[kind]
    self:text(about:sub(1, 1):upper() .. about:sub(2) .. " · about " .. self.s.pz_mins .. " min", self.F.body, ix, yy, self:fg(), iw)
    yy = yy + px(24)
    yy = yy + self:para(self:why(kind, self.s.pz_mins, hist), self.F.small, ix, yy, iw, self:grey(), 3) + px(14)
    self:legendBox("Picked for you", x, top, w, yy - top, px(2))
    y = yy + px(22)
    if #hist > 0 then
        self:text("Recently", self.F.bodym, x, y)
        y = y + px(24)
        for i = 1, math.min(5, #hist) do
            local h = hist[i]
            self:text(dayLabel(h.date, self.s.date), self.F.small, x, y + px(5), self:grey())
            self:text(Puzzles.NAMES[h.kind] or h.kind, self.F.small, x + px(90), y + px(5), self:fg())
            self:textRight(h.result or "", self.F.small, x + w, y + px(5), self:grey())
            self:rule(x, y + px(26), w, TRACK)
            y = y + px(28)
        end
    end
    local by = self.H - px(110)
    self:bigButton("Play " .. name, nil, by + px(6), function()
        local p = self.s.pz
        if not (p and p.date == self.s.date and p.kind == kind and p.mins == self.s.pz_mins) then
            self.s.pz = Games.new(kind, self.s.date, self.s.pz_mins)
        end
        self:go("play")
    end)
    local ly = by + px(78)
    local l1, l2 = "Skip this one", "Pick another"
    local w1, w2 = self:width(l1, self.F.body), self:width(l2, self.F.body)
    local sx = math.floor((self.W - (w1 + w2 + px(40))) / 2)
    self:link(l1, ly, function() self:advance("skipped") end, sx, w1)
    self:link(l2, ly, function() self.s.pz_skip = kind; Today.save(self.s); self:refresh() end, sx + w1 + px(40), w2)
end

function Morning:drawPlay()
    local x, w = px(24), self.W - px(48)
    local p = self.s.pz
    if not p then self.page = "puzzle"; return self:drawPuzzlePick() end
    local label = Puzzles.NAMES[p.kind] .. (p.level and (" · " .. p.level) or "")
    local y = self:stepHeader(x, px(22), w, label)
    local tf = Canvas.face("CormorantGaramond-Medium.ttf", 30)
    self:text(Puzzles.NAMES[p.kind], tf, x, y)
    self:textRight(Games.note(self, p), self.F.small, x + w, y + px(14), self:grey())
    y = y + self:lineHeight(tf) + px(10)
    Games.draw(self, p, x, y, w)
    if p.finished then
        self:footer("Next", function() self:advance("done") end)
    elseif p.kind ~= "sudoku" then
        self:link("Skip this one", self.H - px(40), function() self:advance("skipped") end)
    end
end

-- ---------- word of the day (T_AM_Word) ----------

-- a short note she typed (sentence, tell-it-back, if-then) goes to her journal once
function Morning:saveNote(key, prefix)
    if self.editing then self:stopEdit() end
    local t = self.s.notes[key]
    if not t or t == "" then return end
    self.s.sent_notes = self.s.sent_notes or {}
    if self.s.sent_notes[key] == t then return end
    Today.queue("journal", { text = (prefix or "") .. t })
    self.s.sent_notes[key] = t
    Today.save(self.s)
end

function Morning:drawWordOfDay()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    local wd = self.bundle.word_of_the_day or {}
    local word = wd.word or ""
    y = self:titleBlock("Word of the day", nil, word:sub(1, 1):upper() .. word:sub(2), x, y, w,
        Canvas.face("CormorantGaramond-Medium.ttf", 40))
    local meta = wd.part_of_speech or ""
    if wd.pronunciation and wd.pronunciation ~= "" then meta = meta .. " · " .. wd.pronunciation end
    if meta ~= "" then self:text(meta, self.F.ital, x, y, self:fg()); y = y + px(24) end
    y = y + self:para(wd.definition or "", Canvas.face("DMSans-Regular.ttf", 16, "ffont"), x, y, w) + px(8)
    if wd.example and wd.example ~= "" then
        y = y + self:para("\u{201C}" .. wd.example .. "\u{201D}", self.F.body, x, y, w, self:grey()) + px(8)
    end
    y = y + px(20)
    local top = y
    self:field("word_sentence", x + px(12), y + px(16), w - px(24), px(70), self.s.notes.word_sentence,
        "Write a sentence with " .. word, function(t) self.s.notes.word_sentence = t; Today.save(self.s) end)
    self:legendBox("Use it in a sentence (optional)", x, top, w, px(102))
    self:footer("Next", function()
        self:saveNote("word_sentence", word ~= "" and ("Word of the day (" .. word .. "): ") or "")
        self:advance("done")
    end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- one good thing (E_AM_Good) ----------

-- the whole story in the reader (Bookerly, the clock and time left), with
-- "‹ The Morning Edition" at the top to come back to this step
local function esc(t)
    return (tostring(t or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function Morning:readStory(g)
    local DataStorage = require("datastorage")
    local lfs = require("libs/libkoreader-lfs")
    local dir = DataStorage:getSettingsDir() .. "/lifeops/edition"
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local file = dir .. "/" .. (self.bundle.date or "today") .. "-good-thing.html"
    local body = g.body_html
    if type(body) ~= "string" or body == "" then
        local paras = {}
        for para in ((g.body_text or g.summary or ""):gsub("\r", "") .. "\n\n"):gmatch("(.-)\n%s*\n") do
            if para:match("%S") then paras[#paras + 1] = "<p>" .. esc(para) .. "</p>" end
        end
        body = table.concat(paras, "\n")
    end
    local words = 0
    for _ in (g.body_text or ""):gmatch("%S+") do words = words + 1 end
    local mins = math.max(1, math.floor(words / 220 + 0.5))
    local html = table.concat({
        '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><meta charset="utf-8"/>',
        "<title>One good thing · ", esc(g.headline), "</title>",
        "<style>",
        ".kick{font-size:0.65em;letter-spacing:0.12em;text-transform:uppercase;font-weight:bold;margin:0 0 0.4em 0}",
        "h1{font-size:1.6em;line-height:1.15;margin:0 0 0.3em 0;text-align:left;page-break-before:auto !important;page-break-after:avoid !important}",
        "h1,h2,h3,p,blockquote{page-break-before:auto !important}",
        ".stand{font-style:italic;margin:0 0 0.6em 0}",
        ".meta{font-size:0.7em;border-top:1px solid #999;border-bottom:1px solid #999;padding:0.3em 0;margin:0 0 1.2em 0}",
        "img{max-width:100%}",
        ".credit{font-size:0.7em;margin-top:2em;border-top:1px solid #999;padding-top:0.4em}",
        "</style></head><body>",
        '<p class="kick">One good thing</p>',
        "<h1>", esc(g.headline), "</h1>",
        (g.summary and g.summary ~= "") and ('<p class="stand">' .. esc(g.summary) .. "</p>") or "",
        '<p class="meta">', esc(g.source or ""), " · ", mins, " min read</p>",
        body,
        g.url and ('<p class="credit">Read the original: ' .. esc(g.url) .. "</p>") or "",
        "</body></html>",
    })
    local f = io.open(file, "w")
    if not f then return end
    f:write(html)
    f:close()
    -- closing the story comes back to this step of the morning
    Store.write("edition-return", { part = "morning", page = self.page, file = file })
    if self.editing then self:stopEdit() end
    self:leavePage()
    Today.save(self.s)
    self:close()
    for _, wgt in ipairs(UIManager._window_stack or {}) do
        if wgt.widget and wgt.widget.name == "lifeops_home" then wgt.widget:close() end
    end
    local ReaderUI = require("apps/reader/readerui")
    local rui = ReaderUI.instance
    if rui and rui.document then rui:switchDocument(file) else ReaderUI:showReader(file) end
end

function Morning:drawGoodThing()
    local x, w = px(24), self.W - px(48)
    -- "Something wondrous": On this day and a surprising fact (or one plain text), never cut off
    local items = {}
    local wv = self.bundle.wonder
    local function add(label, t, credit)
        if type(t) == "table" then credit = t.source or t.credit or credit; label = t.year and (label .. " · " .. tostring(t.year)) or label; t = t.text or t.body end
        if type(t) == "string" and t ~= "" then items[#items + 1] = { label = label, text = t, credit = credit } end
    end
    if type(wv) == "table" and (wv.on_this_day or wv.fact) then
        add("On this day", wv.on_this_day)
        add("A surprising fact", wv.fact)
    elseif type(wv) == "table" then
        add("Something wondrous", wv)
    else
        add("Something wondrous", wv, self.bundle.wonder_credit)
    end
    local y = self:stepHeader(x, px(22), w, #items > 0 and "Wonder + one good thing" or nil)
    local g = self.bundle.good_thing or {}
    for _, it in ipairs(items) do
        self:kicker(it.label, x, y)
        y = y + px(18)
        y = y + self:para(it.text, self.F.body, x, y, w, nil, 9) + px(4)
        if type(it.credit) == "string" and it.credit ~= "" then
            self:text("— " .. it.credit, self.F.small, x, y, self:grey(), w)
            y = y + px(18)
        end
        y = y + px(8)
    end
    if #items > 0 then
        self:rule(x, y, w)
        y = y + px(16)
    end
    self:kicker("One good thing", x, y)
    y = y + px(18)
    y = y + self:para(g.headline or "", Canvas.face("CormorantGaramond-SemiBold.ttf", 30), x, y, w, nil, 3) + px(6)
    if g.summary and g.summary ~= "" then
        y = y + self:para(g.summary, self.F.ital, x, y, w, self:grey(), 2) + px(8)
    end
    self:rule(x, y, w, self:line())
    y = y + px(8)
    local body = g.body_text or ""
    local words = 0
    for _ in body:gmatch("%S+") do words = words + 1 end
    local mins = math.max(1, math.floor(words / 220 + 0.5))
    self:text("Source: " .. (g.source or "") .. " · " .. mins .. " min", self.F.small, x, y, self:grey(), w)
    y = y + px(20)
    self:rule(x, y, w, self:line())
    y = y + px(14)
    -- the story, in the sans so numbers read cleanly, with a bar down the side
    local bf = Canvas.face("DMSans-Regular.ttf", 13, "ffont")
    local box_h = px(102)
    local room = self.H - px(130) - box_h - px(40) - y
    local lines = math.max(2, math.floor(room / (self:lineHeight(bf) * 1.15)) - 2)
    if body ~= "" then
        local h = self:para((body:gsub("\n%s*\n+", "\n")), bf, x + px(16), y, w - px(16), nil, lines)
        self.bb:paintRect(x, y + px(2), px(3), h - px(4), self:fg())
        y = y + h + px(6)
        self:link("Read the whole story", y, function() self:readStory(g) end, x + px(16), self:width("Read the whole story", self.F.body))
        y = y + px(30)
    end
    local top = y + px(8)
    self:field("tell_back", x + px(12), top + px(16), w - px(24), px(70), self.s.notes.tell_back,
        "In your own words…", function(t) self.s.notes.tell_back = t; Today.save(self.s) end)
    self:legendBox("Tell it back", x, top, w, box_h)
    self:footer("Next", function()
        self:saveNote("tell_back", "One good thing, in my words: ")
        self:advance("done")
    end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- your day (T_AM_Day) ----------

function Morning:drawDay()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    local d = self.bundle.your_day or {}
    local title = os.date("%A ", self.now) .. tonumber(os.date("%d", self.now)) .. os.date(" %B", self.now)
    y = self:titleBlock("Your day", "from Life Ops", title, x, y, w)
    local ix, iw = x + px(14), w - px(28)
    local function box(legend, draw_fn)
        local top = y + px(8)
        local yy = draw_fn(top + px(16))
        self:legendBox(legend, x, top, w, yy - top + px(10))
        y = yy + px(22)
    end
    local wx = Weather.today()
    if wx then
        box("Weather", function(yy)
            local line = wx.temp .. "° " .. (wx.sky or "") .. ", " .. (wx.outlook or ""):lower() .. "."
            if wx.sunrise then line = line .. " Sunrise " .. wx.sunrise .. (wx.sunset and (", sunset " .. wx.sunset) or "") .. "." end
            return yy + self:para(line, self.F.body, ix, yy, iw)
        end)
    end
    local events = type(d.events) == "table" and d.events or {}
    local tf = Canvas.face("DMSans-SemiBold.ttf", 13, "ffont")
    box("Calendar", function(yy)
        if #events == 0 then self:text("Nothing on the calendar.", self.F.body, ix, yy, self:grey()); return yy + px(22) end
        for i = 1, math.min(#events, 5) do
            local e = events[i]
            self:text(e.all_day and "All day" or ampm(e.start), tf, ix, yy)
            self:text(e.title or "", self.F.body, ix + px(84), yy, self:fg(), iw - px(84))
            yy = yy + px(24)
        end
        if #events > 5 then self:text("+" .. (#events - 5) .. " more", self.F.small, ix, yy, self:grey()); yy = yy + px(20) end
        return yy
    end)
    local tasks = type(d.top_tasks) == "table" and d.top_tasks or {}
    if #tasks > 0 then
        box("Top " .. math.min(3, #tasks), function(yy)
            for i = 1, math.min(3, #tasks) do
                self:box(ix, yy + px(1), px(16), px(16), self:fg(), 3)
                self:text(tasks[i].title or "", self.F.body, ix + px(26), yy, self:fg(), iw - px(26))
                yy = yy + px(24)
            end
            return yy
        end)
        box("If-then for task 1", function(yy)
            self:field("ifthen", ix, yy, iw, px(56), self.s.notes.ifthen, "When I …, I'll …",
                function(t) self.s.notes.ifthen = t; Today.save(self.s) end)
            return yy + px(56)
        end)
    end
    local heads = d.heads_up
    if type(heads) == "table" and #heads > 0 then
        local items = {}
        for _, h in ipairs(heads) do table.insert(items, type(h) == "table" and (h.title or h.text or "") or tostring(h)) end
        box("Heads up", function(yy) return yy + self:para(table.concat(items, " · "), self.F.body, ix, yy, iw, nil, 2) end)
    end
    self:footer("Next: gratitude", function()
        self:saveNote("ifthen", "If-then for " .. ((tasks[1] and tasks[1].title) or "my top task") .. ": ")
        self:advance("done")
    end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- gratitude and affirmations (T_AM_Grat, T_AM_Affirm) ----------

local function filled(lines)
    local out = {}
    for _, l in ipairs(lines or {}) do if l and l ~= "" then table.insert(out, l) end end
    return out
end

function Morning:lineList(kind, x, y, w, last)
    local lines = self.s.lines[kind] or {}
    self.s.lines[kind] = lines
    local count = math.min(8, math.max(3, self.s.lines[kind .. "_n"] or 3, #lines))
    local commits = {}
    for i = 1, count do
        commits[i] = function(t, go_next)
            lines[i] = t
            Today.save(self.s)
            if go_next and i < count then
                UIManager:nextTick(function() self:startEdit(kind .. (i + 1), lines[i + 1], commits[i + 1]) end)
            end
        end
    end
    -- every line the same height (taller only when the words need it), numbers level with the first line
    local base = px(46)
    local lh = math.floor(self:lineHeight(self.F.body) * 1.15)
    local inner = w - px(26) - px(28)
    for i = 1, count do
        local t = type(lines[i]) == "string" and lines[i] or ""
        local n = math.min(3, math.max(1, math.ceil(self:width(t, self.F.body) / math.max(1, inner))))
        local h = math.max(base, px(20) + n * lh)
        self:text(tostring(i), self.F.num, x, y + math.floor((base - self:lineHeight(self.F.num)) / 2), self:fg())
        self:field(kind .. i, x + px(26), y, w - px(26), h, lines[i], nil, commits[i])
        y = y + h + px(10)
    end
    y = y + px(4)
    self:button("+ Add another", x, y, px(140), px(36), nil, function()
        if self.editing then self:stopEdit() end
        self.s.lines[kind .. "_n"] = count + 1
        Today.save(self.s)
        self:refresh()
    end, self.F.small, 18)
    if type(last) == "table" and #last > 0 then
        self:button("Use yesterday's", x + w - px(150), y, px(150), px(36), nil, function()
            if self.editing then self:stopEdit() end
            self.s.lines[kind] = { unpack(last) }
            self.s.lines[kind .. "_n"] = #last
            Today.save(self.s)
            self:refresh()
        end, self.F.small, 18)
    end
    y = y + px(36) + px(16)
    self:rule(x, y, w, self:line())
    return y
end

function Morning:saveLines(kind)
    if self.editing then self:stopEdit() end
    local lines = filled(self.s.lines[kind])
    if #lines == 0 then return self:advance("skipped") end
    self.s.sent_lines = self.s.sent_lines or {}
    local key = table.concat(lines, "\n")
    if self.s.sent_lines[kind] ~= key then -- don't send the same lines twice if she comes back
        Today.queue(kind, { lines = lines })
        self.s.sent_lines[kind] = key
        Store.write("last-" .. kind, { lines = lines })
    end
    self:advance("done")
end

function Morning:yesterday(kind)
    local last = kind == "affirmations" and self.bundle.affirmations_last_used or self.bundle.gratitude_last_used
    if type(last) ~= "table" or #last == 0 then last = Store.read("last-" .. kind, {}).lines end
    return last
end

function Morning:drawGratitude()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    y = self:titleBlock("Gratitude", "saves to Life Ops", "Three things you're grateful for", x, y, w)
    self:lineList("gratitude", x, y + px(4), w, self:yesterday("gratitude"))
    self:footer("Next: affirmations", function() self:saveLines("gratitude") end, "Skip this one", function() self:advance("skipped") end)
end

function Morning:drawAffirmations()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    y = self:titleBlock("Affirmations", "saves to Life Ops", "Say it like it's true", x, y, w)
    self:lineList("affirmations", x, y + px(4), w, self:yesterday("affirmations"))
    self:footer("Next: reading", function() self:saveLines("affirmations") end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- reading: straight into the book with the timer (T_AM_Read) ----------

-- ---------- which book (T_AM_Read): her current reads, or any book ----------

function Morning:drawReadPick()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w, "Reading")
    local tf = Canvas.face("CormorantGaramond-Medium.ttf", 34)
    self:text("What are you reading?", tf, x, y)
    y = y + self:lineHeight(tf) + px(4)
    self:text(self.s.plan.read .. " minutes, then your morning is done.", self.F.small, x, y, self:grey())
    y = y + px(34)
    local books = Lock.currentBooks()
    local Library = require("lifeops/library")
    local RenderImage = require("ui/renderimage")
    local n = math.min(3, #books)
    if n == 0 then
        self:text("Nothing on the go yet. Pick any book below.", self.F.ital, x, y, self:grey())
        y = y + px(40)
    else
        local gap = px(18)
        local cw = math.floor((w - gap * 2) / 3)
        local ch = math.floor(cw * 1.5)
        for i = 1, n do
            local b = books[i]
            local cx = x + (i - 1) * (cw + gap)
            local img = Library.cover(b.file)
            if img then
                local sc = math.min(cw / img:getWidth(), ch / img:getHeight())
                local sw, sh = math.max(1, math.floor(img:getWidth() * sc)), math.max(1, math.floor(img:getHeight() * sc))
                local scaled = RenderImage:scaleBlitBuffer(img, sw, sh, true)
                if G_reader_settings:isTrue("night_mode") then scaled:invertRect(0, 0, sw, sh) end
                self.bb:blitFrom(scaled, cx, y + ch - sh, 0, 0, sw, sh)
                self.bb:paintBorder(cx, y + ch - sh, sw, sh, math.max(1, px(0.5)), self:fg())
                scaled:free()
            else
                self.bb:paintRect(cx, y, cw, ch, Canvas.TRACK)
            end
            local ty = y + ch + px(10)
            self:para(b.title or "", self.F.serif, cx, ty, cw, self:fg(), 2)
            ty = ty + px(46)
            local pct = b.pct and (math.floor(b.pct * 100 + 0.5) .. "%") or ""
            self:text(((b.author or "") ~= "" and (b.author .. "  ") or "") .. pct, self.F.small, cx, ty, self:grey(), cw)
            local file = b.file
            self:hit(cx, y, cw, ch + px(80), function() self:startReading(file) end)
        end
        y = y + ch + px(110)
    end
    self:rule(x, y, w, Canvas.TRACK)
    y = y + px(14)
    self:text("Choose another book", self.F.body, x, y, self:fg())
    self:textRight("›", self.F.body, x + w, y, self:grey())
    self:hit(x, y - px(10), w, px(44), function() self.list_page = 1; self:go("readlist") end)
    self:footer(n > 0 and ("Read " .. (books[1].title or "my book")) or "Skip reading", function()
        if n > 0 then self:startReading(books[1].file) else self:finishWithoutReading() end
    end, n > 0 and "Skip reading today" or nil, function() self:finishWithoutReading() end)
end

function Morning:drawReadList()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w, "Reading")
    local tf = Canvas.face("CormorantGaramond-Medium.ttf", 30)
    self:text("Choose a book", tf, x, y)
    y = y + self:lineHeight(tf) + px(10)
    local all = require("lifeops/library").load() or {}
    local rank = { reading = 1, new = 2, abandoned = 3, complete = 4 }
    local list = {}
    for _, b in ipairs(all) do if b.file then table.insert(list, b) end end
    table.sort(list, function(a, b)
        local ra, rb = rank[a.status] or 2, rank[b.status] or 2
        if ra ~= rb then return ra < rb end
        return (a.title or "") < (b.title or "")
    end)
    local per = 10
    local pages = math.max(1, math.ceil(#list / per))
    self.list_page = math.max(1, math.min(self.list_page or 1, pages))
    local rh = px(52)
    for i = (self.list_page - 1) * per + 1, math.min(#list, self.list_page * per) do
        local b = list[i]
        self:text(b.title or "", self.F.serif, x, y + px(4), self:fg(), w - px(90))
        local tag = b.status == "reading" and (b.pct and (math.floor(b.pct * 100 + 0.5) .. "%") or "reading")
            or (b.status == "complete" and "read" or "")
        self:text(b.author or "", self.F.small, x, y + px(28), self:grey(), w - px(90))
        self:textRight(tag, self.F.small, x + w, y + px(10), self:grey())
        self:rule(x, y + rh - px(1), w, Canvas.TRACK)
        local file = b.file
        self:hit(x, y, w, rh, function() self:startReading(file) end)
        y = y + rh
    end
    local py = self.H - px(150)
    if pages > 1 then
        local label = "Page " .. self.list_page .. " of " .. pages
        self:textCenter(label, self.F.small, x, w, py, self:grey())
        if self.list_page > 1 then
            self:text("‹ Back", self.F.body, x, py - px(4), self:fg())
            self:hit(x, py - px(20), px(140), px(50), function() self.list_page = self.list_page - 1; self:refresh() end)
        end
        if self.list_page < pages then
            self:textRight("More ›", self.F.body, x + w, py - px(4), self:fg())
            self:hit(x + w - px(140), py - px(20), px(140), px(50), function() self.list_page = self.list_page + 1; self:refresh() end)
        end
    end
    self:footer("Back to my current books", function() self:go("readpick") end)
end

-- no reading today: the morning ends here
function Morning:finishWithoutReading()
    if self.editing then self:stopEdit() end
    self.s.steps.reading = "skipped"
    self.s.closed = true
    self.s.page = "front"
    Today.save(self.s)
    Today.finish(self.s)
    self.page = "front"
    self:refresh(true)
end

function Morning:startReading(file)
    if self.editing then self:stopEdit() end
    -- which book? ask first
    if not file then return self:go("readpick") end
    local mins = self.s.plan.read
    self.s.started = true
    self.s.closed = true
    self.s.page = "front"
    self.s.last_at = os.time()
    Today.save(self.s)
    local b = { file = file }
    self:close()
    local ReaderUI = require("apps/reader/readerui")
    local rui = ReaderUI.instance
    Timer.start(mins, "morning")
    if b and b.file then
        if rui and rui.document then
            if rui.document.file ~= b.file then rui:switchDocument(b.file) end
        else
            for _, wgt in ipairs(UIManager._window_stack or {}) do
                if wgt.widget and wgt.widget.name == "lifeops_home" then wgt.widget:close() end
            end
            ReaderUI:showReader(b.file)
        end
    elseif self.on_leave then
        self.on_leave()
    end
end

-- ---------- which page ----------

function Morning:draw()
    local p = self.page
    if p == "checkins" then return self:drawCheckins() end
    if p == "time" then return self:drawTime() end
    if p == "puzzle" then return self:drawPuzzlePick() end
    if p == "play" then return self:drawPlay() end
    if p == "word" then return self:drawWordOfDay() end
    if p == "good_thing" then return self:drawGoodThing() end
    if p == "day" then return self:drawDay() end
    if p == "gratitude" then return self:drawGratitude() end
    if p == "affirmations" then return self:drawAffirmations() end
    if p == "habits" then return self:drawHabitsPage() end
    if p == "readpick" then return self:drawReadPick() end
    if p == "readlist" then return self:drawReadList() end
    return self:drawFront()
end

-- going to sleep mid-morning: keep anything half-answered
function Morning:onSuspend()
    if self.editing then self:stopEdit() end
    self:leavePage()
    Today.save(self.s)
end

function Morning:onResume()
    self.now = os.time()
    self:enterPage()
end

return Morning
