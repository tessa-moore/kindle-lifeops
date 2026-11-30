--[[
Life Ops for KOReader (Tessa's Kindle).

Phase 1: the sync engine.
  - On wake, if a sync is due, Wi-Fi comes on, the sync runs, Wi-Fi goes off.
  - "Sync now" and a dry-run test live in the Tools menu under Life Ops.
  - Sends reading (books, sittings, highlights) and any queued Today entries,
    then fetches stats and the Today bundle for this part of the day.
]]
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local Event = require("ui/event")
local Api = require("lifeops/api")
local Chrome = require("lifeops/chrome")
local Lock = require("lifeops/lockscreen")
local Updater = require("lifeops/updater")
local Home = require("lifeops/home")
local Collect = require("lifeops/collect")
local Core = require("lifeops/core")
local Store = require("lifeops/store")

local Morning = require("lifeops/morning")
local Day = require("lifeops/day")
local Night = require("lifeops/night")
local Timer = require("lifeops/timer")
local Today = require("lifeops/today")
local TimerUI = require("lifeops/timerui")
local Weather = require("lifeops/weather")
local CalibreAuto = require("lifeops/calibreauto")
local ReadestAuto = require("lifeops/readestauto")

-- KOReader's home folder should be the books folder, not the top of the Kindle
local function fixHomeDir()
    local lfs = require("libs/libkoreader-lfs")
    local h = G_reader_settings:readSetting("home_dir")
    if (not h or h == "/mnt/us" or h == "/mnt/us/") and lfs.attributes("/mnt/us/documents", "mode") == "directory" then
        G_reader_settings:saveSetting("home_dir", "/mnt/us/documents")
    end
end

local busy = false -- one sync at a time, across FileManager and Reader

local LifeOps = WidgetContainer:extend{
    name = "lifeops", -- (also in _meta for older KOReader)
    is_doc_only = false,
}

-- Life Ops' day-part times, from the last bundle
pcall(function() Core.setParts((Store.read("kindle-settings", {}) or {}).parts) end)

function LifeOps:init()
    pcall(function() require("lifeops/migrate").run() end)
    self.ui.menu:registerToMainMenu(self)
    self:patchScreensaver()
    self:patchOpenToast()
    pcall(self.patchFileManagerHome, self)
    pcall(self.patchEndOfBook, self)
    if self.ui.file_chooser or not self.ui.document then LifeOps._instance_fm = self end
    pcall(fixHomeDir)
    self:setupTimer()
    -- the file browser just opened (start-up, or a book was closed): show home on top,
    -- and the Morning Edition over it if the morning hasn't been done yet
    if not self.ui.document then
        UIManager:nextTick(function()
            if not (self.ui.file_chooser and not self.ui.document) then return end
            if self:homeOn() then self:showHome() end
            self:applyNight()
            local back = Store.read("edition-return", {})
            if back.back then
                Store.write("edition-return", {})
                self:showToday(back.part or "daytime", { page = back.page, ed_page = back.ed_page })
            else
                self:showTodayIfDue()
            end
        end)
    end
end

-- ---------- the Morning Edition ----------

local PAGES = { morning = Morning, daytime = Day, night = Night }

-- open the Today page for a part of the day (over whatever is on screen)
function LifeOps:showToday(part, opts)
    part = part or Core.part(os.time())
    local cur = LifeOps._today
    if cur and cur.shown then
        if cur.part == part then cur:reload(); return end
        cur:close()
    end
    local args = {
        part = part,
        on_leave = function()
            local fm = LifeOps._instance_fm
            if fm and fm.ui.file_chooser and not fm.ui.document and fm:homeOn() then fm:showHome() end
        end,
    }
    for k, v in pairs(opts or {}) do args[k] = v end
    local m = PAGES[part]:new(args)
    LifeOps._today = m
    UIManager:show(m, "full")
    m.shown = true
    if os.getenv("LIFEOPS_DEBUG_MORNING") then -- test hook (desktop only)
        UIManager:scheduleIn(2, function() if m.bb then m.bb:writePNG(os.getenv("LIFEOPS_DEBUG_MORNING")) end end)
    end
end

function LifeOps:showMorning() self:showToday("morning") end

-- the page that's due right now, if any
function LifeOps:showTodayIfDue()
    local cur = LifeOps._today
    if cur and cur.shown then return end
    if Today.shouldShow() then self:showToday("morning")
    elseif Today.dayShouldShow() then self:showToday("daytime")
    elseif Today.nightShouldShow() then self:showToday("night") end
end

-- Dark at night: turn KOReader's night mode on at 9 PM (once a night, so she can
-- turn it off), and back off in the morning if we were the ones who turned it on.
-- Warm light too, on Kindles that have it.
local Light = require("lifeops/light")
local function setNightMode(on) return Light.setDark(on) end

