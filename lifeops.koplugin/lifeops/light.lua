--[[
The "Light" panel, from the bottom of the screen:

  Light | Dark          one tap; brightness and warmth never change it
  Brightness  − ▬▬▬▬ +  tap the bar to jump, or step with − / +
  Warmth      − ▬▬▬▬ +
  Dark at 9 PM          the automatic switch, on or off

Opened from the half-moon next to search on the home screen, from the clock
(top right) while reading, and from the Life Ops menu.
]]
local UIManager = require("ui/uimanager")

local Canvas = require("lifeops/canvas")
local Core = require("lifeops/core")
local Store = require("lifeops/store")

local px = Canvas.px

local Light = {}

local function powerd()
    local Device = require("device")
    return Device, Device.powerd
end

function Light.isDark() return G_reader_settings:isTrue("night_mode") end

-- flip KOReader's night mode (the whole screen inverts). Nothing else changes.
function Light.setDark(on)
    if Light.isDark() == on then return false end
    local Screen = require("device").screen
    Screen:toggleNightMode()
    local rui = require("apps/reader/readerui").instance
    if rui and rui.document and rui.document.provider == "crengine" then pcall(function() rui.document:resetCallCache() end) end
    UIManager:ToggleNightMode(on)
    G_reader_settings:saveSetting("night_mode", on)
    UIManager:setDirty("all", "full")
    return true
end

-- her own choice: remember it so the 9 PM switch doesn't undo it tonight,
-- and so a dark screen she chose by day isn't turned off at 5 AM
function Light.choose(on)
    local now = os.time()
    local night = Core.part(now) == "night"
    local auto = Store.read("autodark", {})
    Store.write("autodark", { date = night and Core.logicalDate(now) or auto.date, on = night and on or false })
    return Light.setDark(on)
end

function Light.brightness()
    local Device, p = powerd()
    if not (Device:hasFrontlight() and p) then return nil end
    return p:frontlightIntensity(), p.fl_min, p.fl_max
end

function Light.setBrightness(v)
    local Device, p = powerd()
    if not (Device:hasFrontlight() and p) then return end
    v = math.max(p.fl_min, math.min(p.fl_max, math.floor(v + 0.5)))
    if v > p.fl_min and not p:isFrontlightOn() then p:turnOnFrontlight() end
    p:setIntensity(v)
    G_reader_settings:saveSetting("frontlight_intensity", v)
end

function Light.warmth()
    local Device, p = powerd()
    if not (Device:hasNaturalLight() and p) then return nil end
    return p:frontlightWarmth(), 0, 100
end

function Light.setWarmth(v)
    local Device, p = powerd()
    if not (Device:hasNaturalLight() and p) then return end
    v = math.max(0, math.min(100, math.floor(v + 0.5)))
    p:setWarmth(v)
    G_reader_settings:saveSetting("frontlight_warmth", v)
    -- warmth chosen at night becomes tonight's (and future nights') warm light
    if Core.part(os.time()) == "night" then G_reader_settings:saveSetting("lifeops_night_warmth", v) end
end

-- ---------- the panel ----------

local Sheet = Canvas:extend{
    name = "lifeops_lightsheet",
    covers_fullscreen = false,
    modal = true,
}

function Sheet:setup()
    local h = px(372)
    self.area = { x = 0, y = self.H - h, w = self.W, h = h }
end

-- a − bar + row. get() -> value, min, max; set(v); step in the value's own units
function Sheet:slider(label, x, y, w, get, set, step, off_text)
    local v, lo, hi = get()
    self:text(label, self.F.body, x, y)
    if not v then
        self:textRight(off_text, self.F.small, x + w, y + px(3), Canvas.GREY)
        return y + px(40)
    end
    local pct = math.floor((v - lo) / (hi - lo) * 100 + 0.5)
    self:textRight(pct .. "%", self.F.bodym, x + w, y)
    y = y + px(32)
    local b, bh = px(44), px(44)
    -- − and + buttons
    self:button("−", x, y, b, bh, nil, function() set(v - step); self:changed() end, self.F.btn, 22)
    self:button("+", x + w - b, y, b, bh, nil, function() set(v + step); self:changed() end, self.F.btn, 22)
    -- the bar
    local tx, tw = x + b + px(14), w - 2 * b - px(28)
    local ty, th = y + math.floor(bh / 2) - px(3), px(6)
    self:fillBox(tx, ty, tw, th, Canvas.TRACK, 3)
    local fw = math.floor(tw * (v - lo) / (hi - lo))
    if fw > 0 then self:fillBox(tx, ty, fw, th, Canvas.BLACK, 3) end
    local k = px(18)
    self:fillBox(tx + fw - math.floor(k / 2), ty + math.floor(th / 2) - math.floor(k / 2), k, k, Canvas.BLACK, math.floor(k / 2))
    self:hit(tx - px(8), y, tw + px(16), bh, function(hx)
        local f = math.max(0, math.min(1, ((hx or tx) - tx) / tw))
        set(lo + f * (hi - lo)); self:changed()
    end)
    return y + bh + px(18)
end

function Sheet:changed()
    self:refresh()
end

function Sheet:draw()
    local a = self.area
    self.bb:paintRect(a.x, a.y, a.w, a.h, Canvas.WHITE)
    self.bb:paintRect(a.x, a.y, a.w, px(1.5), Canvas.BLACK)
    local x, w = px(24), self.W - px(48)
    local y = a.y + px(18)
    self:text("Light", Canvas.face("CormorantGaramond-SemiBold.ttf", 22), x, y)
    self:textRight("Brightness and warmth never switch the mode", self.F.small, x + w, y + px(8), Canvas.GREY)
    y = y + px(44)
    -- Light | Dark
    local dark = Light.isDark()
    local half = math.floor((w - px(10)) / 2)
    local bh = px(44)
    for i, opt in ipairs({ { "Light", false }, { "Dark", true } }) do
        local bx = x + (i - 1) * (half + px(10))
        local on = dark == opt[2]
        self:button(opt[1], bx, y, half, bh, on, function()
            if Light.choose(opt[2]) then
                self:close()
                if self.on_change then self.on_change() end
                -- show the panel again over the flipped screen
                UIManager:scheduleIn(0.3, function() Light.show(self.on_change) end)
            end
        end, self.F.btn, 12)
    end
    y = y + bh + px(22)
    y = self:slider("Brightness", x, y, w, Light.brightness, Light.setBrightness, 1, "No front light")
    y = self:slider("Warmth", x, y, w, Light.warmth, Light.setWarmth, 5, "This Kindle has no warm light")
    -- the automatic switch
    local auto = G_reader_settings:nilOrTrue("lifeops_dark_night")
    self:rule(x, y - px(6), w, Canvas.TRACK)
    self:text("Turn dark at 9 PM", self.F.body, x, y + px(6))
    self:textRight(auto and "On" or "Off", self.F.bodym, x + w, y + px(6))
    self:hit(x, y - px(6), w, px(40), function()
        G_reader_settings:saveSetting("lifeops_dark_night", not auto); self:refresh()
    end)
    -- tap above the panel to close it
    table.insert(self.hits, 1, { x = 0, y = 0, w = self.W, h = a.y, fn = function() self:close() end })
end

function Light.show(on_change)
    UIManager:show(Sheet:new{ on_change = on_change })
end

Light.Sheet = Sheet
return Light
