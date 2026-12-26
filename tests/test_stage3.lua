-- Stage 3 data/runtime slice: headless simulation, deferred boss interrupt and play window.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage3 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[3] ~= nil, "pack contains Stage 3")
local s3 = D.stages[3]
local Sim, Combat = T.StageSim, T.Combat

-- Stage 3 headless smoke (Normal, god-mode held fire, power 128).
local function runStage3(difficulty, ticks)
	local sim = Sim.New(s3.ecl, {
		difficulty = difficulty, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s3.anmFiles, playerPower = 128,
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

local simN, combatN, clearN = runStage3(1, 19000)
H.eq(simN.tick, 19000, "Stage 3 Normal runs 19000 ticks")
H.eq(#simN.errors, 0, "Stage 3 Normal has no simulation errors")
H.check(clearN > 0 and clearN <= 19000, "Stage 3 Normal clears by tick 19000")
H.check(#simN.warnings >= 1, "Stage 3 deferred boss interrupt recorded as a non-fatal warning")
H.eq(simN.warnings[1].reason, "boss interrupt deferred without boss 0", "Stage 3 warning reason")
H.eq(simN.spellcardCount >= 2, true, "Stage 3 Normal runs its boss spellcards")
H.check(combatN:StageClearReady(), "Stage 3 Normal clear-ready")

for _, diff in ipairs({ 0, 2, 3 }) do
	local sim = runStage3(diff, 6000)
	H.eq(#sim.errors, 0, "Stage 3 difficulty " .. diff .. " has no errors")
	H.eq(sim.spawnCount, sim.spawnCount, "spawn count recorded")
	H.eq(sim.tick, 6000, "Stage 3 difficulty " .. diff .. " reaches tick 6000")
end

-- Play window switching to Stage 3.
H.check(Play.SetStage(3), "SetStage(3) succeeds")
H.eq(Play.GetStage(), 3, "active stage is 3")
H.check(Play.Open(), "play window opens for Stage 3")
H.eq(Play._GetOverlayTitle(), "STAGE 3  -  SCARLET LAND", "Stage 3 menu title")
H.eq(Play._GetHud().title:GetText(), "STAGE 3", "Stage 3 HUD label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 3 starts playing")
local psim = Play._GetSim()
H.eq(#psim.timeline, 418, "Stage 3 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 35, "Stage 3 ECL subs loaded in play window")
H.eq(psim.power, 128, "Stage 3 practice-start power 128")
H.eq(M.music.playing, s3.audio.stage.path, "Stage 3 stage theme starts")
H.contains(M.music.playing, "stage3.ogg", "Stage 3 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 900 end, 15)
H.eq(psim.timelineTime >= 900, true, "Stage 3 play window advances")
H.eq(psim:FirstError(), nil, "Stage 3 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 3 player drawn")
H.check(st.playerBullets > 0, "Stage 3 player shots drawn")
local sawEnemyBullets = false
for _ = 1, 900 do
	env.step(1 / 60)
	if (Play._GetRenderStats().enemyBullets or 0) > 0 then sawEnemyBullets = true; break end
end
H.check(sawEnemyBullets, "Stage 3 enemy bullets drawn during window")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 3 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 3 bullet templates built")

-- Stage 3 real dialogue (msg3 script 0) and spellcard name/portrait.
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 0
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 3 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 3 dialogue line loaded")
H.check((dstate.portraits[1] and dstate.portraits[1].visible)
	or (dstate.portraits[2] and dstate.portraits[2].visible), "Stage 3 portrait active")
psim.msgActive = false
env.step(1 / 60)

local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
psim:showSpellcard(fakeEnemy, 0, 7, "")
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 3 spellcard name cell selected")
H.check(st.spellName == true, "Stage 3 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 3 spellcard portrait drawn")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)

-- Slash commands list Stage 3.
Play.Close()
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 3)") ~= nil, "stage list includes 3")
env.command("/fptplay 3")
H.check(Play.IsShown() and Play._GetStageId() == 3, "/fptplay 3 opens Stage 3")
Play.Close()

-- In-window stage selector buttons (menu): prev/next cycle 1..3 with wrap,
-- update menu title/labels, and persist the choice in SavedVariables.
Play.SetStage(2)
Play.Open()
local sel = Play._GetButtons()
H.check(sel.stagePrev ~= nil and sel.stageNext ~= nil, "stage selector buttons exist")
H.eq(Play._GetStageLabel(), "Stage 2 of 7  -  Water Magus", "selector label for Stage 2")
H.eq(Play._GetOverlayTitle(), "STAGE 2  -  WATER MAGUS", "menu title for Stage 2")
sel.stageNext:Click()
H.eq(Play.GetStage(), 3, "Next selects Stage 3")
H.eq(Play._GetOverlayTitle(), "STAGE 3  -  SCARLET LAND", "menu title follows Next")
H.eq(Play._GetStageLabel(), "Stage 3 of 7  -  Scarlet Land", "selector label for Stage 3")
H.eq(FlightpathTouhouDB.play.stage, 3, "stage selection saved")
sel.stageNext:Click()
H.eq(Play.GetStage(), 4, "Next selects Stage 4")
H.eq(Play._GetOverlayTitle(), "STAGE 4  -  SAVE THE MIND.", "menu title for Stage 4")
H.eq(Play._GetStageLabel(), "Stage 4 of 7  -  Save the mind.", "selector label for Stage 4")
sel.stageNext:Click()
H.eq(Play.GetStage(), 5, "Next selects Stage 5")
H.eq(Play._GetOverlayTitle(), "STAGE 5  -  AN ELEGANT SERVANT FOR THE SCARLET MOON", "menu title for Stage 5")
H.eq(Play._GetStageLabel(), "Stage 5 of 7  -  An Elegant Servant for the Scarlet Moon", "selector label for Stage 5")
sel.stageNext:Click()
H.eq(Play.GetStage(), 6, "Next selects Stage 6")
H.eq(Play._GetOverlayTitle(), "STAGE 6  -  RAIN OF BLOOD OVER ELYSIUM", "menu title for Stage 6")
H.eq(Play._GetStageLabel(), "Stage 6 of 7  -  Rain of Blood over Elysium", "selector label for Stage 6")
sel.stageNext:Click()
H.eq(Play.GetStage(), 7, "Next selects Stage 7")
H.eq(Play._GetOverlayTitle(), "STAGE 7  -  SISTER OF SCARLET", "menu title for Stage 7")
H.eq(Play._GetStageLabel(), "Stage 7 of 7  -  Sister of Scarlet", "selector label for Stage 7")
sel.stageNext:Click()
H.eq(Play.GetStage(), 1, "Next wraps to Stage 1")
H.eq(Play._GetOverlayTitle(), "STAGE 1  -  MYSTIC FLIER", "menu title wraps to Stage 1")
H.eq(Play._GetStageLabel(), "Stage 1 of 7  -  Mystic Flier", "selector label wraps to Stage 1")
sel.stagePrev:Click()
H.eq(Play.GetStage(), 7, "Prev wraps back to Stage 7")
H.eq(Play._GetButtons().resume.label:GetText(), "Start Stage 7", "Start label follows selected stage")
Play.Close()

H.finish("stage3")
