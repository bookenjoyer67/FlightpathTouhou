-- Flightpath Touhou: shared helpers and constants.
-- The addon is a Lua reimplementation; it does not run the Touhou 6 executable.
FlightpathTouhou = FlightpathTouhou or {}
local T = FlightpathTouhou
T.ADDON_NAME = "FlightpathTouhou"
T.LABEL = "Flightpath Touhou"
T.VERSION = "0.100.0"
T.ADDON_PATH = "Interface\\AddOns\\FlightpathTouhou\\"

-- Original EoSD runs at 640x480 and 60 Hz and caps bullets at 640.
T.NATIVE_WIDTH = 640
T.NATIVE_HEIGHT = 480
T.NATIVE_HZ = 60
T.BULLET_CAP = 640

-- Consistent English stage display titles. The data pack keeps the raw source
-- stageName strings; Stages 5 and 6 have no ASCII title in the original data,
-- so use the exact thcrap lang_en/th06/stages.js strings for display, while
-- Stages 1-4 and 7 keep their existing short display style (extracted after
-- the ～ separator).
T.STAGE_DISPLAY_NAMES = {
	[5] = "An Elegant Servant for the Scarlet Moon",
	[6] = "Rain of Blood over Elysium",
}

function T.StageDisplayName(sid, rawName)
	sid = tonumber(sid)
	local mapped = sid and T.STAGE_DISPLAY_NAMES[sid]
	if mapped then return mapped end
	rawName = tostring(rawName or "")
	if rawName == "" then return "Stage " .. tostring(sid or 1) end
	return rawName:match("～%s*(.+)$") or rawName
end

local PREFIX = "|cffff6b6bFlightpath Touhou|r: "

function T.Print(message)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(message))
	end
end

function T.Clamp(value, lo, hi)
	if value < lo then return lo end
	if value > hi then return hi end
	return value
end

function T.Round(value, places)
	local scale = 10 ^ (places or 0)
	if value >= 0 then
		return math.floor(value * scale + 0.5) / scale
	end
	return -math.floor(-value * scale + 0.5) / scale
end

-- Nearest-rank percentile over an already sorted array. Returns 0 for an empty list.
function T.Percentile(sorted, q)
	local n = #sorted
	if n == 0 then return 0 end
	local index = math.ceil(q * n)
	if index < 1 then index = 1 end
	if index > n then index = n end
	return sorted[index]
end

function T.Now()
	if type(GetTime) == "function" then return GetTime() or 0 end
	return 0
end

-- Wall-clock milliseconds suitable for timing UI work. WoW's debugprofilestop
-- has sub-millisecond resolution and is what addon CPU profilers use.
function T.ProfileMS()
	if type(debugprofilestop) == "function" then
		local ok, value = pcall(debugprofilestop)
		if ok and type(value) == "number" then return value end
	end
	return T.Now() * 1000
end

function T.Timestamp()
	if type(time) == "function" then
		local ok, value = pcall(time)
		if ok and type(value) == "number" then return value end
	end
	if type(date) == "function" then
		local ok, value = pcall(date, "%Y-%m-%d %H:%M:%S")
		if ok and type(value) == "string" then return value end
	end
	return "unknown"
end

function T.FormatTimestamp(value)
	if type(value) == "number" and type(date) == "function" then
		local ok, formatted = pcall(date, "%Y-%m-%d %H:%M:%S", value)
		if ok and type(formatted) == "string" then return formatted end
	end
	return tostring(value or "unknown")
end

function T.CopyArray(list)
	local out = {}
	for i = 1, #list do out[i] = list[i] end
	return out
end

-- Deep copy of SavedVariables-safe data (plain tables, no cycles).
function T.CopyPlain(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in pairs(value) do out[k] = T.CopyPlain(v) end
	return out
end
