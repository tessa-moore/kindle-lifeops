--[[
Books Tessa has finished, from her Fable "Finished" list (30 Nov 2026, 40 entries;
Daisy Jones is on it twice as two editions, so 39 books). Fable has no finish dates.

A Kindle book that matches one of these (title, plus the author's surname) counts as
read even if it was never opened here. Nothing is written to the book's own settings.
]]
local Fable = {}

Fable.FINISHED = {
    { "This Summer Will Be Different", "Carley Fortune" },
    { "In Case You Missed It", "Lindsey Kelk" },
    { "Evidence of the Affair", "Taylor Jenkins Reid" },
    { "One True Loves", "Taylor Jenkins Reid" },
    { "Daisy Jones & The Six", "Taylor Jenkins Reid" },
    { "One Golden Summer", "Carley Fortune" },
    { "You Deserve Each Other", "Sarah Hogle" },
    { "People We Meet on Vacation", "Emily Henry" },
    { "Things We Hide from the Light", "Lucy Score" },
    { "Same Time Next Year", "Tessa Bailey" },
    { "The Spanish Love Deception", "Elena Armas" },
    { "Yours Truly", "Abby Jimenez" },
    { "Malibu Rising", "Taylor Jenkins Reid" },
    { "The Happiness Advantage", "Shawn Achor" },
    { "Beach Read", "Emily Henry" },
    { "To Kill a Mockingbird", "Harper Lee" },
    { "The Art of War", "Sun Tzu" },
    { "The Highly Sensitive Person", "Elaine N. Aron" },
    { "Sapiens", "Yuval Noah Harari" },
    { "Our Perfect Storm", "Carley Fortune" },
    { "Happy Place", "Emily Henry" },
    { "Love Her or Lose Her", "Tessa Bailey" },
    { "Book Lovers", "Emily Henry" },
    { "The Hating Game", "Sally Thorne" },
    { "Every Summer After", "Carley Fortune" },
    { "Carrie Soto Is Back", "Taylor Jenkins Reid" },
    { "The Wedding People", "Alison Espach" },
    { "The Midnight Library", "Matt Haig" },
    { "Things We Left Behind", "Lucy Score" },
    { "How to End a Love Story", "Yulin Kuang" },
    { "Part of Your World", "Abby Jimenez" },
    { "Maybe in Another Life", "Taylor Jenkins Reid" },
    { "The Seven Husbands of Evelyn Hugo", "Taylor Jenkins Reid" },
    { "That Will Never Work", "Marc Randolph" },
    { "Animal Farm", "George Orwell" },
    { "Liar's Poker", "Michael Lewis" },
    { "Unf*ck Yourself", "Gary John Bishop" },
    { "The Subtle Art of Not Giving a F*ck", "Mark Manson" },
    { "Shoe Dog", "Phil Knight" },
}

-- the same book under another title (UK editions)
Fable.ALIASES = {
    ["You and Me on Vacation"] = "People We Meet on Vacation",
}

-- "Things We Hide from the Light (Knockemout #2): A Novel" -> "thingswehidefromthelight"
function Fable.key(title)
    local t = tostring(title or ""):lower()
    t = t:gsub("%b()", ""):gsub("%b[]", "")
    t = t:gsub(":.*$", "")
    t = t:gsub("&", "and"):gsub("^the%s+", ""):gsub("^a%s+", "")
    return (t:gsub("[^%w]", ""))
end

local function surname(name)
    local last
    for w in tostring(name or ""):gmatch("[%w']+") do last = w end
    return last and last:lower()
end

local index
local function build()
    index = {}
    for _, e in ipairs(Fable.FINISHED) do
        local k = Fable.key(e[1])
        index[k] = index[k] or { title = e[1], author = e[2], last = surname(e[2]) }
    end
end

-- the Fable entry for a Kindle book, or nil
function Fable.match(title, authors)
    if not index then build() end
    local e = index[Fable.key(title)]
    if not e then
        for alt, main in pairs(Fable.ALIASES) do
            if Fable.key(alt) == Fable.key(title) then e = index[Fable.key(main)] end
        end
    end
    if not e then return nil end
    local a = type(authors) == "table" and table.concat(authors, " ") or tostring(authors or "")
    if a ~= "" and e.last and not a:lower():find(e.last, 1, true) then return nil end
    return e
end

-- every Fable book, as list rows for "Finished books"
function Fable.books()
    if not index then build() end
    local out, seen = {}, {}
    for _, e in ipairs(Fable.FINISHED) do
        local k = Fable.key(e[1])
        if not seen[k] then
            seen[k] = true
            table.insert(out, { key = k, title = e[1], author = e[2], authors = { e[2] }, status = "complete", fable = true })
        end
    end
    return out
end

return Fable
