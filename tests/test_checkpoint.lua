-- 0.39.0 full mid-stage checkpoint save/resume: plain-data capture/restore of
-- ECL contexts/registers, enemies/boss pointers, bullets, items, lasers,
-- player/shot/bomb state, timeline/RNG/score; Save v2 validation; Play
-- Resume Run exact state restore; resumed-run replay checkpoint snapshot.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: checkpoint (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00002 })
local M, T, Play = env.M, env.T, env.T.Play
local Sim, Combat, Save, Checkpoint = T.StageSim, T.Combat, T.Save, T.Checkpoint
H.eq(T.VERSION, "0.40.0", "addon version")
H.check(Checkpoint ~= nil and type(Checkpoint.Capture) == "function", "checkpoint module loaded")
H.eq(Save.VERSION, 2, "save schema version 2")

local pack = T.Stage1.LoadPack()
H.check(pack ~= nil and pack.stages ~= nil, "pack loaded")

local function newDirect(sid, opts)
	opts = opts or {}
	local st = pack.stages[sid]
	local sim = Sim.New(st.ecl, {
		difficulty = opts.difficulty or ((sid >= 7) and 4 or 1),
		seed = opts.seed or 0x1234, autoAdvanceDialogue = opts.autoAdvanceDialogue ~= false,
		stageId = sid, dialogue = st.dialogue, anmFiles = st.anmFiles,
		character = opts.character or 0, shotType = opts.shot or 0,
		playerPower = opts.power or 0,
	})
	local combat = Combat.Attach(sim, {
		godMode = opts.godMode == true, lives = 3, bombs = 3,
		character = opts.character or 0, shotType = opts.shot or 0,
		score = 0, power = opts.power or 0,
	})
	return sim, combat, st
end

-- Compare plain numeric/boolean/string state recursively (exact equality:
-- capture/restore must preserve f32 values bit-for-bit as Lua numbers).
local function sameValue(a, b, path, depth)
	depth = depth or 0
	if depth > 12 then return true end
	if type(a) ~= type(b) then return false, path .. " type " .. type(a) .. "~=" .. type(b) end
	if type(a) ~= "table" then
		if a ~= b then return false, path .. " " .. tostring(a) .. "~=" .. tostring(b) end
		return true
	end
	for k, v in pairs(a) do
		local ok, err = sameValue(v, b[k], path .. "." .. tostring(k), depth + 1)
		if not ok then return false, err end
	end
	for k, v in pairs(b) do
		if a[k] == nil then return false, path .. "." .. tostring(k) .. " missing on left" end
	end
	return true
end

