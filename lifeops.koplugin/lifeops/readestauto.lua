--[[
Readest keeps her place in step with her phone and iPad. The Readest plugin
already pulls her place when a book opens and pushes it a few seconds after a
page turn, but only while its "auto sync" is on and only when the Kindle is
online. This fills the gaps:
  - turns Readest's auto sync on (once)
  - pushes her place when the Kindle goes to sleep (or remembers to, if offline)
  - on waking: pulls first (so reading on the phone in between wins if it's
    further along), then pushes anything left over
Readest's own sign-in is used; nothing new is stored here.
]]
local NetworkMgr = require("ui/network/manager")
local Store = require("lifeops/store")

local R = {}

function R.on() return G_reader_settings:nilOrTrue("lifeops_readest_auto") end

local function log(line) pcall(function() require("lifeops/api").log("readest: " .. line) end) end

local function plugin(ui)
    local r = ui and ui.readest
    if r and r.settings and r.settings.access_token and r.pushBookConfig and r.pullBookConfig then return r end
end

function R.signedIn(ui) return plugin(ui) ~= nil end

-- Newer Readest plugins already pull on wake (once Wi-Fi is really back), push
-- after page turns and on close, and retry a failed push on reconnect. With one
-- of those, doing it here as well would only cause double pulls ("jump to
-- page?" twice), so this just makes sure its auto sync is on.
local function handlesItself(r)
    return r.scheduleWakePull ~= nil or r.onResume ~= nil
end

-- switch Readest's own auto sync on, once
function R.ensureAuto(ui)
    if not R.on() then return end
    local r = plugin(ui)
    if r and not r.settings.auto_sync then
        r.settings.auto_sync = true
        G_reader_settings:saveSetting("readest_sync", r.settings)
        log("turned Readest's auto sync on")
    end
end

-- going to sleep: send her place now if online, else remember to
function R.onSuspend(ui)
    if not R.on() or not (ui and ui.document) then return end
    local r = plugin(ui)
    if not r or handlesItself(r) then return end
    if NetworkMgr:isConnected() then
        local ok = pcall(r.pushBookConfig, r, false)
        log(ok and "pushed place before sleep" or "push before sleep failed")
        if ok then Store.write("readest-pending", {}) return end
    end
    Store.write("readest-pending", { file = ui.document.file, at = os.time() })
end

-- online again (on wake, or during a sync): pull first, then send anything left over
function R.catchUp(ui)
    if not R.on() or not (ui and ui.document) or not NetworkMgr:isConnected() then return end
    local r = plugin(ui)
    if not r or handlesItself(r) then return end
    local ok = pcall(r.pullBookConfig, r, false)
    log(ok and "pulled latest place" or "pull failed")
    local pend = Store.read("readest-pending", {})
    if pend.file and pend.file == ui.document.file then
        local ok2 = pcall(r.pushBookConfig, r, false)
        log(ok2 and "pushed place saved while offline" or "push of saved place failed")
        if ok2 then Store.write("readest-pending", {}) end
    end
end

return R