-- the Light panel (light/dark, brightness, warmth); redraw our own pages after a flip
function LifeOps:showLight()
    Light.show(function()
        local h = LifeOps._home
        if h and h.shown then pcall(h.refresh, h, true) end
        local t = LifeOps._today
        if t and t.shown then
            if t.part == "night" and t.dark ~= nil then t.dark = not G_reader_settings:isTrue("night_mode") end
            pcall(t.refresh, t, true)
        end
    end)
end

function LifeOps:applyNight()
    if not G_reader_settings:nilOrTrue("lifeops_dark_night") then return end
    local now = os.time()
    local auto = Store.read("autodark", {})
    local date = Core.logicalDate(now)
    if Core.part(now) == "night" then
        if auto.date ~= date then
            setNightMode(true)
            local Device = require("device")
            if Device:hasNaturalLight() and Device.powerd then
                pcall(function() Device.powerd:setWarmth(G_reader_settings:readSetting("lifeops_night_warmth") or 75) end)
            end
            Store.write("autodark", { date = date, on = true })
        end
    elseif auto.on then
        setNightMode(false)
        Store.write("autodark", { date = auto.date, on = false })
    end
end

-- the reading timer: tick the bottom line once a minute, say when it's done
function LifeOps:setupTimer()
    if LifeOps._timer_ready then return end
    LifeOps._timer_ready = true
    local Geom = require("ui/geometry")
    local Screen = require("device").screen
    local function readerOnTop()
        local rui = require("apps/reader/readerui").instance
        if not (rui and rui.document) then return nil end
        local top = UIManager:getTopmostVisibleWidget()
        if top ~= rui and top ~= rui.dialog then return nil end
        return rui
    end
    -- tick: repaint just the bottom strip, where the pill is
    Timer.onTick = function()
        local rui = readerOnTop()
        if rui and LifeOps.chromeOn() then
            UIManager:setDirty(rui.dialog, function()
                local h = Screen:scaleBySize(40)
                return "fast", Geom:new{ x = 0, y = Screen:getHeight() - h, w = Screen:getWidth(), h = h }
            end)
        end
    end
    -- time's up: say so at the next page turn (or now, if no book is open)
    Timer.onDue = function(t)
        if G_reader_settings:isTrue("lifeops_timer_flash") then UIManager:setDirty(nil, "flashui") end
        if not readerOnTop() then LifeOps.showTimeUp() end
    end
    Timer.schedule()
end

function LifeOps.showTimeUp()
    local t = Timer.get()
    if not t.ends or LifeOps._timeup_open then return end
    LifeOps._timeup_open = true
    UIManager:show(TimerUI.TimeUp:new{
        timer = t,
        on_done = function(finish, pages)
            LifeOps._timeup_open = false
            Timer.stop()
            if t.tag == "morning" then
                local s = Today.state()
                Today.mark(s, "reading", "done")
                Today.finish(s)
            end
            if finish and t.tag == "night" then
                UIManager:scheduleIn(1, function() UIManager:suspend() end) -- lights out: put the Kindle to sleep
            elseif finish then
                local rui = require("apps/reader/readerui").instance
                if rui and rui.document then rui:onHome() end
                -- a finished morning goes back to the Morning Edition, ticked off
                if t.tag == "morning" then
                    UIManager:scheduleIn(0.6, function()
                        local fm = LifeOps._instance_fm
                        if fm then fm:showToday("morning", { page = "front" }) end
                    end)
                end
            end
            local rui = require("apps/reader/readerui").instance
            if rui and rui.document then UIManager:setDirty(rui.dialog, "ui") end
        end,
    })
end

-- the timer panel (from the pill, or the menu)
function LifeOps:showTimerSheet()
    -- running: the small menu (back to the edition, change the time left, end it)
    if Timer.running() then
        UIManager:show(TimerUI.RunSheet:new{
            on_change = function() if self.ui.dialog then UIManager:setDirty(self.ui.dialog, "ui") end end,
            on_edition = function(tag)
                local fm = LifeOps._instance_fm
                local target = fm or self
                UIManager:nextTick(function() target:showToday(tag == "night" and "night" or "morning") end)
            end,
        })
        return
    end
    local mins
    if self.chrome then
        local ok, info = pcall(self.chrome.pageInfo, self.chrome)
        if ok and info then mins = info.mins end
    end
    UIManager:show(TimerUI.Sheet:new{
        chapter_mins = mins,
        on_change = function() if self.ui.dialog then UIManager:setDirty(self.ui.dialog, "ui") end end,
    })
end

-- a page turn: the moment to say the time is up, and to note where the timer started
function LifeOps:onPageUpdate()
    if not self.ui.document then return end
    local t = Timer.get()
    if not t.ends then return end
    if not t.start_page then Timer.set("start_page", TimerUI.currentPage()) end
    if t.due or os.time() >= t.ends then
        UIManager:nextTick(function() LifeOps.showTimeUp() end)
    end
end


function LifeOps:homeOn() return G_reader_settings:nilOrTrue("lifeops_home") end

