-- F1.3 remainder: spellcard damage scaling/capture bonus, enemy body contact,
-- life/timer callback side effects, ECL drops and GameManager extend lives.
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

local NOP = { frame = 1000000, op = OP.NOP, offset = 0, args = {} }
local function staticData(extraSubs)
	local subs = { { NOP } }
	for _, s in ipairs(extraSubs or {}) do subs[#subs + 1] = s end
	return { subs = subs, timeline = {} }
end
local function newSim(subs)
	return Sim.New(staticData(subs), { difficulty = 1, seed = 0x1234 })
end
local function makeAlive(s)
	s.player.state = Combat.PLAYER_STATE_ALIVE
	s.player.stateTimer = 0
	s.player.respawnTimer = 6
	s.player.invulnerable = 0
	s.player.bulletGracePeriod = 0
end
local function attach(s, opts)
	local c = Combat.Attach(s, opts or { godMode = true })
	makeAlive(s)
	return c
end
local function props(overrides)
	local p = {
		position = { x = 100, y = 300, z = 0 }, sprite = 0, color = 1, aimMode = 1,
		count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	}
	for k, v in pairs(overrides or {}) do p[k] = v end
	return p
end
local function target(s, life)
	local e = Ecl.NewEnemy({ x = 192, y = 200, z = 0 }, life or 100000, 1, 500)
	e.flags.isInteractable = true
	e.flags.isDamageable = true
	e.flags.hasBeenInBounds = true
	e.flags.hasContactHitbox = false
	e.flags.isBoss = false
	e.hitboxSize.x, e.hitboxSize.y, e.hitboxSize.z = 48, 48, 24
	e.currentContext = Ecl.NewContext(0, 0, 0)
	s.enemies[1] = e
	return e
end
local function addPlayerBullet(c, damage)
	c.playerBullets[#c.playerBullets + 1] = {
		x = 192, y = 200, active = true, state = "fired", hit = false,
		bulletType = Combat.PLAYER_BULLET_DEFAULT, damage = damage,
		vx = 0, vy = 0, bulletType = Combat.PLAYER_BULLET_DEFAULT,
	}
end

-- ------------------------------------------- spellcard start/end/capture
do
	local s = newSim()
	local c = attach(s)
	local owner = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	s:showSpellcard(owner, 0, 0, "Test Spell")
	H.eq(s.spellcardInfo.isActive, 1, "spellcard start sets isActive 1")
	H.eq(s.spellcardInfo.isCapturing, true, "spellcard start sets capturing")
	H.eq(s.spellcardInfo.captureScore, 200000, "spellcard 0 capture score 200000")
	H.eq(s.ticksSinceSpellcardStarted, 0, "spellcard ticks reset on start")
	-- A bullet present at end when isActive==1 becomes a point-bullet item + donut fade.
	c:cancelEnemyBullets()
	s:spawnBullets(owner, props({ flags = 0, speed1 = 0, speed2 = 0 }))
	local b
	for i = 1, 640 do if c.enemyBullets[i].active then b = c.enemyBullets[i] break end end
	s.score = 0
	s.spellcardSecondsRemaining = 15
	local itemsBefore = c.itemsDropped
	s:endSpellcard(owner)
	-- DespawnBullets also awards its escalating bullet bonus (one bullet: 2000).
	H.eq(s.score, 200000 + 200000 * 15 / 10 + 2000, "capture bonus plus DespawnBullets bullet bonus")
	H.eq(s.spellcardsCaptured, 1, "captured spellcard counted")
	H.eq(s.spellcardInfo.isActive, 0, "endSpellcard clears isActive")
	H.eq(s.spellcardEndCount, 1, "end count incremented")
	H.eq(b.state, Combat.BULLET_STATE_DESPAWN, "endSpellcard despawns active bullets into state 5")
	H.eq(c.itemsDropped, itemsBefore + 1, "DespawnBullets(true) drops a point-bullet item")
	local lastItem = c.itemSlots[c.nextItemIndex]
	H.check(lastItem ~= nil and (lastItem.type == Combat.ITEM_POINT_BULLET or #c.items >= 1), "point bullet item spawned")
	local capturedEvents = 0
	for _, ev in ipairs(c.events) do if ev.type == "spellcard_captured" then capturedEvents = capturedEvents + 1 end end
	H.eq(capturedEvents, 1, "spellcard_captured event logged")
end

-- Timed-out spellcard: timer callback marks isActive 2, clears bullets without
-- items, drops capturing, kills non-bosses, and endSpellcard gives no bonus.
do
	local s = newSim({ { NOP } })
	local c = attach(s)
	local boss = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 100, 0, 0)
	boss.flags.isBoss = true
	boss.flags.isInteractable = true
	boss.timerCallbackThreshold = 5
	boss.timerCallbackSub = 1
	boss.phaseTimer = 5
	boss.currentContext = Ecl.NewContext(0, 0, 0)
	boss.deathCallbackSub = 0
	local other = Ecl.NewEnemy({ x = 50, y = 50, z = 0 }, 50, 0, 0)
	other.flags.isInteractable = false
	other.deathCallbackSub = 1
	other.currentContext = Ecl.NewContext(0, 0, 0)
	s.enemies[1] = boss
	s.enemies[2] = other
	s:showSpellcard(boss, 0, 0, "Timed Out")
	c:cancelEnemyBullets()
	s:spawnBullets(boss, props({ flags = 0, speed1 = 0, speed2 = 0 }))
	local b
	for i = 1, 640 do if c.enemyBullets[i].active then b = c.enemyBullets[i] break end end
	local itemsBefore = c.itemsDropped
	s.score = 0
	s:HandleTimerCallback(boss)
	H.eq(s.spellcardInfo.isCapturing, false, "timer callback clears capturing")
	H.eq(s.spellcardInfo.isActive, 2, "timer callback increments isActive to 2")
	H.eq(b.state, Combat.BULLET_STATE_DESPAWN, "timer callback RemoveAllBullets(false) enters state 5")
	H.eq(c.itemsDropped, itemsBefore, "timer callback bullet clear drops no items")
	H.eq(other.life, 0, "timer callback kills non-boss enemies")
	H.eq(other.currentContext.subId, 1, "non-interactable enemy death callback started")
	H.eq(other.deathCallbackSub, -1, "non-interactable enemy callback cleared")
	H.eq(boss.timerCallbackThreshold, -1, "timer threshold cleared")
	H.eq(boss.timerCallbackSub, boss.deathCallbackSub, "timer callback sub becomes death callback sub")
	H.eq(boss.currentContext.subId, 1, "boss timer callback sub started")
	H.eq(boss.phaseTimer, 0, "boss timer reset")
	s:endSpellcard(boss)
	H.eq(s.score, 0, "timed-out spellcard awards no capture bonus")
	H.eq(s.spellcardsCaptured, 0, "timed-out spellcard not counted as captured")
	H.eq(s.spellcardInfo.isActive, 0, "isActive reset at endSpellcard")
	H.eq(s.spellcardEndCount, 1, "timed-out spellcard still ends")
end

-- Timeout-flagged spellcards (EX_SPELLCARD_FLAG_TIMEOUT) skip capture/bullet
-- clearing in the timer callback.
do
	local s = newSim({ { NOP } })
	local c = attach(s)
	local boss = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 100, 0, 0)
	boss.flags.isBoss = true
	boss.flags.isInteractable = true
	boss.flags.isTimeoutSpell = true
	boss.timerCallbackThreshold = 5
	boss.timerCallbackSub = 1
	boss.phaseTimer = 5
	boss.currentContext = Ecl.NewContext(0, 0, 0)
	s.enemies[1] = boss
	s:showSpellcard(boss, 0, 0, "Timeout Flag")
	c:cancelEnemyBullets()
	s:spawnBullets(boss, props({ flags = 0, speed1 = 0, speed2 = 0 }))
	local b
	for i = 1, 640 do if c.enemyBullets[i].active then b = c.enemyBullets[i] break end end
	s:HandleTimerCallback(boss)
	H.eq(s.spellcardInfo.isCapturing, true, "timeout-flagged spell keeps capturing")
	H.eq(s.spellcardInfo.isActive, 1, "timeout-flagged spell does not increment isActive")
	H.eq(b.state, Combat.BULLET_STATE_ACTIVE, "timeout-flagged spell keeps bullets")
end

-- Life callback: sets life to threshold, starts sub, kills non-boss enemies,
-- resets rank and points timer sub at death callback sub.
do
	local s = newSim({ { NOP } })
	local c = attach(s)
	local boss = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 70, 0, 0)
	boss.flags.isBoss = true
	boss.lifeCallbackThreshold = 80
	boss.lifeCallbackSub = 1
	boss.deathCallbackSub = 0
	boss.bulletRankSpeedLow, boss.bulletRankSpeedHigh = 1.5, 2.5
	boss.currentContext = Ecl.NewContext(0, 0, 0)
	local other = Ecl.NewEnemy({ x = 50, y = 50, z = 0 }, 50, 0, 0)
	other.deathCallbackSub = -1
	local otherInteract = Ecl.NewEnemy({ x = 60, y = 60, z = 0 }, 50, 0, 0)
	otherInteract.flags.isInteractable = true
	s.enemies[1], s.enemies[2], s.enemies[3] = boss, other, otherInteract
	s:HandleLifeCallback(boss)
	H.eq(boss.life, 80, "life callback sets life to threshold")
	H.eq(boss.lifeCallbackThreshold, -1, "life threshold cleared")
	H.eq(boss.timerCallbackSub, boss.deathCallbackSub, "timer sub becomes death sub")
	H.eq(boss.currentContext.subId, 1, "life callback sub started")
	H.eq(boss.bulletRankSpeedLow, -0.5, "bullet rank reset by life callback")
	H.eq(boss.stackDepth, 0, "stack depth reset")
	H.eq(other.life, 0, "life callback kills non-boss enemies")
	H.eq(otherInteract.life, 0, "life callback kills interactable non-boss enemies too")
	H.eq(s.lifeCallbackCount, 1, "life callback counted")
