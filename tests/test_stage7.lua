-- Stage 7 / Extra data/runtime slice: EX instructions (13/14/15/16), forced
-- Extra difficulty/rank, all-difficulty smoke, page-3 text, face12c/eff07
-- msg 0/10 reload handling and the play window.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage7 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[7] ~= nil, "pack contains Stage 7")
local s7 = D.stages[7]
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl
local toF32 = Ecl.ToF32

local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
local function newCombat(difficulty, seed, opts)
	opts = opts or {}
	local sim = Sim.New(staticData, {
		difficulty = difficulty or 1, seed = seed or 0x1234,
		stageId = opts.stageId,
	})
	local c = Combat.Attach(sim, { godMode = true })
	sim.player.x, sim.player.y = 192, 384
	return sim, c
end
local function hasFlag(flags, bit)
	flags = tonumber(flags) or 0
	if flags < bit then return false end
	return math.floor(flags / bit) % 2 == 1
end

-- Extra difficulty is forced for stage 7 by GameManager::RegisterChain when
-- currentStage (stageId - 1) >= 6; rank bounds are 14..18 and extraLives=4.
do
	for _, d in ipairs({ 0, 1, 2, 3 }) do
		local sim = Sim.New(staticData, { difficulty = d, seed = 1, stageId = 7 })
		H.eq(sim.difficulty, 4, "Stage 7 forces Extra difficulty (arg " .. d .. ")")
		H.eq(sim.livesEarned, 4, "Stage 7 Extra extraLives index 4 (arg " .. d .. ")")
	end
	local sim6 = Sim.New(staticData, { difficulty = 2, seed = 1, stageId = 6 })
	H.eq(sim6.difficulty, 2, "Stage 6 keeps its requested difficulty")
	local sim, c = newCombat(1, 0x1234, { stageId = 7 })
	H.eq(sim.difficulty, 4, "Attached combat sees Extra difficulty")
	H.eq(Combat.DIFFICULTY_RANK[5].min, 14, "Extra min rank 14")
	H.eq(Combat.DIFFICULTY_RANK[5].max, 18, "Extra max rank 18")
	c:decreaseSubrank(1000)
	H.eq(sim.rank, 14, "Extra rank clamps at 14")
	c:increaseSubrank(100000)
	H.eq(sim.rank, 18, "Extra rank clamps at 18")
end

