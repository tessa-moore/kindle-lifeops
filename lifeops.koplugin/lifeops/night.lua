--[[
The Night Edition (9 PM – 5 AM), dark. Follows the final boards:
  E_PM_Today     evening check-in, today at a glance, what's on tonight
  T_PM_Top3      brain dump: anything on your mind, each line becomes a Life Ops to-do
  T_PM_Journal   today in one line + quick thoughts (with prompts)
  (gratitude, only if the morning skipped it)
  RF_Night       reading, lights low, with the timer
]]
local UIManager = require("ui/uimanager")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local LocalStats = require("lifeops/localstats")
local Store = require("lifeops/store")
local Today = require("lifeops/today")
local Morning = require("lifeops/morning")

local px = Canvas.px

local Night = Morning:extend{
    name = "lifeops_night",
}

local PROMPTS = { "What made you smile?", "What drained you?", "One thing to remember" }

function Night.readMinutes() return G_reader_settings:readSetting("lifeops_night_read") or 15 end

function Night:setup()
    self.now = os.time()
    -- if KOReader's night mode is on, the screen is already inverted: draw it light and let it flip
    self.dark = not G_reader_settings:isTrue("night_mode")
    self.bundle = Today.bundleFor("night", self.now)
    self.s = Today.state(self.now, "night")
    local s = self.s
    s.pending = s.pending or {}
    s.notes = s.notes or {}
    s.plan = { read = Night.readMinutes() }
    self:buildSteps()
    self.page = s.page or "front"
end

function Night:buildSteps()
    local morning = Store.read("morning", {})
    local grat_done = morning.date == self.s.date and morning.steps and morning.steps.gratitude == "done"
    self.steps = {}
    if type(self.bundle.habits) == "table" and #self.bundle.habits > 0 then
        table.insert(self.steps, { id = "habits", title = "Habits", mins = 1 })
    end
    for _, st in ipairs({
        { id = "brain_dump", title = "Brain dump", mins = 2 },
        { id = "journal", title = "Your day in words", mins = 3 },
    }) do table.insert(self.steps, st) end
    if not grat_done or self.s.steps.gratitude then
        table.insert(self.steps, { id = "gratitude", title = "Gratitude", mins = 1 })
    end
    table.insert(self.steps, { id = "reading", title = "Reading", mins = Night.readMinutes() })
end

function Night:reload()
    self.bundle = Today.bundleFor("night", os.time())
    self:buildSteps()
    if self.shown then self:refresh(true) end
end

function Night:nextAfter(id)
    local order = { "habits", "brain_dump", "journal", "gratitude" }
    local seen = false
    for _, o in ipairs(order) do
        if seen and self:stepIndex(o) then return o end
        if o == id then seen = true end
    end
    return "reading"
end

function Night:onPageSwipe(dir)
    if self.editing or dir ~= "east" then return end
    local order = { "front", "habits", "brain_dump", "journal", "gratitude" }
    for i = #order, 2, -1 do
        if order[i] == self.page then
            for j = i - 1, 1, -1 do
                if order[j] == "front" or self:stepIndex(order[j]) then return self:go(order[j]) end
            end
        end
    end
end

-- ---------- front (E_PM_Today) ----------

