-- Native gamepad support (C_GamePad): dynamic button-name resolution, absent
-- API no-op, deadzone/diagonals, D-pad OR stick, shoot/bomb/focus/triggers,
-- focus parity with keyboard, pause press-edge, dialogue advance (and no
-- advance during replay), disconnect/state-loss safety, input gating, replay
-- record/playback parity from gamepad input, settings persistence/commands,
-- panel toggle, /fpttouhou gamepad enable cvar, and the status dump.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: gamepad (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.5.4", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local CG = C_GamePad
local defaultButtonNames = M.gamepad.buttonNames
local originalNameFn = CG.ButtonIndexToConfigName
local originalBindingFn = CG.ButtonBindingToIndex

local function freshState(opts)
	return M.NewGamepadState(opts)
end

local function configIndex(name)
	local want = tostring(name):lower()
	for i = 1, #M.gamepad.buttonNames do
		if tostring(M.gamepad.buttonNames[i]):lower() == want then return i - 1 end
	end
	error("no config button named " .. tostring(name))
end

local function setButton(state, name, down)
	M.GamepadSetButton(state, configIndex(name), down)
end

local function resetGamepad()
	M.gamepad.enabled = true
	M.gamepad.activeDeviceID = 5
	M.gamepad.state = nil
	M.gamepad.buttonNames = defaultButtonNames
	M.gamepad.noButtonIndexToConfigName = false
	M.gamepad.buttonBindings = nil
	M.gamepad.noButtonBindingToIndex = false
	M.gamepad.buttonBindingError = false
	M.gamepad.buttonBindingLookups = 0
	CG.ButtonIndexToConfigName = originalNameFn
	CG.ButtonBindingToIndex = originalBindingFn
	T.Gamepad.ResetBindingCache()
	T.Gamepad.ResetState()
end

local function ensureShown()
	if not Play.IsShown() then H.check(Play.Open(), "open play window") end
end

local function stepTicks(n)
	local s = Play._GetSim()
	local target = s.tick + n
	env.runUntil(function() return Play._GetSim() and Play._GetSim().tick >= target end, 2)
	return Play._GetSim()
end

-- ------------------------------------------------------------ defaults
H.eq(Settings.GetGamepad(), true, "gamepad setting defaults on")
H.eq(db.play.gamepad, true, "gamepad setting persisted plain true")
H.eq(Settings.GetGamepadDeadzone(), 0.35, "gamepad deadzone defaults 0.35")
H.eq(db.play.gamepadDeadzone, 0.35, "gamepad deadzone persisted plain 0.35")
local summary = table.concat(Settings.SummaryLines(), "\n")
H.contains(summary, "gamepad: on", "settings summary includes gamepad")
H.contains(summary, "gamepadDeadzone: 0.35", "settings summary includes deadzone")
H.eq(M.cvarSetCalls.GamePadEnable, nil, "GamePadEnable cvar never set automatically")

-- ------------------------------------------------------------ absent API no-op
do
	local saved = C_GamePad
	C_GamePad = nil
	local gp = T.Gamepad.Poll(0.35)
	H.eq(gp.available, false, "absent C_GamePad: not available")
	H.eq(gp.left or gp.right or gp.up or gp.down, false, "absent C_GamePad: no directions")
	H.eq(gp.shoot or gp.bomb or gp.focus, false, "absent C_GamePad: no buttons")
	H.eq(gp.pauseEdge or gp.advanceEdge, false, "absent C_GamePad: no edges")
	H.eq(gp.stateLost, false, "absent C_GamePad: no state loss")
	local status = T.Gamepad.GetStatus(0.35)
	H.eq(status.available, false, "absent status available false")
	local lines = T.Gamepad.FormatStatus(0.35)
	H.contains(table.concat(lines, "\n"), "C_GamePad=absent", "status says absent")
	ensureShown()
	Play.Restart()
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	env.step(1 / 60)
	H.eq(sim.input.left, false, "absent: no left")
	H.eq(sim.input.right, false, "absent: no right")
	H.eq(sim.input.up, false, "absent: no up")
	H.eq(sim.input.down, false, "absent: no down")
	H.eq(sim.input.shoot, false, "absent: no shoot")
	H.eq(sim.input.bomb, false, "absent: no bomb")
	H.eq(sim.input.focus, false, "absent: no focus")
	H.eq(Play._GetPhase(), "playing", "absent C_GamePad does not break play")
	Play.Pause("paused")
	C_GamePad = saved
end

-- ------------------------------------------------------------ dynamic name resolution
do
	-- Reverse the config names, mix upper/lower case: the mapping must follow
	-- ButtonIndexToConfigName, never hard-coded array indices.
	local names = {}
	local n = #defaultButtonNames
	for i = 1, n do
		local nm = defaultButtonNames[n - i + 1]
		if i % 2 == 0 then nm = nm:upper() else nm = nm:lower() end
		names[i] = nm
	end
	H.check(configIndex("face1") == 4, "original config has Face1 at index 4")
	M.gamepad.buttonNames = names
	H.check(configIndex("face1") ~= 4, "shuffled config moves Face1 off index 4")
	local st = freshState()
	setButton(st, "face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local gp = T.Gamepad.Poll(0.35)
	H.eq(gp.shoot, true, "Face1 resolved dynamically in shuffled/case-mixed config")
	H.eq(gp.bomb, false, "Face1 is not bomb in shuffled config")
	H.eq(gp.focus, false, "Face1 is not focus in shuffled config")
	setButton(st, "face1", false)
	setButton(st, "left", true)
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.left, true, "D-pad Left resolved dynamically in shuffled config")
	H.eq(gp.up, false, "shuffled D-pad Up not pressed")
	-- Fallback when ButtonIndexToConfigName is missing: default names.
	M.gamepad.buttonNames = defaultButtonNames
	CG.ButtonIndexToConfigName = nil
	st = freshState()
	M.GamepadSetButton(st, 4, true) -- 0-based index 4 = Face1 in default config
	M.gamepad.state = st
	T.Gamepad.ResetState()
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.shoot, true, "fallback default config names when ButtonIndexToConfigName missing")
	CG.ButtonIndexToConfigName = originalNameFn
	-- Only iterate the mapped state's own buttons length.
	st = freshState({ buttons = {} })
	M.GamepadSetButton(st, 4, false)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.buttonListCount, 0, "uses mapped state's own buttons length")
	H.eq(gp.shoot, false, "empty buttons table yields no buttons")
end

