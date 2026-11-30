--[[
The home screen ("The Reading Room"), full screen over KOReader's file browser.

  masthead + search · two current reads · three stat cards ·
  tabs: Recent  Genres  Series  Authors  Read  Unread · 5-across cover grid · pager

Tap a cover to open it. Swipe left/right (or the ‹ › arrows) to page.
Long-press the masthead for KOReader's file browser.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local logger = require("logger")

local Library = require("lifeops/library")
local LocalStats = require("lifeops/localstats")
local Lock = require("lifeops/lockscreen")
local Store = require("lifeops/store")

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local GREY = Blitbuffer.gray(10 / 15)   -- #555
local MID = Blitbuffer.gray(7 / 15)     -- #888
local LIGHT = Blitbuffer.gray(4 / 15)   -- #bbb
local TRACK = Blitbuffer.gray(2 / 15)   -- #ddd
local COVER_BG = { Blitbuffer.gray(2 / 15), Blitbuffer.gray(10 / 15), Blitbuffer.gray(4 / 15), Blitbuffer.gray(13 / 15) }

local TABS = { { "recent", "Recent" }, { "genres", "Genres" }, { "series", "Series" }, { "authors", "Authors" },
    { "read", "Read" }, { "unread", "Unread" } }

local K = 2
local function px(v) return math.floor(v * K + 0.5) end
local function face(file, design, fallback)
    local size = px(design) / (Screen:scaleBySize(1000) / 1000)
    return Font:getFace(file, size) or Font:getFace(fallback or "cfont", size)
end

local Home = InputContainer:extend{
    name = "lifeops_home",
    covers_fullscreen = true,
    tab = "recent",
    page = 1,
    group = nil,
}

function Home:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    K = W / 632
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.F = {
        mast = face("CormorantGaramond-Medium.ttf", 36),
        title = face("CormorantGaramond-Medium.ttf", 22),
        cover = face("CormorantGaramond-SemiBold.ttf", 13),
        coverbig = face("CormorantGaramond-SemiBold.ttf", 16),
        row = face("CormorantGaramond-Medium.ttf", 21),
        ital = face("PlayfairDisplay-Italic.ttf", 12),
        legend = face("PlayfairDisplay-Italic.ttf", 12),
        num = face("DMSans-SemiBold.ttf", 16, "ffont"),
        small = face("DMSans-Regular.ttf", 11, "ffont"),
        tab = face("DMSans-Regular.ttf", 13, "ffont"),
        tabon = face("DMSans-SemiBold.ttf", 13, "ffont"),
        badge = face("DMSans-SemiBold.ttf", 10, "ffont"),
        arrow = face("DMSans-Medium.ttf", 18, "ffont"),
    }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self:reload()
end

function Home:reload()
    local ok, books, missing = pcall(Library.load)
    self.books = ok and books or {}
    if not ok then logger.err("LifeOps home: library", books) end
    if ok and missing and missing > 0 and not self._cover_retry then
        -- covers are being extracted in the background; redraw when they're ready
        self._cover_retry = true
        UIManager:scheduleIn(10, function() if self.shown then self._cover_retry = false; self:refresh() end end)
    end
    self:render()
end

function Home:refresh(full)
    self:render()
    UIManager:setDirty(self, full and "full" or "ui")
end

-- ---------- drawing helpers ----------

function Home:text(t, f, x, y, color, max_w)
    local w = TextWidget:new{ text = t, face = f, fgcolor = color or BLACK, max_width = max_w, padding = 0 }
    local sz = w:getSize()
    w:paintTo(self.bb, x, y)
    w:free()
    return sz.w, sz.h
end
function Home:width(t, f)
    local w = TextWidget:new{ text = t, face = f, padding = 0 }
    local v = w:getSize().w
    w:free()
    return v
end
function Home:para(t, f, x, y, w, color, lines)
    local tb = TextBoxWidget:new{ text = t, face = f, width = w, fgcolor = color or BLACK, line_height = 0.02 }
    local lh = tb.line_height_px
    local h = tb:getSize().h
    if lines and lh and h > lh * lines then
        tb:free()
        tb = TextBoxWidget:new{ text = t, face = f, width = w, fgcolor = color or BLACK, line_height = 0.02, height = lh * lines }
        h = lh * lines
    end
    tb:paintTo(self.bb, x, y)
    tb:free()
    return h
end
function Home:hit(x, y, w, h, fn) table.insert(self.hits, { x = x, y = y, w = w, h = h, fn = fn }) end

-- a cover image (or a plain one with the title) fitted into w x h
function Home:cover(b, x, y, w, h, big, idx)
    local cbb = b.file and Library.cover(b.file)
    if cbb then
        local cw, ch = cbb:getWidth(), cbb:getHeight()
        local s = math.min(w / cw, h / ch)
        local sw, sh = math.max(1, math.floor(cw * s)), math.max(1, math.floor(ch * s))
        local scaled = RenderImage:scaleBlitBuffer(cbb, sw, sh, true)
        -- in night mode the whole screen is flipped; flip covers first so they still look like covers
        if G_reader_settings:isTrue("night_mode") then scaled:invertRect(0, 0, sw, sh) end
        local ix, iy = x + math.floor((w - sw) / 2), y + (h - sh)
        self.bb:blitFrom(scaled, ix, iy, 0, 0, sw, sh)
        self.bb:paintBorder(ix, iy, sw, sh, math.max(1, px(0.5)), big and BLACK or MID)
        scaled:free()
    else
        local bg = COVER_BG[((idx or 1) - 1) % 4 + 1]
        local fg = (bg == COVER_BG[1] or bg == COVER_BG[3]) and BLACK or WHITE
        self.bb:paintRect(x, y, w, h, bg)
        self.bb:paintBorder(x, y, w, h, math.max(1, px(0.5)), big and BLACK or MID)
        local f = big and self.F.coverbig or self.F.cover
        local pad = px(big and 10 or 7)
        local tb = TextBoxWidget:new{ text = b.title or "", face = f, width = w - 2 * pad, fgcolor = fg, line_height = 0 }
        local th = math.min(tb:getSize().h, h - 2 * pad)
        tb:paintTo(self.bb, x + pad, y + h - pad - th)
        tb:free()
    end
end

-- ---------- sections ----------

function Home:masthead(x, y, w)
    local _, h = self:text("The Reading Room", self.F.mast, x, y)
    self:hit(x, y, w - px(100), h, function() self:showMenu() end) -- tap: KOReader's menu; hold: file browser
    self.mast_rect = { x = x, y = y, w = w - px(100), h = h }
    -- search circle
    local d = px(38)
    local cx, cy = x + w - d, y + math.floor((h - d) / 2)
    self.bb:paintBorder(cx, cy, d, d, math.max(1, px(0.5)), MID, math.floor(d / 2))
    local r = px(6)
    local mx, my = math.floor(cx + d / 2 - px(2)), math.floor(cy + d / 2 - px(2))
    self.bb:paintCircle(mx, my, r, BLACK, math.max(2, px(1.2)))
    for k = 0, px(5) do -- the handle, drawn as a short diagonal
        local t = math.max(2, px(1.2))
        self.bb:paintRect(mx + r - px(1) + k, my + r - px(1) + k, t, t, BLACK)
    end
    self:hit(cx, cy, d, d, function() self:search() end)
    -- light circle: a half-filled moon, opens light/dark, brightness and warmth
    local lx = cx - d - px(10)
    self.bb:paintBorder(lx, cy, d, d, math.max(1, px(0.5)), MID, math.floor(d / 2))
    local lr = px(9)
    local ox, oy = math.floor(lx + d / 2), math.floor(cy + d / 2)
    self.bb:paintCircle(ox, oy, lr, BLACK, math.max(2, px(1.2)))
    for dy = -lr, lr do -- fill the right half
        local half = math.floor(math.sqrt(lr * lr - dy * dy))
        if half > 0 then self.bb:paintRect(ox, oy + dy, half, 1, BLACK) end
    end
    self:hit(lx, cy, d, d, function() require("lifeops/light").show(function() self:refresh(true) end) end)
    y = y + h + px(8)
    self.bb:paintRect(x, y, w, math.max(1, px(0.5)), BLACK)
    self.bb:paintRect(x, y + px(2), w, math.max(1, px(0.5)), BLACK)
    return y + px(3)
end

function Home:currentReads(x, y, w, summary)
    local books = Lock.currentBooks()
    local colw = math.floor((w - px(16) - 1) / 2)
    local cw, ch = px(104), px(156)
    for i = 1, 2 do
        local b = books[i]
        local bx = x + (i - 1) * (colw + px(16) + 1)
        if b then
            self:cover({ file = b.file, title = b.title }, bx, y, cw, ch, true, i == 1 and 4 or 2)
            local tx, tw = bx + cw + px(14), colw - cw - px(14)
            local th = self:para(b.title, self.F.title, tx, y + px(2), tw, BLACK, 2)
            self:text(b.author or "", self.F.ital, tx, y + px(2) + th + px(5), GREY, tw)
            -- progress line at the bottom
            local by = y + ch - px(6) - px(5) - px(14)
            self.bb:paintRect(tx, by, tw, px(6), TRACK)
            self.bb:paintRect(tx, by, math.floor(tw * (b.pct or 0)), px(6), BLACK)
            local pct = math.floor((b.pct or 0) * 100 + 0.5)
            local left = (b.pages and b.page) and (b.pages - b.page) or nil
            local line = pct .. "%"
            if left then line = line .. " · " .. left .. " pages" end
            local pace = b.md5 and summary.pace[b.md5]
            if left and pace then
                local mins = math.floor(left * pace / 60 + 0.5)
                line = line .. " · " .. (mins >= 60 and (math.floor(mins / 60) .. "h " .. (mins % 60) .. "m") or (mins .. "m")) .. " left"
            end
            self:text(line, self.F.small, tx, by + px(6) + px(5), GREY, tw)
            self:hit(bx, y, colw, ch, function() self:open(b.file) end)
        end
        if i == 1 then self.bb:paintRect(x + colw + px(8), y, math.max(1, px(0.5)), ch, LIGHT) end
    end
    if not books[1] then self:text("Open a book to see it here.", self.F.ital, x, y + px(60), GREY) end
    return y + ch
end

function Home:showShelf(route)
    local Shelf = require("lifeops/shelf")
    local sh = Shelf:new{ route = route }
    sh.on_close_cb = function() if self.shown then self:reload(); UIManager:setDirty(self, "full") end end
    UIManager:show(sh, "full")
end

function Home:statCards(x, y, w, summary, stats)
    local gap = px(10)
    -- the two three-number cards get more room than the streak card
    local small = math.floor((w - 2 * gap) * 0.26)
    local big = math.floor((w - 2 * gap - small) / 2)
    local widths = { big, big, small }
    local ch = px(58)
    local streak = LocalStats.streak(LocalStats.perDay(400))
    local goal = stats.goal
    local cards = {
        { "Minutes read", { summary.min_today, "today" }, { summary.min_week, "this week" }, { summary.min_month or 0, "this month" } },
        { "Pages read", { summary.pages_today, "today" }, { summary.pages_week, "this week" }, { summary.pages_month or 0, "this month" } },
        { "Streak & goal", { streak, "days" },
            { goal and (goal.target and (goal.finished .. "/" .. goal.target) or tostring(goal.finished)) or "–", "books" } },
    }
    local cx = x
    for i, c in ipairs(cards) do
        local cw = widths[i]
        if i == 3 then cw = x + w - cx end
        local top = y + px(7)
        self.bb:paintBorder(cx, top, cw, ch - px(7), math.max(1, px(0.5)), BLACK, px(10))
        -- legend sitting on the border
        local lw = self:width(c[1], self.F.legend)
        self.bb:paintRect(cx + px(12), top - px(2), lw + px(12), px(5), WHITE)
        self:text(c[1], self.F.legend, cx + px(18), y - px(1))
        -- numbers: left, (middle,) right, with thin dividers between
        local inner_y = top + px(10)
        local cols = #c - 1
        local pad = px(cols == 3 and 9 or 12)
        local inner = cw - 2 * pad
        for k = 1, cols do
            local n, l = tostring(c[k + 1][1]), c[k + 1][2]
            local nw, lwid = self:width(n, self.F.num), self:width(l, self.F.small)
            local nx, lx
            if k == 1 then nx, lx = cx + pad, cx + pad
            elseif k == cols then nx, lx = cx + cw - pad - nw, cx + cw - pad - lwid
            else
                local mid = cx + pad + math.floor(inner / 2)
                nx, lx = mid - math.floor(nw / 2), mid - math.floor(lwid / 2)
            end
            self:text(n, self.F.num, nx, inner_y)
            self:text(l, self.F.small, lx, inner_y + px(19), GREY)
        end
        for k = 1, cols - 1 do
            local dx = cx + pad + math.floor(inner * k / cols)
            if cols == 2 then dx = cx + math.floor(cw / 2) end
            self.bb:paintRect(dx, inner_y + px(2), math.max(1, px(0.5)), px(30), LIGHT)
        end
        cx = cx + cw + gap
    end
    self:hit(x, y, w, ch, function() self:showShelf({ name = "stats" }) end)
    return y + ch
end

function Home:tabs(x, y, w)
    local h = px(34)
    local tw = w / #TABS
    for i, t in ipairs(TABS) do
        local tx = math.floor(x + (i - 1) * tw)
        local on = self.tab == t[1]
        local f = on and self.F.tabon or self.F.tab
        local lw = self:width(t[2], f)
        self:text(t[2], f, tx + math.floor((tw - lw) / 2), y + px(9), on and BLACK or GREY)
        if on then self.bb:paintRect(tx, y + h - px(3), math.floor(tw), px(3), BLACK) end
        self:hit(tx, y, math.floor(tw), h, function()
            self.tab, self.page, self.group = t[1], 1, nil
            self:refresh(true)
        end)
    end
    self.bb:paintRect(x, y + h - math.max(1, px(0.5)), w, math.max(1, px(0.5)), LIGHT)
    return y + h
end

function Home:grid(x, y, w, h, books)
    local cols, gx, gy = 5, px(10), px(14)
    local cw = math.floor((w - (cols - 1) * gx) / cols)
    local ch = math.floor(cw * 1.5)
    local cell_h = ch + px(5) + px(14)
    local rows = math.max(1, math.floor((h + gy) / (cell_h + gy)))
    local per = rows * cols
    self.pages = math.max(1, math.ceil(#books / per))
    self.page = math.min(self.page, self.pages)
    local first = (self.page - 1) * per
    for i = 1, per do
        local b = books[first + i]
        if not b then break end
        local r, c = math.floor((i - 1) / cols), (i - 1) % cols
        local bx, by = x + c * (cw + gx), y + r * (cell_h + gy)
        self:cover(b, bx, by, cw, ch, false, first + i)
        if b.series_index then
            local n = "#" .. (b.series_index % 1 == 0 and string.format("%d", b.series_index) or tostring(b.series_index))
            local nw = self:width(n, self.F.badge) + px(10)
            local bh = px(16)
            local bxx, byy = bx + cw - nw - px(5), by + px(5)
            self.bb:paintRect(bxx, byy, nw, bh, WHITE)
            self.bb:paintBorder(bxx, byy, nw, bh, math.max(1, px(0.5)), BLACK, math.floor(bh / 2))
            self:text(n, self.F.badge, bxx + px(5), byy + px(2))
        end
        if b.status == "complete" then -- a small tick for finished books
            self.bb:paintRect(bx + px(5), by + px(5), px(16), px(16), BLACK)
            self:text("✓", self.F.badge, bx + px(8), by + px(7), WHITE)
        end
        self:text(b.author or "", self.F.small, bx, by + ch + px(5), GREY, cw)
        self:hit(bx, by, cw, cell_h, function() self:showShelf({ name = "book", file = b.file, back = "Library" }) end)
    end
    if #books == 0 then
        local msg = ({ read = "No finished books yet.", unread = "Everything here has been started." })[self.tab]
            or "No books here yet."
        self:text(msg, self.F.ital, x, y + px(20), GREY)
    end
end

function Home:groupList(x, y, w, h, groups)
    local rh = px(48)
    local per = math.max(1, math.floor(h / rh))
    self.pages = math.max(1, math.ceil(#groups / per))
    self.page = math.min(self.page, self.pages)
    local first = (self.page - 1) * per
    for i = 1, per do
        local g = groups[first + i]
        if not g then break end
        local ry = y + (i - 1) * rh
        local meta = g.count .. (g.count == 1 and " book" or " books") .. (g.unread > 0 and (" · " .. g.unread .. " unread") or "")
        local mw = self:width(meta, self.F.small)
        self:text(g.name, self.F.row, x, ry + px(12), BLACK, w - mw - px(40))
        self:text(meta, self.F.small, x + w - mw - px(18), ry + px(17), GREY)
        self:text("›", self.F.arrow, x + w - px(10), ry + px(12), BLACK)
        self.bb:paintRect(x, ry + rh - 1, w, math.max(1, px(0.5)), LIGHT)
        self:hit(x, ry, w, rh, function()
            if self.tab == "series" then self:showShelf({ name = "series", series = g.name })
            elseif self.tab == "authors" then self:showShelf({ name = "author", author = g.name })
            else self.group, self.page = g.name, 1; self:refresh(true) end
        end)
    end
    if #groups == 0 then
        local msg = ({ genres = "Genres come from your Calibre tags.", series = "No series yet.", authors = "No authors yet." })[self.tab]
        self:text(msg, self.F.ital, x, y + px(20), GREY)
    end
end

function Home:pager(x, y, w)
    self.bb:paintRect(x, y, w, math.max(1, px(0.5)), TRACK)
    local ty = y + px(8)
    local label = "Page " .. (self.page or 1) .. " of " .. (self.pages or 1)
    local lw = self:width(label, self.F.small)
    self:text(label, self.F.small, x + math.floor((w - lw) / 2), ty + px(4), GREY)
    self:text("‹", self.F.arrow, x, ty, self.page > 1 and BLACK or LIGHT)
    self:text("›", self.F.arrow, x + w - px(8), ty, self.page < (self.pages or 1) and BLACK or LIGHT)
    self:hit(x, y, px(60), px(34), function() self:turn(-1) end)
    self:hit(x + w - px(60), y, px(60), px(34), function() self:turn(1) end)
end

-- ---------- the page ----------

function Home:render()
    local W, H = Screen:getWidth(), Screen:getHeight()
    if self.bb then self.bb:free() end
    self.bb = Blitbuffer.new(W, H, Screen.bb:getType())
    self.bb:fill(WHITE)
    self.hits = {}
    local ok, err = pcall(function()
        local x, w = px(24), W - px(48)
        local summary = LocalStats.summary()
        local stats = Store.read("stats", {})
        local y = self:masthead(x, px(22), w) + px(16)
        y = self:currentReads(x, y, w, summary) + px(18)
        y = self:statCards(x, y, w, summary, stats) + px(12)
        y = self:tabs(x, y, w) + px(14)
        local pager_y = H - px(10) - px(34)
        if self.group then
            local back = "‹  " .. self.group
            self:text(back, self.F.tabon, x, y, BLACK, w)
            self:hit(x, y - px(6), w, px(30), function() self.group, self.page = nil, 1; self:refresh(true) end)
            y = y + px(28)
        end
        local area = pager_y - px(10) - y
        if (self.tab == "genres" or self.tab == "series" or self.tab == "authors") and not self.group then
            self:groupList(x, y, w, area, Library.groups(self.books, self.tab))
        else
            self:grid(x, y, w, area, Library.view(self.books, self.tab, self.group))
        end
        self:pager(x, pager_y, w)
    end)
    if not ok then
        logger.err("LifeOps home: render", err)
        local tw = TextWidget:new{ text = "Home screen error — long-press for files", face = Font:getFace("cfont", 20) }
        tw:paintTo(self.bb, 40, 200)
        tw:free()
    end
end

function Home:paintTo(bb, x, y)
    if self.bb then bb:blitFrom(self.bb, x, y, 0, 0, self.bb:getWidth(), self.bb:getHeight()) end
end

-- ---------- actions ----------

function Home:turn(d)
    local p = math.max(1, math.min(self.pages or 1, (self.page or 1) + d))
    if p ~= self.page then self.page = p; self:refresh() end
end

function Home:open(file)
    if not file then return end
    self:close()
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(file)
end

-- KOReader's search opens over the home screen; closing it comes back here
function Home:search()
    local fm = require("apps/filemanager/filemanager").instance
    if fm and fm.filesearcher then fm.filesearcher:onShowFileSearch() end
end

-- KOReader's own menu (settings, tools, Life Ops…) over the home screen
function Home:showMenu()
    local fm = require("apps/filemanager/filemanager").instance
    if fm and fm.menu then fm.menu:onShowMenu() end
end

function Home:close()
    self.shown = false
    UIManager:close(self, "full")
end

function Home:onShow()
    self.shown = true
    return true
end

function Home:onCloseWidget()
    self.shown = false
    if self.bb then self.bb:free(); self.bb = nil end
end

local function inside(r, pos) return pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end

function Home:onTap(_, ges)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if h.fn and inside(h, ges.pos) then h.fn(); return true end
    end
    return true
end

function Home:onHold(_, ges)
    if self.mast_rect and inside(self.mast_rect, ges.pos) then self:close(); return true end
    return true
end

function Home:onSwipe(_, ges)
    if ges.direction == "south" and ges.pos.y < Screen:getHeight() / 8 then self:showMenu(); return true end
    if ges.direction == "west" then self:turn(1)
    elseif ges.direction == "east" then self:turn(-1) end
    return true
end

-- KOReader's "go home" while home is up: just redraw
function Home:onHome() self:reload(); UIManager:setDirty(self, "full"); return true end

return Home
