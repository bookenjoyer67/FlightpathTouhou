-- 1.6.0 visual frame-lock mode (play.frameLock default off): when locked,
-- gameplay renders once per fixed 60 Hz simulation tick (0-tick client frames
-- skip Play.Render/footer refresh, multi-tick catch-up frames render once
-- with the final tick state); unlocked renders every WoW client frame.
-- Simulation stepping, inputs, replay playback, menus/pause/panels,
-- dialogue-wait rendering, FPS counter/perf renderFps and zero steady-state
-- churn are verified at 144/60/30 Hz client frame rates.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
if jit then jit.off() end

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: framelock (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.6.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")

-- ---------------------------------------------------------- setting defaults
H.eq(Settings.GetFrameLock(), false, "frameLock defaults off (unlocked)")
H.eq(db.play.frameLock, false, "frameLock persisted plain false by default")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "frameLock: off", "settings summary includes frameLock off")
H.eq(Settings.SetFrameLock(true), true, "SetFrameLock true")
H.eq(Settings.GetFrameLock(), true, "GetFrameLock true")
H.eq(db.play.frameLock, true, "frameLock persisted true")
H.check(T.SaveWarn and T.SaveWarn.IsDirty(), "changing frameLock marks SavedVariables dirty")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "frameLock: on", "settings summary includes frameLock on")
H.eq(Settings.ToggleFrameLock(), false, "ToggleFrameLock off")
H.eq(Settings.GetFrameLock(), false, "frameLock off after toggle")

-- -------------------------------------------------------- settings panel row
H.check(Play.OpenSettings(), "open settings panel on menu")
local sb = Play._GetSettingsButtons()
H.check(sb.frameLock ~= nil, "settings panel has Frame lock 60 Hz row")
H.eq(sb.frameLock.label:GetText(), "Frame lock 60 Hz: Off", "Frame lock label default Off")
sb.frameLock:Click()
H.eq(Settings.GetFrameLock(), true, "panel click enables frameLock")
H.eq(db.play.frameLock, true, "panel toggle persists true")
H.eq(sb.frameLock.label:GetText(), "Frame lock 60 Hz: On", "Frame lock label On after click")
sb.frameLock:Click()
H.eq(Settings.GetFrameLock(), false, "panel click disables frameLock")
H.eq(sb.frameLock.label:GetText(), "Frame lock 60 Hz: Off", "Frame lock label Off after second click")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "Back closes settings")

-- --------------------------------------------------------------- commands
env.command("/fpttouhou framelock status")
H.check(H.findMessage(env, "frame lock: off") ~= nil, "status reports off")
env.command("/fpttouhou framelock on")
H.check(H.findMessage(env, "frame lock: on") ~= nil, "command enables frameLock")
H.eq(Settings.GetFrameLock(), true, "command persisted on")
H.eq(db.play.frameLock, true, "SavedVariables frameLock true")
env.command("/fpttouhou fl toggle")
H.check(H.findMessage(env, "frame lock: off") ~= nil, "fl alias toggles off")
H.eq(Settings.GetFrameLock(), false, "alias toggle persisted off")
env.command("/fpttouhou framelock on")
env.command("/fpttouhou framelock status")
local stMsg = H.findMessage(env, "frame lock: on")
H.check(stMsg ~= nil and stMsg:find("60 Hz", 1, true) ~= nil, "on status mentions 60 Hz tick rate")
env.command("/fpttouhou framelock bogus")
H.check(H.findMessage(env, "usage: /fpttouhou framelock") ~= nil, "bad argument prints usage")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou framelock") ~= nil, "help lists framelock command")
env.command("/fpttouhou framelock off")
H.eq(Settings.GetFrameLock(), false, "command restores default off")

-- ===================================================================== helpers
local function sameValue(a, b, path, depth)
	depth = depth or 0
	if depth > 16 then return true end
	if type(a) ~= type(b) then return false, path .. " type " .. type(a) .. "~=" .. type(b) end
	if type(a) ~= "table" then
		if a ~= b then return false, path .. " " .. tostring(a) .. "~=" .. tostring(b) end
		return true
	end
	for k, v in pairs(a) do
		local ok, err = sameValue(v, b[k], path .. "." .. tostring(k), depth + 1)
		if not ok then return false, err end
	end
	for k in pairs(b) do
		if a[k] == nil then return false, path .. "." .. tostring(k) .. " missing on right" end
	end
	return true