end

-- -------------------------------------------------- spellcard damage scaling
local function hitWith(spellActive, usedBomb, bombActive, bulletDamage, bombRegion)
	local s = newSim()
	local c = attach(s)
	local e = target(s, 100000)
	if spellActive then
		s:showSpellcard(e, 0, 0, "Spell")
		s.spellcardInfo.usedBomb = usedBomb
	end
	if bombActive then
		c.bomb.active = true
		c.bomb.duration = 300
		if bombRegion then
			c.bombRegions = { { index = 1, x = 192, y = 200, size = 48, damage = bombRegion } }
		end
	end
	if bulletDamage and bulletDamage > 0 then addPlayerBullet(c, bulletDamage) end
	s.score = 0
	c:applyPlayerDamage()
	return 100000 - e.life, s.score
end
do
	local dmg, score = hitWith(false, false, false, 48, nil)
	H.eq(dmg, 48, "outside a spellcard bullet damage is unscaled")
	H.eq(score, 90, "score uses pre-scaling damage (48/5*10)")
	dmg, score = hitWith(true, false, false, 48, nil)
	H.eq(dmg, 6, "spellcard non-bomb damage 48 is divided by 7 (floor 6)")
	H.eq(score, 90, "score still uses pre-scaling damage during a spellcard")
	dmg = hitWith(true, false, false, 5, nil)
	H.eq(dmg, 1, "spellcard non-bomb damage <=7 becomes 1 (not 0)")
	dmg = hitWith(true, false, false, 70, nil)
	H.eq(dmg, 10, "damage cap 70 applied before spellcard /7")
	-- Bomb region damage: hitByBomb true.
	dmg = hitWith(true, true, true, nil, 8)
	H.eq(dmg, 2, "bomb region damage 8 during a spellcard with usedBomb is /3 (floor 2)")
	dmg = hitWith(true, true, true, nil, 200)
	H.eq(dmg, 23, "damage cap 70 applies to bomb region damage too (70/3=23)")
	dmg = hitWith(true, false, true, nil, 8)
	H.eq(dmg, 0, "bomb used before the spellcard does 0 damage during it")
	-- Bomb active, bullet-only hit: Player::CalcDamageToEnemy divides bullet
	-- damage by 3 (48 -> 16, min 1), hitByBomb is false so the spellcard /7
	-- path applies (floor(16/7)=2).
	dmg = hitWith(true, true, true, 48, nil)
	H.eq(dmg, 2, "bullet-only hit during a bomb uses bullet/3 then spellcard /7")
	-- Bomb active, bullet + region hit: 48/3 + 8 = 24, hitByBomb true, /3.
	dmg = hitWith(true, true, true, 48, 8)
	H.eq(dmg, 8, "combined bullet+bomb damage 24 is /3 (floor 8)")
