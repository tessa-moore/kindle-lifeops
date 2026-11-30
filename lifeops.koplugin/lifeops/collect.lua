--[[
Reads what the Kindle knows: KOReader's statistics database (page views) and
each book's sidecar (status, progress, highlights). Read-only.
]]
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Collect = {}

local DB = DataStorage:getSettingsDir() .. "/statistics.sqlite3"

local function cell(v) if v == nil then return nil end return v end

-- book rows from the statistics db, keyed by md5
local function statBooks(conn)
    local out = {}
    local res = conn:exec("SELECT id, title, authors, md5, pages, series, language, last_open FROM book;")
    if not res then return out, {} end
    local by_id = {}
    for i = 1, #res[1] do
        local md5 = cell(res[4][i])
        local title = tostring(res[2][i] or "")
        -- articles from the Daily Edition are opened in the reader too; they aren't books
        if md5 and md5 ~= "" and not title:find("^The Daily Edition ·") then
            local b = { id = tonumber(res[1][i]), title = require("lifeops/fixes").clean(res[2][i]), authors = res[3][i], md5 = md5,
                total_pages = tonumber(res[5][i]), series = res[6][i] ~= "N/A" and res[6][i] or nil,
                language = res[7][i] ~= "N/A" and res[7][i] or nil, last_open = tonumber(res[8][i]) }
            out[md5] = b
            by_id[b.id] = md5
        end
    end
    return out, by_id
end

-- page views since `since` (unix), grouped by md5
local function statRows(conn, by_id, since)
    local rows = {}
    local stmt = conn:prepare("SELECT id_book, page, start_time, duration FROM page_stat_data WHERE start_time >= ?;")
    stmt:reset():bind(math.floor(since))
    local row = stmt:step()
    while row do
        local md5 = by_id[tonumber(row[1])]
        if md5 then
            rows[md5] = rows[md5] or {}
            table.insert(rows[md5], { page = tonumber(row[2]), start_time = tonumber(row[3]), duration = tonumber(row[4]) })
        end
        row = stmt:step()
    end
    stmt:close()
    return rows
end

-- sidecar info for every book in history
local function sidecars(since_local)
    local books, highlights = {}, {}
    ReadHistory:reload()
    for _, item in ipairs(ReadHistory.hist or {}) do
        local file = item.file
        if file and not file:find("/lifeops/edition/", 1, true) and lfs.attributes(file, "mode") == "file" and DocSettings:hasSidecarFile(file) then
            local ok, ds = pcall(DocSettings.open, DocSettings, file)
            if ok and ds then
                local md5 = ds:readSetting("partial_md5_checksum")
                local props = ds:readSetting("doc_props") or {}
                local summary = ds:readSetting("summary") or {}
                local pct = ds:readSetting("percent_finished")
                local pages = ds:readSetting("doc_pages")
                if md5 then
                    books[md5] = {
                        md5 = md5, title = (function()
                            local F = require("lifeops/fixes")
                            local f = F.get(file)
                            return (f and f.title) or F.clean(props.title)
                        end)(), authors = (function()
                            local f = require("lifeops/fixes").get(file)
                            return (f and f.author) or props.authors
                        end)(), series = props.series,
                        series_index = props.series_index, language = props.language,
                        total_pages = pages, percent = pct,
                        current_page = (pct and pages) and math.floor(pct * pages + 0.5) or nil,
                        status = summary.status or (pct and pct >= 0.999 and "complete") or "reading",
                        last_open = item.time,
                    }
                    for _, a in ipairs(ds:readSetting("annotations") or {}) do
                        if a.text and a.text ~= "" and a.pos0 and (a.datetime or "") >= since_local then
                            table.insert(highlights, { md5 = md5, text = a.text, note = a.note,
                                chapter = a.chapter, page = a.pageno, datetime = a.datetime })
                        end
                    end
                end
            end
        end
    end
    return books, highlights
end

-- Everything for one kindle-sync call. `since` = unix seconds.
function Collect.gather(since)
    local books, stat_rows, highlights = {}, {}, {}
    local side, hl = sidecars(os.date("%Y-%m-%d %H:%M:%S", since))
    highlights = hl
    if lfs.attributes(DB, "mode") == "file" then
        local ok, err = pcall(function()
            local conn = SQ3.open(DB)
            local sbooks, by_id = statBooks(conn)
            stat_rows = statRows(conn, by_id, since)
            conn:close()
            -- sidecar wins; stats db fills books that no longer have a sidecar
            for md5, b in pairs(sbooks) do
                if not side[md5] then side[md5] = b
                else
                    local s = side[md5]
                    s.title = s.title or b.title
                    s.authors = s.authors or b.authors
                    s.total_pages = s.total_pages or b.total_pages
                    s.last_open = math.max(s.last_open or 0, b.last_open or 0)
                end
            end
        end)
        if not ok then logger.warn("LifeOps: could not read statistics", err) end
    end
    for _, b in pairs(side) do table.insert(books, b) end
    return books, stat_rows, highlights
end

return Collect
