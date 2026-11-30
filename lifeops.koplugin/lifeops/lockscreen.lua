--[[
The lock screen ("The Reading Room" front page), drawn into an image just
before the Kindle sleeps. Layout follows the final design at 632x840, scaled
to the real screen (1264x1680 on the Paperwhite = exactly 2x).

  masthead · two books side by side · word of the day · week dots + streak + goal
]]
local Blitbuffer = require("ffi/blitbuffer")
local DocSettings = require("docsettings")
local Font = require("ui/font")
local ImageWidget = require("ui/widget/imagewidget")
local ReadHistory = require("readhistory")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local Screen = require("device").screen
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Core = require("lifeops/core")
local LocalStats = require("lifeops/localstats")
local Store = require("lifeops/store")

local Lock = {}

local BLACK = Blitbuffer.COLOR_BLACK
local WHITE = Blitbuffer.COLOR_WHITE
local GREY = Blitbuffer.gray(10 / 15)   -- #555
local TRACK = Blitbuffer.gray(2 / 15)   -- #ddd
local COVER_BG = Blitbuffer.gray(10 / 15)

-- design px -> screen px
local K
local function px(v) return math.floor(v * K + 0.5) end
-- a face whose rendered size is `design` px on the design canvas
local function face(file, design, fallback)
    local size = px(design) / (Screen:scaleBySize(1000) / 1000)
    return Font:getFace(file, size) or Font:getFace(fallback or "cfont", size)
end

local F = {}
local function fonts()
    F.kick = face("DMSans-SemiBold.ttf", 10, "ffont")
    F.small = face("DMSans-Regular.ttf", 11, "ffont")
    F.num = face("DMSans-SemiBold.ttf", 16, "ffont")
    F.day = face("DMSans-Medium.ttf", 10, "ffont")
    F.mast = face("CormorantGaramond-SemiBold.ttf", 46)
    F.title = face("CormorantGaramond-SemiBold.ttf", 24)
    F.word = face("CormorantGaramond-SemiBold.ttf", 30)
    F.cover = face("CormorantGaramond-SemiBold.ttf", 22)
    F.ital = face("PlayfairDisplay-Italic.ttf", 13)
    F.def = face("CormorantGaramond-Regular.ttf", 17)
end

-- text helpers: draw, return width
local function draw(bb, t, f, x, y, color, max_w)
    local w = TextWidget:new{ text = t, face = f, fgcolor = color or BLACK, max_width = max_w, padding = 0 }
    local sz = w:getSize()
    w:paintTo(bb, x, y)
    w:free()
    return sz.w, sz.h
end
local function width(t, f)
    local w = TextWidget:new{ text = t, face = f, padding = 0 }
    local v = w:getSize().w
    w:free()
    return v
end
-- small caps label with letter spacing, like the design's kickers
local function kicker(bb, t, x, y, color, f)
    f = f or F.kick
    local cx = x
    for ch in t:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local w = draw(bb, ch, f, cx, y, color)
        cx = cx + w + px(1.4)
    end
    return cx - x
end
local function para(bb, t, f, x, y, w, color, align, max_lines)
    local tb = TextBoxWidget:new{ text = t, face = f, width = w, fgcolor = color or BLACK,
        alignment = align or "left", line_height = 0.05 }
    local h = tb:getSize().h
    if max_lines and tb.line_height_px and h > tb.line_height_px * max_lines then
        tb:free()
        tb = TextBoxWidget:new{ text = t, face = f, width = w, fgcolor = color or BLACK,
            alignment = align or "left", line_height = 0.05, height = tb.line_height_px * max_lines }
        h = tb.line_height_px * max_lines
    end
    tb:paintTo(bb, x, y)
    tb:free()
    return h
end
local function paraHeight(t, f, w, max_lines)
    local tb = TextBoxWidget:new{ text = t, face = f, width = w, line_height = 0.05 }
    local h = tb:getSize().h
    local lh = tb.line_height_px or h
    tb:free()
    return math.min(h, lh * (max_lines or 99))
end
local function hline(bb, x, y, w, t) bb:paintRect(x, y, w, t or math.max(1, px(0.5)), BLACK) end

-- ---------- data ----------

local function currentBooks()
    local out = {}
    ReadHistory:reload()
    for _, item in ipairs(ReadHistory.hist or {}) do
        if #out >= 2 then break end
        local file = item.file
        if file and not file:find("/lifeops/edition/", 1, true) and lfs.attributes(file, "mode") == "file" and DocSettings:hasSidecarFile(file) then
            local ok, ds = pcall(DocSettings.open, DocSettings, file)
            if ok and ds then
                local summary = ds:readSetting("summary") or {}
                local pct = ds:readSetting("percent_finished") or 0
                if summary.status ~= "complete" and summary.status ~= "abandoned" and pct < 0.995 then
                    local props = ds:readSetting("doc_props") or {}
                    local md5 = ds:readSetting("partial_md5_checksum")
                    local pages = ds:readSetting("doc_pages")
                    table.insert(out, require("lifeops/fixes").apply({
                        file = file, md5 = md5,
                        title = props.title or file:match("([^/]+)%.%w+$"),
                        author = require("lifeops/library").niceName((Core.splitAuthors(props.authors)[1]) or ""),
                        pct = pct, pages = pages,
                        page = pages and math.max(1, math.floor(pct * pages + 0.5)) or nil,
                        cover = require("lifeops/fixes").coverFile(file) or (md5 and (Store.DIR .. "/covers/" .. md5 .. ".png")) or nil,
                        chapter = md5 and (Store.read("chapters", {})[md5]) or nil,
                    }))
                end
            end
        end
    end
    return out