function LifeOps:showHome()
    if LifeOps._home and LifeOps._home.shown then
        LifeOps._home:reload(); UIManager:setDirty(LifeOps._home, "full"); return
    end
    local h = Home:new{}
    LifeOps._home = h
    UIManager:show(h, "full")
    h.shown = true
    if os.getenv("LIFEOPS_DEBUG_HOME") then -- test hook (desktop only)
        UIManager:scheduleIn(2, function() if h.bb then h.bb:writePNG(os.getenv("LIFEOPS_DEBUG_HOME")) end end)
    end
end

-- the "go home" gesture in the file browser lands on our home
function LifeOps:onHome()
    if self.ui.file_chooser and not self.ui.document and self:homeOn() then
        self:showHome()
        return true
    end
end

function LifeOps:lockOn() return G_reader_settings:nilOrTrue("lifeops_lock") end

-- Swap KOReader's sleep screen for ours, drawn fresh each time it sleeps.
-- the house icon in KOReader's file browser calls FileManager:onHome directly
function LifeOps:patchFileManagerHome()
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager._lifeops_patched then return end
    FileManager._lifeops_patched = true
    local orig = FileManager.onHome
    FileManager.onHome = function(fm, ...)
        if G_reader_settings:nilOrTrue("lifeops_home") and LifeOps._instance_fm then
            LifeOps._instance_fm:showHome()
            return true
        end
        return orig(fm, ...)
    end
end

-- finishing a book: mark it finished and show "You finished…" with what's next
-- no "Opening file '…'" box every time a book opens
function LifeOps:patchOpenToast()
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI._lifeops_quiet_open then return end
    ReaderUI._lifeops_quiet_open = true
    local orig = ReaderUI.showReaderCoroutine
    ReaderUI.showReaderCoroutine = function(rui, file, provider, seamless)
        local InfoMessage = require("ui/widget/infomessage")
        local origNew = InfoMessage.new
        InfoMessage.new = function(cls, o)
            if type(o) == "table" and type(o.text) == "string" and o.text:find("^Opening file") then o.invisible = true end
            return origNew(cls, o)
        end
        local ok, err = pcall(orig, rui, file, provider, seamless)
        InfoMessage.new = origNew
        if not ok then error(err) end
    end
end

function LifeOps:patchEndOfBook()
    local ok, ReaderStatus = pcall(require, "apps/reader/modules/readerstatus")
    if not ok or ReaderStatus._lifeops_patched then return end
    ReaderStatus._lifeops_patched = true
    local orig = ReaderStatus.onEndOfBook
    ReaderStatus.onEndOfBook = function(rs, ...)
        local file = rs.document and rs.document.file or ""
        if file:find("/lifeops/edition/", 1, true) then
            UIManager:nextTick(function() rs.ui:onHome() end)
            return true
        end
        if not G_reader_settings:nilOrTrue("lifeops_finish") then return orig(rs, ...) end
        local summary = rs.ui.doc_settings:readSetting("summary") or {}
        if summary.status ~= "complete" then
            summary.status = "complete"
            summary.modified = os.date("%Y-%m-%d")
            rs.ui.doc_settings:saveSetting("summary", summary)
            pcall(function() require("ui/widget/booklist").setBookInfoCacheProperty(file, "status", "complete") end)
        end
        rs.ui:saveSettings()
        UIManager:nextTick(function()
            UIManager:show(require("lifeops/shelf"):new{ route = { name = "finish", file = file } }, "full")
        end)
        return true
    end
end

function LifeOps:patchScreensaver()
    local Screensaver = require("ui/screensaver")
    if Screensaver._lifeops_patched then return end
    Screensaver._lifeops_patched = true
    local orig_setup = Screensaver.setup
    Screensaver.setup = function(ss, ...)
        orig_setup(ss, ...)
        if not ss.ui or not G_reader_settings:nilOrTrue("lifeops_lock") then return end
        local ok, bb = pcall(Lock.render)
        if ok and bb then
            ss.screensaver_type = "random_image"
            ss.image = bb
            ss.image_file = nil
            ss.screensaver_background = "white"
            ss.show_message = false
        else
            logger.warn("LifeOps: lock screen not drawn", bb)
        end
    end
end

-- remember where she is, for the lock screen's "Chapter 9: The Dock"
function LifeOps:rememberChapter()
    if not self.chrome or not self.ui.doc_settings then return end
    local md5 = self.ui.doc_settings:readSetting("partial_md5_checksum")
    if not md5 then return end
    local ok, info = pcall(self.chrome.pageInfo, self.chrome)
    if ok and info and info.chapter then
        local ch = Store.read("chapters", {})
        ch[md5] = info.chapter
        Store.write("chapters", ch)
    end
end

function LifeOps:onSuspend()
    self:rememberChapter()
    if self.ui.document then pcall(ReadestAuto.onSuspend, self.ui) end
    local m = LifeOps._today
    if m and m.shown then pcall(m.onSuspend, m) end
