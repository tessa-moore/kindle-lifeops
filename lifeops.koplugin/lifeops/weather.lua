--[[
Today's weather from Open-Meteo (free, no account or key), fetched
during a sync and kept for the Morning Edition:
  "7°, cloudy" · "Dry until 4 PM" · sunrise and sunset
]]
local http = require("socket.http")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socketutil = require("socketutil")
local Store = require("lifeops/store")
local Core = require("lifeops/core")

local Weather = {}

-- central London by default; a closer spot can be kept on the Kindle in
-- settings/lifeops/place.json as { lat = 51.5, lon = -0.1 } (never in this code)
local function place()
    local p = Store.read("place", {})
    local lat, lon = tonumber(p.lat), tonumber(p.lon)
    if lat and lon then return string.format("%.2f", lat), string.format("%.2f", lon) end
    return "51.51", "-0.13"
end

local PARAMS = "&current=temperature_2m,weather_code"
    .. "&hourly=precipitation_probability,weather_code"
    .. "&daily=sunrise,sunset,temperature_2m_max,temperature_2m_min"
    .. "&timezone=Europe%2FLondon&forecast_days=1"

local WORDS = {
    [0] = "clear", [1] = "mostly clear", [2] = "partly cloudy", [3] = "cloudy",
    [45] = "foggy", [48] = "foggy", [51] = "drizzle", [53] = "drizzle", [55] = "drizzle",
    [56] = "icy drizzle", [57] = "icy drizzle", [61] = "light rain", [63] = "rain", [65] = "heavy rain",
    [66] = "icy rain", [67] = "icy rain", [71] = "light snow", [73] = "snow", [75] = "heavy snow",
    [77] = "snow grains", [80] = "showers", [81] = "showers", [82] = "heavy showers",
    [85] = "snow showers", [86] = "snow showers", [95] = "thunderstorms", [96] = "thunderstorms", [99] = "thunderstorms",
}

local function wet(code) return code and code >= 51 end

local function hourLabel(h)
    local suffix = h >= 12 and "PM" or "AM"
    local hh = h % 12
    if hh == 0 then hh = 12 end
    return hh .. " " .. suffix
end

-- "2026-11-30T07:41" -> "7:41 AM"
local function clockOf(iso)
    local h, m = tostring(iso or ""):match("T(%d+):(%d+)")
    if not h then return nil end
    h = tonumber(h)
    local suffix = h >= 12 and "PM" or "AM"
    local hh = h % 12
    if hh == 0 then hh = 12 end
    return hh .. ":" .. m .. " " .. suffix
end

function Weather.fetch()
    local sink = {}
    socketutil:set_timeout(10, 20)
    local lat, lon = place()
    local url = "https://api.open-meteo.com/v1/forecast?latitude=" .. lat .. "&longitude=" .. lon .. PARAMS
    local _, code = http.request{ url = url, sink = ltn12.sink.table(sink) }
    socketutil:reset_timeout()
    if code ~= 200 then return nil end
    local ok, d = pcall(rapidjson.decode, table.concat(sink))
    if not ok or type(d) ~= "table" or type(d.current) ~= "table" then return nil end
    d = Store.denull(d)
    local out = {
        date = Core.logicalDate(os.time()),
        temp = d.current.temperature_2m and math.floor(d.current.temperature_2m + 0.5),
        sky = WORDS[d.current.weather_code] or "",
        sunrise = d.daily and d.daily.sunrise and clockOf(d.daily.sunrise[1]),
        sunset = d.daily and d.daily.sunset and clockOf(d.daily.sunset[1]),
        high = d.daily and d.daily.temperature_2m_max and math.floor((d.daily.temperature_2m_max[1] or 0) + 0.5),
        low = d.daily and d.daily.temperature_2m_min and math.floor((d.daily.temperature_2m_min[1] or 0) + 0.5),
    }
    -- rain outlook for the rest of the day
    local now_h = tonumber(os.date("%H"))
    local hourly = d.hourly or {}
    local probs, codes = hourly.precipitation_probability or {}, hourly.weather_code or {}
    local wet_now = wet(d.current.weather_code)
    local change
    for h = now_h + 1, 23 do
        local is_wet = (probs[h + 1] or 0) >= 50 or wet(codes[h + 1])
        if is_wet ~= wet_now then change = h; break end
    end
    if wet_now then
        out.outlook = change and ("Wet until " .. hourLabel(change)) or "Wet all day"
    else
        out.outlook = change and ("Dry until " .. hourLabel(change)) or "Dry all day"
    end
    Store.write("weather", out)
    return out
end

-- today's weather, or nil if it's from another day
function Weather.today()
    local w = Store.read("weather", nil)
    if w and w.date == Core.logicalDate(os.time()) then return w end
    return nil
end

return Weather
