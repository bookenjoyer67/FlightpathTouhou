-- Flightpath Touhou: native gamepad support using the WoW: Forever 1.60
-- C_GamePad API (Interface 16001).
--
-- Digital-only mapping: the client's mapped device state is polled on demand
-- (no always-on OnUpdate frame, no per-frame allocations; Poll returns one
-- reused scratch table). Button names are resolved dynamically from
-- C_GamePad.ButtonIndexToConfigName(i) for every button present in the mapped
-- state, so remapped/custom configs work without hard-coded array indices.
-- The left stick is quantised per-axis with a configurable deadzone and ORed
-- with the D-pad; the result feeds the same 4 direction + shoot/bomb/focus
-- input bits as the keyboard and mouse so the simulation and replay input
-- format stay unchanged. Every C_GamePad call is pcall-guarded and degrades
-- cleanly to "no gamepad" when the API is absent or errors.
local T = FlightpathTouhou
local Gamepad = {}
T.Gamepad = Gamepad

Gamepad.DEFAULT_DEADZONE = 0.35
Gamepad.MIN_DEADZONE = 0.10
Gamepad.MAX_DEADZONE = 0.80
-- Small "Low" channel rumble while shoot is held (re-armed before the ~1 s
-- client pulse lapses; stopped on release/pause/close/hide/disconnect/off).
Gamepad.RUMBLE_CHANNEL = "Low"
Gamepad.DEFAULT_RUMBLE_INTENSITY = 0.2
Gamepad.MIN_RUMBLE_INTENSITY = 0.05
Gamepad.MAX_RUMBLE_INTENSITY = 1.0
Gamepad.RUMBLE_INTERVAL = 0.6
Gamepad.rumble = {
	active = false, issued = false, timer = 0,
	emits = 0, stops = 0, intensity = 0.2,
}

-- Documented default config button names (0-based 0..31); used only as a
-- fallback when C_GamePad.ButtonIndexToConfigName is missing or returns nil.
local DEFAULT_NAMES = {
	"Up", "Right", "Down", "Left",
	"Face1", "Face2", "Face3", "Face4", "Face5", "Face6",
	"LStickIn", "RStickIn", "LShoulder", "RShoulder", "LTrigger", "RTrigger",
	"LStickUp", "LStickRight", "LStickDown", "LStickLeft",
	"RStickUp", "RStickRight", "RStickDown", "RStickLeft",
	"Paddle1", "Paddle2", "Paddle3", "Paddle4",
	"Forward", "Back", "System", "Social",
}
Gamepad.DEFAULT_BUTTON_NAMES = DEFAULT_NAMES

-- Action codes (numeric for fast zero-allocation dispatch in Poll).
local ACT_UP, ACT_RIGHT, ACT_DOWN, ACT_LEFT = 1, 2, 3, 4
local ACT_SHOOT, ACT_BOMB, ACT_FOCUS = 5, 6, 7
local ACT_LTRIGGER, ACT_RTRIGGER = 8, 9
local ACT_LSHOULDER, ACT_RSHOULDER = 10, 11
local ACT_BACK, ACT_FORWARD, ACT_SYSTEM = 12, 13, 14