end

Lock.currentBooks = currentBooks

local function wordOfDay(now)
    local today = Store.read("today-morning", {})
    if today.word_of_the_day and today.date == Core.logicalDate(now) then return today.word_of_the_day end
    for _, part in ipairs({ "daytime", "night" }) do
        local t = Store.read("today-" .. part, {})
        if t.word_of_the_day and t.date == Core.logicalDate(now) then return t.word_of_the_day end
    end
    -- yesterday's is better than nothing on a morning before the first sync
    if today.word_of_the_day then return today.word_of_the_day end
end

-- ---------- pieces ----------

local function masthead(bb, x, y, w, now)
    local t = os.date("*t", now)
    local yday = tonumber(os.date("%j", now))
    kicker(bb, "TESSA'S EDITION", x, y, GREY)
    local right = "VOL. I · NO. " .. yday
    kicker(bb, right, x + w - (width(right, F.kick) + px(1.4) * #right), y, GREY)
    y = y + px(16)
    local mw = width("The Reading Room", F.mast)
    local _, mh = draw(bb, "The Reading Room", F.mast, x + math.floor((w - mw) / 2), y)
    y = y + mh + px(4)
    hline(bb, x, y, w)
    y = y + px(5)
    local date = os.date("%A %d %B %Y", now):upper():gsub(" 0", " ")
    kicker(bb, date, x, y)
    kicker(bb, "LONDON", x + w - (width("LONDON", F.kick) + px(1.4) * 6), y)
    y = y + px(14)
    hline(bb, x, y, w)
    hline(bb, x, y + px(2.5), w)
    return y + px(4)
end

local cover_rects = {} -- real cover images, kept the right way round at night
local function cover(bb, b, x, y, w, h)
    local drawn = false
    if b.cover and lfs.attributes(b.cover, "mode") == "file" then
        local ok = pcall(function()
            local img = ImageWidget:new{ file = b.cover, width = w, height = h, scale_factor = 0, file_do_cache = false }
            local sz = img:getSize()
            local ix, iy = x, y + (h - sz.h)
            img:paintTo(bb, ix, iy)
            table.insert(cover_rects, { ix, iy, sz.w, sz.h })
            bb:paintBorder(ix, iy, sz.w, sz.h, math.max(1, px(0.5)), BLACK)
            img:free()
        end)
        drawn = ok
    end
    if not drawn then -- a plain cover with the title, like the mockups
        bb:paintRect(x, y, w, h, COVER_BG)
        bb:paintBorder(x, y, w, h, math.max(1, px(0.5)), BLACK)
        para(bb, b.title, F.cover, x + px(10), y + h - px(70), w - px(20), WHITE)
    end
end

local function book(bb, b, label, x, y, w, cover_w)
    kicker(bb, label, x, y)
    y = y + px(20)
    local cw = cover_w
    local ch = math.floor(cw * 1.5)
    cover(bb, b, x, y, cw, ch)
    y = y + ch + px(10)
    y = y + para(bb, b.title, F.title, x, y, w, BLACK, "left", 2) + px(6)
    local aw, sh = draw(bb, b.author, F.ital, x, y, GREY, w)
    if b.chapter and b.chapter ~= "" and aw < w - px(40) then
        local sep = "  ·  " .. b.chapter
        draw(bb, sep, F.small, x + aw, y + math.floor((sh - px(14)) / 2), GREY, w - aw)
    end
    y = y + sh + px(10)
    bb:paintRect(x, y, w, px(3), TRACK)
    bb:paintRect(x, y, math.floor(w * math.min(1, b.pct or 0)), px(3), BLACK)
    y = y + px(9)
    if b.page and b.pages then draw(bb, string.format("Page %d of %d", b.page, b.pages), F.small, x, y, GREY) end
    local p = math.floor((b.pct or 0) * 100 + 0.5) .. "%"
    draw(bb, p, F.small, x + w - width(p, F.small), y, GREY)
end

local function word(bb, wd, x, y, w)
    hline(bb, x, y, w)
    y = y + px(10)
    kicker(bb, "WORD OF THE DAY", x, y)
    y = y + px(18)
    local ww, wh = draw(bb, wd.word:sub(1, 1):upper() .. wd.word:sub(2), F.word, x, y)
    local gap = px(18)
    para(bb, wd.definition or "", F.def, x + ww + gap, y + px(6), w - ww - gap, GREY, "left", 2)
    return y + wh + px(6)
end

local function statbar(bb, x, y, w, dots, streak, goal)
    hline(bb, x, y, w)
    y = y + px(14)
    -- week dots
    local letters = { "M", "T", "W", "T", "F", "S", "S" }
    local d = px(14)
    for i, dot in ipairs(dots) do
        local cx = x + (i - 1) * (d + px(10))
        if dot.read then
            bb:paintCircle(cx + d / 2, y + d / 2, d / 2, BLACK)
        else
            bb:paintCircle(cx + d / 2, y + d / 2, d / 2, BLACK, math.max(2, px(1.5)))
        end
        local lw = width(letters[i], F.day)
        draw(bb, letters[i], F.day, cx + math.floor((d - lw) / 2), y + d + px(5), GREY)
    end
    -- numbers, right-aligned
    local items = { { tostring(streak), "day streak" } }
    if goal and goal.target then
        table.insert(items, { goal.finished .. "/" .. goal.target, "books this year" })
    elseif goal then
        table.insert(items, { tostring(goal.finished), "books this year" })
    end
    local rx = x + w
    for i = #items, 1, -1 do
        local n, l = items[i][1], items[i][2]
        local colw = math.max(width(n, F.num), width(l, F.small))
        draw(bb, n, F.num, rx - width(n, F.num), y - px(2))
        draw(bb, l, F.small, rx - width(l, F.small), y + px(18), GREY)
        rx = rx - colw - px(26)
    end
end

-- ---------- the page ----------

function Lock.render()
    local W, H = Screen:getWidth(), Screen:getHeight()
    K = W / 632
    fonts()
    local now = os.time()
    local bb = Blitbuffer.new(W, H, Screen.bb:getType())
    bb:fill(WHITE)
    cover_rects = {}

    local x, w = px(24), W - px(48)
    local y = masthead(bb, x, px(22), w, now) + px(16)

    local books = currentBooks()
    local per_day = LocalStats.perDay(400)
    local stats = Store.read("stats", {})
    local wd = wordOfDay(now)

    -- bottom-up: stat bar, then word of the day, books fill what's left
    local bar_h = px(14 + 14 + 5 + 14)
    local bar_y = H - px(18) - bar_h
    local word_y
    if wd and wd.word then word_y = bar_y - px(16) - px(10 + 18 + 36 + 6) end
    local books_bottom = (word_y or bar_y) - px(16)

    local colw = math.floor((w - px(22) - 1) / 2)
    -- the text under each cover: kicker, gap, title (1-2 lines), author, bar, page line
    local title_h = 0
    for i = 1, math.min(2, #books) do title_h = math.max(title_h, paraHeight(books[i].title, F.title, colw, 2)) end
    local under = px(20) + px(10) + title_h + px(6) + px(20) + px(10) + px(3) + px(9) + px(16)
    local cover_w = math.min(colw, math.floor((books_bottom - y - under) / 1.5))
    if books[1] then book(bb, books[1], "NOW READING", x, y, colw, cover_w) end
    if books[2] then
        bb:paintRect(x + colw + px(11), y, math.max(1, px(0.5)), books_bottom - y, BLACK)
        book(bb, books[2], "ALSO ON THE NIGHTSTAND", x + colw + px(22), y, colw, cover_w)
    end
    if not books[1] then
        para(bb, "Pick a book from your library.", F.title, x, y + px(120), w, GREY, "center")
    end

    if word_y then word(bb, wd, x, word_y, w) end
    statbar(bb, x, bar_y, w, LocalStats.weekDots(per_day, now),
        (stats.streak_days and stats.date == os.date("%Y-%m-%d", now)) and stats.streak_days or LocalStats.streak(per_day, now),
        stats.goal)
    -- KOReader flips images drawn while night mode is on; put the covers back
    if Screen.night_mode then
        for _, r in ipairs(cover_rects) do bb:invertRect(r[1], r[2], r[3], r[4]) end
    end
    -- after 9 PM the lock screen goes dark (L6_Night), covers stay as they are
    if Core.part(now) == "night" and G_reader_settings:nilOrTrue("lifeops_dark_night") then
        bb:invertRect(0, 0, W, H)
        for _, r in ipairs(cover_rects) do bb:invertRect(r[1], r[2], r[3], r[4]) end
    end
    return bb
end

-- Save a small copy of the open book's cover for the lock and home screens
function Lock.saveCover(ui)
    local ok, err = pcall(function()
        local md5 = ui.doc_settings and ui.doc_settings:readSetting("partial_md5_checksum")
        if not md5 then return end
        local dir = Store.DIR .. "/covers"
        local path = dir .. "/" .. md5 .. ".png"
        if lfs.attributes(path, "mode") == "file" then return end
        if lfs.attributes(Store.DIR, "mode") ~= "directory" then lfs.mkdir(Store.DIR) end
        if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
        local img = ui.document:getCoverPageImage()
        if not img then return end
        local RenderImage = require("ui/renderimage")
        local tw = 560
        local th = math.floor(img:getHeight() * tw / img:getWidth())
        local small = RenderImage:scaleBlitBuffer(img, tw, th, true)
        small:writePNG(path)
        small:free()
    end)
    if not ok then logger.warn("LifeOps: cover not saved", err) end
end

return Lock
