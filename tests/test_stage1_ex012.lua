-- EX instructions 0/1/2 (ExInsCirnoRainbowBallJank, ExInsShootAtRandomArea,
-- ExInsShootStarPattern): source-exact behavior, f32 math and RNG draw counts.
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
local toF32 = Ecl.ToF32

local function staticData(sub0)
	return {
		subs = { sub0 or { { frame = 1000000, op = OP.NOP, offset = 0, args = {} } } },
		timeline = {},
	}
end

local function newCombat(opts)
	opts = opts or {}
	local sim = Sim.New(staticData(opts.sub0), {
		difficulty = 1, seed = opts.seed or 0x1234, stageInitRng = opts.stageInitRng,
	})
	local c = Combat.Attach(sim, { godMode = true })
	sim.player.x, sim.player.y, sim.player.z = opts.playerX or 192, opts.playerY or 384, opts.playerZ or 0.49
	return sim, c
end

local function hasFlag(flags, bit)
	flags = tonumber(flags) or 0
	if flags < bit then return false end
	return math.floor(flags / bit) % 2 == 1
end

local function mkBullet(overrides)
	local b = {
		active = true, state = 1, x = 100, y = 100, z = 0.1,
		tpl = { h = 16 }, speed = 2.0, vx = 2.0, vy = 0.0, angle = 0,
		exFlags = 0, spriteOffset = 0, timer = 5, ex5Int0 = 99999,
		ex4AccelX = 0, ex4AccelY = 0,
	}
	for k, v in pairs(overrides or {}) do b[k] = v end
	return b
end

local function activeBulletCount(c)
	local n = 0
	for i = 1, 640 do
		local b = c.enemyBullets[i]
		if b and b.active then n = n + 1 end
	end
	return n
end

local function starEnemy()
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.currentContext.int2 = 0
	enemy.currentContext.int3 = 12
	enemy.currentContext.float3 = 50.0
	local bp = enemy.bulletProps
	bp.sprite = 0
	bp.color = 0
	bp.aimMode = 1
	bp.count1 = 1
	bp.count2 = 1
	bp.speed1 = 2.0
	bp.speed2 = 0.5
	bp.angle1 = 0
	bp.angle2 = 0
	bp.flags = 0
	bp.position = { x = 0, y = 0, z = 0 }
	return enemy
end

-- Source-exact Rng::GetRandomF32ZeroToOne / GetRandomF32InRange.
do
	local s1 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234, stageInitRng = false })
	H.near(s1:randomF32ZeroToOne(), 0.479555041, 1e-7, "randomF32ZeroToOne first value")
	H.near(s1:randomF32ZeroToOne(), 0.552930474, 1e-7, "randomF32ZeroToOne second value")
	local s2 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
	H.near(s2:randomF32ZeroToOne(), 0.552930474, 1e-7, "stage-init draws shift the RNG stream")
	local s3 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234, stageInitRng = false })
	s3:randomF32ZeroToOne()
	local r1 = s3:randomF32ZeroToOne()
	local s4 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234, stageInitRng = false })
	s4:randomF32ZeroToOne()
	local r2 = s4:randomF32(2.0)
	H.eq(r2, toF32(r1 * 2.0), "randomF32 multiplies in f32")
end