end

local function basicSnapshot(P)
	local sim = P._GetSim()
	local combat = P._GetCombat()
	return {
		tick = sim.tick, timelineTime = sim.timelineTime, timelineIndex = sim.timelineIndex,
		score = sim.score, guiScore = sim.guiScore, rngSeed = sim.rngSeed,
		rngGeneration = sim.rngGeneration, graze = sim.graze or 0,
		itemsCollected = sim.itemsCollected or 0, power = sim.power,
		lives = sim.player.lives, bombs = sim.player.bombs,
		x = sim.player.x, y = sim.player.y, state = sim.player.state,
		stateTimer = sim.player.stateTimer,
		shotsFired = combat.shotsFired or 0,
		enemiesKilled = combat.enemiesKilled or 0,
		activeEnemyBullets = combat.activeEnemyBullets or 0,
		enemyCount = #sim.enemies,
	}
end

local function drawDescriptors(P)
	local out = {}
	for key, pool in pairs(P._GetTexturePools()) do
		for i = 1, pool.shown or 0 do
			local t = pool.items[i]
			if t and t._shown then
				out[#out + 1] = {
					key = key, x = t._px, y = t._py, w = t._w, h = t._h,
					u0 = t._u0, v0 = t._v0, u1 = t._u1, v1 = t._v1,
					r = t._cr, g = t._cg, b = t._cb, a = t._ca,
					rot = t._rot, blend = t._wantBlend,
				}
			end
		end
	end
	table.sort(out, function(a, b)
		if a.key ~= b.key then return a.key < b.key end
		if a.x ~= b.x then return a.x < b.x end
		if a.y ~= b.y then return a.y < b.y end
		if a.w ~= b.w then return a.w < b.w end
		if a.h ~= b.h then return a.h < b.h end
		return (a.u0 or 0) < (b.u0 or 0)
	end)
	return out
end

