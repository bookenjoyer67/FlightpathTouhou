-- F1.2: bullet templates, spawn-effect states, EX flags, particle RNG, items
-- and laser hazards, checked against BulletManager/ItemManager/Player source.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

dofile(H.ADDON_DIR .. "/src/core.lua")
dofile(H.ADDON_DIR .. "/src/ecl.lua")
dofile(H.ADDON_DIR .. "/src/stage1_sim.lua")
dofile(H.ADDON_DIR .. "/src/stage1_combat.lua")
local Sim = FlightpathTouhou.StageSim
local Ecl = FlightpathTouhou.Ecl
local Combat = FlightpathTouhou.Combat
local OP = Ecl.OP

local function close(a, b, eps) return math.abs(a - b) <= (eps or 1e-4) end
local function staticData()
	return { subs = { { { frame = 1000000, op = OP.NOP, offset = 0, args = {} } } }, timeline = {} }
end
local function newSim(seed)
	return Sim.New(staticData(), { difficulty = 1, seed = seed or 0x1234 })
end
local function makeAlive(s)
	s.player.state = Combat.PLAYER_STATE_ALIVE
	s.player.stateTimer = 0
	s.player.respawnTimer = 6
	s.player.invulnerable = 0
	s.player.bulletGracePeriod = 0
end
local function attachAlive(s, opts)
	local c = Combat.Attach(s, opts or { godMode = true })
	makeAlive(s)
	return c
end
local function props(overrides)
	local p = {
		position = { x = 200, y = 200, z = 0 }, sprite = 0, color = 1, aimMode = 1,
		count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	}
	for k, v in pairs(overrides or {}) do p[k] = v end
	return p
end
local function spawnOne(s, c, overrides)
	c:spawnPattern(props(overrides))
	local b
	for i = 1, 640 do
		if c.enemyBullets[i] and c.enemyBullets[i].active then
			if not b then b = c.enemyBullets[i] end
		end
	end
	return b
end
local function activeInPool(c)
	local t = {}
	for i = 1, 640 do
		local b = c.enemyBullets[i]
		if b and b.active then t[#t + 1] = b end
	end
	return t
end

-- ---------------------------------------------------------------- templates
-- grazeSize/sprite dimensions from BulletManager::AddedCallback + etama3/4.
local expectedTemplates = {
	{ 8, 8, 4 }, { 16, 16, 6 }, { 14, 16, 4 }, { 16, 16, 6 }, { 14, 16, 5 },
	{ 14, 16, 4 }, { 32, 32, 16 }, { 30, 30, 11 }, { 32, 32, 9 }, { 64, 64, 32 },
}
for sprite = 0, 9 do
	local c = attachAlive(newSim(), { godMode = true })
	c:cancelEnemyBullets()
	c.nextBulletIndex = 0
	local b = spawnOne(c.sim, c, { sprite = sprite, flags = 0 })
	local ex = expectedTemplates[sprite + 1]
	H.eq(b.grazeSize, ex[3], "sprite " .. sprite .. " grazeSize")
	H.eq(b.spriteW, ex[1], "sprite " .. sprite .. " width")
	H.eq(b.spriteH, ex[2], "sprite " .. sprite .. " height")
	H.eq(b.state, Combat.BULLET_STATE_ACTIVE, "sprite " .. sprite .. " flags 0 starts active")
	c:cancelEnemyBullets()
end

-- Graze sizes are actually used by the player collision check: a pellet at
-- 30 px does not graze, a bubble at the same distance does.
local function grazeAt(sprite)
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	makeAlive(s)
	s.player.x, s.player.y = 100, 100
	local d = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	s.enemies[1] = d
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = sprite, position = { x = 130, y = 100, z = 0 }, aimMode = 1,
		speed1 = 0, speed2 = 0, flags = 0 }))
	s:Step()
	return c.grazes
end
H.eq(grazeAt(0), 0, "pellet 30 px away does not graze (graze 4 + 20 margin)")
H.eq(grazeAt(9), 1, "bubble 30 px away grazes (graze 32 + 20 margin)")

