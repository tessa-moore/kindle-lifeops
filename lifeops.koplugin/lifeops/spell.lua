--[[
Spell check for anything typed on the Today pages.
Word list: data/words-1.txt in the plugin folder (about 133,000 English words,
most common first, with UK and Canadian spellings: colour, centre, organise,
travelled), from pyspellchecker (MIT licence). Words she adds herself are
kept in settings/lifeops/words.json.

  Spell.check(text)   -> list of { s = first byte, e = last byte, word = "teh" }
  Spell.suggest(word) -> up to 4 likely fixes, most common first
  Spell.add(word)     -> never flag it again
]]
local Store = require("lifeops/store")

local Spell = {}

local words, user
local tried = false

local function dataPath()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = src:match("^(.*)/lifeops/spell%.lua$") or "."
    return dir .. "/data/words-1.txt"
end
Spell.dataPath = dataPath

local function load()
    if words or tried then return words ~= nil end
    tried = true
    local f = io.open(dataPath(), "r")
    if not f then return false end
    local t, n = {}, 0
    for line in f:lines() do
        n = n + 1
        t[line] = n
    end
    f:close()
    words = t
    user = {}
    -- her world: work words, places and people she writes about
    for w in ([[enablement onboarding offboarding upskill upskilling reskilling roadmap roadmaps stakeholder stakeholders
        playbook playbooks workstream workstreams deliverable deliverables onsite offsite standup standups
        cognism intuit quickbooks mailchimp touchbistro perpetua loblaw magnit shard
        pilates reformer barre matcha oat oatmilk skincare haircare journaling journalling vlog vlogs vlogging
        youtube instagram tiktok substack readest calibre koreader kindle classpass frive monzo wealthsimple
        tommy tessa sarah tia hana nicole nikki holly solis waterloo oakville toronto ontario fulham kensington
        copenhagen invermere cotswolds dublin lisbon wifi bday tbh btw lol haha omg ok okay]]):gmatch("%a+") do
        user[w] = true
    end
    for _, w in ipairs(Store.read("words", { list = {} }).list or {}) do user[w:lower()] = true end
    return true
end

function Spell.available()
    if not G_reader_settings:nilOrTrue("lifeops_spellcheck") then return false end
    return load()
end

-- try the word list again (after the list has been downloaded)
function Spell.reset() tried = false; words = nil end

local function norm(w)
    return (w:gsub("\u{2019}", "'"):lower())
end

function Spell.known(w)
    if not load() then return true end
    local l = norm(w)
    if words[l] or user[l] then return true end
    -- possessives and contractions: "Tommy's", "Sarah's"
    local base = l:match("^(.-)'s$") or l:match("^(.-)s'$")
    if base and (words[base] or user[base]) then return true end
    -- plurals and simple endings the list may not have
    for _, suf in ipairs({ "s", "es", "ed", "ing", "ly" }) do
        local stem = l:match("^(.+)" .. suf .. "$")
        if stem and #stem > 2 and (words[stem] or words[stem .. "e"]) then return true end
    end
    return false
end

-- the misspelled words in a piece of text, with where they are
function Spell.check(text)
    local out = {}
    if not text or text == "" or not Spell.available() then return out end
    local sentence_start = true
    local i = 1
    while i <= #text do
        local s, e = text:find("[%a\128-\255][%a\128-\255'\226\128\153]*", i)
        if not s then break end
        local word = text:sub(s, e):gsub("['\226\128\153]+$", "")
        e = s + #word - 1
        local before = text:sub(i, s - 1)
        if before:find("[%.!?]") or before:find("\n") then sentence_start = true end
        local plain = word:find("^[%a']+$") ~= nil -- skip words with accents (names, other languages)
        local capital = word:find("^%u") ~= nil
        local all_caps = word:find("^%u+$") ~= nil
        local check = plain and #word > 1 and not all_caps and (not capital or sentence_start)
        -- a word right before a digit or after one ("3pm", "2nd") is left alone
        if text:sub(e + 1, e + 1):find("%d") or text:sub(s - 1, s - 1):find("%d") then check = false end
        if check and not Spell.known(word) then table.insert(out, { s = s, e = e, word = word }) end
        sentence_start = false
        i = e + 1
    end
    return out
end

local ALPHA = "abcdefghijklmnopqrstuvwxyz'"

local function edits1(w)
    local out = {}
    local n = #w
    for i = 0, n do
        local a, b = w:sub(1, i), w:sub(i + 1)
        if #b > 0 then out[#out + 1] = a .. b:sub(2) end -- delete
        if #b > 1 then out[#out + 1] = a .. b:sub(2, 2) .. b:sub(1, 1) .. b:sub(3) end -- swap
        for k = 1, #ALPHA do
            local c = ALPHA:sub(k, k)
            if #b > 0 then out[#out + 1] = a .. c .. b:sub(2) end -- replace
            out[#out + 1] = a .. c .. b -- insert
        end
    end
    return out
end

local function match_case(orig, w)
    if orig:find("^%u%u") then return w:upper() end
    if orig:find("^%u") then return w:sub(1, 1):upper() .. w:sub(2) end
    return w
end

function Spell.suggest(word, max)
    max = max or 4
    if not load() then return {} end
    local l = norm(word)
    local found, seen = {}, {}
    for _, c in ipairs(edits1(l)) do
        local r = words[c]
        if r and not seen[c] then seen[c] = true; table.insert(found, { c, r }) end
    end
    if #found == 0 and #l <= 12 then
        -- two letters out: only keep fairly common words, so this stays quick and sensible
        for _, c1 in ipairs(edits1(l)) do
            for _, c in ipairs(edits1(c1)) do
                local r = words[c]
                if r and r < 60000 and not seen[c] then seen[c] = true; table.insert(found, { c, r }) end
            end
        end
    end
    table.sort(found, function(a, b) return a[2] < b[2] end)
    local out = {}
    for i = 1, math.min(max, #found) do out[i] = match_case(word, found[i][1]) end
    return out
end

function Spell.add(word)
    load()
    local l = norm(word)
    local data = Store.read("words", { list = {} })
    data.list = data.list or {}
    table.insert(data.list, l)
    Store.write("words", data)
    if user then user[l] = true end
end

return Spell
