--[[
Two small pieces of the reading timer, drawn over the book:

  TimeUp   "Six minutes, done" · pages and streak · Keep reading / Finish my morning
           (T_AM_Done), shown at the next page turn after the time runs out
  Sheet    the "Reading timer" panel from the bottom of the screen (Reader_TimerMenu):
           5 / 10 / 15 / 20 / 30 min, until the end of the chapter, flash when done
]]
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local Canvas = require("lifeops/canvas")
local LocalStats = require("lifeops/localstats")
local Timer = require("lifeops/timer")

local px = Canvas.px

local NUMWORDS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve",
    "Thirteen", "Fourteen", "Fifteen", "Sixteen", "Seventeen", "Eighteen", "Nineteen", "Twenty", [25] = "Twenty-five",
    [30] = "Thirty", [45] = "Forty-five", [60] = "Sixty" }

local function wordsFor(n)
    n = math.floor(n + 0.5)
    return NUMWORDS[n] or tostring(n)
end

local function currentPage()
    local rui = require("apps/reader/readerui").instance
    if not (rui and rui.document) then return nil end
    local ok, p = pcall(function() return rui.document:getCurrentPage() end)
    return ok and p or nil
end

-- ---------- time's up ----------

local TimeUp = Canvas:extend{
    name = "lifeops_timeup",
    covers_fullscreen = false,
    modal = true,
}

function TimeUp:setup()
    local w, h = px(400), px(132)
    self.area = { x = math.floor((self.W - w) / 2), y = math.floor((self.H - h) / 2), w = w, h = h }
    local t = self.timer or {}
    local now_page = currentPage()
    self.pages = (t.start_page and now_page) and math.max(0, now_page - t.start_page) or nil
    local streak = LocalStats.streak(LocalStats.perDay(400))
    -- today's reading may not be in KOReader's stats yet; it counts
    local per = LocalStats.perDay(2)
    local today_key = os.date("%Y-%m-%d")
    if (not per[today_key] or per[today_key] < 300) and (self.pages or 0) > 0 then streak = streak + 1 end
    self.streak = streak
end

function TimeUp:draw()
    local a = self.area
    local x, y, w, h = a.x, a.y, a.w, a.h
    self.bb:paintRect(x, y, w, h, Canvas.WHITE)
    self:box(x, y, w, h, Canvas.BLACK, nil, px(1.5))
    local t = self.timer or {}
    local title = wordsFor(t.minutes or 0) .. " minutes, done"
    local tf = Canvas.face("CormorantGaramond-SemiBold.ttf", 22)
    self:textCenter(title, tf, x, w, y + px(12))
    local sub = (self.pages and (self.pages .. (self.pages == 1 and " page" or " pages") .. ". ") or "")
        .. "Your streak is now " .. self.streak .. (self.streak == 1 and " day." or " days.")
    self:textCenter(sub, self.F.small, x, w, y + px(46), Canvas.GREY)
    local by = y + h - px(46)
    self:rule(x, by, w, Canvas.BLACK)
    local half = math.floor(w / 2)
    self:textCenter("Keep reading", self.F.bodym, x, half, by + px(15))
    self:hit(x, by, half, px(46), function() self:done(false) end)
    self.bb:paintRect(x + half, by, w - half, px(46), Canvas.BLACK)
    local second = t.tag == "morning" and "Finish my morning" or (t.tag == "night" and "Lights out" or "Done for now")
    self:textCenter(second, self.F.bodym, x + half, w - half, by + px(15), Canvas.WHITE)
    self:hit(x + half, by, w - half, px(46), function() self:done(true) end)
    -- tapping outside the card counts as "keep reading"
    table.insert(self.hits, 1, { x = 0, y = 0, w = self.W, h = self.H, fn = function() self:done(false) end })
end

function TimeUp:done(finish)
    self:close()
    if self.on_done then self.on_done(finish, self.pages) end
end

-- ---------- the timer panel ----------

local Sheet = Canvas:extend{
    name = "lifeops_timersheet",
    covers_fullscreen = false,
    modal = true,
}

local CHOICES = { 5, 10, 15, 20, 30, "chapter" }

function Sheet:setup()
    local h = px(420)
    self.area = { x = 0, y = self.H - h, w = self.W, h = h }
    self.choice = G_reader_settings:readSetting("lifeops_timer_choice") or 15
end

