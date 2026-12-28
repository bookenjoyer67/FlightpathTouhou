-- Flightpath Touhou: headless Stage 1 simulation core.
--
-- Runs the Stage 1 ECL timeline and enemy manager at 60 Hz: timeline waves,
-- enemy slots, mirrored/random placement, movement integration, timers/callbacks,
-- the ECL VM, and hooks for bullets, lasers, spellcards, sound and items.
-- It does not render, spawn player bullets, move enemy bullets or resolve damage
-- yet; bullet pattern spawns are recorded so later systems can consume them.
local T = FlightpathTouhou
local Ecl = T.Ecl
local Sim = {}
T.StageSim = Sim

local floor = math.floor
local atan2 = math.atan2 or math.atan
local cos, sin = math.cos, math.sin
local f32, s32 = Ecl.f32, Ecl.s32
local toF32 = Ecl.ToF32
local ZUN_PI = 3.1415927410125732
local ZUN_2PI = 6.2831854820251465

Sim.PLAYFIELD_W, Sim.PLAYFIELD_H = 384, 448
Sim.PLAYER_AREA_W, Sim.PLAYER_AREA_H = 368, 416
Sim.MAX_ENEMIES = 256
Sim.ENEMY_HALF_W, Sim.ENEMY_HALF_H = 16, 16
Sim.ITEM_RANDOM_ITEM = -1
Sim.INVALID_SUB = -1
Sim.NO_SUB = -1
Sim.MAX_SCORE = 999999999
Sim.GUI_SCORE_STEP = 78910
Sim.EXTRA_LIVES_SCORES = { 10000000, 20000000, 40000000, 60000000, 1900000000 }
Sim.SPELLCARD_SCORES = {
	200000, 200000, 200000, 200000, 200000, 200000, 200000, 250000, 250000, 250000, 250000, 250000, 250000,
	250000, 300000, 300000, 300000, 300000, 300000, 300000, 300000, 300000, 300000, 300000, 300000, 300000,
	300000, 300000, 300000, 300000, 300000, 300000, 400000, 400000, 400000, 400000, 400000, 400000, 400000,
	400000, 500000, 500000, 500000, 500000, 500000, 500000, 600000, 600000, 600000, 600000, 600000, 700000,
	700000, 700000, 700000, 700000, 700000, 700000, 700000, 700000, 700000, 700000, 700000, 700000,
}

local function truncToInt(v)
	if v >= 0 then return floor(v) end
	return -floor(-v)
end

-- Tiny bitwise-XOR for the exact 16-bit RNG (Lua 5.1 has no bit operators).
local function bxor16(a, b)
	local result, bit = 0, 1
	for _ = 1, 16 do
		local abit, bbit = a % 2, b % 2
		if abit ~= bbit then result = result + bit end
		a = (a - abit) / 2
		b = (b - bbit) / 2
		bit = bit * 2
	end
	return result
end

local function clampPos(enemy)
	if not enemy.flags.hasMovementBounds then return end
	local p, lim = enemy.position, enemy.moveLimit
	if p.x < lim.left then p.x = lim.left elseif p.x > lim.right then p.x = lim.right end
	if p.y < lim.top then p.y = lim.top elseif p.y > lim.bottom then p.y = lim.bottom end
end

local function copyBulletProps(p, tick, owner)
	return {
		tick = tick, owner = owner, sprite = p.sprite, color = p.color, aimMode = p.aimMode,
		count1 = p.count1, count2 = p.count2, speed1 = p.speed1, speed2 = p.speed2,
		angle1 = p.angle1, angle2 = p.angle2, flags = p.flags,
		x = p.position.x, y = p.position.y, z = p.position.z,
		exInts = { p.exInts[1], p.exInts[2], p.exInts[3], p.exInts[4] },
		exFloats = { p.exFloats[1], p.exFloats[2], p.exFloats[3], p.exFloats[4] },
	}
end