end

function LifeOps.chromeOn() return G_reader_settings:nilOrTrue("lifeops_chrome") end

-- Reader opened: draw the designed top and bottom lines
function LifeOps:onReaderReady()
    if not self.ui.view then return end
    pcall(ReadestAuto.ensureAuto, self.ui)
    Lock.saveCover(self.ui)
    self.chrome = Chrome.new(self)
    self.ui.view:registerViewModule("lifeops_chrome", self.chrome)
    -- a Daily Edition story: tap the top left ("‹ The Daily Edition") to go back to the edition
    local file = self.ui.document and self.ui.document.file or ""
    if file:find("/lifeops/edition/", 1, true) and self.ui.registerTouchZones then
        self.ui:registerTouchZones({ {
            id = "lifeops_edition_back",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 0.4, ratio_h = 0.06 },
            overrides = { "tap_forward", "tap_backward", "readermenu_tap", "readerconfigmenu_tap", "tap_top_left_corner" },
            handler = function() self.ui:onHome(); return true end,
        } })
    end
    -- tap the clock (top right) for the Light panel: light/dark, brightness, warmth
    if self.ui.registerTouchZones then
        self.ui:registerTouchZones({ {
            id = "lifeops_light",
            ges = "tap",
            screen_zone = { ratio_x = 0.7, ratio_y = 0, ratio_w = 0.3, ratio_h = 0.06 },
            overrides = { "tap_forward", "tap_backward", "readermenu_tap", "readerconfigmenu_tap", "tap_top_right_corner" },
            handler = function()
                if not self:chromeOn() then return false end
                self:showLight(); return true
            end,
        } })
    end
    -- tap the timer pill (bottom left) for the timer panel; elsewhere taps turn pages as usual
    if self.ui.registerTouchZones then
        self.ui:registerTouchZones({ {
            id = "lifeops_timer_pill",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0.95, ratio_w = 0.3, ratio_h = 0.05 },
            overrides = { "tap_forward", "tap_backward", "readerfooter_tap", "readermenu_tap", "readerconfigmenu_tap",
                "tap_left_bottom_corner", "tap_right_bottom_corner" },
            handler = function()
                if Timer.running() and self:chromeOn() then self:showTimerSheet(); return true end
                return false
            end,
        } })
    end
    if os.getenv("LIFEOPS_DEBUG_UPDATE") then -- test hook (desktop only)
        UIManager:scheduleIn(3, function() logger.info("UPDATETEST", self:checkUpdate(true)) end)
    end
    if os.getenv("LIFEOPS_DEBUG_LOCK") then -- test hook (desktop only)
        UIManager:scheduleIn(3, function()
            self:rememberChapter()
            local ok, bb = pcall(Lock.render)
            if ok then bb:writePNG(os.getenv("LIFEOPS_DEBUG_LOCK")) else logger.err("LOCKTEST", bb) end
        end)
    end
    if self:chromeOn() then
        self:hideStatusBar()
        self:fitMargins(false)
        self.chrome:startClock()
    end
end

-- KOReader's own status bar would draw over ours
function LifeOps:hideStatusBar()
    local f = self.ui.view and self.ui.view.footer
    if f and f.mode_list and f.mode ~= f.mode_list.off then
        f:applyFooterMode(f.mode_list.off)
        G_reader_settings:saveSetting("reader_footer_mode", f.mode_list.off)
    end
end

function LifeOps:onCloseDocument()
    -- closing a Daily Edition story: forget it as a "book" and go back to the edition
    local file = self.ui.document and self.ui.document.file
    if file and file:find("/lifeops/edition/", 1, true) then
        pcall(function() require("readhistory"):removeItemByPath(file) end)
        local back = Store.read("edition-return", {})
        back.back = true
        Store.write("edition-return", back)
    end
    self:rememberChapter()
    if self.chrome then self.chrome:stopClock() end
end

-- make sure the page text never runs into the top or bottom line
function LifeOps:fitMargins(force)
    local c = self.ui.document and self.ui.document.configurable
    if not c or not c.h_page_margins then return end
    local top, bottom = c.t_page_margin or 0, c.b_page_margin or 0
    if not force and top >= Chrome.TOP_MARGIN and bottom >= Chrome.BOTTOM_MARGIN then return end
    c.t_page_margin = math.max(top, Chrome.TOP_MARGIN)
    c.b_page_margin = math.max(bottom, Chrome.BOTTOM_MARGIN)
    c.sync_t_b_page_margins = 0
    self.ui:handleEvent(Event:new("SetPageMargins",
        { c.h_page_margins[1], c.t_page_margin, c.h_page_margins[2], c.b_page_margin }))
end

local function toast(text, secs)
    UIManager:show(InfoMessage:new{ text = text, timeout = secs or 2 })
end