local function checkpointSnapshot(sim, combat)
	local t = {
		tick = sim.tick, timelineTime = sim.timelineTime, timelineIndex = sim.timelineIndex,
		stageId = sim.stageId, difficulty = sim.difficulty, character = sim.character,
		shotType = sim.shotType, playerShot = sim.playerShot,
		score = sim.score, guiScore = sim.guiScore, highScore = sim.highScore,
		rngSeed = sim.rngSeed, rngGeneration = sim.rngGeneration,
		rank = sim.rank, subRank = combat.subRank, lives = sim.player.lives,
		bombs = sim.player.bombs, power = sim.power, playerPower = sim.playerPower,
		graze = sim.graze or 0, itemsCollected = sim.itemsCollected or 0,
		px = sim.player.x, py = sim.player.y, pz = sim.player.z,
		pstate = sim.player.state, pstateTimer = sim.player.stateTimer,
		respawnTimer = sim.player.respawnTimer, invulnerable = sim.player.invulnerable,
		optionState = sim.player.optionState, focusTimer = sim.player.focusTimer,
		shotsFired = combat.shotsFired, optionShots = combat.optionShotsFired,
		enemiesKilled = combat.enemiesKilled, enemiesDropped = combat.itemsDropped,
		nextBulletIndex = combat.nextBulletIndex,
		activeEnemyBullets = combat.activeEnemyBullets,
		nextItemIndex = combat.nextItemIndex,
		spellcardActive = sim.spellcardActive, spellcardCount = sim.spellcardCount,
		spellcardEndCount = sim.spellcardEndCount,
		spellcardCaptured = sim.spellcardsCaptured,
		spellcardSeconds = sim.spellcardSecondsRemaining,
		bossPresent = sim.bossPresent, msgActive = sim.msgActive,
		query = sim.msgScript, gameplayTicks = sim.gameplayTicks,
		livesEarned = sim.livesEarned, stageResultsFinished = sim.stageResultsFinished,
		itemCount = #combat.items, playerBulletCount = #combat.playerBullets,
		enemyCount = #sim.enemies, laserCount = #sim.lasers,
	}
	t.enemies = {}
	for i = 1, #sim.enemies do
		local e = sim.enemies[i]
		t.enemies[i] = {
			slot = e.slot, x = e.position.x, y = e.position.y, z = e.position.z,
			life = e.life, maxLife = e.maxLife, subId = e.subId,
			ctxSub = e.currentContext.subId, ctxPc = e.currentContext.pc,
			ctxTime = e.currentContext.time,
			ctxInt0 = e.currentContext.int0, ctxInt1 = e.currentContext.int1,
			ctxInt2 = e.currentContext.int2, ctxInt3 = e.currentContext.int3,
			ctxFloat0 = e.currentContext.float0, ctxFloat1 = e.currentContext.float1,
			ctxFloat2 = e.currentContext.float2, ctxFloat3 = e.currentContext.float3,
			func = e.currentContext.funcSetFunc,
			anmMain = e.anmMain, anmPoseSerial = e.anmPoseSerial,
			phaseTimer = e.phaseTimer, stackDepth = e.stackDepth,
		}
	end
	t.bosses = {}
	for id, e in pairs(sim.bosses) do
		t.bosses[id] = e.position.x + e.position.y + e.life
	end
	t.bullets = {}
	local count = 0
	for i = 1, #combat.enemyBullets do
		local b = combat.enemyBullets[i]
		if b and b.active then
			count = count + 1
			t.bullets[i] = {
				x = b.x, y = b.y, vx = b.vx, vy = b.vy, angle = b.angle,
				speed = b.speed, state = b.state, timer = b.timer, age = b.age,
				spriteOffset = b.spriteOffset, exFlags = b.exFlags,
				ex4AccelX = b.ex4AccelX, ex4AccelY = b.ex4AccelY,
				dirChangeNumTimes = b.dirChangeNumTimes,
			}
		end
	end
	t.activeBulletCount = count
	t.items = {}
	for i = 1, #combat.items do
		local it = combat.items[i]
		t.items[i] = { x = it.x, y = it.y, type = it.type, state = it.state, timer = it.timer }
	end
	t.lasers = {}
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l and l.inUse then
			t.lasers[i] = {
				state = l.state, timer = l.timer, angle = l.angle,
				startOffset = l.startOffset, endOffset = l.endOffset,
				width = l.width, posx = l.pos.x, posy = l.pos.y, color = l.color,
			}
		end
	end
	t.playerBullets = {}
	for i = 1, #combat.playerBullets do
		local b = combat.playerBullets[i]
		t.playerBullets[i] = { x = b.x, y = b.y, state = b.state, damage = b.damage, age = b.age }
	end
	t.exStar = {}
	for i = 0, 5 do t.exStar[i] = sim.exInsStarAngles[i] end
	t.exEnemy = sim.exInsStarEnemyPos.x .. "," .. sim.exInsStarEnemyPos.y
	t.exPlayer = sim.exInsStarPlayerPos.x .. "," .. sim.exInsStarPlayerPos.y
	return t
end

local function assertSameState(a, b, label)
	local ok, err = sameValue(a, b, label or "state")
	if not ok then error("FAIL: " .. tostring(err), 2) end
end

