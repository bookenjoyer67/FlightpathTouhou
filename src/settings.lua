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
	shoot = {}, bomb = { "E" }, focus = { "RSHIFT" }, pause = { "ESCAPE" },
}

Settings.CHOICES = {
	up = { "UP", "W" },
	down = { "DOWN", "S" },
	left = { "LEFT", "A" },
	right = { "RIGHT", "D" },
	shoot = { "Z", "SPACE", "ENTER", "J" },
	bomb = { "X", "C", "V", "B", "E" },
	focus = { "LSHIFT", "RSHIFT", "LCTRL", "RCTRL", "SPACE" },
	pause = { "P", "ESCAPE", "TAB", "BACKSPACE" },
}

Settings.KEY_TITLES = {
	up = "Move Up", down = "Move Down", left = "Move Left", right = "Move Right",
	shoot = "Shoot", bomb = "Bomb", focus = "Focus", pause = "Pause",
}

local TOGGLE_NAMES = { "autoOpen", "autoClose", "openOnLogin", "music", "sfx", "shareLeaderboard", "showChatFullscreen" }
Settings.TOGGLE_NAMES = TOGGLE_NAMES

-- Persisted progression/mode flags (plain booleans, default false).
local FLAG_NAMES = { "extraUnlocked", "practice", "campaign", "endingStage6", "endingExtra", "showFps", "autoLowGfx", "playFullscreen" }
Settings.FLAG_NAMES = FLAG_NAMES

