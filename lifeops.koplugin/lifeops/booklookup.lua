--[[
Open Library (openlibrary.org): free, no account or key. Used to find covers
for books finished elsewhere and to offer the right cover when Calibre's
metadata download picked the wrong one. Only titles and authors are sent.

  Lookup.search(title, author, n) -> { { id = cover_id, title, author, year }, ... }
  Lookup.cover(id, dest, size)     -> true when the image was saved to dest
]]
local http = require("socket.http")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socket = require("socket")
local socketutil = require("socketutil")

local Lookup = {}

local function enc(s)
    return (tostring(s or ""):gsub("[^%w%-%._~ ]", function(c) return string.format("%%%02X", c:byte()) end):gsub(" ", "+"))
end

-- GET, following redirects by hand (the cover server sends you on to archive.org)
local function get(url, hops)
    hops = hops or 0
    local sink = {}
    socketutil:set_timeout(10, 30)
    local code, headers = socket.skip(1, http.request{
        url = url, sink = ltn12.sink.table(sink), redirect = false,
        headers = { ["User-Agent"] = "KOReader LifeOps plugin" },
    })
    socketutil:reset_timeout()
    if (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) and headers and hops < 4 then
        local loc = headers.location or headers.Location
        if loc then
            if loc:sub(1, 1) == "/" then loc = url:match("^(https?://[^/]+)") .. loc end
            return get(loc, hops + 1)
        end
    end
    if code ~= 200 then return nil, code end
    return table.concat(sink)
end
Lookup._get = get

function Lookup.search(title, author, n)
    n = n or 6
    local q = "https://openlibrary.org/search.json?fields=title,author_name,cover_i,first_publish_year&limit=" .. (n * 3)
        .. "&title=" .. enc(title)
    if author and author ~= "" then q = q .. "&author=" .. enc(author) end
    local body = get(q)
    if not body then return {} end
    local ok, d = pcall(rapidjson.decode, body)
    if not ok or type(d) ~= "table" or type(d.docs) ~= "table" then return {} end
    local out, seen = {}, {}
    for _, doc in ipairs(d.docs) do
        local id = tonumber(doc.cover_i)
        if id and not seen[id] then
            seen[id] = true
            table.insert(out, {
                id = id,
                title = type(doc.title) == "string" and doc.title or nil,
                author = type(doc.author_name) == "table" and doc.author_name[1] or nil,
                year = tonumber(doc.first_publish_year),
            })
            if #out >= n then break end
        end
    end
    -- no luck with the author too? try the title alone
    if #out == 0 and author and author ~= "" then return Lookup.search(title, nil, n) end
    return out
end

function Lookup.cover(id, dest, size)
    local data = get("https://covers.openlibrary.org/b/id/" .. tostring(id) .. "-" .. (size or "M") .. ".jpg?default=false")
    -- a real cover is a JPEG of some size; tiny replies are "no image"
    if not data or #data < 1500 or data:sub(1, 2) ~= "\255\216" then return false end
    local dir = dest:match("^(.*)/[^/]+$")
    if dir then require("lifeops/updater")._mkdirs(dir) end
    local f = io.open(dest, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

return Lookup
