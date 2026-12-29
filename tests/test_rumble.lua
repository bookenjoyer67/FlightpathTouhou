-- 1.4.0 small shoot rumble: Low-channel pulse while effective shoot input is
-- held (keyboard Z, mouse LMB, gamepad Face1/RTrigger), ~0.6 s re-arm, no
-- per-tick spam, stop on release/pause/close/hide/disconnect/disabled/nil or
-- disabled C_GamePad, intensity clamping, persisted settings + commands.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: rumble (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.6.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local CG = C_GamePad
local origSetVibration = CG.SetVibration
local origStopVibration = CG.StopVibration

local function resetCounters()
	M.gamepad.vibrations = {}
	M.gamepad.stopVibrations = 0
	local r = T.Gamepad.rumble
	r.active, r.issued, r.timer, r.emits, r.stops = false, false, 0, 0, 0
end

local function resetGamepadApi()
	M.gamepad.enabled = true
	M.gamepad.state = nil
	T.Gamepad.ResetState()
	resetCounters()
end

local function freshRun()
	Play.Close()
	H.check(Play.Open(), "open play window")
	Play.Restart()
	H.eq(Play._GetPhase(), "playing", "run playing")
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	return sim, combat
end

local function configIndex(name)
	local want = tostring(name):lower()
	for i = 1, #M.gamepad.buttonNames do
		if tostring(M.gamepad.buttonNames[i]):lower() == want then return i - 1 end
	end
	error("no config button " .. tostring(name))
end

local function pressPad(name, down)
	local st = M.gamepad.state
	if not st then
		st = M.NewGamepadState()
		M.gamepad.state = st
	end
	M.GamepadSetButton(st, configIndex(name), down)
end

-- ------------------------------------------------------------ defaults/settings
H.eq(Settings.GetGamepadRumble(), true, "gamepad rumble default true")
H.eq(db.play.gamepadRumble, true, "gamepad rumble persisted plain true")
H.near(Settings.GetGamepadRumbleIntensity(), 0.2, 1e-9, "rumble intensity default 0.2")
H.near(db.play.gamepadRumbleIntensity, 0.2, 1e-9, "rumble intensity persisted 0.2")
local summary = table.concat(Settings.SummaryLines(), "\n")
H.contains(summary, "gamepadRumble: on", "settings summary includes rumble")
H.contains(summary, "gamepadRumbleIntensity: 0.2", "settings summary includes rumble intensity")
H.near(T.Gamepad.RUMBLE_INTERVAL, 0.6, 1e-9, "re-arm interval 0.6 s")
H.eq(T.Gamepad.RUMBLE_CHANNEL, "Low", "uses Low channel only")
H.contains(table.concat(T.Gamepad.FormatStatus(0.35), "\n"), "C_GamePad=present", "status unchanged")

-- Intensity clamp + sanitization.
H.near(Settings.SetGamepadRumbleIntensity(0.01), 0.05, 1e-9, "low intensity clamps 0.05")
H.near(Settings.SetGamepadRumbleIntensity(9), 1.0, 1e-9, "high intensity clamps 1.0")
H.eq(Settings.SetGamepadRumbleIntensity("bad"), nil, "bad intensity rejected")
H.near(Settings.SetGamepadRumbleIntensity(0.2), 0.2, 1e-9, "intensity restored 0.2")
db.play.gamepadRumble = "yes"
db.play.gamepadRumbleIntensity = "oops"
Settings.Ensure()
H.eq(db.play.gamepadRumble, true, "non-boolean rumble setting reset true")
H.near(db.play.gamepadRumbleIntensity, 0.2, 1e-9, "bad intensity reset default")
db.play.gamepadRumbleIntensity = 42
Settings.Ensure()
H.near(db.play.gamepadRumbleIntensity, 1.0, 1e-9, "high persisted intensity clamped")
db.play.gamepadRumbleIntensity = -3
Settings.Ensure()
H.near(db.play.gamepadRumbleIntensity, 0.05, 1e-9, "low persisted intensity clamped")
Settings.SetGamepadRumbleIntensity(0.2)

-- ------------------------------------------------------------ keyboard shoot rumbles
do
	resetGamepadApi()
	local sim = freshRun()
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(sim.input.shoot, true, "keyboard Z sets shoot")
	H.eq(#M.gamepad.vibrations, 1, "keyboard shoot issues one rumble pulse")
	H.eq(M.gamepad.vibrations[1].type, "Low", "pulse uses Low channel")
	H.near(M.gamepad.vibrations[1].intensity, 0.2, 1e-9, "pulse intensity 0.2")
	H.eq(Play._GetRumbleState().issued, true, "rumble issued state tracked")
	-- No per-tick spam: 20 more frames still one pulse.
	for _ = 1, 20 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, 1, "no per-tick rumble spam")
	-- Re-arm around 0.6 s (~36 frames at 60 Hz).
	for _ = 1, 16 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, 2, "re-arms once at ~0.6 s")
	H.eq(M.gamepad.vibrations[2].type, "Low", "re-arm stays Low channel")
	H.near(M.gamepad.vibrations[2].intensity, 0.2, 1e-9, "re-arm intensity 0.2")
	for _ = 1, 10 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, 2, "still two pulses before next interval")
	-- Release stops immediately and does not spam stops.
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(M.gamepad.stopVibrations, 1, "release calls StopVibration once")
	H.eq(Play._GetRumbleState().issued, false, "release clears issued state")
	for _ = 1, 10 do env.step(1 / 60) end
	H.eq(M.gamepad.stopVibrations, 1, "no stop spam while not shooting")
	H.eq(#M.gamepad.vibrations, 2, "no pulses after release")
end

-- ------------------------------------------------------------ mouse LMB shoot rumbles
do
	resetGamepadApi()
	local sim = freshRun()
	local zone = Play._GetMouseZone()
	local r = M.GetScreenRect(zone)
	local cx, cy = (r.left + r.right) / 2, (r.bottom + r.top) / 2
	H.eq(M.MouseDown(cx, cy, "LeftButton"), zone, "LMB down over playfield")
	env.step(1 / 60)
	H.eq(sim.input.shoot, true, "LMB sets shoot")
	H.eq(#M.gamepad.vibrations, 1, "LMB shoot rumbles")
	M.MouseUp(cx, cy, "LeftButton")
	env.step(1 / 60)
	H.eq(M.gamepad.stopVibrations, 1, "LMB release stops rumble")
end

-- ------------------------------------------------------------ gamepad Face1 / RTrigger rumbles
do
	for _, name in ipairs({ "Face1", "RTrigger" }) do
		resetGamepadApi()
		local sim = freshRun()
		pressPad(name, true)
		env.step(1 / 60)
		H.eq(sim.input.shoot, true, name .. " sets shoot")
		H.eq(#M.gamepad.vibrations, 1, name .. " shoot rumbles")
		H.eq(M.gamepad.vibrations[1].type, "Low", name .. " Low channel")
		pressPad(name, false)
		env.step(1 / 60)
		H.eq(M.gamepad.stopVibrations, 1, name .. " release stops rumble")
	end
end

-- ------------------------------------------------------------ custom intensity
do
	resetGamepadApi()
	Settings.SetGamepadRumbleIntensity(0.55)
	freshRun()
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "custom intensity pulse")
	H.near(M.gamepad.vibrations[1].intensity, 0.55, 1e-9, "custom intensity applied")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	Settings.SetGamepadRumbleIntensity(0.2)
end

-- ------------------------------------------------------------ pause / close / hide stop
do
	resetGamepadApi()
	freshRun()
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "pulse before pause")
	Play.Pause("paused")
	H.eq(M.gamepad.stopVibrations, 1, "pause stops rumble immediately")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "no rumble while paused")

	resetGamepadApi()
	freshRun()
	frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "pulse before close")
	Play.Close()
	H.eq(M.gamepad.stopVibrations, 1, "close stops rumble")
	env.keyUp(frame, "Z")

	resetGamepadApi()
	freshRun()
	frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "pulse before hide")
	frame:Hide()
	H.eq(M.gamepad.stopVibrations, 1, "window hide stops rumble")
	env.keyUp(frame, "Z")
