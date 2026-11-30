--[[
The reader's top and bottom lines, drawn over KOReader's page (KOReader's
own status bar should be turned off).

Top:     Meet Me at the Lake                  Chapter 9: The Dock   7:24 AM
Bottom:  ───────── thin grey progress bar, no chapter marks ─────────
         Page 119 of 412                 11 min left in chapter   29%

Everything is DM Sans, grey, the same size, like the final reader design.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local Core = require("lifeops/core")

local Chrome = {}
Chrome.__index = Chrome

local GREY = Blitbuffer.gray(10 / 15)  -- ≈ #555
local TRACK = Blitbuffer.gray(1 / 15)  -- ≈ #EEE
local FILL = Blitbuffer.gray(4 / 15)   -- ≈ #BBB

-- Page margins (KOReader's unscaled units) that leave room for both lines
Chrome.TOP_MARGIN = 42
Chrome.BOTTOM_MARGIN = 54

local function face(size)
    return Font:getFace("DMSans-Regular.ttf", size) or Font:getFace("ffont", size)
end

function Chrome.new(plugin)
    local o = setmetatable({ plugin = plugin }, Chrome)
    o.face = face(12)
    return o
end

function Chrome:sidePad()
    local ok, m = pcall(function() return self.ui.document.configurable.h_page_margins[1] end)
    return Screen:scaleBySize(ok and m or 20)
end

function Chrome:text(t, max_w)
    return TextWidget:new{ text = t, face = self.face, fgcolor = GREY, max_width = max_w, padding = 0 }
end

function Chrome:pageInfo()
    local doc, ui = self.ui.document, self.ui
    local page = (ui.view and ui.view.state and ui.view.state.page) or doc:getCurrentPage()
    local total = doc:getPageCount()
    local chapter, left = "", nil
    if ui.toc then
        local ok, idx = pcall(ui.toc.getTocIndexByPage, ui.toc, page)
        if ok and idx then chapter = Core.chapterLabel(ui.toc.toc, idx) end
        local ok2, l = pcall(ui.toc.getChapterPagesLeft, ui.toc, page, true)
        if ok2 then left = l end
    end
    local pace = ui.statistics and ui.statistics.avg_time
    return { page = page, total = total, chapter = chapter, mins = Core.minutesLeft(left, pace) }
end

function Chrome:paintTo(bb, x, y)
    if not self.plugin:chromeOn() or not self.ui.document then return end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local pad = self:sidePad()
    local info = self:pageInfo()
    local inner = W - 2 * pad

    -- top line
    local top_y = y + Screen:scaleBySize(10)
    local is_story = (self.ui.document.file or ""):find("/lifeops/edition/", 1, true) ~= nil
    if is_story then info.chapter = "" end
    local right = self:text((info.chapter ~= "" and (info.chapter .. "    ") or "") .. Core.clock(os.time()))
    local rw = right:getSize().w
    local title = (self.ui.doc_props and self.ui.doc_props.display_title) or (self.ui.doc_props and self.ui.doc_props.title) or ""
    do
        local F = require("lifeops/fixes")
        local f = self.ui.document and F.get(self.ui.document.file)
        title = (f and f.title) or F.clean(title)
    end
    if is_story then
        local back = require("lifeops/store").read("edition-return", {})
        title = (back.part == "morning" and "‹ The Morning Edition") or (back.part == "night" and "‹ The Night Edition") or "‹ The Daily Edition"
    end
    local left = self:text(title, math.max(0, inner - rw - Screen:scaleBySize(16)))
    left:paintTo(bb, x + pad, top_y)
    right:paintTo(bb, x + W - pad - rw, top_y)
    left:free(); right:free()

    -- bottom: bar then the numbers line
    local line_h = Screen:scaleBySize(14)
    local text_y = y + H - Screen:scaleBySize(10) - line_h
    local bar_y = text_y - Screen:scaleBySize(8)
    local bar_h = math.max(2, Screen:scaleBySize(2))
    bb:paintRect(x + pad, bar_y, inner, bar_h, TRACK)
    local pct = (info.total and info.total > 0) and (info.page / info.total) or 0
    bb:paintRect(x + pad, bar_y, math.floor(inner * pct), bar_h, FILL)

    -- the reading timer, as a small pill before the page number
    local tt = require("lifeops/timer").text()
    local lx = x + pad
    if tt then
        local tw = self:text(tt)
        local pw, ph = tw:getSize().w + Screen:scaleBySize(16), tw:getSize().h + Screen:scaleBySize(4)
        bb:paintBorder(lx, text_y - Screen:scaleBySize(2), pw, ph, math.max(1, Screen:scaleBySize(1)), Blitbuffer.gray(10 / 15), math.floor(ph / 2))
        tw:paintTo(bb, lx + Screen:scaleBySize(8), text_y)
        tw:free()
        lx = lx + pw + Screen:scaleBySize(10)
    end
    local l = self:text(string.format("Page %d of %d", info.page or 0, info.total or 0))
    local r_txt = (info.mins and (info.mins .. " min left in chapter    ") or "") .. math.floor(pct * 100 + 0.5) .. "%"
    local r = self:text(r_txt)
    l:paintTo(bb, lx, text_y)
    r:paintTo(bb, x + W - pad - r:getSize().w, text_y)
    l:free(); r:free()
end

-- keep the clock right: repaint the top strip once a minute while reading
function Chrome:startClock()
    self:stopClock()
    self._tick = function()
        if self.ui and self.ui.document and self.plugin:chromeOn() then
            local W = Screen:getWidth()
            UIManager:setDirty(self.ui.dialog, function()
                return "fast", require("ui/geometry"):new{ x = 0, y = 0, w = W, h = Screen:scaleBySize(30) }
            end)
        end
        UIManager:scheduleIn(60 - (os.time() % 60), self._tick)
    end
    UIManager:scheduleIn(60 - (os.time() % 60), self._tick)
end

function Chrome:stopClock()
    if self._tick then UIManager:unschedule(self._tick); self._tick = nil end
end

return Chrome