-- Base System graphics quality presets (leftmost slider value is 1 on this
-- client) plus safe visual-only WoW CVars temporarily lowered while the play
-- window is visible with play.autoLowGfx enabled. The modern WoW Forever 1.60
-- client stores per-profile prefixed CVars (normal graphics* + raidGraphics*
-- plus shared/RAID* variants) in Config.wtf; legacy unprefixed names are kept
-- as optional fallbacks only. Audio/UI scale/display/fullscreen/resolution/
-- refresh/VSync settings are deliberately absent. Every target is attempted
-- via SetCVar even when GetCVar returns nil (some prefixed CVars are settable
-- without a readable value); originals are captured only when readable and
-- restored exactly.
Settings.GRAPHICS_QUALITY_CVAR = "graphicsQuality"
Settings.RAID_GRAPHICS_QUALITY_CVAR = "raidGraphicsQuality"
Settings.GRAPHICS_QUALITY_LOW = "1"
Settings.GRAPHICS_PRESET_CVARS = { "graphicsQuality", "raidGraphicsQuality" }
Settings.LOW_GFX_TARGETS = {
	-- Normal/world profile: base preset first (may cascade dependent cvars).
	-- Slider CVars use the client's internal 0..9 range (UI displays +1, so 0
	-- is the leftmost "1" notch).
	{ "graphicsQuality", "0" },
	{ "graphicsViewDistance", "0" },
	{ "graphicsEnvironmentDetail", "0" },
	{ "graphicsGroundClutter", "0" },
	{ "graphicsShadowQuality", "0" },
	{ "graphicsParticleDensity", "0" },
	{ "graphicsSpellDensity", "0" },
	{ "graphicsTextureResolution", "0" },
	{ "graphicsLiquidDetail", "0" },
	{ "graphicsPBRLiquidDetail", "0" },
	{ "graphicsProjectedTextures", "0" },
	{ "graphicsSSAO", "0" },
	{ "graphicsDepthEffects", "0" },
	{ "graphicsLightMode", "0" },
	{ "graphicsComputeEffects", "0" },
	{ "graphicsOutlineMode", "0" },
	-- Shared/world profile visual cvars (also written by the engine under
	-- these unprefixed names in Config.wtf).
	{ "graphicsSunshafts", "0" },
	{ "sunShafts", "0" },
	{ "waterDetail", "0" },
	{ "projectedTextures", "0" },
	{ "SSAO", "0" },
	{ "pbrLiquidDetail", "0" },
	{ "groundEffectDensity", "0" },
	{ "groundEffectDist", "70" },
	{ "groundEffectFade", "0" },
	{ "shadowMode", "0" },
	{ "shadowNumCascades", "1" },
	{ "shadowSoft", "0" },
	{ "shadowTextureSize", "512" },
	{ "shadowBlendCascades", "0" },
	{ "refraction", "0" },
	{ "weatherDensity", "0" },
	{ "volumeFogLevel", "0" },
	{ "giQuality", "0" },
	-- Active raid/instanced profile: per-setting raidGraphics* (preset first).
	{ "raidGraphicsQuality", "0" },
	{ "raidGraphicsViewDistance", "0" },
	{ "raidGraphicsEnvironmentDetail", "0" },
	{ "raidGraphicsGroundClutter", "0" },
	{ "raidGraphicsShadowQuality", "0" },
	{ "raidGraphicsParticleDensity", "0" },
	{ "raidGraphicsSpellDensity", "0" },
	{ "raidGraphicsTextureResolution", "0" },
	{ "raidGraphicsLiquidDetail", "0" },
	{ "raidGraphicsPBRLiquidDetail", "0" },
	{ "raidGraphicsProjectedTextures", "0" },
	{ "raidGraphicsSSAO", "0" },
	{ "raidGraphicsDepthEffects", "0" },
	{ "raidGraphicsLightMode", "0" },
	{ "raidGraphicsComputeEffects", "0" },
	{ "raidGraphicsOutlineMode", "0" },
	-- Raid profile shared/RAID* equivalents.
	{ "raidGraphicsSunshafts", "0" },
	{ "RAIDsunShafts", "0" },
	{ "RAIDWaterDetail", "0" },
	{ "RAIDprojectedTextures", "0" },
	{ "RAIDSSAO", "0" },
	{ "RAIDpbrLiquidDetail", "0" },
	{ "RAIDgroundEffectDensity", "0" },
	{ "RAIDgroundEffectDist", "70" },
	{ "RAIDgroundEffectFade", "0" },
	{ "RAIDshadowMode", "0" },
	{ "RAIDshadowNumCascades", "1" },
	{ "RAIDshadowSoft", "0" },
	{ "RAIDshadowTextureSize", "512" },
	{ "RAIDshadowBlendCascades", "0" },
	{ "RAIDparticleDensity", "0" },
	{ "RAIDparticleMTDensity", "0" },
	{ "RAIDentityShadowFadeScale", "0" },
	{ "RAIDrefraction", "0" },
	{ "RAIDweatherDensity", "0" },
	{ "RAIDVolumeFogLevel", "0" },
	{ "RAIDgiQuality", "0" },
	{ "RAIDOutlineEngineMode", "0" },
	{ "RAIDreflectionMode", "0" },
	{ "RAIDrippleDetail", "0" },
	-- Legacy/unprefixed fallbacks (only captured/restored when readable).
	{ "viewDistance", "1" },
	{ "environmentDetail", "0" },
	{ "shadowQuality", "0" },
	{ "particleDensity", "0" },
	{ "textureResolution", "0" },
	{ "texRes", "0" },
	{ "specular", "0" },
	{ "trilinear", "0" },
	{ "multisampling", "0" },
}
local LOW_GFX_NAMES = {}
for i = 1, #Settings.LOW_GFX_TARGETS do
	LOW_GFX_NAMES[Settings.LOW_GFX_TARGETS[i][1]] = Settings.LOW_GFX_TARGETS[i][2]
end
Settings.LOW_GFX_NAMES = LOW_GFX_NAMES

local lowGfxActive = false
local lowGfxOriginals = nil
local lowGfxWrites = nil
-- Auto-low graphics lifecycle: a short debounce absorbs transient frame
-- hide/show pairs (menu/stage transitions, fullscreen refreshes) so the
-- graphics CVar set is applied once per logical window open and restored only
-- when the window truly closes or the setting is turned off.
Settings.LOW_GFX_HIDE_DEBOUNCE = 0.2
local lowGfxStats = {
	applyCount = 0,
	restoreCount = 0,
	writeCalls = 0,
	skippedEqual = 0,
	alreadyActive = 0,
	debounceScheduled = 0,
	debounceCancelled = 0,
	debounceRestores = 0,
}
local lowGfxDebounce = { pending = false, elapsed = 0, frame = nil }
local GRAPHICS_PRESET_SET = {}
for i = 1, #Settings.GRAPHICS_PRESET_CVARS do
	GRAPHICS_PRESET_SET[Settings.GRAPHICS_PRESET_CVARS[i]] = true