end

-- ------------------------------------------------------------ disconnect / active change
do
	resetGamepadApi()
	freshRun()
	pressPad("Face1", true)
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "gamepad pulse before disconnect")
	M.SendEvent("GAME_PAD_DISCONNECTED")
	H.eq(M.gamepad.stopVibrations, 1, "disconnect stops rumble")
	H.eq(Play._GetPhase(), "paused", "disconnect pauses play")
	H.eq(Play._GetRumbleState().issued, false, "disconnect clears issued state")

	resetGamepadApi()
	freshRun()
	pressPad("Face1", true)
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "gamepad pulse before active change")
	M.SendEvent("GAME_PAD_ACTIVE_CHANGED", 0)
	H.eq(M.gamepad.stopVibrations, 1, "active change to 0 stops rumble")
	H.eq(Play._GetPhase(), "paused", "active change pauses play")
end

-- ------------------------------------------------------------ disabled / toggled off / absent / IsEnabled false
do
	resetGamepadApi()
	freshRun()
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(#M.gamepad.vibrations, 1, "pulse before disable")
	Settings.SetGamepadRumble(false)
	H.eq(M.gamepad.stopVibrations, 1, "disabling rumble stops active pulse")
	for _ = 1, 60 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, 1, "disabled rumble never emits")
	H.eq(M.gamepad.stopVibrations, 1, "disabled rumble never re-stops")
	Settings.SetGamepadRumble(true)
	for _ = 1, 3 do env.step(1 / 60) end
	H.check(#M.gamepad.vibrations >= 2, "re-enabled rumble emits while still shooting")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(Play._GetRumbleState().issued, false, "re-enabled release stops")

	-- Enabled=false client: never calls SetVibration/StopVibration.
	resetGamepadApi()
	freshRun()
	frame = Play._GetFrame()
	M.gamepad.enabled = false
	local vibBefore = #M.gamepad.vibrations
	local stopBefore = M.gamepad.stopVibrations
	env.keyDown(frame, "Z")
	for _ = 1, 10 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, vibBefore, "IsEnabled false: no SetVibration")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(M.gamepad.stopVibrations, stopBefore, "IsEnabled false: no StopVibration")
	M.gamepad.enabled = true

	-- Absent C_GamePad: never calls SetVibration/StopVibration, no error.
	resetGamepadApi()
	freshRun()
	frame = Play._GetFrame()
	local savedCG = C_GamePad
	C_GamePad = nil
	vibBefore = #M.gamepad.vibrations
	stopBefore = M.gamepad.stopVibrations
	env.keyDown(frame, "Z")
	for _ = 1, 10 do env.step(1 / 60) end
	H.eq(#M.gamepad.vibrations, vibBefore, "absent C_GamePad: no SetVibration")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(M.gamepad.stopVibrations, stopBefore, "absent C_GamePad: no StopVibration")
	C_GamePad = savedCG

	-- API errors are pcall-guarded.
	resetGamepadApi()
	freshRun()
	frame = Play._GetFrame()
	CG.SetVibration = function() error("boom vibrate") end
	CG.StopVibration = function() error("boom stop") end
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "SetVibration error pcall-guarded")
	env.keyUp(frame, "Z")
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "StopVibration error pcall-guarded")
	CG.SetVibration = origSetVibration
	CG.StopVibration = origStopVibration
