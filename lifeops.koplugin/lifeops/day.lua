--[[
The Daily Edition (10 AM – 9 PM). Follows the final boards:
  D2_Today   the unlock page: midday check-in, today's lead, what's inside
  D2_Front   the front page: lead, news in brief, from your inbox, the sections
             (further pages: everything else in today's edition)
  T_DAY_Article  a story or newsletter, opened in KOReader's own reader so it
             reflows in her reading font; closing it comes back here
]]
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local Store = require("lifeops/store")
local Today = require("lifeops/today")
local Morning = require("lifeops/morning")

local px = Canvas.px
local TRACK = Canvas.TRACK

local BRIEF = { UK = true, Canada = true, World = true }
local INBOX = "From your inbox"

-- the Daily Edition borrows the check-in and masthead drawing from the morning
local Day = Morning:extend{
    name = "lifeops_day",
}

function Day:setup()
    self.now = os.time()
    self.bundle = Today.bundleFor("daytime", self.now)
    self.s = Today.state(self.now, "day")
    self.s.pending = self.s.pending or {}
    self.s.notes = self.s.notes or {}
    self.page = self.page or "front"
    self.ed_page = self.ed_page or 1
end

function Day:reload()
    self.bundle = Today.bundleFor("daytime", os.time())
    if self.shown then self:refresh(true) end
end

function Day:edition() return type(self.bundle.edition) == "table" and self.bundle.edition or nil end

local function clockOf(iso)
    if not iso then return nil end
    local y, mo, d, h, mi = tostring(iso):match("(%d+)%-(%d+)%-(%d+)T(%d+):(%d+)")
    if not y then return nil end
    local utc = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = 0 })
    -- the time is UTC; shift to local
    local offset = os.time() - os.time(os.date("!*t"))
    return Core.clock(utc + offset)
end

-- sections split the way the front page lays them out
function Day:groups(ed)
    local brief, inbox, rest = {}, {}, {}
    for _, sec in ipairs(type(ed.sections) == "table" and ed.sections or {}) do
        for _, it in ipairs(type(sec.items) == "table" and sec.items or {}) do
            it.section = it.section or sec.name
            if sec.name == INBOX then table.insert(inbox, it)
            elseif BRIEF[sec.name] then table.insert(brief, it)
            else table.insert(rest, it) end
        end
    end
    return brief, inbox, rest
end

local function sumMins(list)
    local m = 0
    for _, it in ipairs(list) do m = m + (tonumber(it.minutes) or 0) end
    return m
end

-- ---------- opening a story in the reader ----------

local function esc(s)
    return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function Day:openArticle(item)
    local ed = self:edition() or {}
    local a = type(ed.articles) == "table" and ed.articles[item.id] or nil
    if not a or not a.body_html then
        UIManager:show(require("ui/widget/infomessage"):new{ text = "The full story isn't in today's edition.", timeout = 3 })
        return
    end
    local dir = DataStorage:getSettingsDir() .. "/lifeops/edition"
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local file = dir .. "/" .. (self.bundle.date or "today") .. "-" .. tostring(item.id):gsub("[^%w%-]", "") .. ".html"
    local inbox = item.section == INBOX
    local meta = (inbox and ("From " .. esc(a.source or item.source) .. (a.published_at and (" · arrived " .. esc(clockOf(a.published_at) or "")) or ""))
        or esc(a.source or item.source or "")) .. (item.minutes and (" · " .. item.minutes .. " min read") or "")
    local html = table.concat({
        '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><meta charset="utf-8"/>',
        "<title>The Daily Edition · ", esc(a.headline or item.headline), "</title>",
        "<style>",
        ".kick{font-size:0.65em;letter-spacing:0.12em;text-transform:uppercase;font-weight:bold;margin:0 0 0.4em 0}",
        "h1{font-size:1.6em;line-height:1.15;margin:0 0 0.3em 0;text-align:left;page-break-before:auto !important;page-break-after:avoid !important}",
        "h1,h2,h3,p,blockquote{page-break-before:auto !important}",
        ".stand{font-style:italic;margin:0 0 0.6em 0}",
        ".meta{font-size:0.7em;border-top:1px solid #999;border-bottom:1px solid #999;padding:0.3em 0;margin:0 0 1.2em 0}",
        "blockquote{border-top:2px solid #000;border-bottom:2px solid #000;text-align:center;font-style:italic;margin:1em 1.5em;padding:0.6em 0}",
        "img{max-width:100%}",
        ".credit{font-size:0.7em;margin-top:2em;border-top:1px solid #999;padding-top:0.4em}",
        "</style></head><body>",
        '<p class="kick">', esc(inbox and (a.source or item.source) or ((item.section or "") .. " · " .. (a.source or item.source or ""))), "</p>",
        "<h1>", esc(a.headline or item.headline), "</h1>",
        item.deck and ('<p class="stand">' .. esc(item.deck) .. "</p>") or "",
        '<p class="meta">', meta, "</p>",
        a.body_html,
        a.url and ('<p class="credit">Read the original: ' .. esc(a.url) .. "</p>") or "",
        "</body></html>",
    })
    local f = io.open(file, "w")
    if not f then return end
    f:write(html)
    f:close()
    -- remember where we were, so closing the story comes back to this page
    Store.write("edition-return", { page = self.page, ed_page = self.ed_page, file = file })
    self:close()
    for _, wgt in ipairs(UIManager._window_stack or {}) do
        if wgt.widget and wgt.widget.name == "lifeops_home" then wgt.widget:close() end
    end
    local ReaderUI = require("apps/reader/readerui")
    local rui = ReaderUI.instance
    if rui and rui.document then rui:switchDocument(file) else ReaderUI:showReader(file) end
