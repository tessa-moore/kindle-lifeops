--[[
The book list for the home screen: every book under the home folder, with
title, author, series, genres (Calibre tags), status and when it was last
opened. Metadata comes from Calibre's metadata file when the book was sent
from Calibre, else KOReader's cover-browser cache, else the file name.
]]
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local lfs = require("libs/libkoreader-lfs")
local rapidjson = require("rapidjson")
local logger = require("logger")

local Library = {}

local EXT = { epub = true, kepub = true, azw3 = true, azw = true, mobi = true, pdf = true, fb2 = true, cbz = true, txt = false }

local function homeDir()
    local h = G_reader_settings:readSetting("home_dir")
    if h and lfs.attributes(h, "mode") == "directory" then return h end
    return (require("device").home_dir) or "/mnt/us/documents"
end

local function walk(dir, out, depth)
    if depth > 6 then return end
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
            local p = dir .. "/" .. name
            local mode = lfs.attributes(p, "mode")
            if mode == "directory" then
                walk(p, out, depth + 1)
            elseif mode == "file" then
                local ext = name:match("%.([%w]+)$")
                if ext and EXT[ext:lower()] then table.insert(out, p) end
            end
        end
    end
end

-- Calibre's metadata file(s): books keyed by full path
local function calibreMeta(dirs)
    local by_path = {}
    for _, dir in ipairs(dirs) do
        for _, fname in ipairs({ "metadata.calibre", ".metadata.calibre" }) do
            local f = io.open(dir .. "/" .. fname, "r")
            if f then
                local ok, list = pcall(rapidjson.decode, f:read("*a"))
                f:close()
                if ok and type(list) == "table" then
                    for _, b in ipairs(list) do
                        if b.lpath then by_path[dir .. "/" .. b.lpath] = b end
                    end
                end
            end
        end
    end
    return by_path
end

local function bim()
    local ok, m = pcall(require, "bookinfomanager")
    return ok and m or nil
end

-- "Bailey, Tessa" -> "Tessa Bailey"
function Library.niceName(a)
    if type(a) ~= "string" then return "" end
    local last, first = a:match("^%s*([^,]+),%s*(.+)$")
    if last and not first:match(",") then return first .. " " .. last end
    return a
end

local function str(v) if v == nil or v == rapidjson.null then return nil end return v end

function Library.load()
    local files = {}
    local home = homeDir()
    pcall(walk, home, files, 0)

    local dirs = { home }
    local inbox = G_reader_settings:readSetting("inbox_dir")
    if inbox and inbox ~= home then table.insert(dirs, inbox) end
    local cal = calibreMeta(dirs)
    local BIM = bim()

    local opened = {}
    ReadHistory:reload()
    for i, h in ipairs(ReadHistory.hist or {}) do opened[h.file] = h.time or (10 ^ 10 - i) end

    local books, missing_covers = {}, {}
    for _, file in ipairs(files) do
        local b = { file = file, added = lfs.attributes(file, "modification") or 0, last_open = opened[file] }
        local c = cal[file]
        local info = BIM and BIM:getBookInfo(file, false) or nil
        if c then
            b.title = str(c.title)
            b.authors = type(c.authors) == "table" and c.authors or {}
            b.series = str(c.series)
            b.series_index = tonumber(str(c.series_index))
            b.tags = type(c.tags) == "table" and c.tags or {}
            b.description = str(c.comments)
            b.pubdate = str(c.pubdate)
        end
        if info and info.has_meta then
            b.title = b.title or info.title
            if not b.authors or #b.authors == 0 then
                b.authors = {}
                for a in tostring(info.authors or ""):gmatch("[^\n]+") do table.insert(b.authors, a) end
            end
            b.series = b.series or info.series
            b.series_index = b.series_index or tonumber(info.series_index)
            b.description = b.description or info.description
            b.pages_meta = tonumber(info.pages)
        end
        b.title = b.title or file:match("([^/]+)%.%w+$")
        b.authors = b.authors or {}
        for i, a in ipairs(b.authors) do b.authors[i] = Library.niceName(a) end
        b.author = b.authors[1] or ""
        pcall(function() require("lifeops/fixes").apply(b) end)
        b.tags = b.tags or {}
        if not info or info.cover_fetched ~= "Y" then
            table.insert(missing_covers, { filepath = file, cover_specs = { max_cover_w = 300, max_cover_h = 450 } })
        end
        -- status from the sidecar (only books that were ever opened have one)
        b.status = "new"
        if DocSettings:hasSidecarFile(file) then
            local ok, ds = pcall(DocSettings.open, DocSettings, file)
            if ok and ds then
                local s = ds:readSetting("summary") or {}
                b.pct = ds:readSetting("percent_finished") or 0
                b.pages = ds:readSetting("doc_pages")
                b.md5 = ds:readSetting("partial_md5_checksum")
                b.status = s.status or (b.pct >= 0.995 and "complete") or (b.pct > 0 and "reading") or "new"
            end
        end
        -- finished elsewhere (her Fable "Finished" list): counts as read here too
        if b.status == "new" then
            local ok, Fable = pcall(require, "lifeops/finished")
            if ok and Fable.match(b.title, b.authors) then b.status = "complete"; b.fable = true end
        end
        table.insert(books, b)
    end
    if BIM and #missing_covers > 0 then
        pcall(BIM.extractInBackground, BIM, missing_covers)
    end
    return books, #missing_covers