local function assertDescriptorsEqual(a, b, label)
	H.eq(#b, #a, label .. " descriptor count")
	for i = 1, #a do
		local x, y = a[i], b[i]
		local keys = { "key", "x", "y", "w", "h", "u0", "v0", "u1", "v1", "r", "g", "b", "a", "rot", "blend" }
		for j = 1, #keys do
			local k = keys[j]
			if x[k] ~= y[k] then
				error(string.format("FAIL: %s descriptor %d %s differs (%s vs %s)",
					label, i, k, tostring(x[k]), tostring(y[k])), 2)
			end
		end
	end
end

local function makeKeySchedule(n)
	local function at(fr) return math.max(2, math.min(n - 1, math.floor(n * fr))) end
	return {
		{ frame = at(0.05), key = "RIGHT", down = true },
		{ frame = at(0.12), key = "Z", down = true },
		{ frame = at(0.28), key = "LSHIFT", down = true },
		{ frame = at(0.42), key = "LSHIFT", down = false },
		{ frame = at(0.56), key = "RIGHT", down = false },
		{ frame = at(0.66), key = "UP", down = true },
		{ frame = at(0.74), key = "UP", down = false },
		{ frame = at(0.80), key = "X", down = true },
		{ frame = at(0.86), key = "X", down = false },
	}
end

-- Run a live Stage 1 run in a fresh environment at a simulated client frame
-- rate; optionally finish/close to capture the recorded replay.
local function runLive(frameLock, hz, frames, opts)
	opts = opts or {}
	local envX = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = {
			stage = 1, difficulty = 1, character = 0, shot = 0,
			frameLock = frameLock, showFps = opts.showFps == true,
		} },
	})
	local P, TX, MX = envX.T.Play, envX.T, envX.M
	P.Open()
	P._GetButtons().resume:Click()
	local frame = P._GetFrame()
	local sim, combat = P._GetSim(), P._GetCombat()
	local origRender = P.Render
	local renders = 0
	local renderTicks = {}
	P.Render = function(...)
		renders = renders + 1
		renderTicks[#renderTicks + 1] = sim.tick
		return origRender(...)
	end
	local origStep = sim.Step
	local masks = {}
	local stepTicks = {}
	sim.Step = function(self, ...)
		masks[#masks + 1] = TX.Replay.EncodeInput(self.input)
		stepTicks[#stepTicks + 1] = self.tick
		return origStep(self, ...)
	end
	local keys = opts.noKeys and {} or makeKeySchedule(frames)
	local eventsByFrame = {}
	for _, ev in ipairs(keys) do
		local list = eventsByFrame[ev.frame]
		if not list then list = {}; eventsByFrame[ev.frame] = list end
		list[#list + 1] = ev
	end
	local rendersPerFrame, ticksPerFrame = {}, {}
	local dt = 1 / hz
	for i = 1, frames do
		local list = eventsByFrame[i]
		if list then
			for j = 1, #list do
				local ev = list[j]
				if ev.down then envX.keyDown(frame, ev.key) else envX.keyUp(frame, ev.key) end
			end
		end
		local r0, m0 = renders, #masks
		envX.step(dt)
		rendersPerFrame[i] = renders - r0
		ticksPerFrame[i] = #masks - m0
	end
	local snap = basicSnapshot(P)
	local state = TX.Checkpoint.Capture(sim)
	local msgActive = sim.msgActive == true
	local fps = opts.showFps and P._GetFpsState() or nil
	local perfSummary = opts.showFps and P.GetPerfSummary() or nil
	-- Restore Render and force one render of the final tick state so locked
	-- and unlocked playfield descriptors can be compared directly.
	P.Render = origRender
	P.Render()
	local descriptors = drawDescriptors(P)
	local stats = P._GetRenderStats()
	local drawCalls = stats.drawCalls
	local rec = nil
	if opts.closeForReplay then
		P._GetButtons().closeFooter:Click()
		local latest = TX.Replay.GetLatest(rawget(_G, "FlightpathTouhouDB"))
		if latest then rec = TX.CopyPlain(latest) end
	end
	return {
		renders = renders, rendersPerFrame = rendersPerFrame,
		ticksPerFrame = ticksPerFrame, renderTicks = renderTicks,
		stepTicks = stepTicks, inputMasks = masks,
		snap = snap, state = state, msgActive = msgActive,
		descriptors = descriptors, drawCalls = drawCalls,
		fps = fps, perfSummary = perfSummary, replayRecord = rec,
	}
end

local function syntheticRecord(ticks)
	local runs = {}
	local schedule = {
		{ t = 0, m = 0 }, { t = 5, m = 2 }, { t = 15, m = 2 + 32 },
		{ t = 30, m = 32 }, { t = 45, m = 0 }, { t = 60, m = 1 + 16 },
	}
	for i = 1, #schedule do
		if schedule[i].t < ticks then runs[#runs + 1] = schedule[i] end
	end
	return {
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 0x1234, practice = false, name = "", ticks = ticks,
		runs = runs, advances = {}, score = 0, reason = "stopped", savedAt = 1000,
	}
end

local function runReplay(frameLock, hz, frames, ticks)
	local envX = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = {
			stage = 1, difficulty = 1, character = 0, shot = 0,
			frameLock = frameLock,
		} },
	})
	local P, TX = envX.T.Play, envX.T
	P.Open()
	H.check(P.StartReplay(syntheticRecord(ticks)), "replay starts (" .. tostring(frameLock) .. "/" .. tostring(hz) .. ")")
	local sim = P._GetSim()
	local origRender = P.Render
	local renders = 0
	P.Render = function(...)
		renders = renders + 1
		return origRender(...)
	end
	local origStep = sim.Step
	local masks = {}
	sim.Step = function(self, ...)
		masks[#masks + 1] = TX.Replay.EncodeInput(self.input)
		return origStep(self, ...)
	end
	local rendersPerFrame, ticksPerFrame = {}, {}
	local dt = 1 / hz
	for i = 1, frames do
		local r0, m0 = renders, #masks
		envX.step(dt)
		rendersPerFrame[i] = renders - r0
		ticksPerFrame[i] = #masks - m0
	end
	local phase = P._GetPhase()
	local result = P._GetReplayResult()
	local snap, state, descriptors, drawCalls = nil, nil, nil, nil
	if phase == "playing" then
		snap = basicSnapshot(P)
		state = TX.Checkpoint.Capture(P._GetSim())
		P.Render = origRender
		P.Render()
		descriptors = drawDescriptors(P)
		drawCalls = P._GetRenderStats().drawCalls
	else
		P.Render = origRender
		if result then result = TX.CopyPlain(result) end
	end
	return {
		renders = renders, rendersPerFrame = rendersPerFrame,
		ticksPerFrame = ticksPerFrame, inputMasks = masks,
		phase = phase, result = result, snap = snap, state = state,
		descriptors = descriptors, drawCalls = drawCalls,
	}
end

local function assertLiveParity(lock, unlock, label)
	H.eq(#lock.inputMasks, #unlock.inputMasks, label .. " tick count")
	for i = 1, #lock.inputMasks do
		H.eq(lock.inputMasks[i], unlock.inputMasks[i], label .. " input mask tick " .. i)
	end
	H.eq(#lock.stepTicks, #unlock.stepTicks, label .. " step tick count")
	for i = 1, #lock.stepTicks do
		H.eq(lock.stepTicks[i], unlock.stepTicks[i], label .. " step tick " .. i)
	end
	local ok, err = sameValue(lock.snap, unlock.snap, label .. " snap")
	if not ok then error("FAIL: " .. tostring(err), 2) end
	local ok2, err2 = sameValue(lock.state, unlock.state, label .. " state")
	if not ok2 then error("FAIL: " .. tostring(err2), 2) end
	assertDescriptorsEqual(lock.descriptors, unlock.descriptors, label)
	H.eq(lock.drawCalls, unlock.drawCalls, label .. " drawCalls")
	if lock.replayRecord or unlock.replayRecord then
		H.check(lock.replayRecord ~= nil and unlock.replayRecord ~= nil, label .. " both recorded replays")
		local ok3, err3 = sameValue(lock.replayRecord, unlock.replayRecord, label .. " replay record")
		if not ok3 then error("FAIL: " .. tostring(err3), 2) end
	end
end

-- ================================================ locked vs unlocked at rates
for _, cfg in ipairs({
	{ hz = 144, frames = 144, expectTicks = 60 },
	{ hz = 60, frames = 60, expectTicks = 60 },
	{ hz = 30, frames = 30, expectTicks = 60 },
}) do
	local hz, frames, expectTicks = cfg.hz, cfg.frames, cfg.expectTicks
	local label = hz .. " Hz"
	local locked = runLive(true, hz, frames, { closeForReplay = true })
	local unlocked = runLive(false, hz, frames, { closeForReplay = true })
	local totalTicks = 0
	for i = 1, frames do totalTicks = totalTicks + locked.ticksPerFrame[i] end
	H.check(totalTicks >= expectTicks - 1 and totalTicks <= expectTicks + 1,
		label .. ": ~60 ticks/sec (got " .. totalTicks .. ")")
	local totalTicksU = 0
	for i = 1, frames do totalTicksU = totalTicksU + unlocked.ticksPerFrame[i] end
	H.eq(totalTicksU, totalTicks, label .. ": unlocked runs the same tick count")
	-- Unlocked renders exactly once per client frame.
	H.eq(unlocked.renders, frames, label .. ": unlocked renders once per client frame")
	for i = 1, frames do
		H.eq(unlocked.rendersPerFrame[i], 1, label .. ": unlocked frame " .. i .. " renders")
	end
	-- Locked renders once on every frame that ran >= 1 tick and zero on
	-- no-tick frames; multi-tick catch-up frames also render exactly once.
	local noTickFrames, multiTickFrames, tickFrames = 0, 0, 0
	for i = 1, frames do
		local t, r = locked.ticksPerFrame[i], locked.rendersPerFrame[i]
		if t == 0 then
			noTickFrames = noTickFrames + 1
			H.eq(r, 0, label .. ": locked no-tick frame " .. i .. " skips Render")
		else
			tickFrames = tickFrames + 1
			H.eq(r, 1, label .. ": locked tick frame " .. i .. " renders once (" .. t .. " ticks)")
			if t > 1 then multiTickFrames = multiTickFrames + 1 end
		end
	end
	H.eq(locked.renders, tickFrames, label .. ": locked renders once per tick frame")
	if hz ~= 30 then
		H.eq(locked.renders, totalTicks, label .. ": locked renders once per tick (<=1 tick/frame)")
	end
	if hz == 144 then
		H.check(noTickFrames > 0, "144 Hz: locked skips 0-tick client frames")
		H.check(multiTickFrames == 0, "144 Hz: no multi-tick frames")
	elseif hz == 60 then
		H.eq(noTickFrames, 0, "60 Hz: every client frame ticks")
		H.check(multiTickFrames == 0, "60 Hz: 1 tick per frame")
	else
		H.eq(noTickFrames, 0, "30 Hz: every client frame catches up")
		H.check(multiTickFrames == frames, "30 Hz: every frame is a 2-tick catch-up frame")
		H.eq(locked.renders, frames, "30 Hz: locked renders once per catch-up frame (30/s)")
	end
	-- renderTicks only advances by a new tick; no duplicate same-tick renders
	-- in locked mode (except none at all on no-tick frames).
	for i = 2, #locked.renderTicks do
		H.check(locked.renderTicks[i] > locked.renderTicks[i - 1],
			label .. ": locked render tick strictly increases (" .. i .. ")")
	end
	assertLiveParity(locked, unlocked, label .. " live parity")
end

-- ============================================================ replay playback
do
	local locked = runReplay(true, 144, 144, 200) -- ~60 ticks, still playing
	local unlocked = runReplay(false, 144, 144, 200)
	H.eq(locked.phase, "playing", "144 Hz replay still playing")
	H.eq(unlocked.phase, "playing", "144 Hz unlocked replay still playing")
	H.eq(unlocked.renders, 144, "144 Hz unlocked replay renders every frame")
	local totalTicks = 0
	for i = 1, 144 do totalTicks = totalTicks + locked.ticksPerFrame[i] end
	H.check(totalTicks >= 59 and totalTicks <= 61, "144 Hz replay tick rate ~60/s")
	H.eq(locked.renders, totalTicks, "144 Hz locked replay renders once per tick")
	H.eq(#locked.inputMasks, #unlocked.inputMasks, "replay mask count parity")
	for i = 1, #locked.inputMasks do
		H.eq(locked.inputMasks[i], unlocked.inputMasks[i], "replay input mask parity " .. i)
	end
	local ok, err = sameValue(locked.snap, unlocked.snap, "replay snap")
	if not ok then error("FAIL: " .. tostring(err), 2) end
	local ok2, err2 = sameValue(locked.state, unlocked.state, "replay state")
	if not ok2 then error("FAIL: " .. tostring(err2), 2) end
	assertDescriptorsEqual(locked.descriptors, unlocked.descriptors, "replay 144 Hz descriptors")
	H.eq(locked.drawCalls, unlocked.drawCalls, "replay drawCalls parity")

	-- Playback to completion at 144 Hz: finishReplay's own render still gives
	-- 1 render per tick frame; final replay result matches unlocked exactly.
	local recTicks = 20
	local finLock = runReplay(true, 144, 60, recTicks)
	local finUnlock = runReplay(false, 144, 60, recTicks)
	H.eq(finLock.phase, "menu", "locked replay finished at menu card")
	H.eq(finUnlock.phase, "menu", "unlocked replay finished at menu card")
	H.eq(finLock.renders, recTicks, "locked replay renders once per tick including finish")
	local ticks = 0
	for i = 1, 60 do ticks = ticks + finLock.ticksPerFrame[i] end
	H.eq(ticks, recTicks, "locked replay ran every recorded tick")
	local ok3, err3 = sameValue(finLock.result, finUnlock.result, "replay final result")
	if not ok3 then error("FAIL: " .. tostring(err3), 2) end
	H.eq(#finLock.inputMasks, #finUnlock.inputMasks, "finished replay mask count parity")
	for i = 1, #finLock.inputMasks do
		H.eq(finLock.inputMasks[i], finUnlock.inputMasks[i], "finished replay mask parity " .. i)
	end
end

-- ================================================= dialogue-wait always renders
do
	local envD = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0, frameLock = true, locale = "off" } },
	})
	local P, TX = envD.T.Play, envD.T
	P.Open()
	P._GetButtons().resume:Click()
	local sim = P._GetSim()
	sim.msgActive = true
	sim.msgScript = 0
	sim.msgScriptId = 0
	sim.msgAdvances = 0
	local origRender = P.Render
	local renders = 0
	P.Render = function(...)
		renders = renders + 1
		return origRender(...)
	end
	local tick0 = sim.tick
	local perf0 = P._GetPerfMetrics()
	local footer0 = perf0.footerFormats + perf0.footerSkips
	envD.frames(24, 1 / 144)
	local perf1 = P._GetPerfMetrics()
	H.eq(P._GetPhase(), "playing", "dialogue wait still playing")
	H.eq(sim.tick, tick0, "dialogue wait froze simulation ticks")
	H.eq(renders, 24, "locked dialogue-wait frames still render every client frame")
	local footerDelta = (perf1.footerFormats + perf1.footerSkips) - footer0
	H.eq(footerDelta, 24, "locked dialogue-wait frames still refresh the footer every frame")
	H.check(P._GetDialogueShown(), "dialogue banner remains shown")
	H.eq(sim.msgActive, true, "dialogue still waiting")
	envD.keyDown(P._GetFrame(), "Z")
	envD.keyUp(P._GetFrame(), "Z")
	H.eq(sim.msgActive, false, "Z dismisses dialogue")
	P.Render = origRender

	-- Replay dialogue-wait (frozen message, no advance due yet) also always renders.
	local envR = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0, frameLock = true } },
	})
	local PR = envR.T.Play
	PR.Open()
	H.check(PR.StartReplay(syntheticRecord(200)), "replay dialogue-wait starts")
	local psim = PR._GetSim()
	psim.msgActive = true
	psim.msgScript = 0
	psim.msgScriptId = 0
	psim.msgAdvances = 0
	local origPRender = PR.Render
	local pRenders = 0
	PR.Render = function(...)
		pRenders = pRenders + 1
		return origPRender(...)
	end
	local ptick0 = psim.tick
	envR.frames(15, 1 / 144)
	H.eq(pRenders, 15, "locked replay dialogue-wait renders every client frame")
	H.eq(psim.tick, ptick0, "locked replay dialogue-wait froze ticks")
	PR.Render = origPRender