-- ------------------------------------------------------------ PAD* canonical names (real Forever client)
do
	-- The real client's GamePadConfig_Default.json lists canonical PAD* names
	-- (PAD1, PAD2, PAD3, PADLTRIGGER, PADDUP, PADBACK, ...) and
	-- ButtonIndexToConfigName can return those instead of the Face*/alias
	-- spellings. Every documented spelling must map identically.
	local PAD_NAMES = {
		"PADDUP", "PADDRIGHT", "PADDDOWN", "PADDLEFT",
		"PAD1", "PAD2", "PAD3", "PAD4", "PAD5", "PAD6",
		"PADLSTICK", "PADRSTICK", "PADLSHOULDER", "PADRSHOULDER",
		"PADLTRIGGER", "PADRTRIGGER",
		"PADLSTICKUP", "PADLSTICKRIGHT", "PADLSTICKDOWN", "PADLSTICKLEFT",
		"PADRSTICKUP", "PADRSTICKRIGHT", "PADRSTICKDOWN", "PADRSTICKLEFT",
		"PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4",
		"PADFORWARD", "PADBACK", "PADSYSTEM", "PADSOCIAL",
	}
	local function pollPadDown(names)
		local st = freshState()
		for i = 1, #names do setButton(st, names[i], true) end
		M.gamepad.state = st
		T.Gamepad.ResetState()
		return T.Gamepad.Poll(0.35)
	end
	resetGamepad()
	M.gamepad.buttonNames = PAD_NAMES
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetState()
	local gp = pollPadDown({ "PAD1" })
	H.eq(gp.shoot, true, "PAD1 shoots")
	H.eq(gp.bomb or gp.focus, false, "PAD1 only shoots")
	H.eq(gp.advance, true, "PAD1 advances dialogue")
	gp = pollPadDown({ "PADRTRIGGER" })
	H.eq(gp.shoot, true, "PADRTRIGGER shoots")
	gp = pollPadDown({ "PAD2" })
	H.eq(gp.bomb, true, "PAD2 bombs")
	H.eq(gp.shoot or gp.focus, false, "PAD2 only bombs")
	gp = pollPadDown({ "PADLTRIGGER" })
	H.eq(gp.bomb, true, "PADLTRIGGER bombs")
	gp = pollPadDown({ "PAD3" })
	H.eq(gp.focus, true, "PAD3 focuses")
	H.eq(gp.shoot or gp.bomb, false, "PAD3 only focuses")
	gp = pollPadDown({ "PADLSHOULDER" })
	H.eq(gp.focus, true, "PADLSHOULDER focuses")
	gp = pollPadDown({ "PADRSHOULDER" })
	H.eq(gp.focus, true, "PADRSHOULDER focuses")
	for _, nm in ipairs({ "PAD4", "PAD5", "PAD6", "PADLSTICK", "PADRSTICK", "PADSOCIAL" }) do
		gp = pollPadDown({ nm })
		H.check(not (gp.shoot or gp.bomb or gp.focus), nm .. " is unmapped")
	end
	gp = pollPadDown({ "PADDUP" })
	H.check(gp.up and not gp.down and not gp.left and not gp.right, "PADDUP is up")
	gp = pollPadDown({ "PADDRIGHT" })
	H.check(gp.right and not gp.left and not gp.up and not gp.down, "PADDRIGHT is right")
	gp = pollPadDown({ "PADDDOWN" })
	H.check(gp.down and not gp.up and not gp.left and not gp.right, "PADDDOWN is down")
	gp = pollPadDown({ "PADDLEFT" })
	H.check(gp.left and not gp.right and not gp.up and not gp.down, "PADDLEFT is left")
	gp = pollPadDown({ "PADBACK" })
	H.check(gp.pause and gp.back and gp.advance, "PADBACK pauses and advances")
	gp = pollPadDown({ "PADFORWARD" })
	H.check(gp.pause and not gp.back and not gp.advance, "PADFORWARD pauses only")
	gp = pollPadDown({ "PADSYSTEM" })
	H.check(gp.pause and not gp.back and not gp.advance, "PADSYSTEM pauses only")

	-- Real-client symptom regression: with PAD* names the stick must not be
	-- the only thing that works; PAD1/PAD2/PAD3 + stick all produce input.
	do
		local st = freshState()
		M.GamepadSetStick(st, 0.8, 0, 1)
		setButton(st, "PAD1", true)
		setButton(st, "PAD2", true)
		setButton(st, "PAD3", true)
		M.gamepad.state = st
		T.Gamepad.ResetState()
		gp = T.Gamepad.Poll(0.35)
		H.eq(gp.right, true, "PAD* config: stick still moves")
		H.eq(gp.shoot, true, "PAD* config: PAD1 shoots (stick-only impossible)")
		H.eq(gp.bomb, true, "PAD* config: PAD2 bombs")
		H.eq(gp.focus, true, "PAD* config: PAD3 focuses")
		local status = T.Gamepad.GetStatus(0.35)
		H.eq(status.resolvedVia, "names", "PAD* config resolves via names")
		H.contains(status.mappedActions, "shoot=4(PAD1)", "PAD status reports shoot index/name")
		H.contains(status.mappedActions, "bomb=5(PAD2)", "PAD status reports bomb index/name")
		H.contains(status.mappedActions, "focus=6(PAD3)", "PAD status reports focus index/name")
		H.contains(status.mappedActions, "pause=28(PADFORWARD)+29(PADBACK)+30(PADSYSTEM)",
			"PAD status reports pause indices/names")
		local sawPauseBack = false
		for _, e in ipairs(status.resolved.pause) do
			if e.index == 29 and e.name == "PADBACK" then sawPauseBack = true end
		end
		H.check(sawPauseBack, "PAD status resolved.pause includes 29(PADBACK)")
		local text = table.concat(T.Gamepad.FormatStatus(0.35), "\n")
		H.contains(text, "4=PAD1[down](shoot,advance)", "PAD status per-button actions/down")
		H.contains(text, "mappedActions: shoot=4(PAD1)", "PAD status mappedActions line")
	end

	-- Mixed canonical/alias spellings in one device.
	resetGamepad()
	local mixed = {}
	for i = 1, #defaultButtonNames do mixed[i] = defaultButtonNames[i] end
	mixed[1] = "PADDUP"
	mixed[2] = "Right"
	mixed[3] = "padddown"
	mixed[4] = "Left"
	mixed[5] = "FACE1"
	mixed[6] = "pad2"
	mixed[7] = "Face3"
	mixed[13] = "PADLSHOULDER"
	mixed[14] = "rshoulder"
	mixed[15] = "padltrigger"
	mixed[16] = "padrtrigger"
	mixed[29] = "padforward"
	mixed[30] = "Back"
	mixed[31] = "PADSYSTEM"
	M.gamepad.buttonNames = mixed
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetState()
	gp = pollPadDown({ "FACE1" })
	H.eq(gp.shoot, true, "mixed names: FACE1 shoots")
	gp = pollPadDown({ "pad2" })
	H.eq(gp.bomb, true, "mixed names: pad2 bombs")
	gp = pollPadDown({ "Face3" })
	H.eq(gp.focus, true, "mixed names: Face3 focuses")
	gp = pollPadDown({ "PADLSHOULDER" })
	H.eq(gp.focus, true, "mixed names: PADLSHOULDER focuses")
	gp = pollPadDown({ "rshoulder" })
	H.eq(gp.focus, true, "mixed names: rshoulder focuses")
	gp = pollPadDown({ "padltrigger" })
	H.eq(gp.bomb, true, "mixed names: padltrigger bombs")
	gp = pollPadDown({ "padrtrigger" })
	H.eq(gp.shoot, true, "mixed names: padrtrigger shoots")
	gp = pollPadDown({ "Back" })
	H.check(gp.pause and gp.back and gp.advance, "mixed names: Back pauses and advances")
	gp = pollPadDown({ "padforward" })
	H.check(gp.pause and not gp.back, "mixed names: padforward pauses")
	gp = pollPadDown({ "PADSYSTEM" })
	H.check(gp.pause and not gp.back, "mixed names: PADSYSTEM pauses")
	gp = pollPadDown({ "PADDUP" })
	H.eq(gp.up, true, "mixed names: PADDUP up")
	gp = pollPadDown({ "padddown" })
	H.eq(gp.down, true, "mixed names: padddown down")

	-- Shuffled PAD* order: names still drive the mapping, never fixed indices.
	resetGamepad()
	local shuffledPad = {}
	for i = 1, #PAD_NAMES do shuffledPad[i] = PAD_NAMES[#PAD_NAMES - i + 1] end
	M.gamepad.buttonNames = shuffledPad
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetState()
	H.check(configIndex("PAD1") ~= 4, "shuffled PAD config moves PAD1 off index 4")
	H.check(configIndex("PAD2") ~= 5, "shuffled PAD config moves PAD2 off index 5")
	gp = pollPadDown({ "PAD1" })
	H.eq(gp.shoot, true, "shuffled PAD names: PAD1 still shoots")
	gp = pollPadDown({ "PAD2" })
	H.eq(gp.bomb, true, "shuffled PAD names: PAD2 still bombs")
	gp = pollPadDown({ "PAD3" })
	H.eq(gp.focus, true, "shuffled PAD names: PAD3 still focuses")
	gp = pollPadDown({ "PADLSHOULDER" })
	H.eq(gp.focus, true, "shuffled PAD names: PADLSHOULDER focuses")

	-- Nil/odd name fallback: a nil button name falls back to the default
	-- names at that index while other buttons keep their API PAD* names.
	resetGamepad()
	M.gamepad.buttonNames = PAD_NAMES
	CG.ButtonIndexToConfigName = function(i)
		if i == 4 then return nil end
		if i == 5 then return "  pad2  " end
		if i == 6 then return nil end
		return PAD_NAMES[i + 1]
	end
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetState()
	gp = pollPadDown({ "PAD1" })
	H.eq(gp.shoot, true, "nil name at index 4 falls back to default Face1")
	gp = pollPadDown({ "PAD2" })
	H.eq(gp.bomb, true, "trimmed lowercase pad2 name still bombs")
	gp = pollPadDown({ "PAD3" })
	H.eq(gp.focus, true, "nil name at index 6 falls back to default Face3")
	CG.ButtonIndexToConfigName = originalNameFn
	resetGamepad()
