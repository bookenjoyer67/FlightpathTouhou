-- Flightpath Touhou: persisted play settings (music/SFX/auto-open/auto-close)
-- and keyboard remapping. Everything stored in SavedVariables is plain data;
-- keys are validated on load/boot and invalid entries fall back to defaults.
local T = FlightpathTouhou
local Settings = {}
T.Settings = Settings

Settings.KEY_ACTIONS = { "up", "down", "left", "right", "shoot", "bomb", "focus", "pause" }

Settings.DEFAULTS = {
	up = "UP", down = "DOWN", left = "LEFT", right = "RIGHT",
	shoot = "Z", bomb = "X", focus = "LSHIFT", pause = "P",
}

-- The source keyboard controls accept these alternates while an action still
-- uses its default primary key (so default behaviour is backwards compatible:
-- Arrows or WASD move, either Shift focuses, Esc or P pauses).
Settings.ALT_KEYS = {
	up = { "W" }, down = { "S" }, left = { "A" }, right = { "D" },
	shoot = {}, bomb = {}, focus = { "RSHIFT" }, pause = { "ESCAPE" },
}

Settings.CHOICES = {
	up = { "UP", "W" },
	down = { "DOWN", "S" },
	left = { "LEFT", "A" },
	right = { "RIGHT", "D" },
	shoot = { "Z", "SPACE", "ENTER", "J" },
	bomb = { "X", "C", "V", "B" },
	focus = { "LSHIFT", "RSHIFT", "LCTRL", "RCTRL", "SPACE" },
	pause = { "P", "ESCAPE", "TAB", "BACKSPACE" },
}

Settings.KEY_TITLES = {
	up = "Move Up", down = "Move Down", left = "Move Left", right = "Move Right",
	shoot = "Shoot", bomb = "Bomb", focus = "Focus", pause = "Pause",
}

local TOGGLE_NAMES = { "autoOpen", "autoClose", "openOnLogin", "music", "sfx" }
Settings.TOGGLE_NAMES = TOGGLE_NAMES

-- Persisted progression/mode flags (plain booleans, default false).
local FLAG_NAMES = { "extraUnlocked", "practice", "endingStage6", "endingExtra", "showFps" }
Settings.FLAG_NAMES = FLAG_NAMES

-- Music room: one persisted track selection (1..14) under play.musicRoom.
Settings.MUSIC_ROOM_MAX = 14

-- Optional follow-up closed-window idle collect grace in seconds. Core
-- release happens immediately on every close; default 0 schedules no extra
-- timer (a positive value only adds one delayed forced GC pass).
Settings.DEFAULT_GC_DELAY = 0
Settings.MAX_GC_DELAY = 86400

local KEY_ALIASES = {
	SHIFT = "LSHIFT", ESC = "ESCAPE", RETURN = "ENTER",
	CTRL = "LCTRL", CONTROL = "LCTRL",
}

local DISPLAY = {
	UP = "Up", DOWN = "Down", LEFT = "Left", RIGHT = "Right",
	LSHIFT = "Shift", RSHIFT = "RShift", LCTRL = "LCtrl", RCTRL = "RCtrl",
	ESCAPE = "Esc", SPACE = "Space", ENTER = "Enter", TAB = "Tab",
	BACKSPACE = "Backspace",
}

local ALLOWED = {}
for action, list in pairs(Settings.CHOICES) do
	for i = 1, #list do ALLOWED[list[i]] = true end
	ALLOWED[Settings.DEFAULTS[action]] = true
	local alts = Settings.ALT_KEYS[action] or {}
	for i = 1, #alts do ALLOWED[alts[i]] = true end
end
Settings.ALLOWED_KEYS = ALLOWED

local function normalizeKeyName(value)
	if type(value) ~= "string" then return nil end
	local text = value:upper():match("^%s*(.-)%s*$")
	if not text or text == "" then return nil end
	if KEY_ALIASES[text] then text = KEY_ALIASES[text] end
	if not ALLOWED[text] then return nil end
	return text
end
Settings.NormalizeKeyName = normalizeKeyName