end

-- =========================================== menus / paused / panels unaffected
do
	local envP = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0, frameLock = true } },
	})
	local P = envP.T.Play
	P.Close()
	H.check(P.Open(), "locked menu opens")
	H.eq(P._GetPhase(), "menu", "menu phase")
	local origRender = P.Render
	local renders = 0
	P.Render = function(...)
		renders = renders + 1
		return origRender(...)
	end
	envP.frames(10, 1 / 60)
	H.eq(renders, 0, "menu OnUpdate does not auto-render (unchanged by frame lock)")
	P.Render()
	H.eq(renders, 1, "explicit menu Render still works while locked")
	P.Render = origRender

	P._GetButtons().resume:Click()
	H.eq(P._GetPhase(), "playing", "start run while locked")
	P.Pause("paused")
	H.eq(P._GetPhase(), "paused", "paused phase")
	origRender = P.Render
	renders = 0
	P.Render = function(...)
		renders = renders + 1
		return origRender(...)
	end
	envP.frames(10, 1 / 60)
	H.eq(renders, 0, "paused OnUpdate does not auto-render (unchanged)")
	H.eq(P._GetOverlayTitle(), "PAUSED", "pause card stays shown")
	P.Render()
	H.eq(renders, 1, "explicit pause Render still works while locked")
	P.Render = origRender
	P.OpenSettings()
	H.check(P.IsSettingsOpen(), "settings panel opens from paused locked state")
	local sb2 = P._GetSettingsButtons()
	sb2.frameLock:Click()
	H.eq(P._GetSettingsButtons().frameLock.label:GetText(), "Frame lock 60 Hz: Off", "panel toggle switches off")
	sb2.frameLock:Click()
	H.eq(P._GetSettingsButtons().frameLock.label:GetText(), "Frame lock 60 Hz: On", "panel toggle switches on")
	P.CloseSettings()
	H.check(not P.IsSettingsOpen(), "settings closes while locked")