end

-- ------------------------------------------------------ enemy body contact
local function contactTest(opts)
	opts = opts or {}
	local s = newSim()
	local c = attach(s, { godMode = opts.godMode and true or false })
	s.player.x, s.player.y = 100, 100
	s.player.lives = 3
	local e = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 100, 0, 0)
	e.flags.isInteractable = true
	e.flags.isDamageable = true
	e.flags.hasBeenInBounds = opts.hasBeenInBounds ~= false
	e.flags.hasContactHitbox = opts.hasContactHitbox ~= false
	e.flags.isBoss = opts.isBoss and true or false
	e.hitboxSize.x, e.hitboxSize.y, e.hitboxSize.z = 12, 12, 12
	e.currentContext = Ecl.NewContext(0, 0, 0)
	s.enemies[1] = e
	if opts.bombCover then
		c.bomb.active = true
		c.bombRegions = { { index = 1, x = 100, y = 100, size = 48, damage = 0 } }
	end
	c:applyPlayerDamage()
	return s, c, e
end
do
	local s, c, e = contactTest()
	H.eq(s.player.state, Combat.PLAYER_STATE_DEAD, "enemy body contact kills an alive player")
	H.eq(c.deaths, 1, "contact death counted")
	H.eq(e.life, 90, "contact subtracts 10 life from a non-boss enemy")
	s, c, e = contactTest({ bombCover = true })
	H.eq(s.player.state, Combat.PLAYER_STATE_ALIVE, "bomb region over the enemy blocks contact death")
	H.eq(e.life, 100, "bomb region contact returns 2 and does not subtract 10")
	s, c, e = contactTest({ isBoss = true })
	H.eq(s.player.state, Combat.PLAYER_STATE_DEAD, "boss body contact still kills the player")
	H.eq(e.life, 100, "boss contact does not subtract 10 life")
	s, c, e = contactTest({ hasContactHitbox = false })
	H.eq(s.player.state, Combat.PLAYER_STATE_ALIVE, "enemy without contact hitbox does not hurt player")
	H.eq(e.life, 100, "no contact damage without contact hitbox")
	s, c, e = contactTest({ hasBeenInBounds = false })
	H.eq(s.player.state, Combat.PLAYER_STATE_ALIVE, "enemy not yet in bounds cannot contact")
	s, c, e = contactTest({ godMode = true })
	H.eq(s.player.state, Combat.PLAYER_STATE_ALIVE, "god mode contact does not die")
	H.eq(e.life, 90, "god mode contact still subtracts 10 enemy life")
