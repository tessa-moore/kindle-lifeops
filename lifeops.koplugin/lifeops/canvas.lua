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
local serif_size = {} -- face -> design size, for serif faces (their numbers get swapped for DM Sans)
function Canvas.face(file, design, fallback)
    local key = file .. design
    if not face_cache[key] then
        local size = px(design) / (Screen:scaleBySize(1000) / 1000)
        face_cache[key] = Font:getFace(file, size) or Font:getFace(fallback or "cfont", size)
        if file:find("Cormorant") or file:find("Playfair") then
            serif_size[face_cache[key]] = { design = design, italic = file:find("Italic") ~= nil }
        end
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

-- Numbers are never set in the serif: split "Sunday 29 November" into runs and
-- draw the digits in DM Sans, sitting on the same baseline.
local function runs(t)
    local out = {}
    local i = 1
    while i <= #t do
        local a, b = t:find("%d[%d:.,/%%°]*", i)
        if not a then table.insert(out, { t:sub(i), false }); break end
        if a > i then table.insert(out, { t:sub(i, a - 1), false }) end
        local num = t:sub(a, b)
        local trail = num:match("[:.,/]+$")
        if trail then num = num:sub(1, #num - #trail); b = b - #trail end
        table.insert(out, { num, true })
        i = b + 1
    end
    return out
end

function Canvas:sansFor(f)
    local info = serif_size[f]
    if not info then return nil end
    return Canvas.face("DMSans-Medium.ttf", math.max(8, info.design * 0.78), "ffont")
end

function Canvas:baseline(f)
    self._bl = self._bl or {}
    if not self._bl[f] then
        local w = TextWidget:new{ text = "Hg", face = f, padding = 0 }
        self._bl[f] = w:getBaseline()
        w:free()
    end
    return self._bl[f]
end

function Canvas:text(t, f, x, y, color, max_w)
    t = t or ""
    local sans = self:sansFor(f)
    if sans and t:find("%d") then
        local x0 = x
        local bl = self:baseline(f)
        local sbl = self:baseline(sans)
        local h = self:lineHeight(f)
        for _, r in ipairs(runs(t)) do
            local rf = r[2] and sans or f
            local ry = r[2] and (y + bl - sbl) or y
            local room = max_w and (max_w - (x - x0)) or nil
            if room and room <= 0 then break end
            local w = TextWidget:new{ text = r[1], face = rf, fgcolor = color or self:fg(), max_width = room, padding = 0 }
            local sz = w:getSize()
            w:paintTo(self.bb, x, ry)
            w:free()
            x = x + sz.w
        end
        return x - x0, h
    end
    local w = TextWidget:new{ text = t or "", face = f, fgcolor = color or self:fg(), max_width = max_w, padding = 0 }
    local sz = w:getSize()
    w:paintTo(self.bb, x, y)
    w:free()
    return sz.w, sz.h
end

function Canvas:width(t, f)
    t = t or ""
    local sans = self:sansFor(f)
    if sans and t:find("%d") then
        local total = 0
        for _, r in ipairs(runs(t)) do
            local w = TextWidget:new{ text = r[1], face = r[2] and sans or f, padding = 0 }
            total = total + w:getSize().w
            w:free()
        end
        return total
    end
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
    if self:sansFor(f) and (t or ""):find("%d") then return self:mpara(t, f, x, y, w, color, lines) end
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

-- word-wrapped serif text with sans numbers (used by para when there are digits)
function Canvas:mpara(t, f, x, y, w, color, lines)
    local lh = math.floor(self:lineHeight(f) * 0.95)
    local space = self:width(" ", f)
    local out, cur, curw = {}, {}, 0
    for para_text in (t .. "\n"):gmatch("(.-)\n") do
        for word in para_text:gmatch("%S+") do
            local ww = self:width(word, f)
            if #cur > 0 and curw + space + ww > w then
                table.insert(out, table.concat(cur, " ")); cur, curw = {}, 0
            end
            table.insert(cur, word)
            curw = curw + (#cur > 1 and space or 0) + ww
        end
        table.insert(out, table.concat(cur, " ")); cur, curw = {}, 0
    end
    if lines and #out > lines then
        local keep = {}
        for i = 1, lines do keep[i] = out[i] end
        keep[lines] = keep[lines] .. "…"
        out = keep
    end
    for i, line in ipairs(out) do self:text(line, f, x, y + (i - 1) * lh, color, w) end
    return #out * lh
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

-- a box with a legend sitting on its top border (the "Weather", "Calendar" boxes)
function Canvas:legendBox(legend, x, y, w, h, thick)
    self:box(x, y, w, h, self:fg(), 10, thick)
    if legend and legend ~= "" then
        local lw = self:width(legend, self.F.ital)
        self.bb:paintRect(x + px(12), y - px(2), lw + px(10), px(5), self:bg())
        self:text(legend, self.F.ital, x + px(17), y - math.floor(self:lineHeight(self.F.ital) / 2))
    end
end

-- ---------- typing on the page ----------
-- An inline text box: tap it and KOReader's keyboard opens under the page,
-- the letters appear in the box as you type. Enter (or tapping elsewhere) saves.

function Canvas:field(id, x, y, w, h, value, placeholder, on_commit, opts)
    opts = opts or {}
    local editing = self.editing and self.editing.id == id
    local text = editing and self.editing.text or value
    local has = text and text ~= ""
    local thick = editing and px(1.5) or math.max(1, px(0.5))
    local pad, top = px(12), px(10)
    if opts.underline then
        self:rule(x, y + h - thick, w, editing and self:fg() or self:line(), thick)
        pad, top = 0, math.floor((h - self:lineHeight(self.F.body)) / 2)
    else
        self:box(x, y, w, h, (editing or has) and self:fg() or self:line(), opts.radius or 10, thick)
    end
    local lines = math.max(1, math.floor((h - px(12)) / (self:lineHeight(self.F.body) * 1.15)))
    local bf = opts.underline and self.F.btn or self.F.body
    self.fields = self.fields or {}
    self.fields[id] = { x = x, y = y, w = w, h = h }
    if opts.nospell then self.nospell = self.nospell or {}; self.nospell[id] = true end
    -- tapping the box starts typing; tapping an underlined word (added after, so it wins) offers fixes
    if not editing then
        self:hit(x, y, w, h, function() self:startEdit(id, value, on_commit, opts) end)
    end
    if has or editing then
        self:fieldText(id, text or "", bf, x + pad, y + top, w - 2 * pad, lines, editing, on_commit)
    else
        self:para(placeholder or "", bf, x + pad, y + top, w - 2 * pad, self:grey(), lines)
    end
end

-- the typed text, wrapped by hand so misspelled words can be underlined and tapped
function Canvas:fieldText(id, text, f, x, y, w, max_lines, editing, on_commit)
    local Spell = require("lifeops/spelling")
    local bad = {}
    if not (self.nospell and self.nospell[id]) then
        for _, m in ipairs(Spell.check(text)) do bad[m.s] = m end
    end
    local lh = math.floor(self:lineHeight(f) * 1.15)
    local space = self:width(" ", f)
    local cx, line = x, 1
    local i = 1
    local function newline() line = line + 1; cx = x end
    while i <= #text do
        local c = text:sub(i, i)
        if c == "\n" then newline(); i = i + 1
        elseif c == " " then cx = cx + space; i = i + 1
        else
            local s, e = text:find("[^ \n]+", i)
            local word = text:sub(s, e)
            local ww = self:width(word, f)
            if cx > x and cx + ww > x + w then newline() end
            if line > max_lines then break end
            local wy = y + (line - 1) * lh
            self:text(word, f, cx, wy, self:fg(), w)
            -- underline a misspelled word (it starts at s; trailing punctuation isn't part of it)
            local m = bad[s]
            if m then
                local mw = self:width(m.word, f)
                local uy = wy + self:lineHeight(f) - px(1)
                for dx = 0, mw - 1, px(4) do self.bb:paintRect(cx + dx, uy, math.min(px(2), mw - dx), px(1.5), self:fg()) end
                if not editing then
                    local wx, word_text = cx, m.word
                    self:hit(wx - px(4), wy - px(6), mw + px(8), lh + px(8), function()
                        self:fixWord(text, m, on_commit)
                    end)
                end
            end
            cx = cx + ww
            i = e + 1
        end
    end
    if editing and line <= max_lines then
        self.bb:paintRect(cx + px(1), y + (line - 1) * lh + px(2), px(1.5), self:lineHeight(f) - px(3), self:fg())
    end
end

-- tap an underlined word: pick a fix, keep it, or add it to the dictionary
function Canvas:fixWord(text, m, on_commit)
    local Spell = require("lifeops/spelling")
    local ButtonDialog = require("ui/widget/buttondialog")
    local dlg
    local function replace(w)
        UIManager:close(dlg)
        local new = text:sub(1, m.s - 1) .. w .. text:sub(m.e + 1)
        if on_commit then on_commit(new) end
        self:refresh()
    end
    local rows = {}
    for _, sug in ipairs(Spell.suggest(m.word, 4)) do
        table.insert(rows, { { text = sug, callback = function() replace(sug) end } })
    end
    if #rows == 0 then table.insert(rows, { { text = "No suggestions", enabled = false } }) end
    table.insert(rows, {
        { text = "Add “" .. m.word .. "” to my words", callback = function() UIManager:close(dlg); Spell.add(m.word); self:refresh() end },
        { text = "Keep", callback = function() UIManager:close(dlg) end },
    })
    dlg = ButtonDialog:new{ title = "“" .. m.word .. "”", title_align = "center", buttons = rows }
    UIManager:show(dlg)
end

local function dropLastChar(s)
    if s == "" then return s end
    local i = #s
    while i > 1 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    return s:sub(1, i - 1)
end

function Canvas:startEdit(id, value, on_commit, opts)
    if self.editing then self:stopEdit() end
    local ed = { id = id, text = value or "", on_commit = on_commit, opts = opts or {} }
    self.editing = ed
    local me = self
    local function changed()
        if ed.opts.on_change then ed.opts.on_change(ed.text) end
        me:render()
        local r = me.fields and me.fields[id]
        UIManager:setDirty(me, function()
            return "fast", r and Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h } or me.dimen
        end)
    end
    local box = {
        addChars = function(_, c)
            if c == "\n" and not ed.opts.multiline then
                UIManager:nextTick(function() me:stopEdit(true) end)
                return
            end
            ed.text = ed.text .. c
            changed()
        end,
        delChar = function() ed.text = dropLastChar(ed.text); changed() end,
        delWord = function() ed.text = ed.text:gsub("%S+%s*$", ""); changed() end,
        delToStartOfLine = function() ed.text = ""; changed() end,
        leftChar = function() end, rightChar = function() end, upLine = function() end, downLine = function() end,
        goToStartOfLine = function() end, goToEndOfLine = function() end,
        scrollUp = function() end, scrollDown = function() end,
        onCloseKeyboard = function() me:stopEdit() end,
    }
    local VirtualKeyboard = require("ui/widget/virtualkeyboard")
    self.kb = VirtualKeyboard:new{ inputbox = box }
    self.is_always_active = true -- so taps outside the keyboard still reach the page
    self:render()
    UIManager:setDirty(self, "ui")
    UIManager:show(self.kb)
end

-- finish typing: save what's in the box, hide the keyboard
function Canvas:stopEdit(go_next)
    local ed = self.editing
    if not ed then return end
    self.editing = nil
    self.is_always_active = false
    if self.kb then UIManager:close(self.kb); self.kb = nil end
    local text = ed.text:gsub("^%s+", ""):gsub("%s+$", "")
    if ed.on_commit then ed.on_commit(text, go_next) end
    self:refresh()
end

-- ---------- page life ----------

-- the Light panel over this page; redraw after a light/dark flip
function Canvas:openLight()
    if self.editing then self:stopEdit() end
    require("lifeops/light").show(function()
        if self.is_night then self.dark = not G_reader_settings:isTrue("night_mode") end
        self:refresh(true)
    end)
end

-- a small half-filled circle: the light button
function Canvas:moon(cx, cy, r)
    local t = math.max(2, px(1.2))
    self.bb:paintCircle(cx, cy, r, self:fg(), t)
    for dy = -r, r do
        local half = math.floor(math.sqrt(r * r - dy * dy))
        if half > 0 then self.bb:paintRect(cx, cy + dy, half, 1, self:fg()) end
    end
end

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
    elseif self.light_corner then
        -- tap the clock (top right) for light/dark, brightness and warmth, as in the reader,
        -- unless something on this page already sits there
        local cw, ch = math.floor(self.W * 0.34), px(56)
        local free = true
        for _, h in ipairs(self.hits) do
            if h.w < self.W * 0.9 and h.y < ch and h.x + h.w > self.W - cw then free = false; break end
        end
        if free then self:hit(self.W - cw, 0, cw, ch, function() self:openLight() end) end
    end
end

function Canvas:refresh(full)
    self:render()
    if self.area then
        local a = self.area
        UIManager:setDirty(self, function() return "ui", Geom:new{ x = a.x, y = a.y, w = a.w, h = a.h } end)
    else
        UIManager:setDirty(self, full and "full" or "ui")
    end
end

function Canvas:paintTo(bb, x, y)
    if not self.bb then return end
    local a = self.area
    if a then
        bb:blitFrom(self.bb, x + a.x, y + a.y, a.x, a.y, a.w, a.h)
    else
        bb:blitFrom(self.bb, x, y, 0, 0, self.bb:getWidth(), self.bb:getHeight())
    end
end

function Canvas:close()
    if self.editing then self:stopEdit() end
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
    if self.kb and self.kb.dimen and inside(self.kb.dimen, ges.pos) then return false end
    if self.editing then
        local r = self.fields and self.fields[self.editing.id]
        if r and inside(r, ges.pos) then return true end
        self:stopEdit()
    end
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if h.fn and inside(h, ges.pos) then h.fn(ges.pos.x, ges.pos.y); return true end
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
