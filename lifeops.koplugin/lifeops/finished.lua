--[[
Books finished elsewhere (a Fable "Finished" list), kept on the Kindle as
settings/lifeops/fable.json: { list = { { "Title", "Author" }, ... }, aliases = { ["UK title"] = "Title" } }.
Fable has no finish dates.

A Kindle book that matches one of these (title, plus the author's surname) counts as
read even if it was never opened here. Nothing is written to the book's own settings.
]]
local Fable = {}

-- the list itself lives on the Kindle (settings/lifeops/fable.json), not in this code
local Store = require("lifeops/store")
local function list()
    local t = Store.read("fable", { list = {} }).list
    return type(t) == "table" and t or {}
end
Fable.list = list

-- the same book under another title (UK editions)
local function aliases()
    local a = Store.read("fable", {}).aliases
    return type(a) == "table" and a or {}
end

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
    for _, e in ipairs(list()) do
        local k = Fable.key(e[1])
        index[k] = index[k] or { title = e[1], author = e[2], last = surname(e[2]) }
    end
end

-- the Fable entry for a Kindle book, or nil
function Fable.match(title, authors)
    if not index then build() end
    local e = index[Fable.key(title)]
    if not e then
        for alt, main in pairs(aliases()) do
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
    for _, e in ipairs(list()) do
        local k = Fable.key(e[1])
        if not seen[k] then
            seen[k] = true
            table.insert(out, { key = k, title = e[1], author = e[2], authors = { e[2] }, status = "complete", fable = true })
        end
    end
    return out
end

function Fable.reset() index = nil end

return Fable