end

-- a cover image from a file (her chosen cover, a Fable-book cover), kept in memory
local img_cache = {}
function Library.imageFile(path)
    if not path then return nil end
    if img_cache[path] then return img_cache[path] end
    local ok, img = pcall(function() return require("ui/renderimage"):renderImageFile(path, false) end)
    if ok and img then img_cache[path] = img; return img end
end

function Library.cover(file)
    local mine = require("lifeops/fixes").coverFile(file)
    if mine then
        local img = Library.imageFile(mine)
        if img then return img end
    end
    local BIM = bim()
    if not BIM then return nil end
    local ok, info = pcall(BIM.getBookInfo, BIM, file, true)
    if ok and info and info.cover_bb then return info.cover_bb end
end

-- ---------- views ----------

local function byRecent(a, b)
    if (a.last_open or 0) ~= (b.last_open or 0) then return (a.last_open or 0) > (b.last_open or 0) end
    return a.added > b.added
end
local function byTitle(a, b) return (a.title or ""):lower() < (b.title or ""):lower() end
local function bySeries(a, b)
    if (a.series or "") ~= (b.series or "") then return (a.series or ""):lower() < (b.series or ""):lower() end
    return (a.series_index or 999) < (b.series_index or 999)
end

function Library.view(books, tab, group)
    local out = {}
    if tab == "recent" then
        for _, b in ipairs(books) do table.insert(out, b) end
        table.sort(out, byRecent)
    elseif tab == "read" then
        for _, b in ipairs(books) do if b.status == "complete" then table.insert(out, b) end end
        table.sort(out, byRecent)
    elseif tab == "unread" then
        for _, b in ipairs(books) do if b.status == "new" then table.insert(out, b) end end
        table.sort(out, function(a, b2) if a.author ~= b2.author then return a.author < b2.author end return bySeries(a, b2) end)
    elseif group then -- books in one genre / series / author
        for _, b in ipairs(books) do
            local hit = (tab == "series" and b.series == group) or (tab == "authors" and b.author == group)
            if tab == "genres" then for _, t in ipairs(b.tags) do if t == group then hit = true end end end
            if hit then table.insert(out, b) end
        end
        table.sort(out, tab == "genres" and byTitle or bySeries)
    end
    return out
end

-- list of { name, count, unread } for the Genres / Series / Authors tabs
function Library.groups(books, tab)
    local m = {}
    for _, b in ipairs(books) do
        local keys = {}
        if tab == "series" and b.series then keys = { b.series }
        elseif tab == "authors" and b.author ~= "" then keys = { b.author }
        elseif tab == "genres" then keys = b.tags end
        for _, k in ipairs(keys) do
            m[k] = m[k] or { name = k, count = 0, unread = 0 }
            m[k].count = m[k].count + 1
            if b.status == "new" then m[k].unread = m[k].unread + 1 end
        end
    end
    local list = {}
    for _, g in pairs(m) do table.insert(list, g) end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    return list
end

return Library