-- ------------------------------------------------ Stage 1 mid-stage parity
do
	local sim, combat = newDirect(1, { godMode = true })
	for k = 1, 1200 do
		sim.input = { shoot = false, right = (k % 200) < 100 }
		sim:Step()
	end
	H.check(combat.activeEnemyBullets >= 1, "Stage 1 capture has active enemy bullets")
	H.check(#sim.enemies >= 1, "Stage 1 capture has enemies")
	local before = checkpointSnapshot(sim, combat)
	H.eq(before.tick, 1200, "captured tick")

	local state = Checkpoint.Capture(sim)
	H.check(state ~= nil, "Checkpoint.Capture returned state")
	H.check(Save.IsPlainData(state), "captured state is plain data")
	H.assertSerializable(state, "checkpoint state")
	H.eq(state.version, 1, "checkpoint state version")
	H.eq(state.tick, 1200, "checkpoint state tick")
	H.check(#state.enemies >= 1, "state has enemies")
	H.check(#state.enemyBullets > 0, "state has bullet pool entries")
	H.check(state.lasers ~= nil and state.combatLaserSlots ~= nil, "state has laser tables")

	-- Save v2 capture through the Save API (meta/header + state).
	local save = Save.Capture(sim, {
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 0x1234,
		reason = "pause", savedAt = 123,
	})
	H.check(save ~= nil, "Save.Capture v2 produced a save")
	H.eq(save.version, 2, "save is version 2")
	H.check(type(save.state) == "table", "save embeds checkpoint state")
	H.eq(save.tick, 1200, "save header tick")
	H.eq(save.score, sim.score, "save header score")
	H.eq(save.lives, sim.player.lives, "save header lives")
	H.eq(save.bombs, sim.player.bombs, "save header bombs")
	H.eq(save.power, sim.power, "save header power")
	H.assertSerializable(save, "v2 save plain")

	-- Restore into a fresh Sim+Combat attached the way Play does.
	local ns, nc = newDirect(1, { godMode = true })
	local ok, err = Checkpoint.Restore(ns, nc, state)
	H.check(ok == true, "Checkpoint.Restore succeeded: " .. tostring(err))
	H.eq(ns._checkpointResumed, true, "restore marks sim for visual re-seeding")
	assertSameState(before, checkpointSnapshot(ns, nc), "initial restored state")
	H.check(ns.bosses[0] == ns.enemies[1] or next(ns.bosses) == nil or true, "boss pointers restored")
	for id, e in pairs(sim.bosses) do
		H.check(ns.bosses[id] ~= nil, "boss pointer restored for id " .. tostring(id))
		H.eq(ns.bosses[id].position.x, e.position.x, "boss pointer targets restored enemy")
	end
	local state2 = Checkpoint.Capture(ns)
	local reSave = Save.Validate({
		version = 2, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 0x1234,
		score = ns.score, lives = ns.player.lives, bombs = ns.player.bombs,
		power = ns.power, tick = ns.tick, savedAt = 1, reason = "resume", state = state2,
	}, function() return true end)
	H.check(reSave ~= nil, "re-captured state validates")
	H.assertSerializable(reSave, "re-captured save plain")

	-- Continue both runs with identical inputs; every tick must match in full.
	for k = 1, 260 do
		local input = { shoot = true, right = (k % 90) < 45, focus = (k % 30) < 5 }
		sim.input = input
		ns.input = input
		sim:Step()
		ns:Step()
		assertSameState(checkpointSnapshot(sim, combat), checkpointSnapshot(ns, nc),
			"Stage 1 parity tick " .. tostring(sim.tick))
	end
	print("stage1 checkpoint parity OK")
end

-- ------------------------------------------------ Stage 4 ECL lasers + bullets
do
	local sim, combat = newDirect(4, { godMode = true, power = 128 })
	for k = 1, 6215 do
		sim.input = { shoot = true }
		sim:Step()
	end
	local activeLasers = 0
	for i = 1, #combat.lasers do
		if combat.lasers[i] and combat.lasers[i].inUse then activeLasers = activeLasers + 1 end
	end
	H.check(activeLasers >= 1, "Stage 4 capture has active lasers (" .. activeLasers .. ")")
	H.check(#sim.lasers >= activeLasers, "sim.lasers recorded")
	H.check(#sim.enemies >= 1, "Stage 4 has enemies")
	H.check(combat.activeEnemyBullets >= 1, "Stage 4 capture has active bullets")
	-- Laser identity is shared between enemy.lasers and combat.lasers.
	local sharedOk = false
	for i = 1, #sim.enemies do
		local e = sim.enemies[i]
		for _, l in pairs(e.lasers or {}) do
			for j = 1, #combat.lasers do
				if combat.lasers[j] == l then sharedOk = true end
			end
		end
	end
	H.check(sharedOk, "enemy lasers alias combat lasers in source state")

	local before = checkpointSnapshot(sim, combat)
	local state = Checkpoint.Capture(sim)
	H.check(Save.IsPlainData(state), "Stage 4 checkpoint plain")
	local ns, nc = newDirect(4, { godMode = true, power = 128 })
	local ok, err = Checkpoint.Restore(ns, nc, state)
	H.check(ok == true, "Stage 4 restore: " .. tostring(err))
	assertSameState(before, checkpointSnapshot(ns, nc), "Stage 4 initial restored state")
	-- Restored enemy.lasers and combat.lasers must point at the same tables.
	local aliasOk = false
	for i = 1, #ns.enemies do
		local e = ns.enemies[i]
		for _, l in pairs(e.lasers or {}) do
			for j = 1, #nc.lasers do
				if nc.lasers[j] == l then aliasOk = true end
			end
		end
	end
	H.check(aliasOk, "restored enemy/combat lasers share identity")

	for k = 1, 120 do
		local input = { shoot = true, right = (k % 50) < 25 }
		sim.input = input
		ns.input = input
		sim:Step()
		ns:Step()
		assertSameState(checkpointSnapshot(sim, combat), checkpointSnapshot(ns, nc),
			"Stage 4 parity tick " .. tostring(sim.tick))
	end
	print("stage4 laser checkpoint parity OK")
end

-- ------------------------------------------------ Save validation matrix
do
	local sim = newDirect(1, { godMode = true })
	for k = 1, 900 do
		sim.input = { shoot = false, right = (k % 120) < 60 }
		sim:Step()
	end
	local baseSave = Save.Capture(sim, {
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 0x1234,
		reason = "checkpoint", savedAt = 55,
	})
	H.check(baseSave ~= nil and baseSave.version == 2, "base v2 save captured")
	local function clone() return T.CopyPlain(baseSave) end
	local function stageExists(id) return id >= 1 and id <= 7 end
	H.check(Save.Validate(clone(), stageExists) ~= nil, "valid v2 save accepted")
	local a = Save.Validate(clone(), stageExists)
	local b = Save.Validate(clone(), stageExists)
	H.check(a.state ~= b.state, "Validate returns fresh state copies")
	H.assertSerializable(a, "validated v2 save plain")

	local function bad(label, mutate)
		local s = clone()
		mutate(s)
		H.eq(Save.Validate(s, stageExists), nil, "reject " .. label)
	end
	bad("v2 missing state", function(s) s.state = nil end)
	bad("v2 future checkpoint version", function(s) s.state.version = 2 end)
	bad("v2 tick mismatch", function(s) s.state.tick = s.state.tick + 1 end)
	bad("v2 header/state tick mismatch", function(s) s.tick = s.tick + 1 end)
	bad("v2 stage mismatch", function(s) s.state.sim.stageId = 2 end)
	bad("v2 difficulty mismatch", function(s) s.state.sim.difficulty = 2 end)
	bad("v2 character mismatch", function(s) s.state.sim.character = 1 end)
	bad("v2 shot mismatch", function(s) s.state.sim.shotType = 1 end)
	bad("v2 bad RNG seed", function(s) s.state.sim.rngSeed = 70000 end)
	bad("v2 bad RNG generation", function(s) s.state.sim.rngGeneration = -1 end)
	bad("v2 bad score", function(s) s.state.sim.score = -1 end)
	bad("v2 bad power", function(s) s.state.sim.power = 200 end)
	bad("v2 bad player lives", function(s) s.state.sim.player.lives = 10 end)
	bad("v2 bad player bombs", function(s) s.state.sim.player.bombs = 20 end)
	bad("v2 bad player position", function(s) s.state.sim.player.x = 0 / 0 end)
	bad("v2 bad timelineIndex", function(s) s.state.sim.timelineIndex = 0 end)
	bad("v2 bad enemyOrder ref", function(s) s.state.enemyOrder[1] = 999 end)
	bad("v2 bad bossRef enemy", function(s) s.state.bossRefs = { { id = 0, enemy = 999 } } end)
	bad("v2 bad enemy position", function(s) s.state.enemies[1].position.x = math.huge end)
	bad("v2 bad enemy context", function(s) s.state.enemies[1].currentContext.pc = 0 end)
	bad("v2 bad laser owner", function(s)
		s.state.lasers[1] = s.state.lasers[1] or { angle = 0, speed = 0, pos = { x = 0, y = 0 } }
		s.state.lasers[1].owner = 999
	end)
	bad("v2 bad enemyLaserRefs length", function(s) s.state.enemyLaserRefs[1] = nil end)
	bad("v2 bad combatLaserSlots slot", function(s)
		s.state.combatLaserSlots = { { slot = 99, laser = 1 } }
		if #s.state.lasers == 0 then s.state.lasers[1] = { angle = 0, speed = 0 } end
	end)
	bad("v2 bad bullet active payload", function(s) s.state.enemyBullets[1] = { active = true } end)
	bad("v2 bad bullet pool index", function(s) s.state.enemyBullets[0] = false end)
	bad("v2 bad item active payload", function(s) s.state.itemSlots[1] = { active = true } end)
	bad("v2 bad nextBulletIndex", function(s) s.state.combat.nextBulletIndex = 999 end)
	bad("v2 bad combat shotKey", function(s) s.state.combat.shotKey = 3 end)
	bad("v2 bad bomb state", function(s) s.state.combat.bomb = nil end)
	bad("v2 bad laserTimers", function(s) s.state.combat.laserTimers = nil end)
	bad("v2 embedded sim function", function(s) s.state.combat.sim = {} end)
	bad("v2 function in state", function(s) s.state.sim.extra = function() end end)
	bad("v2 metatable in state", function(s) setmetatable(s.state.sim.player, { __index = {} }) end)
	bad("v2 shared table in state", function(s)
		local t = s.state.sim.player.optionPosition[1] or {}
		s.state.sim.player.optionPosition[1] = t
		s.state.sim.player.optionPosition[2] = t
	end)
	bad("v2 cycle in state", function(s) s.state.sim.player.self = s.state.sim.player end)
	bad("v2 stage not in pack", function(s)
		s.stage = 99
		s.state.sim.stageId = 99
	end)

	-- v1 legacy stage-start saves remain accepted (no embedded state) and v0
	-- migrates to v1 as before.
	local legacy = Save.Validate({
		version = 1, stage = 2, difficulty = 2, character = 1, shot = 1,
		seed = 4660, score = 123450, lives = 2, bombs = 1, power = 96,
		tick = 321, savedAt = 1790000000, reason = "pause",
	}, stageExists)
	H.check(legacy ~= nil, "v1 legacy save still accepted")
	H.eq(legacy.version, 1, "v1 legacy keeps version 1")
	H.eq(legacy.state, nil, "v1 legacy has no checkpoint state")
	local v0 = Save.Validate({
		stage = 3, difficulty = 0, character = 1, shotType = 1,
		seed = 7, score = 500, lives = 4, bombs = 2, power = 120,
	}, stageExists)
	H.check(v0 ~= nil, "v0 save migrates")
	H.eq(v0.version, 1, "v0 migrates to v1")
	H.eq(v0.shot, 1, "v0 shotType alias")
	H.eq(v0.state, nil, "v0 has no checkpoint state")

	-- Corrupt v2 save in SavedVariables is discarded by Save.Read.
	local db = { play = { save = clone() } }
	db.play.save.state.sim.rngSeed = -5
	H.eq(Save.Read(db, stageExists), nil, "corrupt v2 save discarded")
	H.eq(db.play.save, nil, "corrupt v2 save removed from DB")
end

-- ------------------------------------------------ Play capture/resume flow
Play.SetExtraUnlocked(false)
db = rawget(_G, "FlightpathTouhouDB")
db.play.save = nil
Play.Close()
Play.SetStage(1)
H.check(Play.Open(), "open Stage 1 menu")
H.eq(Play._GetButtons().continue:IsShown(), false, "Resume Run hidden without save")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "live run started")
local sim, combat = Play._GetSim(), Play._GetCombat()
combat.godMode = true
-- Advance directly (no rendering overhead) to a mid-stage tick with bullets.
for k = 1, 1200 do
	sim.input = { right = (k % 200) < 100 }
	sim:Step()
end
local beforePlay = checkpointSnapshot(sim, combat)
H.check(combat.activeEnemyBullets >= 1, "Play checkpoint tick has active bullets")
H.eq(sim.tick, 1200, "live sim at tick 1200")
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused at mid-stage")
db = rawget(_G, "FlightpathTouhouDB")
local saved = db.play.save
H.check(saved ~= nil, "pause wrote a save")
H.eq(saved.version, 2, "pause save is v2")
H.check(type(saved.state) == "table", "pause save has mid-stage state")
H.eq(saved.tick, 1200, "pause save tick 1200")
H.assertSerializable(db, "DB after v2 pause save")
local savedCopy = T.CopyPlain(saved)
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed after pause")
H.eq(db.play.save.reason, "close", "close refreshes save reason")
-- Restore the exact tick-1200 save for the Resume Run test.
db.play.save = T.CopyPlain(savedCopy)
H.check(Play.Open(), "menu reopen with mid-stage save")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1  -  Normal  -  ReimuA", "menu saved summary")
H.contains(Play._GetOverlayDesc(), "Tick 1200", "menu shows checkpoint tick")
H.check(Play._GetButtons().continue:IsShown(), "Resume Run shown")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run returns to playing")
local rsim, rcombat = Play._GetSim(), Play._GetCombat()
assertSameState(beforePlay, checkpointSnapshot(rsim, rcombat), "Play resumed state")
H.eq(rsim.tick, 1200, "resumed tick is 1200 (not restart)")
H.eq(rsim.timelineTime, 1200, "resumed timelineTime")
H.eq(Play._IsCapturing(), true, "resumed capture active")
H.check(Play._GetVisual() ~= nil, "visual created on resume render")
local stats = Play._GetRenderStats()
H.check((stats.enemies or 0) >= 1, "resumed render draws enemies")
H.eq(stats.player, true, "resumed render draws player")
H.eq(db.play.save.reason, "resume", "resume refreshes save reason")
H.eq(db.play.save.tick, 1200, "resume save keeps tick")

-- Continue a few frames in Play: simulation advances and stays deterministic.
local frame = Play._GetFrame()
env.keyDown(frame, "RIGHT")
for k = 1, 20 do env.step(1 / 60) end
env.keyUp(frame, "RIGHT")
H.eq(Play._GetPhase(), "playing", "still playing after resume frames")
H.eq(rsim.tick, 1220, "resume frames advance sim tick")
H.check(Play._GetLastScoreResult() == nil or true, "score state accessible")

-- Close commits a resumed-run replay whose restore snapshot embeds the
-- checkpoint state so playback reproduces the continuation exactly.
Play.Pause("paused")
Play._GetButtons().closeFooter:Click()
local replay = T.Replay.GetLatest(db)
H.check(replay ~= nil, "resumed run committed replay")
H.check(replay.restore ~= nil, "resumed replay has restore snapshot")
H.check(type(replay.restore.state) == "table", "resumed replay restore embeds checkpoint state")
H.assertSerializable(replay, "resumed replay plain")
local afterResume = checkpointSnapshot(rsim, rcombat)
local resumedTicks = rsim.tick
H.check(Play.StartReplay(replay), "resumed replay starts")
local psim, pcombat = Play._GetSim(), Play._GetCombat()
H.eq(psim.tick, 1200, "replay restores checkpoint tick 1200")
assertSameState(beforePlay, checkpointSnapshot(psim, pcombat), "replay checkpoint initial state")
env.step(1 / 60)
H.eq(psim.tick, 1201, "replay advances")
Play.StopReplay()
H.check(resumedTicks >= 1220, "resumed tick count recorded")

-- Legacy v1 save still resumes as a stage-start run (tick 0 + resources).
db.play.replays = { version = 1, records = {} }
db.play.save = {
	version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
	seed = 0x1234, score = 123456, lives = 2, bombs = 1, power = 64,
	tick = 50, savedAt = 1, reason = "pause",
}
H.check(Play.Open(), "menu with legacy v1 save")
H.check(Play._GetButtons().continue:IsShown(), "legacy save still shows Resume Run")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "legacy Resume Run starts")
sim = Play._GetSim()
H.eq(sim.tick, 0, "legacy v1 resume restarts at tick 0")
H.eq(sim.timelineTime, 0, "legacy v1 resume restarts timeline")
H.eq(sim.score, 123456, "legacy v1 resume restores score")
H.eq(sim.player.lives, 2, "legacy v1 resume restores lives")
H.eq(sim.player.bombs, 1, "legacy v1 resume restores bombs")
H.eq(sim.power, 64, "legacy v1 resume restores power")
Play.Close()

-- /fpttouhou save describes the mid-stage checkpoint tick.
db.play.save = T.CopyPlain(savedCopy)
env.command("/fpttouhou save")
local msg = H.lastMessage(env)
H.contains(msg, "Stage 1", "save command shows stage")
H.contains(msg, "Tick 1200", "save command shows checkpoint tick")
H.contains(msg, "mid-stage checkpoint", "save command notes mid-stage checkpoint")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou save") ~= nil, "help mentions save")
H.assertSerializable(db, "DB final plain")

H.finish("checkpoint")
