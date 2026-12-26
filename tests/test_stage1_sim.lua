-- Headless Stage 1 timeline + enemy-manager simulation (60 Hz, LuaJIT).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage1_sim (skipped: local data pack not generated)")
	return
end
probe:close()

dofile(H.ADDON_DIR .. "/src/core.lua")
dofile(H.ADDON_DIR .. "/src/ecl.lua")
dofile(H.ADDON_DIR .. "/src/stage1_sim.lua")
dofile(H.DATA_DIR .. "/data.lua")
local Sim = FlightpathTouhou.StageSim
local Ecl = FlightpathTouhou.Ecl
local stage = FlightpathTouhouData.stage1
assert(type(Sim) == "table", "StageSim module loaded")

-- ------------------------------------------------------------------ RNG
-- Raw Rng::GetRandomU16 steps (stageInitRng=false skips the two stage-start
-- draws for EnemyManager's random-item counters).
local sim = Sim.New(stage.ecl, { difficulty = 1, seed = 0x1234, stageInitRng = false })
local expectedU16 = { 31428, 7814, 36236, 55718, 43279, 26547 }
for i = 1, #expectedU16 do
	H.eq(sim:randomU16(), expectedU16[i], "Rng::GetRandomU16 step " .. i)
end
local sim2 = Sim.New(stage.ecl, { seed = 0x1234, stageInitRng = false })
H.eq(sim2:randomU32(), 31428 * 65536 + 7814, "GetRandomU32 combines two U16 draws")
H.eq(sim2:randomInt(0), 0, "randomInt(0) returns 0")
H.eq(sim2:randomInt(100), (36236 * 65536 + 55718) % 100, "randomInt uses modulo of U32 draw")
-- Default stage init consumes 2 draws for the random-item counters, matching
-- EnemyManager::AddedCallback (GetRandomU16InRange(3), then (8)).
local init = Sim.New(stage.ecl, { seed = 0x1234 })
H.eq(init.randomItemSpawnIndex, 31428 % 3, "initial random item spawn index from RNG mod 3")
H.eq(init.randomItemTableIndex, 7814 % 8, "initial random item table index from RNG mod 8")
H.eq(init.rngGeneration, 2, "stage init consumed two RNG generations")
H.eq(init:randomU16(), 36236, "first gameplay RNG draw follows stage init draws")
H.eq(Sim.New(stage.ecl, { seed = 0x1234, rank = 0 }):rankLerpInt(24, -24), 24, "rank 0 picks min")
local rk = Sim.New(stage.ecl)
rk.rank = 16
H.eq(rk:rankLerpInt(0, 32), 16, "rank 16 is midpoint (int)")
H.eq(rk:rankLerpInt(24, -24), 0, "rank 16 lerp 24..-24 is 0")
rk.rank = 32
H.eq(rk:rankLerpInt(24, -24), -24, "rank 32 picks max")
rk.rank = 16
H.near(rk:rankLerpFloat(-0.5, 0.5), 0.0, 1e-9, "rankLerpFloat midpoint")
H.near(Sim.New(stage.ecl, { rank = 0 }):rankLerpFloat(-0.5, 0.5), -0.5, 1e-9, "rankLerpFloat rank 0")

-- ----------------------------------------------------- first timeline waves
-- Timeline: tick 128 spawns Sub0 at (60,-32) with life 8, item -1, score 300;
-- tick 144 spawns another Sub0 at (68,-32) with life 32.
local s = Sim.New(stage.ecl, { difficulty = 3, seed = 0x1234, autoAdvanceDialogue = true })
s:Run(128)
H.eq(s.timelineTime, 128, "timeline time after 128 steps")
H.eq(s.spawnCount, 0, "no spawns before tick 128")
H.eq(#s.enemies, 0, "no enemies before tick 128")
H.eq(#s.errors, 0, "no errors before tick 128")
s:Step()
H.eq(s.timelineTime, 129, "timeline time after tick 128")
H.eq(s.spawnCount, 1, "first enemy wave spawned at tick 128")
H.eq(#s.enemies, 1, "one active enemy")
local e = s.enemies[1]
H.eq(e.subId, 0, "first wave uses Sub0")
H.eq(type(e.position.x), "number", "enemy has numeric position")
H.near(e.position.x, 60, 1e-4, "first enemy x = 60")
H.near(e.position.y, -30, 1e-4, "first enemy moved from -32 by axis speed 2 in its spawn tick")
H.eq(e.life, 8, "first enemy life 8")
H.eq(e.maxLife, 8, "first enemy max life 8")
H.eq(e.itemDrop, -1, "first enemy itemDrop -1")
H.eq(e.score, 300, "first enemy score 300")
H.eq(e.itemDrop == -1, true, "itemDrop signed -1")
H.eq(e.flags.isInteractable, true, "template sets isInteractable")
H.eq(e.flags.hasContactHitbox, true, "template sets hasContactHitbox")
H.near(e.hitboxSize.x, 28, 1e-6, "Sub0 ECL sets hitbox x 28")
H.near(e.axisSpeed.y, 2.0, 1e-6, "Sub0 banks upward axis speed")
H.eq(e.currentContext.subId, 0, "still in Sub0")
H.eq(e.currentContext.time, 2, "initial RunEcl + manager tick advanced context to time 2")
H.eq(e.phaseTimer, 1, "phase timer incremented once by manager tick")
H.eq(e.flags.mirrored, false, "normal wave is not mirrored")
H.eq(e.anmMain, 0, "Sub0 anm_at main recorded")

s:Run(16)
H.eq(s.timelineTime, 145, "time 145")
H.eq(s.spawnCount, 2, "second wave at tick 144")
H.eq(s.enemies[2].subId, 0, "second wave Sub0")
H.near(s.enemies[2].position.x, 68, 1e-4, "second enemy x 68")
H.eq(s.enemies[2].life, 32, "second enemy life 32")
H.near(s.enemies[1].position.y, 2, 1e-4, "first enemy continued upward to y=2")
H.eq(#s.errors, 0, "no errors in first waves")

-- ------------------------------------------------- full normal simulation
-- No player damage is applied, so bosses leave via their timer callbacks. The
-- whole timeline plus both Cirno spellcards completes by tick 15241.
local full = Sim.New(stage.ecl, { difficulty = 1, seed = 0x1234, autoAdvanceDialogue = true })
local firstSpellTick
for tick = 0, 19999 do
	full:Step()
	if full.spellcardCount > 0 and not firstSpellTick then firstSpellTick = tick end
end
H.eq(full:FirstError(), nil, "full Normal simulation has no VM/runtime errors")
H.eq(#full.errors, 0, "error list empty")
H.eq(full.timelineIndex, #stage.ecl.timeline + 1, "timeline fully consumed")
H.eq(full.timelineTime, 10040, "timeline time freezes during the boss wait and dialogue waits")
H.eq(full.tick, 20000, "step counter")
H.eq(firstSpellTick, 7381, "first spellcard starts at tick 7381")

-- Spawns: 224 timeline enemy-wave entries, 37 skipped while a boss is present.
H.eq(full.timelineOps[0], 103, "timeline processed 103 normal waves")
H.eq(full.timelineOps[2], 102, "timeline processed 102 mirrored waves")
H.eq(full.timelineOps[4], 10, "timeline processed 10 random waves")
H.eq(full.timelineOps[6], 9, "timeline processed 9 mirrored random waves")
H.eq(full.timelineOps[8], 2, "timeline processed 2 dialogue cues")
H.eq(full.timelineOps[9], 3, "timeline processed 3 dialogue waits")
H.eq(full.timelineOps[10], 1, "timeline processed 1 boss interrupt")
H.eq(full.timelineOps[12], 1, "timeline processed 1 boss wait")
H.eq(full.timelineOps[11], nil, "no timeline player-power opcode in Stage 1")
H.eq(full.spawnCount, 187, "187 enemies actually spawned")
H.eq(full.spawnsBySub[0], 114, "114 Sub0 enemies")
H.eq(full.spawnsBySub[1], 28, "28 Sub1 enemies")
H.eq(full.spawnsBySub[2], 19, "19 Sub2 enemies")
H.eq(full.spawnsBySub[3], 24, "24 Sub3 enemies")
H.eq(full.spawnsBySub[8], 1, "one midboss Sub8")
H.eq(full.spawnsBySub[10], 1, "one final boss Sub10")
H.eq(full.despawnCount, 187, "all 187 enemies eventually despawned")
H.eq(#full.enemies, 0, "no enemies left at tick 20000")
H.eq(full.bossPresent, false, "no boss present at tick 20000")
H.eq(full.bulletPatternCount, 889, "Normal bullet-pattern spawn count")
H.eq(#full.bulletPatterns, 889, "recorded bullet-pattern list matches count")
H.eq(#full.sounds, 538, "sound hook count")
H.eq(full.laserCount, 18, "laser count")
H.eq(#full.lasers, 18, "recorded lasers")
H.eq(full.bulletCancelCount, 4, "spellcard cancels counted")
H.eq(full.spellcardCount, 2, "two spellcards started")
H.eq(full.spellcardEndCount, 2, "two spellcards ended")
H.eq(full.spellcardActive, false, "no spellcard active at the end")
H.eq(full.timerCallbackCount, 5, "five timer callbacks (midboss + boss phases)")
H.eq(full.lifeCallbackCount, 0, "no life callbacks without player damage")
H.eq(#full.dialogueReads, 2, "two dialogue scripts read")
H.eq(full.dialogueReads[1].gameTick, 5278, "first dialogue read game tick")
H.eq(full.dialogueReads[1].script, 0, "first dialogue script id 0")
H.eq(full.dialogueReads[2].gameTick, 15242, "second dialogue read game tick after boss wait")
H.eq(full.dialogueReads[2].tick, 5282, "second dialogue read timeline time")
H.eq(full.dialogueReads[2].script, 1, "second dialogue script id 1")
H.eq(full.msgAdvances, 2, "two waits auto-advanced")
H.eq(full.powerChanges, 0, "timeline boss-wait entry is not a player power change")
H.eq(full.playerPower, 0, "player power remains the initial value")
H.eq(#full.bossSetEvents, 2, "boss set twice (midboss + final boss)")
H.eq(#full.bossLifeCounts, 3, "three BOSS_SET_LIFE_COUNT calls recorded")
H.eq(full.bossLifeCounts[1].count, 0, "midboss BOSS_SET_LIFE_COUNT 0 at spawn")
H.eq(full.bossLifeCounts[1].gameTick, 2008, "midboss life-count call tick")
H.eq(full.bossLifeCounts[2].count, 1, "final boss BOSS_SET_LIFE_COUNT 1 at spawn")
H.eq(full.bossLifeCounts[2].gameTick, 5279, "final boss life-count call game tick")
H.eq(full.bossLifeCounts[3].gameTick, 8881, "phase reset life-count call game tick")
H.eq(full.bossLifeCounts[3].count, 0, "phase script resets BOSS_SET_LIFE_COUNT to 0")
H.check(#full.events >= 14, "event log populated, got " .. #full.events)

-- Key event ordering and ticks.
local byType = {}
for _, ev in ipairs(full.events) do
	byType[ev.type] = byType[ev.type] or {}
	table.insert(byType[ev.type], ev)
end
H.eq(#byType.spellcard_start, 2, "two spellcard start events")
H.eq(byType.spellcard_start[1].gameTick, 7381, "spell 1 starts 7381")
H.eq(byType.spellcard_start[1].id, 1, "spell 1 id 1")
H.check(#byType.spellcard_start[1].name > 0, "spell 1 name captured")
H.eq(byType.spellcard_start[2].gameTick, 10681, "spell 2 starts 10681")
H.eq(byType.spellcard_start[2].id, 2, "spell 2 id 2")
H.check(#byType.spellcard_start[2].name > 0, "spell 2 name captured")
H.eq(#byType.spellcard_end, 2, "two spellcard end events")
H.eq(byType.spellcard_end[1].gameTick, 8881, "spell 1 ends 8881")
H.eq(byType.spellcard_end[2].gameTick, 12241, "spell 2 ends 12241")
H.eq(byType.boss_set[1].gameTick, 2008, "midboss set at 2008")
H.eq(byType.boss_set[1].enemy.subId, 8, "midboss is Sub8")
H.eq(byType.boss_despawn[1].gameTick, 3499, "midboss despawns at 3499")
H.eq(byType.boss_set[2].gameTick, 5279, "final boss set at 5279")
H.eq(byType.boss_set[2].enemy.subId, 10, "final boss is Sub10")
H.eq(byType.boss_interrupt[1].gameTick, 5281, "boss interrupt at 5281")
H.eq(byType.boss_interrupt[1].bossId, 0, "boss interrupt index 0")
H.eq(byType.boss_interrupt[1].interrupt, 0, "boss interrupt 0")
H.eq(byType.boss_despawn[2].gameTick, 15241, "final boss times out and despawns at 15241")

-- Recorded bullet patterns carry usable fields.
local firstPattern = full.bulletPatterns[1]
H.check(firstPattern.tick ~= nil and firstPattern.owner ~= nil, "pattern has tick/owner")
H.check(type(firstPattern.sprite) == "number" and type(firstPattern.count1) == "number", "pattern has fields")
H.check(firstPattern.x ~= nil and firstPattern.y ~= nil, "pattern has position")
H.eq(type(firstPattern.exInts), "table", "pattern has exInts")
H.eq(type(firstPattern.exFloats), "table", "pattern has exFloats")

-- ------------------------------------------------------ dialogue blocking
local d = Sim.New(stage.ecl, { difficulty = 1, seed = 0x1234, autoAdvanceDialogue = false })
d:Run(5279) -- processes MSG_READ at 5278; timelineTime is now 5279
H.eq(d.timelineTime, 5279, "blocking dialogue: time reaches 5279")
H.eq(d.msgActive, true, "message active after MSG_READ")
H.eq(#d.dialogueReads, 1, "one dialogue read")
H.eq(d.dialogueReads[1].gameTick, 5278, "dialogue read at game tick 5278")
local waitEntry = d.timeline[d.timelineIndex]
H.eq(waitEntry.op, 9, "timeline is parked on MSG_WAIT")
H.eq(waitEntry.time, 5279, "MSG_WAIT at time 5279")
H.eq(d.bossPresent, false, "boss entry after the wait has not executed yet")
local beforeIndex, beforeBossSet = d.timelineIndex, #d.bossSetEvents
d:Run(10)
H.eq(d.timelineTime, 5279, "timeline stays at 5279 while dialogue is active")
H.eq(d.timelineIndex, beforeIndex, "timeline index does not advance while blocked")
H.eq(d.msgActive, true, "message still active")
H.eq(d.msgAdvances, 0, "no automatic advance")
H.eq(d.spawnsBySub[10], nil, "boss not spawned while blocked")
-- Finish the dialogue (as if the player pressed skip), then the same time slot
-- continues to the boss spawn entry.
d.msgActive = false
d.msgAdvances = d.msgAdvances + 1
d:Step()
H.eq(d.timelineTime, 5280, "timeline advances after dialogue is dismissed")
H.check(d.timelineIndex > beforeIndex, "timeline moved past wait and boss entries")
H.eq(d.spawnsBySub[10], 1, "final boss spawned once dialogue is dismissed")
H.eq(d.bossPresent, true, "boss present after entry")
H.eq(#d.bossSetEvents, beforeBossSet + 1, "boss set event emitted")

-- ------------------------------------------------------ all main difficulties
local stats = {}
for diff = 0, 3 do
	local ds = Sim.New(stage.ecl, { difficulty = diff, seed = 0x1234, autoAdvanceDialogue = true })
	ds:Run(17000)
	H.eq(#ds.errors, 0, "difficulty " .. diff .. " has no errors (" .. tostring(ds:FirstError()) .. ")")
	H.eq(ds.timelineIndex, #stage.ecl.timeline + 1, "difficulty " .. diff .. " consumes timeline")
	H.eq(ds.spawnCount, 187, "difficulty " .. diff .. " spawns 187 enemies")
	H.eq(ds.spellcardCount, 2, "difficulty " .. diff .. " runs two spellcards")
	H.eq(#ds.enemies, 0, "difficulty " .. diff .. " clears all enemies by 17000")
	stats[diff] = ds
end
H.check(stats[3].bulletPatternCount > stats[1].bulletPatternCount,
	"Lunatic produces more bullet patterns than Normal (" .. stats[3].bulletPatternCount .. " vs " .. stats[1].bulletPatternCount .. ")")
H.check(stats[1].bulletPatternCount > stats[0].bulletPatternCount,
	"Normal produces more bullet patterns than Easy")
H.eq(stats[1].bulletPatternCount, 889, "Normal pattern count remains deterministic")

-- Callback path via timer is covered by the full run; verify a fresh sim with a
-- different seed still runs cleanly (RNG-driven random waves differ).
local alt = Sim.New(stage.ecl, { difficulty = 1, seed = 0xBEEF, autoAdvanceDialogue = true })
alt:Run(17000)
H.eq(#alt.errors, 0, "alternate seed run has no errors")
H.eq(alt.spawnCount, 187, "alternate seed still spawns 187 enemies")
H.eq(alt.spellcardCount, 2, "alternate seed still reaches both spellcards")

-- Packaged self-test (also used by /fpttouhou simtest and the UI button).
local selfOk, selfMsg = Sim.SelfTest(stage.ecl)
H.check(selfOk, "Sim.SelfTest passed: " .. tostring(selfMsg))
H.contains(selfMsg, "187 spawns", "sim self-test mentions spawns")
H.contains(selfMsg, "889 bullet patterns", "sim self-test mentions patterns")
H.contains(selfMsg, "spellcards at 7381/10681", "sim self-test mentions spellcard ticks")
H.contains(selfMsg, "final boss leaves at 15241", "sim self-test mentions boss timeout")
H.contains(selfMsg, "0 errors", "sim self-test mentions zero errors")

H.finish("stage1_sim")