-- ------------------------------------------------------ spawn effect states
local function spawnStateAfter(sprite, flag, steps)
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = sprite, flags = flag, speed1 = 10, speed2 = 10, angle1 = 0, aimMode = 1 }))
	local b
	for i = 1, 640 do if c.enemyBullets[i] and c.enemyBullets[i].active then b = c.enemyBullets[i] break end end
	local startState = b.state
	for _ = 1, steps do s:Step() end
	return startState, b.state, b
end
local function stateTest(sprite, flag, state, duration, label)
	local s0 = spawnStateAfter(sprite, flag, duration - 1)
	H.eq(s0, state, label .. " spawn state")
	local _, stBefore = spawnStateAfter(sprite, flag, duration - 1)
	H.eq(stBefore, state, label .. " still spawn state after " .. (duration - 1) .. " ticks")
	local _, stAt = spawnStateAfter(sprite, flag, duration)
	H.eq(stAt, Combat.BULLET_STATE_ACTIVE, label .. " becomes active on tick " .. duration)
end
stateTest(0, 2, Combat.BULLET_STATE_SPAWN_FAST, 10, "pellet fast")
stateTest(0, 4, Combat.BULLET_STATE_SPAWN_NORMAL, 16, "pellet normal")
stateTest(0, 8, Combat.BULLET_STATE_SPAWN_SLOW, 32, "pellet slow")
stateTest(1, 2, Combat.BULLET_STATE_SPAWN_FAST, 10, "ring ball fast")
stateTest(6, 2, Combat.BULLET_STATE_SPAWN_FAST, 32, "big ball fast")
stateTest(9, 2, Combat.BULLET_STATE_SPAWN_FAST, 24, "bubble fast")

-- Spawn-state movement: double speed/2 while the effect plays, full speed on
-- the transition tick.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 2, speed1 = 10, speed2 = 10, angle1 = 0, aimMode = 1,
		position = { x = 100, y = 200, z = 0 } }))
	for _ = 1, 9 do s:Step() end
	local b = activeInPool(c)[1]
	H.near(b.x, 100 + 9 * 5, 1e-3, "state-2 bullet moves at velocity/2 for 9 ticks")
	H.eq(b.state, Combat.BULLET_STATE_SPAWN_FAST, "still state 2 on tick 9")
	s:Step()
	H.eq(b.state, Combat.BULLET_STATE_ACTIVE, "state 1 on tick 10")
	-- The transition tick still runs the state-2 half move, then falls through
	-- to state 1 and also applies the full-velocity move (source fallthrough).
	H.near(b.x, 100 + 9 * 5 + 5 + 10, 1e-3, "transition tick does half + full velocity")
end

-- State-5 donut fade: 11 visible ticks then removed on the 12th update.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0, speed1 = 0, speed2 = 0 }))
	local b = activeInPool(c)[1]
	c:removeAllBullets(false)
	H.eq(b.state, Combat.BULLET_STATE_DESPAWN, "removeAllBullets(false) enters state 5")
	for _ = 1, 11 do s:Step() end
	H.eq(b.active, true, "state-5 bullet visible for 11 ticks")
	H.eq(b.state, Combat.BULLET_STATE_DESPAWN, "still state 5 on tick 11")
	s:Step()
	H.eq(b.active, false, "state-5 bullet removed on tick 12")
	H.eq(c.activeEnemyBullets, 0, "active count decremented on removal")
end

-- ---------------------------------------------------------------- EX flags
-- 0x1 speedup: speed = base + (5 - timer*5/16) for timer 0..16.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 1, speed1 = 2, speed2 = 2, angle1 = 0, aimMode = 1 }))
	local b = activeInPool(c)[1]
	s:Step() -- timer 0: speed 2 + 5 = 7
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 7, 1e-3, "speedup timer 0 adds 5")
	H.eq(b.timer, 1, "timer increments after update")
	for _ = 1, 8 do s:Step() end -- timer 8
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 2 + 5 - 8 * 5 / 16, 1e-3, "speedup timer 8")
	for _ = 1, 8 do s:Step() end -- timer 16
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 2, 1e-3, "speedup timer 16 is base speed")
	H.check(b.exFlags % 2 == 1, "speedup flag still set at timer 16")
	s:Step() -- timer 17 clears flag
	H.eq(b.exFlags, 0, "speedup flag clears on timer 17")
