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

return P