function LifeOps:addToMainMenu(menu_items)
    menu_items.lifeops = {
        text = _("Life Ops"),
        sorting_hint = "tools",
        sub_item_table = {
            { text = _("Open my home screen"), callback = function()
                local me = LifeOps._instance_fm or self
                if self.ui.document then self.ui:onHome() end
                UIManager:nextTick(function() me:showHome() end)
            end },
            { text = _("My reading stats"), callback = function()
                UIManager:show(require("lifeops/shelf"):new{ route = { name = "stats" } }, "full")
            end },
            { text = _("Open my morning"), callback = function() UIManager:nextTick(function() self:showToday("morning") end) end },
            { text = _("Open the Daily Edition"), callback = function() UIManager:nextTick(function() self:showToday("daytime") end) end },
            { text = _("Open the Night Edition"), callback = function() UIManager:nextTick(function() self:showToday("night") end) end },
            { text = _("Light, dark, brightness and warmth"), callback = function() UIManager:nextTick(function() self:showLight() end) end },
            { text = _("Reading timer"), enabled_func = function() return self.ui.document ~= nil end,
              callback = function() self:showTimerSheet() end },
            { text = _("Sync now"), callback = function() self:sync({ manual = true }) end },
            { text = _("Test connection (saves nothing)"), callback = function() self:sync({ manual = true, dry_run = true }) end },
            {
                text = _("Check for updates"),
                callback = function()
                    NetworkMgr:runWhenOnline(function()
                        if not self:checkUpdate(true) then
                            if self._update_error then
                                toast(_("Couldn't update: ") .. self._update_error, 6)
                            else
                                toast(_("You're on the latest version") .. " (v" .. Updater.VERSION .. ")", 3)
                            end
                        end
                    end)
                end,
            },
            { text_func = function() return self:statusLine() end, keep_menu_open = true, callback = function() end },
            { text = _("Sync details"), callback = function() self:showSyncDetails() end },
            {
                text = _("My reader top and bottom lines"),
                checked_func = function() return self:chromeOn() end,
                callback = function()
                    G_reader_settings:flipNilOrTrue("lifeops_chrome")
                    if self.chrome then
                        if self:chromeOn() then self:hideStatusBar(); self:fitMargins(false); self.chrome:startClock() else self.chrome:stopClock() end
                        UIManager:setDirty(self.ui.dialog, "ui")
                    end
                end,
            },
            {
                text = _("My home screen"),
                checked_func = function() return self:homeOn() end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_home") end,
            },
            {
                text = _("My lock screen"),
                checked_func = function() return self:lockOn() end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_lock") end,
            },
            {
                text = _("Preview my lock screen"),
                callback = function()
                    local ok, bb = pcall(Lock.render)
                    if ok and bb then
                        local ImageViewer = require("ui/widget/imageviewer")
                        UIManager:show(ImageViewer:new{ image = bb, image_disposable = true, with_title_bar = false, fullscreen = true })
                    else
                        toast("Couldn't draw it: " .. tostring(bb), 5)
                    end
                end,
            },
            {
                text = _("Show my Today pages when I wake the Kindle"),
                checked_func = function() return G_reader_settings:nilOrTrue("lifeops_today") end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_today") end,
            },
            {
                text = _("Show \"You finished\" when I finish a book"),
                checked_func = function() return G_reader_settings:nilOrTrue("lifeops_finish") end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_finish") end,
            },
            {
                text = _("Connect to Calibre when I wake the Kindle"),
                checked_func = function() return CalibreAuto.on() end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_calibre_auto") end,
            },
            {
                text = _("Keep my place in step with Readest"),
                checked_func = function() return ReadestAuto.on() end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_readest_auto"); pcall(ReadestAuto.ensureAuto, self.ui) end,
            },
            {
                text = _("Spell check what I write"),
                checked_func = function() return G_reader_settings:nilOrTrue("lifeops_spellcheck") end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_spellcheck") end,
            },
            {
                text = _("Dark mode and warm light at night"),
                checked_func = function() return G_reader_settings:nilOrTrue("lifeops_dark_night") end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_dark_night") end,
            },
            {
                text = _("Sync when I wake the Kindle"),
                checked_func = function() return G_reader_settings:nilOrTrue("lifeops_auto") end,
                callback = function() G_reader_settings:flipNilOrTrue("lifeops_auto") end,
            },
        },
    }
end

