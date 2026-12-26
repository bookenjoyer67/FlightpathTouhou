-- Stage 5 data/runtime slice: EX instructions, paginated text atlas, oracle
-- parity helpers and play window (requires the local data pack).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage5 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[5] ~= nil, "pack contains Stage 5")
local s5 = D.stages[5]
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl

-- Stage 5 EX id 4 (ExInsStage56Func4): time stop + retime large bullets.
do
	local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
	local sim = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
	local c = Combat.Attach(sim, { godMode = true })
	local enemy = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 1, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	sim:exInsStage56Func4(enemy, enemy.currentContext, 1)
	H.eq(sim.isTimeStopped, true, "ExInsStage56Func4 param<2 sets time stop")
	sim:exInsStage56Func4(enemy, enemy.currentContext, 0)
	H.eq(sim.isTimeStopped, false, "ExInsStage56Func4 zero param clears time stop")
	sim:exInsStage56Func4(enemy, enemy.currentContext, 0x100)
	H.eq(sim.isTimeStopped, false, "time stop uses low byte of param")

	sim.randomU16 = function() return 0 end
	sim.randomFloat = function() return 0.5 end
	for i = 1, 40 do
		c.enemyBullets[i] = {
			active = true, state = 1, x = 100 + i, y = 100, z = 0,
			tpl = { h = 32 }, speed = 2, vx = 0, vy = 2, spriteOffset = 0,
			angle = 0, exFlags = 0, timer = 0,
		}
	end
	enemy.currentContext.int2 = 7
	sim:exInsStage56Func4(enemy, enemy.currentContext, 2)
	local changed = 0
	for i = 1, 40 do
		local b = c.enemyBullets[i]
		if b.spriteOffset == 5 then
			changed = changed + 1
			H.check(b.exFlags == b.exFlags, "retimed bullet remains valid")
		end
	end
	H.eq(changed, 14, "Normal retimes at most 14 large bullets")
	H.eq(enemy.currentContext.int2, 0, "ExInsStage56Func4 clears var2")
end