function Sheet:draw()
    local a = self.area
    self.bb:paintRect(a.x, a.y, a.w, a.h, Canvas.WHITE)
    self.bb:paintRect(a.x, a.y, a.w, px(1.5), Canvas.BLACK)
    local x, w = px(24), self.W - px(48)
    local y = a.y + px(18)
    self:text("Reading timer", Canvas.face("CormorantGaramond-SemiBold.ttf", 22), x, y)
    self:textRight("Shows in the status bar · never interrupts a sentence", self.F.small, x + w, y + px(8), Canvas.GREY)
    y = y + px(40)
    local running = Timer.running()
    local rh = px(36)
    for _, c in ipairs(CHOICES) do
        local label = c == "chapter" and "Until end of chapter" or (c .. " min")
        if c == "chapter" and self.chapter_mins then label = label .. " (about " .. self.chapter_mins .. " min)" end
        self:text(label, self.F.body, x, y + px(9))
        if self.choice == c then self:fillBox(x + w - px(10), y + px(14), px(7), px(7), Canvas.BLACK, 3) end
        self:rule(x, y + rh - 1, w, Canvas.TRACK)
        self:hit(x, y, w, rh, function()
            self.choice = c
            G_reader_settings:saveSetting("lifeops_timer_choice", c)
            self:refresh()
        end)
        y = y + rh
    end
    local flash = G_reader_settings:isTrue("lifeops_timer_flash")
    self:text("Flash the screen when time is up", self.F.body, x, y + px(9))
    self:textRight(flash and "On" or "Off", self.F.bodym, x + w, y + px(9))
    self:hit(x, y, w, rh, function() G_reader_settings:flipTrue("lifeops_timer_flash"); self:refresh() end)
    y = y + rh + px(12)
    local mins = self.choice == "chapter" and (self.chapter_mins or 10) or self.choice
    local label = "Start " .. mins .. "-minute timer"
    local bx, bh = x, px(46)
    local bw = running and math.floor((w - px(10)) * 0.62) or w
    self:fillBox(bx, y, bw, bh, Canvas.BLACK, 12)
    self:textCenter(label, self.F.btn, bx, bw, y + math.floor((bh - self:lineHeight(self.F.btn)) / 2), Canvas.WHITE)
    self:hit(bx, y, bw, bh, function()
        Timer.start(mins, "reader", { start_page = currentPage(), chapter = self.choice == "chapter" or nil })
        self:close()
        if self.on_change then self.on_change() end
    end)
    if running then
        local sx = bx + bw + px(10)
        self:button("Stop timer", sx, y, w - bw - px(10), bh, nil, function()
            Timer.stop()
            self:close()
            if self.on_change then self.on_change() end
        end, self.F.btn, 12)
    end
    -- tap above the panel to close it
    table.insert(self.hits, 1, { x = 0, y = 0, w = self.W, h = a.y, fn = function() self:close() end })
end

-- ---------- while a timer runs: a small menu from tapping the time ----------

local RunSheet = Canvas:extend{
    name = "lifeops_timer_menu",
    covers_fullscreen = false,
    modal = true,
}

function RunSheet:setup()
    local h = px(300)
    self.area = { x = 0, y = self.H - h, w = self.W, h = h }
end

function RunSheet:draw()
    local a = self.area
    self.bb:paintRect(a.x, a.y, a.w, a.h, Canvas.WHITE)
    self.bb:paintRect(a.x, a.y, a.w, px(1.5), Canvas.BLACK)
    local x, w = px(24), self.W - px(48)
    local y = a.y + px(18)
    local t = Timer.get()
    local left = Timer.text() or "Done"
    self:text(left, Canvas.face("DMSans-Medium.ttf", 22), x, y)
    local what = t.tag == "morning" and "Morning reading" or (t.tag == "night" and "Night reading" or "Reading timer")
    self:textRight(what, self.F.small, x + w, y + px(8), Canvas.GREY)
    y = y + px(44)
    -- back to the edition this reading belongs to
    if t.tag == "morning" or t.tag == "night" then
        local label = t.tag == "morning" and "Back to the Morning Edition" or "Back to the Night Edition"
        self:text(label, self.F.body, x, y + px(9))
        self:textRight("›", self.F.body, x + w, y + px(9), Canvas.GREY)
        self:rule(x, y + px(38), w, Canvas.TRACK)
        self:hit(x, y, w, px(40), function()
            self:close()
            if self.on_edition then self.on_edition(t.tag) end
        end)
        y = y + px(52)
    end
    self:kicker("Change the time left", x, y)
    y = y + px(18)
    local steps = { -5, -1, 1, 5 }
    local gap = px(10)
    local bw = math.floor((w - gap * 3) / 4)
    for i, d in ipairs(steps) do
        local label = (d > 0 and "+" or "−") .. math.abs(d) .. " min"
        self:button(label, x + (i - 1) * (bw + gap), y, bw, px(44), nil, function()
            Timer.adjust(d)
            self:refresh()
            if self.on_change then self.on_change() end
        end, self.F.btn, 12)
    end
    y = y + px(62)
    self:button("End the timer now", x, y, w, px(44), nil, function()
        Timer.stop()
        self:close()
        if self.on_change then self.on_change() end
    end, self.F.btn, 12)
    table.insert(self.hits, 1, { x = 0, y = 0, w = self.W, h = a.y, fn = function() self:close() end })
end

return { TimeUp = TimeUp, Sheet = Sheet, RunSheet = RunSheet, wordsFor = wordsFor, currentPage = currentPage }
