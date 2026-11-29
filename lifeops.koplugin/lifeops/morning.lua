--[[
The Morning Edition: the page that greets Tessa when she wakes the Kindle
between 5 and 10 AM, then the morning stack, one page per step:

  front page (check-ins, today at a glance, "Inside this morning")
  → more check-ins (if there are more than two)
  → puzzle → word of the day → one good thing → your day
  → gratitude → affirmations → reading (starts the timer, opens the book)

Every step can be skipped. Swipe right to go back a step. Anything typed is
queued and sent to Life Ops at the next sync.
]]
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local LocalStats = require("lifeops/localstats")
local Lock = require("lifeops/lockscreen")
local Library = require("lifeops/library")
local Puzzles = require("lifeops/puzzles")
local Store = require("lifeops/store")
local Timer = require("lifeops/timer")
local Today = require("lifeops/today")

local px = Canvas.px
local BLACK, WHITE, GREY, LIGHT, TRACK = Canvas.BLACK, Canvas.WHITE, Canvas.GREY, Canvas.LIGHT, Canvas.TRACK

local Morning = Canvas:extend{
    name = "lifeops_morning",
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
    self.s.pending = self.s.pending or {}
    self.steps = Today.steps(self.bundle)
    self.page = self.s.page or "front"
    if self.page ~= "front" and self.page ~= "checkins" and not self:stepIndex(self.page) then self.page = "front" end
end

-- new bundle from a sync: redraw with it
function Morning:reload()
    self.bundle = Today.bundle(os.time())
    self.steps = Today.steps(self.bundle)
    self:refresh(true)
end

function Morning:stepIndex(id)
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
    self:leavePage()
    self.page = page
    self.s.page = page
    Today.save(self.s)
    self:enterPage()
    self:refresh(true)
end

function Morning:enterPage()
    if self.page == "puzzle" then self.puzzle_t0 = os.time() end
end

function Morning:leavePage()
    if self.page == "puzzle" and self.puzzle_t0 then
        self.s.puzzle_secs = (self.s.puzzle_secs or 0) + (os.time() - self.puzzle_t0)
        self.puzzle_t0 = nil
    end
end

-- the step after this page (skipping ones already done)
function Morning:nextPage(from_step)
    local start = from_step and (self:stepIndex(from_step) or 0) + 1 or 1
    for i = start, #self.steps do
        if not self.s.steps[self.steps[i].id] or self.steps[i].id == "reading" then return self.steps[i].id end
    end
    return "reading"
end

function Morning:advance(how)
    local id = self.page
    if how then Today.mark(self.s, id, how) end
    self:go(self:nextPage(id))
end

function Morning:onPageSwipe(dir)
    if dir == "east" then -- back one page
        local i = self:stepIndex(self.page)
        if i and i > 1 then self:go(self.steps[i - 1].id)
        elseif i == 1 or self.page == "checkins" then self:go("front") end
    elseif dir == "west" and self.page ~= "front" and self.page ~= "checkins" and self.page ~= "reading" then
        self:advance(self.s.steps[self.page] or "skipped")
    end
end

-- ---------- check-ins ----------

function Morning:commitCheckins(list)
    for _, c in ipairs(list) do
        local v = self.s.pending[c.id]
        if v ~= nil then Today.answer(self.s, c, v) end
        self.s.pending[c.id] = nil
    end
    Today.save(self.s)
end

function Morning:askText(title, value, cb, multiline)
    local d
    d = InputDialog:new{
        title = title,
        input = value or "",
        allow_newline = multiline or false,
        buttons = { {
            { text = "Cancel", id = "close", callback = function() UIManager:close(d) end },
            { text = "Save", is_enter_default = true, callback = function()
                local t = d:getInputText()
                UIManager:close(d)
                cb((t or ""):gsub("^%s+", ""):gsub("%s+$", ""))
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

-- one check-in question with its answer controls; returns the height used
function Morning:checkin(c, x, y, w)
    local pend = self.s.pending
    local t = c.type
    local y0 = y
    local opts = type(c.options) == "table" and c.options or {}
    if t == "yesno" and #opts == 0 then opts = { "Yes", "No" } end
    if t == "scale" and #opts == 0 then opts = { "1", "2", "3", "4", "5" } end

    if t == "counter" then
        local lh = self:lineHeight(self.F.q)
        local bw = px(50)
        local v = pend[c.id] or c.from or 0
        local cy = y
        self:para(c.question or "", self.F.q, x, cy + math.floor((bw - lh) / 2), w - 3 * bw)
        local right = x + w
        self:button("+", right - bw, cy, bw, bw, nil, function() pend[c.id] = v + 1; self:refresh() end, self.F.numbig)
        self:button("−", right - 3 * bw - px(10), cy, bw, bw, nil, function() pend[c.id] = math.max(0, v - 1); self:refresh() end, self.F.numbig)
        local mid = right - 2 * bw - px(5)
        self:textCenter(tostring(v), self.F.numbig, mid - px(10), bw + px(20), cy + px(4))
        if c.unit then self:textCenter(c.unit, self.F.small, mid - px(10), bw + px(20), cy + px(34), self:grey()) end
        return bw
    end

    local qh = self:para(c.question or "", self.F.q, x, y, w)
    y = y + qh + px(8)

    if t == "text" then
        local h = px(44)
        local v = pend[c.id]
        self:box(x, y, w, h, self:line(), 10)
        self:text(v and v ~= "" and v or "Tap to write", self.F.body, x + px(12), y + px(13), v and self:fg() or self:grey(), w - px(24))
        self:hit(x, y, w, h, function()
            self:askText(c.question, v, function(txt) pend[c.id] = txt ~= "" and txt or nil; self:refresh() end)
        end)
        return y + h - y0
    end

    local per = t == "scale" and math.min(#opts, 5) or 4
    if #opts <= 5 then per = math.max(#opts, 1) end
    local gap = px(8)
    local bh = px(38)
    local bw = math.floor((w - (per - 1) * gap) / per)
    for i, o in ipairs(opts) do
        local r, col = math.floor((i - 1) / per), (i - 1) % per
        local bx, by = x + col * (bw + gap), y + r * (bh + gap)
        local on
        if t == "multi" then
            local sel = type(pend[c.id]) == "table" and pend[c.id] or {}
            for _, v in ipairs(sel) do if v == o then on = true end end
            self:button((on and "✓ " or "") .. o, bx, by, bw, bh, on or false, function()
                local cur = type(pend[c.id]) == "table" and pend[c.id] or {}
                local out, found = {}, false
                for _, v in ipairs(cur) do if v == o then found = true else table.insert(out, v) end end
                if not found then table.insert(out, o) end
                pend[c.id] = out
                self:refresh()
            end)
        else
            on = pend[c.id] == o
            local num = tostring(o):match("^%d+$")
            self:button(tostring(o), bx, by, bw, bh, on or false, function()
                pend[c.id] = (pend[c.id] == o) and nil or o
                self:refresh()
            end, num and self.F.btn or nil)
        end
    end
    local rows = math.ceil(#opts / per)
    return y + rows * bh + (rows - 1) * gap - y0
end

-- ---------- front page ----------

function Morning:masthead(x, y, w, title)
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
    self:textRight(Core.clock(os.time()), self.F.kick, x + w, y + px(6), fg)
    y = y + px(22)
    self:doubleRule(x, y, w)
    return y + px(4)
end

function Morning:glance(x, y, w)
    local colw = math.floor((w - px(32)) / 3)
    local day = type(self.bundle.your_day) == "table" and self.bundle.your_day or nil
    local events = day and type(day.events) == "table" and day.events or {}
    local cols = {}
    if day then
        local first = events[1]
        table.insert(cols, { "Calendar", #events == 0 and "A clear day" or (#events .. (#events == 1 and " event" or " events")),
            first and ("First at " .. ampm(first.start)) or (day.office_day and "Office day" or (day.office_day == false and "Home day" or "")) })
    else
        table.insert(cols, { "Calendar", "Not synced", "Sync to see your day" })
    end
    local streak = LocalStats.streak(LocalStats.perDay(400))
    local b = Lock.currentBooks()[1]
    table.insert(cols, { "Reading", streak .. "-day streak",
        b and ((b.title or ""):sub(1, 22) .. " · " .. math.floor((b.pct or 0) * 100 + 0.5) .. "%") or "" })
    local goal = Store.read("stats", {}).goal
    table.insert(cols, { "Goal", goal and goal.target and (goal.finished .. " of " .. goal.target .. " books")
        or (goal and ((goal.finished or 0) .. " books") or "–"), os.date("%Y", self.now) })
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

    local due = Today.checkins(self.bundle, self.s)
    self.front_checkins = { due[1], due[2] }
    if due[1] then
        local bx, bw = x, w
        local top = y
        local ix, iw = bx + px(14), bw - px(28)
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
        self:box(bx, top, bw, yy - top, self:fg())
        y = yy + px(16)
    end

    y = self:glance(x, y, w) + px(8)
    self:rule(x, y, w, self:line())
    y = y + px(12)

    self:kicker("Inside this morning", x, y)
    y = y + px(20)
    local rh = px(27)
    for _, st in ipairs(self.steps) do
        local title = st.title
        if st.id == "puzzle" then title = "Puzzle: " .. self:puzzleKind() end
        local how = self.s.steps[st.id]
        self:text(title, self.F.body, x, y + px(5), how and self:grey() or self:fg())
        local right = how == "done" and "✓ done" or (how == "skipped" and "skipped" or (st.mins .. " min"))
        self:textRight(right, self.F.small, x + w, y + px(7), self:grey())
        self:rule(x, y + rh - px(1), w, TRACK)
        self:hit(x, y, w, rh, function() self:startFrom(st.id) end)
        y = y + rh
    end
    if not self.bundle.date then
        y = y + px(10)
        self:para("Word of the day, one good thing and your calendar arrive with the next sync.", self.F.ital, x, y, w, self:grey())
    end

    local by = self.H - px(110)
    local started = self.s.started
    local mins = self:minutesLeft()
    self:bigButton(started and "Carry on with my morning" or "Begin my morning",
        "About " .. mins .. " minutes · skip anything", by, function() self:startFrom(nil) end)
    local in_book = require("apps/reader/readerui").instance and require("apps/reader/readerui").instance.document
    self:link(in_book and "Back to my book" or "Go to my library", by + px(78), function() self:leave() end)
end

function Morning:puzzleKind()
    return ({ sudoku = "Sudoku", maths = "quick maths", word = "word scramble" })[Puzzles.kindFor(self.s.date)]
end

-- Begin: answer the front check-ins, then any more, then the first open step
function Morning:startFrom(step)
    self:commitCheckins(self.front_checkins or {})
    if not step and #Today.checkins(self.bundle, self.s) > 0 then return self:go("checkins") end
    self:go(step or self:nextPage(nil))
end

-- leave for the library (or the book): don't pop up again this morning
function Morning:leave()
    self:commitCheckins(self.front_checkins or {})
    self:commitCheckins(Today.checkins(self.bundle, self.s))
    self.s.closed = true
    self:leavePage()
    Today.save(self.s)
    self:close()
    if self.on_leave then self.on_leave() end
end

-- ---------- the step pages ----------

function Morning:stepHeader(x, y, w)
    local i = self:stepIndex(self.page) or 1
    local n = #self.steps
    local gap = px(4)
    local segw = (w - (n - 1) * gap) / n
    for k = 1, n do
        local sx = math.floor(x + (k - 1) * (segw + gap))
        local id = self.steps[k].id
        local filled = k <= i or self.s.steps[id] ~= nil
        self.bb:paintRect(sx, y, math.floor(segw), px(3), filled and self:fg() or self:line())
    end
    y = y + px(10)
    self:text("Step " .. i .. " of " .. n .. " · " .. self.steps[i].title, self.F.small, x, y, self:grey())
    local close = "Close"
    local cw = self:width(close, self.F.small)
    self:text(close, self.F.small, x + w - cw, y, self:fg())
    self:rule(x + w - cw, y + self:lineHeight(self.F.small), cw)
    self:hit(x + w - cw - px(20), y - px(12), cw + px(40), px(36), function() self:leave() end)
    local left = "≈ " .. self:minutesLeft(i) .. " min left   ·   "
    self:textRight(left, self.F.small, x + w - cw, y, self:grey())
    return y + px(28)
end

function Morning:footer(label, fn, skip_label, skip_fn)
    local by = self.H - px(110)
    self:bigButton(label, nil, by + px(6), fn)
    if skip_label then self:link(skip_label, by + px(78), skip_fn) end
end

-- puzzle --------------------------------------------------------------

function Morning:puzzleState()
    local p = self.s.pz
    if p and p.date == self.s.date then return p end
    local kind = Puzzles.kindFor(self.s.date)
    local seed = Puzzles.seedFor(self.s.date)
    p = { date = self.s.date, kind = kind }
    if kind == "sudoku" then
        local puz, sol = Puzzles.sudoku(seed, "medium")
        p.given, p.sol, p.grid = puz, sol, {}
        for i = 1, 81 do p.grid[i] = puz[i] end
    elseif kind == "maths" then
        p.qs, p.i, p.right, p.input = Puzzles.maths(seed), 1, 0, ""
    else
        local wd = Puzzles.word(seed)
        p.answer, p.tiles, p.used, p.typed = wd.answer, wd.tiles, {}, {}
    end
    self.s.pz = p
    Today.save(self.s)
    return p
end

function Morning:puzzleSolved(solved)
    local p = self.s.pz
    p.finished = true
    self:leavePage()
    self.puzzle_t0 = os.time()
    self.s.puzzle = { type = p.kind, difficulty = "medium", solved = solved, seconds = self.s.puzzle_secs or 0 }
    if p.kind == "maths" then self.s.puzzle.score = p.right .. "/" .. #p.qs end
    Today.save(self.s)
end

local function mmss(secs) return math.floor(secs / 60) .. ":" .. string.format("%02d", secs % 60) end

function Morning:drawSudoku(p, x, y, w)
    local size = px(414)
    local cell = math.floor(size / 9)
    size = cell * 9
    local gx = x + math.floor((w - size) / 2)
    local fg = self:fg()
    local bad = p.checked and Puzzles.conflicts(p.grid) or {}
    for i = 1, 81 do
        local r, c = math.floor((i - 1) / 9), (i - 1) % 9
        local cx, cy = gx + c * cell, y + r * cell
        if p.sel == i then self.bb:paintRect(cx, cy, cell, cell, LIGHT) end
        local v = p.grid[i]
        if v and v ~= 0 then
            local given = p.given[i] ~= 0
            local f = given and self.F.cellgiven or self.F.cell
            local lh = self:lineHeight(f)
            self:textCenter(tostring(v), f, cx, cell, cy + math.floor((cell - lh) / 2), given and fg or GREY)
            if bad[i] and not given then self.bb:paintRect(cx + px(12), cy + cell - px(8), cell - px(24), px(2), fg) end
        end
        if p.given[i] == 0 and not p.finished then
            self:hit(cx, cy, cell, cell, function() p.sel = i; self:refresh() end)
        end
    end
    for k = 0, 9 do
        local t = (k % 3 == 0) and px(2) or math.max(1, px(0.5))
        local col = (k % 3 == 0) and fg or self:line()
        self.bb:paintRect(gx + k * cell - math.floor(t / 2), y, t, size, col)
        self.bb:paintRect(gx, y + k * cell - math.floor(t / 2), size, t, col)
    end
    y = y + size + px(14)
    if p.finished then return y end
    -- number pad
    local gap = px(6)
    local bw = math.floor((w - 8 * gap) / 9)
    local bh = px(44)
    for n = 1, 9 do
        self:button(tostring(n), x + (n - 1) * (bw + gap), y, bw, bh, nil, function()
            if p.sel then
                p.grid[p.sel] = n
                p.checked = false
                Today.save(self.s)
                if Puzzles.solved(p.grid, p.sol) then self:puzzleSolved(true) end
                self:refresh()
            end
        end, self.F.cell)
    end
    y = y + bh + gap
    local hw = math.floor((w - 2 * gap) / 3)
    self:button("Erase", x, y, hw, px(38), false, function()
        if p.sel then p.grid[p.sel] = 0; Today.save(self.s); self:refresh() end
    end)
    self:button("Check", x + hw + gap, y, hw, px(38), false, function() p.checked = true; self:refresh() end)
    self:button("Show answer", x + 2 * (hw + gap), y, hw, px(38), false, function()
        for i = 1, 81 do p.grid[i] = p.sol[i] end
        self:puzzleSolved(false)
        self:refresh()
    end)
    return y + px(38)
end

function Morning:drawMaths(p, x, y, w)
    if p.i > #p.qs then
        self:text(p.right .. " of " .. #p.qs .. " right", self.F.numbig, x, y + px(20))
        self:text(p.right == #p.qs and "Perfect. Sharp morning brain." or "Nicely done.", self.F.ital, x, y + px(60), self:grey())
        return y + px(90)
    end
    local q = p.qs[p.i]
    self:text("Question " .. p.i .. " of " .. #p.qs, self.F.small, x, y, self:grey())
    local big = Canvas.face("DMSans-Medium.ttf", 40, "ffont")
    self:textCenter(q.text .. " =", big, x, w, y + px(30))
    local ay = y + px(96)
    self:box(x + math.floor(w / 2) - px(90), ay, px(180), px(56), self:fg(), 10)
    self:textCenter(p.input ~= "" and p.input or " ", big, x, w, ay + px(4))
    if p.last then self:textCenter(p.last, self.F.body, x, w, ay + px(66), self:grey()) end
    -- keypad
    local ky = ay + px(96)
    local gap = px(8)
    local bw = math.floor((w - 2 * gap) / 3)
    local bh = px(46)
    local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "Enter" }
    for k, key in ipairs(keys) do
        local r, c = math.floor((k - 1) / 3), (k - 1) % 3
        self:button(key, x + c * (bw + gap), ky + r * (bh + gap), bw, bh, key == "Enter" and true or nil, function()
            if key == "⌫" then p.input = p.input:sub(1, -2)
            elseif key == "Enter" then
                if p.input == "" then return end
                local ok = tonumber(p.input) == q.answer
                if ok then p.right = p.right + 1; p.last = "Right: " .. q.text .. " = " .. q.answer
                else p.last = "Not quite: " .. q.text .. " = " .. q.answer end
                p.i, p.input = p.i + 1, ""
                if p.i > #p.qs then self:puzzleSolved(true) end
            elseif #p.input < 6 then p.input = p.input .. key end
            Today.save(self.s)
            self:refresh()
        end, self.F.cell)
    end
    return ky + 4 * (bh + gap)
end

function Morning:drawWord(p, x, y, w)
    self:text("Unscramble today's word", self.F.h2, x, y)
    y = y + px(44)
    local n = #p.answer
    local gap = px(8)
    local tw = math.min(px(64), math.floor((w - (n - 1) * gap) / n))
    local tx = x + math.floor((w - (n * tw + (n - 1) * gap)) / 2)
    -- answer slots
    for i = 1, n do
        local sx = tx + (i - 1) * (tw + gap)
        self.bb:paintRect(sx, y + tw, tw, px(2), self:fg())
        local ch = p.typed[i] and p.tiles[p.typed[i]] or (p.finished and p.answer:sub(i, i)) or nil
        if ch then self:textCenter(ch, self.F.tile, sx, tw, y + math.floor(tw / 2) - px(8)) end
    end
    y = y + tw + px(30)
    -- tiles
    for i, ch in ipairs(p.tiles) do
        local sx = tx + (i - 1) * (tw + gap)
        local used = p.used[i]
        if not p.finished then
            local style = nil
            if used then style = false end
            self:button(used and "" or ch, sx, y, tw, tw, style, (not used) and function()
                table.insert(p.typed, i); p.used[i] = true
                if #p.typed == n then
                    local guess = ""
                    for _, k in ipairs(p.typed) do guess = guess .. p.tiles[k] end
                    if guess == p.answer then self:puzzleSolved(true); p.msg = "Solved!"
                    else p.msg = "Not quite. Tap ⌫ to change letters." end
                end
                Today.save(self.s); self:refresh()
            end or nil, self.F.tile)
        end
    end
    y = y + tw + px(20)
    if p.msg then self:textCenter(p.msg, self.F.body, x, w, y, self:grey()) end
    y = y + px(30)
    if not p.finished then
        local hw = math.floor((w - 2 * gap) / 3)
        self:button("⌫", x, y, hw, px(40), false, function()
            local k = table.remove(p.typed)
            if k then p.used[k] = nil end
            p.msg = nil
            self:refresh()
        end)
        self:button("Hint", x + hw + gap, y, hw, px(40), false, function()
            -- keep the right letters at the start, then add the next correct one
            local keep = 0
            for i, k in ipairs(p.typed) do if p.tiles[k] == p.answer:sub(i, i) then keep = i else break end end
            while #p.typed > keep do p.used[table.remove(p.typed)] = nil end
            local want = p.answer:sub(keep + 1, keep + 1)
            for i, ch in ipairs(p.tiles) do
                if ch == want and not p.used[i] then table.insert(p.typed, i); p.used[i] = true; break end
            end
            p.hints = (p.hints or 0) + 1
            p.msg = nil
            if #p.typed == n then self:puzzleSolved(true); p.msg = "Solved!" end
            Today.save(self.s); self:refresh()
        end)
        self:button("Show me", x + 2 * (hw + gap), y, hw, px(40), false, function()
            self:puzzleSolved(false); p.msg = "It was " .. p.answer:sub(1, 1) .. p.answer:sub(2):lower() .. "."
            self:refresh()
        end)
    end
    return y + px(40)
end

function Morning:drawPuzzle()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    local p = self:puzzleState()
    local label = ({ sudoku = "Today's puzzle · Sudoku", maths = "Today's puzzle · quick maths", word = "Today's puzzle · word scramble" })[p.kind]
    self:kicker(label, x, y)
    if p.finished and self.s.puzzle then
        local secs = self.s.puzzle.seconds or 0
        local note = self.s.puzzle.solved and ("Done in " .. mmss(secs)) or "Answer shown"
        self:textRight(note, self.F.small, x + w, y, self:grey())
    elseif p.kind == "sudoku" then
        self:textRight("Tap a square, then a number", self.F.small, x + w, y, self:grey())
    end
    y = y + px(26)
    if p.kind == "sudoku" then self:drawSudoku(p, x, y, w)
    elseif p.kind == "maths" then self:drawMaths(p, x, y, w)
    else self:drawWord(p, x, y, w) end
    self:footer("Next", function() self:advance(p.finished and "done" or "skipped") end,
        not p.finished and "Skip this one" or nil, function() self:advance("skipped") end)
end

-- word of the day -------------------------------------------------------

function Morning:drawWordOfDay()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(30)
    local wd = self.bundle.word_of_the_day or {}
    self:kicker("Word of the day", x, y)
    y = y + px(26)
    local wh = self:lineHeight(self.F.word)
    self:text(wd.word or "", self.F.word, x, y)
    y = y + wh + px(4)
    local meta = wd.part_of_speech or ""
    if wd.pronunciation then meta = meta .. (meta ~= "" and "  ·  " or "") .. wd.pronunciation end
    if meta ~= "" then self:text(meta, self.F.italbig, x, y, self:grey()); y = y + px(34) end
    self:rule(x, y, w, self:line())
    y = y + px(18)
    y = y + self:para(wd.definition or "", Canvas.face("CormorantGaramond-Regular.ttf", 22), x, y, w) + px(24)
    if wd.example and wd.example ~= "" then
        local h = self:para(wd.example, self.F.italbig, x + px(16), y, w - px(16), self:grey())
        self.bb:paintRect(x, y + px(2), px(3), h - px(4), self:fg())
    end
    self:footer("Next", function() self:advance("done") end)
end

-- one good thing ----------------------------------------------------------

function Morning:readStory(g)
    local TextViewer = require("ui/widget/textviewer")
    local body = (g.body_text or g.summary or ""):gsub("\r", "")
    local credit = "\n\n— " .. (g.source or "") .. (g.url and ("\n" .. g.url) or "")
    UIManager:show(TextViewer:new{ title = g.headline, text = body .. credit, justified = false })
end

function Morning:drawGoodThing()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(14)
    local g = self.bundle.good_thing or {}
    self:kicker("One good thing", x, y)
    y = y + px(22)
    y = y + self:para(g.headline or "", self.F.h1, x, y, w, nil, 4) + px(8)
    if g.summary and g.summary ~= "" then
        y = y + self:para(g.summary, self.F.ital, x, y, w, self:grey(), 3) + px(10)
    end
    self:rule(x, y, w, self:line())
    y = y + px(8)
    local body = g.body_text or ""
    local words = 0
    for _ in body:gmatch("%S+") do words = words + 1 end
    local mins = math.max(1, math.floor(words / 220 + 0.5))
    self:text("Source: " .. (g.source or "") .. " · " .. mins .. " min", self.F.small, x, y, self:grey(), w)
    y = y + px(26)
    local room = self.H - px(150) - y
    local bf = Canvas.face("DMSans-Regular.ttf", 14, "ffont") -- body copy in the sans, so numbers read cleanly
    local lh = self:lineHeight(bf) * 1.15
    local lines = math.max(2, math.floor(room / lh) - 2)
    if body ~= "" then
        y = y + self:para((body:gsub("\n%s*\n+", "\n")), bf, x, y, w, nil, lines) + px(10)
        self:link("Read the whole story", y, function() self:readStory(g) end, x, self:width("Read the whole story", self.F.body))
    end
    self:footer("Next", function() self:advance("done") end)
end

-- your day ------------------------------------------------------------------

function Morning:drawDay()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(14)
    local d = self.bundle.your_day or {}
    self:kicker("Your day", x, y)
    y = y + px(22)
    local title = d.office_day == true and "An office day" or (d.office_day == false and "A day at home" or "Today")
    self:text(title, self.F.h1, x, y)
    y = y + px(50)
    local events = type(d.events) == "table" and d.events or {}
    self:kicker("Calendar", x, y, self:grey())
    y = y + px(20)
    if #events == 0 then
        self:text("Nothing on the calendar.", self.F.ital, x, y, self:grey())
        y = y + px(30)
    end
    local tcol = px(150)
    for i = 1, math.min(#events, 7) do
        local e = events[i]
        local when = e.all_day and "All day" or (ampm(e.start) .. (e["end"] and (" – " .. ampm(e["end"])) or ""))
        self:text(when, self.F.small, x, y + px(9), self:grey(), tcol - px(8))
        local h = self:para(e.title or "", self.F.bodym, x + tcol, y + px(6), w - tcol, nil, 2)
        y = y + math.max(px(32), h + px(12))
        self:rule(x, y - px(1), w, TRACK)
    end
    if #events > 7 then self:text("+" .. (#events - 7) .. " more", self.F.small, x, y + px(6), self:grey()); y = y + px(26) end
    y = y + px(20)
    local tasks = type(d.top_tasks) == "table" and d.top_tasks or {}
    if #tasks > 0 then
        self:kicker("Top tasks", x, y, self:grey())
        y = y + px(22)
        for i = 1, math.min(#tasks, 5) do
            self:box(x, y + px(3), px(16), px(16), self:fg(), 3)
            local h = self:para(tasks[i].title or "", self.F.body, x + px(28), y, w - px(28), nil, 2)
            y = y + math.max(px(30), h + px(10))
        end
    end
    self:footer("Next", function() self:advance("done") end)
end

-- gratitude and affirmations --------------------------------------------------

function Morning:lineList(kind, x, y, w, count, prompt)
    local lines = self.s.lines[kind] or {}
    self.s.lines[kind] = lines
    local h = px(50)
    for i = 1, count do
        local v = lines[i]
        local ly = y + (i - 1) * (h + px(10))
        self:text(tostring(i), self.F.num, x, ly + px(14), self:grey())
        local bx = x + px(30)
        self:box(bx, ly, w - px(30), h, self:line(), 10)
        local has = v and v ~= ""
        self:text(has and v or "Tap to write", self.F.body, bx + px(14), ly + px(16), has and self:fg() or self:grey(), w - px(58))
        self:hit(bx, ly, w - px(30), h, function()
            self:askText(prompt .. " (" .. i .. ")", v, function(t)
                lines[i] = t
                Today.save(self.s)
                self:refresh()
                -- carry straight on to the next empty line
                if t ~= "" and i < count and (not lines[i + 1] or lines[i + 1] == "") then
                    UIManager:nextTick(function()
                        self:askText(prompt .. " (" .. (i + 1) .. ")", "", function(t2)
                            lines[i + 1] = t2; Today.save(self.s); self:refresh()
                        end)
                    end)
                end
            end)
        end)
    end
    return y + count * (h + px(10))
end

local function filled(lines)
    local out = {}
    for _, l in ipairs(lines or {}) do if l and l ~= "" then table.insert(out, l) end end
    return out
end

function Morning:saveLines(kind)
    local lines = filled(self.s.lines[kind])
    if #lines == 0 then return self:advance("skipped") end
    self.s.sent_lines = self.s.sent_lines or {}
    local key = table.concat(lines, "\n")
    if self.s.sent_lines[kind] ~= key then -- don't send the same lines twice if she comes back
        Today.queue(kind, { lines = lines })
        self.s.sent_lines[kind] = key
        if kind == "affirmations" then Store.write("affirmations", { lines = lines }) end
    end
    self:advance("done")
end

function Morning:drawGratitude()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(14)
    self:kicker("Gratitude", x, y)
    y = y + px(22)
    self:text("Three things you're grateful for", self.F.h1, x, y, nil, w)
    y = y + px(46)
    self:text("Small counts: the coffee, the light, a good text.", self.F.ital, x, y, self:grey(), w)
    y = y + px(36)
    self:lineList("gratitude", x, y, w, 3, "I'm grateful for")
    self:footer("Next", function() self:saveLines("gratitude") end, "Skip this one", function() self:advance("skipped") end)
end

function Morning:drawAffirmations()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(14)
    self:kicker("Affirmations", x, y)
    y = y + px(22)
    self:text("Say it like you mean it", self.F.h1, x, y, nil, w)
    y = y + px(46)
    self:text("Three or more, in your own words.", self.F.ital, x, y, self:grey(), w)
    y = y + px(36)
    local lines = self.s.lines.affirmations or {}
    local count = math.max(3, #lines + ((lines[#lines] and lines[#lines] ~= "") and 1 or 0))
    count = math.min(count, 6)
    y = self:lineList("affirmations", x, y, w, count, "Affirmation")
    local last = self.bundle.affirmations_last_used
    if type(last) ~= "table" or #last == 0 then last = Store.read("affirmations", {}).lines end
    if #filled(lines) == 0 and type(last) == "table" and #last > 0 then
        y = y + px(4)
        self:button("Use yesterday's", x + px(30), y, px(200), px(40), false, function()
            self.s.lines.affirmations = { unpack(last) }
            Today.save(self.s)
            self:refresh()
        end)
    end
    self:footer("Next", function() self:saveLines("affirmations") end, "Skip this one", function() self:advance("skipped") end)
end

-- reading -----------------------------------------------------------------

function Morning:drawReading()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w) + px(14)
    local mins = Today.readMinutes()
    self:kicker("Reading", x, y)
    y = y + px(22)
    self:text(mins .. " quiet minutes", Canvas.face("DMSans-Medium.ttf", 28, "ffont"), x, y, nil, w)
    y = y + px(50)
    self:text("Phone down. The timer sits at the bottom of the page.", self.F.ital, x, y, self:grey(), w)
    y = y + px(40)
    local b = Lock.currentBooks()[1]
    if b then
        local cw, ch = px(120), px(180)
        local cbb = b.file and Library.cover(b.file)
        if cbb then
            local RenderImage = require("ui/renderimage")
            local s = math.min(cw / cbb:getWidth(), ch / cbb:getHeight())
            local sw, sh = math.floor(cbb:getWidth() * s), math.floor(cbb:getHeight() * s)
            local sc = RenderImage:scaleBlitBuffer(cbb, sw, sh, true)
            self.bb:blitFrom(sc, x, y, 0, 0, sw, sh)
            self.bb:paintBorder(x, y, sw, sh, math.max(1, px(0.5)), BLACK)
            sc:free()
        else
            self.bb:paintRect(x, y, cw, ch, GREY)
        end
        local tx, tw = x + cw + px(18), w - cw - px(18)
        local th = self:para(b.title or "", self.F.h2, tx, y, tw, nil, 3)
        self:text(b.author or "", self.F.ital, tx, y + th + px(6), self:grey(), tw)
        local line = (b.chapter and (b.chapter .. " · ") or "") .. math.floor((b.pct or 0) * 100 + 0.5) .. "%"
        self:text(line, self.F.small, tx, y + th + px(32), self:grey(), tw)
        y = y + ch + px(30)
    else
        self:text("Pick any book from your library.", self.F.body, x, y)
        y = y + px(40)
    end
    -- how long
    self:kicker("How long", x, y, self:grey())
    y = y + px(20)
    local opts = { 5, 10, 15, 20, 30 }
    local gap = px(8)
    local bw = math.floor((w - 4 * gap) / 5)
    for i, m in ipairs(opts) do
        self:button(m .. " min", x + (i - 1) * (bw + gap), y, bw, px(38), m == mins, function()
            G_reader_settings:saveSetting("lifeops_read_minutes", m)
            self.steps = Today.steps(self.bundle)
            self:refresh()
        end)
    end
    local by = self.H - px(110)
    self:bigButton("Start reading", "The timer starts now", by - px(6), function() self:startReading(b) end)
    self:link("Skip this one", by + px(78), function()
        Today.mark(self.s, "reading", "skipped")
        self:finishMorning()
    end)
end

function Morning:finishMorning()
    Today.finish(self.s)
    self.s.closed = true
    Today.save(self.s)
    self:close()
    if self.on_leave then self.on_leave() end
end

function Morning:startReading(b)
    self.s.started = true
    self.s.closed = true
    self.s.last_at = os.time()
    Today.save(self.s)
    Timer.start(Today.readMinutes(), "morning")
    self:close()
    local ReaderUI = require("apps/reader/readerui")
    local rui = ReaderUI.instance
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

function Morning:drawCheckins()
    local x, w = px(24), self.W - px(48)
    local y = px(22)
    local due = Today.checkins(self.bundle, self.s)
    self:text("Morning check-in", self.F.small, x, y, self:grey())
    self:textRight(Core.clock(os.time()), self.F.small, x + w, y, self:grey())
    y = y + px(26)
    self:kicker("Check-in", x, y)
    y = y + px(18)
    self:text("How are you starting today?", self.F.h1, x, y, nil, w)
    y = y + px(54)
    local shown = {}
    for _, c in ipairs(due) do
        if y > self.H - px(230) then break end
        y = y + self:checkin(c, x, y, w) + px(14)
        self:rule(x, y, w, self:line())
        y = y + px(16)
        table.insert(shown, c)
    end
    local by = self.H - px(110)
    self:bigButton("Next", nil, by + px(6), function()
        self:commitCheckins(shown)
        if #Today.checkins(self.bundle, self.s) > 0 then self:refresh(true) else self:go(self:nextPage(nil)) end
    end)
    self:link("Dismiss for today", by + px(78), function()
        Today.dismiss(self.s, due)
        self.s.checkins_dismissed = true
        Today.save(self.s)
        self:go(self:nextPage(nil))
    end)
end

function Morning:draw()
    local p = self.page
    if p == "front" then return self:drawFront() end
    if p == "checkins" then return self:drawCheckins() end
    if p == "puzzle" then return self:drawPuzzle() end
    if p == "word" then return self:drawWordOfDay() end
    if p == "good_thing" then return self:drawGoodThing() end
    if p == "day" then return self:drawDay() end
    if p == "gratitude" then return self:drawGratitude() end
    if p == "affirmations" then return self:drawAffirmations() end
    if p == "reading" then return self:drawReading() end
    return self:drawFront()
end

-- going to sleep mid-morning: keep anything half-answered
function Morning:onSuspend()
    self:leavePage()
    Today.save(self.s)
end

function Morning:onResume()
    self.now = os.time()
    self:enterPage()
end

return Morning