end

-- ---------------------------------------------------------- ECL drop items
do
	local s = newSim()
	local c = attach(s)
	local e = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 1, 0, 0)
	s.enemies[1] = e
	local gen = s.rngGeneration
	s:dropItems(e, 3)
	H.eq(s.rngGeneration, gen + 12, "DROPITEMS 3 consumes 2 float draws per item (12 RNG calls)")
	H.eq(#c.items, 3, "three items spawned")
	H.eq(c.items[1].type, Combat.ITEM_POWER_BIG, "first drop is power big")
	H.eq(c.items[2].type, Combat.ITEM_POWER_SMALL, "second drop is power small")
	H.eq(c.items[3].type, Combat.ITEM_POWER_SMALL, "third drop is power small")
	for i = 1, 3 do
		H.check(math.abs(c.items[i].x - 100) <= 72.001, "drop x within +/-72")
		H.check(math.abs(c.items[i].y - 100) <= 72.001, "drop y within +/-72")
		H.eq(c.items[i].state, 0, "DROPITEMS uses falling state 0")
	end
	s.power = 128
	gen = s.rngGeneration
	s:dropItems(e, 2)
	H.eq(s.rngGeneration, gen + 8, "second DROPITEMS consumes 8 RNG calls")
	local types = {}
	for i = 1, #c.items do types[c.items[i].type] = (types[c.items[i].type] or 0) + 1 end
	H.eq(types[Combat.ITEM_POINT], 2, "full power replaces DROPITEMS with point items")
	-- DROPITEMID at enemy position, falling state 0.
	local before = #c.items
	s:dropItem(e, Combat.ITEM_FULL_POWER)
	H.eq(#c.items, before + 1, "DROPITEMID spawns an item")
	H.eq(c.items[#c.items].type, Combat.ITEM_FULL_POWER, "DROPITEMID uses the requested id")
	H.eq(c.items[#c.items].x, 100, "DROPITEMID at enemy x")
end

-- ------------------------------------------------------ extend lives / score
do
	local s = newSim()
	local c = attach(s)
	s.player.lives = 3
	s.score = 10000000
	s.guiScore = 0
	s.nextScoreIncrement = 0
	s.livesEarned = 0
	s.rank = 16
	c.subRank = 0
	for _ = 1, 250 do s:Step() end
	H.eq(s.guiScore, 10000000, "guiScore catches up to score")
	H.eq(s.livesEarned, 1, "10,000,000 points earns an extend")
	H.eq(s.player.lives, 4, "extend adds one life")
	H.eq(s.rank, 18, "extend increases subrank by 200 (two rank steps)")
	local extends = 0
	for _, ev in ipairs(s.events) do if ev.type == "extend" then extends = extends + 1 end end
	H.eq(extends, 1, "extend event logged")
end

-- Boss timer callback updates spellcardSecondsRemaining every tick.
do
	local s = newSim()
	local c = attach(s)
	local boss = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 100, 0, 0)
	boss.flags.isBoss = true
	boss.flags.isInteractable = true
	boss.timerCallbackThreshold = 120
	boss.timerCallbackSub = 0
	boss.phaseTimer = 0
	boss.currentContext = Ecl.NewContext(0, 0, 0)
	s.enemies[1] = boss
	s:Step()
	H.eq(s.spellcardSecondsRemaining, 2, "spellcard seconds = (threshold - timer)/60, truncated")
	s:Run(59)
	H.eq(s.spellcardSecondsRemaining, 1, "spellcard seconds decrement to 1")
end

H.finish("stage1_f13")