function Settings.Ensure()
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then
		db = {}
		rawset(_G, "FlightpathTouhouDB", db)
	end
	if type(db.play) ~= "table" then db.play = {} end
	local play = db.play
	for i = 1, #TOGGLE_NAMES do
		local name = TOGGLE_NAMES[i]
		if type(play[name]) ~= "boolean" then play[name] = true end
	end
	-- Extra unlock and practice mode are plain booleans, default false;
	-- anything else (string/number/table/function) is reset on boot.
	for i = 1, #FLAG_NAMES do
		local name = FLAG_NAMES[i]
		if type(play[name]) ~= "boolean" then play[name] = false end
	end
	-- Music room selection: plain integer 1..14; anything else resets to 1.
	local musicRoom = play.musicRoom
	if type(musicRoom) ~= "number" or musicRoom ~= math.floor(musicRoom)
		or musicRoom < 1 or musicRoom > Settings.MUSIC_ROOM_MAX then
		musicRoom = 1
	end
	play.musicRoom = musicRoom
	-- Closed-window idle GC delay: finite number 0..MAX_GC_DELAY seconds.
	local gcDelay = play.gcDelay
	if type(gcDelay) ~= "number" or gcDelay ~= gcDelay
		or gcDelay == math.huge or gcDelay == -math.huge
		or gcDelay < 0 or gcDelay > Settings.MAX_GC_DELAY then
		gcDelay = Settings.DEFAULT_GC_DELAY
	end
	play.gcDelay = gcDelay
	-- Rebuild the key table from validated scalars only: drops functions,
	-- unknown fields and non-string values from a corrupt SavedVariables edit.
	local rawKeys = type(play.keys) == "table" and play.keys or nil
	local keys = {}
	for i = 1, #Settings.KEY_ACTIONS do
		local action = Settings.KEY_ACTIONS[i]
		local value = rawKeys and rawKeys[action] or nil
		local normalized = normalizeKeyName(value)
		keys[action] = normalized or Settings.DEFAULTS[action]
	end
	play.keys = keys
	return play
end

function Settings.PlayTable()
	return Settings.Ensure()
end

function Settings.GetBool(name)
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	if play and type(play[name]) == "boolean" then return play[name] end
	return true
end

function Settings.SetBool(name, value)
	local ok = false
	for i = 1, #TOGGLE_NAMES do
		if TOGGLE_NAMES[i] == name then ok = true; break end
	end
	if not ok then return false end
	local play = Settings.Ensure()
	play[name] = value and true or false
	return play[name]
end

function Settings.ToggleBool(name)
	return Settings.SetBool(name, not Settings.GetBool(name))
end

local function validFlag(name)
	for i = 1, #FLAG_NAMES do
		if FLAG_NAMES[i] == name then return true end
	end
	return false
end

function Settings.GetFlag(name)
	if not validFlag(name) then return false end
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	if play and type(play[name]) == "boolean" then return play[name] end
	return false
end

function Settings.SetFlag(name, value)
	if not validFlag(name) then return false end
	local play = Settings.Ensure()
	play[name] = value and true or false
	return play[name]
end

function Settings.GetExtraUnlocked() return Settings.GetFlag("extraUnlocked") end
function Settings.SetExtraUnlocked(value) return Settings.SetFlag("extraUnlocked", value) end
function Settings.GetPractice() return Settings.GetFlag("practice") end
function Settings.SetPractice(value) return Settings.SetFlag("practice", value) end
function Settings.GetShowFps() return Settings.GetFlag("showFps") end
function Settings.SetShowFps(value) return Settings.SetFlag("showFps", value) end
function Settings.ToggleShowFps() return Settings.SetShowFps(not Settings.GetShowFps()) end
function Settings.GetOpenOnLogin() return Settings.GetBool("openOnLogin") end
function Settings.SetOpenOnLogin(value) return Settings.SetBool("openOnLogin", value) end
function Settings.ToggleOpenOnLogin() return Settings.ToggleBool("openOnLogin") end

function Settings.GetGCDelay()
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	local value = play and play.gcDelay or nil
	if type(value) ~= "number" or value ~= value
		or value == math.huge or value == -math.huge
		or value < 0 or value > Settings.MAX_GC_DELAY then
		return Settings.DEFAULT_GC_DELAY
	end
	return value