-- Authoritative case-insensitive config-name mapping accepting every
-- documented spelling: canonical PAD* names (returned by the real Forever
-- client's ButtonIndexToConfigName and used in GamePadConfig_Default.json)
-- AND the alias names (Face1, LTrigger, Up, ...).
local NAME_ACTIONS = {
	["up"] = ACT_UP, ["paddup"] = ACT_UP,
	["right"] = ACT_RIGHT, ["paddright"] = ACT_RIGHT,
	["down"] = ACT_DOWN, ["padddown"] = ACT_DOWN,
	["left"] = ACT_LEFT, ["paddleft"] = ACT_LEFT,
	["face1"] = ACT_SHOOT, ["pad1"] = ACT_SHOOT,
	["face2"] = ACT_BOMB, ["pad2"] = ACT_BOMB,
	["face3"] = ACT_FOCUS, ["pad3"] = ACT_FOCUS,
	["ltrigger"] = ACT_LTRIGGER, ["padltrigger"] = ACT_LTRIGGER,
	["rtrigger"] = ACT_RTRIGGER, ["padrtrigger"] = ACT_RTRIGGER,
	["lshoulder"] = ACT_LSHOULDER, ["padlshoulder"] = ACT_LSHOULDER,
	["rshoulder"] = ACT_RSHOULDER, ["padrshoulder"] = ACT_RSHOULDER,
	["back"] = ACT_BACK, ["padback"] = ACT_BACK,
	["forward"] = ACT_FORWARD, ["padforward"] = ACT_FORWARD,
	["system"] = ACT_SYSTEM, ["padsystem"] = ACT_SYSTEM,
}
-- (Face4/PAD4..Face6/PAD6, sticks, paddles and Social stay unmapped.)

-- Logical action labels for status/action reporting per action code.
local ACTION_LABELS = {
	[ACT_UP] = "up", [ACT_RIGHT] = "right", [ACT_DOWN] = "down", [ACT_LEFT] = "left",
	[ACT_SHOOT] = "shoot,advance", [ACT_BOMB] = "bomb", [ACT_FOCUS] = "focus",
	[ACT_LTRIGGER] = "bomb", [ACT_RTRIGGER] = "shoot",
	[ACT_LSHOULDER] = "focus", [ACT_RSHOULDER] = "focus",
	[ACT_BACK] = "pause,advance", [ACT_FORWARD] = "pause", [ACT_SYSTEM] = "pause",
}

-- Canonical bindings resolved once per session via ButtonBindingToIndex as a
-- defensive fallback when the name scan yields no shoot/bomb/focus mapping
-- at all (e.g. ButtonIndexToConfigName missing or returning odd strings).
local BINDING_LIST = {
	{ name = "PAD1", code = ACT_SHOOT },
	{ name = "PAD2", code = ACT_BOMB },
	{ name = "PAD3", code = ACT_FOCUS },
	{ name = "PADRTRIGGER", code = ACT_RTRIGGER },
	{ name = "PADLTRIGGER", code = ACT_LTRIGGER },
	{ name = "PADLSHOULDER", code = ACT_LSHOULDER },
	{ name = "PADRSHOULDER", code = ACT_RSHOULDER },
	{ name = "PADDUP", code = ACT_UP },
	{ name = "PADDRIGHT", code = ACT_RIGHT },
	{ name = "PADDDOWN", code = ACT_DOWN },
	{ name = "PADDLEFT", code = ACT_LEFT },
	{ name = "PADBACK", code = ACT_BACK },
	{ name = "PADFORWARD", code = ACT_FORWARD },
	{ name = "PADSYSTEM", code = ACT_SYSTEM },
}

-- Reused scratch result (no per-frame allocations in steady state).
Gamepad.last = {
	available = false, enabled = false, deviceID = nil,
	statePresent = false, stateLost = false, wasInUse = false,
	name = nil, labelStyle = nil,
	buttonCount = 0, axisCount = 0, stickCount = 0, buttonListCount = 0,
	left = false, right = false, up = false, down = false,
	shoot = false, bomb = false, focus = false,
	pause = false, pauseEdge = false, pauseOtherEdge = false,
	back = false, backEdge = false,
	advance = false, advanceEdge = false,
	any = false,
	resolvedVia = "none",
	stickX = 0, stickY = 0, stickLen = 0,
}
local last = Gamepad.last

-- Edge history + per-index name/down caches (all reused).
local prev = { pause = false, other = false, back = false, advance = false }
local rawNames = {}
local lowerNames = {}
local actionCodes = {}
local downCache = {}
local hadState = false
local bindingAttempted = false
local bindingResolved = nil
local flags = {
	up = false, down = false, left = false, right = false,
	face1 = false, face2 = false, face3 = false,
	ltrigger = false, rtrigger = false, lshoulder = false, rshoulder = false,
	back = false, forward = false, system = false,
}

local function isObject(v)
	local t = type(v)
	return t == "table" or t == "userdata"
end

local function call0(fn)
	if type(fn) ~= "function" then return nil end
	local ok, a = pcall(fn)
	if not ok then return nil end
	return a
end

local function call1(fn, a)
	if type(fn) ~= "function" then return nil end
	local ok, r = pcall(fn, a)
	if not ok then return nil end
	return r
end

local function lowerName(v)
	if type(v) ~= "string" then return "" end
	return (v:lower():match("^%s*(.-)%s*$")) or ""
end

local function clearFlags()
	flags.up, flags.down, flags.left, flags.right = false, false, false, false
	flags.face1, flags.face2, flags.face3 = false, false, false
	flags.ltrigger, flags.rtrigger = false, false
	flags.lshoulder, flags.rshoulder = false, false
	flags.back, flags.forward, flags.system = false, false, false
end

local function applyCode(code)
	if code == ACT_UP then flags.up = true
	elseif code == ACT_RIGHT then flags.right = true
	elseif code == ACT_DOWN then flags.down = true
	elseif code == ACT_LEFT then flags.left = true
	elseif code == ACT_SHOOT then flags.face1 = true
	elseif code == ACT_BOMB then flags.face2 = true
	elseif code == ACT_FOCUS then flags.face3 = true
	elseif code == ACT_LTRIGGER then flags.ltrigger = true
	elseif code == ACT_RTRIGGER then flags.rtrigger = true
	elseif code == ACT_LSHOULDER then flags.lshoulder = true
	elseif code == ACT_RSHOULDER then flags.rshoulder = true
	elseif code == ACT_BACK then flags.back = true
	elseif code == ACT_FORWARD then flags.forward = true
	elseif code == ACT_SYSTEM then flags.system = true
	end
end

-- Case-insensitive compare without allocating a lowercased copy.
local function ciEq(str, lowerTarget)
	if type(str) ~= "string" or #str ~= #lowerTarget then return false end
	local tlen = #lowerTarget
	for i = 1, tlen do
		local a = string.byte(str, i)
		if a >= 65 and a <= 90 then a = a + 32 end
		local b = string.byte(lowerTarget, i)
		if a ~= b then return false end
	end
	return true
end

local function safeNum(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return 0 end
	return v
end

local function resetEdges()
	prev.pause = false
	prev.other = false
	prev.back = false
	prev.advance = false
end

-- Clear all held digital bits/edges (pause/close/StopCapture/phase change and
-- safety disconnect). Keeps the client state metadata for the status dump.
function Gamepad.ClearHeld()
	last.left = false
	last.right = false
	last.up = false
	last.down = false
	last.shoot = false
	last.bomb = false
	last.focus = false
	last.any = false
	last.pause = false
	last.pauseEdge = false
	last.pauseOtherEdge = false
	last.back = false
	last.backEdge = false
	last.advance = false
	last.advanceEdge = false
	last.stateLost = false
	last.wasInUse = false
end
Gamepad.Release = Gamepad.ClearHeld

-- Full reset after device disconnect/active-device change: also forget edge
-- history and the previous mapped-state presence so a fresh device starts
-- clean (no stuck edges or state-lost false positives).
function Gamepad.ResetState()
	Gamepad.ClearHeld()
	Gamepad.rumble.active = false
	Gamepad.rumble.issued = false
	Gamepad.rumble.timer = 0
	resetEdges()
	hadState = false
	last.statePresent = false
	last.stateLost = false
	last.wasInUse = false
	last.available = false
	last.enabled = false
	last.deviceID = nil
	last.name = nil
	last.labelStyle = nil
	last.buttonCount = 0
	last.axisCount = 0
	last.stickCount = 0
	last.buttonListCount = 0
	last.stickX, last.stickY, last.stickLen = 0, 0, 0
end

function Gamepad.InvalidateNames()
	for k in pairs(rawNames) do rawNames[k] = nil end
	for k in pairs(lowerNames) do lowerNames[k] = nil end
	for k in pairs(actionCodes) do actionCodes[k] = nil end
	-- Config changes may remap bindings: re-resolve the fallback once.
	bindingAttempted = false
	bindingResolved = nil
end

-- Debug/test helper: forget the cached ButtonBindingToIndex resolution.
function Gamepad.ResetBindingCache()
	bindingAttempted = false
	bindingResolved = nil
end

local function resolveBindingIndices(CG)
	if bindingAttempted then return bindingResolved end
	bindingAttempted = true
	local out = {}
	local fn = CG and CG.ButtonBindingToIndex
	if type(fn) == "function" then
		for i = 1, #BINDING_LIST do
			local entry = BINDING_LIST[i]
			local ok, idx = pcall(fn, entry.name)
			if ok then
				if type(idx) == "string" then idx = tonumber(idx) end
				if type(idx) == "number" and idx == idx
					and idx ~= math.huge and idx ~= -math.huge then
					idx = math.floor(idx)
					if idx >= 0 then
						out[#out + 1] = { name = entry.name, code = entry.code, index = idx }
					end
				end
			end
		end
	end
	bindingResolved = out
	return out
end

function Gamepad.IsAvailable()
	return isObject(rawget(_G, "C_GamePad"))
end

local function vibrationReady()
	local CG = rawget(_G, "C_GamePad")
	if not isObject(CG) then return nil end
	local ok, enabled = pcall(function()
		if type(CG.IsEnabled) ~= "function" then return false end
		return CG.IsEnabled()
	end)
	if not ok or enabled ~= true then return nil end
	return CG
end

local function clampIntensity(value)
	local v = tonumber(value)
	if not v or v ~= v or v == math.huge or v == -math.huge then
		v = Gamepad.DEFAULT_RUMBLE_INTENSITY
	end
	if v < Gamepad.MIN_RUMBLE_INTENSITY then v = Gamepad.MIN_RUMBLE_INTENSITY end
	if v > Gamepad.MAX_RUMBLE_INTENSITY then v = Gamepad.MAX_RUMBLE_INTENSITY end
	return v
end

-- Emit one Low-channel pulse. Never touches C_GamePad when absent/disabled;
-- every call is pcall-guarded.
function Gamepad.EmitRumble(intensity)
	local CG = vibrationReady()
	if not CG or type(CG.SetVibration) ~= "function" then return false end
	intensity = clampIntensity(intensity)
	local ok = pcall(CG.SetVibration, Gamepad.RUMBLE_CHANNEL, intensity)
	if not ok then return false end
	local r = Gamepad.rumble
	r.active = true
	r.issued = true
	r.timer = 0
	r.emits = r.emits + 1
	r.intensity = intensity
	return true
end

-- Stop the rumble immediately if a pulse was issued (no-op otherwise).
function Gamepad.StopRumble()
	local r = Gamepad.rumble
	local wasIssued = r.issued
	r.active = false
	r.issued = false
	r.timer = 0
	if not wasIssued then return false end
	local CG = vibrationReady()
	if not CG or type(CG.StopVibration) ~= "function" then return false end
	local ok = pcall(CG.StopVibration)
	if ok then r.stops = r.stops + 1 end
	return ok
end

-- Per-frame edge/re-arm driver: called once per play-window update, not per
-- simulation tick. Issues only on press/release edges or every
-- RUMBLE_INTERVAL while shoot stays held; zero allocations in steady state.
function Gamepad.UpdateRumble(dt, shoot, enabled, intensity)
	local r = Gamepad.rumble
	if not enabled or not shoot then
		if r.issued then Gamepad.StopRumble() else
			r.active = false
			r.timer = 0
		end
		return false
	end
	if r.active and r.issued then
		local step = tonumber(dt) or 0
		if step < 0 then step = 0 end
		r.timer = r.timer + step
		if r.timer + 1e-9 < Gamepad.RUMBLE_INTERVAL then return true end
		-- Re-arm before the client's ~1 s vibration pulse lapses.
		return Gamepad.EmitRumble(intensity)
	end
	return Gamepad.EmitRumble(intensity)
end

-- Poll C_GamePad and return the reused scratch table. Deadzone is clamped to
-- 0.10..0.80; each stick axis is active strictly outside the deadzone and
-- quantised to a direction bit (no analog speed).
function Gamepad.Poll(deadzone)
	local prevAny = last.any == true
	local l = last
	l.available = false
	l.enabled = false
	l.deviceID = nil
	l.statePresent = false
	l.stateLost = false
	l.wasInUse = false
	l.name = nil
	l.labelStyle = nil
	l.buttonCount = 0
	l.axisCount = 0
	l.stickCount = 0
	l.buttonListCount = 0
	l.left = false
	l.right = false
	l.up = false
	l.down = false
	l.shoot = false
	l.bomb = false
	l.focus = false
	l.pause = false
	l.pauseEdge = false
	l.pauseOtherEdge = false
	l.back = false
	l.backEdge = false
	l.advance = false
	l.advanceEdge = false
	l.any = false
	l.resolvedVia = "none"
	l.stickX, l.stickY, l.stickLen = 0, 0, 0

	local CG = rawget(_G, "C_GamePad")
	if not isObject(CG) then
		hadState = false
		resetEdges()
		return l
	end
	l.available = true
	l.enabled = call0(CG.IsEnabled) == true

	local activeID = call0(CG.GetActiveDeviceID)
	if type(activeID) == "number" then l.deviceID = activeID end

	local st
	if type(CG.GetDeviceMappedState) == "function" then
		if l.deviceID ~= nil then
			st = call1(CG.GetDeviceMappedState, l.deviceID)
			if type(st) ~= "table" then st = call0(CG.GetDeviceMappedState) end
		else
			st = call0(CG.GetDeviceMappedState)
		end
	end

	if type(st) ~= "table" then
		-- Mapped state disappeared. If gamepad input was in use on the
		-- previous poll, flag it so the play window clears held bits and
		-- pauses the run safely.
		if hadState and prevAny then
			l.stateLost = true
			l.wasInUse = true
		end
		hadState = false
		resetEdges()
		return l
	end

	hadState = true
	l.statePresent = true
	l.name = type(st.name) == "string" and st.name or nil
	l.labelStyle = st.labelStyle

	local buttons = st.buttons
	local listCount = type(buttons) == "table" and #buttons or 0
	local declaredButtons = tonumber(st.buttonCount)
	l.buttonListCount = listCount
	l.buttonCount = declaredButtons or listCount
	local axes = st.axes
	l.axisCount = tonumber(st.axisCount) or (type(axes) == "table" and #axes or 0)
	local sticks = st.sticks
	local stickCount = type(sticks) == "table" and #sticks or 0
	l.stickCount = tonumber(st.stickCount) or stickCount

	clearFlags()

	local nameFn = CG.ButtonIndexToConfigName
	local hasNameFn = type(nameFn) == "function"
	local hasCoreNameMapping = false
	for i = 0, listCount - 1 do
		local raw
		if hasNameFn then
			local okn, nm = pcall(nameFn, i)
			if okn and type(nm) == "string" and nm ~= "" then raw = nm end
		end
		if raw == nil then raw = DEFAULT_NAMES[i + 1] end
		local lower = lowerNames[i]
		local code = actionCodes[i]
		if raw ~= rawNames[i] or lower == nil or code == nil then
			rawNames[i] = raw
			lower = lowerName(raw)
			lowerNames[i] = lower
			code = NAME_ACTIONS[lower] or 0
			actionCodes[i] = code
		end
		if code >= ACT_SHOOT and code <= ACT_RSHOULDER then hasCoreNameMapping = true end
		local down = type(buttons) == "table" and buttons[i + 1] == true or false
		downCache[i] = down
		if down and code ~= 0 then applyCode(code) end
	end

	if hasCoreNameMapping then
		l.resolvedVia = "names"
	else
		-- Defensive fallback: ButtonBindingToIndex resolved once per session;
		-- read state.buttons[index+1] directly. All calls pcall-guarded.
		local resolved = resolveBindingIndices(CG)
		if #resolved > 0 then l.resolvedVia = "bindings" end
		if #resolved > 0 and type(buttons) == "table" then
			for bi = 1, #resolved do
				local entry = resolved[bi]
				if buttons[entry.index + 1] == true then
					applyCode(entry.code)
				end
			end
		end
	end

	-- Left stick: prefer a stick explicitly named "Left", otherwise sticks[1]
	-- (documented left stick on the default config).
	local stick = type(sticks) == "table" and sticks[1] or nil
	if type(sticks) == "table" then
		for i = 1, #sticks do
			local s = sticks[i]
			if type(s) == "table" and ciEq(s.name, "left") then
				stick = s
				break
			end
		end
	end
	local sx, sy, sl = 0, 0, 0
	if type(stick) == "table" then
		sx = safeNum(stick.x)
		sy = safeNum(stick.y)
		if type(stick.len) == "number" and stick.len == stick.len then
			sl = safeNum(stick.len)
		else
			sl = math.sqrt(sx * sx + sy * sy)
		end
	end
	l.stickX, l.stickY, l.stickLen = sx, sy, sl

	local dz = tonumber(deadzone) or Gamepad.DEFAULT_DEADZONE
	if dz ~= dz or dz == math.huge or dz == -math.huge then dz = Gamepad.DEFAULT_DEADZONE end
	if dz < Gamepad.MIN_DEADZONE then dz = Gamepad.MIN_DEADZONE
	elseif dz > Gamepad.MAX_DEADZONE then dz = Gamepad.MAX_DEADZONE end

	local stickLeft, stickRight, stickUp, stickDown = false, false, false, false
	if sx > dz then stickRight = true elseif sx < -dz then stickLeft = true end
	if sy > dz then stickUp = true elseif sy < -dz then stickDown = true end

	if not l.enabled then
		-- Client GamePadEnable/IsEnabled() is off: no digital output.
		clearFlags()
		stickLeft, stickRight, stickUp, stickDown = false, false, false, false
	end

	local rawLeft = flags.left or stickLeft
	local rawRight = flags.right or stickRight
	local rawUp = flags.up or stickUp
	local rawDown = flags.down or stickDown
	local rawShoot = flags.face1 or flags.rtrigger
	local rawBomb = flags.face2 or flags.ltrigger
	local rawFocus = flags.face3 or flags.lshoulder or flags.rshoulder
	local rawBack = flags.back
	local rawAdvance = flags.face1 or flags.back
	local rawPause = flags.back or flags.forward or flags.system
	local rawPauseOther = flags.forward or flags.system

	l.left = rawLeft
	l.right = rawRight
	l.up = rawUp
	l.down = rawDown
	l.shoot = rawShoot
	l.bomb = rawBomb
	l.focus = rawFocus
	l.back = rawBack
	l.advance = rawAdvance
	l.pause = rawPause
	l.pauseEdge = rawPause and not prev.pause
	l.pauseOtherEdge = rawPauseOther and not prev.other
	l.backEdge = rawBack and not prev.back
	l.advanceEdge = rawAdvance and not prev.advance
	l.any = rawLeft or rawRight or rawUp or rawDown or rawShoot or rawBomb or rawFocus
	prev.pause = rawPause
	prev.other = rawPauseOther
	prev.back = rawBack
	prev.advance = rawAdvance
	return l
end

-- Status/debug snapshot (allocates; command/diagnostics only). Polls without
-- consuming press edges so a status dump cannot swallow a pause press.
function Gamepad.GetStatus(deadzone)
	local savePause, saveOther, saveBack, saveAdvance = prev.pause, prev.other, prev.back, prev.advance
	local saveHad = hadState
	local saveAny = last.any
	local l = Gamepad.Poll(deadzone)
	local listCount = l.buttonListCount or 0

	-- Effective actions per config index: name-table mapping plus, when the
	-- name scan failed, the cached ButtonBindingToIndex resolution.
	local actionsByIndex = {}
	local function addAction(idx, code)
		if type(idx) ~= "number" or idx < 0 or code == 0 then return end
		local list = actionsByIndex[idx]
		if not list then
			list = {}
			actionsByIndex[idx] = list
		end
		for k = 1, #list do
			if list[k] == code then return end
		end
		list[#list + 1] = code
	end
	for i = 0, listCount - 1 do
		local code = actionCodes[i] or 0
		if code ~= 0 then addAction(i, code) end
	end
	if l.resolvedVia == "bindings" and bindingResolved then
		for bi = 1, #bindingResolved do
			local entry = bindingResolved[bi]
			addAction(entry.index, entry.code)
		end
	end

	local function actionText(idx)
		local list = actionsByIndex[idx]
		if not list then return "unmapped" end
		local parts = {}
		for k = 1, #list do
			parts[#parts + 1] = ACTION_LABELS[list[k]] or ("action" .. tostring(list[k]))
		end
		return table.concat(parts, "+")
	end

	local buttonsOut = {}
	for i = 0, listCount - 1 do
		local name = rawNames[i] or DEFAULT_NAMES[i + 1] or ("Button" .. i)
		buttonsOut[#buttonsOut + 1] = {
			index = i, name = name, down = downCache[i] == true,
			actions = actionText(i),
		}
	end

	-- Resolved mapping summary: which config index became each logical action.
	local categories = { "shoot", "bomb", "focus", "pause", "advance", "up", "right", "down", "left" }
	local catMap = {}
	for ci = 1, #categories do catMap[categories[ci]] = {} end
	local sortedIdx = {}
	for idx in pairs(actionsByIndex) do sortedIdx[#sortedIdx + 1] = idx end
	table.sort(sortedIdx)
	local function addCat(cat, idx)
		local list = catMap[cat]
		local entry = { index = idx, name = rawNames[idx] or DEFAULT_NAMES[idx + 1] or ("Button" .. idx) }
		for k = 1, #list do
			if list[k].index == idx then return end
		end
		list[#list + 1] = entry
	end
	for si = 1, #sortedIdx do
		local idx = sortedIdx[si]
		local list = actionsByIndex[idx]
		for k = 1, #list do
			local code = list[k]
			if code == ACT_SHOOT then addCat("shoot", idx); addCat("advance", idx)
			elseif code == ACT_BOMB or code == ACT_LTRIGGER then addCat("bomb", idx)
			elseif code == ACT_FOCUS or code == ACT_LSHOULDER or code == ACT_RSHOULDER then addCat("focus", idx)
			elseif code == ACT_RTRIGGER then addCat("shoot", idx)
			elseif code == ACT_BACK then addCat("pause", idx); addCat("advance", idx)
			elseif code == ACT_FORWARD or code == ACT_SYSTEM then addCat("pause", idx)
			elseif code == ACT_UP then addCat("up", idx)
			elseif code == ACT_RIGHT then addCat("right", idx)
			elseif code == ACT_DOWN then addCat("down", idx)
			elseif code == ACT_LEFT then addCat("left", idx)
			end
		end
	end
	local mappedParts = {}
	local resolved = {}
	for ci = 1, #categories do
		local cat = categories[ci]
		local entries = catMap[cat]
		local parts = {}
		local plain = {}
		for k = 1, #entries do
			local e = entries[k]
			parts[#parts + 1] = e.index .. "(" .. e.name .. ")"
			plain[#plain + 1] = { index = e.index, name = e.name }
		end
		resolved[cat] = plain
		mappedParts[#mappedParts + 1] = cat .. "=" .. (#parts > 0 and table.concat(parts, "+") or "none")
	end
	local status = {
		available = l.available == true,
		present = l.available == true,
		enabled = l.enabled == true,
		deviceID = l.deviceID,
		statePresent = l.statePresent == true,
		stateLost = l.stateLost == true,
		name = l.name,
		labelStyle = l.labelStyle,
		buttonCount = l.buttonCount or 0,
		axisCount = l.axisCount or 0,
		stickCount = l.stickCount or 0,
		buttonListCount = l.buttonListCount or 0,
		stickX = l.stickX or 0, stickY = l.stickY or 0, stickLen = l.stickLen or 0,
		left = l.left == true, right = l.right == true,
		up = l.up == true, down = l.down == true,
		shoot = l.shoot == true, bomb = l.bomb == true, focus = l.focus == true,
		buttons = buttonsOut,
		resolvedVia = l.resolvedVia or "none",
		mappedActions = table.concat(mappedParts, " "),
		resolved = resolved,
	}
	prev.pause, prev.other, prev.back, prev.advance = savePause, saveOther, saveBack, saveAdvance
	hadState = saveHad
	last.any = saveAny
	return status
end

function Gamepad.FormatStatus(deadzone)
	local st = Gamepad.GetStatus(deadzone)
	local lines = {}
	lines[#lines + 1] = "gamepad status: C_GamePad=" .. (st.available and "present" or "absent")
	local rumbleOn = true
	if T.Settings and T.Settings.GetGamepadRumble then rumbleOn = T.Settings.GetGamepadRumble() == true end
	local rumbleIntensity = Gamepad.DEFAULT_RUMBLE_INTENSITY
	if T.Settings and T.Settings.GetGamepadRumbleIntensity then
		rumbleIntensity = T.Settings.GetGamepadRumbleIntensity()
	end
	if not st.available then
		lines[#lines + 1] = "  buttons: (unavailable)"
		lines[#lines + 1] = "  leftStick: x=0.000 y=0.000 len=0.000"
		lines[#lines + 1] = string.format("  gamepadRumble: %s (%.2f, Low)",
			rumbleOn and "on" or "off", rumbleIntensity)
		return lines
	end
	lines[#lines + 1] = "  IsEnabled: " .. (st.enabled and "true" or "false")
	lines[#lines + 1] = "  activeDeviceID: " .. tostring(st.deviceID or "nil")
	lines[#lines + 1] = "  mappedState: " .. (st.statePresent and "present" or "absent") ..
		" name=" .. tostring(st.name or "nil") ..
		" labelStyle=" .. tostring(st.labelStyle or "nil")
	lines[#lines + 1] = string.format("  counts: buttonCount=%d axisCount=%d stickCount=%d",
		st.buttonCount or 0, st.axisCount or 0, st.stickCount or 0)
	lines[#lines + 1] = "  resolvedVia: " .. tostring(st.resolvedVia or "none")
	local parts = {}
	for i = 1, #st.buttons do
		local b = st.buttons[i]
		parts[#parts + 1] = string.format("%d=%s%s(%s)", b.index, b.name,
			b.down and "[down]" or "", b.actions or "unmapped")
	end
	lines[#lines + 1] = "  buttons: " .. (#parts > 0 and table.concat(parts, " ") or "(none)")
	lines[#lines + 1] = "  mappedActions: " .. (st.mappedActions or "")
	lines[#lines + 1] = string.format("  leftStick: x=%.3f y=%.3f len=%.3f",
		st.stickX or 0, st.stickY or 0, st.stickLen or 0)
	lines[#lines + 1] = string.format(
		"  mapped: left=%s right=%s up=%s down=%s shoot=%s bomb=%s focus=%s",
		st.left and "on" or "off", st.right and "on" or "off",
		st.up and "on" or "off", st.down and "on" or "off",
		st.shoot and "on" or "off", st.bomb and "on" or "off",
		st.focus and "on" or "off")
	lines[#lines + 1] = string.format("  gamepadRumble: %s (%.2f, Low)",
		rumbleOn and "on" or "off", rumbleIntensity)
	return lines
end

return Gamepad