end

-- ================================================================= FPS counter
do
	local function runFps(frameLock, hz, frames)
		local envF = H.boot({
			dataPack = true, apiCostMs = 0.000001,
			seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0, frameLock = frameLock, showFps = true } },
		})
		local P = envF.T.Play
		P.Open()
		P._GetButtons().resume:Click()
		-- Pause/resume gives a clean FPS measurement window start.
		P.Pause("paused")
		P._GetButtons().resume:Click()
		local origRender = P.Render
		local renders = 0
		P.Render = function(...)
			renders = renders + 1
			return origRender(...)
		end
		envF.frames(frames, 1 / hz)
		local fps = P._GetFpsState()
		local summary = P.GetPerfSummary()
		P.Render = origRender
		return { renders = renders, fps = fps, summary = summary }
	end
	local L144 = runFps(true, 144, 75)
	H.check(L144.fps.raw >= 58 and L144.fps.raw <= 62,
		"locked 144 Hz renderFps ~60 (got " .. tostring(L144.fps.raw) .. ")")
	H.eq(L144.fps.text, "FPS " .. tostring(math.floor(L144.fps.raw + 0.5)),
		"locked 144 Hz FPS label matches rendered frame rate")
	H.contains(L144.summary, string.format("renderFps=%.1f", L144.fps.raw), "perf summary reports locked 144 Hz renderFps")
	H.check(L144.renders < 75, "locked 144 Hz FPS counter skips 0-tick client frames")
	local U144 = runFps(false, 144, 75)
	H.check(U144.fps.raw >= 142 and U144.fps.raw <= 146,
		"unlocked 144 Hz renderFps ~144 (got " .. tostring(U144.fps.raw) .. ")")
	H.eq(U144.fps.text, "FPS " .. tostring(math.floor(U144.fps.raw + 0.5)),
		"unlocked 144 Hz FPS label matches client frame rate")
	H.contains(U144.summary, string.format("renderFps=%.1f", U144.fps.raw), "perf summary reports unlocked 144 Hz renderFps")
	local L60 = runFps(true, 60, 33)
	H.eq(L60.fps.text, "FPS 60", "locked 60 Hz FPS counter reads 60")
	local L30 = runFps(true, 30, 16)
	H.eq(L30.fps.text, "FPS 30", "locked 30 Hz FPS counter is client-limited to 30")
	H.near(L30.fps.raw, 30, 0.5, "locked 30 Hz renderFps ~30")
