--[[
Morning bookkeeping: what's in today's bundle, which steps are done, and the
entries waiting to go to Life Ops. Kept in settings/lifeops/morning.json so a
half-finished morning picks up where it left off after the Kindle sleeps.
]]
local Core = require("lifeops/core")
local Store = require("lifeops/store")

local Today = {}

-- id, title on the "Inside this morning" list, rough minutes
Today.STEPS = {
    { id = "puzzle", title = "Puzzle", mins = 3 },
    { id = "word", title = "Word of the day", mins = 1 },
    { id = "good_thing", title = "One good thing", mins = 2 },
    { id = "day", title = "Your day", mins = 2 },
    { id = "gratitude", title = "Gratitude", mins = 2 },
    { id = "affirmations", title = "Affirmations", mins = 1 },
    { id = "reading", title = "Reading", mins = 10 },
}

function Today.readMinutes() return G_reader_settings:readSetting("lifeops_read_minutes") or 10 end

-- today's morning bundle from Life Ops, or {} if it hasn't arrived
function Today.bundle(now)
    local b = Store.read("today-morning", {})
    if b.date ~= Core.logicalDate(now or os.time()) then return {} end
    return b
end

-- the steps that can run today (a step with no content from Life Ops drops out)
function Today.steps(bundle, plan)
    local list = {}
    for _, s in ipairs(Today.STEPS) do
        local ok = true
        if s.id == "word" then ok = type(bundle.word_of_the_day) == "table" and bundle.word_of_the_day.word ~= nil end
        if s.id == "good_thing" then ok = type(bundle.good_thing) == "table" and bundle.good_thing.headline ~= nil end
        if s.id == "day" then ok = type(bundle.your_day) == "table" end
        if ok then
            local copy = {}
            for k, v in pairs(s) do copy[k] = v end
            if s.id == "reading" then copy.mins = plan and plan.read or Today.readMinutes() end
            if s.id == "puzzle" and plan then copy.mins = plan.puzzle end
            table.insert(list, copy)
        end
    end
    return list
end

local function fresh(date)
    return { date = date, steps = {}, answered = {}, lines = {}, started = false }
end

function Today.save(s) Store.write("morning", s) end

-- today's state; an unfinished morning from an earlier day is wrapped up first
function Today.state(now)
    now = now or os.time()
    local date = Core.logicalDate(now)
    local s = Store.read("morning", nil)
    if s and s.date ~= date then
        Today.finish(s, true)
        s = nil
    end
    if not s then
        s = fresh(date)
        Today.save(s)
    end
    s.steps = s.steps or {}
    s.answered = s.answered or {}
    s.lines = s.lines or {}
    return s
end

function Today.queue(kind, fields, when)
    local e = { id = Core.uuid(), kind = kind, written_at = Core.iso(when or os.time()) }
    for k, v in pairs(fields or {}) do e[k] = v end
    Store.enqueue(e)
    return e
end

-- check-ins still to answer this morning
function Today.checkins(bundle, s)
    local out = {}
    if s.checkins_dismissed then return out end
    for _, c in ipairs(type(bundle.checkins) == "table" and bundle.checkins or {}) do
        local t = c.type
        if c.id and not s.answered[c.id] and (t == "scale" or t == "choice" or t == "yesno" or t == "text"
            or t == "multi" or t == "counter") then
            table.insert(out, c)
        end
    end
    return out
end

function Today.answer(s, c, value)
    if value == nil or value == "" then return end
    if type(value) == "table" then
        if #value == 0 then return end
        value = table.concat(value, ", ")
    end
    Today.queue("checkin_answer", { checkin_id = c.id, value = tostring(value) })
    s.answered[c.id] = true
end

function Today.dismiss(s, list)
    for _, c in ipairs(list) do
        if not s.answered[c.id] then
            Today.queue("checkin_dismissed", { checkin_id = c.id })
            s.answered[c.id] = true
        end
    end
end

function Today.mark(s, step, how) -- how: "done" | "skipped"
    s.steps[step] = how
    s.started = true
    s.last_at = os.time()
    Today.save(s)
end

-- the morning is over (finished, or the day moved on): send the summary once
function Today.finish(s, stale)
    if s.sent or not s.started then return end
    local done, skipped = {}, {}
    for _, st in ipairs(Today.STEPS) do
        if s.steps[st.id] == "done" then table.insert(done, st.id) else table.insert(skipped, st.id) end
    end
    Today.queue("morning_done", { steps_done = done, steps_skipped = skipped, puzzle = s.puzzle },
        stale and s.last_at or nil)
    s.sent = true
    if not stale then Today.save(s) end
end

-- should the Morning Edition open by itself right now?
function Today.shouldShow(now)
    now = now or os.time()
    if not G_reader_settings:nilOrTrue("lifeops_today") then return false end
    if Core.part(now) ~= "morning" then return false end
    local s = Today.state(now)
    return not s.sent and not s.closed
end

return Today