end

-- ---------- the unlock page (D2_Today) ----------

function Day:masthead(x, y, w, title, right)
    local fg, grey = self:fg(), self:grey()
    self:text("TESSA'S EDITION", self.F.kick, x, y, grey)
    self:textRight("VOL. I · NO. " .. tonumber(os.date("%j", self.now)), self.F.kick, x + w, y, grey)
    y = y + px(14)
    local mh = self:lineHeight(self.F.mast)
    self:textCenter(title, self.F.mast, x, w, y - px(4))
    y = y + mh - px(6)
    self:rule(x, y, w)
    local date = os.date("%A, %B ", self.now):upper() .. tonumber(os.date("%d", self.now)) .. os.date(", %Y", self.now)
    self:text(date, self.F.kick, x, y + px(6), fg)
    self:textCenter("LONDON", self.F.kick, x, w, y + px(6), fg)
    self:textRight(right or Core.clock(os.time()), self.F.kick, x + w, y + px(6), fg)
    y = y + px(22)
    self:doubleRule(x, y, w)
    return y + px(4)
end

function Day:lead(ed, x, y, w, big)
    local l = type(ed.lead) == "table" and ed.lead or nil
    if not l then return y end
    self:kicker("Today's lead · " .. (l.source or ""), x, y)
    y = y + px(18)
    local hf = Canvas.face("CormorantGaramond-SemiBold.ttf", big and 28 or 26)
    local top = y
    y = y + self:para(l.headline or "", hf, x, y, w, nil, 3) + px(4)
    if l.deck and l.deck ~= "" then y = y + self:para(l.deck, self.F.ital, x, y, w, self:grey(), 2) + px(4) end
    if big then
        local has = type(ed.articles) == "table" and ed.articles[l.id]
        if has then
            self:text("Full article · " .. (l.minutes or 1) .. " min", self.F.small, x, y + px(2), self:grey())
            y = y + px(20)
        end
    end
    local l2 = l
    l2.section = l2.section or "Lead"
    self:hit(x, top, w, y - top, function() self:openArticle(l2) end)
    return y
end

