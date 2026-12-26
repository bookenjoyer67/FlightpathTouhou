-- Stage 4 data/runtime slice: EX instructions, f32/slot parity and play window.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage4 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[4] ~= nil, "pack contains Stage 4")
local s4 = D.stages[4]
local Sim, Combat = T.StageSim, T.Combat

local function runStage4(difficulty, ticks)
	local sim = Sim.New(s4.ecl, {
		difficulty = difficulty, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s4.anmFiles, playerPower = 128,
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

local simN, combatN, clearN = runStage4(1, 23000)
H.eq(simN.tick, 23000, "Stage 4 Normal runs 23000 ticks")
H.eq(#simN.errors, 0, "Stage 4 Normal has no simulation errors")
H.check(clearN > 0 and clearN <= 23000, "Stage 4 Normal clears by tick 23000")
H.eq(#simN.warnings, 0, "Stage 4 Normal has no deferred warnings")
H.eq(simN.spellcardCount, 4, "Stage 4 Normal runs boss spellcards")
H.check(#simN.exInsCalls > 0, "Stage 4 EX instructions executed")
H.check(combatN:StageClearReady(), "Stage 4 Normal clear-ready")

for _, diff in ipairs({ 0, 2, 3 }) do
	local sim = runStage4(diff, 6000)
	H.eq(#sim.errors, 0, "Stage 4 difficulty " .. diff .. " has no errors")
	H.eq(sim.tick, 6000, "Stage 4 difficulty " .. diff .. " reaches tick 6000")
end

-- Play window switching to Stage 4.
H.check(Play.SetStage(4), "SetStage(4) succeeds")
H.eq(Play.GetStage(), 4, "active stage is 4")
H.check(Play.Open(), "play window opens for Stage 4")
H.eq(Play._GetOverlayTitle(), "STAGE 4  -  SAVE THE MIND.", "Stage 4 menu title")
H.eq(Play._GetHud().title:GetText(), "STAGE 4", "Stage 4 HUD label")
H.eq(Play._GetStageLabel(), "Stage 4 of 7  -  Save the mind.", "Stage 4 selector label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 4 starts playing")
local psim = Play._GetSim()
H.eq(#psim.timeline, 404, "Stage 4 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 61, "Stage 4 ECL subs loaded in play window")
H.eq(psim.power, 128, "Stage 4 practice-start power 128")
H.eq(M.music.playing, s4.audio.stage.path, "Stage 4 stage theme starts")
H.contains(M.music.playing, "stage4.ogg", "Stage 4 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 900 end, 15)
H.eq(psim.timelineTime >= 900, true, "Stage 4 play window advances")
H.eq(psim:FirstError(), nil, "Stage 4 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 4 player drawn")
H.check(st.playerBullets > 0, "Stage 4 player shots drawn")
local sawEnemyBullets = false
for _ = 1, 120 do
	env.step(1 / 60)
	if (Play._GetRenderStats().enemyBullets or 0) > 0 then sawEnemyBullets = true; break end
end
H.check(sawEnemyBullets, "Stage 4 enemy bullets drawn during window")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 4 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 4 bullet templates built")

-- Stage 4 real dialogue (msg4 script 0) and spellcard name/portrait.
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 0
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 4 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 4 dialogue line loaded")
H.check((dstate.portraits[1] and dstate.portraits[1].visible)
	or (dstate.portraits[2] and dstate.portraits[2].visible), "Stage 4 portrait active")
psim.msgActive = false
env.step(1 / 60)

local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
local spell = s4.spellcardNames[1]
local rawName = string.char(unpack(spell.bytes))
psim:showSpellcard(fakeEnemy, spell.sprite, spell.id, rawName)
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 4 spellcard name cell selected")
H.check(st.spellName == true, "Stage 4 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 4 spellcard portrait drawn")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)
Play.Close()

-- Slash commands list Stage 4.
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 4)") ~= nil, "stage list includes 4")
env.command("/fptplay 4")
H.check(Play.IsShown() and Play._GetStageId() == 4, "/fptplay 4 opens Stage 4")
Play.Close()

H.finish("stage4")
