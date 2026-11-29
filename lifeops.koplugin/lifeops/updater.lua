--[[
Self-update from github.com/tessa-moore/kindle-lifeops (public, no secrets).

manifest.json at the repo root:
  { "version": 4, "plugin": ["main.lua", "lifeops/core.lua", ...], "fonts": ["DMSans-Regular.ttf", ...] }

When the manifest's version is newer than ours, every listed file is
downloaded to a temporary folder first; only when all of them arrived are they
moved into place. Then KOReader restarts to load the new version.
]]
local DataStorage = require("datastorage")
local http = require("socket.http")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socket = require("socket")
local socketutil = require("socketutil")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Updater = {}
Updater.RAW = "https://raw.githubusercontent.com/tessa-moore/kindle-lifeops/main/"
Updater.VERSION = require("lifeops/version")

local function get(url)
    local sink = {}
    socketutil:set_timeout(15, 120)
    local code, headers = socket.skip(1, http.request{ url = url, sink = ltn12.sink.table(sink),
        headers = { ["Cache-Control"] = "no-cache" } })
    socketutil:reset_timeout()
    if headers == nil or code ~= 200 then return nil, code end
    return table.concat(sink)
end

-- works for absolute ("/mnt/us/...") and relative ("./settings/...") paths
local function mkdirs(path)
    local acc = path:sub(1, 1) == "/" and "" or nil
    for part in path:gmatch("[^/]+") do
        acc = acc == nil and part or (acc .. "/" .. part)
        if lfs.attributes(acc, "mode") ~= "directory" then lfs.mkdir(acc) end
    end
end
Updater._mkdirs = mkdirs

local function write(path, data)
    mkdirs(path:match("^(.*)/[^/]+$"))
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

-- the folder this plugin was loaded from
function Updater.pluginDir()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)/lifeops/updater%.lua$") or (DataStorage:getDataDir() .. "/plugins/lifeops.koplugin")
end

-- Returns: "updated", new version | "current" | nil, error
function Updater.run()
    local text, err = get(Updater.RAW .. "manifest.json")
    if not text then return nil, "no manifest (" .. tostring(err) .. ")" end
    local ok, m = pcall(rapidjson.decode, text)
    if not ok or type(m) ~= "table" or not tonumber(m.version) then return nil, "bad manifest" end
    if tonumber(m.version) <= Updater.VERSION then return "current" end

    local plugin_dir = Updater.pluginDir()
    local fonts_dir = DataStorage:getDataDir() .. "/fonts"
    local tmp = DataStorage:getSettingsDir() .. "/lifeops/update-tmp"
    local jobs = {}
    for _, rel in ipairs(m.plugin or {}) do
        table.insert(jobs, { url = Updater.RAW .. "lifeops.koplugin/" .. rel, tmp = tmp .. "/p/" .. rel, dest = plugin_dir .. "/" .. rel })
    end
    for _, name in ipairs(m.fonts or {}) do
        local dest = fonts_dir .. "/" .. name
        if lfs.attributes(dest, "mode") ~= "file" then -- fonts only once
            table.insert(jobs, { url = Updater.RAW .. "fonts/" .. name, tmp = tmp .. "/f/" .. name, dest = dest })
        end
    end
    for _, name in ipairs(m.data or {}) do
        local dest = plugin_dir .. "/data/" .. name
        if lfs.attributes(dest, "mode") ~= "file" then -- big data files (the word list) only once
            table.insert(jobs, { url = Updater.RAW .. "data/" .. name, tmp = tmp .. "/d/" .. name, dest = dest })
        end
    end
    -- 1. download everything
    for _, j in ipairs(jobs) do
        local data, code = get(j.url)
        if not data then return nil, "download failed: " .. j.url .. " (" .. tostring(code) .. ")" end
        if not write(j.tmp, data) then return nil, "could not write " .. j.tmp end
    end
    -- 2. move into place
    local failed = {}
    for _, j in ipairs(jobs) do
        mkdirs(j.dest:match("^(.*)/[^/]+$"))
        os.remove(j.dest)
        local moved = os.rename(j.tmp, j.dest)
        if not moved then
            local f = io.open(j.tmp, "rb"); local d = f and f:read("*a"); if f then f:close() end
            if not (d and write(j.dest, d)) then
                logger.err("LifeOps update: could not place", j.dest)
                table.insert(failed, j.dest)
            end
        end
    end
    logger.info("LifeOps: updated to version", m.version)
    pcall(function()
        require("lifeops/store").write("update-result", { version = m.version, files = #jobs, failed = failed, dir = plugin_dir, at = os.time() })
    end)
    return "updated", m.version, m.notes
end

-- data files listed in the manifest but missing here (e.g. the word list, after an
-- update made by an older version that didn't know about data files)
function Updater.ensureData()
    local text = get(Updater.RAW .. "manifest.json")
    if not text then return false end
    local ok, m = pcall(rapidjson.decode, text)
    if not ok or type(m) ~= "table" then return false end
    local got = false
    for _, name in ipairs(m.data or {}) do
        local dest = Updater.pluginDir() .. "/data/" .. name
        if lfs.attributes(dest, "mode") ~= "file" then
            local data = get(Updater.RAW .. "data/" .. name)
            if data and write(dest, data) then got = true end
        end
    end
    return got
end

return Updater
