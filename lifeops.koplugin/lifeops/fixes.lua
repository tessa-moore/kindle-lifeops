--[[
Book names and covers, tidied.

1. Automatic: Calibre's metadata download often adds shop blurbs to titles.
   "In Case You Missed It: Hilarious, uplifting and heart warming - 2020's funniest…"
   shows as "In Case You Missed It"; "(Magnolia Parks Universe Book 4)" goes too.
2. By hand, from a book's page: her own title, author and cover, kept on the
   Kindle in settings/lifeops/fixes.json and used everywhere (home, shelf, lock
   screen, Life Ops). Calibre's copy is never touched.
3. Covers for books finished elsewhere (her Fable list), fetched from Open Library
   a few at a time while the Kindle is online.
]]
local lfs = require("libs/libkoreader-lfs")
local Store = require("lifeops/store")

local Fixes = {}

-- ---------- 1. tidy titles ----------

local BLURB = {
    "pre%-?order", "available", "bestsell", "best%-sell", "hilarious", "uplifting", "heart%-?warming", "heartwarming",
    "funniest", "a novel", "the novel", "edition", "book club", "pick", "from the", "author of", "times",
    "tiktok", "booktok", "sensation", "rom%-?com", "romantic comedy", "must%-read", "unputdownable",
    "book %d", "series", "#%d", "volume", "vol%. ?%d", "the instant", "now a major", "soon to be",
    "perfect for", "fans of", "page%-turner", "gripping",
}

local function isBlurb(s)
    local l = s:lower()
    if #s > 48 then return true end
    for _, p in ipairs(BLURB) do if l:find(p) then return true end end
    return false
end

function Fixes.clean(title)
    if type(title) ~= "string" then return title end
    local t = title
    -- "(Magnolia Parks Universe Book 4)", "[Knockemout #2]"
    t = t:gsub("%s*(%b())", function(p) return isBlurb(p:sub(2, -2)) and "" or nil end)
    t = t:gsub("%s*(%b[])", function(p) return isBlurb(p:sub(2, -2)) and "" or nil end)
    -- keep the title and any real subtitle; drop blurb parts after ":" or " - "
    local parts = {}
    for seg in (t .. ": "):gmatch("(.-):%s+") do table.insert(parts, seg) end
    if #parts == 0 then parts = { t } end
    local keep = { parts[1] }
    for i = 2, #parts do
        if isBlurb(parts[i]) then break end
        table.insert(keep, parts[i])
    end
    t = table.concat(keep, ": ")
    local head, tail = t:match("^(.-)%s+[%-–—]%s+(.+)$")
    if head and #head > 2 and isBlurb(tail) then t = head end
    t = t:gsub("%s+", " "):gsub("^%s+", ""):gsub("[%s:,%-]+$", "")
    return t ~= "" and t or title
end

-- ---------- 2. her own fixes ----------

local function all()
    local d = Store.read("fixes", {})
    if type(d.by_file) ~= "table" then d.by_file = {} end
    return d
end

function Fixes.get(file)
    if not file then return nil end
    local f = all().by_file[file]
    return type(f) == "table" and f or nil
end

function Fixes.set(file, fields)
    local d = all()
    local f = d.by_file[file] or {}
    for k, v in pairs(fields) do
        if v == "" or v == false then f[k] = nil else f[k] = v end
    end
    d.by_file[file] = next(f) and f or nil
    Store.write("fixes", d)
    Fixes._covers = nil
end

function Fixes.clear(file)
    local f = Fixes.get(file)
    if f and f.cover then os.remove(f.cover) end
    local d = all()
    d.by_file[file] = nil
    Store.write("fixes", d)
end

-- a book table ({ file, title, authors, author }) with tidy names and her fixes
function Fixes.apply(b)
    if not b then return b end
    b.raw_title = b.raw_title or b.title
    b.title = Fixes.clean(b.title)
    local f = Fixes.get(b.file)
    if f then
        if f.title then b.title = f.title end
        if f.author then b.author = f.author; b.authors = { f.author } end
        if f.cover and lfs.attributes(f.cover, "mode") == "file" then b.cover_file = f.cover end
    end
    return b
end

function Fixes.coverFile(file)
    local f = Fixes.get(file)
    if f and f.cover and lfs.attributes(f.cover, "mode") == "file" then return f.cover end
end

-- ---------- 3. covers for books finished elsewhere ----------

function Fixes.fableCover(key)
    local p = Store.DIR .. "/covers/fable-" .. key .. ".jpg"
    if lfs.attributes(p, "mode") == "file" then return p end
end

-- while online: find up to `limit` missing covers. Books with no cover anywhere
-- are tried again after a week.
function Fixes.fetchFableCovers(limit)
    limit = limit or 8
    local ok, Finished = pcall(require, "lifeops/finished")
    if not ok then return 0 end
    local Lookup = require("lifeops/booklookup")
    local tried = Store.read("fable-covers", {})
    local now, got, asked = os.time(), 0, 0
    for _, b in ipairs(Finished.books()) do
        if asked >= limit then break end
        if not Fixes.fableCover(b.key) and (not tried[b.key] or now - tried[b.key] > 7 * 86400) then
            asked = asked + 1
            tried[b.key] = now
            local found = Lookup.search(b.title, b.author, 1)
            if found[1] and Lookup.cover(found[1].id, Store.DIR .. "/covers/fable-" .. b.key .. ".jpg", "M") then
                got = got + 1
            end
        end
    end
    Store.write("fable-covers", tried)
    return got
end

return Fixes
