--[[
One-time moves on the Kindle. Personal lists used to ship inside the plugin's code;
they now live only in settings/lifeops on the Kindle. On first start after the update,
copy them over from the old files (which the updater leaves in place), then delete
the old files.

  lifeops/fable.lua  -> settings/lifeops/fable.json  (finished books)
  lifeops/spell.lua  -> settings/lifeops/words.json  (her own words: names, places)
]]
local Store = require("lifeops/store")

local Migrate = {}

local function dir()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)/lifeops/migrate%.lua$") or "."
end

local function exists(p) local f = io.open(p, "r"); if f then f:close(); return true end end

function Migrate.fable(old)
    old = old or (dir() .. "/lifeops/fable.lua")
    if not exists(old) then return false end
    local ok, mod = pcall(dofile, old)
    if ok and type(mod) == "table" and type(mod.FINISHED) == "table" then
        local cur = Store.read("fable", {})
        if type(cur.list) ~= "table" or #cur.list == 0 then
            local list = {}
            for _, e in ipairs(mod.FINISHED) do table.insert(list, { e[1], e[2] }) end
            local aliases = {}
            for k, v in pairs(mod.ALIASES or {}) do aliases[k] = v end
            Store.write("fable", { list = list, aliases = aliases, from = "Fable Finished list" })
        end
    end
    os.remove(old)
    return true
end

function Migrate.words(old)
    old = old or (dir() .. "/lifeops/spell.lua")
    if not exists(old) then return false end
    local f = io.open(old, "r")
    local text = f and f:read("*a") or ""
    if f then f:close() end
    local block = text:match("%-%- her world[^\n]*\n%s*for w in %(%[%[(.-)%]%]%)")
    if block then
        local cur = Store.read("words", { list = {} })
        local list = type(cur.list) == "table" and cur.list or {}
        local have = {}
        for _, w in ipairs(list) do have[tostring(w):lower()] = true end
        for w in block:gmatch("%a+") do
            if not have[w] then table.insert(list, w); have[w] = true end
        end
        cur.list = list
        Store.write("words", cur)
    end
    os.remove(old)
    return true
end

function Migrate.run()
    pcall(Migrate.fable)
    pcall(Migrate.words)
end

return Migrate