end

local function validCVarValue(value)
	if type(value) == "string" then return true end
	if type(value) == "number" then
		return value == value and value ~= math.huge and value ~= -math.huge
	end
	return false
end

local function readCVar(name)
	local fn = rawget(_G, "GetCVar")
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, name)
	if not ok or value == nil then return nil end
	return value
end

local function writeCVar(name, value)
	local fn = rawget(_G, "SetCVar")
	if type(fn) ~= "function" then return false end
	lowGfxStats.writeCalls = lowGfxStats.writeCalls + 1
	local ok, res = pcall(fn, name, value)
	if not ok then return false end
	if res == false then return false end
	return true
end

local function sanitizeOriginals(raw)
	if type(raw) ~= "table" then return {}, 0 end
	local originals = {}
	local count = 0
	for i = 1, #Settings.LOW_GFX_TARGETS do
		local name = Settings.LOW_GFX_TARGETS[i][1]
		local value = raw[name]
		if value ~= nil and validCVarValue(value) then
			originals[name] = value
			count = count + 1
		end
	end
	return originals, count
end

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
	-- Extra unlock, practice toggle and campaign mode are independent plain
	-- booleans, default false; anything else (string/number/table/function) is
	-- reset on boot. Campaign + practice is valid (an unranked practice
	-- campaign run), so both true values are kept as-is.
	for i = 1, #FLAG_NAMES do
		local name = FLAG_NAMES[i]
		if type(play[name]) ~= "boolean" then play[name] = false end
	end
	-- Pending auto-low-graphics snapshot (originals captured before lowering
	-- and restored on the next login/reload). Keep only a valid active plain
	-- snapshot of known safe CVars; anything corrupt is dropped.
	local pendingGfx = play.lowGfx
	if type(pendingGfx) == "table" and pendingGfx.active == true
		and type(pendingGfx.originals) == "table" then
		local originals = sanitizeOriginals(pendingGfx.originals)
		play.lowGfx = { active = true, originals = originals }
	else
		play.lowGfx = nil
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
function Settings.SetPractice(value)
	value = value and true or false
	local play = Settings.Ensure()
	play.practice = value
	return play.practice
end
function Settings.GetCampaign() return Settings.GetFlag("campaign") end
function Settings.SetCampaign(value)
	value = value and true or false
	local play = Settings.Ensure()
	play.campaign = value
	return play.campaign
end
function Settings.GetRunMode()
	if Settings.GetCampaign() then return "campaign" end
	return "arcade"
end
function Settings.SetRunMode(mode)
	mode = type(mode) == "string" and mode:lower() or ""
	if mode == "arcade" then
		local play = Settings.Ensure()
		play.campaign = false
		return "arcade"
	elseif mode == "campaign" then
		Settings.SetCampaign(true)
		return "campaign"
	end
	return nil
