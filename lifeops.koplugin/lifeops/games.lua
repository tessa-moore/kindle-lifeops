--[[
The four morning puzzles, drawn onto the Morning Edition page:
  Sudoku (notes, hints, three mistakes) · Word (five letters, six tries)
  Maths sprint (against the clock) · Make the number (hit 24)
Each game keeps its progress in `p` (saved with the morning, so a sleep
doesn't lose it) and calls done(solved, result_text) when it ends.
]]
local UIManager = require("ui/uimanager")
local Canvas = require("lifeops/canvas")
local Puzzles = require("lifeops/puzzles")

local px = Canvas.px
local LIGHT, TRACK, GREY = Canvas.LIGHT, Canvas.TRACK, Canvas.GREY
local Blitbuffer = require("ffi/blitbuffer")
local MIDGREY = Blitbuffer.gray(6 / 15)

local G = {}

local function mmss(secs)
    secs = math.max(0, math.floor(secs))
    return math.floor(secs / 60) .. ":" .. string.format("%02d", secs % 60)
end
G.mmss = mmss

-- ---------- setting up today's game ----------

function G.new(kind, date, mins)
    local seed = Puzzles.seedFor(date)
    local p = { kind = kind, date = date, mins = mins, secs = 0 }
    if kind == "sudoku" then
        p.level = Puzzles.sudokuLevel(mins)
        local puz, sol = Puzzles.sudoku(seed, p.level)
        p.given, p.sol, p.grid, p.notes = puz, sol, {}, {}
        for i = 1, 81 do p.grid[i] = puz[i]; p.notes[i] = {} end
        p.mistakes = 3
    elseif kind == "five" then
        p.answer, p.guesses, p.typed = Puzzles.five(seed), {}, ""
    elseif kind == "sprint" then
        p.length = math.max(60, math.min(mins, 5) * 60)
        p.n, p.right, p.input, p.rseed = 0, 0, "", seed
    elseif kind == "logic" then
        p.level = mins >= 10 and "medium" or "easy"
        p.g = Puzzles.logic(seed, mins >= 10 and 4 or 3)
        p.pick = {}
        for i = 1, p.g.n do p.pick[i] = { 0, 0 } end
    else
        local m = Puzzles.makeNumber(seed, 24)
        p.target, p.start = m.target, m.nums
        G.resetNumber(p)
    end
    return p
end

-- ---------- Sudoku ----------

local function sudokuDone(self, p, solved)
    p.finished, p.solved = true, solved
    p.result = (solved and (p.level:sub(1, 1):upper() .. p.level:sub(2) .. " · " .. mmss(self:puzzleSecs())) or "Answer shown")
    self:puzzleEnded(solved, p.result)
end

function G.sudoku(self, p, x, y, w)
    local fg = self:fg()
    local size = math.min(w, px(584))
    local cell = math.floor(size / 9)
    size = cell * 9
    local gx = x + math.floor((w - size) / 2)
    local cf = Canvas.face("DMSans-Medium.ttf", 22, "ffont")
    local cfg = Canvas.face("DMSans-SemiBold.ttf", 22, "ffont")
    local nf = Canvas.face("DMSans-Regular.ttf", 9, "ffont")
    for i = 1, 81 do
        local r, c = math.floor((i - 1) / 9), (i - 1) % 9
        local cx, cy = gx + c * cell, y + r * cell
        if p.sel == i and not p.finished then self.bb:paintRect(cx, cy, cell, cell, TRACK) end
        local v = p.grid[i]
        if v ~= 0 then
            local given = p.given[i] ~= 0
            local f = given and cfg or cf
            local wrong = not given and v ~= p.sol[i]
            self:textCenter(tostring(v), f, cx, cell, cy + math.floor((cell - self:lineHeight(f)) / 2), (given or not wrong) and fg or GREY)
            if wrong then self.bb:paintRect(cx + px(18), cy + cell - px(12), cell - px(36), px(2), fg) end
        else
            -- pencil notes, in a little 3x3
            local nh = math.floor(cell / 3)
            for n = 1, 9 do
                if p.notes[i][n] then
                    local nr, nc = math.floor((n - 1) / 3), (n - 1) % 3
                    self:textCenter(tostring(n), nf, cx + nc * nh, nh, cy + nr * nh + math.floor((nh - self:lineHeight(nf)) / 2), GREY)
                end
            end
        end
        if p.given[i] == 0 and not p.finished then
            self:hit(cx, cy, cell, cell, function() p.sel = i; self:refresh() end)
        end
    end
    for k = 0, 9 do
        local thick = (k % 3 == 0)
        local t = thick and px(1.5) or math.max(1, px(0.5))
        local col = thick and fg or self:line()
        self.bb:paintRect(gx + k * cell - math.floor(t / 2), y, t, size, col)
        self.bb:paintRect(gx, y + k * cell - math.floor(t / 2), size, t, col)
    end
    y = y + size + px(14)
    if p.finished then return y end
    local gap = px(6)
    local bw = math.floor((w - 8 * gap) / 9)
    local bh = px(42)
    for n = 1, 9 do
        self:button(tostring(n), x + (n - 1) * (bw + gap), y, bw, bh, nil, function()
            local i = p.sel
            if not i or p.given[i] ~= 0 then return end
            if p.notes_on then
                p.notes[i][n] = not p.notes[i][n] or nil
            else
                p.grid[i] = n
                if n ~= p.sol[i] then
                    p.mistakes = p.mistakes - 1
                    if p.mistakes <= 0 then
                        for k = 1, 81 do p.grid[k] = p.sol[k] end
                        sudokuDone(self, p, false)
                    end
                end
                if Puzzles.solved(p.grid, p.sol) then sudokuDone(self, p, true) end
            end
            self:saveMorning()
            self:refresh()
        end, cf)
    end
    y = y + bh + px(10)
    local qw = math.floor((w - 3 * gap) / 4)
    local bh2 = px(38)
    self:button("Notes: " .. (p.notes_on and "on" or "off"), x, y, qw, bh2, p.notes_on or false, function()
        p.notes_on = not p.notes_on; self:refresh()
    end, nil, 19)
    self:button("Erase", x + (qw + gap), y, qw, bh2, false, function()
        if p.sel and p.given[p.sel] == 0 then p.grid[p.sel] = 0; p.notes[p.sel] = {}; self:saveMorning(); self:refresh() end
    end, nil, 19)
    self:button("Hint", x + 2 * (qw + gap), y, qw, bh2, false, function()
        local i = (p.sel and p.grid[p.sel] ~= p.sol[p.sel]) and p.sel or nil
        if not i then for k = 1, 81 do if p.grid[k] ~= p.sol[k] then i = k; break end end end
        if i then p.grid[i] = p.sol[i]; p.sel = i; p.hints = (p.hints or 0) + 1 end
        if Puzzles.solved(p.grid, p.sol) then sudokuDone(self, p, true) end
        self:saveMorning(); self:refresh()
    end, nil, 19)
    self:button("Done for today", x + 3 * (qw + gap), y, qw, bh2, false, function()
        for k = 1, 81 do p.grid[k] = p.sol[k] end
        sudokuDone(self, p, false)
        self:refresh()
    end, nil, 19)
    return y + bh2
end

function G.sudokuNote(self, p)
    if p.finished then return p.result end
    return mmss(self:puzzleSecs()) .. " · " .. p.mistakes .. (p.mistakes == 1 and " mistake left" or " mistakes left")
end

-- ---------- Word (five letters, six tries) ----------

local KEYROWS = { "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM" }

function G.five(self, p, x, y, w)
    local fg = self:fg()
    local n, tries = 5, 6
    local gap = px(8)
    local bs = px(58)
    local gx = x + math.floor((w - (n * bs + (n - 1) * gap)) / 2)
    local tf = Canvas.face("DMSans-SemiBold.ttf", 24, "ffont")
    local state = {} -- best mark per letter, for the keyboard
    for r = 1, tries do
        local guess, marks = p.guesses[r], nil
        if guess then marks = Puzzles.score(guess, p.answer) end
        for i = 1, n do
            local bx, by = gx + (i - 1) * (bs + gap), y + (r - 1) * (bs + gap)
            local ch, m
            if guess then ch, m = guess:sub(i, i), marks:sub(i, i)
            elseif r == #p.guesses + 1 and not p.finished then ch = p.typed:sub(i, i) end
            if m == "g" then
                self:fillBox(bx, by, bs, bs, fg, 6)
                self:textCenter(ch, tf, bx, bs, by + math.floor((bs - self:lineHeight(tf)) / 2), self:bg())
            elseif m == "y" then
                self:fillBox(bx, by, bs, bs, LIGHT, 6)
                self:textCenter(ch, tf, bx, bs, by + math.floor((bs - self:lineHeight(tf)) / 2), fg)
            else
                self:box(bx, by, bs, bs, (ch and ch ~= "") and fg or self:line(), 6)
                if ch and ch ~= "" then self:textCenter(ch, tf, bx, bs, by + math.floor((bs - self:lineHeight(tf)) / 2), m == "." and GREY or fg) end
            end
            if m then
                local prev = state[ch]
                if m == "g" or (m == "y" and prev ~= "g") or (m == "." and not prev) then state[ch] = m end
            end
        end
    end
    y = y + tries * (bs + gap) + px(6)
    if p.finished then
        self:textCenter(p.solved and ("Got it: " .. p.answer:sub(1, 1) .. p.answer:sub(2):lower() .. " in " .. #p.guesses)
            or ("It was " .. p.answer:sub(1, 1) .. p.answer:sub(2):lower() .. "."), self.F.btn, x, w, y + px(4))
        return y + px(30)
    end
    if p.msg then self:textCenter(p.msg, self.F.small, x, w, y, GREY) end
    y = y + px(18)
    -- keyboard
    local kgap = px(5)
    local kw = math.floor((w - 9 * kgap) / 10)
    local kh = px(42)
    local kf = Canvas.face("DMSans-Medium.ttf", 15, "ffont")
    for r, row in ipairs(KEYROWS) do
        local count = #row
        local extra = (r == 3) and 2 or 0
        local special = math.floor(kw * 1.5)
        local roww = count * kw + (count - 1) * kgap + (extra > 0 and (2 * special + 2 * kgap) or 0)
        local kx = x + math.floor((w - roww) / 2)
        local ky = y + (r - 1) * (kh + kgap)
        if r == 3 then
            self:button("Enter", kx, ky, special, kh, true, function()
                if #p.typed < n then p.msg = "Five letters, please"; self:refresh(); return end
                table.insert(p.guesses, p.typed)
                local won = p.typed == p.answer
                p.typed, p.msg = "", nil
                if won or #p.guesses >= tries then
                    p.finished, p.solved = true, won
                    p.result = won and (p.answer .. " in " .. #p.guesses) or "Not today"
                    self:puzzleEnded(won, p.result)
                end
                self:saveMorning(); self:refresh()
            end, self.F.small, 6)
            kx = kx + special + kgap
        end
        for i = 1, count do
            local ch = row:sub(i, i)
            local m = state[ch]
            local bx = kx + (i - 1) * (kw + kgap)
            local fn = function()
                if #p.typed < n then p.typed = p.typed .. ch; p.msg = nil; self:refresh() end
            end
            if m == "g" then
                self:button(ch, bx, ky, kw, kh, true, fn, kf, 6)
            elseif m == "y" then
                self:fillBox(bx, ky, kw, kh, LIGHT, 6)
                self:textCenter(ch, kf, bx, kw, ky + math.floor((kh - self:lineHeight(kf)) / 2), fg)
                self:hit(bx, ky, kw, kh, fn)
            elseif m == "." then
                self:fillBox(bx, ky, kw, kh, TRACK, 6)
                self:textCenter(ch, kf, bx, kw, ky + math.floor((kh - self:lineHeight(kf)) / 2), MIDGREY)
                self:hit(bx, ky, kw, kh, fn)
            else
                self:button(ch, bx, ky, kw, kh, nil, fn, kf, 6)
            end
        end
        if r == 3 then
            self:button("⌫", kx + count * (kw + kgap), ky, special, kh, nil, function()
                p.typed = p.typed:sub(1, -2); self:refresh()
            end, kf, 6)
        end
    end
    return y + 3 * (kh + kgap)
end

function G.fiveNote(self, p)
    if p.finished then return p.result end
    return "Try " .. (#p.guesses + 1) .. " of 6"
end

-- ---------- Maths sprint ----------

local function sprintQ(p)
    local r = Puzzles.rng(p.rseed + p.n * 7919)
    return Puzzles.sprintQuestion(r, p.n)
end

local function sprintLeft(p)
    if not p.started_at then return p.length end
    return p.length - (os.time() - p.started_at)
end

local function sprintEnd(self, p)
    if p.finished then return end
    p.finished, p.solved = true, true
    p.result = p.right .. " correct"
    self:puzzleEnded(true, p.result)
    self:refresh(true)
end

function G.sprint(self, p, x, y, w)
    local big = Canvas.face("DMSans-Medium.ttf", 40, "ffont")
    if p.finished then
        self:text(p.right .. " correct", Canvas.face("DMSans-Medium.ttf", 34, "ffont"), x, y + px(20))
        self:text(p.n .. " answered in " .. mmss(p.length), self.F.body, x, y + px(72), GREY)
        return y + px(100)
    end
    if not p.started_at then
        self:para("As many as you can in " .. mmss(p.length) .. ". The clock starts on your first answer.", self.F.body, x, y, w, GREY)
        y = y + px(40)
    else
        y = y + px(10)
        if sprintLeft(p) <= 0 then sprintEnd(self, p); return y end
    end
    local q = sprintQ(p)
    self:textCenter(q.text .. " =", big, x, w, y + px(10))
    local ay = y + px(76)
    self:box(x + math.floor(w / 2) - px(90), ay, px(180), px(56), self:fg(), 10)
    if p.input ~= "" then self:textCenter(p.input, big, x, w, ay + px(4)) end
    if p.last then self:textCenter(p.last, self.F.small, x, w, ay + px(64), GREY) end
    local ky = ay + px(90)
    local gap = px(8)
    local bw = math.floor((w - 2 * gap) / 3)
    local bh = px(46)
    local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "Enter" }
    for k, key in ipairs(keys) do
        local r, c = math.floor((k - 1) / 3), (k - 1) % 3
        self:button(key, x + c * (bw + gap), ky + r * (bh + gap), bw, bh, key == "Enter" and true or nil, function()
            if not p.started_at then
                p.started_at = os.time()
                UIManager:scheduleIn(p.length + 1, function() if self.shown then sprintEnd(self, p) end end)
            end
            if sprintLeft(p) <= 0 then return sprintEnd(self, p) end
            if key == "⌫" then p.input = p.input:sub(1, -2)
            elseif key == "Enter" then
                if p.input == "" then return end
                if tonumber(p.input) == q.answer then p.right = p.right + 1; p.last = "Right"
                else p.last = "It was " .. q.answer end
                p.n, p.input = p.n + 1, ""
            elseif #p.input < 5 then
                p.input = p.input .. key
                -- move on by itself once the right answer is typed
                if tonumber(p.input) == q.answer then p.right, p.n, p.input, p.last = p.right + 1, p.n + 1, "", "Right" end
            end
            self:saveMorning()
            self:refresh()
        end, Canvas.face("DMSans-Medium.ttf", 20, "ffont"))
    end
    return ky + 4 * (bh + gap)
end

function G.sprintNote(self, p)
    if p.finished then return p.result end
    if not p.started_at then return mmss(p.length) end
    return mmss(sprintLeft(p)) .. " left · " .. p.right .. " right"
end

-- ---------- Make the number ----------
-- numbers are kept as fractions {n, d} so 8 ÷ 3 × 9 still works out exactly

local function gcd(a, b) a, b = math.abs(a), math.abs(b); while b ~= 0 do a, b = b, a % b end return a end
local function frac(n, d)
    if d < 0 then n, d = -n, -d end
    local g = gcd(n, d); if g == 0 then g = 1 end
    return { n / g, d / g }
end
local function fstr(f) return f[2] == 1 and tostring(f[1]) or (f[1] .. "/" .. f[2]) end
local OPS = {
    ["+"] = function(a, b) return frac(a[1] * b[2] + b[1] * a[2], a[2] * b[2]) end,
    ["−"] = function(a, b) return frac(a[1] * b[2] - b[1] * a[2], a[2] * b[2]) end,
    ["×"] = function(a, b) return frac(a[1] * b[1], a[2] * b[2]) end,
    ["÷"] = function(a, b) if b[1] == 0 then return nil end return frac(a[1] * b[2], a[2] * b[1]) end,
}

function G.resetNumber(p)
    p.tiles, p.steps, p.pick, p.op = {}, {}, nil, nil
    for i, v in ipairs(p.start) do p.tiles[i] = { v, 1 } end
end

function G.number(self, p, x, y, w)
    local fg = self:fg()
    self:text("Hit", self.F.italbig, x, y + px(14), GREY)
    self:text(tostring(p.target), Canvas.face("DMSans-SemiBold.ttf", 44, "ffont"), x + px(40), y)
    self:para("Use all four numbers once each. Tap a number, then + − × ÷, then another.", self.F.small, x + px(130), y + px(10), w - px(130), GREY)
    y = y + px(76)
    local tf = Canvas.face("DMSans-SemiBold.ttf", 30, "ffont")
    local gap = px(12)
    local live = {}
    for i, t in ipairs(p.tiles) do if t then table.insert(live, i) end end
    local tw = math.floor((w - 3 * gap) / 4)
    local th = px(96)
    for k, i in ipairs(live) do
        local t = p.tiles[i]
        local bx = x + (k - 1) * (tw + gap)
        self:button(fstr(t), bx, y, tw, th, p.pick == i, (not p.finished) and function()
            if p.pick and p.op and p.pick ~= i then
                local out = OPS[p.op](p.tiles[p.pick], t)
                if not out then p.msg = "Can't divide by zero"; self:refresh(); return end
                table.insert(p.steps, fstr(p.tiles[p.pick]) .. " " .. p.op .. " " .. fstr(t) .. " = " .. fstr(out))
                p.tiles[p.pick] = false
                p.tiles[i] = out
                p.pick, p.op, p.msg = i, nil, nil
                local left = 0
                for _, tt in ipairs(p.tiles) do if tt then left = left + 1 end end
                if left == 1 then
                    if out[2] == 1 and out[1] == p.target then
                        p.finished, p.solved, p.result = true, true, "Hit " .. p.target
                        self:puzzleEnded(true, p.result)
                    else
                        p.msg = "That makes " .. fstr(out) .. ". Tap Start over to try again."
                    end
                end
            elseif p.pick == i then p.pick, p.op = nil, nil
            else p.pick, p.op = i, nil end
            self:saveMorning(); self:refresh()
        end or nil, tf, 12)
    end
    y = y + th + px(16)
    if not p.finished then
        local ow = math.floor((w - 3 * gap) / 4)
        local k = 0
        for _, op in ipairs({ "+", "−", "×", "÷" }) do
            self:button(op, x + k * (ow + gap), y, ow, px(56), p.op == op, function()
                if p.pick then p.op = op; self:refresh() end
            end, tf, 12)
            k = k + 1
        end
        y = y + px(72)
    end
    for _, st in ipairs(p.steps) do
        self:text(st, self.F.bodym, x, y)
        y = y + px(24)
    end
    if p.msg then self:text(p.msg, self.F.small, x, y + px(4), GREY); y = y + px(26) end
    if not p.finished then
        local hw = math.floor((w - gap) / 2)
        y = y + px(10)
        self:button("Start over", x, y, hw, px(40), false, function() G.resetNumber(p); p.msg = nil; self:saveMorning(); self:refresh() end)
        self:button("Show me", x + hw + gap, y, hw, px(40), false, function()
            p.finished, p.solved, p.result = true, false, "Answer shown"
            p.steps = G.solveSteps(p.start, p.target) or { "No answer found" }
            self:puzzleEnded(false, p.result)
            self:refresh()
        end)
        y = y + px(40)
    end
    return y
end

-- one way to hit the target, as steps
function G.solveSteps(nums, target)
    local function go(list, steps)
        if #list == 1 then
            if list[1][2] == 1 and list[1][1] == target then return steps end
            return nil
        end
        for i = 1, #list do
            for j = 1, #list do
                if i ~= j then
                    for op, fn in pairs(OPS) do
                        local out = fn(list[i], list[j])
                        if out then
                            local rest = {}
                            for k = 1, #list do if k ~= i and k ~= j then table.insert(rest, list[k]) end end
                            table.insert(rest, out)
                            local s2 = { unpack(steps) }
                            table.insert(s2, fstr(list[i]) .. " " .. op .. " " .. fstr(list[j]) .. " = " .. fstr(out))
                            local ok = go(rest, s2)
                            if ok then return ok end
                        end
                    end
                end
            end
        end
    end
    local list = {}
    for i, v in ipairs(nums) do list[i] = { v, 1 } end
    return go(list, {})
end

function G.numberNote(self, p)
    if p.finished then return p.result end
    return mmss(self:puzzleSecs())
end

-- ---------- Logic grid ----------
-- Clues at the top; under them each person with two boxes. Tap a box to step
-- through the choices (ones already given to someone else are skipped).

local function logicSolved(p)
    for i = 1, p.g.n do
        if p.pick[i][1] ~= p.g.answer[i][1] or p.pick[i][2] ~= p.g.answer[i][2] then return false end
    end
    return true
end

local function logicFull(p)
    for i = 1, p.g.n do if p.pick[i][1] == 0 or p.pick[i][2] == 0 then return false end end
    return true
end

function G.logic(self, p, x, y, w)
    local g = p.g
    local cf = Canvas.face("DMSans-Regular.ttf", 13, "ffont")
    for k, c in ipairs(g.clues) do
        self:text(tostring(k), self.F.bodym, x, y + px(1), GREY)
        y = y + self:para(c, cf, x + px(22), y, w - px(22), nil, 2) + px(6)
    end
    y = y + px(10)
    local namew = px(110)
    local colw = math.floor((w - namew - px(10)) / 2)
    self:kicker(g.cats[1], x + namew, y)
    self:kicker(g.cats[2], x + namew + colw + px(10), y)
    y = y + px(18)
    local rh = px(44)
    for i = 1, g.n do
        self:text(g.people[i], self.F.btn, x, y + math.floor((rh - self:lineHeight(self.F.btn)) / 2))
        for c = 1, 2 do
            local v = p.pick[i][c]
            local bx = x + namew + (c - 1) * (colw + px(10))
            local wrong = p.checked and v ~= 0 and v ~= g.answer[i][c]
            local label = v ~= 0 and g.items[c][v] or "?"
            self:button(label, bx, y + px(3), colw, rh - px(8), (not p.finished) and nil or (v ~= 0), (not p.finished) and function()
                -- next choice not already given to someone else
                local used = {}
                for j = 1, g.n do if j ~= i and p.pick[j][c] ~= 0 then used[p.pick[j][c]] = true end end
                local nxt = v
                repeat nxt = (nxt + 1) % (g.n + 1) until nxt == 0 or not used[nxt]
                p.pick[i][c] = nxt
                p.checked, p.msg = false, nil
                if logicFull(p) then
                    if logicSolved(p) then
                        p.finished, p.solved = true, true
                        p.result = (p.level == "medium" and "Medium" or "Easy") .. " · " .. mmss(self:puzzleSecs())
                        self:puzzleEnded(true, p.result)
                    else
                        p.msg = "Not quite: something doesn't fit yet. Tap Check to see which."
                    end
                end
                self:saveMorning(); self:refresh()
            end or nil)
            if wrong then self.bb:paintRect(bx + px(14), y + rh - px(12), colw - px(28), px(2), self:fg()) end
        end
        y = y + rh
    end
    y = y + px(8)
    if p.msg then self:text(p.msg, self.F.small, x, y, GREY, w); y = y + px(22) end
    if p.finished then
        self:text(p.solved and "Solved. Every clue fits." or "Here's the answer, and why.", self.F.ital, x, y, GREY)
        y = y + px(28)
        if not p.solved then
            local lines = Puzzles.logicExplain(g)
            if lines and #lines > 0 then
                local ef = Canvas.face("DMSans-Regular.ttf", 12, "ffont")
                for k, line in ipairs(lines) do
                    self:text(tostring(k), self.F.small, x, y + px(1), GREY)
                    y = y + self:para(line, ef, x + px(22), y, w - px(22), nil, 3) + px(5)
                end
            else
                self:para("Work through the clues in order: each one rules something out until only one choice is left for each person.", self.F.small, x, y, w, GREY)
                y = y + px(40)
            end
        end
        return y
    end
    local gap = px(8)
    local hw = math.floor((w - gap) / 2)
    self:button("Check", x, y, hw, px(38), false, function() p.checked = true; self:refresh() end)
    self:button("Show answer", x + hw + gap, y, hw, px(38), false, function()
        for i = 1, g.n do p.pick[i] = { g.answer[i][1], g.answer[i][2] } end
        p.finished, p.solved, p.result = true, false, "Answer shown"
        self:puzzleEnded(false, p.result)
        self:refresh()
    end)
    return y + px(38)
end

-- ---------- dispatch ----------

function G.draw(self, p, x, y, w)
    if p.kind == "sudoku" then return G.sudoku(self, p, x, y, w) end
    if p.kind == "five" then return G.five(self, p, x, y, w) end
    if p.kind == "sprint" then return G.sprint(self, p, x, y, w) end
    if p.kind == "logic" then return G.logic(self, p, x, y, w) end
    return G.number(self, p, x, y, w)
end

function G.note(self, p)
    if p.kind == "sudoku" then return G.sudokuNote(self, p) end
    if p.kind == "five" then return G.fiveNote(self, p) end
    if p.kind == "sprint" then return G.sprintNote(self, p) end
    if p.kind == "logic" then return p.finished and p.result or mmss(self:puzzleSecs()) end
    return G.numberNote(self, p)
end

return G