end

-- ============================================== skip frames / zero steady churn
do
	local envZ = H.boot({
		dataPack = true, apiCostMs = 0.000001,
		seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0, frameLock = true, locale = "off" } },
	})
	local MZ, PZ = envZ.M, envZ.T.Play
	PZ.Open()
	PZ._GetButtons().resume:Click()
	envZ.frames(30, 1 / 60)
	local origRender = PZ.Render
	local renders = 0
	PZ.Render = function(...)
		renders = renders + 1
		return origRender(...)
	end
	local perf0 = PZ._GetPerfMetrics()
	local footer0 = perf0.footerFormats + perf0.footerSkips
	local frames0 = perf0.frames
	local p0, s0, t0, c0, b0, r0, sh0, h0 =
		perf0.pointUpdates, perf0.sizeUpdates, perf0.texcoordUpdates, perf0.colorUpdates,
		perf0.blendUpdates, perf0.rotationUpdates, perf0.showUpdates, perf0.hideUpdates
	local text0 = perf0.textUpdates
	local tick0 = PZ._GetSim().tick
	-- 200 tiny steps: accumulator never reaches 1/60 -> zero ticks, zero renders.
	for _ = 1, 200 do envZ.step(1 / 200000) end
	local perf1 = PZ._GetPerfMetrics()
	H.eq(renders, 0, "200 no-tick frames skipped Play.Render entirely")
	H.eq(PZ._GetSim().tick, tick0, "no simulation ticks ran")
	H.eq(perf1.frames, frames0, "no Render frame counted on skipped frames")
	H.eq(perf1.footerFormats + perf1.footerSkips, footer0, "no footer refresh on skipped frames")
	H.eq(perf1.pointUpdates, p0, "no point churn on skipped frames")
	H.eq(perf1.sizeUpdates, s0, "no size churn on skipped frames")
	H.eq(perf1.texcoordUpdates, t0, "no texcoord churn on skipped frames")
	H.eq(perf1.colorUpdates, c0, "no color churn on skipped frames")
	H.eq(perf1.blendUpdates, b0, "no blend churn on skipped frames")
	H.eq(perf1.rotationUpdates, r0, "no rotation churn on skipped frames")
	H.eq(perf1.showUpdates, sh0, "no show churn on skipped frames")
	H.eq(perf1.hideUpdates, h0, "no hide churn on skipped frames")
	H.eq(perf1.textUpdates, text0, "no text churn on skipped frames")
	-- No Lua allocation across no-tick locked updates.
	collectgarbage("collect")
	collectgarbage("stop")
	local mem0 = collectgarbage("count")
	for _ = 1, 200 do envZ.step(1 / 200000) end
	local mem1 = collectgarbage("count")
	collectgarbage("restart")
	H.check(mem1 - mem0 < 1, string.format("locked no-tick frames allocate ~0 KB (got %.3f KB)", mem1 - mem0))
	-- Steady rendered frame at unchanged tick has zero API/text churn.
	PZ.Render = origRender
	PZ.Render()
	local stA = PZ._GetRenderStats()
	PZ.Render()
	local stB = PZ._GetRenderStats()
	H.eq(stB.apiPoint or 0, 0, "unchanged locked render no point churn")
	H.eq(stB.apiSize or 0, 0, "unchanged locked render no size churn")
	H.eq(stB.apiTexCoord or 0, 0, "unchanged locked render no texcoord churn")
	H.eq(stB.apiColor or 0, 0, "unchanged locked render no color churn")
	H.eq(stB.textUpdates or 0, 0, "unchanged locked render no text churn")