end

-- ------------------------------------------------------------ commands + panel row
do
	resetGamepadApi()
	Play.Close()
	H.check(Play.Open(), "open menu for commands")
	M.messages = {}
	env.command("/fpttouhou gamepad status")
	H.check(H.findMessage(env, "rumble: on") ~= nil, "gamepad status prints rumble on")
	H.check(H.findMessage(env, "Low") ~= nil, "gamepad status prints Low channel")
	M.messages = {}
	env.command("/fpttouhou gamepad rumble off")
	H.check(H.findMessage(env, "gamepad rumble: off") ~= nil, "rumble off command")
	H.eq(Settings.GetGamepadRumble(), false, "rumble off persisted")
	env.command("/fpttouhou gamepad rumble toggle")
	H.eq(Settings.GetGamepadRumble(), true, "rumble toggle persisted on")
	env.command("/fpttouhou gamepad rumble intensity 0.4")
	H.near(Settings.GetGamepadRumbleIntensity(), 0.4, 1e-9, "rumble intensity command")
	M.messages = {}
	env.command("/fpttouhou gamepad rumble")
	H.check(H.findMessage(env, "intensity: 0.40") ~= nil, "rumble status prints intensity")
	-- Settings panel now has a Rumble row bound to play.gamepadRumble.
	H.check(Play.OpenSettings(), "open settings panel")
	local sb = Play._GetSettingsButtons()
	H.check(sb.gamepad ~= nil, "gamepad row exists")
	H.check(sb.gamepadRumble ~= nil, "rumble panel row exists")
	H.eq(sb.gamepadRumble.label:GetText(), "Rumble: On", "rumble toggle label on")
	Settings.SetGamepadRumble(true)
	resetCounters()
	T.Gamepad.ResetState()
	H.check(T.Gamepad.EmitRumble(0.2), "direct rumble pulse issued before panel toggle")
	H.eq(T.Gamepad.rumble.issued, true, "rumble pulse active before panel toggle")
	sb.gamepadRumble:Click()
	H.eq(Settings.GetGamepadRumble(), false, "panel toggle turns rumble off")
	H.eq(db.play.gamepadRumble, false, "panel toggle persists plain false")
	H.eq(sb.gamepadRumble.label:GetText(), "Rumble: Off", "rumble toggle label off immediately")
	H.eq(T.Gamepad.rumble.issued, false, "panel toggle off stops active rumble pulse")
	H.eq(M.gamepad.stopVibrations, 1, "panel toggle off calls StopVibration once")
	sb.gamepadRumble:Click()
	H.eq(Settings.GetGamepadRumble(), true, "panel toggle turns rumble back on")
	H.eq(db.play.gamepadRumble, true, "panel toggle persists plain true")
	H.eq(sb.gamepadRumble.label:GetText(), "Rumble: On", "rumble toggle label on again")
	-- Command and panel stay in sync from the same persisted flag.
	env.command("/fpttouhou gamepad rumble off")
	H.eq(Settings.GetGamepadRumble(), false, "command turns rumble off while panel open")
	H.eq(sb.gamepadRumble.label:GetText(), "Rumble: Off", "panel label follows command off")
	env.command("/fpttouhou gamepad rumble on")
	H.eq(Settings.GetGamepadRumble(), true, "command turns rumble on")
	H.eq(sb.gamepadRumble.label:GetText(), "Rumble: On", "panel label follows command on")
	Play.CloseSettings()
	-- Persistence across reload: plain false stays false.
	local envRumbleOff = H.boot({ dataPack = true, seed = { play = { gamepadRumble = false } } })
	H.eq(envRumbleOff.T.Settings.GetGamepadRumble(), false, "reload restores rumble off")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.gamepadRumble, false, "reload keeps plain rumble false")
	local envRumbleDefault = H.boot({ dataPack = true, seed = { play = { gamepadRumble = "bad" } } })
	H.eq(envRumbleDefault.T.Settings.GetGamepadRumble(), true, "corrupt rumble resets to default on")
end

print("ALL OK: rumble")