end

-- 0x10 acceleration: velocity += acceleration * dt until timer >= exInts[0].
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x10, speed1 = 2, speed2 = 2, angle1 = 0, aimMode = 1,
		exInts = { 5, 0, 0, 0 }, exFloats = { 0.5, math.pi / 2, 0, 0 } }))
	local b = activeInPool(c)[1]
	for _ = 1, 5 do s:Step() end
	H.near(b.vx, 2.0, 1e-4, "acceleration leaves vx unchanged")
	H.near(b.vy, 2.5, 1e-4, "acceleration adds 0.5 vy per tick for 5 ticks")
	s:Step()
	H.near(b.vy, 2.5, 1e-4, "acceleration stops when timer reaches exInts[0]")
	H.eq(b.exFlags, 0, "acceleration flag cleared")
end

-- 0x20 angle/speed change: angle += exFloats[1], speed += exFloats[0] per tick.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x20, speed1 = 2, speed2 = 2, angle1 = 0, aimMode = 1,
		exInts = { 3, 0, 0, 0 }, exFloats = { 0.5, 0.25, 0, 0 } }))
	local b = activeInPool(c)[1]
	s:Step()
	H.near(b.angle, 0.25, 1e-4, "angle speed adds exFloats[1]")
	H.near(b.speed, 2.5, 1e-4, "speed adds exFloats[0]")
	H.near(b.vx, math.cos(0.25) * 2.5, 1e-4, "velocity recomputed from angle and speed")
	for _ = 1, 3 do s:Step() end
	H.eq(b.exFlags, 0, "angle/speed flag clears at exInts[0]")
end

-- 0x40 direction change: rotate by exFloats[0] every interval and reset speed.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x40, speed1 = 4, speed2 = 4, angle1 = 0, aimMode = 1,
		exInts = { 2, 2, 0, 0 }, exFloats = { math.pi / 2, 1.0, 0, 0 } }))
	local b = activeInPool(c)[1]
	s:Step() -- timer 0
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 4, 1e-3, "direction-change bullet starts at base speed")
	s:Step() -- timer 1: still interpolating (timer < interval*(num+1)=2); speed = 4 - (1*4)/2 = 2
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 2, 1e-3, "direction-change decay tick 1")
	s:Step() -- timer 2: triggers; angle += pi/2, speed = 1
	H.near(b.angle, math.pi / 2, 1e-4, "direction-change rotates angle")
	H.near(math.sqrt(b.vx * b.vx + b.vy * b.vy), 1.0, 1e-3, "direction-change resets speed")
	H.eq(b.dirChangeNumTimes, 1, "direction-change count 1")
	for _ = 1, 2 do s:Step() end -- timer 4 triggers second time and clears flag (max 2)
	H.eq(b.exFlags, 0, "direction-change flag clears after max times")
end

-- 0x100 angle set and 0x80 angle to player.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	makeAlive(s)
	s.player.x, s.player.y = 200, 400
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x100, speed1 = 2, speed2 = 2, angle1 = 0,
		position = { x = 100, y = 100, z = 0 },
		exInts = { 1, 1, 0, 0 }, exFloats = { 1.5, 3.0, 0, 0 } }))
	local b = activeInPool(c)[1]
	s:Step()
	H.eq(b.exFlags, 0x100, "angle-set waits for its interval")
	s:Step()
	H.near(b.angle, 1.5, 1e-4, "angle-set sets angle to exFloats[0]")
	H.near(b.speed, 3.0, 1e-4, "angle-set sets speed to exFloats[1]")
	H.eq(b.exFlags, 0, "angle-set flag clears after one trigger")
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x80, speed1 = 2, speed2 = 2, angle1 = 0,
		position = { x = 100, y = 100, z = 0 },
		exInts = { 1, 1, 0, 0 }, exFloats = { 0.5, 3.0, 0, 0 } }))
	b = activeInPool(c)[1]
	s:Step()
	s:Step()
	H.near(b.angle, math.atan2(400 - 100, 200 - 102) + 0.5, 1e-4, "angle-to-player aims at player plus rotation")
	H.eq(b.exFlags, 0, "angle-to-player flag clears")