function Sim.New(eclData, opts)
	opts = opts or {}
	assert(type(eclData) == "table" and type(eclData.subs) == "table", "Stage 1 ECL data required")
	local self = setmetatable({}, { __index = Sim })
	self.engine = Ecl.NewEngine(eclData)
	self.anmFiles = opts.anmFiles or (eclData.anmFiles)
	self.timeline = eclData.timeline or {}
	self.difficulty = opts.difficulty or 1 -- 0 Easy, 1 Normal, 2 Hard, 3 Lunatic, 4 Extra
	-- GameManager::AddedCallback starts every difficulty's rank at 16
	-- (g_DifficultyInfo: Easy 12..20, Normal/Hard/Lunatic 10..32, Extra 14..18).
	self.rank = opts.rank or 16 -- 0..32
	self.rngSeed = (opts.seed or 0x1234) % 65536
	self.rngGeneration = opts.rngGeneration or 0
	self.speedScale = opts.speedScale or 1.0
	self.autoAdvanceDialogue = opts.autoAdvanceDialogue ~= false
	-- Timed dialogue (source GuiImpl::RunMsg): optional Msg VM for reference
	-- traces that cross dialogue waits. Play keeps its own visual Msg VM.
	self.timedDialogue = opts.timedDialogue and true or false
	self.dialogue = opts.dialogue or opts.dialogueScripts or nil
	self.msgTimer = 0
	self.msgFramesElapsed = 0
	self.msgInstrIndex = 1
	self.msgIgnoreWait = 0
	-- Stage id is used by the source Easy Stage 5 dialogue quirk.
	self.stageId = opts.stageId
	-- GameManager::RegisterChain forces difficulty = EXTRA when
	-- currentStage (stageId - 1) >= 6, i.e. for the Extra stage (7).
	if (self.stageId or 0) >= 7 and self.difficulty < 4 then self.difficulty = 4 end
	self.player = { x = opts.playerX or 192.0, y = opts.playerY or 416.0, z = 0.0 }
	self.character = opts.character or 0
	self.shotType = opts.shotType or 0
	-- ECL_VAR_PLAYER_SHOT exposes GameManager::CharacterShotType().
	self.playerShot = opts.playerShot or ((self.character or 0) * 2 + (self.shotType or 0))
	self.isTimeStopped = false
	self.playerPower = opts.playerPower or 0
	self.power = self.playerPower
	self.playerLives = opts.playerLives or 2
	self.gameplayTicks = 0

	self.enemies = {}
	self.slotUsed = {}
	self._stepSerial = 0
	self.bosses = {}
	self.pendingBossInterrupts = {}
	self.bossPresent = false
	self.timelineIndex = 1
	self.timelineTime = 0
	self.tick = 0
	self.timelineOps = {}
	self.spawnsBySub = {}
	self.spawnsByTimelineOp = {}
	self.errors = {}
	self.warnings = {}
	self.events = {}
	self.dialogueReads = {}
	self.msgActive = false
	self.msgScript = nil
	self.msgAdvances = 0

	-- Recorded outputs for later systems and headless tests.
	self.bulletPatterns = {}
	self.lasers = {}
	self.sounds = {}
	self.sfx = {}
	self.anms = {}
	self.spellcards = {}
	self.spellcardActive = false
	self.spellcardInfo = { isActive = 0, isCapturing = false, usedBomb = false, idx = 0, captureScore = 0 }
	self.spellcardSecondsRemaining = 0
	self.ticksSinceSpellcardStarted = 0
	self.spellcardsCaptured = 0
	self.particles = {}
	self.orbitEffects = {}
	self.orbitResets = {}
	self.droppedItems = {}
	self.exInsCalls = {}
	self.bossLifeCounts = {}
	self.anmInterrupts = {}
	-- EnemyEclInstr.cpp file-static state for ExInsShootStarPattern
	-- (g_StarAngleTable[0..5], g_EnemyPosVector, g_PlayerPosVector). Kept per
	-- simulation instance so separate runs/tests do not leak state.
	self.exInsStarAngles = { [0] = 0.0, [1] = 0.0, [2] = 0.0, [3] = 0.0, [4] = 0.0, [5] = 0.0 }
	self.exInsStarEnemyPos = { x = 0.0, y = 0.0, z = 0.0 }
	self.exInsStarPlayerPos = { x = 0.0, y = 0.0, z = 0.0 }

	self.spawnCount = 0
	self.despawnCount = 0
	self.bulletPatternCount = 0
	self.bulletCancelCount = 0
	self.spellcardCount = 0
	self.spellcardEndCount = 0
	self.laserCount = 0
	self.powerChanges = 0
	self.killAllCalls = 0
	self.lifeCallbackCount = 0
	self.timerCallbackCount = 0
	self.bossSetEvents = {}
	self.timelineEntriesProcessed = 0
	self.countedTimelineIndex = 0
	-- GameManager score display/extend state.
	self.guiScore = 0
	self.nextScoreIncrement = 0
	self.highScore = 100000
	self.gameFrames = 0
	self.livesEarned = (self.difficulty >= 4) and (#Sim.EXTRA_LIVES_SCORES - 1) or 0
	-- Stage-clear results screen state (GuiImpl::finishedStage / stageScore).
	self.stageResultsFinished = 0
	self.stageScoreBonus = 0
	-- Continue count for this run (0 = never continued). Continued runs are
	-- disqualified from scores/leaderboards/Extra and ending unlocks.
	self.continues = 0
	-- Practice run flag (Continue is only allowed on practice runs). Set by
	-- Play.newSimulation from the live run's practice toggle state.
	self.practice = opts.practice == true
	-- True during replay playback; lets old saved continued replays auto-continue
	-- internally without exposing Continue to non-practice live runs.
	self.replayPlayback = opts.replay == true
	-- EnemyManager::AddedCallback draws the initial random-item counters right
	-- after GameManager resets generationCount at stage start (2 RNG calls).
	self.randomItemSpawnIndex = 0
	self.randomItemTableIndex = 0
	if opts.stageInitRng ~= false then
		self.randomItemSpawnIndex = self:randomU16() % 3
		self.randomItemTableIndex = self:randomU16() % 8
	end
	if opts.randomItemSpawnIndex ~= nil then self.randomItemSpawnIndex = opts.randomItemSpawnIndex end
	if opts.randomItemTableIndex ~= nil then self.randomItemTableIndex = opts.randomItemTableIndex end
	return self
end

------------------------------------------------------------------------ host interface used by Ecl
function Sim:getDifficulty() return self.difficulty end
function Sim:getRank() return self.rank end
function Sim:getPlayerShot() return self.playerShot end
function Sim:playerPosition() return self.player.x, self.player.y, self.player.z end
function Sim:gameSpeed() return self.speedScale end

function Sim:rankLerpInt(low, high)
	-- GameManager::RankLerpInt: rank * (max - min) / 32 + min, C integer division.
	return truncToInt(self.rank * (high - low) / 32) + low
end

function Sim:rankLerpFloat(low, high)
	return self.rank * (high - low) / 32.0 + low
end

-- Rng::GetRandomU16 / GetRandomU32 / GetRandomU32InRange / GetRandomF32InRange.
function Sim:randomU16()
	local a = (bxor16(self.rngSeed, 0x9630) - 0x6553) % 65536
	self.rngSeed = (floor(a / 16384) + a * 4) % 65536
	self.rngGeneration = (self.rngGeneration or 0) + 1
	return self.rngSeed
end

function Sim:randomU32()
	local hi = self:randomU16()
	local lo = self:randomU16()
	return hi * 65536 + lo
end

function Sim:randomInt(range)
	if not range or range == 0 then return 0 end
	return self:randomU32() % range
end

function Sim:randomFloat(range)
	return (self:randomU32() / 4294967295.0) * range
end

-- Source-exact Rng::GetRandomF32ZeroToOne / GetRandomF32InRange used by the
-- EX instructions 0/1/2 (f32 cast of the u32, divide by (f32)0xFFFFFFFF =
-- 2^32, f32 multiply by range).
function Sim:randomF32ZeroToOne()
	local u = self:randomU32()
	return toF32(toF32(u) / 4294967296.0)
end

function Sim:randomF32(range)
	return toF32(self:randomF32ZeroToOne() * range)
end

function Sim:spawnBullets(enemy, props)
	self.bulletPatternCount = self.bulletPatternCount + 1
	self.bulletPatterns[#self.bulletPatterns + 1] = copyBulletProps(props, self.timelineTime, enemy)
	enemy.lastBulletPatternTick = self.timelineTime
end
Sim.spawnBulletPattern = Sim.spawnBullets

function Sim:cancelBullets(enemy) self.bulletCancelCount = self.bulletCancelCount + 1 end
Sim.cancelAllBullets = Sim.cancelBullets

function Sim:spawnLaser(enemy, props)
	local laser = {
		owner = enemy, tick = self.timelineTime, inUse = true, state = 0, timer = 0,
		pos = { x = props.position.x, y = props.position.y, z = props.position.z },
		angle = props.angle1, speed = props.speed1, sprite = props.sprite, color = props.color,
		aimMode = props.aimMode, flags = props.flags, props = props,
	}
	self.laserCount = self.laserCount + 1
	self.lasers[#self.lasers + 1] = laser
	return laser
end

function Sim:spawnEnemy(parent, subId, pos, life, itemDrop, score)
	return self:SpawnEnemy(subId, pos, life, itemDrop, score, parent)
end

-- Enemy ANM files are both loaded at ANM_OFFSET_ENEMY in the source, so a
-- script id may live in stgNenm.anm (e.g. Stage 6 scripts 128..138) or in
-- stgNenm2.anm (e.g. Stage 6 scripts 160..165). Pick the file that actually
-- defines the script instead of guessing from the numeric range.
local function enemyAnmFile(anmFiles, script)
	if not anmFiles or script == nil then return nil end
	local e2 = anmFiles.enemies2
	if e2 and e2.scripts and e2.scripts[script] then return e2 end
	local e1 = anmFiles.enemies
	if e1 and e1.scripts and e1.scripts[script] then return e1 end
	return nil
end
Sim.enemyAnmFile = enemyAnmFile

local function resolveAnmSpriteDims(anmFiles, script)
	if not anmFiles or not script then return nil end
	local file = enemyAnmFile(anmFiles, script)
	if not file then return nil end
	local instrs = file.scripts[script]
	if not instrs then return nil end
	local spriteId
	for i = 1, #instrs do
		local ins = instrs[i]
		if ins.o == 1 then spriteId = ins.a[1]; break end
		if ins.o == 0 or ins.o == 15 then break end
	end
	if spriteId == nil then return nil end
	local sp = file.sprites[spriteId]
	if not sp then return nil end
	return sp.w, sp.h
end

function Sim:setAnm(enemy, slot, script)
	slot = slot or "main"
	if slot == "main" then
		enemy.anmMain = script
		if not self.anmFiles then
			local S1 = T.Stage1
			if S1 and type(S1.LoadPack) == "function" then
				local ok, d = pcall(S1.LoadPack)
				if ok and type(d) == "table" and d.stage1 and d.stage1.anmFiles then
					self.anmFiles = d.stage1.anmFiles
				end
			end
		end
		local w, h = resolveAnmSpriteDims(self.anmFiles, script)
		if w and h then
			enemy.primaryW, enemy.primaryH = w, h
		end
	else
		enemy.anmSlots = enemy.anmSlots or {}
		enemy.anmSlots[slot] = script
	end
	self.anms[#self.anms + 1] = {
		tick = self.timelineTime, gameTick = self.tick,
		enemy = enemy, slot = slot, script = script,
	}
end

function Sim:anmInterrupt(enemy, slot, interrupt)
	self.anmInterrupts[#self.anmInterrupts + 1] = {
		tick = self.timelineTime, gameTick = self.tick,
		enemy = enemy, slot = slot or "main", interrupt = interrupt,
	}
end

function Sim:playSound(id)
	self.sounds[#self.sounds + 1] = { tick = self.timelineTime, gameTick = self.tick, id = id }
end

-- Presentation-only sound cue (Combat/GameManager/ItemManager playbacks).
-- Kept separate from sounds (ECL EFFECT_SOUND log) so headless traces and
-- existing sound-hook tests stay unchanged.
function Sim:playSfx(id)
	if id ~= nil and id >= 0 then
		self.sfx[#self.sfx + 1] = { tick = self.timelineTime, gameTick = self.tick, id = id }
	end
end

function Sim:isValidSfx(id) return id ~= nil and id >= 0 end

function Sim:showSpellcard(enemy, sprite, id, name)
	self.spellcardActive = true
	self.spellcardCount = self.spellcardCount + 1
	local info = self.spellcardInfo
	info.isActive = 1
	info.isCapturing = true
	info.idx = id
	info.captureScore = Sim.SPELLCARD_SCORES[(id or 0) + 1] or 0
	self.ticksSinceSpellcardStarted = 0
	local entry = { tick = self.timelineTime, owner = enemy, sprite = sprite, id = id, name = name,
		captureScore = info.captureScore }
	self.spellcards[#self.spellcards + 1] = entry
	self.events[#self.events + 1] = { gameTick = self.tick, type = "spellcard_start", tick = self.timelineTime, id = id, name = name }
	self:playSfx(14) -- Gui::ShowSpellcard plays SOUND_BOMB
end

function Sim:endSpellcard(enemy)
	if self.spellcardActive then
		self.spellcardEndCount = self.spellcardEndCount + 1
		self.spellcardActive = false
		self.events[#self.events + 1] = { gameTick = self.tick, type = "spellcard_end", tick = self.timelineTime, owner = enemy }
	end
	self.spellcardInfo.isActive = 0
end

function Sim:resetRank(enemy)
	enemy.bulletRankSpeedLow, enemy.bulletRankSpeedHigh = -0.5, 0.5
	enemy.bulletRankAmount1Low, enemy.bulletRankAmount1High = 0, 0
	enemy.bulletRankAmount2Low, enemy.bulletRankAmount2High = 0, 0
end

function Sim:setBoss(enemy, id, oldId)
	if id ~= nil then
		-- ECL BOSS_SET: bosses[id] = enemy; g_Gui.bossPresent = 1.
		self.bosses[id] = enemy
		self.bossPresent = true
		enemy.bossId = id
		local pending = self.pendingBossInterrupts[id]
		if pending ~= nil then
			self.pendingBossInterrupts[id] = nil
			enemy.pendingInterrupt = pending
			self.events[#self.events + 1] = { gameTick = self.tick, type = "boss_interrupt", tick = self.timelineTime, bossId = id, interrupt = pending }
		end
	else
		-- ECL BOSS_SET(-1): bosses[bossId] = NULL; g_Gui.bossPresent = 0.
		local key = oldId
		if key == nil then key = enemy.bossId end
		if key ~= nil and self.bosses[key] == enemy then self.bosses[key] = nil end
		self.bossPresent = false
	end
	self.bossSetEvents[#self.bossSetEvents + 1] = { tick = self.timelineTime, enemy = enemy, id = id, oldId = oldId, gameTick = self.tick }
	self.events[#self.events + 1] = { gameTick = self.tick, type = "boss_set", tick = self.timelineTime, id = id, enemy = enemy }
end

function Sim:spawnOrbitEffect(enemy, colorId, direction, radius)
	local entry = { tick = self.timelineTime, gameTick = self.tick, enemy = enemy, colorId = colorId, radius = radius, direction = direction }
	self.orbitEffects[#self.orbitEffects + 1] = entry
end

-- EnemyManager.cpp ResetOrbitEffects: fade out and clear all orbit effects
-- owned by the enemy (called by ExInsBatWingEffect while invisible).
function Sim:resetOrbitEffects(enemy)
	local entry = { tick = self.timelineTime, gameTick = self.tick, enemy = enemy }
	self.orbitResets[#self.orbitResets + 1] = entry
	return entry
end

function Sim:spawnParticles(kind, position, count, color, opts)
	local entry = {
		tick = self.timelineTime, gameTick = self.tick,
		kind = kind, count = count, color = color, x = position.x, y = position.y,
	}
	if opts then
		entry.vx, entry.vy = opts.vx, opts.vy
		entry.ax, entry.ay = opts.ax, opts.ay
	end
	self.particles[#self.particles + 1] = entry
	return entry
end

function Sim:dropItems(enemy, count)
	for _ = 1, math.max(0, count or 0) do
		self.droppedItems[#self.droppedItems + 1] = { tick = self.timelineTime, type = "drop_items", enemy = enemy }
	end
end

function Sim:dropItem(enemy, itemId)
	self.droppedItems[#self.droppedItems + 1] = { tick = self.timelineTime, type = "item_id", id = itemId, enemy = enemy }
end

function Sim:bossSetLifeCount(count)
	self.bossLifeCounts[#self.bossLifeCounts + 1] = { tick = self.timelineTime, count = count, gameTick = self.tick }
	self.gameplayTicks = self.gameplayTicks + 1800
end

function Sim:stdUnpause() end

-- EnemyEclInstr.cpp g_PatchouliShottypeVars[character].shotVars[shotType]
local PATCHOULI_SHOT_VARS = {
	[0] = { { 0, 3, 1 }, { 2, 3, 4 } },
	[1] = { { 1, 4, 0 }, { 4, 2, 3 } },
}

local function f32v(v) return toF32(v) end
local function sincosMul(angle, mag)
	return toF32(cos(angle) * mag), toF32(sin(angle) * mag)
end

-- utils::AddNormalizeAngle with f32-quantized add/subtract (18-step bound).
local function addNormalizeAngleF32(a, b)
	a = toF32(a + b)
	local i = 0
	while a > ZUN_PI do
		a = toF32(a - ZUN_2PI)
		if i > 16 then break end
		i = i + 1
	end
	while a < -ZUN_PI do
		a = toF32(a + ZUN_2PI)
		if i > 16 then break end
		i = i + 1
	end
	return a
end

local function copyBulletShooter(src)
	local out = {}
	for k, v in pairs(src or {}) do out[k] = v end
	out.position = {
		x = (src and src.position and src.position.x) or 0,
		y = (src and src.position and src.position.y) or 0,
		z = (src and src.position and src.position.z) or 0,
	}
	out.exInts = { 0, 0, 0, 0 }
	out.exFloats = { 0, 0, 0, 0 }
	for i = 1, 4 do
		out.exInts[i] = src and src.exInts and src.exInts[i] or 0
		out.exFloats[i] = src and src.exFloats and src.exFloats[i] or 0
	end
	return out
end

local function bulletActive(b)
	return b and b.active and b.state ~= 0 and b.state ~= 5
end

local function bulletHeight(b)
	if b.tpl and b.tpl.h then return b.tpl.h end
	return b.spriteH or 0
end

-- Lua 5.1 has no bitwise operators; OR one flag bit into a non-negative mask.
local function addFlag(flags, bit)
	flags = flags or 0
	if flags % (bit * 2) < bit then return flags + bit end
	return flags
end

function Sim:activeBulletPool()
	return self.combat and self.combat.enemyBullets or nil
end

-- Shared body of ExInsStage6XFunc6 / ExInsStage6XFunc10 (EnemyEclInstr.cpp
-- ExInsBatWingEffect): Remilia/Flandre bat-wing trail particles.
function Sim:exInsStage6XFunc6(enemy)
	if enemy.flags.isInvisible then
		enemy.effectIdx = 0
		self:resetOrbitEffects(enemy)
		return
	end
	enemy.exInsFunc6Angle = f32v((enemy.exInsFunc6Angle or 0) + math.rad(1.0))
	if enemy.exInsFunc6Angle >= math.rad(45.0) then
		enemy.exInsFunc6Angle = enemy.exInsFunc6Angle - math.rad(90.0)
	end
	local timer = enemy.exInsFunc6Timer or 0
	local current = timer
	local ticked = current ~= (enemy.exInsFunc6TimerPrev or 0)
	if ticked and (current > 120 or (current > 60 and current % 2 == 0)
		or (current > 30 and current % 4 == 0) or current % 8 == 0) then
		local baseAngleModifier = current % 16
		local half = floor(baseAngleModifier / 2)
		if half ~= 0 then
			baseAngleModifier = (self:randomU16() % half) + half
		else
			baseAngleModifier = 0
		end
		local distanceModifier = f32v((baseAngleModifier * 160.0) / 16.0 + 32.0)
		local finalAngle = f32v(enemy.exInsFunc6Angle - (baseAngleModifier * math.rad(180.0)) / 40.0)
		-- Source quirk: distanceModifier is 32..192 while RADIANS(-45) is
		-- ~-0.785, so this branch never fires; kept for source-exactness.
		if distanceModifier < math.rad(-45.0) then distanceModifier = distanceModifier + math.rad(90.0) end
		local ep = enemy.position
		local dx, dy = sincosMul(finalAngle, distanceModifier)
		local vy = f32v((8.0 * baseAngleModifier) / 60.0 - (4.0 / 15.0))
		for side = 1, 2 do
			local pos
			if side == 1 then
				pos = { x = f32v(ep.x + dx), y = f32v(ep.y + dy), z = 0 }
			else
				pos = { x = f32v(ep.x - dx), y = f32v(ep.y + dy), z = 0 }
			end
			-- SpawnParticles(PARTICLE_DIM_SPARK, pos, 1, COLOR_DEEP_BLUE)
			-- runs its t=0 SetRandomSprite immediately (Combat models the
			-- extra U16); the effect velocity.x draw happens after spawn.
			local ev = self:spawnParticles(19, pos, 1, 0xff3030ff)
			local rand40 = self:randomF32(40.0)
			if type(ev) == "table" then
				local vx = f32v((rand40 - 20.0) / 60.0)
				ev.vx, ev.vy = vx, vy
				ev.ax, ev.ay = f32v(-vx / 120.0), f32v(-vy / 120.0)
			end
		end
	end
	enemy.exInsFunc6TimerPrev = current
	enemy.exInsFunc6Timer = current + 1
end

function Sim:exInsStage6XFunc10(enemy)
	if (enemy.life or 0) <= 0 then return end
	self:exInsStage6XFunc6(enemy)
	local bombActive = self.combat and self.combat.bomb and self.combat.bomb.active
	if bombActive then
		if (enemy.anmPoseLeft or -1) >= 0 then
			-- ANM_SCRIPT_ENEMY_END (0x1a5) minus ANM_OFFSET_ENEMY (0x100)
			-- resolves to local enemy script 0xa5 (Stage 6/7 enemies2 165).
			self:setAnm(enemy, nil, 0xa5)
			enemy.anmPoseLeft = -1 -- disable poses for the transformation
		end
		enemy.flags.isInteractable = false
		enemy.exInsFunc10Timer = 60
	else
		local t = enemy.exInsFunc10Timer or 0
		if t > 0 then
			t = t - 1
			enemy.exInsFunc10Timer = t
			if t == 0 then
				if (enemy.anmPoseLeft or -1) < 0 then
					self:setAnm(enemy, nil, 160) -- ANM_OFFSET_ENEMY + 160
					enemy.anmPoseLeft = 161
				end
				enemy.flags.isInteractable = true
			end
		end
	end
end

function Sim:exInsStage56Func4(enemy, ctx, param)
	if param < 2 then
		self:spawnParticles(12, enemy.position, 1, 0xffffffff)
		self.isTimeStopped = ((param % 256) ~= 0)
	else
		local pool = self:activeBulletPool()
		local bulletsLeft = (self.difficulty <= 1) and 14 or 52
		local pl = self.player
		if pool then
			for i = 1, 640 do
				local b = pool[i]
				if bulletActive(b) then
					local h = bulletHeight(b)
					local off = b.spriteOffset or 0
					if h >= 30.0 and off ~= 5 and (self:randomU16() % 4 == 0) then
						b.spriteOffset = 5
						local dx, dy = b.x - pl.x, b.y - pl.y
						local dist = math.sqrt(dx * dx + dy * dy)
						local angle
						if self.difficulty <= 1 then
							if dist > 128.0 then
								angle = self:randomFloat(1.0) * ((math.pi * 3) / 4) + (math.pi / 4)
							else
								local base = atan2(dy, dx)
								if dx == 0 and dy == 0 then base = math.pi / 2 end
								angle = base + (math.pi / 2) + self:randomFloat(math.pi * 2)
							end
						else
							if dist > 128.0 then
								angle = self:randomFloat(1.0) * (math.pi * 2)
							else
								local base = atan2(dy, dx)
								if dx == 0 and dy == 0 then base = math.pi / 2 end
								angle = base + (math.pi / 2) + self:randomFloat(math.pi * 2)
							end
						end
						b.angle = angle
						local c, s = sincosMul(angle, b.speed)
						b.vx, b.vy = c, s
						bulletsLeft = bulletsLeft - 1
						if bulletsLeft == 0 then break end
					end
				end
			end
		end
	end
	ctx.int2 = 0
end

function Sim:exInsStage5Func5(enemy, ctx)
	if ctx.int2 % 9 == 0 then
		local patternPosition = ctx.int2 / 9
		local props = {
			position = { x = 0, y = 0, z = 0 }, sprite = 8, spriteOffset = 3, color = 0,
			aimMode = 0, count1 = (self.difficulty <= 1) and 1 or 3, count2 = 1,
			speed1 = 2.0, speed2 = 0, angle1 = 0, angle2 = math.pi / 6,
			unk_4a = 0, flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		}
		local matrixOutSeed = 0.5 - patternPosition * 0.5 / 9.0
		local ep = enemy.position
		local mox, moy, moz = self.player.x - ep.x, self.player.y - ep.y, self.player.z - ep.z
		local mag = math.sqrt(mox * mox + moy * moy + moz * moz)
		local moxn, moyn, mozn = mox / mag, moy / mag, moz / mag
		local seed = (patternPosition % 2 ~= 0) and -256.0 or 256.0
		local mix, miy, miz = moxn * seed, moyn * seed, mozn * seed
		local offx = moxn * matrixOutSeed + mix
		local offy = moyn * matrixOutSeed + miy
		-- matrixIn = -matrixIn
		mix, miy, miz = -mix, -miy, -miz
		local c1, s1 = sincosMul(math.pi / 4, 1.0)
		local cosOut, sinOut = cos(math.pi / 4), sin(math.pi / 4)
		local tx, ty = mix, miy
		mix = tx * cosOut + ty * sinOut
		miy = -tx * sinOut + ty * cosOut
		cosOut, sinOut = cos(-math.pi / 18), sin(-math.pi / 18)
		local bulletAngle = -math.pi / 4
		for _ = 0, 8 do
			tx, ty = mix, miy
			mix = tx * cosOut + ty * sinOut
			miy = -tx * sinOut + ty * cosOut
			props.position.x = mix + ep.x + offx
			props.position.y = miy + ep.y + offy
			props.position.z = 0
			props.speed1 = 2.0
			if (patternPosition % 2 ~= 0) and self.difficulty <= 1 then
				props.angle1 = bulletAngle
			end
			props.spriteOffset = 3
			self:spawnBullets(enemy, props)
			bulletAngle = bulletAngle + math.pi / 18
		end
		self:playSfx(7)
	end
	ctx.int2 = ctx.int2 + 1
end

-- ExInsCirnoRainbowBallJank (EX id 0): white particle at the enemy; every
-- bullet whose state is not INACTIVE (0) or DESPAWNING (5) gets
-- spriteOffset 15 and, by param: 0 = freeze speed/velocity, 1 = 0x10
-- acceleration flag with 220-tick timer and random-angle 0.01 acceleration.
function Sim:exInsCirnoRainbowBallJank(enemy, effectIndex)
	self:spawnParticles(12, enemy.position, 1, 0xffffffff) -- PARTICLE_EFFECT_UNK_12, COLOR_WHITE
	local pool = self:activeBulletPool()
	if not pool then return end
	for i = 1, 640 do
		local b = pool[i]
		if bulletActive(b) then
			b.spriteOffset = 15
			if effectIndex == 0 then
				b.speed = 0.0
				b.vx = 0.0
				b.vy = 0.0
			elseif effectIndex == 1 then
				b.exFlags = addFlag(b.exFlags, 0x10)
				b.ex5Int0 = 220
				b.timer = 0
				local angle = toF32(toF32(self:randomF32ZeroToOne() * ZUN_2PI) - ZUN_PI)
				b.ex4AccelX, b.ex4AccelY = sincosMul(angle, toF32(0.01))
			end
		end
	end
end

-- ExInsShootAtRandomArea (EX id 1): pick a random point in a param-pixel
-- box around the enemy (x range param, y range 0.75*param) and spawn the
-- enemy's current bullet pattern there. Mutates enemy.bulletProps.position.
function Sim:exInsShootAtRandomArea(enemy, param)
	local ep = enemy.position
	local so = enemy.shootOffset or { x = 0, y = 0, z = 0 }
	local bp = enemy.bulletProps
	bp.position.x = toF32(ep.x + (so.x or 0))
	bp.position.y = toF32(ep.y + (so.y or 0))
	bp.position.z = toF32(ep.z + (so.z or 0))
	local bulletSpeed = toF32(param)
	local term = toF32(self:randomF32ZeroToOne() * bulletSpeed)
	bp.position.x = toF32(toF32(term + ep.x) - toF32(bulletSpeed / 2.0))
	bulletSpeed = toF32(bulletSpeed * 0.75)
	term = toF32(self:randomF32ZeroToOne() * bulletSpeed)
	bp.position.y = toF32(toF32(term + ep.y) - toF32(bulletSpeed / 2.0))
	self:spawnBullets(enemy, bp)
end

-- ExInsShootStarPattern (EX id 2): EX_INS_REPEAT callback using context
-- var2 (counter) / var3 (end) / float3 (radius). Captures enemy+player
-- positions at var2 == 0, shifts a 6-angle pentagram table every 30 calls,
-- and every 6th call fires 5 aimed fan patterns interpolated along the star
-- edges with one random speed in range speed2 per bullet, then plays sound 22
-- (SOUND_16 / SOUND_BULLET_4).
function Sim:exInsShootStarPattern(enemy, ctx)
	local var2 = ctx.int2 or 0
	local var3 = ctx.int3 or 0
	if var2 >= var3 then
		ctx.funcSetFunc = nil
		return
	end
	local angles = self.exInsStarAngles
	local starStep = toF32(toF32(4 * ZUN_PI) / 5)
	if var2 == 0 then
		local ep = enemy.position
		local sep = self.exInsStarEnemyPos
		sep.x, sep.y, sep.z = ep.x, ep.y, ep.z
		local pl = self.player
		local spp = self.exInsStarPlayerPos
		spp.x, spp.y, spp.z = pl.x, pl.y, pl.z or 0
		angles[0] = toF32(toF32(self:randomF32ZeroToOne() * ZUN_2PI) - ZUN_PI)
		angles[1] = addNormalizeAngleF32(angles[0], starStep)
	end
	if var2 % 30 == 0 then
		angles[0] = angles[1]
		for i = 1, 5 do
			angles[i] = addNormalizeAngleF32(angles[i - 1], starStep)
		end
	end
	if var2 % 6 == 0 then
		local bp = enemy.bulletProps
		local sep = self.exInsStarEnemyPos
		local spp = self.exInsStarPlayerPos
		local patternPosition = toF32(toF32(var2) / toF32(var3))
		local baseTargetDistance = toF32(patternPosition * 0.1)
		local baseX = toF32(toF32(toF32(spp.x - sep.x) * baseTargetDistance) + sep.x)
		local baseY = toF32(toF32(toF32(spp.y - sep.y) * baseTargetDistance) + sep.y)
		patternPosition = toF32(patternPosition + 0.5)
		bp.angle1 = toF32(toF32(ZUN_PI / 3) * patternPosition)
		local radius = toF32(ctx.float3 or 0)
		local lerpRatio = toF32((var2 % 30) / 30.0)
		local angleStep = toF32(toF32(ZUN_PI / 6) * patternPosition)
		local speed2 = toF32(bp.speed2 or 0)
		for i = 0, 4 do
			local x0, y0 = sincosMul(angles[i], radius)
			local x1, y1 = sincosMul(angles[i + 1], radius)
			local dx = toF32(x1 - x0)
			local dy = toF32(y1 - y0)
			local sx = toF32(toF32(dx * lerpRatio) + x0)
			local sy = toF32(toF32(dy * lerpRatio) + y0)
			bp.position.x = toF32(baseX + sx)
			bp.position.y = toF32(baseY + sy)
			bp.position.z = 0.0
			local backup = toF32(bp.speed1 or 0)
			bp.speed1 = toF32(self:randomF32(speed2) + backup)
			self:spawnBullets(enemy, bp)
			bp.speed1 = backup
			bp.angle1 = toF32(bp.angle1 - angleStep)
		end
		self:playSfx(22) -- SOUND_16 (SOUND_BULLET_4)
	end
	ctx.int2 = var2 + 1
end

function Sim:exIns(enemy, id, instr)
	self.exInsCalls[#self.exInsCalls + 1] = { tick = self.timelineTime, enemy = enemy, id = id }
	local ctx = enemy.currentContext
	local param = 0
	if instr and instr.args and instr.args[2] ~= nil then param = s32(instr.args[2]) end
	if id == 0 then
		-- ExInsCirnoRainbowBallJank: freeze/randomize all active bullets.
		self:exInsCirnoRainbowBallJank(enemy, param)
	elseif id == 1 then
		-- ExInsShootAtRandomArea: spawn bulletProps in a random box.
		self:exInsShootAtRandomArea(enemy, param)
	elseif id == 2 and ctx then
		-- ExInsShootStarPattern: EX_INS_REPEAT star pattern callback.
		self:exInsShootStarPattern(enemy, ctx)
	elseif id == 3 and ctx then
		-- ExInsPatchouliShottypeSetVars: stage 4 element shot dispatch.
		local cvars = PATCHOULI_SHOT_VARS[self.character or 0] or PATCHOULI_SHOT_VARS[0]
		local shot = tonumber(self.shotType or self.playerShot or 0) or 0
		local v = cvars[shot + 1] or cvars[1]
		ctx.int1, ctx.int2, ctx.int3 = v[1], v[2], v[3]
	elseif id == 4 and ctx then
		self:exInsStage56Func4(enemy, ctx, param)
	elseif id == 5 and ctx then
		self:exInsStage5Func5(enemy, ctx)
	elseif id == 6 then
		self:exInsStage6XFunc6(enemy)
	elseif id == 7 then
		local attackType = param
		local randomAngleModifier = self:randomFloat(math.pi * 2)
		local positions = {}
		for outer = 0, 1 do
			local laserAngle
			local angleDiff
			if outer == 0 then
				laserAngle = -math.pi + randomAngleModifier
				angleDiff = math.pi / 4
			else
				laserAngle = (7 * -math.pi / 8) + randomAngleModifier
				angleDiff = -math.pi / 4
			end
			for i = 1, 8 do
				positions[i] = {
					x = toF32(enemy.position.x + toF32(cos(laserAngle) * 32.0)),
					y = toF32(enemy.position.y + toF32(sin(laserAngle) * 32.0)),
					z = 0,
				}
				laserAngle = laserAngle + math.pi / 4
			end
			if outer == 0 then laserAngle = -math.pi + randomAngleModifier
			else laserAngle = (7 * -math.pi / 8) + randomAngleModifier end
			for inner = 0, 2 do
				local lengthMultiplier = (inner < 2) and 112.0 or 480.0
				for i = 1, 8 do
					if attackType == 0 then
						local props = {
							position = { x = positions[i].x, y = positions[i].y, z = 0 },
							sprite = 1, color = ((self.difficulty <= 1) and 2 or 8),
							angle1 = laserAngle, speed1 = 0.0, startOffset = 0.0,
							endOffset = (self.difficulty <= 1) and lengthMultiplier or 440.0,
							maxLength = (self.difficulty <= 1) and lengthMultiplier or 440.0,
							maxWidth = (self.difficulty <= 1) and 28.0 or 20.0,
							startTime = inner * 16 + 60, duration = 90 - inner * 16,
							despawnDuration = 16, hitboxStartTime = 50, hitboxEndDelay = 16,
							flags = 2, aimMode = 0,
						}
						self:spawnLaser(enemy, props)
					else
						enemy.bulletProps.position.x = positions[i].x
						enemy.bulletProps.position.y = positions[i].y
						enemy.bulletProps.position.z = positions[i].z
						self:spawnBullets(enemy, enemy.bulletProps)
					end
					positions[i].x = toF32(positions[i].x + toF32(cos(laserAngle) * lengthMultiplier))
					positions[i].y = toF32(positions[i].y + toF32(sin(laserAngle) * lengthMultiplier))
					laserAngle = laserAngle + math.pi / 4
				end
				laserAngle = laserAngle + angleDiff - (math.pi * 2)
			end
		end
	elseif id == 8 then
		local pool = self:activeBulletPool()
		local changed = 0
		if pool then
			for i = 1, 640 do
				local b = pool[i]
				if bulletActive(b) and bulletHeight(b) >= 30.0 then
					local props = {
						position = { x = b.x, y = b.y, z = b.z or 0 }, sprite = 3, spriteOffset = 1,
						color = 0, aimMode = 1, count1 = 1, count2 = 1,
						speed1 = 0.0, speed2 = 0.0,
						angle1 = self:randomFloat(math.pi * 2) - math.pi, angle2 = 0,
						flags = 8, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
					}
					self:spawnBullets(enemy, props)
					changed = changed + 1
				end
			end
		end
		if ctx then ctx.int3 = changed end
	elseif id == 9 then
		local randomAngleModifier = self:randomFloat(math.pi * 2) - math.pi
		self:spawnParticles(12, enemy.position, 1, 0xffffffff)
		local pool = self:activeBulletPool()
		if pool then
			for i = 1, 640 do
				local b = pool[i]
				if bulletActive(b) and bulletHeight(b) < 30.0 and b.speed == 0.0 then
					b.exFlags = addFlag(b.exFlags, 0x10)
					b.spriteOffset = 2
					b.speed = 0.01
					b.timer = 0
					b.ex5Int0 = 120
					local dx, dy = enemy.position.x - b.x, enemy.position.y - b.y
					local distance = dx * dx + dy * dy
					if distance > 0.1 then distance = math.sqrt(distance) else distance = 0.0 end
					local angle = (distance * math.pi) / 256.0 + randomAngleModifier
					b.ex4AccelX, b.ex4AccelY = sincosMul(angle, 0.01)
				end
			end
		end
	elseif id == 10 then
		self:exInsStage6XFunc10(enemy)
	elseif id == 11 then
		local _unusedRandom = self:randomFloat(math.pi * 2) - math.pi
		self:spawnParticles(12, enemy.position, 1, 0xffffffff)
		local pool = self:activeBulletPool()
		if pool then
			for i = 1, 640 do
				local b = pool[i]
				if bulletActive(b) and bulletHeight(b) < 30.0 and b.speed == 0.0 then
					b.exFlags = addFlag(b.exFlags, 0x10)
					b.spriteOffset = 2
					b.speed = 0.01
					b.timer = 0
					b.ex5Int0 = 120
					local angle = self:randomFloat(math.pi * 2) - math.pi
					b.ex4AccelX, b.ex4AccelY = sincosMul(angle, 0.01)
				end
			end
		end
	elseif id == 12 then
		-- ExInsStage4Func12: spawn the enemy's bullet pattern 64px out along
		-- each active laser angle (utils::Rotate order; mutates bulletProps).
		local bp = enemy.bulletProps
		for i = 0, 7 do
			local l = enemy.lasers[i]
			if l and l.inUse then
				local angle = l.angle or 0
				local c, s = cos(angle), sin(angle)
				bp.position.x = c * 64 + s * 0 + enemy.position.x
				bp.position.y = c * 0 - s * 64 + enemy.position.y
				bp.position.z = enemy.position.z
				self:spawnBullets(enemy, bp)
			end
		end
	elseif id == 13 and ctx then
		-- ExInsStageXFunc13: six-call angle sweep of numPatterns bullets at
		-- (192,224) around the context float2/float3/float1 values.
		local numPatterns = param
		local bp = copyBulletShooter(enemy.bulletProps)
		local basePatternAngle = ctx.float2
		if ctx.int3 % 6 == 0 then
			local step = 0
			if numPatterns ~= 0 then step = toF32(ZUN_2PI / toF32(numPatterns)) end
			for _ = 0, numPatterns - 1 do
				local px, py = sincosMul(basePatternAngle, ctx.float3)
				bp.position.x = toF32(px + 192.0)
				bp.position.y = toF32(py + 224.0)
				bp.angle1 = toF32(basePatternAngle + ctx.float1)
				self:spawnBullets(enemy, bp)
				basePatternAngle = toF32(basePatternAngle + step)
			end
		end
		ctx.int3 = ctx.int3 + 1
	elseif id == 14 and ctx then
		-- ExInsStageXFunc14: spawn along each active enemy laser every 48px;
		-- var3 counts the active lasers.
		ctx.int3 = 0
		for i = 0, 7 do
			local l = enemy.lasers[i]
			if l and l.inUse then
				local positionMultiplier = l.startOffset or 0
				local c, s = cos(l.angle or 0), sin(l.angle or 0)
				local lpos = l.pos or {}
				local lx, ly = lpos.x or 0, lpos.y or 0
				while (l.endOffset or 0) > positionMultiplier do
					local bp = enemy.bulletProps
					bp.position.x = toF32(c * positionMultiplier + lx)
					bp.position.y = toF32(s * positionMultiplier + ly)
					bp.position.z = 0
					self:spawnBullets(enemy, bp)
					positionMultiplier = toF32(positionMultiplier + 48.0)
				end
				ctx.int3 = ctx.int3 + 1
			end
		end
	elseif id == 15 and ctx then
		-- ExInsStageXFunc15: small stationary bullets within 64px of a large
		-- bullet get a 0.01 acceleration away from the enemy; var3 counts the
		-- large bullets visited, then ExInsStage6XFunc10 runs.
		local pool = self:activeBulletPool()
		local totalIterations = 0
		if pool then
			for i = 1, 640 do
				local big = pool[i]
				if bulletActive(big) and bulletHeight(big) >= 30.0 then
					totalIterations = totalIterations + 1
					local ex, ey = enemy.position.x, enemy.position.y
					local enemyAngle = toF32(atan2(toF32(big.y - ey), toF32(big.x - ex)))
					for j = 1, 640 do
						local inner = pool[j]
						if bulletActive(inner) and bulletHeight(inner) < 30.0 and inner.speed == 0.0 then
							local dx = toF32(inner.x - big.x)
							local dy = toF32(inner.y - big.y)
							local distSq = toF32(toF32(dx * dx) + toF32(dy * dy))
							if toF32(math.sqrt(distSq)) < 64.0 then
								inner.exFlags = addFlag(inner.exFlags, 0x10)
								inner.speed = toF32(0.01)
								inner.timer = 0
								inner.ex5Int0 = 120
								local bulletsAngle = toF32(atan2(toF32(inner.y - ey), toF32(inner.x - ex)))
								inner.angle = toF32(toF32(toF32(bulletsAngle - enemyAngle) * 2.2) + enemyAngle)
								inner.ex4AccelX, inner.ex4AccelY = sincosMul(inner.angle, toF32(0.01))
								inner.spriteOffset = (inner.spriteOffset or 0) + 1
							end
						end
					end
				end
			end
		end
		self:exInsStage6XFunc10(enemy)
		ctx.int3 = totalIterations
	elseif id == 16 and ctx then
		-- ExInsStageXFunc16: var5 (counter1) is a popup countdown while
		-- param 0, then param 1 picks a random bullet block centre in float2
		-- and float3; both use the boss timer's 7200-frame timeout clamp.
		local remainingLife = truncToInt(enemy.life or 0)
		if (enemy.phaseTimer or 0) >= 7200 then remainingLife = 0 end
		local function rngRange(range)
			local u = self:randomU32()
			local z = toF32(toF32(toF32(u)) / 4294967296.0)
			return toF32(z * range)
		end
		if param == 0 then
			local ratio = toF32(toF32(toF32(remainingLife) * 1.0) / 6000.0)
			ctx.float3 = toF32(2.0 - ratio)
			ctx.counter1 = truncToInt((remainingLife * 240) / 6000) + 40
		else
			local rangeModifier = toF32(320.0 - toF32(toF32(toF32(remainingLife) * 160.0) / 6000.0))
			local half = toF32(rangeModifier / 2.0)
			ctx.float2 = toF32(rngRange(rangeModifier) + toF32(192.0 - half))
			rangeModifier = toF32(128.0 - toF32(toF32(toF32(remainingLife) * 64.0) / 6000.0))
			half = toF32(rangeModifier / 2.0)
			ctx.float3 = toF32(rngRange(rangeModifier) + toF32(96.0 - half))
		end
	end
end

function Sim:killAllEnemies(source)
	self.killAllCalls = self.killAllCalls + 1
	for i = 1, #self.enemies do
		local e = self.enemies[i]
		if not e._dead and not e.flags.isBoss then
			e.life = 0
			-- Non-interactable enemies with a death callback switch to it; the full
			-- damage/death pipeline is not part of this headless slice yet.
			if not e.flags.isInteractable and e.deathCallbackSub >= 0 and e.deathCallbackSub ~= Sim.INVALID_SUB then
				Ecl.SetContextSub(e, e.deathCallbackSub, self.engine)
				e.deathCallbackSub = Sim.NO_SUB
			end
		end
	end
end

------------------------------------------------------------------------ enemy lifecycle
function Sim:InBounds(enemy)
	local p = enemy.position
	local hw = (tonumber(enemy.primaryW) or (Sim.ENEMY_HALF_W * 2)) / 2
	local hh = (tonumber(enemy.primaryH) or (Sim.ENEMY_HALF_H * 2)) / 2
	if p.x + hw < 0 then return false end
	if p.x - hw > Sim.PLAYFIELD_W then return false end
	if p.y + hh < 0 then return false end
	if p.y - hh > Sim.PLAYFIELD_H then return false end
	return true
end

function Sim:allocEnemySlot()
	for s = 0, self.ENEMY_SLOT_MAX or 254 do
		if not self.slotUsed[s] then
			self.slotUsed[s] = true
			return s
		end
	end
	return nil
end

function Sim:DespawnEnemy(enemy, reason)
	if enemy._dead then return end
	enemy._dead = true
	if enemy.slot ~= nil then self.slotUsed[enemy.slot] = nil end
	enemy.flags.isSlotOccupied = false
	enemy._despawnReason = reason
	self.despawnCount = self.despawnCount + 1
	if enemy.flags.isBoss then
		-- Enemy::Despawn clears g_Gui.bossPresent but leaves bosses[] pointing at
		-- the (inactive) slot until the script's BOSS_SET(-1).
		local id = enemy.bossId
		self.bossPresent = false
		self.events[#self.events + 1] = { gameTick = self.tick, type = "boss_despawn", tick = self.timelineTime, id = id, reason = reason }
	end
end

-- Mirrors EnemyManager::SpawnEnemy: template defaults, SetContextSub, one
-- immediate RunEcl (which may set a boss, fire bullets or spawn children), then
-- life/score overrides. Returns the enemy even if its initial script deleted it.
function Sim:SpawnEnemy(subId, pos, life, itemDrop, score, parent)
	local enemy = Ecl.NewEnemy(pos, 1, itemDrop or 0, 100)
	enemy.flags.isInteractable = true
	enemy.flags.hasContactHitbox = true
	enemy.flags.isDamageable = true
	enemy.hitboxSize.x, enemy.hitboxSize.y, enemy.hitboxSize.z = 12.0, 12.0, 12.0
	enemy.flags.hasBeenInBounds = false
	enemy.startLife = life
	enemy.maxLife = 1
	enemy.score = 100
	enemy.itemDrop = itemDrop or 0
	enemy.deathCallbackSub = Sim.NO_SUB
	enemy.lifeCallbackThreshold = -1
	enemy.timerCallbackThreshold = -1
	enemy.bulletRankSpeedLow, enemy.bulletRankSpeedHigh = -0.5, 0.5
	enemy.subId = subId
	enemy.parent = parent
	enemy.spawnTick = self.timelineTime
	if life ~= nil and life >= 0 then enemy.life = life end
	self.spawnCount = self.spawnCount + 1
	self.spawnsBySub[subId] = (self.spawnsBySub[subId] or 0) + 1
	if type(subId) ~= "number" or subId < 0 or not self.engine.subs[subId + 1] then
		self.errors[#self.errors + 1] = { tick = self.timelineTime, reason = "invalid sub " .. tostring(subId) .. " in SpawnEnemy" }
		enemy._dead = true
		return enemy
	end
	enemy.currentContext = Ecl.NewContext(subId, 0, 0.0)
	-- EnemyManager::SpawnEnemy takes the lowest free fixed-pool slot; keep the
	-- dense list sorted by slot so the OnUpdate slot scan semantics match.
	local slot = self:allocEnemySlot()
	if not slot then
		self.errors[#self.errors + 1] = { tick = self.timelineTime, reason = "no free enemy slot" }
		enemy._dead = true
		return enemy
	end
	enemy.slot = slot
	local insertAt = #self.enemies + 1
	for j = 1, #self.enemies do
		if (self.enemies[j].slot or 9999) > slot then insertAt = j; break end
	end
	table.insert(self.enemies, insertAt, enemy)
	local ok, why = Ecl.Run(enemy, self.engine, self)
	if not ok then
		if why ~= "delete" then
			self.errors[#self.errors + 1] = { tick = self.timelineTime, subId = subId, reason = why, phase = "spawn" }
		end
		self:DespawnEnemy(enemy, why)
		return enemy
	end
	enemy.color = enemy.color or 0
	if life ~= nil and life >= 0 then enemy.life = life end
	if score ~= nil and score >= 0 then enemy.score = score end
	enemy.itemDrop = itemDrop or 0
	enemy.maxLife = enemy.life
	return enemy
end

function Sim:HandleLifeCallback(enemy)
	local subId = enemy.lifeCallbackSub
	enemy.life = enemy.lifeCallbackThreshold
	enemy.lifeCallbackThreshold = -1
	enemy.timerCallbackSub = enemy.deathCallbackSub
	enemy.stackDepth = 0
	if subId ~= nil and subId >= 0 and self.engine.subs[subId + 1] then
		Ecl.SetContextSub(enemy, subId, self.engine)
	else
		self.errors[#self.errors + 1] = { tick = self.timelineTime, subId = enemy.subId, reason = "invalid life callback sub " .. tostring(subId) }
	end
	self:killAllEnemies(enemy)
	self:resetRank(enemy)
	self.lifeCallbackCount = self.lifeCallbackCount + 1
	self.events[#self.events + 1] = { gameTick = self.tick, type = "life_callback", tick = self.timelineTime, subId = subId, enemy = enemy }
end

function Sim:HandleTimerCallback(enemy)
	local subId = enemy.timerCallbackSub
	if enemy.lifeCallbackThreshold > 0 then
		enemy.life = enemy.lifeCallbackThreshold
		enemy.lifeCallbackThreshold = -1
	end
	enemy.timerCallbackThreshold = -1
	enemy.timerCallbackSub = enemy.deathCallbackSub
	enemy.phaseTimer = 0
	enemy.stackDepth = 0
	if subId ~= nil and subId >= 0 and self.engine.subs[subId + 1] then
		Ecl.SetContextSub(enemy, subId, self.engine)
	else
		self.errors[#self.errors + 1] = { tick = self.timelineTime, subId = enemy.subId, reason = "invalid timer callback sub " .. tostring(subId) }
	end
	if not enemy.flags.isTimeoutSpell then
		if self.onTimerCallbackClear then self.onTimerCallbackClear(self, enemy) end
	end
	self:killAllEnemies(enemy)
	self:resetRank(enemy)
	self.timerCallbackCount = self.timerCallbackCount + 1
	self.events[#self.events + 1] = { gameTick = self.tick, type = "timer_callback", tick = self.timelineTime, subId = subId, enemy = enemy }
end

-- GameManager::OnUpdate score smoothing and extend-life thresholds.
function Sim:updateGameManager()
	local score = self.score or 0
	if score >= Sim.MAX_SCORE + 1 then
		score = Sim.MAX_SCORE - 9
		self.score = score
	end
	local guiScore = self.guiScore or 0
	if score ~= guiScore then
		if score < guiScore then
			score = guiScore
			self.score = score
		end
		local increment = floor((score - guiScore) / 32)
		if increment >= Sim.GUI_SCORE_STEP then
			increment = Sim.GUI_SCORE_STEP
		elseif increment < 10 then
			increment = 10
		end
		increment = increment - (increment % 10)
		if (self.nextScoreIncrement or 0) < increment then self.nextScoreIncrement = increment end
		if guiScore + self.nextScoreIncrement > score then
			self.nextScoreIncrement = score - guiScore
		end
		guiScore = guiScore + self.nextScoreIncrement
		if guiScore >= score then
			self.nextScoreIncrement = 0
			guiScore = score
		end
		self.guiScore = guiScore
		local earned = self.livesEarned or 0
		if earned >= 0 and Sim.EXTRA_LIVES_SCORES[earned + 1] and Sim.EXTRA_LIVES_SCORES[earned + 1] <= guiScore then
			if self.player and ((self.player.lives or 0) - 1) < 8 then
				self.player.lives = self.player.lives + 1
				self:playSfx(28) -- SOUND_1UP
			end
			if self.combat then self.combat:increaseSubrank(200) end
			self.livesEarned = earned + 1
			self.events[#self.events + 1] = { gameTick = self.tick, type = "extend", tick = self.timelineTime, guiScore = guiScore }
		end
		if (self.highScore or 0) < guiScore then self.highScore = guiScore end
	end
	self.gameFrames = (self.gameFrames or 0) + 1
end

------------------------------------------------------------------------ timeline
local function timelineWords(entry)
	local a = entry.args or {}
	local x, y, z = f32(a[1] or 0), f32(a[2] or 0), f32(a[3] or 0)
	local packed = a[4] or 0
	local life = s32(packed % 65536)
	local itemDrop = floor(packed / 65536) % 65536
	if itemDrop >= 32768 then itemDrop = itemDrop - 65536 end
	return x, y, z, life, itemDrop, s32(a[5] or 0)
end

local function randomizePosition(self, x, y, z)
	-- TIMELINE_POS_NOT_SET: values <= -990 ask for a random coordinate.
	if x <= -990.0 then x = self:randomFloat(Sim.PLAYER_AREA_W) end
	if y <= -990.0 then y = self:randomFloat(Sim.PLAYER_AREA_H) end
	if z <= -990.0 then z = self:randomFloat(800.0) end
	return x, y, z
end

-- Returns true when this timeline entry blocks until a message/boss finishes.
function Sim:HandleTimelineEntry(entry)
	local op, arg = entry.op, entry.arg
	-- Blocking entries (MSG_WAIT / BOSS_WAIT) retry on the same timeline index;
	-- count each timeline entry once.
	if self.countedTimelineIndex ~= self.timelineIndex then
		self.countedTimelineIndex = self.timelineIndex
		self.timelineOps[op] = (self.timelineOps[op] or 0) + 1
		self.timelineEntriesProcessed = self.timelineEntriesProcessed + 1
	end

	local isCreate = op == 0 or op == 2 or op == 4 or op == 6
	local isDummy = op == 1 or op == 3 or op == 5 or op == 7
	if isCreate or isDummy then
		self.spawnsByTimelineOp[op] = (self.spawnsByTimelineOp[op] or 0) + 1
		if not self.bossPresent then
			local x, y, z, life, itemDrop, score = timelineWords(entry)
			if op == 4 or op == 5 or op == 6 or op == 7 then
				x, y, z = randomizePosition(self, x, y, z)
			end
			if isDummy then
				life, itemDrop, score = -1, Sim.ITEM_RANDOM_ITEM, -1
			end
			local enemy = self:SpawnEnemy(arg, { x = x, y = y, z = z }, life, itemDrop, score)
			if op == 2 or op == 3 or op == 6 or op == 7 then
				enemy.flags.mirrored = true
			end
			return false
		end
		return false
	elseif op == 8 then -- TIMELINE_OPCODE_MSG_READ
		local scriptId = arg
		if self.difficulty == 0 and self.stageId == 5 and arg == 1 then
			scriptId = (self.character or 0) * 10 + 3
		else
			scriptId = arg + (self.character or 0) * 10
		end
		self.msgActive = true
		self.msgScript = arg
		self.msgScriptId = scriptId
		if self.timedDialogue then
			self.msgTimer = 0
			self.msgFramesElapsed = 0
			self.msgInstrIndex = 1
			self.msgIgnoreWait = 0
		end
		self.dialogueReads[#self.dialogueReads + 1] = { tick = self.timelineTime, script = arg, gameTick = self.tick }
		self.events[#self.events + 1] = { gameTick = self.tick, type = "dialogue_read", tick = self.timelineTime, script = arg }
		return false
	elseif op == 9 then -- TIMELINE_OPCODE_MSG_WAIT
		if self.msgActive then
			if self.autoAdvanceDialogue then
				self.msgActive = false
				self.msgAdvances = self.msgAdvances + 1
				self.events[#self.events + 1] = { gameTick = self.tick, type = "dialogue_advance", tick = self.timelineTime }
				return false
			elseif self.timedDialogue and (self.msgIgnoreWait or 0) > 0 then
				-- Gui::MsgWait returns false while ECLRESUME's ignore counter is set.
				return false
			end
			self.timelineTime = self.timelineTime - 1
			return true
		end
		return false
	elseif op == 10 then -- TIMELINE_OPCODE_BOSS_INTERRUPT
		local a = entry.args or {}
		local bossId, interrupt = a[1] or 0, a[2] or 0
		local boss = self.bosses[bossId]
		if boss then
			boss.pendingInterrupt = interrupt
			self.events[#self.events + 1] = { gameTick = self.tick, type = "boss_interrupt", tick = self.timelineTime, bossId = bossId, interrupt = interrupt }
		else
			-- Source dereferences bosses[bossId] unconditionally; Stage 3's
			-- skipped-dialogue route reaches this while the boss pre-spawn
			-- explosion script has not executed BOSS_SET yet. Defer the
			-- interrupt until that enemy becomes boss instead of crashing.
			self.pendingBossInterrupts[bossId] = interrupt
			self.warnings[#self.warnings + 1] = { tick = self.timelineTime, reason = "boss interrupt deferred without boss " .. tostring(bossId) }
			self.events[#self.events + 1] = { gameTick = self.tick, type = "boss_interrupt_deferred", tick = self.timelineTime, bossId = bossId, interrupt = interrupt }
		end
		return false
	elseif op == 11 then -- TIMELINE_OPCODE_PLAYER_POWER
		self.playerPower = arg
		self.power = arg
		self.powerChanges = self.powerChanges + 1
		self.events[#self.events + 1] = { gameTick = self.tick, type = "player_power", tick = self.timelineTime, power = arg }
		return false
	elseif op == 12 then -- TIMELINE_OPCODE_BOSS_WAIT
		local bossId = arg or 0
		local boss = self.bosses[bossId]
		if boss and not boss._dead and boss.flags.isSlotOccupied then
			self.timelineTime = self.timelineTime - 1
			return true
		end
		return false
	end
	-- Unknown timeline opcode: advance as the original does.
	return false
end

function Sim:RunTimeline()
	-- EnemyManager::RunEclTimeline raises the subrank once per timer period
	-- while no dialogue is active: 10*4*60 frames minus 4*60 per lost life.
	if self.combat and not self.msgActive then
		local livesRemaining = (self.player and self.player.lives or 1) - 1
		if livesRemaining < 0 then livesRemaining = 0 end
		local subrankIncreaseFrame = 10 * 4 * 60 - livesRemaining * 4 * 60
		if subrankIncreaseFrame > 0 and self.timelineTime > 0
			and self.timelineTime % subrankIncreaseFrame == 0 then
			self.combat:increaseSubrank(100)
		end
	end
	local tl = self.timeline
	while self.timelineIndex <= #tl do
		local entry = tl[self.timelineIndex]
		if self.timelineTime == entry.time then
			local blocked = self:HandleTimelineEntry(entry)
			if blocked then return end
		elseif self.timelineTime < entry.time then
			break
		end
		self.timelineIndex = self.timelineIndex + 1
	end
	if not self.msgActive then self.gameplayTicks = self.gameplayTicks + 1 end
end

-- Source GuiImpl::RunMsg for reference traces (no button skip input): timed
-- dialogue scripts advance on their own instruction times/waits while
-- MSG_WAIT parks the timeline; ECLRESUME lets one timeline tick through.
function Sim:updateTimedDialogue()
	if not self.timedDialogue then return end
	if self.isTimeStopped then return end
	-- UpdateStageElements runs before RunMsg in Gui::OnUpdate.
	if self.stageResultsFinished == 1 then self:applyStageResultsBonus() end
	if not self.msgActive then return end
	local dlg = self.dialogue
	local scripts = dlg and dlg.scripts
	local scriptId = self.msgScriptId or self.msgScript
	local script = scripts and scripts[scriptId]
	if not script then return end
	if (self.msgIgnoreWait or 0) > 0 then self.msgIgnoreWait = self.msgIgnoreWait - 1 end
	local timer = self.msgTimer or 0
	local idx = self.msgInstrIndex or 1
	local instr = script[idx]
	while instr and timer >= (instr.t or 0) do
		local op = instr.o
		if op == 0 then -- MSGDELETE: returns before ticking the timer
			self.msgActive = false
			self.msgInstrIndex = idx
			self.msgAdvances = (self.msgAdvances or 0) + 1
			self.events[#self.events + 1] = { gameTick = self.tick, type = "dialogue_advance", tick = self.timelineTime }
			return
		elseif op == 3 then -- TEXTDIALOGUE resets the wait counter
			self.msgFramesElapsed = 0
		elseif op == 4 then -- WAIT pauses the script timer until enough frames
			local wait = (instr.a and instr.a[1]) or 0
			if (self.msgFramesElapsed or 0) < wait then
				self.msgFramesElapsed = (self.msgFramesElapsed or 0) + 1
				self.msgInstrIndex = idx
				return
			end
		elseif op == 6 then -- ECLRESUME: one timeline tick ignores MSG_WAIT
			self.msgIgnoreWait = (self.msgIgnoreWait or 0) + 1
		elseif op == 9 then -- STAGERESULTS: next tick applies the clear bonus
			self.stageResultsFinished = 1
			if (self.stageId or 1) >= 6 then
				-- Source: stages 6+ set g_GameManager.extraLives = 0xff (i8 -1).
				self.livesEarned = -1
			end
		end
		idx = idx + 1
		instr = script[idx]
	end
	if not instr then
		self.msgActive = false
		self.msgInstrIndex = idx
		return
	end
	self.msgInstrIndex = idx
	self.msgTimer = timer + 1
end

-- Gui::UpdateStageElements stage-clear results bonus (applied the tick after
-- MSG_OPCODE_STAGERESULTS sets finishedStage = 1).
function Sim:applyStageResultsBonus()
	if self.stageResultsFinished ~= 1 then return end
	local stageScore = 0
	local currentStage = self.stageId or 1
	stageScore = stageScore + currentStage * 1000
	stageScore = stageScore + (self.graze or 0) * 10
	stageScore = stageScore + (self.power or 0) * 100
	stageScore = stageScore * (self.pointItems or 0)
	if currentStage >= 6 then
		stageScore = stageScore + ((self.player.lives or 1) - 1) * 3000000
		stageScore = stageScore + (self.player.bombs or 0) * 1000000
	end
	local diff = self.difficulty or 1
	if diff == 0 then
		stageScore = floor(stageScore / 2)
		stageScore = stageScore - (stageScore % 10)
	elseif diff == 2 then
		stageScore = floor(stageScore * 12 / 10)
		stageScore = stageScore - (stageScore % 10)
	elseif diff == 3 then
		stageScore = floor(stageScore * 15 / 10)
		stageScore = stageScore - (stageScore % 10)
	elseif diff == 4 then
		stageScore = floor(stageScore * 2)
		stageScore = stageScore - (stageScore % 10)
	end
	self.stageScoreBonus = stageScore
	self.score = self.score + stageScore
	self.stageResultsFinished = 2
end

------------------------------------------------------------------------ 60 Hz step
function Sim:Step()
	if not self._gmUpdatedThisTick then
		self:updateGameManager()
	else
		self._gmUpdatedThisTick = false
	end
	if self.ticksSinceSpellcardStarted ~= nil and self.spellcardActive then
		self.ticksSinceSpellcardStarted = self.ticksSinceSpellcardStarted + 1
	end
	self:RunTimeline()
	-- Mirror EnemyManager::OnUpdate's fixed slot scan: visit active enemies in
	-- ascending pool-slot order; enemies spawned during the loop into a later
	-- slot ARE visited this tick, while ones reusing an already-passed slot
	-- wait until the next tick. Manually injected test enemies get a slot.
	for i = 1, #self.enemies do
		if self.enemies[i].slot == nil then
			self.enemies[i].slot = self:allocEnemySlot() or i
		end
	end
	table.sort(self.enemies, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
	local serial = (self._stepSerial or 0) + 1
	self._stepSerial = serial
	local cursorSlot = -1
	while true do
		local enemy
		for idx = 1, #self.enemies do
			local e = self.enemies[idx]
			if not e._dead and e._tickStamp ~= serial and (e.slot or 0) > cursorSlot then
				enemy = e
				break
			end
		end
		if not enemy then break end
		enemy._tickStamp = serial
		cursorSlot = enemy.slot or 0
		do
			if (enemy.hitFlash or 0) > 0 then enemy.hitFlash = enemy.hitFlash - 1 end
			local dir = enemy.flags.mirrored and -1 or 1
			local dt = self.speedScale
			local p, sp = enemy.position, enemy.axisSpeed
			-- Enemy::Move stores f32 position components each tick; quantizing
			-- matches source bounds/tangency decisions (e.g. Stage 4 y=-16).
			p.x = toF32(p.x + dt * sp.x * dir)
			p.y = toF32(p.y + dt * sp.y)
			p.z = toF32(p.z + dt * sp.z)
			clampPos(enemy)

			local inBounds = self:InBounds(enemy)
			if not enemy.flags.hasBeenInBounds and inBounds then enemy.flags.hasBeenInBounds = true end
			if enemy.flags.hasBeenInBounds and not inBounds then
				self:DespawnEnemy(enemy, "out_of_bounds")
			else
				if enemy.flags.isBoss and enemy.timerCallbackThreshold >= 0 then
					self.spellcardSecondsRemaining = truncToInt((enemy.timerCallbackThreshold - enemy.phaseTimer) / 60)
				end
				if enemy.lifeCallbackThreshold >= 0 and enemy.life < enemy.lifeCallbackThreshold then
					self:HandleLifeCallback(enemy)
				end
				if enemy.timerCallbackThreshold >= 0 and enemy.phaseTimer >= enemy.timerCallbackThreshold then
					self:HandleTimerCallback(enemy)
				end
				clampPos(enemy)
				local ok, why = Ecl.Run(enemy, self.engine, self)
				if not ok then
					if why ~= "delete" then
						self.errors[#self.errors + 1] = {
							tick = self.timelineTime, subId = enemy.currentContext.subId,
							enemySub = enemy.subId, reason = why,
						}
					end
					self:DespawnEnemy(enemy, why)
				else
					clampPos(enemy)
					if self.combat and self.combat.applyEnemyDamage then
						self.combat:applyEnemyDamage(enemy)
					end
					if not enemy._dead and not self.isTimeStopped then enemy.phaseTimer = enemy.phaseTimer + 1 end
				end
			end
		end
	end

	local alive = {}
	for j = 1, #self.enemies do
		if not self.enemies[j]._dead then alive[#alive + 1] = self.enemies[j] end
	end
	self.enemies = alive
	self.timelineTime = self.timelineTime + 1
	self.tick = self.tick + 1
	self:updateTimedDialogue()
end

function Sim:Run(ticks, stopWhen)
	for _ = 1, ticks do
		self:Step()
		if stopWhen and stopWhen(self) then break end
	end
	return self
end

-- Convenience for tests: name of the first error, or nil.
function Sim:FirstError()
	local e = self.errors[1]
	if not e then return nil end
	return string.format("tick %s sub %s/%s: %s", tostring(e.tick), tostring(e.subId), tostring(e.enemySub), tostring(e.reason))
end

-- Self-contained full-Stage-1 headless check used by /fpttouhou simtest and
-- the UI button. It runs 16,000 ticks on Normal in the client's Lua runtime.
function Sim.SelfTest(eclData)
	local ok, detail = pcall(function()
		local s = Sim.New(eclData, { difficulty = 1, seed = 0x1234, autoAdvanceDialogue = true })
		s:Run(16000)
		if #s.errors > 0 then error("runtime error: " .. tostring(s:FirstError())) end
		if s.timelineIndex ~= #s.timeline + 1 then error("timeline not fully consumed") end
		if s.spawnCount ~= 187 then error("expected 187 spawns, got " .. tostring(s.spawnCount)) end
		if #s.enemies ~= 0 or s.bossPresent then error("enemies/boss still present at tick 16000") end
		if s.bulletPatternCount ~= 889 then error("expected 889 bullet patterns, got " .. tostring(s.bulletPatternCount)) end
		if #s.dialogueReads ~= 2 then error("expected 2 dialogue reads") end
		if s.spellcardCount ~= 2 or s.spellcardEndCount ~= 2 then error("expected two completed spellcards") end
		local starts, despawns = {}, {}
		for _, ev in ipairs(s.events) do
			if ev.type == "spellcard_start" then starts[#starts + 1] = ev.gameTick or ev.tick end
			if ev.type == "boss_despawn" then despawns[#despawns + 1] = ev.gameTick or ev.tick end
		end
		if starts[1] ~= 7381 or starts[2] ~= 10681 then error("spellcard start ticks differ from 7381/10681") end
		if despawns[#despawns] ~= 15241 then error("final boss despawn tick differs from 15241") end
		if s.timerCallbackCount ~= 5 then error("expected 5 timer callbacks, got " .. tostring(s.timerCallbackCount)) end
		if s.despawnCount ~= 187 then error("expected 187 despawns, got " .. tostring(s.despawnCount)) end
		return string.format("Normal Stage 1: 187 spawns, 889 bullet patterns, spellcards at %d/%d, final boss leaves at %d, 0 errors",
			starts[1], starts[2], despawns[#despawns])
	end)
	if ok then return true, detail end
	return false, tostring(detail)
end

return Sim
