--[[
The reading timer from the morning (and later, night) routine.
Shows "n min left" in the reader's bottom line; when it runs out, says so once.
Survives the Kindle sleeping: the end time is wall-clock.
]]
local UIManager = require("ui/uimanager")
local Store = require("lifeops/store")

local Timer = {}

local function st() return Store.read("timer", {}) end

function Timer.start(minutes, tag)
    Store.write("timer", { ends = os.time() + minutes * 60, minutes = minutes, tag = tag })
    Timer.schedule()
end

function Timer.stop() Store.write("timer", {}) ; if Timer._tick then UIManager:unschedule(Timer._tick) end end

function Timer.active()
    local t = st()
    return t.ends ~= nil, t
end

function Timer.text()
    local t = st()
    if not t.ends then return nil end
    local left = t.ends - os.time()
    if left <= 0 then return nil end
    return math.ceil(left / 60) .. " min left"
end

-- called once a minute while running, and on wake
function Timer.check()
    local t = st()
    if not t.ends then return end
    if os.time() >= t.ends then
        Store.write("timer", {})
        if Timer.onDone then Timer.onDone(t) end
    else
        if Timer.onTick then Timer.onTick() end
        Timer.schedule()
    end
end

function Timer.schedule()
    if Timer._tick then UIManager:unschedule(Timer._tick) end
    Timer._tick = function() Timer.check() end
    local t = st()
    if not t.ends then return end
    local left = t.ends - os.time()
    local wait = left % 60
    if wait == 0 then wait = 60 end
    UIManager:scheduleIn(math.max(1, math.min(wait, left)), Timer._tick)
end

return Timer