end

-- ------------------------------------------------------------ ButtonBindingToIndex fallback
do
	resetGamepad()
	local BIND = {
		PAD1 = 10, PAD2 = 11, PAD3 = 12,
		PADRTRIGGER = 13, PADLTRIGGER = 14,
		PADLSHOULDER = 15, PADRSHOULDER = 16,
		PADDUP = 2, PADDRIGHT = 3, PADDDOWN = 4, PADDLEFT = 5,
		PADBACK = 7, PADFORWARD = 8, PADSYSTEM = 9,
	}
	local oddNames = {}
	for i = 1, 20 do oddNames[i] = "Mystery" .. i end
	M.gamepad.buttonNames = oddNames
	M.gamepad.buttonBindings = BIND
	M.gamepad.buttonBindingLookups = 0
	CG.ButtonIndexToConfigName = function(i) return oddNames[i + 1] or ("Unknown" .. i) end
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetBindingCache()
	T.Gamepad.ResetState()

	local st = freshState({ buttonCount = 20 })
	for _, idx in ipairs({ 10, 11, 12, 2, 3, 4, 5, 7 }) do
		M.GamepadSetButton(st, idx, true)
	end
	M.gamepad.state = st
	local gp = T.Gamepad.Poll(0.35)
	H.eq(gp.shoot, true, "binding fallback: PAD1 index shoots")
	H.eq(gp.bomb, true, "binding fallback: PAD2 index bombs")
	H.eq(gp.focus, true, "binding fallback: PAD3 index focuses")
	H.check(gp.up and gp.right and gp.down and gp.left, "binding fallback: PAD directions")
	H.check(gp.pause and gp.back and gp.advance, "binding fallback: PADBACK pauses/advances")
	H.eq(gp.resolvedVia, "bindings", "binding fallback reported in status")
	local lookupsAfterFirst = M.gamepad.buttonBindingLookups
	H.eq(lookupsAfterFirst, 14, "ButtonBindingToIndex queried once per canonical binding")
	-- Cached: repeated polls never call ButtonBindingToIndex again.
	for _ = 1, 5 do T.Gamepad.Poll(0.35) end
	H.eq(M.gamepad.buttonBindingLookups, lookupsAfterFirst,
		"ButtonBindingToIndex cached across polls (once per session)")
	local status = T.Gamepad.GetStatus(0.35)
	H.eq(status.resolvedVia, "bindings", "status resolvedVia bindings")
	H.contains(status.mappedActions, "shoot=10(Mystery11)", "fallback status reports shoot index/name")
	H.contains(status.mappedActions, "bomb=11(Mystery12)", "fallback status reports bomb index/name")
	H.contains(status.mappedActions, "focus=12(Mystery13)", "fallback status reports focus index/name")
	H.contains(status.mappedActions, "pause=7(Mystery8)", "fallback status reports pause index/name")
	local text = table.concat(T.Gamepad.FormatStatus(0.35), "\n")
	H.contains(text, "resolvedVia: bindings", "fallback status text resolvedVia")
	H.contains(text, "10=Mystery11[down](shoot,advance)", "fallback status per-button actions")

	-- Also works for triggers/shoulders mapped via ButtonBindingToIndex.
	M.GamepadSetButton(st, 10, false)
	M.GamepadSetButton(st, 13, true) -- PADRTRIGGER
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.shoot, true, "binding fallback: PADRTRIGGER shoots")
	M.GamepadSetButton(st, 13, false)
	M.GamepadSetButton(st, 14, true) -- PADLTRIGGER
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.bomb, true, "binding fallback: PADLTRIGGER bombs")
	M.GamepadSetButton(st, 14, false)
	M.GamepadSetButton(st, 16, true) -- PADRSHOULDER
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.focus, true, "binding fallback: PADRSHOULDER focuses")

	-- Fallback is NOT consulted when the name scan yields shoot/bomb/focus.
	resetGamepad()
	M.gamepad.buttonBindingLookups = 0
	local defSt = freshState()
	setButton(defSt, "Face1", true)
	M.gamepad.state = defSt
	T.Gamepad.ResetState()
	gp = T.Gamepad.Poll(0.35)
	H.eq(gp.shoot, true, "name scan shoots with Face1")
	H.eq(gp.resolvedVia, "names", "name scan preferred")
	H.eq(M.gamepad.buttonBindingLookups, 0, "ButtonBindingToIndex not called when names map core actions")

	-- API differences never error: throwing function, nil function, odd returns.
	resetGamepad()
	M.gamepad.buttonNames = oddNames
	CG.ButtonIndexToConfigName = function(i) return oddNames[i + 1] or ("Unknown" .. i) end
	M.gamepad.buttonBindingError = true
	T.Gamepad.InvalidateNames()
	T.Gamepad.ResetBindingCache()
	T.Gamepad.ResetState()
	st = freshState({ buttonCount = 20 })
	M.GamepadSetButton(st, 10, true)
	M.gamepad.state = st
	local okPoll, res = pcall(T.Gamepad.Poll, 0.35)
	H.check(okPoll, "throwing ButtonBindingToIndex never errors Poll")
	H.check(type(res) == "table" and res.shoot == false, "throwing fallback yields no shoot")
	H.eq(res.resolvedVia, "none", "failed binding fallback reported none")
	M.gamepad.buttonBindingError = false

	T.Gamepad.ResetBindingCache()
	CG.ButtonBindingToIndex = function(name)
		if name == "PAD1" then return "not a number" end
		if name == "PAD2" then return 11 end
		if name == "PAD3" then return -3 end
		return nil
	end
	M.gamepad.state = st
	okPoll, res = pcall(T.Gamepad.Poll, 0.35)
	H.check(okPoll, "odd ButtonBindingToIndex returns never error Poll")
	H.eq(res.shoot, false, "string binding index ignored")
	H.eq(res.bomb, false, "binding index 11 not pressed")
	H.eq(res.focus, false, "negative binding index ignored")
	H.eq(res.resolvedVia, "bindings", "valid binding index accepted alongside odd returns")

	T.Gamepad.ResetBindingCache()
	CG.ButtonBindingToIndex = nil
	okPoll, res = pcall(T.Gamepad.Poll, 0.35)
	H.check(okPoll and type(res) == "table", "missing ButtonBindingToIndex never errors Poll")
	H.eq(res.resolvedVia, "none", "missing ButtonBindingToIndex resolves none")
	CG.ButtonBindingToIndex = originalBindingFn
	resetGamepad()