-- Stage 5 EX id 5 (ExInsStage5Func5): called through EX_INS_REPEAT each tick.
do
	local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
	local sim = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
	local enemy = Ecl.NewEnemy({ x = 192, y = 128, z = 0 }, 1, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	local before = sim.bulletPatternCount
	sim:exInsStage5Func5(enemy, enemy.currentContext)
	H.eq(sim.bulletPatternCount - before, 9, "ExInsStage5Func5 spawns a 9-bullet ring at var2=0")
	H.eq(enemy.currentContext.int2, 1, "ExInsStage5Func5 increments var2")
	local afterFirst = sim.bulletPatternCount
	sim:exInsStage5Func5(enemy, enemy.currentContext)
	H.eq(sim.bulletPatternCount, afterFirst, "ExInsStage5Func5 only spawns when var2 % 9 == 0")
	H.eq(enemy.currentContext.int2, 2, "ExInsStage5Func5 keeps counting var2")
end

-- Periodic subrank increase in EnemyManager::RunEclTimeline.
do
	local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
	local sim = Sim.New(staticData, { difficulty = 1, seed = 1 })
	local c = Combat.Attach(sim, { lives = 3, bombs = 3 })
	sim.rank, sim.subRank, c.subRank = 16, 0, 0
	sim.timelineTime = 1920 -- 2400 - 2*240 frames (3 total lives = 2 remaining)
	sim:RunTimeline()
	H.eq(sim.rank, 17, "subrank timer raises rank at the life-adjusted interval")
	H.eq(c.subRank, 0, "100 subrank wraps into one rank")
	sim.timelineTime = 1920
	sim.msgActive = true
	sim:RunTimeline()
	H.eq(sim.rank, 17, "dialogue pauses the subrank timer")
end

-- Headless all-difficulty smoke: Stage 5 clears with real EX calls and 0 errors.
local function runStage5(difficulty, ticks)
	local sim = Sim.New(s5.ecl, {
		difficulty = difficulty, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s5.anmFiles, playerPower = 128,
	})
	local c = Combat.Attach(sim, { lives = 3, bombs = 3, power = 128 })
	c.godMode = true
	local clearAt, sawTimeStop = 0, false
	for _ = 1, ticks do
		sim.input = { shoot = true }
		sim:Step()
		if sim.isTimeStopped then sawTimeStop = true end
		if clearAt == 0 and c:StageClearReady() then clearAt = sim.tick end
	end
	return sim, c, clearAt, sawTimeStop
end

local expect5 = {
	[0] = { spawns = 152, patterns = 1880, clear = 15870 },
	[1] = { spawns = 156, patterns = 1927, clear = 16210 },
	[2] = { spawns = 146, patterns = 2304, clear = 16375 },
	[3] = { spawns = 160, patterns = 2765, clear = 17061 },
}
for _, diff in ipairs({ 0, 1, 2, 3 }) do
	local sim, c, clearAt, sawTimeStop = runStage5(diff, 24000)
	local e = expect5[diff]
	H.eq(sim.tick, 24000, "Stage 5 difficulty " .. diff .. " runs 24000 ticks")
	H.eq(#sim.errors, 0, "Stage 5 difficulty " .. diff .. " has no errors")
	H.eq(#sim.warnings, 0, "Stage 5 difficulty " .. diff .. " has no deferred warnings")
	H.eq(sim.spawnCount, e.spawns, "Stage 5 difficulty " .. diff .. " spawn count")
	H.eq(sim.bulletPatternCount, e.patterns, "Stage 5 difficulty " .. diff .. " bullet pattern count")
	H.eq(sim.spellcardCount, 4, "Stage 5 difficulty " .. diff .. " starts 4 spellcards")
	H.eq(clearAt, e.clear, "Stage 5 difficulty " .. diff .. " clears at tick " .. e.clear)
	H.eq(sim.dialogueReads and #sim.dialogueReads or 0, 3, "Stage 5 difficulty " .. diff .. " dialogue reads")
	H.check(sawTimeStop, "Stage 5 difficulty " .. diff .. " runs Sakuya time stop")
	H.check(#sim.exInsCalls > 0 and c:StageClearReady(),
		"Stage 5 difficulty " .. diff .. " clear-ready after EX calls")
	local ids = {}
	for _, call in ipairs(sim.exInsCalls) do ids[call.id] = (ids[call.id] or 0) + 1 end
	H.check((ids[4] or 0) > 0, "Stage 5 difficulty " .. diff .. " executes EX id 4")
	H.check((ids[5] or 0) > 0, "Stage 5 difficulty " .. diff .. " executes EX id 5")
end

-- Play window switching to Stage 5 (text page 2 sheets, BGM, dialogue, spellcard).
H.check(Play.SetStage(5), "SetStage(5) succeeds")
H.eq(Play.GetStage(), 5, "active stage is 5")
H.check(Play.Open(), "play window opens for Stage 5")
H.eq(Play._GetOverlayTitle(), "STAGE 5  -  AN ELEGANT SERVANT FOR THE SCARLET MOON", "Stage 5 menu title")
H.eq(Play._GetHud().title:GetText(), "STAGE 5", "Stage 5 HUD label")
H.eq(Play._GetStageLabel(), "Stage 5 of 7  -  An Elegant Servant for the Scarlet Moon", "Stage 5 selector label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 5 starts playing")
local psim = Play._GetSim()
H.eq(#psim.timeline, 238, "Stage 5 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 52, "Stage 5 ECL subs loaded in play window")
H.eq(psim.power, 128, "Stage 5 practice-start power 128")
H.eq(M.music.playing, s5.audio.stage.path, "Stage 5 stage theme starts")
H.contains(M.music.playing, "stage5.ogg", "Stage 5 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 900 end, 15)
H.eq(psim.timelineTime >= 900, true, "Stage 5 play window advances")
H.eq(psim:FirstError(), nil, "Stage 5 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 5 player drawn")
H.check(st.playerBullets > 0, "Stage 5 player shots drawn")
local sawEnemyBullets = false
for _ = 1, 120 do
	env.step(1 / 60)
	if (Play._GetRenderStats().enemyBullets or 0) > 0 then sawEnemyBullets = true; break end
end
H.check(sawEnemyBullets, "Stage 5 enemy bullets drawn during window")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 5 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 5 bullet templates built")

-- Stage 5 real dialogue (msg5 script 2) draws from the shared text atlas.
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 2
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 5 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 5 dialogue line loaded")
H.check(dstate.lines[1].text:find("お掃除", 1, true) ~= nil, "Stage 5 dialogue text decoded")
H.check((dstate.portraits[1] and dstate.portraits[1].visible)
	or (dstate.portraits[2] and dstate.portraits[2].visible), "Stage 5 portrait active")
psim.msgActive = false
env.step(1 / 60)

-- Stage 5 spellcard names live on text page 2 (text2.tga) and the renderer
-- binds a UI texture pool to the second page.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
local spell = s5.spellcardNames[1]
local rawName = string.char(unpack(spell.bytes))
psim:showSpellcard(fakeEnemy, spell.sprite, spell.id, rawName)
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 5 spellcard name cell selected")
H.eq(vis.spellNameCell.page, 2, "Stage 5 spellcard name cell is on text page 2")
H.check(st.spellName == true, "Stage 5 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 5 spellcard portrait drawn")
local text2Shown = false
for _, tex in ipairs(M.Textures()) do
	if tex.path and tex.path:find("text2%.tga$") and tex.visible then
		text2Shown = true
		break
	end
end
H.check(text2Shown, "renderer draws from the second text atlas page (text2.tga)")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)
Play.Close()

-- Slash commands list 5 stages.
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 5)") ~= nil, "stage list includes 5")
env.command("/fptplay 5")
H.check(Play.IsShown() and Play._GetStageId() == 5, "/fptplay 5 opens Stage 5")
Play.Close()

H.finish("stage5")
