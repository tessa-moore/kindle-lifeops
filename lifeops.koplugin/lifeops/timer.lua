--[[
The reading timer (morning routine, night routine, or started any time from
the reader). Shows "4:12 left" in a pill at the bottom of the page. When the
time is up it waits for the next page turn before saying so, so it never
interrupts a sentence. Survives the Kindle sleeping: the end time is
wall-clock and kept in settings/lifeops/timer.json.
]]
local UIManager = require("ui/uimanager")
local Store = require("lifeops/store")

local Timer = {}

local function st() return Store.read("timer", {}) end
local function put(t) Store.write("timer", t) end

-- minutes, tag ("morning" | "night" | "reader"), extra fields kept with it
function Timer.start(minutes, tag, extra)
    local t = { ends = os.time() + math.floor(minutes * 60), minutes = minutes, tag = tag, started = os.time() }
    for k, v in pairs(extra or {}) do t[k] = v end
    put(t)
    Timer.schedule()
end

function Timer.stop()
    put({})
    if Timer._tick then UIManager:unschedule(Timer._tick) end
end

function Timer.get() return st() end

function Timer.set(field, value)
    local t = st()
    if not t.ends then return end
    t[field] = value
    put(t)
end

-- more or less time on a running timer (minutes, may be negative); never below 1 minute left
function Timer.adjust(minutes)
    local t = st()
    if not t.ends then return end
    local now = os.time()
    t.ends = math.max(now + 60, t.ends + math.floor(minutes * 60))
    t.minutes = math.max(1, (t.minutes or 0) + minutes)
    t.due = nil
    put(t)
    Timer.schedule()
end

function Timer.running()
    local t = st()
    return t.ends ~= nil
end

function Timer.text()
    local t = st()
    if not t.ends then return nil end
    local left = math.max(0, t.ends - os.time())
    return math.floor(left / 60) .. ":" .. string.format("%02d", left % 60) .. " left"
end

-- once a second while running, and on wake
function Timer.check()
    local t = st()
    if not t.ends then return end
    if os.time() >= t.ends then
        if not t.due then
            t.due = true
            put(t)
            if Timer.onDue then Timer.onDue(t) end
        end
        if Timer.onTick then Timer.onTick() end
    else
        if Timer.onTick then Timer.onTick() end
        Timer.schedule()
    end
end

function Timer.schedule()
    if Timer._tick then UIManager:unschedule(Timer._tick) end
    Timer._tick = function() Timer.check() end
    if not st().ends then return end
    UIManager:scheduleIn(1, Timer._tick)
end

return Timer