end

-- 0x400 bounce TBLR: reflects off x and y edges, max bounces from exInts[0].
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 0, flags = 0x400, speed1 = 40, speed2 = 40, angle1 = 0,
		position = { x = 380, y = 200, z = 0 },
		exInts = { 1, 0, 0, 0 }, exFloats = { 40, 0, 0, 0 } }))
	local b = activeInPool(c)[1]
	s:Step() -- moves to x=420 (out of bounds); bounce flips angle to -pi, x stays 420? no, reflection happens before move only when already out
	H.eq(b.active, true, "bounce bullet survives leaving the field once")
	s:Step() -- now out of bounds at start: reflect angle -> -pi (moving left), speed reset, numTimes 1, flag cleared
	H.eq(b.exFlags, 0, "bounce flag clears after max bounces")
	H.check(b.vx < 0, "bounce reflects x velocity to the left")
	-- Once the bounce flag is gone, leaving the field removes the bullet.
	b.x = 420
	b.vx, b.vy = 40, 0
	b.outOfBoundsTime = 0
	s:Step()
	H.eq(b.active, false, "bullet removed once bounce flag is gone and it is out of bounds")
end

-- Normal bullets are removed immediately when they leave the field, using the
-- sprite dimensions (rice 14x16 vs pellet 8x8).
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	c:cancelEnemyBullets(); c.nextBulletIndex = 0
	c:spawnPattern(props({ sprite = 2, flags = 0, speed1 = 10, speed2 = 10, angle1 = math.pi / 2,
		aimMode = 1, position = { x = 200, y = 440, z = 0 } }))
	local b = activeInPool(c)[1]
	-- rice height 16 => removed when y - 8 > 448, i.e. y > 456 (460 is out).
	s:Step()
	H.eq(b.active, true, "rice bullet at y=450 is still in bounds (half-height 8)")
	s:Step()
	H.eq(b.active, false, "rice bullet at y=460 is removed")
end

-- ------------------------------------------------------- particle RNG model
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	local gen = s.rngGeneration
	s:spawnParticles(8, { x = 100, y = 100, z = 0 }, 1, 0)
	H.eq(s.rngGeneration, gen + 1, "particle script 13 consumes 1 RNG call at spawn")
	c:updateEffects()
	H.eq(s.rngGeneration, gen + 1 + 4, "RandomSplash callback consumes 4 RNG calls on first update")
	gen = s.rngGeneration
	s:spawnParticles(0, { x = 0, y = 0, z = 0 }, 3, 0)
	H.eq(s.rngGeneration, gen, "effect 0 has no spawn RNG")
	c:updateEffects()
	H.eq(s.rngGeneration, gen, "effect 0 has no callback RNG")
	gen = s.rngGeneration
	s:spawnParticles(17, { x = 0, y = 0, z = 0 }, 1, 0)
	c:updateEffects()
	H.eq(s.rngGeneration, gen + 2, "Attract effect 17 consumes 2 RNG calls on first update")
end