-- EX id 13 (ExInsStageXFunc13): numPatterns copies fired on every 6th call
-- around (192,224) using context float2 angle / float3 radius / float1 offset;
-- var3 increments every call; the copied shooter keeps position.z and props.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 50, y = 60, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.bulletProps.sprite = 2
	enemy.bulletProps.color = 4
	enemy.bulletProps.aimMode = 1
	enemy.bulletProps.count1 = 2
	enemy.bulletProps.count2 = 1
	enemy.bulletProps.speed1 = 2.5
	enemy.bulletProps.angle2 = 0.25
	enemy.bulletProps.position.z = 7
	enemy.bulletProps.exInts[1] = 11
	enemy.currentContext.float1 = 0.5
	enemy.currentContext.float2 = 0.25
	enemy.currentContext.float3 = 40.0
	local before = sim.bulletPatternCount
	sim:exIns(enemy, 13, { args = { 13, 3 } })
	H.eq(enemy.currentContext.int3, 1, "EX 13 increments var3")
	H.eq(sim.bulletPatternCount - before, 3, "EX 13 fires numPatterns patterns on call 0")
	local step = toF32(6.2831854820251465 / toF32(3))
	for i = 0, 2 do
		local p = sim.bulletPatterns[#sim.bulletPatterns - 2 + i]
		local base = toF32(0.25 + step * i)
		H.near(p.x, toF32(math.cos(base) * 40.0 + 192.0), 1e-4, "EX 13 pattern " .. i .. " x")
		H.near(p.y, toF32(math.sin(base) * 40.0 + 224.0), 1e-4, "EX 13 pattern " .. i .. " y")
		H.eq(p.z, 7, "EX 13 preserves copied position z")
		H.near(p.angle1, toF32(base + 0.5), 1e-5, "EX 13 pattern " .. i .. " angle1")
		H.eq(p.sprite, 2, "EX 13 copies sprite")
		H.eq(p.color, 4, "EX 13 copies color")
		H.eq(p.count1, 2, "EX 13 copies count1")
		H.eq(p.exInts[1], 11, "EX 13 copies exInts")
	end
	-- Calls 1..5 do not fire; call 6 does again.
	before = sim.bulletPatternCount
	for _ = 1, 5 do sim:exIns(enemy, 13, { args = { 13, 3 } }) end
	H.eq(sim.bulletPatternCount, before, "EX 13 skips var3 %% 6 ~= 0")
	H.eq(enemy.currentContext.int3, 6, "EX 13 var3 reaches 6")
	sim:exIns(enemy, 13, { args = { 13, 3 } })
	H.eq(sim.bulletPatternCount - before, 3, "EX 13 fires again at var3 6")
	H.eq(enemy.currentContext.int3, 7, "EX 13 var3 increments after firing")
	-- numPatterns <= 0 fires nothing but still increments var3.
	local genBefore = sim.rngGeneration
	sim:exIns(enemy, 13, { args = { 13, 0 } })
	H.eq(enemy.currentContext.int3, 8, "EX 13 zero patterns still increments var3")
	H.eq(sim.rngGeneration, genBefore, "EX 13 consumes no RNG")
end

-- EX id 14 (ExInsStageXFunc14): every active enemy laser spawns bullets every
-- 48px from startOffset while endOffset > offset; var3 counts active lasers.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 10, y = 20, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.bulletProps.sprite = 1
	enemy.bulletProps.speed1 = 1.0
	enemy.lasers = {
		[0] = { inUse = true, startOffset = 10, endOffset = 110, angle = 0, pos = { x = 100, y = 200, z = 0 } },
		[1] = { inUse = false, startOffset = 0, endOffset = 500, angle = 0, pos = { x = 0, y = 0, z = 0 } },
		[2] = { inUse = true, startOffset = 0, endOffset = 96, angle = math.pi / 2, pos = { x = 50, y = 60, z = 0 } },
	}
	local before = sim.bulletPatternCount
	sim:exIns(enemy, 14, { args = { 14, 0 } })
	H.eq(enemy.currentContext.int3, 2, "EX 14 var3 counts active lasers")
	H.eq(sim.bulletPatternCount - before, 5, "EX 14 spawns 3 + 2 bullets along two lasers")
	local pats = sim.bulletPatterns
	local first = #pats - 4
	H.near(pats[first].x, 110, 1e-4, "EX 14 laser 0 first bullet x")
	H.near(pats[first].y, 200, 1e-4, "EX 14 laser 0 first bullet y")
	H.near(pats[first + 1].x, 158, 1e-4, "EX 14 laser 0 second bullet x")
	H.near(pats[first + 2].x, 206, 1e-4, "EX 14 laser 0 third bullet x")
	H.near(pats[first + 3].x, 50, 1e-4, "EX 14 laser 2 first bullet x")
	H.near(pats[first + 3].y, 60, 1e-4, "EX 14 laser 2 first bullet y")
	H.near(pats[first + 4].x, 50, 1e-4, "EX 14 laser 2 second bullet x")
	H.near(pats[first + 4].y, 108, 1e-4, "EX 14 laser 2 second bullet y")
end

-- EX id 15 (ExInsStageXFunc15): stationary small bullets within 64px of a
-- large bullet (>=30px) get exFlags 0x10 / speed 0.01 / 120-tick timer /
-- mirrored angle and +1 spriteOffset; var3 counts large bullets.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 200, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	local function spawnAt(x, y, sprite, speed)
		sim:spawnBullets(enemy, {
			position = { x = x, y = y, z = 0 }, sprite = sprite, color = 0, aimMode = 0,
			count1 = 1, count2 = 1, speed1 = speed, speed2 = speed, angle1 = 0, angle2 = 0,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
	end
	spawnAt(100, 100, 6, 0) -- large big-ball template (h 32)
	spawnAt(120, 100, 0, 0) -- near stationary small
	spawnAt(200, 100, 0, 0) -- far stationary small
	spawnAt(110, 100, 0, 1) -- moving small (ignored)
	local function findBullet(x, y)
		for i = 1, #c.enemyBullets do
			local b = c.enemyBullets[i]
			if b and b.active and math.abs(b.x - x) < 0.01 and math.abs(b.y - y) < 0.01 then
				return b
			end
		end
	end
	local near = findBullet(120, 100)
	local far = findBullet(200, 100)
	local moving = findBullet(110, 100)
	H.check(near and far and moving, "EX 15 test bullets spawned")
	sim:exIns(enemy, 15, { args = { 15, 0 } })
	H.eq(enemy.currentContext.int3, 1, "EX 15 var3 counts one large bullet")
	H.check(hasFlag(near.exFlags, 0x10), "EX 15 near stationary bullet gains accel flag")
	H.eq(near.speed, toF32(0.01), "EX 15 sets speed 0.01")
	H.eq(near.timer, 0, "EX 15 resets bullet timer")
	H.eq(near.ex5Int0, 120, "EX 15 sets 120-tick timer limit")
	H.eq(near.spriteOffset, 1, "EX 15 increments spriteOffset")
	H.near(near.angle, math.pi, 1e-4, "EX 15 angle is pi for directly left small bullet")
	H.check(near.ex4AccelX < -0.009, "EX 15 accelerates left")
	H.near(near.ex4AccelY, 0, 1e-4, "EX 15 no vertical acceleration")
	H.eq(far.exFlags, 0, "EX 15 leaves far bullet unchanged")
	H.eq(far.speed, 0, "EX 15 leaves far bullet speed 0")
	H.eq(far.spriteOffset, 0, "EX 15 leaves far bullet spriteOffset 0")
	H.eq(moving.exFlags, 0, "EX 15 leaves moving bullet unchanged")
	H.eq(moving.speed, 1, "EX 15 keeps moving bullet speed")
end

-- EX id 16 (ExInsStageXFunc16): param 0 sets float3 = 2 - life/6000 and
-- var5 = life*240/6000 + 40; param 1 draws float2/float3 block centres from
-- RNG. The boss timer >= 7200 clamps remainingLife to 0.
do
	local sim = Sim.New(staticData, { difficulty = 1, seed = 1 })
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.life = 3000
	enemy.phaseTimer = 123
	sim:exIns(enemy, 16, { args = { 16, 0 } })
	H.eq(enemy.currentContext.float3, toF32(1.5), "EX 16 param 0 float3 at half life")
	H.eq(enemy.currentContext.counter1, 160, "EX 16 param 0 var5 at half life")
	enemy.life = 6000
	enemy.phaseTimer = 7200
	sim:exIns(enemy, 16, { args = { 16, 0 } })
	H.eq(enemy.currentContext.float3, 2.0, "EX 16 timeout clamps life to 0 (float3)")
	H.eq(enemy.currentContext.counter1, 40, "EX 16 timeout clamps life to 0 (var5)")
	enemy.life = 3000
	enemy.phaseTimer = 0
	local genBefore = sim.rngGeneration
	sim:exIns(enemy, 16, { args = { 16, 1 } })
	H.eq(sim.rngGeneration - genBefore, 4, "EX 16 param 1 consumes two random floats (4 U16)")
	H.check(enemy.currentContext.float2 >= 72 and enemy.currentContext.float2 <= 312,
		"EX 16 param 1 float2 stays in the 240px block range")
	H.check(enemy.currentContext.float3 >= 48 and enemy.currentContext.float3 <= 144,
		"EX 16 param 1 float3 stays in the 96px block range")
	H.eq(enemy.currentContext.float2, toF32(enemy.currentContext.float2), "EX 16 float2 quantized to f32")
	H.eq(enemy.currentContext.float3, toF32(enemy.currentContext.float3), "EX 16 float3 quantized to f32")
	H.eq(enemy.currentContext.counter1, 40, "EX 16 param 1 leaves var5 unchanged")
	enemy.life = 6000
	enemy.phaseTimer = 7200
	sim:exIns(enemy, 16, { args = { 16, 1 } })
	H.check(enemy.currentContext.float2 >= 32 and enemy.currentContext.float2 <= 352,
		"EX 16 timeout param 1 float2 uses the full 320px range")
	H.check(enemy.currentContext.float3 >= 32 and enemy.currentContext.float3 <= 160,
		"EX 16 timeout param 1 float3 uses the full 128px range")
end

-- Stage 7 Extra results bonus doubles the base stage score (difficulty EXTRA).
do
	local sim = Sim.New(staticData, { difficulty = 1, seed = 1, stageId = 7 })
	sim.score = 0
	sim.graze, sim.power, sim.pointItems = 100, 128, 10
	sim.player.lives, sim.player.bombs = 4, 4
	sim.stageResultsFinished = 1
	sim:applyStageResultsBonus()
	H.eq(sim.stageScoreBonus, 26416000, "Stage 7 Extra clear results bonus formula")
	H.eq(sim.score, 26416000, "Stage 7 bonus added to score")
	H.eq(sim.stageResultsFinished, 2, "Stage 7 bonus applied once")
end

-- Headless Extra smoke: every CLI difficulty arg is forced to Extra; the run
-- clears at game tick 37727 with 506 spawns / 8877 patterns / 13 spellcards /
-- 3 dialogue reads, EX ids 13/14/15/16 (+ shared 6/10) and no errors.
local expect7 = { spawns = 506, patterns = 8877, clear = 37727 }
for _, diff in ipairs({ 0, 1, 2, 3 }) do
	local sim = Sim.New(s7.ecl, {
		difficulty = diff, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s7.anmFiles, playerPower = 128, stageId = 7,
	})
	H.eq(sim.difficulty, 4, "Stage 7 smoke difficulty forced Extra (arg " .. diff .. ")")
	local c = Combat.Attach(sim, { lives = 3, bombs = 3, power = 128 })
	c.godMode = true
	local clearAt = 0
	for _ = 1, 38000 do
		sim.input = { shoot = true }
		sim:Step()
		if clearAt == 0 and c:StageClearReady() then clearAt = sim.tick end
	end
	H.eq(sim.tick, 38000, "Stage 7 Extra runs 38000 ticks (arg " .. diff .. ")")
	H.eq(#sim.errors, 0, "Stage 7 Extra has no errors (arg " .. diff .. ")")
	H.eq(#sim.warnings, 0, "Stage 7 Extra has no deferred warnings (arg " .. diff .. ")")
	H.eq(sim.spawnCount, expect7.spawns, "Stage 7 Extra spawn count")
	H.eq(sim.bulletPatternCount, expect7.patterns, "Stage 7 Extra bullet pattern count")
	H.eq(sim.spellcardCount, 13, "Stage 7 Extra starts 13 spellcards")
	H.eq(clearAt, expect7.clear, "Stage 7 Extra clears at game tick " .. expect7.clear)
	H.eq(sim.dialogueReads and #sim.dialogueReads or 0, 3, "Stage 7 Extra dialogue reads")
	H.check(sim.score > 0 and c:StageClearReady(), "Stage 7 Extra clear-ready with score")
	local ids = {}
	for _, call in ipairs(sim.exInsCalls) do ids[call.id] = (ids[call.id] or 0) + 1 end
	for _, id in ipairs({ 6, 10, 13, 14, 15, 16 }) do
		H.check((ids[id] or 0) > 0, "Stage 7 Extra executes EX id " .. id)
	end
	H.eq(sim.stageResultsFinished, 0, "Stage 7 auto-advanced dialogue skips STAGERESULTS")
end

-- Play window switching to Stage 7 / Extra (page-3 spellcard text, face12c +
-- eff07 reload on msg 0, Extra difficulty labels, stage7.ogg BGM, 128 power).
H.check(Play.SetStage(7), "SetStage(7) succeeds")
H.eq(Play.GetStage(), 7, "active stage is 7")
H.check(Play.Open(), "play window opens for Stage 7")
H.eq(Play._GetOverlayTitle(), "STAGE 7  -  SISTER OF SCARLET", "Stage 7 menu title")
H.contains(Play._GetOverlayDesc(), "Extra difficulty  -  ReimuA", "Stage 7 menu shows Extra difficulty")
H.eq(Play._GetHud().title:GetText(), "STAGE 7", "Stage 7 HUD label")
H.eq(Play._GetHud().sub:GetText(), "Extra  -  ReimuA", "Stage 7 HUD difficulty label")
H.eq(Play._GetStageLabel(), "Stage 7 of 7  -  Sister of Scarlet", "Stage 7 selector label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 7 starts playing")
local psim = Play._GetSim()
H.eq(psim.stageId, 7, "Stage 7 play sim stage id")
H.eq(psim.difficulty, 4, "Stage 7 play sim uses Extra difficulty")
H.eq(#psim.timeline, 351, "Stage 7 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 70, "Stage 7 ECL subs loaded in play window")
H.eq(psim.power, 128, "Stage 7 practice-start power 128")
H.eq(M.music.playing, s7.audio.stage.path, "Stage 7 stage theme starts")
H.contains(M.music.playing, "stage7.ogg", "Stage 7 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 900 end, 20)
H.eq(psim.timelineTime >= 900, true, "Stage 7 play window advances")
H.eq(psim:FirstError(), nil, "Stage 7 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 7 player drawn")
H.check(st.playerBullets > 0, "Stage 7 player shots drawn")
local sawEnemyBullets = false
for _ = 1, 600 do
	env.step(1 / 60)
	if (Play._GetRenderStats().enemyBullets or 0) > 0 then sawEnemyBullets = true; break end
end
H.check(sawEnemyBullets, "Stage 7 enemy bullets drawn during window")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 7 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 7 bullet templates built")

-- Stage 7 script 2 (mid-stage dialogue) uses page-2 cells and face_stage_a.
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 2
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 7 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 7 script 2 dialogue line loaded")
H.check(dstate.lines[1].text:find("なによ", 1, true) ~= nil, "Stage 7 script 2 text decoded")
H.eq(dstate.lines[1].cell and s7.dialogue.textCells[dstate.lines[1].cell].page, 2, "Stage 7 script 2 cell is on page 2")
H.check(dstate.portraits[2] ~= nil and dstate.portraits[2].fileKey == "face_stage_a",
	"Stage 7 script 2 uses face_stage_a before msg 0")
H.eq(vis.faceAKey, "face_stage_a", "face A not swapped before msg 0")
psim.msgActive = false
env.step(1 / 60)

-- msg 0 reloads face12c into face A and eff07 into effects; both persist.
psim.msgActive = true
psim.msgScript = 0
for _ = 1, 75 do env.step(1 / 60) end
dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 7 script 0 dialogue line loaded")
H.check(dstate.lines[1].text:find("今日はいつにもまして", 1, true) ~= nil, "Stage 7 script 0 text decoded")
H.eq(dstate.lines[1].cell and s7.dialogue.textCells[dstate.lines[1].cell].page, 2, "Stage 7 script 0 cell is on page 2")
H.eq(vis.faceAKey, "face_stage_alt_a", "msg 0 switches stage face A to face12c")
H.eq(vis.effectsKey, "effects_alt", "msg 0 switches effects to eff07")
psim.msgActive = false
env.step(1 / 60)

-- Stage 7 script 1 (post-boss dialogue) draws the reloaded face12c sprite 0.
psim.msgActive = true
psim.msgScript = 1
local sawAltFace = false
for _ = 1, 120 do
	env.step(1 / 60)
	local d = vis.dialogue
	local vm = d and d.portraits and d.portraits[2]
	if vm and vm.fileKey == "face_stage_alt_a" and vm.spriteId == 0 then
		sawAltFace = true
		break
	end
end
H.check(sawAltFace, "Stage 7 script 1 reaches face_stage_alt_a (face12c sprite 0)")
psim.msgActive = false
env.step(1 / 60)

-- Stage 7 spellcard names are page-3 cells; after msg 0 the portrait uses
-- face_stage_alt_a sprite 0 and the declaration cloud tiles fx_cloud_alt.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
local spell = s7.spellcardNames[1]
local rawName = string.char(unpack(spell.bytes))
psim:showSpellcard(fakeEnemy, spell.sprite, spell.id, rawName)
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 7 spellcard name cell selected")
H.eq(vis.spellNameCellId, spell.cell, "Stage 7 spellcard name cell id")
H.eq(vis.spellNameCell.page, 3, "Stage 7 spellcard name cell is on text page 3")
H.check(st.spellName == true, "Stage 7 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 7 spellcard portrait drawn")
H.check(st.spellBackground == true, "Stage 7 spellcard cloud background drawn")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.fileKey, "face_stage_alt_a", "Stage 7 spellcard 1 portrait sheet (face12c)")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.spriteId, 0, "Stage 7 spellcard 1 portrait sprite")
local text3Shown, cloudAltShown = false, false
for _, tex in ipairs(M.Textures()) do
	if tex.path and tex.visible then
		if tex.path:find("text3%.tga$") then text3Shown = true end
		if tex.path:find("stage7_fx_cloud_alt%.tga$") then cloudAltShown = true end
	end
end
H.check(text3Shown, "Stage 7 draws from the third text atlas page (text3.tga)")
H.check(cloudAltShown, "Stage 7 draws the eff07 cloud (fx_cloud_alt sheet)")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)
Play.Close()

-- Slash commands list all 7 stages.
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 7)") ~= nil, "stage list includes 7")
env.command("/fptplay 7")
H.check(Play.IsShown() and Play._GetStageId() == 7, "/fptplay 7 opens Stage 7")
Play.Close()

H.finish("stage7")