end

function Settings.SetGCDelay(seconds)
	seconds = tonumber(seconds)
	if not seconds or seconds ~= seconds
		or seconds == math.huge or seconds == -math.huge
		or seconds < 0 or seconds > Settings.MAX_GC_DELAY then
		return nil
	end
	local play = Settings.Ensure()
	play.gcDelay = seconds
	return seconds
end

function Settings.GetMusicRoomIndex()
	local play = Settings.Ensure()
	return play.musicRoom or 1
end

function Settings.SetMusicRoomIndex(index)
	if type(index) ~= "number" then return false end
	if index ~= math.floor(index) or index < 1 or index > Settings.MUSIC_ROOM_MAX then return false end
	local play = Settings.Ensure()
	play.musicRoom = index
	return index
end

local function endingFlag(kind)
	if kind == "extra" then return "endingExtra" end
	if kind == "stage6" then return "endingStage6" end
	return nil
end

function Settings.GetEndingUnlocked(kind)
	local flag = endingFlag(kind)
	if not flag then return false end
	return Settings.GetFlag(flag)
end

function Settings.SetEndingUnlocked(kind, value)
	local flag = endingFlag(kind)
	if not flag then return false end
	return Settings.SetFlag(flag, value)
end

function Settings.UnlockEnding(kind)
	return Settings.SetEndingUnlocked(kind, true)
end

function Settings.Keys()
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	if play and type(play.keys) == "table" and type(play.keys.shoot) == "string" then
		return play.keys
	end
	return Settings.Ensure().keys
end

function Settings.GetKey(action)
	local keys = Settings.Keys()
	return keys[action] or Settings.DEFAULTS[action]
end

function Settings.SetKey(action, keyName)
	if not Settings.DEFAULTS[action] then return false end
	local normalized = normalizeKeyName(keyName)
	if not normalized then return false end
	local play = Settings.Ensure()
	play.keys[action] = normalized
	return true
end

function Settings.KeyChoices(action)
	return Settings.CHOICES[action] or {}
end

function Settings.CycleKey(action, dir)
	if not Settings.DEFAULTS[action] then return nil end
	dir = tonumber(dir) or 1
	if dir < 0 then dir = -1 else dir = 1 end
	local play = Settings.Ensure()
	local choices = Settings.CHOICES[action] or { Settings.DEFAULTS[action] }
	local current = play.keys[action] or Settings.DEFAULTS[action]
	local idx = 1
	for i = 1, #choices do
		if choices[i] == current then idx = i; break end
	end
	local nxt = ((idx - 1 + dir) % #choices) + 1
	play.keys[action] = choices[nxt]
	return play.keys[action]
end

function Settings.ResetKeys()
	local play = Settings.Ensure()
	for i = 1, #Settings.KEY_ACTIONS do
		local action = Settings.KEY_ACTIONS[i]
		play.keys[action] = Settings.DEFAULTS[action]
	end
	return play.keys
end

function Settings.KeyLabel(keyName)
	keyName = normalizeKeyName(keyName) or tostring(keyName or "?")
	if DISPLAY[keyName] then return DISPLAY[keyName] end
	return keyName
end

-- True when a pressed key name drives an action (primary key, plus the
-- source defaults while the action is still mapped to its default).
function Settings.KeyIs(action, key)
	if type(key) ~= "string" then return false end
	key = key:upper()
	local primary = Settings.GetKey(action)
	if primary == key then return true end
	if primary == Settings.DEFAULTS[action] then
		local alts = Settings.ALT_KEYS[action] or {}
		for i = 1, #alts do
			if alts[i] == key then return true end
		end
	end
	return false
end

function Settings.SummaryLines()
	local keys = Settings.Keys()
	local out = {}
	for _, name in ipairs({ "music", "sfx", "autoOpen", "autoClose", "openOnLogin" }) do
		out[#out + 1] = name .. ": " .. (Settings.GetBool(name) and "on" or "off")
	end
	for i = 1, #Settings.KEY_ACTIONS do
		local action = Settings.KEY_ACTIONS[i]
		out[#out + 1] = action .. ": " .. tostring(keys[action])
	end
	return out
end

return Settings