-- ------------------------------------------------------------------- items
do
	-- State-2 death drop: two random floats for target, 60-tick interpolation.
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	local gen = s.rngGeneration
	local it = c:spawnItem(100, 100, Combat.ITEM_POWER_SMALL, 2)
	H.eq(s.rngGeneration, gen + 4, "state-2 item spawn consumes two float draws (4 RNG calls)")
	H.check(it.targetX >= 48 and it.targetX <= 336, "state-2 target x in 48..336")
	H.check(it.targetY >= -64 and it.targetY <= 128, "state-2 target y in -64..128")
	s:Step()
	H.near(it.x, 100, 1e-3, "state-2 tick 0 stays at the start position")
	H.eq(it.state, 2, "state stays 2 during interpolation")
	for _ = 1, 59 do s:Step() end -- timer 59: f = 59/60
	H.near(it.x, it.targetX * (59 / 60) + 100 * (1 / 60), 1e-2, "state-2 reaches f=59/60")
	H.near(it.y, it.targetY * (59 / 60) + 100 * (1 / 60), 1e-2, "state-2 reaches f=59/60 in y")
	local x59, y59 = it.x, it.y
	s:Step() -- timer 60: startPosition cleared, position no longer interpolates
	H.near(it.x, x59, 1e-3, "state-2 stops interpolating at timer 60")
	H.near(it.y, y59, 1e-3, "state-2 y stops at timer 60")

	-- Point item scoring: top 100000, bottom 60000 - (y-128)*100 on Normal.
	local function collectAt(y)
		local s2 = newSim()
		local c2 = attachAlive(s2, { godMode = true })
		makeAlive(s2)
		s2.player.x, s2.player.y = 100, y
		local it2 = c2:spawnItem(100, y, Combat.ITEM_POINT, 1)
		it2.isMagnet = false
		-- state 1 would move toward the player; collect immediately on this tick after spawn
		local before = s2.score
		s2:Step()
		return s2.score - before
	end
	-- At y=100 the state-1 magnet moves the item toward the player, still top score.
	H.eq(collectAt(100), 100000, "point item at y<128 scores 100000 on Normal")

	-- Direct low-y vs high-y collection: place item and player, use state 0 stationary.
	local function collectStationary(y)
		local s2 = newSim()
		local c2 = attachAlive(s2, { godMode = true })
		makeAlive(s2)
		local it2 = c2:spawnItem(100, y, Combat.ITEM_POINT, 0)
		it2.startY = 0
		s2.player.x, s2.player.y = 100, y
		local before = s2.score
		c2:updateItems()
		return s2.score - before
	end
	H.eq(collectStationary(200), 60000 - (200 - 128) * 100, "point item y=200 scores 52800 on Normal")
	H.eq(collectStationary(100), 100000, "point item y=100 scores 100000 on Normal")

	-- Power, bomb, life, full power, point bullet.
	local s3 = newSim()
	local c3 = attachAlive(s3, { godMode = true })
	makeAlive(s3)
	s3.player.x, s3.player.y = 100, 100
	c3:spawnItem(100, 100, Combat.ITEM_POWER_SMALL, 0).startY = 0
	c3:spawnItem(100, 100, Combat.ITEM_POWER_BIG, 0).startY = 0
	c3:spawnItem(100, 100, Combat.ITEM_BOMB, 0).startY = 0
	c3:spawnItem(100, 100, Combat.ITEM_LIFE, 0).startY = 0
	c3:spawnItem(100, 100, Combat.ITEM_POINT_BULLET, 0).startY = 0
	local bombsBefore, livesBefore = s3.player.bombs, s3.player.lives
	c3:updateItems()
	H.eq(s3.power, 9, "power small +1 and power big +8")
	H.eq(s3.player.bombs, bombsBefore + 1, "bomb item adds a bomb")
	H.eq(s3.player.lives, livesBefore + 1, "life item adds a life")
	H.check(s3.score >= 10 + 10 + 500, "power and point-bullet score added")
	c3:spawnItem(100, 100, Combat.ITEM_FULL_POWER, 0).startY = 0
	c3:updateItems()
	H.eq(s3.power, 128, "full power item sets power 128")
	H.eq(c3.itemsCollected, 6, "six items collected")

	-- Falling items expire below the field (448 + 16).
	local s4 = newSim()
	local c4 = attachAlive(s4, { godMode = true })
	makeAlive(s4)
	local it4 = c4:spawnItem(100, 470, Combat.ITEM_POWER_SMALL, 0)
	c4:updateItems()
	H.eq(it4.active, false, "item below y=464 expires")
end

-- ------------------------------------------------------------------ lasers
local function laserProps(overrides)
	local lp = {
		position = { x = 100, y = 100, z = 0 }, sprite = 0, color = 1,
		aimMode = 1, angle1 = 0, speed1 = 0,
		startOffset = 0, endOffset = 100, maxLength = 100, maxWidth = 16,
		startTime = 4, duration = 5, despawnDuration = 3,
		hitboxStartTime = 0, hitboxEndDelay = 1, flags = 0,
	}
	for k, v in pairs(overrides or {}) do lp[k] = v end
	return lp
end
local function spawnLaser(s, lp)
	local e = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	return s:spawnLaser(e, lp)
end
local function activeLaser(c)
	for i = 1, 64 do
		if c.lasers[i].inUse then return c.lasers[i], i end
	end