end

-- ============================================= sanitize / persistence / reload
do
	local envBad = H.boot({
		dataPack = true,
		seed = { play = { frameLock = "yes", music = true } },
	})
	H.eq(envBad.T.Settings.GetFrameLock(), false, "non-boolean frameLock sanitized to false")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.frameLock, false, "sanitized frameLock persisted false")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB after frameLock sanitize")

	local envBad2 = H.boot({
		dataPack = true,
		seed = { play = { frameLock = 1 } },
	})
	H.eq(envBad2.T.Settings.GetFrameLock(), false, "numeric frameLock sanitized to false")

	local envOn = H.boot({
		dataPack = true,
		seed = { play = { frameLock = true } },
	})
	H.eq(envOn.T.Settings.GetFrameLock(), true, "boot restores frameLock true")
	H.eq(rawget(_G, "FlightpathTouhouDB").play.frameLock, true, "restored plain frameLock true")
	H.check(envOn.T.Play.OpenSettings(), "open settings after restore")
	local sb3 = envOn.T.Play._GetSettingsButtons()
	H.eq(sb3.frameLock.label:GetText(), "Frame lock 60 Hz: On", "restored panel row shows On")
	H.eq(envOn.T.Play._GetOverlayTitle() ~= nil, true, "menu remains usable")
	sb3.back:Click()
	envOn.T.Play.Close()
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB after frameLock reload")
end

H.finish("framelock")