end

-- ------------------------------------------------------------ deadzone + diagonals
do
	resetGamepad()
	local function pollStick(x, y, dz, opts)
		local st = freshState(opts)
		if not (opts and opts.sticks) then M.GamepadSetStick(st, x, y, 1) end
		M.gamepad.state = st
		T.Gamepad.ResetState()
		return T.Gamepad.Poll(dz or 0.35)
	end
	local gp = pollStick(0.349, 0, 0.35)
	H.eq(gp.left or gp.right, false, "just inside deadzone is neutral")
	gp = pollStick(0.35, 0, 0.35)
	H.eq(gp.left or gp.right, false, "exact deadzone boundary is neutral")
	gp = pollStick(0.351, 0, 0.35)
	H.eq(gp.right, true, "just outside deadzone moves right")
	H.eq(gp.left, false, "positive x is not left")
	gp = pollStick(-0.351, 0, 0.35)
	H.eq(gp.left, true, "negative x moves left")
	gp = pollStick(0, 0.351, 0.35)
	H.eq(gp.up, true, "positive y moves up")
	H.eq(gp.down, false, "positive y is not down")
	gp = pollStick(0, -0.351, 0.35)
	H.eq(gp.down, true, "negative y moves down")
	-- 8-way diagonals: both axis bits set.
	gp = pollStick(0.6, 0.6, 0.35)
	H.check(gp.right and gp.up and not gp.left and not gp.down, "up-right diagonal")
	gp = pollStick(-0.6, 0.6, 0.35)
	H.check(gp.left and gp.up and not gp.right and not gp.down, "up-left diagonal")
	gp = pollStick(-0.6, -0.6, 0.35)
	H.check(gp.left and gp.down and not gp.right and not gp.up, "down-left diagonal")
	gp = pollStick(0.6, -0.6, 0.35)
	H.check(gp.right and gp.down and not gp.left and not gp.up, "down-right diagonal")
	-- Configurable deadzone boundaries + clamp.
	gp = pollStick(0.2, 0, 0.10)
	H.eq(gp.right, true, "deadzone 0.10 accepts 0.2")
	gp = pollStick(0.5, 0, 0.80)
	H.eq(gp.right, false, "deadzone 0.80 ignores 0.5")
	gp = pollStick(0.81, 0, 0.80)
	H.eq(gp.right, true, "deadzone 0.80 accepts 0.81")
	gp = pollStick(0.5, 0, 0.01)
	H.eq(gp.right, true, "deadzone below 0.10 clamps to 0.10")
	gp = pollStick(0.5, 0, 5.0)
	H.eq(gp.right, false, "deadzone above 0.80 clamps to 0.80")
	-- Named "Left" stick is preferred over stick index 1.
	local sticks = {
		{ x = 0, y = 0, len = 0, name = "Right" },
		{ x = 0.9, y = 0, len = 0.9, name = "Left" },
	}
	gp = pollStick(0, 0, 0.35, { sticks = sticks })
	H.eq(gp.right, true, "stick named Left is used")
	H.eq(gp.stickX, 0.9, "status reports named-left stick x")
end