-- what's waiting to go to Life Ops, and how the last requests went (status codes only)
function LifeOps:showSyncDetails()
    local q = Store.queue()
    local kinds = {}
    for _, e in ipairs(q) do kinds[e.kind or "?"] = (kinds[e.kind or "?"] or 0) + 1 end
    local lines = { "Waiting to send: " .. #q }
    for k, n in pairs(kinds) do table.insert(lines, "  " .. k .. ": " .. n) end
    local t = Api.tokens()
    table.insert(lines, "Tokens file: " .. (t and "found (write and read)" or "missing or incomplete"))
    local rj = Store.read("rejected", { entries = {} }).entries or {}
    if #rj > 0 then table.insert(lines, "Turned down by Life Ops and kept aside: " .. #rj) end
    local st = Store.read("state", {})
    if st.last_error then table.insert(lines, "Last error: " .. tostring(st.last_error)) end
    table.insert(lines, "Version: " .. Updater.VERSION .. " · plugin at " .. Updater.pluginDir())
    local ur = Store.read("update-result", nil)
    if ur then
        table.insert(lines, "Last update: v" .. tostring(ur.version) .. ", " .. tostring(ur.files) .. " files into " .. tostring(ur.dir)
            .. ((ur.failed and #ur.failed > 0) and (", FAILED: " .. table.concat(ur.failed, ", ")) or ", all placed"))
    end
    table.insert(lines, Store.selfTest())
    -- can the outgoing queue be written and read back? (a test entry, removed straight away)
    local before = #Store.queue()
    local probe = { id = "selftest-" .. os.time(), kind = "selftest", written_at = Core.iso(os.time()) }
    Store.enqueue(probe)
    local after = #Store.queue()
    Store.dropSent({ probe.id })
    table.insert(lines, "Queue test: " .. (after == before + 1 and "saved and read back OK" or ("FAILED (" .. before .. " → " .. after .. ")")))
    local M = package.loaded["lifeops/morning"]
    table.insert(lines, "Habit ticks: " .. ((M and M.setHabit) and "this version can send them" or "missing from the loaded code"))
    table.insert(lines, "Habit ticks sent this session: " .. tostring(_G.__lifeops_habit_ticks or 0))
    table.insert(lines, "")
    table.insert(lines, "Recent requests (newest last):")
    table.insert(lines, Api.readLog())
    UIManager:show(require("ui/widget/textviewer"):new{ title = "Life Ops sync details", text = table.concat(lines, "\n"), justified = false })
end

function LifeOps:statusLine()
    local st = Store.read("state", {})
    if not Api.tokens() then return _("No tokens yet: add koreader/lifeops_tokens.txt") end
    if not st.last_sync then return _("Not synced yet") end
    local line = os.date("Last sync: %a %I:%M %p", st.last_sync):gsub(" 0", " ")
    if st.last_error then line = line .. " · " .. st.last_error end
    local waiting = #Store.queue()
    if waiting > 0 then line = line .. " · " .. waiting .. " waiting" end
    return line .. " · v" .. Updater.VERSION
end

-- Wake: run a sync if one is due. Small delay so the screen redraws first.
function LifeOps:onResume()
    Timer.check()
    -- only one plugin instance should open the Morning Edition (the top-most app)
    local rui = require("apps/reader/readerui").instance
    local mine = (rui and rui.document) and (self.ui == rui) or (not (rui and rui.document) and self.ui.file_chooser)
    if mine then
        self:applyNight()
        local m = LifeOps._today
        if m and m.shown then
            -- the part of the day moved on while it slept: swap to the right page
            if m.part ~= Core.part(os.time()) then m:close(); UIManager:scheduleIn(0.5, function() self:showTodayIfDue() end)
            else pcall(m.onResume, m); m:refresh(true) end
        else
            UIManager:scheduleIn(0.5, function() self:showTodayIfDue() end)
        end
    end
    -- already online (Wi-Fi left on): Readest and Calibre straight away
    if mine and NetworkMgr:isConnected() then
        UIManager:scheduleIn(1, function() self:onlineChores() end)
    end
    if not G_reader_settings:nilOrTrue("lifeops_auto") or not Api.tokens() then return end
    local due = Core.isDue(Store.read("state", {}), os.time())
    if due then UIManager:scheduleIn(2, function() self:sync({ auto = true }) end) end
end

-- things to do whenever the Kindle is online: Readest catch-up, look for Calibre
function LifeOps:onlineChores()
    local rui = require("apps/reader/readerui").instance
    if rui and rui.document then pcall(ReadestAuto.catchUp, rui) end
    -- covers for books finished elsewhere: a few at a time, never while a book is open
    if not (rui and rui.document) and not LifeOps._covers_busy then
        LifeOps._covers_busy = true
        local ok, n = pcall(function() return require("lifeops/fixes").fetchFableCovers(5) end)
        LifeOps._covers_busy = false
        if ok and n and n > 0 then Api.log("covers: " .. n .. " found on Open Library") end
    end
    if LifeOps._calibre_tried_at and os.time() - LifeOps._calibre_tried_at < 60 then return end
    LifeOps._calibre_tried_at = os.time()
    local ui = (rui and rui.document) and rui or (LifeOps._instance_fm and LifeOps._instance_fm.ui) or self.ui
    pcall(CalibreAuto.try, ui)
end

function LifeOps:sync(opts)
    opts = opts or {}
    if busy then return end
    if not Api.tokens() then
        if opts.manual then toast(_("Life Ops tokens not found.\nCopy lifeops_tokens.txt into the koreader folder."), 5) end
        return
    end
    local wifi_was_on = NetworkMgr:isWifiOn()
    busy = true
    if opts.auto then toast(_("Syncing…"), 2) end
    local tries = opts.tries or 0
    local finished = false
    -- the morning (or day/night) bundle still missing after this attempt? try again soon:
    -- waking often means Wi-Fi is still connecting, or the first request fails
    local function retryIfNeeded()
        if not opts.auto or tries >= 3 then return end
        if not Core.isDue(Store.read("state", {}), os.time()) then return end
        local fetched = (Store.read("state", {}).fetched or {})[Core.logicalDate(os.time()) .. ":" .. Core.part(os.time())]
        if fetched then return end
        local wait = ({ 20, 60, 180 })[tries + 1]
        Api.log("sync: today's page not in yet, trying again in " .. wait .. "s")
        UIManager:scheduleIn(wait, function() self:sync({ auto = true, tries = tries + 1 }) end)
    end
    NetworkMgr:runWhenOnline(function()
        if finished then return end
        local ok, err = pcall(function() self:doSync(opts) end)
        finished = true
        busy = false
        if not ok then logger.err("LifeOps sync failed", err); Api.log("sync error: " .. tostring(err)) end
        self:onlineChores()
        retryIfNeeded()
        if opts.auto and not wifi_was_on and not CalibreAuto.connected() then
            UIManager:scheduleIn(1, function() NetworkMgr:turnOffWifi() end)
        end
    end)
    -- runWhenOnline may never call back (Wi-Fi still connecting, or refused): unlock and retry
    UIManager:scheduleIn(75, function()
        if finished then return end
        finished = true
        busy = false
        retryIfNeeded()
    end)
end

function LifeOps:doSync(opts)
    local now = os.time()
    local state = Store.read("state", {})
    local since = (state.last_sent or (now - 400 * 86400)) - Core.OVERLAP
    local report = {}

    -- the finished-elsewhere list kept on the Kindle: hand it to Life Ops once
    do
        local fb = Store.read("fable", {})
        if type(fb.list) == "table" and #fb.list > 0 and not fb.sent then
            local books = {}
            for _, e in ipairs(fb.list) do table.insert(books, { title = e[1], author = e[2], source = "fable" }) end
            Today.queue("finished_elsewhere_import", { source = "fable", books = books, aliases = fb.aliases or {} })
            fb.sent = true
            Store.write("fable", fb)
        end
    end

    -- 1. Today entries written on the Kindle (first, so nothing else can hold them up)
    local queue = Store.queue()
    Api.log("sync: " .. #queue .. " entries waiting")
    if #queue > 0 then
        local chunk = {}
        for i = 1, math.min(#queue, 200) do chunk[i] = queue[i] end
        local r, eerr, ecode = Api.entries({ device = "kindle-pw6", dry_run = opts.dry_run or false, entries = chunk })
        -- Life Ops turned the batch down as a whole (one bad entry?): send them one at a
        -- time, so one problem entry can't hold up everything else. Any it still turns
        -- down are kept aside in rejected.json, never thrown away.
        if not r and not opts.dry_run and (ecode == 400 or ecode == 422) then
            local sent_ids, rejected = {}, Store.read("rejected", { entries = {} })
            rejected.entries = rejected.entries or {}
            for _, e in ipairs(chunk) do
                local r1, _, c1 = Api.entries({ device = "kindle-pw6", dry_run = false, entries = { e } })
                if r1 then table.insert(sent_ids, e.id)
                elseif c1 == 400 or c1 == 422 then table.insert(rejected.entries, e); table.insert(sent_ids, e.id) end
            end
            Store.write("rejected", rejected)
            Store.dropSent(sent_ids)
            table.insert(report, #sent_ids .. " entries sent one by one")
        elseif r and not opts.dry_run then
            local ids = {}
            for _, e in ipairs(chunk) do table.insert(ids, e.id) end
            Store.dropSent(ids) -- saved, duplicate or rejected: none should be resent unchanged
            table.insert(report, string.format("%d entries sent", #chunk))
        elseif not r then
            table.insert(report, "Entries not sent: " .. tostring(eerr) .. " (kept for next time)")
        end
    end

    -- 2. what's on screen first: this part of the day's bundle and the weather, so the
    -- morning fills in straight away even if a slower step below fails
    local part = Core.part(now)
    local prev = Store.read("today-" .. part, {})
    local have = part == "daytime" and prev.date == Core.logicalDate(now) and type(prev.edition) == "table"
        and prev.edition.version or nil
    local today = Api.today(part, have)
    if not today then today = Api.today(part, have) end -- the first request after waking can fail
    if today then
        if type(today.settings) == "table" then
            Store.write("kindle-settings", today.settings)
            Core.setParts(today.settings.parts)
        end
        if today.edition == "unchanged" then today.edition = prev.edition end
        Store.write("today-" .. part, today)
        state.fetched = state.fetched or {}
        state.fetched[Core.logicalDate(now) .. ":" .. part] = now
        -- forget fetch marks older than a week
        for k in pairs(state.fetched) do
            if k:sub(1, 10) < os.date("%Y-%m-%d", now - 7 * 86400) then state.fetched[k] = nil end
        end
    end

    pcall(Weather.fetch)
    Store.write("state", state)
    do
        local m = LifeOps._today
        if m and m.shown then pcall(m.reload, m); pcall(UIManager.forceRePaint, UIManager) end
    end

    -- 3. reading
    local books, rows, highlights = Collect.gather(since)
    local body = Core.buildSync(books, rows, highlights, now)
    body.dry_run = opts.dry_run or false
    local res, err = Api.sync(body)
    if not res then
        state.last_error = err
        Store.write("state", state)
        if opts.manual then toast(_("Sync failed: ") .. tostring(err), 4) end
        if opts.dry_run then return end
        res = { failed = true }
        table.insert(report, "Reading not sent: " .. tostring(err) .. " (will retry)")
    end
    if res.failed then
        -- keep going: months, stats and the update check don't depend on it
    elseif opts.dry_run then
        table.insert(report, string.format("Would send %d books, %d sittings, %d highlights",
            res.would_books_upserted or 0, res.would_sessions_inserted or 0, res.would_highlights_inserted or 0))
    else
        state.last_sent = now
        table.insert(report, string.format("%d books · %d sittings", res.books_upserted or 0, res.sessions_inserted or 0))
    end

    if opts.dry_run then
        toast(_("Connection OK.\n") .. table.concat(report, "\n"), 5)
        return
    end

    -- this month and last (for the monthly summary), and the series and authors of what she's reading
    pcall(function()
        local RS = require("lifeops/readstats")
        local ym = os.date("%Y-%m")
        for _, m in ipairs({ ym, RS.prevMonth(ym) }) do
            local r = Api.month(m)
            if r then Store.write("month-" .. m, r) end
        end
        local seen = {}
        for _, b in ipairs(Lock.currentBooks()) do
            local lib = require("lifeops/library")
            for _, bk in ipairs(select(1, lib.load()) or {}) do
                if bk.file == b.file then
                    if bk.author ~= "" and not seen["a" .. bk.author] then
                        seen["a" .. bk.author] = true
                        local r = Api.author(bk.author); if r then Store.write("author-" .. bk.author, r) end
                    end
                    if bk.series and not seen["s" .. bk.series] then
                        seen["s" .. bk.series] = true
                        local r = Api.series(bk.series); if r then Store.write("series-" .. bk.series, r) end
                    end
                end
            end
        end
    end)

    -- 4. stats for home and lock screens
    local stats = Api.stats()
    if stats then Store.write("stats", stats) end
    -- books finished elsewhere: once Life Ops keeps the list, it's the one to use
    if stats and type(stats.finished_elsewhere) == "table" and #stats.finished_elsewhere > 0 then
        local old = Store.read("fable", {})
        local list = {}
        for _, f in ipairs(stats.finished_elsewhere) do
            if type(f) == "table" and type(f.title) == "string" then
                table.insert(list, { f.title, type(f.author) == "string" and f.author or "", type(f.finished_on) == "string" and f.finished_on or nil })
            end
        end
        if #list > 0 then
            Store.write("fable", { list = list, aliases = type(stats.finished_elsewhere_aliases) == "table" and stats.finished_elsewhere_aliases or old.aliases or {}, from = "Life Ops", sent = true })
            pcall(function() require("lifeops/finished").reset() end)
        end
    end

    state.last_sync = now
    if not res.failed then state.last_error = nil end
    Store.write("state", state)
    local m = LifeOps._today
    if m and m.shown then pcall(m.reload, m) end
    -- a new edition (or the night's page) may be waiting
    if not (m and m.shown) then UIManager:nextTick(function() self:showTodayIfDue() end) end

    -- the spell-check word list, if it isn't here yet
    if pcall(Updater.ensureData) then require("lifeops/spelling").reset() end

    -- 5. a newer version of this plugin? install it and restart
    if self:checkUpdate(opts.manual) then return end
    if opts.manual then toast(_("Synced.\n") .. table.concat(report, "\n"), 3) end
end

-- true when an update was installed (KOReader is about to restart)
function LifeOps:checkUpdate(loud)
    local ok, res, version, notes = pcall(Updater.run)
    if ok and res == "updated" then
        local msg = _("Kindle updated") .. " (v" .. tostring(version) .. ")" .. (notes and ("\n" .. notes) or "") .. _("\nRestarting…")
        UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
        UIManager:scheduleIn(3, function() UIManager:restartKOReader() end)
        return true
    end
    if not ok or not res then
        logger.warn("LifeOps: update check failed", res, version)
        self._update_error = tostring(version or res)
    else
        self._update_error = nil
    end
    return false
end

return LifeOps
