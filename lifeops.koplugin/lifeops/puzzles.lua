--[[
The morning puzzle: Sudoku, maths or a word, taking turns by day.
Pure Lua (no KOReader requires), so it can be tested on a computer.
Everything is seeded from the date, so waking the Kindle again shows the
same puzzle.
]]
local P = {}

P.KINDS = { "sudoku", "maths", "word" }

-- a small, seedable random number generator (same answers on every device)
local function rng(seed)
    local s = seed % 2147483647
    if s <= 0 then s = s + 2147483646 end
    return function(n)
        s = (s * 16807) % 2147483647
        if n then return (s % n) + 1 end
        return s / 2147483647
    end
end
P.rng = rng

function P.seedFor(date) -- "2026-11-30" -> 20261130
    return tonumber((date or "2000-01-01"):gsub("%-", ""), 10)
end

function P.kindFor(date)
    local y, m, d = date:match("(%d+)%-(%d+)%-(%d+)")
    local yday = tonumber(os.date("%j", os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })))
    return P.KINDS[(yday % 3) + 1]
end

local function shuffle(t, r)
    for i = #t, 2, -1 do
        local j = r(i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

-- ---------- Sudoku ----------

local function canPlace(g, i, v)
    local row, col = math.floor((i - 1) / 9), (i - 1) % 9
    for k = 0, 8 do
        if g[row * 9 + k + 1] == v or g[k * 9 + col + 1] == v then return false end
    end
    local br, bc = row - row % 3, col - col % 3
    for r = br, br + 2 do
        for c = bc, bc + 2 do
            if g[r * 9 + c + 1] == v then return false end
        end
    end
    return true
end

local function fill(g, r)
    for i = 1, 81 do
        if g[i] == 0 then
            local vals = shuffle({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }, r)
            for _, v in ipairs(vals) do
                if canPlace(g, i, v) then
                    g[i] = v
                    if fill(g, r) then return true end
                    g[i] = 0
                end
            end
            return false
        end
    end
    return true
end

-- how many solutions (stops counting at `limit`)
local function count(g, limit)
    local best, best_n
    for i = 1, 81 do
        if g[i] == 0 then
            local n = 0
            for v = 1, 9 do if canPlace(g, i, v) then n = n + 1 end end
            if n == 0 then return 0 end
            if not best_n or n < best_n then best, best_n = i, n end
        end
    end
    if not best then return 1 end
    local total = 0
    for v = 1, 9 do
        if canPlace(g, best, v) then
            g[best] = v
            total = total + count(g, limit - total)
            g[best] = 0
            if total >= limit then break end
        end
    end
    return total
end

-- returns puzzle (0 = empty) and solution, both 81-long arrays
function P.sudoku(seed, difficulty)
    local r = rng(seed)
    local sol = {}
    for i = 1, 81 do sol[i] = 0 end
    fill(sol, r)
    local puz = {}
    for i = 1, 81 do puz[i] = sol[i] end
    local target = ({ easy = 38, medium = 46, hard = 52 })[difficulty or "medium"] or 46
    local order = {}
    for i = 1, 81 do order[i] = i end
    shuffle(order, r)
    local removed = 0
    for _, i in ipairs(order) do
        if removed >= target then break end
        local keep = puz[i]
        puz[i] = 0
        local copy = {}
        for k = 1, 81 do copy[k] = puz[k] end
        if count(copy, 2) == 1 then removed = removed + 1 else puz[i] = keep end
    end
    return puz, sol
end

-- cells that break a rule (same number twice in a row, column or box)
function P.conflicts(g)
    local bad = {}
    for i = 1, 81 do
        local v = g[i]
        if v and v ~= 0 then
            g[i] = 0
            if not canPlace(g, i, v) then bad[i] = true end
            g[i] = v
        end
    end
    return bad
end

function P.solved(g, sol)
    for i = 1, 81 do if g[i] ~= sol[i] then return false end end
    return true
end

-- ---------- Maths ----------

-- six quick questions, a little harder as they go
function P.maths(seed)
    local r = rng(seed + 7)
    local qs = {}
    local function add(a, b) return { text = a .. " + " .. b, answer = a + b } end
    local function sub(a, b) if b > a then a, b = b, a end return { text = a .. " − " .. b, answer = a - b } end
    local function mul(a, b) return { text = a .. " × " .. b, answer = a * b } end
    local function div(a, b) return { text = (a * b) .. " ÷ " .. b, answer = a } end
    table.insert(qs, add(r(60) + 20, r(60) + 15))
    table.insert(qs, sub(r(80) + 40, r(40) + 9))
    table.insert(qs, mul(r(8) + 4, r(8) + 3))
    table.insert(qs, div(r(9) + 3, r(8) + 3))
    table.insert(qs, add(r(400) + 120, r(300) + 45))
    local a, b, c = r(9) + 2, r(9) + 2, r(20) + 3
    table.insert(qs, { text = a .. " × " .. b .. " + " .. c, answer = a * b + c })
    return qs
end

-- ---------- Word ----------

P.WORDS = {
    "garden", "candle", "silver", "orange", "window", "harbor", "pencil", "travel", "basket", "cookie",
    "forest", "planet", "summer", "winter", "spring", "autumn", "bridge", "castle", "dragon", "flower",
    "jungle", "kitten", "lemons", "marble", "meadow", "museum", "napkin", "orchid", "parcel", "pillow",
    "puzzle", "rabbit", "ribbon", "saddle", "school", "shadow", "sister", "spirit", "stream", "tennis",
    "ticket", "tomato", "valley", "violin", "walnut", "wander", "yellow", "anchor", "breeze", "button",
    "cactus", "carpet", "cherry", "copper", "cradle", "crayon", "dinner", "eleven", "fabric", "falcon",
    "fossil", "galaxy", "ginger", "golden", "guitar", "hammer", "honest", "island", "jacket", "kettle",
    "ladder", "lantern", "library", "harvest", "blanket", "journey", "kitchen", "morning", "picture", "rainbow",
    "sunrise", "teacher", "weather", "balance", "cabinet", "chapter", "compass", "crystal", "dolphin", "feather",
    "freedom", "gallery", "holiday", "lettuce", "meaning", "mystery", "notebook", "orchard", "pancake", "pilates",
    "pumpkin", "quarter", "reading", "shelter", "slipper", "station", "stretch", "thunder", "tractor", "village",
    "biscuit", "blossom", "breathe", "captain", "concert", "costume", "diamond", "fortune", "giraffe", "gratitude",
}

function P.word(seed)
    local r = rng(seed + 13)
    local w = P.WORDS[r(#P.WORDS)]
    local letters = {}
    for ch in w:gmatch(".") do table.insert(letters, ch:upper()) end
    local scrambled
    for _ = 1, 20 do
        scrambled = shuffle({ unpack(letters) }, r)
        if table.concat(scrambled) ~= table.concat(letters) then break end
    end
    return { answer = w:upper(), tiles = scrambled }
end

-- ---------- Five letters (guess the word in six tries) ----------

P.FIVE = {
    "crisp", "plant", "bread", "light", "stone", "river", "smile", "heart", "dream", "music",
    "ocean", "piano", "quiet", "brave", "cloud", "frost", "grace", "honey", "lemon", "maple",
    "olive", "pearl", "queen", "robin", "sugar", "tiger", "vivid", "whale", "zesty", "angel",
    "beach", "candy", "daisy", "eagle", "flame", "grape", "house", "ivory", "jolly", "knife",
    "lunch", "mango", "night", "orbit", "peach", "quilt", "radio", "scarf", "toast", "unity",
    "voice", "water", "youth", "amber", "blush", "charm", "dance", "earth", "fresh", "glove",
    "happy", "index", "jewel", "kayak", "laugh", "march", "noble", "opera", "paint", "relax",
    "spice", "train", "urban", "value", "wheat", "yeast", "acorn", "bloom", "coral", "drift",
    "ember", "fable", "gleam", "haven", "inlet", "juice", "lilac", "merry", "nudge", "oasis",
    "plush", "rally", "shell", "tulip", "upper", "vigor", "woven", "pilot", "cabin", "denim",
    "feast", "giant", "linen", "medal", "novel", "patio", "salad", "sweet", "thyme", "wagon",
    "bagel", "cocoa", "diary", "elbow", "fairy", "habit", "latte", "mirth", "nifty", "ozone",
    "pasta", "reign", "snack", "trail", "vapor", "witty", "basil", "cider", "dough", "fudge",
    "globe", "hatch", "kiosk", "lodge", "minty", "nacho", "petal", "rhyme", "sunny", "towel",
}

function P.five(seed)
    local r = rng(seed + 29)
    return P.FIVE[r(#P.FIVE)]:upper()
end

-- marks for one guess: "g" right place, "y" in the word, "." not in it
function P.score(guess, answer)
    local marks, left = {}, {}
    for i = 1, #answer do
        local a, g = answer:sub(i, i), guess:sub(i, i)
        if a == g then marks[i] = "g" else marks[i] = "."; left[a] = (left[a] or 0) + 1 end
    end
    for i = 1, #answer do
        local g = guess:sub(i, i)
        if marks[i] ~= "g" and (left[g] or 0) > 0 then marks[i] = "y"; left[g] = left[g] - 1 end
    end
    return table.concat(marks)
end

-- ---------- Make the number (four numbers, + − × ÷, hit the target) ----------

local function solvable(nums, target)
    if #nums == 1 then return math.abs(nums[1] - target) < 1e-9 end
    for i = 1, #nums do
        for j = 1, #nums do
            if i ~= j then
                local rest = {}
                for k = 1, #nums do if k ~= i and k ~= j then table.insert(rest, nums[k]) end end
                local a, b = nums[i], nums[j]
                local outs = { a + b, a - b, a * b }
                if b ~= 0 then table.insert(outs, a / b) end
                for _, v in ipairs(outs) do
                    table.insert(rest, v)
                    if solvable(rest, target) then return true end
                    table.remove(rest)
                end
            end
        end
    end
    return false
end
P.solvable = solvable

function P.makeNumber(seed, target)
    local r = rng(seed + 41)
    target = target or 24
    for _ = 1, 500 do
        local nums = { r(9), r(9), r(9), r(9) }
        if solvable(nums, target) then return { nums = nums, target = target } end
    end
    return { nums = { 3, 8, 3, 8 }, target = 24 }
end

-- ---------- Maths sprint (as many as you can before the time runs out) ----------

function P.sprintQuestion(r, n)
    local kind = (n % 4) + 1
    if kind == 1 then local a, b = r(60) + 10, r(50) + 5; return { text = a .. " + " .. b, answer = a + b } end
    if kind == 2 then local a, b = r(60) + 40, r(39); return { text = a .. " − " .. b, answer = a - b } end
    if kind == 3 then local a, b = r(10) + 2, r(10) + 2; return { text = a .. " × " .. b, answer = a * b } end
    local a, b = r(10) + 1, r(9) + 2
    return { text = (a * b) .. " ÷ " .. b, answer = a }
end

-- ---------- Logic grid ----------
-- A few people, two other things about each of them, and clues that pin it
-- down to exactly one answer. 3 people for a short puzzle, 4 for a longer one.

local PEOPLE = { "Ava", "Ben", "Cleo", "Dev", "Ellie", "Finn", "Gia", "Hugo", "Iris", "Jules" }
local THEMES = {
    { name = "Drink", yes = "drinks", no = "doesn't drink", items = { "a latte", "matcha", "chai", "a mocha", "a flat white" } },
    { name = "Class", yes = "goes to", no = "doesn't go to", items = { "Pilates", "yoga", "spin", "barre", "boxing" } },
    { name = "Book", yes = "is reading", no = "isn't reading", items = { "a romance", "a thriller", "a memoir", "a fantasy", "poetry" } },
    { name = "Snack", yes = "eats", no = "doesn't eat", items = { "a croissant", "a banana", "toast", "granola", "a muffin" } },
    { name = "Pet", yes = "has", no = "doesn't have", items = { "a cat", "a dog", "a rabbit", "a parrot", "a tortoise" } },
    { name = "Trip", yes = "is going to", no = "isn't going to", items = { "Lisbon", "Paris", "Copenhagen", "Rome", "Vienna" } },
}

local function perms(n)
    local out = {}
    local function go(a, k)
        if k > n then local c = {} for i = 1, n do c[i] = a[i] end out[#out + 1] = c return end
        for i = k, n do a[k], a[i] = a[i], a[k]; go(a, k + 1); a[k], a[i] = a[i], a[k] end
    end
    local a = {} for i = 1, n do a[i] = i end
    go(a, 1)
    return out
end

-- does an assignment (a[p] = item of category A for person p, b[p] likewise) satisfy a clue?
local function holds(c, a, b)
    local col = function(cat, p) return cat == 1 and a[p] or b[p] end
    if c.t == "has" then return (col(c.cat, c.p) == c.i) == c.yes end
    -- cross clue: whoever has item i of category 1 has (or hasn't) item j of category 2
    for p = 1, #a do
        if a[p] == c.i then return (b[p] == c.j) == c.yes end
    end
    return false
end

local function countSolutions(clues, n, P, limit)
    local found = 0
    for _, a in ipairs(P) do
        for _, b in ipairs(P) do
            local ok = true
            for _, c in ipairs(clues) do if not holds(c, a, b) then ok = false; break end end
            if ok then found = found + 1; if found >= limit then return found end end
        end
    end
    return found
end

function P.logic(seed, n)
    n = n or 3
    local r = rng(seed + 57)
    local names = shuffle({ unpack(PEOPLE) }, r)
    local themes = shuffle({ 1, 2, 3, 4, 5, 6 }, r)
    local A, B = THEMES[themes[1]], THEMES[themes[2]]
    local a_items = shuffle({ unpack(A.items) }, r)
    local b_items = shuffle({ unpack(B.items) }, r)
    local people, ai, bi = {}, {}, {}
    for i = 1, n do people[i] = names[i]; ai[i] = a_items[i]; bi[i] = b_items[i] end
    table.sort(people)
    -- the answer: person p has ai[sa[p]] and bi[sb[p]]
    local sa, sb = shuffle({ unpack((function() local t = {} for i = 1, n do t[i] = i end return t end)()) }, r),
        shuffle({ unpack((function() local t = {} for i = 1, n do t[i] = i end return t end)()) }, r)
    -- every true clue, then keep adding at random until only one answer fits, then trim
    local pool = {}
    for p = 1, n do
        for i = 1, n do
            pool[#pool + 1] = { t = "has", cat = 1, p = p, i = i, yes = sa[p] == i }
            pool[#pool + 1] = { t = "has", cat = 2, p = p, i = i, yes = sb[p] == i }
        end
    end
    for i = 1, n do
        for j = 1, n do
            local owner
            for p = 1, n do if sa[p] == i then owner = p end end
            pool[#pool + 1] = { t = "cross", i = i, j = j, yes = sb[owner] == j }
        end
    end
    -- prefer "doesn't" and cross clues: they make it a puzzle rather than a list
    local weighted = {}
    for _, c in ipairs(pool) do
        if not c.yes or c.t == "cross" then weighted[#weighted + 1] = c end
    end
    for _, c in ipairs(pool) do if c.yes and c.t == "has" then weighted[#weighted + 1] = c end end
    shuffle(weighted, r)
    local Pm = perms(n)
    local clues = {}
    for _, c in ipairs(weighted) do
        clues[#clues + 1] = c
        if countSolutions(clues, n, Pm, 2) == 1 then break end
    end
    -- drop any clue that isn't needed
    local i = 1
    while i <= #clues do
        local c = table.remove(clues, i)
        if countSolutions(clues, n, Pm, 2) == 1 then -- not needed
        else table.insert(clues, i, c); i = i + 1 end
    end
    local text = {}
    for _, c in ipairs(clues) do
        if c.t == "has" then
            local T = c.cat == 1 and A or B
            local it = c.cat == 1 and ai[c.i] or bi[c.i]
            text[#text + 1] = people[c.p] .. " " .. (c.yes and T.yes or T.no) .. " " .. it .. "."
        else
            text[#text + 1] = "The one who " .. A.yes .. " " .. ai[c.i] .. " " .. (c.yes and B.yes or B.no) .. " " .. bi[c.j] .. "."
        end
    end
    local answer = {}
    for p = 1, n do answer[p] = { sa[p], sb[p] } end
    local raw = {}
    for k, c in ipairs(clues) do raw[k] = { t = c.t, cat = c.cat, p = c.p, i = c.i, j = c.j, yes = c.yes } end
    return {
        people = people, cats = { A.name, B.name }, items = { ai, bi },
        clues = text, answer = answer, n = n, raw = raw,
        verbs = { A.yes, B.yes },
    }
end

-- Why the answer is the answer: the deductions in order, in plain sentences, each
-- with its reason (which clue, or what's already taken). Ends with whatever is left.
function P.logicExplain(g)
    if type(g) ~= "table" or type(g.raw) ~= "table" then return nil end
    local n = g.n
    local who, it = g.people, g.items
    local verbs = g.verbs or { "has", "has" }
    local poss, why = { {}, {} }, { {}, {} } -- poss[c][p][i]; why[c][p][i] = reason it was ruled out
    for c = 1, 2 do for p = 1, n do poss[c][p], why[c][p] = {}, {} for i = 1, n do poss[c][p][i] = true end end end
    local link, lwhy = {}, {}
    for i = 1, n do link[i], lwhy[i] = {}, {} for j = 1, n do link[i][j] = true end end
    local lines, done = {}, { {}, {} }
    local function say(t) lines[#lines + 1] = t end
    local function only(t) local k, cnt = nil, 0 for x = 1, n do if t[x] then k, cnt = x, cnt + 1 end end return cnt == 1 and k or nil end
    local function rule(c, p, i, reason) if poss[c][p][i] then poss[c][p][i] = false; why[c][p][i] = reason; return true end end
    local function place(c, p, i)
        done[c][p] = true
        for k = 1, n do if k ~= i then rule(c, p, k, "has " .. it[c][i]) end end
        for q = 1, n do if q ~= p then rule(c, q, i, "taken by " .. who[p]) end end
    end
    local function join(list)
        if #list == 1 then return list[1] end
        return table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
    end
    -- reasons the other items are out for person p, grouped: "toast and a banana are taken, clue 5 rules out granola"
    local function reasonsFor(c, p, keep)
        local taken, byclue = {}, {}
        for k = 1, n do
            if k ~= keep then
                local r = why[c][p][k] or ""
                if r:find("^taken") then taken[#taken + 1] = it[c][k]
                else byclue[r] = byclue[r] or {}; table.insert(byclue[r], it[c][k]) end
            end
        end
        local parts = {}
        if #taken > 0 then parts[#parts + 1] = join(taken) .. (#taken == 1 and " is" or " are") .. " taken" end
        for r, items in pairs(byclue) do
            if r:find("^clue") then parts[#parts + 1] = r .. " rules out " .. join(items)
            elseif r ~= "" then parts[#parts + 1] = join(items) .. " " .. (#items == 1 and "doesn't" or "don't") .. " fit (" .. r .. ")" end
        end
        return join(parts)
    end
    -- 1. the clues: direct ones placed straight away, the rest noted
    for k, c in ipairs(g.raw) do
        local tag = "clue " .. k
        if c.t == "has" then
            if c.yes then
                place(c.cat, c.p, c.i)
                say("Clue " .. k .. " says it outright: " .. who[c.p] .. " " .. verbs[c.cat] .. " " .. it[c.cat][c.i] .. ".")
            else rule(c.cat, c.p, c.i, tag) end
        elseif c.yes then
            for j = 1, n do if j ~= c.j and link[c.i][j] then link[c.i][j] = false; lwhy[c.i][j] = tag end end
            for i = 1, n do if i ~= c.i and link[i][c.j] then link[i][c.j] = false; lwhy[i][c.j] = tag end end
        else link[c.i][c.j] = false; lwhy[c.i][c.j] = tag end
    end
    -- 2. keep going until nothing changes
    local changed, guard = true, 0
    while changed and guard < 60 do
        changed, guard = false, guard + 1
        -- the link between categories: what a placed person can't have
        for p = 1, n do
            local ai, bj = only(poss[1][p]), only(poss[2][p])
            for i = 1, n do for j = 1, n do
                if not link[i][j] then
                    if ai == i and rule(2, p, j, lwhy[i][j] or "the clues") then changed = true end
                    if bj == j and rule(1, p, i, lwhy[i][j] or "the clues") then changed = true end
                end
            end end
            if ai and not done[2][p] then
                local j = only(link[ai])
                if j then
                    place(2, p, j)
                    say("The one who " .. verbs[1] .. " " .. it[1][ai] .. " " .. verbs[2] .. " " .. it[2][j] .. ", and that's " .. who[p] .. ".")
                    changed = true
                end
            end
        end
        for c = 1, 2 do
            for p = 1, n do
                local i = only(poss[c][p])
                if i and not done[c][p] then
                    local r = reasonsFor(c, p, i)
                    place(c, p, i)
                    say(who[p] .. " " .. verbs[c] .. " " .. it[c][i] .. (r ~= "" and (": " .. r .. ".") or "."))
                    changed = true
                end
            end
            for i = 1, n do
                local cand, cnt = nil, 0
                for p = 1, n do if poss[c][p][i] then cand, cnt = p, cnt + 1 end end
                if cnt == 1 and not done[c][cand] then
                    place(c, cand, i)
                    say("Nobody else can be the one who " .. verbs[c] .. " " .. it[c][i] .. ", so it's " .. who[cand] .. ".")
                    changed = true
                end
            end
        end
    end
    -- 3. whatever's left over
    for p = 1, n do
        local left = {}
        for c = 1, 2 do
            if not done[c][p] then left[#left + 1] = verbs[c] .. " " .. it[c][g.answer[p][c]] end
        end
        if #left > 0 then
            say("That leaves " .. who[p] .. ", who " .. join(left) .. " (the only way every clue still fits).")
        end
    end
    return lines
end

-- ---------- Which puzzle today ----------

P.NAMES = { sudoku = "Sudoku", five = "Word", sprint = "Maths sprint", number = "Make the number", logic = "Logic grid" }
P.ABOUT = {
    sudoku = "fill the grid so every row, column and box has 1 to 9",
    five = "guess the five-letter word in six tries",
    sprint = "quick sums against the clock",
    number = "use four numbers to hit the target",
    logic = "a small deduction puzzle",
}

-- how long each takes, by the time she has (minutes)
function P.fits(kind, mins)
    if kind == "sprint" then return true end
    if kind == "five" then return mins >= 2 end
    if kind == "number" then return mins >= 2 end
    if kind == "sudoku" then return mins >= 5 end
    if kind == "logic" then return mins >= 5 end
    return true
end

function P.sudokuLevel(mins)
    if mins >= 15 then return "hard" end
    if mins >= 10 then return "medium" end
    return "easy"
end

-- pick the one that fits and has rested longest; history = { {date=, kind=}, ... } newest first
function P.pick(mins, history, skip)
    local last = {}
    for i, h in ipairs(history or {}) do if not last[h.kind] then last[h.kind] = i end end
    local best, best_age
    for _, k in ipairs({ "logic", "sudoku", "five", "number", "sprint" }) do
        if P.fits(k, mins) and k ~= skip then
            local age = last[k] or 999
            if not best or age > best_age then best, best_age = k, age end
        end
    end
    return best or "sprint"
end

return P