function Night:drawFront()
    local x, w = px(24), self.W - px(48)
    local y = self:masthead(x, px(22), w, "The Night Edition", Core.clock(os.time()))
    y = y + px(12)
    self:text("Good evening, Tessa. Time to slow down.", self.F.ital, x, y, self:grey(), w)
    y = y + px(26)
    local due = Today.checkins(self.bundle, self.s)
    self.front_checkins = { due[1], due[2] }
    if due[1] then
        local top = y
        local ix, iw = x + px(14), w - px(28)
        local yy = top + px(12)
        self:kicker("Evening check-in", ix, yy)
        yy = yy + px(20)
        for i = 1, math.min(2, #due) do yy = yy + self:checkin(due[i], ix, yy, iw) + px(14) end
        local dw = self:width("Dismiss", self.F.small)
        self:text("Dismiss", self.F.small, ix + iw - dw, yy - px(4))
        self:rule(ix + iw - dw, yy - px(4) + self:lineHeight(self.F.small), dw)
        self:hit(ix + iw - dw - px(20), yy - px(14), dw + px(40), px(34), function()
            Today.dismiss(self.s, { due[1], due[2] }); Today.save(self.s); self:refresh(true)
        end)
        yy = yy + px(16)
        self:box(x, top, w, yy - top)
        y = yy + px(16)
    end
    -- today at a glance
    local sum = LocalStats.summary()
    local streak = LocalStats.streak(LocalStats.perDay(400))
    local morning = Store.read("morning", {})
    local done = 0
    if morning.date == self.s.date then for _, how in pairs(morning.steps or {}) do if how == "done" then done = done + 1 end end end
    local todos = type(self.bundle.todos) == "table" and self.bundle.todos or nil
    local cols = {
        { "Read today", sum.min_today .. " min", sum.pages_today .. " pages" },
        todos and { "To-dos", (todos.done or 0) .. " done", (todos.carried or 0) .. " carried over" }
            or { "Morning", done .. " of 7 steps", morning.date == self.s.date and (done >= 5 and "routine done" or "") or "not started" },
        { "Streak", streak .. (streak == 1 and " day" or " days"), "keep it going" },
    }
    local colw = math.floor((w - px(32)) / 3)
    for i, c in ipairs(cols) do
        local cx = x + (i - 1) * (colw + px(16))
        self:kicker(c[1], cx, y)
        self:text(c[2], self.F.num, cx, y + px(15), self:fg(), colw)
        self:text(c[3], self.F.small, cx, y + px(37), self:grey(), colw)
        if i > 1 then self.bb:paintRect(cx - px(8), y, math.max(1, px(0.5)), px(50), self:line()) end
    end
    y = y + px(62)
    self:rule(x, y, w, self:line())
    y = y + px(12)
    self:kicker("Tonight", x, y)
    y = y + px(20)
    local hl = type(self.bundle.habits) == "table" and self.bundle.habits or {}
    local hdone = 0
    for _, h in ipairs(hl) do
        local st = self:habitState(h)
        if (h.target and st.count >= tonumber(h.target)) or (not h.target and st.done) then hdone = hdone + 1 end
    end
    local labels = { habits = "Habits · " .. hdone .. " of " .. #hl .. " done", brain_dump = "Brain dump", journal = "Today in one line + quick thoughts",
        gratitude = "Gratitude, if you skipped it", reading = "Reading, lights low" }
    for _, st in ipairs(self.steps) do
        local how = self.s.steps[st.id]
        self:text(labels[st.id], self.F.body, x, y + px(6), how and self:grey() or self:fg())
        self:textRight(how == "done" and "✓ done" or (how == "skipped" and "skipped" or (st.mins .. " min")), self.F.small, x + w, y + px(8), self:grey())
        self:rule(x, y + px(27), w, self:line())
        local id = st.id
        self:hit(x, y, w, px(28), function()
            self:commitCheckins(self.front_checkins)
            if id == "reading" then self:startReading() else self:go(id) end
        end)
        y = y + px(28)
    end
    local by = self.H - px(110)
    self:bigButton("Wind down", (self:stepIndex("habits") and "Habits · " or "") .. "Brain dump · your day in words · reading", by, function()
        self:commitCheckins(self.front_checkins)
        self.s.started = true
        Today.save(self.s)
        for _, st in ipairs(self.steps) do
            if not self.s.steps[st.id] then
                if st.id == "reading" then return self:startReading() end
                return self:go(st.id)
            end
        end
        self:startReading()
    end)
    local rui = require("apps/reader/readerui").instance
    self:link((rui and rui.document) and "Back to my book" or "Go to my library", by + px(78), function() self:leave() end)
end

-- ---------- habits: review the day and tick off the rest ----------

function Night:drawHabits()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    y = self:titleBlock("Today's habits", "saves to Life Ops", "How did today go?", x, y, w)
    self:para("Tick off anything you did. Counted ones go up with each tap; tap − to take one off.", self.F.body, x, y, w, self:grey())
    y = y + px(36)
    local list = type(self.bundle.habits) == "table" and self.bundle.habits or {}
    local rh = px(52)
    for i = 1, math.min(#list, 10) do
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
        self:text(h.name or "", self.F.btn, x + bs + px(16), y + math.floor((rh - self:lineHeight(self.F.btn)) / 2), done and self:grey() or self:fg(), w - px(200))
        if h.target then
            local target = tonumber(h.target)
            local bw = px(44)
            local right = x + w
            self:button("+", right - bw, y + px(6), bw, rh - px(12), nil, function()
                self:setHabit(h, { count = st.count + 1, done = st.count + 1 >= target })
            end, self.F.btn)
            self:textCenter(st.count .. "/" .. target, self.F.num, right - bw - px(76), px(70), y + px(14))
            self:button("−", right - 2 * bw - px(80), y + px(6), bw, rh - px(12), nil, function()
                if st.count > 0 then self:setHabit(h, { count = st.count - 1, done = st.count - 1 >= target }) end
            end, self.F.btn)
        else
            self:hit(x, y, w, rh, function() self:setHabit(h, { done = not st.done, count = st.count }) end)
        end
        self:rule(x, y + rh - 1, w, self:line())
        y = y + rh
    end
    if #list > 10 then self:text("+" .. (#list - 10) .. " more in Life Ops", self.F.small, x, y + px(8), self:grey()) end
    self:footer("Next: brain dump", function() self:advance("done") end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- brain dump (T_PM_Top3) ----------

function Night:drawBrainDump()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    y = self:titleBlock("Before bed", "saves to Life Ops", "Brain dump", x, y, w)
    y = y + self:para("Empty your head before bed: anything you need to do, tomorrow or later. It all lands in your Life Ops to-dos, and you can sort it there.",
        self.F.body, x, y, w, self:grey()) + px(14)
    local items = self.s.lines.brain_dump or {}
    self.s.lines.brain_dump = items
    local count = math.min(10, math.max(4, self.s.lines.brain_dump_n or 4, #items))
    local commits = {}
    for i = 1, count do
        commits[i] = function(t, go_next)
            items[i] = t
            Today.save(self.s)
            if go_next and t ~= "" then
                if i == count then self.s.lines.brain_dump_n = count + 1; Today.save(self.s) end
                UIManager:nextTick(function() self:refresh(); self:startEdit("bd" .. (i + 1), items[i + 1], commits[i + 1]) end)
            end
        end
    end
    -- one more commit slot for the row added on the fly
    commits[count + 1] = function(t, go_next)
        items[count + 1] = t; Today.save(self.s)
    end
    local rh = px(40)
    for i = 1, count do
        self.bb:paintRect(x, y + px(16), px(6), px(6), self:fg())
        self:field("bd" .. i, x + px(16), y, w - px(16), rh, items[i], i == 1 and "Tap to add" or "", commits[i], { underline = true })
        y = y + rh + px(4)
    end
    y = y + px(8)
    local lw = self:width("+ Add another", self.F.bodym)
    self:text("+ Add another", self.F.bodym, x, y)
    self:rule(x, y + self:lineHeight(self.F.bodym), lw)
    self:hit(x - px(10), y - px(10), lw + px(20), px(40), function()
        if self.editing then self:stopEdit() end
        self.s.lines.brain_dump_n = count + 1; Today.save(self.s); self:refresh()
    end)
    self:footer("Next", function() self:saveBrainDump() end, "Skip this one", function() self:advance("skipped") end)
end

function Night:saveBrainDump()
    if self.editing then self:stopEdit() end
    local out = {}
    for _, l in ipairs(self.s.lines.brain_dump or {}) do if l and l ~= "" then table.insert(out, l) end end
    if #out == 0 then return self:advance("skipped") end
    -- only send lines that haven't been sent yet (she can come back and add more)
    self.s.sent_items = self.s.sent_items or {}
    local new = {}
    for _, l in ipairs(out) do if not self.s.sent_items[l] then table.insert(new, l); self.s.sent_items[l] = true end end
    if #new > 0 then Today.queue("brain_dump", { items = new }) end
    Today.save(self.s)
    self:advance("done")
end

-- ---------- your day in words (T_PM_Journal) ----------

function Night:drawJournal()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w, "Your day in words")
    y = self:titleBlock("The Night Edition · your day", nil, "Today, in your words", x, y, w,
        Canvas.face("CormorantGaramond-SemiBold.ttf", 32))
    self:kicker("Today in one line", x, y)
    y = y + px(18)
    self:field("day_line", x, y, w, px(56), self.s.notes.day_line, "Slow start, great class, finally sent the plan…",
        function(t) self.s.notes.day_line = t; Today.save(self.s) end)
    y = y + px(56) + px(18)
    self:kicker("Quick thoughts", x, y)
    y = y + px(18)
    self:field("thoughts", x, y, w, px(140), self.s.notes.thoughts,
        "Anything on your mind: what went well, what was hard, what you want to remember. A few lines is plenty.",
        function(t) self.s.notes.thoughts = t; Today.save(self.s) end, { multiline = true })
    y = y + px(140) + px(6)
    self:text("Optional · saves to your Life Ops journal", self.F.small, x, y, self:grey())
    y = y + px(24)
    local cx = x
    for _, p in ipairs(PROMPTS) do
        local pw = self:width(p, self.F.small) + px(24)
        self:button(p, cx, y, pw, px(30), nil, function()
            local cur = self.s.notes.thoughts or ""
            local start = (cur ~= "" and (cur .. "\n") or "") .. p .. " "
            self:startEdit("thoughts", start, function(t) self.s.notes.thoughts = t; Today.save(self.s) end, { multiline = true })
        end, self.F.small, 15)
        cx = cx + pw + px(8)
    end
    local nxt = self:nextAfter("journal") == "gratitude" and "Next: gratitude" or "Next: reading"
    self:footer(nxt, function()
        if self.editing then self:stopEdit() end
        local n = self.s.notes
        self.s.sent_notes = self.s.sent_notes or {}
        local any = false
        if n.day_line and n.day_line ~= "" and self.s.sent_notes.day_line ~= n.day_line then
            Today.queue("day_line", { text = n.day_line }); self.s.sent_notes.day_line = n.day_line; any = true
        end
        if n.thoughts and n.thoughts ~= "" and self.s.sent_notes.thoughts ~= n.thoughts then
            Today.queue("journal", { text = n.thoughts }); self.s.sent_notes.thoughts = n.thoughts; any = true
        end
        Today.save(self.s)
        self:advance((any or self.s.sent_notes.day_line) and "done" or "skipped")
    end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- gratitude (the morning page, if it was skipped) ----------

function Night:drawGratitude()
    local x, w = px(24), self.W - px(48)
    local y = self:stepHeader(x, px(22), w)
    y = self:titleBlock("Gratitude", "saves to Life Ops", "Three good things about today", x, y, w)
    self:lineList("gratitude", x, y + px(4), w, nil)
    self:footer("Next: reading", function() self:saveLines("gratitude") end, "Skip this one", function() self:advance("skipped") end)
end

-- ---------- reading, lights low ----------

function Night:startReading()
    self.s.plan = { read = Night.readMinutes() }
    Morning.startReading(self)
    -- the morning code tags the timer "morning"; this one is the night's
    require("lifeops/timer").set("tag", "night")
end

function Night:draw()
    local p = self.page
    if p == "habits" then return self:drawHabits() end
    if p == "brain_dump" then return self:drawBrainDump() end
    if p == "journal" then return self:drawJournal() end
    if p == "gratitude" then return self:drawGratitude() end
    return self:drawFront()
end

return Night