end
function Settings.CycleRunMode(dir)
	dir = tonumber(dir) or 1
	if dir < 0 then dir = -1 else dir = 1 end
	local order = { "arcade", "campaign" }
	local cur = Settings.GetRunMode()
	local idx = 1
	for i = 1, #order do if order[i] == cur then idx = i; break end end
	local nxt = ((idx - 1 + dir) % #order) + 1
	return Settings.SetRunMode(order[nxt])
end
function Settings.GetShowFps() return Settings.GetFlag("showFps") end
function Settings.SetShowFps(value) return Settings.SetFlag("showFps", value) end
function Settings.ToggleShowFps() return Settings.SetShowFps(not Settings.GetShowFps()) end
function Settings.GetAutoLowGfx() return Settings.GetFlag("autoLowGfx") end
function Settings.SetAutoLowGfx(value) return Settings.SetFlag("autoLowGfx", value) end
function Settings.ToggleAutoLowGfx() return Settings.SetAutoLowGfx(not Settings.GetAutoLowGfx()) end
function Settings.GetPlayFullscreen() return Settings.GetFlag("playFullscreen") end
function Settings.SetPlayFullscreen(value) return Settings.SetFlag("playFullscreen", value) end
function Settings.TogglePlayFullscreen() return Settings.SetPlayFullscreen(not Settings.GetPlayFullscreen()) end
function Settings.GetOpenOnLogin() return Settings.GetBool("openOnLogin") end
function Settings.SetOpenOnLogin(value) return Settings.SetBool("openOnLogin", value) end
function Settings.ToggleOpenOnLogin() return Settings.ToggleBool("openOnLogin") end
function Settings.GetShareLeaderboard() return Settings.GetBool("shareLeaderboard") end
function Settings.SetShareLeaderboard(value) return Settings.SetBool("shareLeaderboard", value) end
function Settings.ToggleShareLeaderboard() return Settings.ToggleBool("shareLeaderboard") end
function Settings.GetShowChatFullscreen() return Settings.GetBool("showChatFullscreen") end
function Settings.SetShowChatFullscreen(value)
	local v = Settings.SetBool("showChatFullscreen", value)
	if T.Play and T.Play.SyncChatToast then pcall(T.Play.SyncChatToast) end
	return v
end
function Settings.ToggleShowChatFullscreen() return Settings.SetShowChatFullscreen(not Settings.GetShowChatFullscreen()) end

local function persistLowGfx(originals)
	local play = Settings.Ensure()
	local copy = {}
	for i = 1, #Settings.LOW_GFX_TARGETS do
		local name = Settings.LOW_GFX_TARGETS[i][1]
		local value = originals[name]
		if value ~= nil and validCVarValue(value) then copy[name] = value end
	end
	play.lowGfx = { active = true, originals = copy }
end

local function sameCVarValue(a, b)
	return a == b and type(a) == type(b)
end

local function restoreOriginals(originals)
	if type(originals) ~= "table" then return 0 end
	local saved = {}
	local order = {}
	local seen = {}
	local function add(name)
		if seen[name] or GRAPHICS_PRESET_SET[name] then return end
		seen[name] = true
		local value = originals[name]
		if value ~= nil and validCVarValue(value) then
			saved[name] = value
			order[#order + 1] = name
		end
	end
	for i = 1, #Settings.LOW_GFX_TARGETS do
		add(Settings.LOW_GFX_TARGETS[i][1])
	end
	local extras = {}
	for name in pairs(originals) do
		if not seen[name] and LOW_GFX_NAMES[name] and not GRAPHICS_PRESET_SET[name] then
			extras[#extras + 1] = name
		end
	end
	table.sort(extras)
	for i = 1, #extras do add(extras[i]) end
	local presets = {}
	for i = 1, #Settings.GRAPHICS_PRESET_CVARS do
		local name = Settings.GRAPHICS_PRESET_CVARS[i]
		local value = originals[name]
		if value ~= nil and validCVarValue(value) then
			presets[#presets + 1] = { name = name, value = value }
		end
	end
	local count = 0
	local function write(name, value)
		if writeCVar(name, value) then count = count + 1 end
	end
	local function writeIfChanged(name, value)
		if not sameCVarValue(readCVar(name), value) then write(name, value) end
	end
	local function reassertIndividuals()
		for i = 1, #order do
			local name = order[i]
			if not sameCVarValue(readCVar(name), saved[name]) then
				write(name, saved[name])
			end
		end
	end
	-- Restore the individual saved CVars first, then each saved profile
	-- preset (which may cascade and rewrite dependent CVars), and finally
	-- re-assert every saved original that a preset cascade disturbed so the
	-- exact presets and all individual originals are present at the end.
	-- Values already equal to their saved original are not written again.
	for i = 1, #order do writeIfChanged(order[i], saved[order[i]]) end
	for i = 1, #presets do writeIfChanged(presets[i].name, presets[i].value) end
	reassertIndividuals()
	for pass = 1, 2 do
		local changed = false
		for i = 1, #presets do
			if not sameCVarValue(readCVar(presets[i].name), presets[i].value) then
				write(presets[i].name, presets[i].value)
				changed = true
			end
		end
		if not changed then break end
		reassertIndividuals()
	end
	return count
end

function Settings.IsLowGraphicsActive()
	return lowGfxActive == true
end

function Settings.IsLowGraphicsDebouncePending()
	return lowGfxDebounce.pending == true, lowGfxDebounce.elapsed or 0
end

function Settings.GetLowGraphicsStats()
	local copy = {}
	for k, v in pairs(lowGfxStats) do copy[k] = v end
	copy.debouncePending = lowGfxDebounce.pending == true
	copy.debounceElapsed = lowGfxDebounce.elapsed or 0
	copy.debounceSeconds = Settings.LOW_GFX_HIDE_DEBOUNCE
	return copy
end

function Settings.GetLowGraphicsState()
	local copy = {}
	local count = 0
	if type(lowGfxOriginals) == "table" then
		for name, value in pairs(lowGfxOriginals) do
			copy[name] = value
			count = count + 1
		end
	end
	return {
		active = lowGfxActive == true, originals = copy, count = count,
		applyCount = lowGfxStats.applyCount,
		restoreCount = lowGfxStats.restoreCount,
		writeCalls = lowGfxStats.writeCalls,
		skippedEqual = lowGfxStats.skippedEqual,
		debouncePending = lowGfxDebounce.pending == true,
		debounceElapsed = lowGfxDebounce.elapsed or 0,
	}
end

local function cvarsEquivalent(a, b)
	return tostring(a) == tostring(b)
end

-- Lower existing safe visual CVars to their minimal values once, recording
-- each exact original value in runtime state and a plain pending SavedVariables
-- snapshot. Repeated calls while active are no-ops (no per-frame SetCVar).
-- Targets already at their desired value are not written again.
function Settings.ApplyLowGraphics()
	if lowGfxActive then
		lowGfxStats.alreadyActive = lowGfxStats.alreadyActive + 1
		return false
	end
	-- Snapshot every readable original BEFORE changing anything: setting the
	-- graphicsQuality/raidGraphicsQuality presets can cascade and rewrite
	-- dependent CVars, while the explicit individual targets below still
	-- lower them as fallback. Every target is then written even when
	-- GetCVar returned nil (some prefixed CVars are settable but unreadable
	-- until after the write); only readable originals can be restored.
	local originals = {}
	for i = 1, #Settings.LOW_GFX_TARGETS do
		local name = Settings.LOW_GFX_TARGETS[i][1]
		local current = readCVar(name)
		if current ~= nil and validCVarValue(current) then originals[name] = current end
	end
	lowGfxOriginals = originals
	lowGfxActive = true
	local writes = {}
	lowGfxWrites = writes
	for i = 1, #Settings.LOW_GFX_TARGETS do
		local name, low = Settings.LOW_GFX_TARGETS[i][1], Settings.LOW_GFX_TARGETS[i][2]
		local current = readCVar(name)
		if current ~= nil and validCVarValue(current) and cvarsEquivalent(current, low) then
			lowGfxStats.skippedEqual = lowGfxStats.skippedEqual + 1
			writes[name] = {
				existed = true,
				ok = true,
				skipped = true,
				after = current,
			}
		else
			local ok = writeCVar(name, low)
			local after = readCVar(name)
			writes[name] = {
				existed = originals[name] ~= nil,
				ok = ok == true,
				after = (after ~= nil and validCVarValue(after)) and after or nil,
			}
		end
	end
	lowGfxStats.applyCount = lowGfxStats.applyCount + 1
	persistLowGfx(originals)
	return true
end

-- Restore the exact originals captured by ApplyLowGraphics (or a pending
-- snapshot persisted in SavedVariables) and clear the pending state.
function Settings.RestoreLowGraphics()
	Settings.CancelLowGraphicsDebounce()
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	local pending = play and type(play.lowGfx) == "table" and play.lowGfx or nil
	local originals = lowGfxOriginals
	if originals == nil and pending and pending.active == true
		and type(pending.originals) == "table" then
		originals = pending.originals
	end
	local restored = false
	if originals ~= nil then
		restoreOriginals(originals)
		restored = true
		lowGfxStats.restoreCount = lowGfxStats.restoreCount + 1
	end
	lowGfxActive = false
	lowGfxOriginals = nil
	lowGfxWrites = nil
	if play and play.lowGfx ~= nil then play.lowGfx = nil end
	return restored
end

-- Boot/reload recovery: if a lowered snapshot survived a /reload or crash,
-- restore the saved originals before any new apply and clear the snapshot.
function Settings.RestorePendingLowGraphics()
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	if not play then return false end
	local pending = play.lowGfx
	if type(pending) ~= "table" or pending.active ~= true
		or type(pending.originals) ~= "table" then
		if pending ~= nil then play.lowGfx = nil end
		return false
	end
	Settings.CancelLowGraphicsDebounce()
	restoreOriginals(pending.originals)
	lowGfxStats.restoreCount = lowGfxStats.restoreCount + 1
	play.lowGfx = nil
	lowGfxActive = false
	lowGfxOriginals = nil
	lowGfxWrites = nil
	return true
end

-- Setting-toggle/refresh sync: turning the setting off restores immediately;
-- an enabled window visible applies once and stays applied. A hidden window
-- with the setting enabled does nothing here (frame OnHide debounces and a
-- true close restores explicitly), so transient hide/show pairs never thrash
-- graphics CVars.
function Settings.SyncLowGraphics(visible)
	if not Settings.GetAutoLowGfx() then
		Settings.CancelLowGraphicsDebounce()
		Settings.RestoreLowGraphics()
	elseif visible then
		Settings.CancelLowGraphicsDebounce()
		if not lowGfxActive then Settings.ApplyLowGraphics() end
	end
end

function Settings.CancelLowGraphicsDebounce()
	local d = lowGfxDebounce
	if d.pending then
		lowGfxStats.debounceCancelled = lowGfxStats.debounceCancelled + 1
	end
	d.pending = false
	d.elapsed = 0
	if d.frame then d.frame:Hide() end
end

local function lowGfxDebounceFrame()
	local d = lowGfxDebounce
	if not d.frame then
		local f = CreateFrame("Frame")
		d.frame = f
		f:SetScript("OnUpdate", function(_, elapsed)
			Settings.LowGraphicsDebounceTick(elapsed)
		end)
		f:Hide()
	end
	return d.frame
end

function Settings.LowGraphicsDebounceTick(elapsed)
	local d = lowGfxDebounce
	if not d.pending then
		if d.frame then d.frame:Hide() end
		return
	end
	if not Settings.GetAutoLowGfx() then
		Settings.RestoreLowGraphics()
		return
	end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	if elapsed > 0.5 then elapsed = 0.5 end
	d.elapsed = (d.elapsed or 0) + elapsed
	if d.elapsed >= Settings.LOW_GFX_HIDE_DEBOUNCE then
		d.pending = false
		d.elapsed = 0
		if d.frame then d.frame:Hide() end
		lowGfxStats.debounceRestores = lowGfxStats.debounceRestores + 1
		Settings.RestoreLowGraphics()
	end
end

-- Logical play-window lifecycle: opened = visible + enabled applies once and
-- stays applied; hidden is debounced so transient hide/show pairs do not
-- thrash graphics CVars; closed restores immediately.
function Settings.LowGraphicsWindowOpened()
	Settings.CancelLowGraphicsDebounce()
	if Settings.GetAutoLowGfx() and not lowGfxActive then
		Settings.ApplyLowGraphics()
	end
end

-- Frame OnShow handler: cancel any pending hide debounce and keep/apply the
-- active lowering without rewriting CVars when it is already active.
function Settings.LowGraphicsWindowShown()
	Settings.LowGraphicsWindowOpened()
end

function Settings.LowGraphicsWindowHidden()
	Settings.CancelLowGraphicsDebounce()
	if not lowGfxActive then return end
	if not Settings.GetAutoLowGfx() then
		Settings.RestoreLowGraphics()
		return
	end
	local d = lowGfxDebounce
	d.pending = true
	d.elapsed = 0
	lowGfxStats.debounceScheduled = lowGfxStats.debounceScheduled + 1
	lowGfxDebounceFrame():Show()
end

function Settings.LowGraphicsWindowClosed()
	Settings.CancelLowGraphicsDebounce()
	Settings.RestoreLowGraphics()
end

local function fmtProbeValue(value)
	if value == nil then return "nil" end
	return tostring(value)
end

-- Diagnostics for the real client: list every candidate target with whether
-- GetCVar currently returns it, its current value, the desired low value, the
-- saved original, the last apply write result, and whether the current value
-- matches the desired low value.
function Settings.ProbeLowGraphics()
	local state = Settings.GetLowGraphicsState()
	local rows = {}
	for i = 1, #Settings.LOW_GFX_TARGETS do
		local name, target = Settings.LOW_GFX_TARGETS[i][1], Settings.LOW_GFX_TARGETS[i][2]
		local current = readCVar(name)
		local original = state.originals[name]
		local write = lowGfxWrites and lowGfxWrites[name] or nil
		local lowered = nil
		if current ~= nil and validCVarValue(current) then
			lowered = tostring(current) == tostring(target)
		end
		rows[#rows + 1] = {
			name = name,
			target = target,
			exists = current ~= nil,
			value = (current ~= nil and validCVarValue(current)) and current or nil,
			original = original,
			writeOk = write and write.ok or nil,
			writeTried = write ~= nil,
			lowered = lowered,
			active = state.active,
		}
	end
	return {
		active = state.active,
		autoLowGfx = Settings.GetAutoLowGfx(),
		originalCount = state.count,
		targetCount = #Settings.LOW_GFX_TARGETS,
		rows = rows,
	}
end

function Settings.FormatLowGraphicsProbe()
	local probe = Settings.ProbeLowGraphics()
	local lines = {}
	lines[#lines + 1] = string.format(
		"lowgfx probe: autoLowGfx=%s active=%s targets=%d originals=%d applies=%d restores=%d writeCalls=%d skippedEqual=%d pending=%s",
		probe.autoLowGfx and "on" or "off",
		probe.active and "on" or "off",
		probe.targetCount, probe.originalCount,
		lowGfxStats.applyCount, lowGfxStats.restoreCount, lowGfxStats.writeCalls,
		lowGfxStats.skippedEqual, lowGfxDebounce.pending and "yes" or "no")
	for i = 1, #probe.rows do
		local row = probe.rows[i]
		local writeText = "untried"
		if row.writeTried then writeText = row.writeOk and "ok" or "fail" end
		local loweredText = "nil"
		if row.lowered == true then loweredText = "yes"
		elseif row.lowered == false then loweredText = "no" end
		lines[#lines + 1] = "lowgfx probe " .. row.name
			.. ": exists=" .. (row.exists and "yes" or "no")
			.. " value=" .. fmtProbeValue(row.value)
			.. " target=" .. tostring(row.target)
			.. " original=" .. fmtProbeValue(row.original)
			.. " write=" .. writeText
			.. " lowered=" .. loweredText
	end
	return lines
end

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
	out[#out + 1] = "autoLowGfx: " .. (Settings.GetAutoLowGfx() and "on" or "off")
	out[#out + 1] = "playFullscreen: " .. (Settings.GetPlayFullscreen() and "on" or "off")
	out[#out + 1] = "shareLeaderboard: " .. (Settings.GetShareLeaderboard() and "on" or "off")
	out[#out + 1] = "showChatFullscreen: " .. (Settings.GetShowChatFullscreen() and "on" or "off")
	for i = 1, #Settings.KEY_ACTIONS do
		local action = Settings.KEY_ACTIONS[i]
		out[#out + 1] = action .. ": " .. tostring(keys[action])
	end
	return out
end

return Settings
