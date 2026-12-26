-- Headless ECL virtual machine tests against the real Stage 1 bytecode.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: ecl_vm (skipped: local data pack not generated)")
	return
end
probe:close()

dofile(H.ADDON_DIR .. "/src/core.lua")
dofile(H.ADDON_DIR .. "/src/ecl.lua")
dofile(H.DATA_DIR .. "/data.lua")
local Ecl = FlightpathTouhou.Ecl
local OP = Ecl.OP
local data = FlightpathTouhouData
assert(type(Ecl) == "table", "ECL module loaded")

local function copy(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = copy(v) end
	return out
end

-- Minimal deterministic host: no rank scaling, RNG always returns 0, Reimu at
-- (240, 400), records every side effect for assertions.
local function newHost(opts)
	opts = opts or {}
	local host = {
		difficulty = opts.difficulty or 1,
		rank = opts.rank or 0,
		player = { x = opts.playerX or 240, y = opts.playerY or 400, z = 0 },
		bullets = {}, enemies = {}, lasers = {}, sounds = {}, anms = {}, spellcards = {},
		spellcardEnds = 0, cancels = 0, exInsCalls = {}, poses = {},
		rngState = 12345,
	}
	function host:getDifficulty() return self.difficulty end
	function host:getRank() return self.rank end
	function host:getPlayerShot() return 0 end
	function host:playerPosition() return self.player.x, self.player.y, self.player.z end
	function host:gameSpeed() return 1.0 end
	function host:rankLerpInt(low, high) return low end
	function host:rankLerpFloat(low, high) return low end
	function host:randomInt(range)
		if range <= 0 then return 0 end
		return 0
	end
	function host:randomFloat(range) return 0 end
	function host:spawnBullets(enemy, props)
		self.bullets[#self.bullets + 1] = {
			owner = enemy, sprite = props.sprite, color = props.color, aimMode = props.aimMode,
			count1 = props.count1, count2 = props.count2, speed1 = props.speed1, speed2 = props.speed2,
			angle1 = props.angle1, angle2 = props.angle2, flags = props.flags,
			x = props.position.x, y = props.position.y, z = props.position.z,
			exInts = copy(props.exInts), exFloats = copy(props.exFloats),
			shootSfx = props.shootSfx,
		}
	end
	function host:cancelBullets(enemy) self.cancels = self.cancels + 1 end
	function host:cancelAllBullets(enemy) self.cancels = self.cancels + 1 end
	function host:spawnLaser(enemy, props)
		local laser = { pos = copy(props.position), angle = props.angle1, inUse = true, state = 0, timer = 0, props = copy(props) }
		laser.pos.x, laser.pos.y, laser.pos.z = props.position.x, props.position.y, props.position.z
		self.lasers[#self.lasers + 1] = laser
		return laser
	end
	function host:spawnEnemy(parent, subId, pos, life, itemDrop, score)
		local e = { subId = subId, pos = copy(pos), life = life, itemDrop = itemDrop, score = score, parent = parent }
		self.enemies[#self.enemies + 1] = e
		return e
	end
	function host:setAnm(enemy, slot, script)
		self.anms[#self.anms + 1] = { slot = slot, script = script }
	end
	function host:playSound(id) self.sounds[#self.sounds + 1] = id end
	function host:showSpellcard(enemy, sprite, id, name)
		self.spellcards[#self.spellcards + 1] = { sprite = sprite, id = id, name = name, owner = enemy }
	end
	function host:endSpellcard(enemy) self.spellcardEnds = self.spellcardEnds + 1 end
	function host:spawnOrbitEffect(enemy, colorId, direction, radius)
		self.poses[#self.poses + 1] = { kind = "orbit", colorId = colorId, radius = radius }
	end
	function host:exIns(enemy, id, instr) self.exInsCalls[#self.exInsCalls + 1] = id end
	return host
end

-- ------------------------------------------------------------------ helpers
H.near(Ecl.f32(0x3f800000), 1.0, 1e-9, "f32 1.0")
H.near(Ecl.f32(0x40000000), 2.0, 1e-9, "f32 2.0")
H.near(Ecl.f32(0xc0000000), -2.0, 1e-9, "f32 -2.0")
H.near(Ecl.f32(0x3dcccccd), 0.1, 1e-7, "f32 0.1")
H.eq(Ecl.f32(0), 0, "f32 zero")
H.eq(Ecl.s32(0xffffffff), -1, "s32 -1")
H.eq(Ecl.s32(0xfffffffe), -2, "s32 -2")
-- Source ZUN_PI/ZUN_2PI are f32 constants; AddNormalizeAngle subtracts them.
local ZUN_2PI = 6.2831854820251465
H.near(Ecl.ReduceAngle(4.0), 4.0 - ZUN_2PI, 1e-9, "reduce angle > pi (f32 source constants)")
H.near(Ecl.ReduceAngle(-4.0), -4.0 + ZUN_2PI, 1e-9, "reduce angle < -pi (f32 source constants)")
H.eq(Ecl.InlineString({ 0x00004241 }, 1), "AB", "inline string from words")
H.eq(Ecl.InlineString({ 0x00000000, 0x00000043 }, 2), "C", "inline string starts at word 2")
H.eq(#Ecl.OP_NAMES, 136, "opcode enum count")
H.eq(OP.ANM_SET_MAIN, 97, "op 97 is anm_at")
H.eq(OP.BULLET_FAN_AIMED, 67, "op 67 is fan aimed")
H.eq(OP.CALL, 35, "op 35 is call")
H.eq(OP.BULLET_RANK_INFLUENCE, 131, "op 131 bullet rank influence")

local stage = data.stage1
local engine = Ecl.NewEngine(stage.ecl)

-- Sub0's shoot block (ops 78/67/79/77) is rank-masked to Lunatic (bit 8).
-- On Normal the fairy moves but never fires; verify that mask first.
local normalHost = newHost({ difficulty = 1 })
local normalEnemy = Ecl.Spawn(engine, 0, { x = 100, y = 50, z = 0 }, 8, -1, 300)
local nok, nerr = Ecl.Run(normalEnemy, engine, normalHost)
H.check(nok, "Sub0 Normal tick 0 ran: " .. tostring(nerr))
H.eq(#normalHost.bullets, 0, "Normal difficulty skips Sub0's Lunatic-only shoot block")
H.eq(normalEnemy.shootInterval, 0, "Normal difficulty leaves shootInterval zero")
H.eq(normalEnemy.flags.shootingDisabled, false, "Normal difficulty skips shoot-disable too")
H.eq(normalEnemy.currentContext.time, 1, "Normal Sub0 time still advances")
H.eq(normalEnemy.currentContext.pc, 9, "Normal Sub0 resumes at the frame-40 instruction after skipping the shoot block")

-- ------------------------------------------------------------ real Sub0 run
-- Sub0 on Lunatic is a complete real Stage 1 enemy script: setup, one aimed fan,
-- fire interval, angular velocity changes at frames 40/120/220 and self-delete at 10000.
local host = newHost({ difficulty = 3 })
local enemy = Ecl.Spawn(engine, 0, { x = 100, y = 50, z = 0 }, 8, -1, 300)
H.eq(enemy.currentContext.subId, 0, "Sub0 context")
H.eq(enemy.currentContext.pc, 1, "Sub0 starts at first instruction")

local ok, err = Ecl.Run(enemy, engine, host)
H.check(ok, "Sub0 tick 0 ran: " .. tostring(err))
-- The script's shoot block deliberately disables shooting before configuring the
-- pattern, so tick 0 arms the pattern without spawning; the interval fires it later.
H.eq(#host.bullets, 0, "Sub0 tick 0 only arms the bullet pattern")
local b = enemy.bulletProps
H.eq(b.sprite, 0, "pattern sprite 0")
H.eq(b.aimMode, 0, "fan aimMode 0")
H.eq(b.count1, 1, "pattern count1")
H.eq(b.count2, 1, "pattern count2")
H.near(b.speed1, 3.0, 1e-6, "pattern speed1")
H.near(b.speed2, 0.3, 1e-6, "pattern speed2 clamps to 0.3")
H.near(b.angle1, 0, 1e-6, "pattern angle1")
H.near(b.angle2, 0, 1e-6, "pattern angle2")
H.eq(b.flags, 4, "pattern flags")
H.eq(b.color, 6, "pattern color literal 6")
H.eq(b.position.x, 100, "pattern x at enemy")
H.eq(b.position.y, 50, "pattern y at enemy")
H.eq(enemy.shootInterval, 144, "shoot interval = 120 + rankLerpInt(24, -24)")
H.eq(enemy.shootIntervalTimer, 1, "shoot timer ticked once at end of tick 0")
H.eq(enemy.flags.shootingDisabled, false, "shoot enabled again")
H.eq(enemy.life, 8, "life")
H.eq(enemy.hitboxSize.x, 28, "hitbox x")
H.eq(enemy.hitboxSize.y, 28, "hitbox y")
H.eq(enemy.hitboxSize.z, 32, "hitbox z")
H.eq(enemy.deathParticle, 1, "death particle from 769")
H.eq(enemy.deathSparkParticle, 3, "death spark particle from 769")
H.eq(enemy.flags.movementMode, 1, "movement mode velocity")
H.check(enemy.angle > 1.57 and enemy.angle < 1.58, "Sub0 initial angle pi/2")
H.near(enemy.speed, 2.0, 1e-6, "Sub0 speed 2")
H.near(enemy.axisSpeed.y, 2.0, 1e-5, "banked axis speed y = 2")
H.near(enemy.axisSpeed.x, 0, 1e-5, "banked axis speed x = 0")
H.near(enemy.angularVelocity, 0, 1e-6, "angular velocity starts 0")
H.eq(enemy.currentContext.time, 1, "context time advanced to 1")
H.eq(#host.anms, 1, "anm_at main called once")
H.eq(host.anms[1].slot, nil, "anm_at targets main")
H.eq(host.anms[1].script, 0, "anm_at script id 0")

-- Ticks 1..39 do no ECL work but still bank and advance time.
for i = 1, 39 do
	ok, err = Ecl.Run(enemy, engine, host)
	H.check(ok, "Sub0 tick " .. i .. " ran: " .. tostring(err))
end
H.eq(enemy.currentContext.time, 40, "time is 40 after 40 ticks")
H.eq(#host.bullets, 0, "no bullet in quiet ticks")

-- Tick 40 executes the angular-velocity change (-0.024543693 rad/tick).
ok, err = Ecl.Run(enemy, engine, host)
H.check(ok, "Sub0 tick 40 ran: " .. tostring(err))
H.near(enemy.angularVelocity, -0.024543693, 1e-6, "frame 40 angular velocity")
H.near(enemy.angle, math.pi / 2 - 0.024543693, 1e-5, "frame 40 angle banked")
H.eq(enemy.currentContext.time, 41, "time 41")

-- Run to tick 143: the shoot timer fires at 144 after 144 ticks.
for i = 41, 143 do
	ok, err = Ecl.Run(enemy, engine, host)
	H.check(ok, "Sub0 tick " .. i .. " ran: " .. tostring(err))
end
H.eq(#host.bullets, 1, "first interval shot fired at tick 143 (timer reaches 144)")
H.eq(enemy.shootIntervalTimer, 0, "shoot timer reset after interval shot")
local b2 = host.bullets[1]
H.eq(b2.sprite, 0, "interval shot uses configured sprite")
H.eq(b2.color, 6, "interval shot uses configured color")
H.eq(b2.aimMode, 0, "interval shot uses fan aim mode")
H.eq(b2.count1, 1, "interval reuses count1")
H.eq(b2.count2, 1, "interval reuses count2")
H.eq(b2.flags, 4, "interval reuses flags")
H.near(b2.speed1, 3.0, 1e-6, "interval reuses speed1")
H.near(b2.speed2, 0.3, 1e-6, "interval reuses speed2")
H.eq(b2.x, 100, "interval shot x uses current enemy position")
H.eq(enemy.currentContext.time, 144, "time 144")

-- Tick 120 had already executed its instruction before we reach 143 (our loop
-- above crossed it). Angular velocity should be the frame-120 positive value.
H.near(enemy.angularVelocity, 0.019634955, 1e-6, "frame 120 angular velocity")

for i = 144, 219 do
	ok, err = Ecl.Run(enemy, engine, host)
	H.check(ok, "Sub0 tick " .. i .. " ran: " .. tostring(err))
end
-- Tick 220 changes angular velocity to zero; tick 219 advances time to 220.
ok, err = Ecl.Run(enemy, engine, host)
H.check(ok, "Sub0 tick 220 ran: " .. tostring(err))
H.eq(enemy.angularVelocity, 0, "frame 220 angular velocity zero")
H.eq(enemy.currentContext.time, 221, "time 221")

for i = 221, 9999 do
	ok, err = Ecl.Run(enemy, engine, host)
	H.check(ok, "Sub0 tick " .. i .. " ran: " .. tostring(err))
end
H.eq(enemy.currentContext.time, 10000, "time 10000 before delete")
local deleted, reason = Ecl.Run(enemy, engine, host)
H.eq(deleted, false, "Sub0 deletes at frame 10000")
H.eq(reason, "delete", "delete reason")
H.eq(enemy.currentContext.time, 10000, "delete does not advance time")
H.check(#host.bullets > 60, "interval kept firing during the long tail, got " .. #host.bullets)
H.eq(#host.bullets, math.floor(10000 / 144), "interval shots every 144 ticks through tick 10000")

-- ------------------------------------------------- real Sub4 through CALL/RET
-- Wrap a copy of the real subs behind a synthetic caller so CALL/RET, call
-- arguments, rank masks, BULLET_EFFECTS and EFFECT_SOUND run on real bytecode.
local function callSub4(difficulty, iarg, fargBits)
	local subs = {}
	subs[1] = {
		{ frame = 0, op = OP.CALL, offset = 0, args = { 5, iarg, fargBits } }, -- original Sub4 now has id 5
		{ frame = 0, op = OP.ENEMY_DELETE, offset = 12, args = {} },
	}
	for i = 1, #stage.ecl.subs do subs[i + 1] = stage.ecl.subs[i] end
	local eng = Ecl.NewEngine({ subs = subs })
	local h = newHost({ difficulty = difficulty })
	local caller = Ecl.Spawn(eng, 0, { x = 80, y = 60, z = 0 }, 10, 0, 100)
	local res, why = Ecl.Run(caller, eng, h)
	return res, why, h, caller
end

local res, why, h, caller = callSub4(1, 6, 0x3f000000) -- Normal, call I0=6 (color), F0=0.5 (angle)
H.eq(res, false, "wrapper deletes after return")
H.eq(why, "delete", "wrapper delete reason")
H.eq(caller.stackDepth, 0, "call stack balanced after RET")
H.eq(#h.bullets, 1, "Sub4 fired one pattern on Normal")
b = h.bullets[1]
H.eq(b.aimMode, 3, "op 70 maps to bullet circle aimMode 3")
H.eq(b.sprite, 0, "bullet sprite 0")
H.eq(b.color, 6, "call integer argument I0=6 becomes the bullet color variable")
H.eq(b.count1, 14, "Normal rank selects count1=14")
H.eq(b.count2, 1, "count2 literal 1")
H.near(b.speed1, 0.0, 1e-9, "speed1 zero stays zero on Velocity 1.02h")
H.near(b.speed2, 0.3, 1e-6, "speed2 clamps to 0.3")
H.near(b.angle1, 0.5, 1e-6, "call float argument F0=0.5 becomes angle1")
H.near(b.angle2, 0, 1e-9, "angle2")
H.eq(b.flags, 21, "bullet flags 21")
H.eq(b.x, 80, "bullet x")
H.eq(b.y, 60, "bullet y")
H.eq(b.exInts[1], -1, "BULLET_EFFECTS exInt 0")
H.eq(b.exInts[4], -1, "BULLET_EFFECTS exInt 3")
H.near(b.exFloats[1], 0.02, 1e-6, "BULLET_EFFECTS exFloat 0 from F3")
H.near(b.exFloats[2], -999, 1e-3, "BULLET_EFFECTS exFloat 1")
H.near(b.exFloats[4], -1, 1e-6, "BULLET_EFFECTS exFloat 3")
H.eq(#h.sounds, 1, "Sub4 played one sound")
H.eq(h.sounds[1], 9, "EFFECT_SOUND 9")
H.eq(caller.currentContext.time, 0, "wrapper frame not advanced because it deleted")

-- Difficulty masks: each rank picks its own count1 in Sub4 (Easy 8, Normal 14, Hard 20, Lunatic 28).
local _, _, hEasy = callSub4(0, 4, 0x3f000000)
H.eq(hEasy.bullets[1].count1, 8, "Easy selects count1=8")
H.eq(hEasy.bullets[1].color, 4, "Easy uses call I0=4 as color")
local _, _, hHard = callSub4(2, 9, 0x3f000000)
H.eq(hHard.bullets[1].count1, 20, "Hard selects count1=20")
H.eq(hHard.bullets[1].color, 9, "Hard uses call I0=9 as color")
local _, _, hLunatic = callSub4(3, 11, 0x3f000000)
H.eq(hLunatic.bullets[1].count1, 28, "Lunatic selects count1=28")
H.eq(hLunatic.bullets[1].color, 11, "Lunatic uses call I0=11 as color")

-- Difficulty 4 (Extra): rank mask 255 instructions still run, rank-gated ones skip.
local _, _, hExtra = callSub4(4, 3, 0x3f000000)
H.eq(#hExtra.bullets, 0, "Extra skips Normal/Hard/Lunatic-only bullet in Sub4")
H.eq(#hExtra.sounds, 1, "Extra still runs the all-rank sound instruction")

-- ------------------------------------------------------ movement / lasers etc.
-- Synthetic mini programme exercising set/random/compare/jump/loop/move ops.
local function word(w) return w end
-- Float operands encode float variables as float(varId) bit patterns.
local FVAR = { [-10005] = 0xc61c5400, [-10006] = 0xc61c5800, [-10007] = 0xc61c5c00, [-10008] = 0xc61c6000 }
local miniSubs = {
	{
		-- frame 0: I1 = 2; compare I1 >= 2; conditional call of sub 1 with I0=4,F0=1.5
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { word(-10002), 2 } },
		{ frame = 0, op = OP.CMP_INT, offset = 12, args = { word(-10002), 2 } },
		{ frame = 0, op = OP.CALL_GEQ, offset = 24, args = { 1, 4, 0x3fc00000, word(-10002), 2 } },
	},
	{
		-- called sub: F1 = 1.5 + F0 ; I2 = I0 + 3 ; MOVE_POSITION to F1, 100, 0
		{ frame = 0, op = OP.MATH_FLOAT_ADD, offset = 0, args = { word(-10006), 0x3fc00000, FVAR[-10005] } },
		{ frame = 0, op = OP.MATH_INT_ADD, offset = 12, args = { word(-10003), word(-10001), 3 } },
		{ frame = 0, op = OP.MOVE_POSITION, offset = 24, args = { FVAR[-10006], 0x42c80000, 0 } },
		{ frame = 0, op = OP.RET, offset = 36, args = {} },
	},
}
-- CALL_GEQ pushes a saved context at pc+1 = 3. After the called sub returns,
-- the caller resumes at that delete instruction, so the whole run ends cleanly.
miniSubs[1][4] = { frame = 0, op = OP.ENEMY_DELETE, offset = 36, args = {} }
local miniEngine = Ecl.NewEngine({ subs = miniSubs })
local mh = newHost()
local me = Ecl.Spawn(miniEngine, 0, { x = 0, y = 0, z = 0 }, 5, 0, 1)
local mres, mwhy = Ecl.Run(me, miniEngine, mh)
H.eq(mres, false, "mini caller deletes after called sub returns")
H.eq(mwhy, "delete", "mini wrapper delete")
H.eq(me.stackDepth, 0, "CALL_GEQ/RET stack balanced")
H.near(me.position.x, 3.0, 1e-9, "called sub moved the enemy in x (F1 = 1.5 + F0, F0 = 1.5)")
H.near(me.position.y, 100.0, 1e-9, "called sub moved the enemy in y")
H.eq(me.currentContext.subId, 0, "restored caller context after RET")
-- Run the called sub directly to inspect the arithmetic registers before RET.
local e2 = Ecl.Spawn(miniEngine, 1, { x = 0, y = 0, z = 0 }, 5, 0, 1)
e2.currentContext.int0 = 4
e2.currentContext.float0 = 0.5
local ok2, err2 = Ecl.Run(e2, miniEngine, mh)
-- No saved context for the direct RET, so the run returns an error after executing
-- the three arithmetic/movement instructions.
H.eq(ok2, false, "direct sub ret without caller errors")
H.contains(err2, "return with empty call stack", "direct ret error reason")
H.near(e2.currentContext.float1, 2.0, 1e-9, "MATH_FLOAT_ADD: 1.5 + 0.5")
H.eq(e2.currentContext.int2, 7, "MATH_INT_ADD: 4 + 3")
H.near(e2.position.x, 2.0, 1e-9, "MOVE_POSITION x from F1 variable")
H.near(e2.position.y, 100.0, 1e-9, "MOVE_POSITION y literal")
H.near(e2.position.z, 0, 1e-9, "MOVE_POSITION z literal")

-- The packaged self-test (also used by /fpttouhou selftest and the UI button)
-- must pass against the same real bytecode.
local selfOk, selfMsg = Ecl.SelfTest(stage.ecl)
H.check(selfOk, "Ecl.SelfTest passed: " .. tostring(selfMsg))
H.contains(selfMsg, "Sub0 Lunatic fired at tick 143", "self-test mentions Sub0")
H.contains(selfMsg, "Sub4 CALL/RET produced color 6, count 14, angle 0.50, sound 9", "self-test mentions Sub4")

H.finish("ecl_vm")
