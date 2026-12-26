-- Stage 6 data/runtime slice: EX instructions (4/6/7/8/9/10/11), timed
-- dialogue/stage results, all-difficulty smoke and the play window.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage6 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[6] ~= nil, "pack contains Stage 6")
local s6 = D.stages[6]
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl

local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
local function newCombat(difficulty, seed)
	local sim = Sim.New(staticData, { difficulty = difficulty or 1, seed = seed or 0x1234 })
	local c = Combat.Attach(sim, { godMode = true })
	sim.player.x, sim.player.y = 192, 384
	return sim, c
end
local function hasFlag(flags, bit)
	flags = tonumber(flags) or 0
	if flags < bit then return false end
	return math.floor(flags / bit) % 2 == 1
end

-- EX id 6 (ExInsStage6XFunc6), shared by id 10: invisible resets effects;
-- timer starts at 0/previous 0 (zeroed enemy template) so the first spawn is
-- at current=8 with one U16 range draw + two effect-19 particles + two random
-- floats (7 gameplay RNG draws).
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.effectIdx = 5
	enemy.flags.isInvisible = true
	sim:exInsStage6XFunc6(enemy)
	H.eq(enemy.effectIdx, 0, "ExInsStage6XFunc6 invisible resets effect array")
	H.eq(enemy.exInsFunc6Timer, 0, "invisible early-return skips the timer tick")
	enemy.flags.isInvisible = false
	local particlesBefore = #sim.particles
	local genBefore = sim.rngGeneration
	for _ = 1, 8 do sim:exInsStage6XFunc6(enemy) end
	H.eq(enemy.exInsFunc6Timer, 8, "timer ticks once per call")
	H.eq(#sim.particles, particlesBefore, "no particles before current % 8 == 0")
	H.eq(sim.rngGeneration, genBefore, "no RNG before the first spawn")
	sim:exInsStage6XFunc6(enemy)
	H.eq(enemy.exInsFunc6Timer, 9, "timer ticks after the spawning call")
	H.eq(#sim.particles, particlesBefore + 2, "two effect-19 particles spawned")
	H.eq(sim.rngGeneration - genBefore, 7, "7 U16 draws: range + 2 immediate + 2 floats")
	H.near(enemy.exInsFunc6Angle, Ecl.ToF32(9 * math.rad(1.0)), 1e-7, "angle advances by 1 degree per call")
end

-- EX id 10 (ExInsStage6XFunc10 / ExInsBatTransformation): bomb disables poses,
-- switches the primary ANM to ANM_SCRIPT_ENEMY_END (local 0xa5) and clears
-- interaction for 60 ticks, then restores script 160 + pose left 161 and
-- interaction.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.anmPoseDefault, enemy.anmPoseLeft, enemy.anmPoseRight = 160, 161, 162
	enemy.flags.isInteractable = true
	c.bomb.active = true
	sim:exInsStage6XFunc10(enemy)
	H.eq(enemy.anmPoseLeft, -1, "bomb disables pose scripts")
	H.eq(sim.anms[#sim.anms].script, 0xa5, "bomb switches primary ANM to ENEMY_END 0xa5")
	H.eq(enemy.flags.isInteractable, false, "bomb disables interaction")
	H.eq(enemy.exInsFunc10Timer, 60, "bomb sets the 60-tick restore timer")
	c.bomb.active = false
	for _ = 1, 59 do sim:exInsStage6XFunc10(enemy) end
	H.eq(enemy.exInsFunc10Timer, 1, "timer decrements while bomb inactive")
	H.eq(enemy.flags.isInteractable, false, "interaction still disabled at timer 1")
	sim:exInsStage6XFunc10(enemy)
	H.eq(enemy.exInsFunc10Timer, 0, "timer reaches zero")
	H.eq(enemy.anmPoseLeft, 161, "pose left restored to 161")
	H.eq(sim.anms[#sim.anms].script, 160, "primary ANM restored to script 160")
	H.eq(enemy.flags.isInteractable, true, "interaction restored")
end

-- EX id 7 (ExInsStage6Func7): two 8-laser rings x 3 passes = 48 lasers on
-- Normal, with 28px/112px props; Hard/Lunatic uses 20px/440px and color 8.
do
	for _, diff in ipairs({ 1, 2 }) do
		local sim, c = newCombat(diff, 0x1234)
		local enemy = Ecl.NewEnemy({ x = 192, y = 120, z = 0 }, 100, 0, 0)
		enemy.currentContext = Ecl.NewContext(0, 0, 0)
		local before = sim.laserCount
		sim:exIns(enemy, 7, { args = { 7, 0 } })
		H.eq(sim.laserCount - before, 48, "ExInsStage6Func7 spawns 48 lasers (diff " .. diff .. ")")
		local l = sim.lasers[#sim.lasers - 47]
		H.check(l ~= nil and l.props ~= nil, "laser props recorded")
		H.eq(l.props.sprite, 1, "laser sprite 1")
		H.eq(l.props.color, diff <= 1 and 2 or 8, "laser color/spriteOffset by difficulty")
		H.eq(l.props.maxWidth, diff <= 1 and 28.0 or 20.0, "laser width by difficulty")
		H.eq(l.props.maxLength, diff <= 1 and 112.0 or 440.0, "laser length by difficulty")
		H.eq(l.props.startTime, 60, "first pass starts at 60")
		H.eq(l.props.duration, 90, "first pass lasts 90")
		H.eq(l.props.despawnDuration, 16, "laser stop time 16")
		H.eq(l.props.hitboxStartTime, 50, "laser graze delay 50")
		H.eq(l.props.hitboxEndDelay, 16, "laser graze distance 16")
		H.eq(l.props.flags, 2, "laser flags 2")
	end
	-- attackType != 0 shoots the enemy's bulletProps instead of lasers.
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 120, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.bulletProps.sprite, enemy.bulletProps.count1, enemy.bulletProps.count2 = 0, 1, 1
	local patternsBefore = sim.bulletPatternCount
	sim:exIns(enemy, 7, { args = { 7, 1 } })
	H.eq(sim.bulletPatternCount - patternsBefore, 48, "attackType 1 spawns 48 bullet patterns")
	H.eq(sim.laserCount, 0, "attackType 1 spawns no lasers")
end

-- EX id 8 (ExInsStage6Func8): each active bullet with height >=30 gets a slow
-- state-8 ball (sprite 3, speed 0, aimMode 1) at its position; small bullets
-- are ignored and var3 counts the changed bullets.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 120, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	sim:spawnBullets(enemy, {
		position = { x = 100, y = 120, z = 0 }, sprite = 6, color = 0, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	})
	sim:spawnBullets(enemy, {
		position = { x = 110, y = 120, z = 0 }, sprite = 0, color = 0, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	})
	local patternsBefore = sim.bulletPatternCount
	sim:exIns(enemy, 8, { args = { 8, 0 } })
	H.eq(enemy.currentContext.int3, 1, "ExInsStage6Func8 counts one changed large bullet")
	H.eq(sim.bulletPatternCount - patternsBefore, 1, "one replacement pattern spawned")
	local replacement
	for i = 1, 640 do
		local b = c.enemyBullets[i]
		if b and b.active and b.spriteType == 3 then replacement = b break end
	end
	H.check(replacement ~= nil, "replacement sprite 3 bullet exists")
	H.eq(replacement.speed, 0, "replacement bullet speed 0")
	H.eq(replacement.state, Combat.BULLET_STATE_SPAWN_SLOW, "flags 8 enters slow spawn state")
end

-- EX ids 9 and 11: stationary small bullets gain exFlags 0x10 (accel 0.01)
-- and a 120-tick timer; id 9 uses distance-based angle, id 11 a random angle.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 120, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	sim:spawnBullets(enemy, {
		position = { x = 100, y = 120, z = 0 }, sprite = 0, color = 0, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	})
	sim:spawnBullets(enemy, {
		position = { x = 120, y = 120, z = 0 }, sprite = 0, color = 0, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 1, speed2 = 1, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	})
	local genBefore = sim.rngGeneration
	sim:exIns(enemy, 9, { args = { 9, 0 } })
	H.eq(sim.rngGeneration - genBefore, 2, "EX id 9 consumes one random float (2 U16)")
	local b1, b2
	for i = 1, 640 do
		local b = c.enemyBullets[i]
		if b and b.active and b.spriteType == 0 then
			if b1 == nil then b1 = b else b2 = b end
		end
	end
	H.eq(b1.speed, 0.01, "id 9 sets stationary bullet speed 0.01")
	H.check(hasFlag(b1.exFlags, 0x10), "id 9 sets exFlags 0x10")
	H.eq(b1.spriteOffset, 2, "id 9 sets spriteOffset 2")
	H.eq(b1.ex5Int0, 120, "id 9 sets ex5Int0 120")
	H.eq(b1.timer, 0, "id 9 resets bullet timer")
	H.check(b1.ex4AccelX ~= 0 or b1.ex4AccelY ~= 0, "id 9 sets acceleration vector")
	H.eq(b2.speed, 1, "id 9 ignores moving bullets")
	H.eq(b2.exFlags, 0, "moving bullet keeps flags 0")

	local sim2, c2 = newCombat(1, 0x5678)
	local enemy2 = Ecl.NewEnemy({ x = 192, y = 120, z = 0 }, 100, 0, 0)
	enemy2.currentContext = Ecl.NewContext(0, 0, 0)
	sim2:spawnBullets(enemy2, {
		position = { x = 100, y = 120, z = 0 }, sprite = 0, color = 0, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	})
	local gen2 = sim2.rngGeneration
	sim2:exIns(enemy2, 11, { args = { 11, 0 } })
	H.eq(sim2.rngGeneration - gen2, 4, "EX id 11 consumes unused + per-bullet random floats")
	local r1
	for i = 1, 640 do
		local b = c2.enemyBullets[i]
		if b and b.active and b.spriteType == 0 then r1 = b break end
	end
	H.eq(r1.speed, 0.01, "id 11 sets speed 0.01")
	H.check(hasFlag(r1.exFlags, 0x10), "id 11 sets exFlags 0x10")
	H.eq(r1.spriteOffset, 2, "id 11 sets spriteOffset 2")
	H.eq(r1.ex5Int0, 120, "id 11 sets ex5Int0 120")
end

-- Timed dialogue VM (GuiImpl::RunMsg) used by reference traces: MSG_WAIT
-- parks the timeline while the script timer runs and MSGDELETE releases it.
do
	local mini = {
		subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } },
		timeline = {
			{ time = 0, arg = 0, op = 8, args = {} },
			{ time = 1, arg = 0, op = 9, args = {} },
		},
	}
	local scripts = { [0] = { { t = 0, o = 1, a = { 0, 0 } }, { t = 5, o = 0, a = {} } } }
	local sim = Sim.New(mini, {
		difficulty = 1, seed = 1, autoAdvanceDialogue = false, timedDialogue = true,
		dialogue = { scripts = scripts }, stageId = 1,
	})
	sim:Step()
	H.eq(sim.msgActive, true, "MSG_READ activates timed dialogue")
	H.eq(sim.timelineTime, 1, "timeline time after read step")
	for _ = 1, 4 do sim:Step() end
	H.eq(sim.msgActive, true, "dialogue still running at timer 5")
	H.eq(sim.timelineTime, 1, "MSG_WAIT freezes timelineTime during dialogue")
	sim:Step()
	H.eq(sim.msgActive, false, "MSGDELETE ends timed dialogue")
	H.eq(sim.timelineTime, 1, "the release tick still waited before MSGDELETE ran")
	sim:Step()
	H.eq(sim.timelineTime, 2, "timeline advances again after MSGDELETE")
end

-- Stage-clear results bonus (Gui::UpdateStageElements): Stage 6 gets the
-- stage>=6 lives/bombs bonus and sets extraLives=-1 for later stages.
do
	local sim = Sim.New(staticData, { difficulty = 1, seed = 1, stageId = 6 })
	sim.graze, sim.power, sim.pointItems = 923, 128, 36
	sim.player.lives, sim.player.bombs = 4, 4 -- livesRemaining = 3
	sim.score = 20889770
	sim.stageResultsFinished = 1
	sim:applyStageResultsBonus()
	H.eq(sim.stageScoreBonus, 14009080, "Stage 6 Normal clear bonus formula")
	H.eq(sim.score, 34898850, "stage clear bonus added to score")
	H.eq(sim.stageResultsFinished, 2, "results bonus applied once")
	sim:applyStageResultsBonus()
	H.eq(sim.score, 34898850, "second call does not re-award the bonus")
end

-- Headless all-difficulty god-mode smoke: Stage 6 clears with EX ids 4/6/7/8/9/10
-- and 11 (Hard/Lunatic), six spellcards, three dialogue reads, 0 errors/warnings.
local function runStage6(difficulty, ticks)
	local sim = Sim.New(s6.ecl, {
		difficulty = difficulty, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s6.anmFiles, playerPower = 128,
	})
	local c = Combat.Attach(sim, { lives = 3, bombs = 3, power = 128 })
	c.godMode = true
	local clearAt = 0
	for _ = 1, ticks do
		sim.input = { shoot = true }
		sim:Step()
		if clearAt == 0 and c:StageClearReady() then clearAt = sim.tick end
	end
	return sim, c, clearAt
end

local expect6 = {
	[0] = { spawns = 546, patterns = 5184, clear = 18984 },
	[1] = { spawns = 306, patterns = 4948, clear = 16849 },
	[2] = { spawns = 426, patterns = 6178, clear = 18120 },
	[3] = { spawns = 426, patterns = 7574, clear = 18121 },
}
for _, diff in ipairs({ 0, 1, 2, 3 }) do
	local sim, c, clearAt = runStage6(diff, 30000)
	local e = expect6[diff]
	H.eq(sim.tick, 30000, "Stage 6 difficulty " .. diff .. " runs 30000 ticks")
	H.eq(#sim.errors, 0, "Stage 6 difficulty " .. diff .. " has no errors")
	H.eq(#sim.warnings, 0, "Stage 6 difficulty " .. diff .. " has no deferred warnings")
	H.eq(sim.spawnCount, e.spawns, "Stage 6 difficulty " .. diff .. " spawn count")
	H.eq(sim.bulletPatternCount, e.patterns, "Stage 6 difficulty " .. diff .. " bullet pattern count")
	H.eq(sim.spellcardCount, 6, "Stage 6 difficulty " .. diff .. " starts 6 spellcards")
	H.eq(clearAt, e.clear, "Stage 6 difficulty " .. diff .. " clears at game tick " .. e.clear)
	H.eq(sim.dialogueReads and #sim.dialogueReads or 0, 3, "Stage 6 difficulty " .. diff .. " dialogue reads")
	H.check(sim.score > 0 and c:StageClearReady(), "Stage 6 difficulty " .. diff .. " clear-ready with score")
	local ids = {}
	for _, call in ipairs(sim.exInsCalls) do ids[call.id] = (ids[call.id] or 0) + 1 end
	for _, id in ipairs({ 4, 6, 7, 8, 9, 10 }) do
		H.check((ids[id] or 0) > 0, "Stage 6 difficulty " .. diff .. " executes EX id " .. id)
	end
	H.eq(sim.stageResultsFinished, 0, "Stage 6 difficulty " .. diff .. " auto-advanced dialogue skips STAGERESULTS")
	if diff >= 2 then
		H.check((ids[11] or 0) > 0, "Stage 6 difficulty " .. diff .. " executes EX id 11")
	else
		H.check((ids[11] or 0) == 0, "Stage 6 difficulty " .. diff .. " does not use EX id 11")
	end
end

-- Play window switching to Stage 6 (three stage face sheets, page-2 dialogue
-- and spellcard text, stage6.ogg BGM, 128 practice power).
H.check(Play.SetStage(6), "SetStage(6) succeeds")
H.eq(Play.GetStage(), 6, "active stage is 6")
H.check(Play.Open(), "play window opens for Stage 6")
H.eq(Play._GetOverlayTitle(), "STAGE 6  -  RAIN OF BLOOD OVER ELYSIUM", "Stage 6 menu title")
H.eq(Play._GetHud().title:GetText(), "STAGE 6", "Stage 6 HUD label")
H.eq(Play._GetStageLabel(), "Stage 6 of 7  -  Rain of Blood over Elysium", "Stage 6 selector label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 6 starts playing")
local psim = Play._GetSim()
H.eq(#psim.timeline, 139, "Stage 6 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 46, "Stage 6 ECL subs loaded in play window")
H.eq(psim.power, 128, "Stage 6 practice-start power 128")
H.eq(M.music.playing, s6.audio.stage.path, "Stage 6 stage theme starts")
H.contains(M.music.playing, "stage6.ogg", "Stage 6 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 900 end, 15)
H.eq(psim.timelineTime >= 900, true, "Stage 6 play window advances")
H.eq(psim:FirstError(), nil, "Stage 6 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 6 player drawn")
H.check(st.playerBullets > 0, "Stage 6 player shots drawn")
local sawEnemyBullets = false
for _ = 1, 240 do
	env.step(1 / 60)
	if (Play._GetRenderStats().enemyBullets or 0) > 0 then sawEnemyBullets = true; break end
end
H.check(sawEnemyBullets, "Stage 6 enemy bullets drawn during window")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 6 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 6 bullet templates built")

-- Stage 6 real dialogue (msg6 script 2) draws page-2 text cells and the
-- stage-face portrait (face_stage_a = face09b, 2 sprites).
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 2
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 6 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 6 dialogue line loaded")
H.check(dstate.lines[1].text:find("お嬢様", 1, true) ~= nil, "Stage 6 dialogue text decoded")
H.eq(dstate.lines[1].cell and s6.dialogue.textCells[dstate.lines[1].cell].page, 2, "Stage 6 dialogue cell is on page 2")
H.check((dstate.portraits[1] and dstate.portraits[1].visible)
	or (dstate.portraits[2] and dstate.portraits[2].visible), "Stage 6 portrait active")
psim.msgActive = false
env.step(1 / 60)

-- msg6 script 0 later switches the enemy portrait to face_stage_c (face10b).
psim.msgActive = true
psim.msgScript = 0
local sawStageC = false
for _ = 1, 2200 do
	env.step(1 / 60)
	local d = vis.dialogue
	local vm = d and d.portraits and d.portraits[2]
	if vm and vm.fileKey == "face_stage_c" and vm.spriteId == 0 then
		sawStageC = true
		break
	end
end
H.check(sawStageC, "Stage 6 dialogue reaches face_stage_c (face10b)")
psim.msgActive = false
env.step(1 / 60)

-- Stage 6 spellcard far right of the shared atlas (cell 380+ on text2.tga);
-- spellcard 1 uses sprite 1 => face_stage_a local sprite 1.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
local spell = s6.spellcardNames[1]
local rawName = string.char(unpack(spell.bytes))
psim:showSpellcard(fakeEnemy, spell.sprite, spell.id, rawName)
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 6 spellcard name cell selected")
H.eq(vis.spellNameCellId, spell.cell, "Stage 6 spellcard name cell id")
H.eq(vis.spellNameCell.page, 2, "Stage 6 spellcard name cell is on text page 2")
H.check(st.spellName == true, "Stage 6 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 6 spellcard portrait drawn")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.fileKey, "face_stage_a", "Stage 6 spellcard 1 portrait sheet")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.spriteId, 1, "Stage 6 spellcard 1 portrait sprite")
local text2Shown = false
for _, tex in ipairs(M.Textures()) do
	if tex.path and tex.path:find("text2%.tga$") and tex.visible then text2Shown = true break end
end
H.check(text2Shown, "Stage 6 draws from the second text atlas page (text2.tga)")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)
Play.Close()

-- Slash commands list all 6 stages.
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 6)") ~= nil, "stage list includes 6")
env.command("/fptplay 6")
H.check(Play.IsShown() and Play._GetStageId() == 6, "/fptplay 6 opens Stage 6")
Play.Close()

H.finish("stage6")