end

-- State sequence: state 0 startTime ticks, state 1 duration ticks, state 2
-- endTime ticks, then freed. With startTime=4, duration=5, endTime=3 the
-- laser is removed on step 13 (4+5+3+1).
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	makeAlive(s)
	s.player.x, s.player.y = 200, 400 -- far from the laser line
	local l = spawnLaser(s, laserProps())
	H.eq(l.state, 0, "laser with startTime>0 starts in state 0")
	for step = 1, 13 do
		s:Step()
		if step < 13 then
			H.eq(l.inUse, true, "laser still in use at step " .. step)
		end
	end
	H.eq(l.inUse, false, "laser freed after startTime+duration+endTime+1 steps")
	H.eq(activeLaser(c), nil, "laser slot released")
end

-- Laser hit while ALIVE kills (using the exact rotated hitbox); invulnerable
--/non-alive states return no collision.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = false })
	makeAlive(s)
	s.player.x, s.player.y = 160, 100 -- on the horizontal laser line (along 60)
	local l = spawnLaser(s, laserProps({ startTime = 0, grazeDelay = 0 }))
	H.eq(l.state, 1, "startTime 0 starts directly in state 1")
	s:Step()
	H.eq(s.player.state, Combat.PLAYER_STATE_DEAD, "laser hit kills an alive player")
	H.eq(c.deaths, 1, "laser hit counted as death")
end

-- Laser graze: 48 px expansion and only on timer % 12 == 0.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	makeAlive(s)
	s.player.x, s.player.y = 150, 140 -- perpendicular 40 px off the horizontal line
	local l = spawnLaser(s, laserProps({ startTime = 0, duration = 13, despawnDuration = 0, aimMode = 0 }))
	H.eq(l.state, 1, "laser state 1 for graze test")
	for _ = 1, 13 do s:Step() end
	-- timer 0 and timer 12 are the two canGraze ticks in state 1.
	H.eq(c.grazes, 2, "laser grazes only on timer % 12 == 0 ticks")
	H.eq(s.score, 1000, "two laser grazes add 500 each")
end

-- Laser cancel / RemoveAllBullets(false): state 2 with timer reset; with
-- endTime 0 it is freed on the next update.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = true })
	makeAlive(s)
	s.player.x, s.player.y = 200, 400
	local l = spawnLaser(s, laserProps({ startTime = 0, duration = 10, despawnDuration = 5 }))
	s:Step()
	c:removeAllBullets(false)
	H.eq(l.state, 2, "RemoveAllBullets(false) puts the laser into state 2")
	H.eq(l.timer, 0, "laser timer reset on cancel")
	H.eq(l.grazeInterval, 0, "laser graze distance cleared on cancel")
	for _ = 1, 6 do s:Step() end
	H.eq(l.inUse, false, "cancelled laser frees after endTime")

	local l2 = spawnLaser(s, laserProps({ startTime = 0, duration = 10, despawnDuration = 0 }))
	H.eq(l2.state, 1, "second laser state 1")
	s:Step()
	c:removeAllBullets(false)
	s:Step()
	H.eq(l2.inUse, false, "cancelled laser with endTime 0 frees on the next update")
end

-- Laser size growth during state 0 (flags 0, width 16, startTime 4): collision
-- box is 1.2/2 until the last 30 ticks then grows with timer*width/startTime.
do
	local s = newSim()
	local c = attachAlive(s, { godMode = false })
	makeAlive(s)
	s.player.x, s.player.y = 150, 112 -- 12 px off axis: direct half-height 8 (+1.25 hitbox) misses, 48px graze hits
	local l = spawnLaser(s, laserProps({ startTime = 4, duration = 5, despawnDuration = 1,
		hitboxStartTime = 0, hitboxEndDelay = 1, aimMode = 0 }))
	-- timer 0 state0: canGraze true, sizeX = 0.6, expanded box still 48 -> graze
	s:Step()
	H.eq(s.player.state, Combat.PLAYER_STATE_ALIVE, "12 px off axis is not a direct laser hit")
	H.eq(c.grazes, 1, "state-0 graze happens on timer 0")
end

H.finish("stage1_bullets")