function Day:drawFront()
    local x, w = px(24), self.W - px(48)
    local y = self:masthead(x, px(22), w, "The Daily Edition") + px(16)
    local due = Today.checkins(self.bundle, self.s)
    self.front_checkins = { due[1], due[2] }
    if due[1] then
        local top = y
        local ix, iw = x + px(14), w - px(28)
        local yy = top + px(12)
        self:kicker("Midday check-in", ix, yy)
        yy = yy + px(20)
        for i = 1, math.min(2, #due) do yy = yy + self:checkin(due[i], ix, yy, iw) + px(14) end
        local dw = self:width("Dismiss", self.F.small)
        self:text("Dismiss", self.F.small, ix + iw - dw, yy - px(4))
        self:rule(ix + iw - dw, yy - px(4) + self:lineHeight(self.F.small), dw)
        self:hit(ix + iw - dw - px(20), yy - px(14), dw + px(40), px(34), function()
            Today.dismiss(self.s, { due[1], due[2] }); Today.save(self.s); self:refresh(true)
        end)
        yy = yy + px(16)
        self:box(x, top, w, yy - top)
        y = yy + px(18)
    end
    y = self:habitsBox(x, y, w, due[1] and 2 or 3)
    local ed = self:edition()
    if ed then
        y = self:lead(ed, x, y, w) + px(14)
        self:rule(x, y, w)
        y = y + px(16)
        self:kicker("In today's edition", x, y)
        y = y + px(20)
        local brief, inbox, rest = self:groups(ed)
        local function names(list, key, lower)
            local seen, out = {}, {}
            for _, it in ipairs(list) do
                local n = it[key]
                if n and not seen[n] then seen[n] = true; table.insert(out, lower and #out > 0 and n:lower() or n) end
            end
            return table.concat(out, ", ")
        end
        local rows = {}
        if #brief > 0 then table.insert(rows, { "News in brief: " .. names(brief, "section"), sumMins(brief) }) end
        if #inbox > 0 then table.insert(rows, { "From your inbox: " .. names(inbox, "source"), sumMins(inbox) }) end
        if #rest > 0 then table.insert(rows, { names(rest, "section", true), sumMins(rest) }) end
        local limit = self.H - px(120)
        for _, r in ipairs(rows) do
            if y + px(28) > limit then break end
            self:text(r[1], self.F.body, x, y + px(6), self:fg(), w - px(60))
            self:textRight(math.max(1, r[2]) .. " min", self.F.small, x + w, y + px(8), self:grey())
            self:rule(x, y + px(27), w, TRACK)
            self:hit(x, y, w, px(28), function() self:openEdition() end)
            y = y + px(28)
        end
    else
        y = y + px(10)
        self:para("Today's edition arrives with the next sync after 10 AM. Tools › Life Ops › Sync now brings it in.", self.F.ital, x, y, w, self:grey())
    end
    local by = self.H - px(110)
    if ed then
        local ready = clockOf(ed.built_at) or "10:00 AM"
        local upd = ed.updated_at and clockOf(ed.updated_at)
        self:bigButton("Read today's edition", "Ready since " .. ready .. (upd and upd ~= ready and (" · updated " .. upd) or ""), by,
            function() self:openEdition() end)
    end
    local rui = require("apps/reader/readerui").instance
    self:link((rui and rui.document) and "Back to my book" or "Go to my library", by + px(78), function() self:leave() end)
end

function Day:openEdition()
    self:commitCheckins(self.front_checkins)
    Today.daySeen(self.now)
    self.page, self.ed_page = "edition", 1
    self:refresh(true)
end

-- ---------- the front page (D2_Front) and the pages after it ----------

function Day:editionPages(ed)
    local brief, inbox, rest = self:groups(ed)
    -- page 1 shows up to 5 brief, 3 inbox and the first story of four sections
    local p1_brief, p1_inbox, p1_sections, more = {}, {}, {}, {}
    for i, it in ipairs(brief) do if i <= 5 then table.insert(p1_brief, it) else table.insert(more, it) end end
    for i, it in ipairs(inbox) do if i <= 3 then table.insert(p1_inbox, it) else table.insert(more, it) end end
    local seen = {}
    for _, it in ipairs(rest) do
        if not seen[it.section] and #p1_sections < 4 then seen[it.section] = true; table.insert(p1_sections, it)
        else table.insert(more, it) end
    end
    return p1_brief, p1_inbox, p1_sections, more
end

function Day:item(it, x, y, w, kicker, tappable, deck_lines)
    self:kicker(kicker, x, y)
    y = y + px(15)
    local hf = Canvas.face("CormorantGaramond-SemiBold.ttf", 17)
    local top = y - px(15)
    y = y + self:para(it.headline or "", hf, x, y, w, nil, 2) + px(2)
    if deck_lines and it.deck and it.deck ~= "" then
        y = y + self:para(it.deck, self.F.small, x, y, w, self:grey(), deck_lines) + px(2)
    end
    if tappable then
        self:text((it.source or "") .. (it.minutes and (" · " .. it.minutes .. " min") or ""), self.F.small, x, y, self:grey(), w)
        y = y + px(16)
        self:hit(x, top, w, y - top, function() self:openArticle(it) end)
    end
    return y + px(6)
end

function Day:drawEdition()
    local ed = self:edition()
    if not ed then self.page = "front"; return self:drawFront() end
    local x, w = px(24), self.W - px(48)
    local built = clockOf(ed.built_at)
    local y = self:masthead(x, px(22), w, "The Daily Edition", (built or "10:00 AM") .. " EDITION") + px(16)
    local p1_brief, p1_inbox, p1_sections, more = self:editionPages(ed)
    local per_more = 7
    self.ed_pages = 1 + math.ceil(#more / per_more)
    if self.ed_page == 1 then
        y = self:lead(ed, x, y, w, true) + px(10)
        self:rule(x, y, w)
        y = y + px(14)
        local colw = math.floor((w - px(24)) / 2)
        local lx, rx = x, x + colw + px(24)
        local ly, ry = y, y
        self:kicker("News in brief", lx, ly)
        ly = ly + px(14)
        ly = ly + self:para("Headlines and summaries from the source. Not full articles.", self.F.small, lx, ly, colw, self:grey(), 2) + px(8)
        local bottom_reserved = self.H - px(150)
        for _, it in ipairs(p1_brief) do
            if ly > bottom_reserved - px(60) then break end
            ly = self:item(it, lx, ly, colw, (it.section or "") .. " · " .. (it.source or ""), false, 1)
            self:rule(lx, ly - px(2), colw, self:fg())
            ly = ly + px(8)
        end
        self:kicker("From your inbox", rx, ry)
        ry = ry + px(16)
        for _, it in ipairs(p1_inbox) do
            ry = self:item(it, rx, ry, colw, it.source or "", true)
            self:rule(rx, ry - px(2), colw, self:fg())
            ry = ry + px(8)
        end
        local colbottom = math.max(ly, ry)
        self.bb:paintRect(x + colw + px(12), y, math.max(1, px(0.5)), colbottom - y, self:fg())
        y = colbottom + px(8)
        if #p1_sections > 0 then
            self:rule(x, y, w)
            y = y + px(12)
            local n = #p1_sections
            local sw = math.floor((w - (n - 1) * px(14)) / n)
            for i, it in ipairs(p1_sections) do
                local sx = x + (i - 1) * (sw + px(14))
                self:item(it, sx, y, sw, it.section or "", true)
                if i > 1 then self.bb:paintRect(sx - px(7), y, math.max(1, px(0.5)), px(70), self:line()) end
            end
        end
    else
        self:kicker("More in today's edition", x, y)
        y = y + px(22)
        local first = (self.ed_page - 2) * per_more
        for i = first + 1, math.min(#more, first + per_more) do
            local it = more[i]
            y = self:item(it, x, y, w, (it.section or "") .. " · " .. (it.source or ""), it.section ~= nil and not BRIEF[it.section], 2)
            self:rule(x, y - px(2), w, TRACK)
            y = y + px(10)
        end
    end
    -- footer
    local fy = self.H - px(40)
    self:rule(x, fy - px(10), w)
    local upd = ed.updated_at and clockOf(ed.updated_at)
    local left = upd and ("Updated " .. upd .. (ed.new_count and (" · " .. ed.new_count .. " new stories") or "")) or ("Ready since " .. (built or "10:00 AM"))
    self:text(left, self.F.small, x, fy)
    if self.ed_pages > 1 then
        self:textCenter("Page " .. self.ed_page .. " of " .. self.ed_pages .. "  ›", self.F.small, x, w, fy, self:grey())
        self:hit(x + math.floor(w / 3), fy - px(14), math.floor(w / 3), px(40), function() self:onPageSwipe("west") end)
    end
    self:textRight("Library ›", self.F.small, x + w, fy)
    self:hit(x + w - px(100), fy - px(14), px(100), px(40), function() self:leave() end)
end

function Day:onPageSwipe(dir)
    if self.page == "habits" then return self:habitsSwipe(dir) end
    if self.page ~= "edition" then return end
    if dir == "west" and self.ed_page < (self.ed_pages or 1) then self.ed_page = self.ed_page + 1; self:refresh(true)
    elseif dir == "east" then
        if self.ed_page > 1 then self.ed_page = self.ed_page - 1 else self.page = "front" end
        self:refresh(true)
    end
end

function Day:leave()
    if self.editing then self:stopEdit() end
    self:commitCheckins(self.front_checkins)
    Today.daySeen(self.now)
    self:close()
    if self.on_leave then self.on_leave() end
end

function Day:draw()
    if self.page == "edition" then return self:drawEdition() end
    if self.page == "habits" then return self:drawHabitsPage() end
    return self:drawFront()
end

function Day:onSuspend()
    if self.editing then self:stopEdit() end
    Today.save(self.s)
end
function Day:onResume() self.now = os.time() end

return Day