-- ------------------------------------------------------------ D-pad OR stick
do
	resetGamepad()
	local st = freshState()
	M.GamepadSetStick(st, 0.7, 0, 1)
	setButton(st, "Up", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local gp = T.Gamepad.Poll(0.35)
	H.check(gp.up and gp.right and not gp.down and not gp.left, "D-pad Up OR stick Right")
	st = freshState()
	M.GamepadSetStick(st, 0, 0.9, 1)
	setButton(st, "Left", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	gp = T.Gamepad.Poll(0.35)
	H.check(gp.up and gp.left and not gp.right and not gp.down, "D-pad Left OR stick Up")
	st = freshState()
	setButton(st, "Up", true)
	setButton(st, "Right", true)
	setButton(st, "Down", true)
	setButton(st, "Left", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	gp = T.Gamepad.Poll(0.35)
	H.check(gp.up and gp.right and gp.down and gp.left, "all four D-pad directions")
end

-- ------------------------------------------------------------ shoot/bomb/focus + triggers
do
	resetGamepad()
	local function pollDown(names)
		local st = freshState()
		for i = 1, #names do setButton(st, names[i], true) end
		M.gamepad.state = st
		T.Gamepad.ResetState()
		return T.Gamepad.Poll(0.35)
	end
	local gp = pollDown({ "Face1" })
	H.eq(gp.shoot, true, "Face1 shoots")
	H.eq(gp.bomb or gp.focus, false, "Face1 only shoots")
	gp = pollDown({ "RTrigger" })
	H.eq(gp.shoot, true, "RTrigger shoots")
	gp = pollDown({ "Face2" })
	H.eq(gp.bomb, true, "Face2 bombs")
	H.eq(gp.shoot or gp.focus, false, "Face2 only bombs")
	gp = pollDown({ "LTrigger" })
	H.eq(gp.bomb, true, "LTrigger bombs")
	gp = pollDown({ "Face3" })
	H.eq(gp.focus, true, "Face3 focuses")
	H.eq(gp.shoot or gp.bomb, false, "Face3 only focuses")
	gp = pollDown({ "LShoulder" })
	H.eq(gp.focus, true, "LShoulder focuses")
	gp = pollDown({ "RShoulder" })
	H.eq(gp.focus, true, "RShoulder focuses")
	gp = pollDown({ "Face4" })
	H.check(not (gp.shoot or gp.bomb or gp.focus), "Face4 is unmapped")
	-- Client IsEnabled() false disables digital output.
	M.gamepad.enabled = false
	gp = pollDown({ "Face1" })
	H.eq(gp.enabled, false, "client gamepad disabled reported")
	H.eq(gp.shoot, false, "client gamepad disabled yields no shoot")
	M.gamepad.enabled = true
end

-- ------------------------------------------------------------ status dump
do
	resetGamepad()
	local st = freshState({ name = "Test Pad", labelStyle = "Xbox" })
	setButton(st, "Up", true)
	setButton(st, "Face1", true)
	setButton(st, "LTrigger", true)
	M.GamepadSetStick(st, 0.5, -0.25, 1)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local status = T.Gamepad.GetStatus(0.35)
	H.eq(status.available, true, "status available")
	H.eq(status.enabled, true, "status IsEnabled")
	H.eq(status.deviceID, 5, "status active device id")
	H.eq(status.name, "Test Pad", "status mapped-state name")
	H.eq(status.buttonCount, 32, "status buttonCount")
	H.eq(status.axisCount, 6, "status axisCount")
	H.eq(status.stickCount, 2, "status stickCount")
	H.near(status.stickX, 0.5, 1e-9, "status stick x")
	H.near(status.stickY, -0.25, 1e-9, "status stick y")
	H.near(status.stickLen, math.sqrt(0.5 * 0.5 + 0.25 * 0.25), 1e-9, "status stick len")
	local upBtn, face1Btn, ltrigBtn
	for i = 1, #status.buttons do
		local b = status.buttons[i]
		if b.name == "Up" then upBtn = b end
		if b.name == "Face1" then face1Btn = b end
		if b.name == "LTrigger" then ltrigBtn = b end
	end
	H.check(upBtn and upBtn.down == true, "status marks Up down")
	H.check(face1Btn and face1Btn.down == true, "status marks Face1 down")
	H.check(ltrigBtn and ltrigBtn.down == true, "status marks LTrigger down")
	local statusText = table.concat(T.Gamepad.FormatStatus(0.35), "\n")
	H.contains(statusText, "C_GamePad=present", "status text present")
	H.contains(statusText, "IsEnabled: true", "status text IsEnabled")
	H.contains(statusText, "activeDeviceID: 5", "status text device id")
	H.contains(statusText, "name=Test Pad", "status text mapped name")
	H.contains(statusText, "buttonCount=32 axisCount=6 stickCount=2", "status text counts")
	H.contains(statusText, "0=Up[down]", "status text button list with down marker")
	H.contains(statusText, "4=Face1[down]", "status text Face1 down marker")
	H.contains(statusText, "14=LTrigger[down]", "status text LTrigger down marker")
	H.contains(statusText, "0=Up[down](up)", "status text Up mapped action")
	H.contains(statusText, "4=Face1[down](shoot,advance)", "status text Face1 mapped actions")
	H.contains(statusText, "14=LTrigger[down](bomb)", "status text LTrigger mapped action")
	H.eq(status.resolvedVia, "names", "status resolution source names")
	H.eq(status.resolved.shoot[1].index, 4, "status reports shoot index 4")
	H.eq(status.resolved.shoot[1].name, "Face1", "status reports shoot name Face1")
	H.eq(status.resolved.bomb[1].index, 5, "status reports bomb index 5")
	H.eq(status.resolved.focus[1].index, 6, "status reports focus index 6")
	local statusPauseBack = false
	for _, e in ipairs(status.resolved.pause) do
		if e.index == 29 and e.name == "Back" then statusPauseBack = true end
	end
	H.check(statusPauseBack, "status reports pause index 29 (Back)")
	H.contains(statusText, "resolvedVia: names", "status text resolvedVia")
	H.contains(statusText, "mappedActions: shoot=4(Face1)", "status text mappedActions shoot")
	H.contains(statusText, "bomb=5(Face2)", "status text mappedActions bomb")
	H.contains(statusText, "focus=6(Face3)", "status text mappedActions focus")
	H.contains(statusText, "pause=28(Forward)+29(Back)+30(System)", "status text mappedActions pause")
	H.contains(statusText, "gamepadRumble: on", "status text includes gamepadRumble setting")
	H.contains(statusText, "mappedActions: shoot=4(Face1)+15(RTrigger)",
		"status text lists all shoot bindings (Face1+RTrigger)")
	H.contains(statusText, "x=0.500 y=-0.250 len=0.559", "status text stick x/y/len")
	-- CLI status prints setting + full dump.
	M.messages = {}
	env.command("/fpttouhou gamepad status")
	H.check(H.findMessage(env, "gamepad: on") ~= nil, "gamepad status prints setting")
	H.check(H.findMessage(env, "C_GamePad=present") ~= nil, "gamepad status prints C_GamePad present")
	H.check(H.findMessage(env, "name=Test Pad") ~= nil, "gamepad status prints mapped state name")
	H.check(H.findMessage(env, "leftStick: x=0.500") ~= nil, "gamepad status prints stick")
	H.check(H.findMessage(env, "mappedActions: shoot=4(Face1)") ~= nil, "gamepad status prints mapped actions")
	H.check(H.findMessage(env, "gamepadRumble: on") ~= nil, "gamepad status prints gamepadRumble setting")
	Settings.SetGamepadRumble(false)
	M.messages = {}
	env.command("/fpttouhou gamepad status")
	H.check(H.findMessage(env, "gamepadRumble: off") ~= nil, "gamepad status prints gamepadRumble off")
	Settings.SetGamepadRumble(true)
end

-- ------------------------------------------------------------ play integration + focus parity
do
	resetGamepad()
	ensureShown()
	Play.Restart()
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	local frame = Play._GetFrame()

	-- Stick right movement equals keyboard right.
	local st = freshState()
	M.GamepadSetStick(st, 0.8, 0, 1)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	local x0 = sim.player.x
	stepTicks(10)
	H.near(sim.player.x - x0, 40, 1e-3, "stick right moves at normal speed (Reimu 4/tick)")
	H.eq(sim.input.right, true, "simulation input right from gamepad")
	H.eq(sim.input.shoot, false, "no shoot without Face1")

	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	env.keyDown(frame, "RIGHT")
	x0 = sim.player.x
	stepTicks(10)
	local dxKeyboard = sim.player.x - x0
	env.keyUp(frame, "RIGHT")
	H.near(40, dxKeyboard, 1e-3, "keyboard right baseline")

	-- Focus (Face3) modifies movement exactly like keyboard Shift focus.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	M.GamepadSetStick(st, 0.8, 0, 1)
	setButton(st, "Face3", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	x0 = sim.player.x
	stepTicks(10)
	local dxPadFocus = sim.player.x - x0
	H.eq(sim.input.focus, true, "focus bit active from Face3")
	H.near(dxPadFocus, 20, 1e-3, "gamepad focus slows movement to half speed")

	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	env.keyDown(frame, "RIGHT")
	env.keyDown(frame, "LSHIFT")
	x0 = sim.player.x
	stepTicks(10)
	local dxKeyFocus = sim.player.x - x0
	env.keyUp(frame, "LSHIFT")
	env.keyUp(frame, "RIGHT")
	H.near(dxPadFocus, dxKeyFocus, 1e-6, "gamepad focus movement equals keyboard focus")

	-- Face1 / RTrigger shoot fires; release stops.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local shotsBefore = combat.shotsFired
	stepTicks(2)
	H.eq(sim.input.shoot, true, "Face1 held shoot bit")
	H.check(combat.shotsFired > shotsBefore, "Face1 fires player shots")
	H.check(Play._GetGamepadState().held.shoot, "held gamepad shoot bit tracked")
	setButton(st, "Face1", false)
	stepTicks(1)
	H.eq(sim.input.shoot, false, "Face1 release clears sim shoot")
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "RTrigger", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	shotsBefore = combat.shotsFired
	stepTicks(2)
	H.eq(sim.input.shoot, true, "RTrigger held shoot bit")
	H.check(combat.shotsFired > shotsBefore, "RTrigger fires player shots")

	-- Face2 / LTrigger bomb (press-edge): one bomb while held.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "Face2", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local bombsBefore = sim.player.bombs
	stepTicks(2)
	H.eq(sim.player.bombs, bombsBefore - 1, "Face2 triggers one bomb")
	H.check(sim.player.invulnerable > 0, "Face2 bomb grants invulnerability")
	stepTicks(6)
	H.eq(sim.player.bombs, bombsBefore - 1, "holding Face2 consumes only one bomb")
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "LTrigger", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	bombsBefore = sim.player.bombs
	stepTicks(2)
	H.eq(sim.player.bombs, bombsBefore - 1, "LTrigger triggers one bomb")
end

-- ------------------------------------------------------------ pause press-edge only
do
	resetGamepad()
	ensureShown()
	Play.Restart()
	local st = freshState()
	setButton(st, "Back", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "paused", "Back press edge pauses")
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "resumed with Back still held")
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "held Back does not immediately re-pause")
	setButton(st, "Back", false)
	env.step(1 / 60)
	setButton(st, "Back", true)
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "paused", "new Back press edge pauses again")
	for _, name in ipairs({ "Forward", "System" }) do
		Play.Restart()
		st = freshState()
		setButton(st, name, true)
		M.gamepad.state = st
		T.Gamepad.ResetState()
		env.step(1 / 60)
		H.eq(Play._GetPhase(), "paused", name .. " press edge pauses")
	end
	-- Unmapped Face4 does not pause.
	Play.Restart()
	st = freshState()
	setButton(st, "Face4", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "Face4 does not pause")
end

-- ------------------------------------------------------------ dialogue advance
do
	resetGamepad()
	ensureShown()
	Play.Restart()
	local sim = Play._GetSim()
	local st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	sim.msgActive = true
	local adv = sim.msgAdvances or 0
	env.step(1 / 60)
	H.eq(sim.msgActive, false, "Face1 advances dialogue")
	H.eq(sim.msgAdvances, adv + 1, "Face1 dialogue advance counted")

	-- Back also advances dialogue (not pause while a message is active).
	st = freshState()
	setButton(st, "Back", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	sim.msgActive = true
	adv = sim.msgAdvances or 0
	env.step(1 / 60)
	H.eq(sim.msgActive, false, "Back advances dialogue")
	H.eq(sim.msgAdvances, adv + 1, "Back dialogue advance counted")
	H.eq(Play._GetPhase(), "playing", "Back dialogue advance does not pause")

	-- Live dialogue advance from gamepad is recorded in the replay advances.
	if T.Replay and T.Replay.Clear then T.Replay.Clear(db) end
	Play.Restart()
	sim = Play._GetSim()
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	local advTick = sim.tick
	sim.msgActive = true
	env.step(1 / 60)
	H.eq(sim.msgActive, false, "live gamepad dialogue advanced")
	Play.Close()
	local recAdv = T.Replay.GetLatest(db)
	H.check(recAdv ~= nil, "live run with gamepad advance committed replay")
	local sawAdv = false
	for _, a in ipairs(recAdv.advances or {}) do
		if a == advTick then sawAdv = true end
	end
	H.check(sawAdv, "gamepad dialogue advance tick recorded in replay")
end

-- ------------------------------------------------------------ input gating
do
	resetGamepad()
	ensureShown()
	Play.Restart()
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	local st = freshState()
	setButton(st, "Face1", true)
	M.GamepadSetStick(st, 0.8, 0, 1)
	M.gamepad.state = st
	T.Gamepad.ResetState()

	-- Setting disabled ignores gamepad input.
	Settings.SetGamepad(false)
	stepTicks(1)
	H.eq(sim.input.shoot, false, "disabled setting: no gamepad shoot")
	H.eq(sim.input.right, false, "disabled setting: no gamepad movement")
	H.eq(Play._GetGamepadState().allowed, false, "disabled setting: allowed false")
	H.check(not Play._GetGamepadState().held.shoot, "disabled setting: held bits cleared")
	Settings.SetGamepad(true)
	stepTicks(1)
	H.eq(sim.input.shoot, true, "re-enabled setting accepts gamepad shoot")
	H.eq(sim.input.right, true, "re-enabled setting accepts gamepad movement")

	-- Hidden play window ignores gamepad input.
	Play.Close(false)
	H.eq(Play._GetPhase(), "hidden", "window hidden")
	H.eq(Play._GetGamepadState().allowed, false, "hidden window: allowed false")
	env.step(1 / 60)
	H.check(not Play._GetGamepadState().held.shoot, "hidden window: held bits cleared")

	-- Open submenu blocks gamepad input even while phase is still playing.
	ensureShown()
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "Face1", true)
	M.GamepadSetStick(st, 0.8, 0, 1)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.eq(sim.input.shoot, true, "gamepad active before submenu opens")
	local panel = Play._GetSubmenuPanels().settings
	panel:Show()
	H.check(Play._GetGamepadState().allowed == false, "submenu open: allowed false")
	env.step(1 / 60)
	H.eq(sim.input.shoot, false, "submenu open: no gamepad shoot")
	H.eq(sim.input.right, false, "submenu open: no gamepad movement")
	H.check(not Play._GetGamepadState().held.shoot, "submenu open: held bits cleared")
	panel:Hide()
	stepTicks(1)
	H.eq(sim.input.shoot, true, "gamepad resumes after submenu closes")
	Play.Pause("paused")
end

-- ------------------------------------------------------------ safety on disconnect/state loss
do
	resetGamepad()
	ensureShown()
	Play.Restart()
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	local st = freshState()
	setButton(st, "Face1", true)
	M.GamepadSetStick(st, 0.8, 0, 1)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.eq(sim.input.shoot, true, "held shoot before disconnect")
	H.eq(sim.input.right, true, "held right before disconnect")
	H.check(Play._GetGamepadState().held.shoot, "held bits before disconnect")
	M.SendEvent("GAME_PAD_DISCONNECTED")
	H.eq(Play._GetPhase(), "paused", "disconnect while playing pauses")
	H.check(not Play._GetGamepadState().held.shoot, "disconnect clears held shoot")
	H.check(not Play._GetGamepadState().held.right, "disconnect clears held movement")
	H.check(not Play._GetGamepadState().held.any, "disconnect clears held any")
	M.gamepad.state = nil
	Play.Resume()
	stepTicks(1)
	H.eq(sim.input.shoot, false, "no stuck shoot after disconnect resume")
	H.eq(sim.input.right, false, "no stuck movement after disconnect resume")

	-- GAME_PAD_ACTIVE_CHANGED(false) clears bits and pauses.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.check(Play._GetGamepadState().held.shoot, "held shoot before active-changed false")
	M.SendEvent("GAME_PAD_ACTIVE_CHANGED", false)
	H.eq(Play._GetPhase(), "paused", "ACTIVE_CHANGED(false) pauses while playing")
	H.check(not Play._GetGamepadState().held.shoot, "ACTIVE_CHANGED(false) clears held bits")

	-- ACTIVE_CHANGED(true) clears bits but does not pause.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	M.gamepad.state = st
	T.Gamepad.ResetState()
	M.SendEvent("GAME_PAD_ACTIVE_CHANGED", true)
	H.eq(Play._GetPhase(), "playing", "ACTIVE_CHANGED(true) does not pause")

	-- Mapped state disappearing while input was in use pauses safely.
	Play.Restart()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.eq(sim.input.shoot, true, "held shoot before state disappears")
	M.gamepad.state = nil
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "paused", "state disappearing during use pauses")
	H.check(not Play._GetGamepadState().held.shoot, "state disappearing clears held bits")

	-- Pause / Close / StopCapture clear held gamepad bits.
	M.gamepad.state = freshState()
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "resumed for pause/close tests")
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.check(Play._GetGamepadState().held.shoot, "held shoot before pause")
	Play.Pause("paused")
	H.check(not Play._GetGamepadState().held.shoot, "Pause clears held gamepad bits")
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "resumed after pause clear test")
	M.gamepad.state = freshState()
	st = freshState()
	setButton(st, "Face1", true)
	M.gamepad.state = st
	T.Gamepad.ResetState()
	stepTicks(1)
	H.check(Play._GetGamepadState().held.shoot, "held shoot before StopCapture")
	Play.StopCapture()
	H.check(not Play._GetGamepadState().held.shoot, "StopCapture clears held gamepad bits")
	Play.Close()
	H.eq(Play._GetPhase(), "hidden", "closed window")
	H.check(not Play._GetGamepadState().held.shoot, "Close clears held gamepad bits")
