--[[
A full-screen page drawn by hand into one image, with tappable areas.
The Today screens are built on this. Sizes are design pixels on the
632 x 840 canvas, scaled to the real screen (exactly 2x on the Paperwhite).
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local logger = require("logger")

local Canvas = InputContainer:extend{
    name = "lifeops_canvas",
    covers_fullscreen = true,
    dark = false,
}

Canvas.BLACK, Canvas.WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
Canvas.GREY = Blitbuffer.gray(10 / 15)  -- #555
Canvas.MID = Blitbuffer.gray(7 / 15)    -- #888
Canvas.LIGHT = Blitbuffer.gray(4 / 15)  -- #bbb
Canvas.TRACK = Blitbuffer.gray(2 / 15)  -- #ddd

local K = 2
function Canvas.px(v) return math.floor(v * K + 0.5) end
local px = Canvas.px

local face_cache = {}
function Canvas.face(file, design, fallback)
    local key = file .. design
    if not face_cache[key] then
        local size = px(design) / (Screen:scaleBySize(1000) / 1000)
        face_cache[key] = Font:getFace(file, size) or Font:getFace(fallback or "cfont", size)
    end
    return face_cache[key]
end

-- the fonts every Today page uses (numbers are always DM Sans)
function Canvas.fonts()
    local f = Canvas.face
    return {
        mast = f("CormorantGaramond-SemiBold.ttf", 46),
        h1 = f("CormorantGaramond-SemiBold.ttf", 30),
        h2 = f("CormorantGaramond-SemiBold.ttf", 22),
        q = f("CormorantGaramond-SemiBold.ttf", 17),
        serif = f("CormorantGaramond-Regular.ttf", 17),
        word = f("CormorantGaramond-SemiBold.ttf", 52),
        ital = f("PlayfairDisplay-Italic.ttf", 13),
        italbig = f("PlayfairDisplay-Italic.ttf", 16),
        kick = f("DMSans-SemiBold.ttf", 10, "ffont"),
        small = f("DMSans-Regular.ttf", 11, "ffont"),
        body = f("DMSans-Regular.ttf", 13, "ffont"),
        bodym = f("DMSans-Medium.ttf", 13, "ffont"),
        btn = f("DMSans-Medium.ttf", 15, "ffont"),
        bigbtn = f("DMSans-Medium.ttf", 16, "ffont"),
        num = f("DMSans-Medium.ttf", 16, "ffont"),
        numbig = f("DMSans-Medium.ttf", 24, "ffont"),
        cell = f("DMSans-Medium.ttf", 20, "ffont"),
        cellgiven = f("DMSans-SemiBold.ttf", 20, "ffont"),
        tile = f("DMSans-SemiBold.ttf", 22, "ffont"),
    }
end

function Canvas:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    K = W / 632
    self.W, self.H = W, H
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.F = Canvas.fonts()
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if self.setup then self:setup() end
    self:render()
end

-- colours flip in dark mode
function Canvas:fg() return self.dark and Canvas.WHITE or Canvas.BLACK end
function Canvas:bg() return self.dark and Canvas.BLACK or Canvas.WHITE end
function Canvas:grey() return self.dark and Blitbuffer.gray(5 / 15) or Canvas.GREY end
function Canvas:line() return self.dark and Blitbuffer.gray(10 / 15) or Canvas.LIGHT end

-- ---------- drawing ----------

function Canvas:text(t, f, x, y, color, max_w)
    local w = TextWidget:new{ text = t or "", face = f, fgcolor = color or self:fg(), max_width = max_w, padding = 0 }
    local sz = w:getSize()
    w:paintTo(self.bb, x, y)
    w:free()
    return sz.w, sz.h
end

function Canvas:width(t, f)
    local w = TextWidget:new{ text = t or "", face = f, padding = 0 }
    local v = w:getSize().w
    w:free()
    return v
end

function Canvas:textRight(t, f, right, y, color)
    local w = self:width(t, f)
    self:text(t, f, right - w, y, color)
    return w
end

function Canvas:textCenter(t, f, x, w, y, color)
    local tw = self:width(t, f)
    self:text(t, f, x + math.floor((w - tw) / 2), y, color)
    return tw
end

-- wrapped text; returns its height. `lines` caps it.
function Canvas:para(t, f, x, y, w, color, lines, align)
    local opts = { text = t or "", face = f, width = w, fgcolor = color or self:fg(), bgcolor = self:bg(),
        line_height = 0.15, alignment = align }
    local tb = TextBoxWidget:new(opts)
    local lh, h = tb.line_height_px, tb:getSize().h
    if lines and lh and h > lh * lines then
        tb:free()
        opts.height = lh * lines
        tb = TextBoxWidget:new(opts)
        h = lh * lines
    end
    tb:paintTo(self.bb, x, y)
    tb:free()
    return h
end

function Canvas:rule(x, y, w, color, thick)
    self.bb:paintRect(x, y, w, thick or math.max(1, px(0.5)), color or self:fg())
end

function Canvas:doubleRule(x, y, w)
    self:rule(x, y, w)
    self:rule(x, y + px(3), w)
end

function Canvas:box(x, y, w, h, color, radius, thick)
    self.bb:paintBorder(x, y, w, h, thick or math.max(1, px(0.5)), color or self:fg(), radius and px(radius) or nil)
end

function Canvas:fillBox(x, y, w, h, color, radius)
    if radius then
        self.bb:paintRoundedRect(x, y, w, h, color or self:fg(), px(radius))
    else
        self.bb:paintRect(x, y, w, h, color or self:fg())
    end
end

-- an outlined or filled pill button with centred text
function Canvas:button(label, x, y, w, h, on, fn, f, radius)
    f = f or self.F.btn
    radius = radius or 10
    if on then
        self:fillBox(x, y, w, h, self:fg(), radius)
    else
        self:box(x, y, w, h, on == nil and self:fg() or self:line(), radius)
    end
    local tw = self:width(label, f)
    local ty = y + math.floor((h - (self._lh and self._lh[f] or self:lineHeight(f))) / 2)
    self:text(label, f, x + math.floor((w - tw) / 2), ty, on and self:bg() or self:fg(), w - px(8))
    if fn then self:hit(x, y, w, h, fn) end
end

function Canvas:lineHeight(f)
    self._lh = self._lh or {}
    if not self._lh[f] then
        local w = TextWidget:new{ text = "Hg", face = f, padding = 0 }
        self._lh[f] = w:getSize().h
        w:free()
    end
    return self._lh[f]
end

-- the big black button at the bottom, with an optional small line under the label
function Canvas:bigButton(label, sub, y, fn, outline)
    local x, w = px(24), self.W - px(48)
    local h = px(sub and 60 or 48)
    if outline then self:box(x, y, w, h, self:fg(), 12) else self:fillBox(x, y, w, h, self:fg(), 12) end
    local col = outline and self:fg() or self:bg()
    local lh = self:lineHeight(self.F.bigbtn)
    if sub then
        local sh = self:lineHeight(self.F.small)
        local top = y + math.floor((h - lh - sh - px(2)) / 2)
        self:textCenter(label, self.F.bigbtn, x, w, top, col)
        self:textCenter(sub, self.F.small, x, w, top + lh + px(2), col)
    else
        self:textCenter(label, self.F.bigbtn, x, w, y + math.floor((h - lh) / 2), col)
    end
    self:hit(x, y, w, h, fn)
    return h
end

-- an underlined text link, centred
function Canvas:link(label, y, fn, x, w)
    x, w = x or 0, w or self.W
    local f = self.F.body
    local tw = self:width(label, f)
    local tx = x + math.floor((w - tw) / 2)
    self:text(label, f, tx, y, self:fg())
    local lh = self:lineHeight(f)
    self:rule(tx, y + lh - px(1), tw)
    self:hit(tx - px(20), y - px(10), tw + px(40), lh + px(20), fn)
end

function Canvas:kicker(t, x, y, color)
    return self:text(t:upper(), self.F.kick, x, y, color or self:fg())
end

function Canvas:hit(x, y, w, h, fn) table.insert(self.hits, { x = x, y = y, w = w, h = h, fn = fn }) end

-- ---------- page life ----------

function Canvas:render()
    if self.bb then self.bb:free() end
    self.bb = Blitbuffer.new(self.W, self.H, Screen.bb:getType())
    self.bb:fill(self:bg())
    self.hits = {}
    local ok, err = pcall(self.draw, self)
    if not ok then
        logger.err("LifeOps page:", err)
        self.bb:fill(Canvas.WHITE)
        self.hits = {}
        local tw = TextWidget:new{ text = "Something went wrong on this page. Tap to close.", face = Font:getFace("cfont", 20) }
        tw:paintTo(self.bb, 40, 200)
        tw:free()
        self:hit(0, 0, self.W, self.H, function() self:close() end)
    end
end

function Canvas:refresh(full)
    self:render()
    UIManager:setDirty(self, full and "full" or "ui")
end

function Canvas:paintTo(bb, x, y)
    if self.bb then bb:blitFrom(self.bb, x, y, 0, 0, self.bb:getWidth(), self.bb:getHeight()) end
end

function Canvas:close()
    self.shown = false
    UIManager:close(self, "full")
end

function Canvas:onShow() self.shown = true; return true end

function Canvas:onCloseWidget()
    self.shown = false
    if self.bb then self.bb:free(); self.bb = nil end
end

local function inside(r, pos) return pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end

function Canvas:onTap(_, ges)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if h.fn and inside(h, ges.pos) then h.fn(); return true end
    end
    return true
end

function Canvas:onHold() return true end

function Canvas:onSwipe(_, ges)
    if ges.direction == "south" and ges.pos.y < self.H / 8 then
        local fm = require("apps/filemanager/filemanager").instance
        local rui = require("apps/reader/readerui").instance
        local menu = (rui and rui.menu) or (fm and fm.menu)
        if menu then menu:onShowMenu() end
        return true
    end
    if self.onPageSwipe then self:onPageSwipe(ges.direction) end
    return true
end

return Canvas
