-- Stage 2 data/runtime slice: headless simulation, collisions and play window.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage2 (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
local D = FlightpathTouhouData
H.check(D ~= nil and D.stages ~= nil and D.stages[2] ~= nil, "pack contains Stage 2")
local s2 = D.stages[2]
local Sim, Combat = T.StageSim, T.Combat

-- Headless Stage 2 Normal smoke: deterministic counts, combat, 0 errors.
-- Stage 2 is the stage that uses EX ids 0 and 1 (Cirno bullet freeze/accel
-- and random-area bullet bursts), so these goldens include their effects.
local function runStage2(difficulty, ticks)
	local sim = Sim.New(s2.ecl, {
		difficulty = difficulty, seed = 0x1234, autoAdvanceDialogue = true,
		playerX = 192, playerY = 384, anmFiles = s2.anmFiles,
		playerPower = (difficulty >= 0 and 64 or 0),
	})
	local c = Combat.Attach(sim, { lives = 3, bombs = 3, power = 64 })
	c.godMode = true
	local clearAt = 0
	for _ = 1, ticks do
		sim.input = { shoot = true }
		sim:Step()
		if clearAt == 0 and c:StageClearReady() then clearAt = sim.tick end
	end
	return sim, c, clearAt
end

local simN, combatN, clearN = runStage2(1, 17000)
H.eq(simN.tick, 17000, "Stage 2 Normal runs 17000 ticks")
H.eq(simN.timelineTime, 8259, "Stage 2 Normal timeline freezes at the boss wait and dialogue waits")
H.eq(#simN.errors, 0, "Stage 2 Normal simulation errors")
H.eq(simN.spawnCount, 282, "Stage 2 Normal spawns")
H.eq(simN.bulletPatternCount, 922, "Stage 2 Normal bullet patterns")
H.eq(simN.spellcardCount, 3, "Stage 2 Normal spellcards started")
H.check(combatN:StageClearReady(), "Stage 2 Normal clear-ready by tick 17000")
H.eq(clearN, 14730, "Stage 2 Normal clears at game tick 14730")
H.eq(simN.dialogueReads and #simN.dialogueReads or 0, 2, "Stage 2 dialogue reads")
local idsN = {}
for _, call in ipairs(simN.exInsCalls) do idsN[call.id] = (idsN[call.id] or 0) + 1 end
H.check((idsN[0] or 0) > 0, "Stage 2 Normal executes EX id 0 (rainbow ball jank)")
H.check((idsN[1] or 0) > 0, "Stage 2 Normal executes EX id 1 (shoot at random area)")

local expectDiff = {
	[0] = { spawns = 334, patterns = 635, spells = 2, clear = 11921 },
	[2] = { spawns = 282, patterns = 828, spells = 3, clear = 14172 },
	[3] = { spawns = 331, patterns = 830, spells = 3, clear = 13968 },
}
for _, diff in ipairs({ 0, 2, 3 }) do
	local sim, c, clearAt = runStage2(diff, 16000)
	local e = expectDiff[diff]
	H.eq(#sim.errors, 0, "Stage 2 difficulty " .. diff .. " has no errors")
	H.eq(sim.spawnCount, e.spawns, "Stage 2 difficulty " .. diff .. " spawn count")
	H.eq(sim.bulletPatternCount, e.patterns, "Stage 2 difficulty " .. diff .. " pattern count")
	H.eq(sim.spellcardCount, e.spells, "Stage 2 difficulty " .. diff .. " spellcards started")
	H.eq(clearAt, e.clear, "Stage 2 difficulty " .. diff .. " clear tick")
	H.eq(sim.tick, 16000, "Stage 2 difficulty " .. diff .. " reaches tick 16000")
	H.check(c:StageClearReady(), "Stage 2 difficulty " .. diff .. " clear-ready")
end

-- Play window switching to Stage 2.
local buttons = Play._GetButtons()
H.check(Play.SetStage(2), "SetStage(2) succeeds")
H.eq(Play.GetStage(), 2, "active stage is 2")
H.check(Play.Open(), "play window opens for Stage 2")
H.eq(Play._GetOverlayTitle(), "STAGE 2  -  WATER MAGUS", "Stage 2 menu title")
H.eq(Play._GetStageId(), 2, "Play reports Stage 2")
H.eq(Play._GetHud().title:GetText(), "STAGE 2", "HUD stage label")
H.contains(Play._GetStatusText(), "Stage 2 menu", "Stage 2 footer")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 2 starts playing")
local psim = Play._GetSim()
H.check(psim ~= nil, "Stage 2 sim created")
H.eq(#psim.timeline, 473, "Stage 2 ECL timeline loaded in play window")
H.eq(#psim.engine.subs, 33, "Stage 2 ECL subs loaded in play window")
H.eq(psim.power, 64, "Stage 2 practice-start power 64")
H.eq(M.music.playing, s2.audio.stage.path, "Stage 2 stage theme starts")
H.contains(M.music.playing, "stage2.ogg", "Stage 2 stage BGM path")
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.keyDown(Play._GetFrame(), "Z")
env.runUntil(function() return psim.timelineTime >= 450 end, 10)
H.eq(psim.timelineTime >= 450, true, "Stage 2 play window advances")
H.eq(psim:FirstError(), nil, "Stage 2 play window has no sim errors")
local st = Play._GetRenderStats()
H.check(st.player, "Stage 2 player drawn")
H.check(st.playerBullets > 0, "Stage 2 player shots drawn")
H.check(st.enemyBullets > 0, "Stage 2 enemy bullets drawn")
H.check(st.items >= 0, "Stage 2 item pass ran")
local vis = Play._GetVisual()
H.check(vis ~= nil and vis.bg ~= nil, "Stage 2 background runtime created")
H.check(vis.templates[0] ~= nil, "Stage 2 bullet templates built")

-- Stage 2 real dialogue script 0 uses msg2.dat lines and portraits.
env.keyUp(Play._GetFrame(), "Z")
psim.msgActive = true
psim.msgScript = 0
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 2 dialogue box shown")
local dstate = vis.dialogue
H.check(dstate ~= nil and dstate.lines[1] ~= nil, "Stage 2 dialogue line loaded")
H.check(dstate.portraits[1] ~= nil and dstate.portraits[1].visible, "Stage 2 portrait active")
psim.msgActive = false
env.step(1 / 60)

-- Stage 2 spellcard name/portrait from the shared atlas.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
psim:showSpellcard(fakeEnemy, 0, 3, "\150\233\149\132")
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(vis.spellNameCell ~= nil, "Stage 2 spellcard name cell selected")
H.check(st.spellName == true, "Stage 2 spellcard name drawn")
H.check(st.spellPortrait == true, "Stage 2 spellcard portrait drawn")
psim:endSpellcard(fakeEnemy)
env.step(1 / 60)

-- Slash commands select stages and list available ones.
env.command("/fpttouhou stage")
H.check(H.findMessage(env, "Available stages: 1, 2, 3, 4, 5, 6, 7 (current: 2)") ~= nil, "stage list command")
env.command("/fpttouhou stage 99")
H.check(H.findMessage(env, "Stage 99 is not in the local data pack. Available: 1, 2, 3, 4, 5, 6") ~= nil, "missing stage rejected")
H.eq(Play.GetStage(), 2, "rejected stage keeps current stage")
Play.Close()
Play.SetStage(1)
env.command("/fptplay 2")
H.check(Play.IsShown(), "/fptplay 2 opens Stage 2")
H.eq(Play._GetStageId(), 2, "/fptplay 2 selected Stage 2")
Play.Close()

H.finish("stage2")
