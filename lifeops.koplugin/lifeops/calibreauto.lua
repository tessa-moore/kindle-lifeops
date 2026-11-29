--[[
Connect to Calibre on the Mac by itself when the Kindle wakes, so books sent
from Calibre ("Send to device") arrive without opening any menu.

Quiet on purpose: a quick look for Calibre on the Wi-Fi (about a second), and
only if it answers does KOReader's own Calibre connection start. If the Mac is
asleep or Calibre is closed, nothing appears on screen. KOReader's Calibre
plugin hangs up by itself when the Kindle sleeps.
]]
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local A = {}

-- the ports Calibre listens on for "is anyone there?" (same list KOReader uses)
local BROADCAST_PORTS = { 54982, 48123, 39001, 44044, 59678 }
local COMPANION_PORT = 8134

function A.on() return G_reader_settings:nilOrTrue("lifeops_calibre_auto") end

local function log(line) pcall(function() require("lifeops/api").log("calibre: " .. line) end) end

function A.connected()
    local W = package.loaded["wireless"]
    return W ~= nil and W.calibre_socket ~= nil
end

-- a quick TCP knock at the address Calibre used last time
local function knock(host, port)
    local socket = require("socket")
    local tcp = socket.tcp()
    tcp:settimeout(1)
    local ok = tcp:connect(host, tonumber(port))
    tcp:close()
    return ok ~= nil
end

-- ask the network whether Calibre is there; ~0.3 s per port when it isn't
function A.find()
    local socket = require("socket")
    local udp = socket.udp4 and socket.udp4() or socket.udp()
    if not udp then return nil end
    pcall(function() udp:setoption("broadcast", true) end)
    pcall(function() udp:setsockname("*", COMPANION_PORT) end)
    udp:settimeout(0.3)
    for _, port in ipairs(BROADCAST_PORTS) do
        local _, err = udp:sendto("hello", "255.255.255.255", port)
        if not err then
            local dgram, host = udp:receivefrom()
            if dgram and host then
                local _, _, reply_port = dgram:match("calibre wireless device client %(on (.-)%);(%d+),(%d+)$")
                udp:close()
                if reply_port then return host, reply_port end
                return nil
            end
        end
    end
    udp:close()
    return nil
end

-- look for Calibre and, if it's there, connect. Returns true when connecting.
function A.try(ui)
    if not A.on() or not ui then return false end
    if A.connected() then return true end
    if not NetworkMgr:isConnected() then return false end
    local inbox = G_reader_settings:readSetting("inbox_dir")
    local lfs = require("libs/libkoreader-lfs")
    if not inbox or lfs.attributes(inbox, "mode") ~= "directory" then
        log("no inbox folder set in KOReader's Calibre settings, not connecting")
        return false
    end
    local saved = G_reader_settings:readSetting("calibre_wireless_url")
    local host, port
    if saved and saved.address and saved.port and knock(saved.address, saved.port) then
        host, port = saved.address, saved.port
    else
        host, port = A.find()
    end
    if not host then
        log("not found on the Wi-Fi")
        return false
    end
    log("found at " .. tostring(host) .. ":" .. tostring(port) .. ", connecting")
    -- point KOReader's connection straight at it (no "searching…" message), then put
    -- her own setting back once the connection has started
    G_reader_settings:saveSetting("calibre_wireless_url", { address = host, port = tonumber(port) })
    UIManager:scheduleIn(20, function()
        if saved then G_reader_settings:saveSetting("calibre_wireless_url", saved)
        else G_reader_settings:delSetting("calibre_wireless_url") end
    end)
    local ok, err = pcall(function() ui:handleEvent(Event:new("StartWirelessConnection")) end)
    if not ok then logger.warn("LifeOps calibre:", err); log("couldn't start: " .. tostring(err)) end
    return ok
end

return A