end

-- ------------------------------------------------------------ replay record + playback parity
do
	resetGamepad()
	if T.Replay and T.Replay.Clear then T.Replay.Clear(db) end
	ensureShown()
	Play.Restart()
	H.eq(Play._GetPhase(), "playing", "live run for gamepad replay")
	H.eq(Play._GetReplayState().mode, "record", "live gamepad run records replay")
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	local function snap(s, c)
		return {
			tick = s.tick, timelineTime = s.timelineTime,
			x = s.player.x, y = s.player.y,
			lives = s.player.lives, bombs = s.player.bombs,
			power = s.power, score = s.score, rng = s.rngSeed,
			graze = s.graze or 0, shots = c.shotsFired or 0,
		}
	end
	local function checkSnap(actual, expected, label)
		H.eq(actual.tick, expected.tick, label .. " tick")
		H.eq(actual.timelineTime, expected.timelineTime, label .. " timelineTime")
		H.near(actual.x, expected.x, 1e-9, label .. " x")
		H.near(actual.y, expected.y, 1e-9, label .. " y")
		H.eq(actual.lives, expected.lives, label .. " lives")
		H.eq(actual.bombs, expected.bombs, label .. " bombs")
		H.eq(actual.power, expected.power, label .. " power")
		H.eq(actual.score, expected.score, label .. " score")
		H.eq(actual.rng, expected.rng, label .. " rng")
		H.eq(actual.graze, expected.graze, label .. " graze")
		H.eq(actual.shots, expected.shots, label .. " shots")
	end
	local liveStart = snap(sim, combat)
	local liveSnaps = {}
	local function liveStep(n)
		for _ = 1, n do
			local s = Play._GetSim()
			local target = s.tick + 1
			env.runUntil(function() return Play._GetSim().tick >= target end, 1)
			liveSnaps[#liveSnaps + 1] = snap(Play._GetSim(), Play._GetCombat())
		end
	end
	local st = freshState()
	M.gamepad.state = st
	T.Gamepad.ResetState()
	M.GamepadSetStick(st, 0.8, 0, 1)
	setButton(st, "Face1", true)
	liveStep(8)
	M.GamepadSetStick(st, 0.6, 0.6, 1)
	setButton(st, "Face3", true)
	liveStep(6)
	M.GamepadSetStick(st, -0.8, 0, 1)
	setButton(st, "Face3", false)
	setButton(st, "Face1", false)
	setButton(st, "Face2", true)
	liveStep(2)
	setButton(st, "Face2", false)
	M.GamepadSetStick(st, 0, 0, 1)
	liveStep(4)
	local liveTicks = #liveSnaps
	H.check(liveTicks >= 20, "recorded enough gamepad-input ticks")
	local finalLive = liveSnaps[#liveSnaps]
	Play.Close()
	H.eq(Play._GetPhase(), "hidden", "live gamepad run closed")
	local rec = T.Replay.GetLatest(db)
	H.check(rec ~= nil, "gamepad run committed a replay")
	H.eq(rec.ticks, liveTicks, "gamepad replay ticks match live steps")
	local sawShoot, sawBomb, sawDir = false, false, false
	for _, run in ipairs(rec.runs) do
		if run.m >= 32 then sawShoot = true end
		if run.m >= 64 then sawBomb = true end
		if run.m % 32 >= 1 then sawDir = true end
	end
	H.check(sawShoot, "replay runs capture gamepad shoot bit")
	H.check(sawBomb, "replay runs capture gamepad bomb bit")
	H.check(sawDir, "replay runs capture gamepad direction bits")
	H.assertSerializable(db, "DB after gamepad replay commit")

	-- Playback ignores live gamepad state and reproduces the recorded outcome.
	H.check(Play.StartReplay(rec), "gamepad replay starts")
	H.eq(Play._GetPhase(), "playing", "gamepad replay playing")
	local psim, pcombat = Play._GetSim(), Play._GetCombat()
	H.eq(Play._GetGamepadState().allowed, false, "gamepad blocked during replay playback")
	local liveState = freshState()
	setButton(liveState, "Face1", true)
	setButton(liveState, "Back", true)
	M.GamepadSetStick(liveState, -0.9, 0, 1)
	M.gamepad.state = liveState
	T.Gamepad.ResetState()
	checkSnap(snap(psim, pcombat), liveStart, "gamepad replay tick 0")
	for i = 1, liveTicks - 1 do
		env.step(1 / 60)
		H.eq(Play._GetPhase(), "playing", "gamepad replay still playing at tick " .. i)
		H.check(not Play._GetGamepadState().held.shoot, "live gamepad bits not held in replay tick " .. i)
		checkSnap(snap(psim, pcombat), liveSnaps[i], "gamepad replay parity tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "menu", "gamepad replay finished")
	H.eq(Play._GetReplayResult().reason, "End of replay", "gamepad replay end reason")
	H.eq(Play._GetReplayResult().bombs, finalLive.bombs, "gamepad replay final bombs")
	H.eq(Play._GetReplayResult().shotsFired, finalLive.shots, "gamepad replay final shots")

	-- Gamepad dialogue advance is ignored during replay playback.
	H.check(Play.StartReplay(rec), "gamepad replay restarts for dialogue test")
	psim = Play._GetSim()
	psim.msgActive = true
	local adv0 = psim.msgAdvances or 0
	local liveState2 = freshState()
	setButton(liveState2, "Face1", true)
	M.gamepad.state = liveState2
	T.Gamepad.ResetState()
	env.step(1 / 60)
	H.eq(psim.msgActive, true, "gamepad does not advance dialogue during replay playback")
	H.eq(psim.msgAdvances or 0, adv0, "gamepad dialogue advance not counted during replay")
	psim.msgActive = false
	Play.StopReplay()
	H.eq(Play._GetPhase(), "menu", "replay stopped")
end

-- ------------------------------------------------------------ settings panel/commands/sanitize
do
	resetGamepad()
	ensureShown()
	Play.OpenSettings()
	local sb = Play._GetSettingsButtons()
	H.check(sb.gamepad ~= nil, "Settings panel has Gamepad toggle")
	H.eq(sb.gamepad.label:GetText(), "Gamepad: On", "Gamepad toggle label on")
	sb.gamepad:Click()
	H.eq(Settings.GetGamepad(), false, "panel toggle turns gamepad off")
	H.eq(db.play.gamepad, false, "panel toggle persists plain false")
	H.eq(sb.gamepad.label:GetText(), "Gamepad: Off", "Gamepad toggle label off")
	sb.gamepad:Click()
	H.eq(Settings.GetGamepad(), true, "panel toggle turns gamepad back on")
	H.eq(sb.gamepad.label:GetText(), "Gamepad: On", "Gamepad toggle label on again")
	sb.back:Click()
	H.check(not Play.IsSettingsOpen(), "settings panel closed")

	M.messages = {}
	env.command("/fpttouhou gamepad off")
	H.check(H.findMessage(env, "gamepad: off") ~= nil, "gamepad off command")
	H.eq(Settings.GetGamepad(), false, "command disables gamepad")
	env.command("/fpttouhou gamepad status")
	H.check(H.findMessage(env, "gamepad: off") ~= nil, "gamepad status prints off")
	env.command("/fpttouhou gamepad on")
	H.check(H.findMessage(env, "gamepad: on") ~= nil, "gamepad on command")
	H.eq(Settings.GetGamepad(), true, "command enables gamepad")
	env.command("/fpttouhou gamepad toggle")
	H.eq(Settings.GetGamepad(), false, "gamepad toggle command off")
	env.command("/fpttouhou gamepad toggle")
	H.eq(Settings.GetGamepad(), true, "gamepad toggle command on")

	M.messages = {}
	env.command("/fpttouhou gamepad deadzone 0.05")
	H.eq(Settings.GetGamepadDeadzone(), 0.10, "deadzone low clamps to 0.10")
	H.eq(db.play.gamepadDeadzone, 0.10, "clamped low deadzone persisted plain")
	H.check(H.findMessage(env, "gamepad deadzone: 0.10") ~= nil, "deadzone command reports clamp")
	env.command("/fpttouhou gamepad deadzone 0.95")
	H.eq(Settings.GetGamepadDeadzone(), 0.80, "deadzone high clamps to 0.80")
	H.eq(db.play.gamepadDeadzone, 0.80, "clamped high deadzone persisted plain")
	env.command("/fpttouhou gamepad deadzone 0.5")
	H.eq(Settings.GetGamepadDeadzone(), 0.5, "deadzone sets 0.5")
	H.eq(db.play.gamepadDeadzone, 0.5, "deadzone 0.5 persisted")
	env.command("/fpttouhou gamepad deadzone bogus")
	H.check(H.findMessage(env, "usage: /fpttouhou gamepad deadzone") ~= nil, "deadzone usage on bad input")
	H.eq(Settings.GetGamepadDeadzone(), 0.5, "bad deadzone input leaves setting unchanged")
	env.command("/fpttouhou gamepad bogus")
	H.check(H.findMessage(env, "usage: /fpttouhou gamepad") ~= nil, "gamepad command usage")
	env.command("/fpttouhou help")
	H.check(H.findMessage(env, "/fpttouhou gamepad") ~= nil, "help mentions gamepad")
	H.check(H.findMessage(env, "gamepad deadzone") ~= nil, "help mentions gamepad deadzone")
	H.check(H.findMessage(env, "gamepad enable") ~= nil, "help mentions gamepad enable")

	-- GamePadEnable cvar is only set by explicit /fpttouhou gamepad enable.
	H.eq(M.cvarSetCalls.GamePadEnable, nil, "no automatic GamePadEnable cvar set")
	M.messages = {}
	env.command("/fpttouhou gamepad enable")
	H.eq(M.cvarSetCalls.GamePadEnable, 1, "enable command sets GamePadEnable once")
	H.eq(M.cvars.GamePadEnable, "1", "GamePadEnable cvar value 1")
	H.check(H.findMessage(env, "GamePadEnable") ~= nil, "enable message names cvar")
	H.check(H.findMessage(env, "reload") ~= nil, "enable message mentions UI reload")
	-- C_CVar.SetCVar path is preferred when available.
	M.cvarSetCalls.GamePadEnable = nil
	local cvarCall = nil
	C_CVar = {
		SetCVar = function(name, value)
			cvarCall = { name = name, value = value }
			return true
		end,
	}
	env.command("/fpttouhou gamepad enable")
	H.check(cvarCall ~= nil and cvarCall.name == "GamePadEnable" and cvarCall.value == "1",
		"enable command uses C_CVar.SetCVar when present")
	H.eq(M.cvarSetCalls.GamePadEnable, nil, "global SetCVar not used when C_CVar succeeds")
	C_CVar = nil
end

-- ------------------------------------------------------------ persistence/sanitize/clamp
do
	local envA = H.boot({ dataPack = true, seed = { play = { gamepad = false, gamepadDeadzone = 0.01 } } })
	H.eq(envA.T.Settings.GetGamepad(), false, "reload restores gamepad off")
	H.eq(envA.T.Settings.GetGamepadDeadzone(), 0.10, "reload clamps low deadzone")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.gamepadDeadzone, 0.10, "sanitized plain low deadzone")
	local envB = H.boot({ dataPack = true, seed = { play = { gamepad = "yes", gamepadDeadzone = "bad" } } })
	H.eq(envB.T.Settings.GetGamepad(), true, "corrupt gamepad boolean resets to default true")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.gamepad, true, "sanitized gamepad plain true")
	H.eq(envB.T.Settings.GetGamepadDeadzone(), 0.35, "corrupt deadzone resets to default 0.35")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.gamepadDeadzone, 0.35, "sanitized plain default deadzone")
	local envC = H.boot({ dataPack = true, seed = { play = { gamepadDeadzone = 2 } } })
	H.eq(envC.T.Settings.GetGamepadDeadzone(), 0.80, "reload clamps high deadzone")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.gamepadDeadzone, 0.80, "sanitized plain high deadzone")
	local envD = H.boot({ dataPack = true, seed = { play = { gamepad = false, gamepadDeadzone = 0.25 } } })
	H.eq(envD.T.Settings.GetGamepad(), false, "reload instance gamepad false")
	H.eq(envD.T.Settings.GetGamepadDeadzone(), 0.25, "reload instance deadzone 0.25")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "final DB plain")
end

H.finish("gamepad")
