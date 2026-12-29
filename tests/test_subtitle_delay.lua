-- 1.5.4 unified translation subtitle delay timing across dialogue lines,
-- enemy spellcard names, player bomb names and ending lines:
-- Subtitles.DelayTicks() single source, identical delayTicks for 0/0.4/max,
-- exact game-tick delay for context, delay-0 first tick, frozen on pause,
-- replay playback parity, live setting changes and zero steady churn.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: subtitle_delay (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings, Subtitles = env.M, env.T, env.T.Play, env.T.Settings, env.T.Subtitles
H.eq(T.VERSION, "1.6.0", "addon version")
local data = T.Stage1.LoadPack()
H.check(data ~= nil, "local data pack loaded")
H.eq(data.packVersion, "0.8.7", "data pack 0.8.7")
local tr = data.translations
H.check(Subtitles ~= nil and type(Subtitles.DelayTicks) == "function", "Subtitles.DelayTicks helper")
H.check(type(Subtitles.IsDue) == "function", "Subtitles.IsDue helper")

local function freshRun(shotName)
	Play.Close()
	if shotName then H.check(Play.SetShotName(shotName), "select shot " .. shotName) end
	H.check(Play.Open(), "open play window")
	Play._GetButtons().resume:Click()
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	return sim, combat
end

local function waitDialogueKey(sim, scriptId, key, maxSteps)
	sim.msgActive = true
	sim.msgScript = scriptId
	sim.msgScriptId = scriptId
	sim.msgAdvances = 0
	for _ = 1, maxSteps or 400 do
		env.step(1 / 60)
		local v = Play._GetVisual()
		local d = v and v.dialogue
		if d and d.subKey == key then return d end
	end
	error("dialogue key did not appear: " .. tostring(key))
end

local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
local spellEntry = data.stage1.spellcardNames[2] -- id 1 Night Sign "Night Bird"

local function startSpell(sim)
	sim:showSpellcard(fakeEnemy, spellEntry.sprite, spellEntry.id, spellEntry.name)
	env.step(1 / 60)
	local v = Play._GetVisual()
	H.check(v.spellNameVM ~= nil, "spell declaration VM created on first tick")
	H.check(Play._GetRenderStats().spellName == true, "spell name drawn on first tick")
	return v
end

local function startBomb(shotName)
	local sim, combat = freshRun(shotName or "ReimuA")
	local frame = Play._GetFrame()
	env.keyDown(frame, "X")
	env.step(1 / 60)
	env.keyUp(frame, "X")
	local v = Play._GetVisual()
	H.check(v.bombNameVM ~= nil, "bomb declaration VM created on first tick")
	H.check(Play._GetRenderStats().bombName == true, "bomb name drawn on first tick")
	return sim, combat
end

local function startEnding(fileId)
	H.check(Play.PlayEndingFile(fileId or "end00", {}), "ending playback starts")
	local steps = 0
	while Play._GetEndingPlayerState().textLine == 0 and steps < 400 do
		env.step(1 / 60)
		steps = steps + 1
	end
	local ps = Play._GetEndingPlayerState()
	H.eq(ps.textLine, 1, "first ending text line reached")
	H.check(ps.currentKey ~= nil, "ending current line key present")
	return ps
end

-- ------------------------------------------------------------ single source of truth
do
	Settings.SetSubtitleDelay(0)
	H.eq(Subtitles.DelayTicks(), 0, "0 s -> 0 ticks")
	Settings.SetSubtitleDelay(0.4)
	H.eq(Subtitles.DelayTicks(), 24, "0.4 s -> 24 ticks at 60 Hz")
	Settings.SetSubtitleDelay(3.0)
	H.eq(Subtitles.DelayTicks(), 180, "3.0 s -> 180 ticks")
	Settings.SetSubtitleDelay(99)
	H.near(Settings.GetSubtitleDelay(), 3.0, 1e-9, "setting clamps to 3.0 s")
	H.eq(Subtitles.DelayTicks(), 180, "clamped setting -> 180 ticks")
	-- Direct helper clamp even if a future caller bypassed Settings limits.
	local savedGet = Settings.GetSubtitleDelay
	Settings.GetSubtitleDelay = function() return 99 end
	H.eq(Subtitles.DelayTicks(), 180, "DelayTicks clamps high to 180")
	Settings.GetSubtitleDelay = function() return -5 end
	H.eq(Subtitles.DelayTicks(), 0, "DelayTicks clamps low to 0")
	Settings.GetSubtitleDelay = savedGet
	Settings.SetSubtitleDelay(0.4)
	H.eq(Subtitles.DelayTicks(), 24, "restored default delay 24")
	H.check(Subtitles.IsDue(24, 24), "IsDue age >= delayTicks visible")
	H.check(not Subtitles.IsDue(23, 24), "IsDue age < delayTicks hidden")
	H.check(Subtitles.IsDue(0, 0), "IsDue delay 0 visible at age 0")
end

-- ------------------------------------------------------------ identical delayTicks on all four overlays
do
	for _, delay in ipairs({ 0, 0.4, 99 }) do
		local want = delay == 0 and 0 or (delay == 0.4 and 24 or 180)
		Settings.SetSubtitleDelay(delay)
		-- dialogue
		local sim = freshRun("ReimuA")
		Settings.SetSubtitleDelay(delay)
		waitDialogueKey(sim, 0, "60_1", 200)
		H.eq(Play._GetSubtitleState().delayTicks, want, "dialogue delayTicks for " .. delay)
		-- spell
		sim = freshRun("ReimuA")
		Settings.SetSubtitleDelay(delay)
		startSpell(sim)
		H.eq(Play._GetSpellSubtitleState().delayTicks, want, "spell delayTicks for " .. delay)
		sim:endSpellcard(fakeEnemy)
		-- bomb
		Settings.SetSubtitleDelay(delay)
		local _, combat = startBomb("ReimuA")
		H.eq(Play._GetBombSubtitleState().delayTicks, want, "bomb delayTicks for " .. delay)
		combat.bomb.timer = combat.bomb.duration
		env.step(1 / 60)
		-- ending
		Play.Close()
		H.check(Play.Open(), "open menu for ending delay check")
		Settings.SetSubtitleDelay(delay)
		startEnding("end00")
		H.eq(Play._GetEndingPlayerState().subtitle.delayTicks, want, "ending delayTicks for " .. delay)
		Play.CloseEnding()
	end
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ default 0.4s = exactly 24 ticks after JP visibility
do
	-- Dialogue
	Settings.SetSubtitleDelay(0.4)
	local sim = freshRun("ReimuA")
	waitDialogueKey(sim, 0, "60_1", 200)
	local st = Play._GetSubtitleState()
	H.eq(st.age, 0, "dialogue reference tick age 0")
	H.eq(st.visible, false, "dialogue hidden on reference tick")
	-- Extra render calls never advance the age (no render-vs-step double tick).
	for _ = 1, 5 do Play.Render() end
	H.eq(Play._GetSubtitleState().age, 0, "extra Render calls do not age dialogue")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetSubtitleState().visible, false, "dialogue hidden tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "dialogue visible at tick 24")
	H.eq(Play._GetSubtitleState().age, 24, "dialogue age 24")

	-- Spellcard
	Settings.SetSubtitleDelay(0.4)
	sim = freshRun("ReimuA")
	local v = startSpell(sim)
	H.eq(v.spellDeclAge, 0, "spell reference tick age 0")
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell hidden on reference tick")
	for _ = 1, 5 do Play.Render() end
	H.eq(v.spellDeclAge, 0, "extra Render calls do not age spell")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetSpellSubtitleState().visible, false, "spell hidden tick " .. i)
	end
	env.step(1 / 60)
	st = Play._GetSpellSubtitleState()
	H.eq(st.visible, true, "spell visible at tick 24")
	H.eq(st.age, 24, "spell age 24")
	H.eq(st.text, 'Night Sign "Night Bird"', "spell translation text")
	sim:endSpellcard(fakeEnemy)

	-- Bomb
	Settings.SetSubtitleDelay(0.4)
	local _, combat = startBomb("ReimuA")
	v = Play._GetVisual()
	H.eq(v.bombDeclAge, 0, "bomb reference tick age 0")
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb hidden on reference tick")
	for _ = 1, 5 do Play.Render() end
	H.eq(v.bombDeclAge, 0, "extra Render calls do not age bomb")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetBombSubtitleState().visible, false, "bomb hidden tick " .. i)
	end
	env.step(1 / 60)
	st = Play._GetBombSubtitleState()
	H.eq(st.visible, true, "bomb visible at tick 24")
	H.eq(st.age, 24, "bomb age 24")
	H.eq(st.text, 'Spirit Sign "Fantasy Seal"', "real bomb translation text")
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)

	-- Ending
	Play.Close()
	H.check(Play.Open(), "open menu for ending timing")
	Settings.SetSubtitleDelay(0.4)
	local ps = startEnding("end00")
	H.eq(ps.lineAge, 0, "ending reference tick age 0")
	H.eq(ps.subtitle.visible, false, "ending hidden on reference tick")
	-- Extra render passes never advance ending line age.
	for _ = 1, 5 do Play.Render() end
	H.eq(Play._GetEndingPlayerState().lineAge, 0, "extra Render calls do not age ending")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "ending hidden tick " .. i)
	end
	env.step(1 / 60)
	ps = Play._GetEndingPlayerState()
	H.eq(ps.subtitle.visible, true, "ending visible at tick 24")
	H.eq(ps.lineAge, 24, "ending age 24")
	Play.CloseEnding()
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ delay 0 shows on the first visible tick (not skipped)
do
	Settings.SetSubtitleDelay(0)
	-- Dialogue
	local sim = freshRun("ReimuA")
	waitDialogueKey(sim, 10, "60_0", 200)
	H.eq(Play._GetSubtitleState().age, 0, "dialogue delay 0 age 0")
	H.eq(Play._GetSubtitleState().visible, true, "dialogue delay 0 visible on reference tick")
	-- Spell
	sim = freshRun("ReimuA")
	local v = startSpell(sim)
	H.eq(v.spellDeclAge, 0, "spell delay 0 first tick age 0")
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell delay 0 visible on first declaration tick")
	sim:endSpellcard(fakeEnemy)
	-- Bomb
	local _, combat = startBomb("ReimuA")
	H.eq(Play._GetVisual().bombDeclAge, 0, "bomb delay 0 first tick age 0")
	H.eq(Play._GetBombSubtitleState().visible, true, "bomb delay 0 visible on first declaration tick")
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)
	-- Ending
	Play.Close()
	H.check(Play.Open(), "open menu for delay 0 ending")
	Settings.SetSubtitleDelay(0)
	local ps = startEnding("end00")
	H.eq(ps.lineAge, 0, "ending delay 0 line age 0")
	H.eq(ps.subtitle.visible, true, "ending delay 0 visible on first line tick")
	Play.CloseEnding()
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ pause freezes age on all gameplay overlays
do
	Settings.SetSubtitleDelay(0.4)
	-- Dialogue
	local sim = freshRun("ReimuA")
	waitDialogueKey(sim, 0, "60_1", 200)
	for _ = 1, 4 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().age, 4, "dialogue age 4 before pause")
	Play.Pause("paused")
	for _ = 1, 30 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().age, 4, "dialogue age frozen during pause")
	H.eq(Play._GetSubtitleState().visible, false, "dialogue stays hidden during pause")
	Play.Resume()
	for _ = 1, 19 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "dialogue hidden until resumed tick 24")
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "dialogue visible after resumed tick 24")

	-- Spell
	sim = freshRun("ReimuA")
	startSpell(sim)
	for _ = 1, 4 do env.step(1 / 60) end
	H.eq(Play._GetVisual().spellDeclAge, 4, "spell age 4 before pause")
	Play.Pause("paused")
	for _ = 1, 30 do env.step(1 / 60) end
	H.eq(Play._GetVisual().spellDeclAge, 4, "spell age frozen during pause")
	Play.Resume()
	for _ = 1, 19 do env.step(1 / 60) end
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell hidden until resumed tick 24")
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell visible after resumed tick 24")
	sim:endSpellcard(fakeEnemy)

	-- Bomb
	local _, combat = startBomb("ReimuA")
	for _ = 1, 4 do env.step(1 / 60) end
	H.eq(Play._GetVisual().bombDeclAge, 4, "bomb age 4 before pause")
	Play.Pause("paused")
	for _ = 1, 30 do env.step(1 / 60) end
	H.eq(Play._GetVisual().bombDeclAge, 4, "bomb age frozen during pause")
	Play.Resume()
	for _ = 1, 19 do env.step(1 / 60) end
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb hidden until resumed tick 24")
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, true, "bomb visible after resumed tick 24")
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ changing delay applies live on all four overlays
do
	Settings.SetSubtitleDelay(0.4)
	-- Dialogue
	local sim = freshRun("ReimuA")
	waitDialogueKey(sim, 0, "60_1", 200)
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "dialogue hidden at age 5")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "dialogue shows after live delay 0")
	Settings.SetSubtitleDelay(3.0)
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, false, "dialogue hides after live delay 3.0")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "dialogue shows again after live delay 0")

	-- Spell
	Settings.SetSubtitleDelay(0.4)
	sim = freshRun("ReimuA")
	startSpell(sim)
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell hidden at age 5")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell shows after live delay 0")
	Settings.SetSubtitleDelay(3.0)
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell hides after live delay 3.0")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell shows again after live delay 0")
	sim:endSpellcard(fakeEnemy)

	-- Bomb
	Settings.SetSubtitleDelay(0.4)
	local _, combat = startBomb("ReimuA")
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb hidden at age 5")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, true, "bomb shows after live delay 0")
	Settings.SetSubtitleDelay(3.0)
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb hides after live delay 3.0")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, true, "bomb shows again after live delay 0")
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)

	-- Ending
	Play.Close()
	H.check(Play.Open(), "open menu for ending live delay")
	Settings.SetSubtitleDelay(0.4)
	startEnding("end00")
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "ending hidden at age 5")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "ending shows after live delay 0")
	Settings.SetSubtitleDelay(3.0)
	env.step(1 / 60)
	H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "ending hides after live delay 3.0")
	Settings.SetSubtitleDelay(0)
	env.step(1 / 60)
	H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "ending shows again after live delay 0")
	Play.CloseEnding()
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ replay playback uses the same 60 Hz clocks
do
	local Replay = T.Replay
	local function makeRecord(ticks, bombTick)
		local rec = Replay.NewRecorder({
			stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660,
			practice = false,
		})
		Replay.RecordInput(rec, 0, 0)
		if bombTick then
			Replay.RecordInput(rec, bombTick, Replay.EncodeInput({ bomb = true }))
			Replay.RecordInput(rec, bombTick + 1, 0)
		end
		return Replay.Finish(rec, ticks, { score = 0, reason = "stopped" })
	end
	Settings.SetSubtitleDelay(0.4)
	local rec = makeRecord(140, nil)
	H.check(rec ~= nil, "dialogue replay record valid")
	Play.Close()
	H.check(Play.Open(), "open for replay dialogue timing")
	H.check(Play.StartReplay(rec), "StartReplay dialogue timing")
	local psim = Play._GetSim()
	for _ = 1, 3 do env.step(1 / 60) end
	local frozenTick = psim.tick
	psim.msgActive = true
	psim.msgScript = 0
	psim.msgScriptId = 0
	psim.msgAdvances = 0
	for _ = 1, 200 do
		env.step(1 / 60)
		local d = Play._GetVisual() and Play._GetVisual().dialogue
		if d and d.subKey == "60_1" then break end
	end
	H.eq(Play._GetSubtitleState().age, 0, "replay dialogue reference age 0")
	H.eq(Play._GetSubtitleState().visible, false, "replay dialogue hidden at reference tick")
	H.eq(psim.tick, frozenTick, "replay sim tick frozen during dialogue")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetSubtitleState().visible, false, "replay dialogue hidden tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "replay dialogue visible at tick 24")
	H.check(Play.StopReplay(), "stop replay dialogue")

	-- Bomb in replay playback (recorded bomb input at tick 2).
	Settings.SetSubtitleDelay(0.4)
	rec = makeRecord(80, 2)
	H.check(rec ~= nil, "bomb replay record valid")
	Play.Close()
	H.check(Play.Open(), "open for replay bomb timing")
	H.check(Play.StartReplay(rec), "StartReplay bomb timing")
	local pcombat = Play._GetCombat()
	pcombat.godMode = true
	psim = Play._GetSim()
	local foundBomb = false
	for _ = 1, 20 do
		env.step(1 / 60)
		local v = Play._GetVisual()
		if v and v.bombDeclActive and v.bombNameVM ~= nil then foundBomb = true break end
	end
	H.check(foundBomb, "replay bomb declaration started")
	H.eq(Play._GetVisual().bombDeclAge, 0, "replay bomb reference age 0")
	H.eq(Play._GetBombSubtitleState().visible, false, "replay bomb hidden at reference tick")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetBombSubtitleState().visible, false, "replay bomb hidden tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, true, "replay bomb visible at tick 24")
	H.check(Play.StopReplay(), "stop replay bomb")

	-- Spellcard in replay playback (presentation injected at replay tick 2).
	Settings.SetSubtitleDelay(0.4)
	rec = makeRecord(60, nil)
	Play.Close()
	H.check(Play.Open(), "open for replay spell timing")
	H.check(Play.StartReplay(rec), "StartReplay spell timing")
	Play._GetCombat().godMode = true
	psim = Play._GetSim()
	for _ = 1, 2 do env.step(1 / 60) end
	psim:showSpellcard(fakeEnemy, spellEntry.sprite, spellEntry.id, spellEntry.name)
	env.step(1 / 60)
	H.check(Play._GetVisual().spellNameVM ~= nil, "replay spell VM created")
	H.eq(Play._GetSpellSubtitleState().age, 0, "replay spell reference age 0")
	H.eq(Play._GetSpellSubtitleState().visible, false, "replay spell hidden at reference tick")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetSpellSubtitleState().visible, false, "replay spell hidden tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "replay spell visible at tick 24")
	psim:endSpellcard(fakeEnemy)
	H.check(Play.StopReplay(), "stop replay spell")

	-- Ending opened during replay playback still uses the fixed 24-tick clock.
	Settings.SetSubtitleDelay(0.4)
	H.check(Play.StartReplay(rec), "StartReplay ending timing")
	for _ = 1, 2 do env.step(1 / 60) end
	H.check(Play.PlayEndingFile("end00", {}), "ending opens during replay")
	local ps = startEnding("end00")
	H.eq(ps.lineAge, 0, "replay ending reference age 0")
	H.eq(ps.subtitle.visible, false, "replay ending hidden at reference tick")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "replay ending hidden tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "replay ending visible at tick 24")
	Play.CloseEnding()
	Play.Close()
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ zero steady-state text/point churn
do
	Settings.SetSubtitleDelay(0)
	Settings.SetLocale("en")
	-- Dialogue
	local sim = freshRun("ReimuA")
	waitDialogueKey(sim, 10, "60_0", 200)
	H.eq(Play._GetSubtitleState().visible, true, "dialogue visible for churn check")
	local tc, pc = M.textCalls, M.pointCalls
	for _ = 1, 5 do Play.Render() end
	H.eq(M.textCalls, tc, "no dialogue overlay text churn")
	H.eq(M.pointCalls, pc, "no dialogue overlay point churn")
	-- Spell
	sim = freshRun("ReimuA")
	startSpell(sim)
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell visible for churn check")
	for _ = 1, 30 do env.step(1 / 60) end
	tc, pc = M.textCalls, M.pointCalls
	for _ = 1, 5 do Play.Render() end
	H.eq(M.textCalls, tc, "no spell overlay text churn")
	H.eq(M.pointCalls, pc, "no spell overlay point churn")
	sim:endSpellcard(fakeEnemy)
	-- Bomb
	local _, combat = startBomb("ReimuA")
	H.eq(Play._GetBombSubtitleState().visible, true, "bomb visible for churn check")
	for _ = 1, 30 do env.step(1 / 60) end
	tc, pc = M.textCalls, M.pointCalls
	for _ = 1, 5 do Play.Render() end
	H.eq(M.textCalls, tc, "no bomb overlay text churn")
	H.eq(M.pointCalls, pc, "no bomb overlay point churn")
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)
	-- Ending
	Play.Close()
	H.check(Play.Open(), "open menu for ending churn")
	Settings.SetSubtitleDelay(0)
	startEnding("end00")
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "ending visible for churn check")
	tc, pc = M.textCalls, M.pointCalls
	for _ = 1, 5 do Play.Render() end
	H.eq(M.textCalls, tc, "no ending overlay text churn")
	H.eq(M.pointCalls, pc, "no ending overlay point churn")
	Play.CloseEnding()
	Settings.SetSubtitleDelay(0.4)
end

print("ALL OK: subtitle_delay")