-- EX id 0 (ExInsCirnoRainbowBallJank): param 0 freezes every active bullet
-- (state != 0 and != 5), sets spriteOffset 15 and spawns white effect 12 with
-- no RNG draws.
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = Ecl.NewEnemy({ x = 120, y = 80, z = 0 }, 100, 0, 0)
	local b1 = mkBullet({ state = 1, speed = 3, vx = 3, vy = -1 })
	local b2 = mkBullet({ state = 2, speed = 2, vx = 2, vy = 1 })
	local b3 = mkBullet({ state = 4, speed = 1, vx = 1, vy = 1 })
	local b4 = mkBullet({ state = 5, speed = 4, vx = 4, vy = 0 })
	local b5 = mkBullet({ state = 0, speed = 4, vx = 4, vy = 0 })
	c.enemyBullets[1], c.enemyBullets[2], c.enemyBullets[3] = b1, b2, b3
	c.enemyBullets[4], c.enemyBullets[5] = b4, b5
	local gen = sim.rngGeneration
	sim:exIns(enemy, 0, { args = { 0, 0 } })
	H.eq(sim.rngGeneration, gen, "EX 0 param 0 consumes no RNG")
	H.eq(#sim.particles, 1, "EX 0 spawns one particle")
	local p = sim.particles[1]
	H.eq(p.kind, 12, "EX 0 particle effect 12")
	H.eq(p.count, 1, "EX 0 particle count 1")
	H.eq(p.color, 0xffffffff, "EX 0 COLOR_WHITE")
	H.eq(p.x, 120, "EX 0 particle x at enemy")
	H.eq(p.y, 80, "EX 0 particle y at enemy")
	for i, b in ipairs({ b1, b2, b3 }) do
		H.eq(b.spriteOffset, 15, "EX 0 active bullet " .. i .. " spriteOffset 15")
		H.eq(b.speed, 0, "EX 0 active bullet " .. i .. " speed 0")
		H.eq(b.vx, 0, "EX 0 active bullet " .. i .. " vx 0")
		H.eq(b.vy, 0, "EX 0 active bullet " .. i .. " vy 0")
	end
	H.eq(b4.spriteOffset, 0, "EX 0 skips despawning bullets (spriteOffset)")
	H.eq(b4.speed, 4, "EX 0 skips despawning bullets (speed)")
	H.eq(b5.spriteOffset, 0, "EX 0 skips inactive bullets (spriteOffset)")
	H.eq(b5.speed, 4, "EX 0 skips inactive bullets (speed)")
end

-- EX id 0 param 1: 0x10 acceleration flag, 220-tick timer, timer reset to 0,
-- and one f32 RNG float (2 U16 draws) per active bullet for the 0.01 accel.
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = Ecl.NewEnemy({ x = 120, y = 80, z = 0 }, 100, 0, 0)
	local b1 = mkBullet({ state = 1, speed = 3, exFlags = 0x1 })
	local b2 = mkBullet({ state = 2, speed = 2 })
	local b3 = mkBullet({ state = 4, speed = 1, timer = 12 })
	local b4 = mkBullet({ state = 5, speed = 4 })
	c.enemyBullets[1], c.enemyBullets[2], c.enemyBullets[3] = b1, b2, b3
	c.enemyBullets[4] = b4
	local gen = sim.rngGeneration
	sim:exIns(enemy, 0, { args = { 0, 1 } })
	H.eq(sim.rngGeneration - gen, 6, "EX 0 param 1 consumes one float (2 U16) per active bullet")
	H.eq(#sim.particles, 1, "EX 0 param 1 still spawns the white particle")
	for i, b in ipairs({ b1, b2, b3 }) do
		H.eq(b.spriteOffset, 15, "EX 0 param 1 bullet " .. i .. " spriteOffset 15")
		H.check(hasFlag(b.exFlags, 0x10), "EX 0 param 1 bullet " .. i .. " gains flag 0x10")
		H.eq(b.ex5Int0, 220, "EX 0 param 1 bullet " .. i .. " duration 220")
		H.eq(b.timer, 0, "EX 0 param 1 bullet " .. i .. " timer reset 0")
	end
	H.check(hasFlag(b1.exFlags, 0x1), "EX 0 param 1 preserves existing flags")
	H.near(b1.ex4AccelX, 0.00991760381, 2e-6, "EX 0 param 1 first bullet accel x (f32)")
	H.near(b1.ex4AccelY, -0.00128106447, 2e-6, "EX 0 param 1 first bullet accel y (f32)")
	H.eq(b1.ex4AccelX, toF32(b1.ex4AccelX), "EX 0 param 1 accel x quantized to f32")
	H.near(math.sqrt(b1.ex4AccelX * b1.ex4AccelX + b1.ex4AccelY * b1.ex4AccelY), 0.01, 1e-6,
		"EX 0 param 1 accel magnitude 0.01")
	H.eq(b4.spriteOffset, 0, "EX 0 param 1 skips despawning bullets")
	H.eq(b4.exFlags, 0, "EX 0 param 1 leaves despawning flags")
end

-- EX id 0 unknown param still recolors active bullets but changes nothing
-- else, and a simulation without combat (no bullet pool) is a no-op.
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = Ecl.NewEnemy({ x = 50, y = 60, z = 0 }, 100, 0, 0)
	local b = mkBullet({ state = 1, speed = 2.5, vx = 2.5, vy = 1.5 })
	c.enemyBullets[1] = b
	local gen = sim.rngGeneration
	sim:exIns(enemy, 0, { args = { 0, 2 } })
	H.eq(b.spriteOffset, 15, "EX 0 other param sets spriteOffset 15")
	H.eq(b.speed, 2.5, "EX 0 other param keeps speed")
	H.eq(b.vx, 2.5, "EX 0 other param keeps vx")
	H.eq(b.vy, 1.5, "EX 0 other param keeps vy")
	H.eq(b.exFlags, 0, "EX 0 other param keeps flags")
	H.eq(sim.rngGeneration, gen, "EX 0 other param consumes no RNG")

	local plain = Sim.New(staticData(), { difficulty = 1, seed = 1, stageInitRng = false })
	plain:exIns(enemy, 0, { args = { 0, 1 } })
	H.eq(#plain.particles, 1, "EX 0 without combat still spawns the particle")
	H.eq(plain.rngGeneration, 0, "EX 0 without combat consumes no RNG")
end

-- EX id 1 (ExInsShootAtRandomArea): param is converted numerically to f32,
-- bulletProps.position starts at enemy+shootOffset, x uses the full param
-- range and y uses 0.75*param; two f32 floats (4 U16) are drawn; the mutated
-- position persists in bulletProps.
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = Ecl.NewEnemy({ x = 100, y = 120, z = 0.5 }, 100, 0, 0)
	enemy.shootOffset = { x = 3, y = -2, z = 4 }
	local bp = enemy.bulletProps
	bp.sprite, bp.color, bp.aimMode, bp.count1, bp.count2 = 2, 3, 1, 1, 1
	bp.speed1, bp.speed2, bp.angle1, bp.angle2, bp.flags = 1.5, 1.5, 0.25, 0, 0
	local gen = sim.rngGeneration
	local patBefore = sim.bulletPatternCount
	sim:exIns(enemy, 1, { args = { 1, 128 } })
	H.eq(sim.rngGeneration - gen, 4, "EX 1 consumes two random floats (4 U16)")
	H.eq(sim.bulletPatternCount - patBefore, 1, "EX 1 spawns one bullet pattern")
	H.near(bp.position.x, 97.3830414, 2e-5, "EX 1 x from param 128 and random x")
	H.near(bp.position.y, 125.081329, 2e-5, "EX 1 y from 0.75*128 and random y")
	H.near(bp.position.z, 4.5, 1e-6, "EX 1 z from enemy + shootOffset")
	H.eq(bp.position.x, toF32(bp.position.x), "EX 1 x quantized to f32")
	H.eq(bp.position.y, toF32(bp.position.y), "EX 1 y quantized to f32")
	local pat = sim.bulletPatterns[#sim.bulletPatterns]
	H.eq(pat.x, bp.position.x, "EX 1 recorded pattern x matches bulletProps")
	H.eq(pat.y, bp.position.y, "EX 1 recorded pattern y matches bulletProps")
	H.eq(pat.z, bp.position.z, "EX 1 recorded pattern z matches bulletProps")
	H.eq(pat.sprite, 2, "EX 1 preserves sprite")
	H.eq(pat.color, 3, "EX 1 preserves color")
	H.eq(pat.speed1, 1.5, "EX 1 preserves speed1")
	H.eq(activeBulletCount(c), 1, "EX 1 creates one active bullet in combat")
	local b
	for i = 1, 640 do
		if c.enemyBullets[i] and c.enemyBullets[i].active then b = c.enemyBullets[i] break end
	end
	H.near(b.x, bp.position.x, 1e-6, "EX 1 bullet x matches")
	H.near(b.y, bp.position.y, 1e-6, "EX 1 bullet y matches")
end

-- EX id 1 param 0 still converts/draws and spawns at the enemy position.
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = Ecl.NewEnemy({ x = 70, y = 90, z = 2 }, 100, 0, 0)
	enemy.shootOffset = { x = 1, y = 2, z = 3 }
	local bp = enemy.bulletProps
	bp.sprite, bp.color, bp.aimMode, bp.count1, bp.count2 = 0, 0, 1, 1, 1
	bp.speed1, bp.speed2, bp.angle1, bp.angle2, bp.flags = 1.0, 1.0, 0, 0, 0
	local gen = sim.rngGeneration
	sim:exIns(enemy, 1, { args = { 1, 0 } })
	H.eq(sim.rngGeneration - gen, 4, "EX 1 param 0 still consumes 4 U16")
	H.eq(bp.position.x, 70, "EX 1 param 0 x is enemy x")
	H.eq(bp.position.y, 90, "EX 1 param 0 y is enemy y")
	H.eq(bp.position.z, 5, "EX 1 param 0 keeps enemy z + shootOffset z")
	H.eq(activeBulletCount(c), 1, "EX 1 param 0 spawns one bullet")
end

-- EX id 2 (ExInsShootStarPattern): var2 == 0 captures positions and builds
-- the star table (then shifts it since 0 % 30 == 0 and fires 5 bullets since
-- 0 % 6 == 0), restores speed1 per bullet, plays SOUND_16 (22) and increments
-- var2.
do
	local sim, c = newCombat({ stageInitRng = false, playerX = 100, playerY = 200, playerZ = 0 })
	local enemy = starEnemy()
	local ctx = enemy.currentContext
	local gen = sim.rngGeneration
	sim:exIns(enemy, 2, nil)
	H.eq(sim.rngGeneration - gen, 12, "EX 2 first call draws 1 star float + 5 speed floats")
	H.eq(ctx.int2, 1, "EX 2 increments var2")
	H.eq(sim.bulletPatternCount, 5, "EX 2 spawns 5 patterns on var2 0")
	H.eq(activeBulletCount(c), 5, "EX 2 spawns 5 bullets on var2 0")
	H.eq(#sim.sfx, 1, "EX 2 plays one sound cue")
	H.eq(sim.sfx[1].id, 22, "EX 2 plays SOUND_16 / SOUND_BULLET_4 (22)")
	local expectedAngles = { 2.38481474, -1.38509655, 1.12817764, -2.64173365, -0.128459454, 2.38481474 }
	for i = 0, 5 do
		H.near(sim.exInsStarAngles[i], expectedAngles[i + 1], 1e-5, "EX 2 star table angle " .. i)
	end
	H.eq(sim.exInsStarEnemyPos.x, 192, "EX 2 captures enemy x")
	H.eq(sim.exInsStarEnemyPos.y, 100, "EX 2 captures enemy y")
	H.eq(sim.exInsStarPlayerPos.x, 100, "EX 2 captures player x")
	H.eq(sim.exInsStarPlayerPos.y, 200, "EX 2 captures player y")
	local expX = { 155.6474, 201.23172, 213.415359, 148.117493, 241.588013 }
	local expY = { 134.329117, 50.8596344, 145.181656, 76.0349121, 93.5946808 }
	local expAngle = { 0.52359879, 0.261799395, 0, -0.261799395, -0.52359879 }
	local expSpeed = { 2.27646518, 2.33019567, 2.09523034, 2.33575726, 2.11586094 }
	local first = #sim.bulletPatterns - 4
	for i = 1, 5 do
		local p = sim.bulletPatterns[first + i - 1]
		H.near(p.x, expX[i], 5e-5, "EX 2 bullet " .. i .. " x")
		H.near(p.y, expY[i], 5e-5, "EX 2 bullet " .. i .. " y")
		H.eq(p.z, 0, "EX 2 bullet " .. i .. " z")
		H.near(p.angle1, expAngle[i], 1e-6, "EX 2 bullet " .. i .. " angle1")
		H.near(p.speed1, expSpeed[i], 1e-5, "EX 2 bullet " .. i .. " speed1")
		H.eq(p.sprite, 0, "EX 2 bullet " .. i .. " preserves sprite")
		H.eq(p.aimMode, 1, "EX 2 bullet " .. i .. " preserves aimMode")
	end
	H.eq(enemy.bulletProps.speed1, 2.0, "EX 2 restores bulletProps.speed1")
	H.near(enemy.bulletProps.angle1, -0.785398185, 1e-6, "EX 2 final angle1 after 5 decrements")
end

-- EX id 2 repeats: var2 1..5 do nothing, var2 6 fires again with interpolated
-- star-edge positions and base target lerp; var2 >= var3 clears funcSetFunc.
do
	local sim, c = newCombat({ stageInitRng = false, playerX = 100, playerY = 200, playerZ = 0 })
	local enemy = starEnemy()
	local ctx = enemy.currentContext
	sim:exIns(enemy, 2, nil)
	local patAfter0 = sim.bulletPatternCount
	local sfxAfter0 = #sim.sfx
	local gen = sim.rngGeneration
	for _ = 1, 5 do sim:exIns(enemy, 2, nil) end
	H.eq(sim.bulletPatternCount, patAfter0, "EX 2 var2 1..5 do not spawn")
	H.eq(#sim.sfx, sfxAfter0, "EX 2 var2 1..5 play no sound")
	H.eq(sim.rngGeneration, gen, "EX 2 var2 1..5 consume no RNG")
	H.eq(ctx.int2, 6, "EX 2 var2 reaches 6")
	sim:exIns(enemy, 2, nil)
	H.eq(sim.bulletPatternCount - patAfter0, 5, "EX 2 var2 6 fires 5 patterns")
	H.eq(sim.rngGeneration - gen, 10, "EX 2 var2 6 draws only the 5 speed floats")
	H.eq(#sim.sfx, sfxAfter0 + 1, "EX 2 var2 6 plays the sound again")
	H.eq(ctx.int2, 7, "EX 2 var2 increments to 7")
	-- var2=6, var3=12: patternPosition=0.5, baseTargetDistance=0.05,
	-- patternPosition shifted to 1.0, angle1 starts PI/3 and decrements PI/6,
	-- lerpRatio=(6%30)/30=0.2 between star angles 0 and 1.
	local baseX = 192 + (100 - 192) * 0.05
	local baseY = 100 + (200 - 100) * 0.05
	local a0, a1 = sim.exInsStarAngles[0], sim.exInsStarAngles[1]
	local x0, y0 = math.cos(a0) * 50, math.sin(a0) * 50
	local x1, y1 = math.cos(a1) * 50, math.sin(a1) * 50
	local tx = (x1 - x0) * 0.2 + x0
	local ty = (y1 - y0) * 0.2 + y0
	local p = sim.bulletPatterns[patAfter0 + 1]
	H.near(p.x, baseX + tx, 5e-4, "EX 2 var2 6 interpolated bullet x")
	H.near(p.y, baseY + ty, 5e-4, "EX 2 var2 6 interpolated bullet y")
	H.near(p.angle1, math.pi / 3, 1e-5, "EX 2 var2 6 first angle1 PI/3")
	local first = #sim.bulletPatterns - 4
	for i = 0, 4 do
		local q = sim.bulletPatterns[first + i]
		H.near(q.angle1, math.pi / 3 - i * math.pi / 6, 1e-5,
			"EX 2 var2 6 bullet angle1 sequence " .. i)
	end
	H.near(enemy.bulletProps.angle1, -math.pi / 2, 1e-5, "EX 2 var2 6 final angle1")

	ctx.int2 = 3
	ctx.int3 = 3
	ctx.funcSetFunc = 2
	local patBefore = sim.bulletPatternCount
	local sfxBefore = #sim.sfx
	local rngBefore = sim.rngGeneration
	sim:exIns(enemy, 2, nil)
	H.eq(ctx.funcSetFunc, nil, "EX 2 clears funcSetFunc at var2 >= var3")
	H.eq(ctx.int2, 3, "EX 2 early exit does not increment var2")
	H.eq(sim.bulletPatternCount, patBefore, "EX 2 early exit spawns nothing")
	H.eq(#sim.sfx, sfxBefore, "EX 2 early exit plays no sound")
	H.eq(sim.rngGeneration, rngBefore, "EX 2 early exit consumes no RNG")
	ctx.int2 = 7
	ctx.int3 = 5
	ctx.funcSetFunc = 2
	sim:exIns(enemy, 2, nil)
	H.eq(ctx.funcSetFunc, nil, "EX 2 clears funcSetFunc when var2 > var3")
end

-- EX id 2 var2 % 30 == 0 shift: table[0] = old[1], then each next entry is
-- AddNormalizeAngle(previous, 4*ZUN_PI/5).
do
	local sim, c = newCombat({ stageInitRng = false })
	local enemy = starEnemy()
	local ctx = enemy.currentContext
	sim.exInsStarAngles = { [0] = 0.1, [1] = 0.2, [2] = 0.3, [3] = 0.4, [4] = 0.5, [5] = 0.6 }
	ctx.int2 = 30
	ctx.int3 = 60
	ctx.float3 = 10.0
	local gen = sim.rngGeneration
	sim:exIns(enemy, 2, nil)
	local PI = 3.1415927410125732
	local TWO_PI = 6.2831854820251465
	local step = toF32(toF32(4 * PI) / 5)
	H.eq(sim.exInsStarAngles[0], 0.2, "EX 2 shift sets table[0] to old table[1]")
	local expected = 0.2
	for i = 1, 5 do
		expected = toF32(expected + step)
		if expected > PI then expected = toF32(expected - TWO_PI) end
		if expected < -PI then expected = toF32(expected + TWO_PI) end
		H.eq(sim.exInsStarAngles[i], expected, "EX 2 shifted angle " .. i)
	end
	H.eq(sim.bulletPatternCount, 5, "EX 2 var2 30 still fires 5 patterns")
	H.eq(sim.rngGeneration - gen, 10, "EX 2 var2 30 draws 5 speed floats")
	H.eq(ctx.int2, 31, "EX 2 var2 30 increments to 31")
end

-- EX id 2 drives the EX_INS_REPEAT callback every tick through Ecl.Run's
-- finishTick hook and stops when var2 reaches var3.
do
	-- Sub0: frame 0 SET_INT int3 = 12; EX_INS_REPEAT 2; then wait instruction.
	local sub0 = {
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { -10004, 12 } },
		{ frame = 0, op = OP.EX_INS_REPEAT, offset = 0, args = { 2 } },
		{ frame = 1000000, op = OP.NOP, offset = 0, args = {} },
	}
	local sim, c = newCombat({ stageInitRng = false, playerX = 100, playerY = 200, playerZ = 0, sub0 = sub0 })
	local enemy = sim:SpawnEnemy(0, { x = 192, y = 100, z = 0 }, 100, 0, 0)
	local ctx = enemy.currentContext
	local bp = enemy.bulletProps
	bp.aimMode, bp.count1, bp.count2 = 1, 1, 1
	bp.speed1, bp.speed2 = 2.0, 0.5
	H.eq(ctx.int3, 12, "EX 2 repeat setup sets var3 12")
	H.eq(ctx.int2, 1, "EX 2 repeat fires on the spawn tick")
	H.eq(sim.bulletPatternCount, 5, "EX 2 repeat spawn tick fires 5 patterns")
	for _ = 1, 11 do sim:Step() end
	H.eq(ctx.int2, 12, "EX 2 repeat advances var2 to var3 over 11 ticks")
	H.eq(sim.bulletPatternCount, 10, "EX 2 repeat fires the second volley at var2 6")
	H.eq(#sim.sfx, 2, "EX 2 repeat plays the sound on each volley")
	H.check(ctx.funcSetFunc ~= nil, "EX 2 repeat callback still set at var2 12 before the stop tick")
	sim:Step()
	H.eq(ctx.funcSetFunc, nil, "EX 2 repeat clears funcSetFunc on the next tick")
	local pats = sim.bulletPatternCount
	for _ = 1, 3 do sim:Step() end
	H.eq(sim.bulletPatternCount, pats, "EX 2 repeat stays stopped after clearing")
end

H.finish("stage1_ex012")
