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
-- the morning in her order from Life Ops (settings.morning_steps), switched-off steps left out.
-- Reading always closes the morning, since it opens the book.
local LIFEOPS_ID = { your_day = "day" }
function Today.order()
    local st = Store.read("kindle-settings", {})
    local steps = type(st.morning_steps) == "table" and st.morning_steps or nil
    if not steps then return nil end
    local by_id = {}
    for _, s in ipairs(Today.STEPS) do by_id[s.id] = s end
    local out, seen = {}, {}
    for _, m in ipairs(steps) do
        local id = LIFEOPS_ID[m.id] or m.id
        if by_id[id] and id ~= "reading" and m.on ~= false then out[#out + 1] = by_id[id]; seen[id] = true end
        if id == "reading" and m.on == false then out.no_reading = true end
    end
    if not out.no_reading then out[#out + 1] = by_id.reading end
    return out
end

function Today.checkinsOn()
    local st = Store.read("kindle-settings", {})
    for _, m in ipairs(type(st.morning_steps) == "table" and st.morning_steps or {}) do
        if m.id == "checkins" then return m.on ~= false end
    end
    return true
end

function Today.steps(bundle, plan)
    local list = {}
    for _, s in ipairs(Today.order() or Today.STEPS) do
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

local function fresh(date, kind)
    return { date = date, kind = kind, steps = {}, answered = {}, lines = {}, started = false }
end

function Today.save(s) Store.write(s.kind or "morning", s) end

-- today's state ("morning" or "night"); an unfinished morning from an earlier day is wrapped up first
function Today.state(now, kind)
    now = now or os.time()
    kind = kind or "morning"
    local date = Core.logicalDate(now)
    local s = Store.read(kind, nil)
    if s and s.date ~= date then
        if kind == "morning" then Today.finish(s, true) end
        s = nil
    end
    if not s then
        s = fresh(date, kind)
        Today.save(s)
    end
    s.kind = kind
    s.steps = s.steps or {}
    s.answered = s.answered or {}
    s.lines = s.lines or {}
    return s
end

function Today.queue(kind, fields, when)
    local e = { id = Core.uuid(), kind = kind, written_at = when and Core.iso(when) or Core.isoNow() }
    for k, v in pairs(fields or {}) do e[k] = v end
    Store.enqueue(e)
    return e
end

-- any part's bundle, or {} if it isn't today's
function Today.bundleFor(part, now)
    local b = Store.read("today-" .. part, {})
    if b.date ~= Core.logicalDate(now or os.time()) then return {} end
    return b
end

-- check-ins still to answer
function Today.checkins(bundle, s)
    local out = {}
    if s.checkins_dismissed then return out end
    -- every question Life Ops sends (any type: the page maps each onto a control)
    for _, c in ipairs(type(bundle.checkins) == "table" and bundle.checkins or {}) do
        if type(c) == "table" and c.id and not s.answered[c.id] then table.insert(out, c) end
    end
    return out
end

-- one answer, sent so Life Ops can file it into the same check-in the phone uses:
-- the question's id, type and wording, the answer as text, and (for pick-several
-- questions) the exact option labels as a list
function Today.answer(s, c, value)
    if value == nil or value == "" then return end
    local values
    if type(value) == "table" then
        if #value == 0 then return end
        values = {}
        for i, v in ipairs(value) do values[i] = tostring(v) end
        value = table.concat(values, ", ")
    end
    Today.queue("checkin_answer", {
        checkin_id = c.id,
        value = tostring(value),
        values = values,
        question = c.question,
        type = c.type,
        group = c.group,
        part = s.kind == "night" and "night" or (s.kind == "day" and "daytime" or "morning"),
        date = s.date,
        from = c.value, -- counters: the starting total
    })
    s.answered[c.id] = true
end

function Today.dismiss(s, list)
    for _, c in ipairs(list) do
        if not s.answered[c.id] then
            -- something already ticked is an answer, not a skip
            local v = s.pending and s.pending[c.id]
            if v ~= nil then
                Today.answer(s, c, v)
                s.pending[c.id] = nil
            else
                Today.queue("checkin_dismissed", { checkin_id = c.id, part = s.kind == "night" and "night" or (s.kind == "day" and "daytime" or "morning"), date = s.date })
                s.answered[c.id] = true
            end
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
    if s.sent or not s.started or (s.kind and s.kind ~= "morning") then return end
    local done, skipped = {}, {}
    for _, st in ipairs(Today.STEPS) do
        if s.steps[st.id] == "done" then table.insert(done, st.id) else table.insert(skipped, st.id) end
    end
    -- a morning wrapped up the next day still belongs to its own day: stamp it with the
    -- last thing done that morning, or 9 AM on that date if nothing was marked
    local when = nil
    if stale then
        when = s.last_at
        if not when then
            local y, m, d = tostring(s.date):match("(%d+)%-(%d+)%-(%d+)")
            if y then when = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 9 }) end
        end
    end
    Today.queue("morning_done", { date = s.date, steps_done = done, steps_skipped = skipped, puzzle = s.puzzle }, when)
    s.sent = true
    if not stale then Today.save(s) end
end

-- daytime: open by itself the first time she wakes the Kindle after a new edition
-- (10 AM, the 2 PM refresh) or when there are check-ins to answer
function Today.dayShouldShow(now)
    now = now or os.time()
    if not G_reader_settings:nilOrTrue("lifeops_today") then return false end
    if Core.part(now) ~= "daytime" then return false end
    local b = Today.bundleFor("daytime", now)
    if not b.date then return false end
    local seen = Store.read("day-seen", {})
    local version = type(b.edition) == "table" and (b.edition.version or b.edition.built_at) or "none"
    if seen.date == b.date and seen.version == version then return false end
    return type(b.edition) == "table" or #(type(b.checkins) == "table" and b.checkins or {}) > 0
end

function Today.daySeen(now)
    local b = Today.bundleFor("daytime", now)
    local version = type(b.edition) == "table" and (b.edition.version or b.edition.built_at) or "none"
    Store.write("day-seen", { date = b.date, version = version })
end

function Today.nightShouldShow(now)
    now = now or os.time()
    if not G_reader_settings:nilOrTrue("lifeops_today") then return false end
    if Core.part(now) ~= "night" then return false end
    local s = Today.state(now, "night")
    return not s.closed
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
