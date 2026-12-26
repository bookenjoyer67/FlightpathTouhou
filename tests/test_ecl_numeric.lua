-- F1.4: ECL numeric/register semantics matching EnemyEclInstr::GetVar /
-- GetVarFloat / SetVar and EclManager::RunEcl (raw bit copies, float(varId)
-- encodings, destination-typed math, register inheritance across CALL).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

dofile(H.ADDON_DIR .. "/src/core.lua")
dofile(H.ADDON_DIR .. "/src/ecl.lua")
local Ecl = FlightpathTouhou.Ecl
local OP = Ecl.OP

local function host(opts)
	opts = opts or {}
	local h = {
		difficulty = opts.difficulty or 1,
		rank = opts.rank or 16,
		player = { x = opts.px or 240, y = opts.py or 400, z = 0 },
		randomIntValue = opts.randomInt or 7,
		randomFloatValue = opts.randomFloat or 1.5,
	}
	function h:getDifficulty() return self.difficulty end
	function h:getRank() return self.rank end
	function h:getPlayerShot() return 2 end
	function h:playerPosition() return self.player.x, self.player.y, self.player.z end
	function h:gameSpeed() return 1.0 end
	function h:randomInt(range) if range <= 0 then return 0 end return self.randomIntValue end
	function h:randomFloat(range) return self.randomFloatValue end
	return h
end

local NOP = { frame = 1, op = OP.NOP, offset = 0, args = {} }
-- ECL script runner with an optional setup hook and extra subs.
local function run(instrs, setup, h, extraSubs)
	local subs = {}
	local main = {}
	for i, ins in ipairs(instrs) do main[i] = ins end
	main[#main + 1] = NOP
	subs[1] = main
	if extraSubs then
		for i, s in ipairs(extraSubs) do subs[i + 1] = s end
	end
	local engine = Ecl.NewEngine({ subs = subs })
	local enemy = Ecl.NewEnemy({ x = 10, y = 20, z = 30 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0.0)
	if setup then setup(enemy) end
	local ok, err = Ecl.Run(enemy, engine, h or host())
	assert(ok, "ECL run failed: " .. tostring(err))
	return enemy
end

local function fbits(v) return Ecl.f32Bits(v) end
local function iw(id) return Ecl.s32(id) end -- raw signed EclVarId word (int contexts)
local function fw(id) return Ecl.f32Bits(id) end -- float(varId) encoding (float contexts)
local VAR = {
	int0 = -10001, int1 = -10002, int2 = -10003, int3 = -10004,
	float0 = -10005, float1 = -10006, float2 = -10007, float3 = -10008,
	counter0 = -10009, difficulty = -10013, rank = -10014,
	posx = -10015, posy = -10016, px = -10018, py = -10019,
	angle = -10021, timer = -10022, distance = -10023, life = -10024, shot = -10025,
}

-- ------------------------------------------------------------ f32 bit helper
do
	H.eq(Ecl.f32Bits(0), 0, "f32Bits 0")
	H.eq(Ecl.f32Bits(-2.0), 0xC0000000, "f32Bits -2")
	H.eq(Ecl.f32Bits(1.5), 0x3FC00000, "f32Bits 1.5")
	H.eq(Ecl.f32Bits(0.1), 0x3DCCCCCD, "f32Bits 0.1 nearest")
	H.eq(Ecl.f32Bits(math.huge), 0x7F800000, "f32Bits +inf")
	H.eq(Ecl.f32Bits(-math.huge), 0xFF800000, "f32Bits -inf")
	H.eq(Ecl.f32Bits(0 / 0), 0x7FC00000, "f32Bits NaN canonical")
	H.near(Ecl.f32(fbits(0.1)), 0.1, 1e-7, "f32Bits/f32 roundtrip 0.1")
	H.near(Ecl.f32(fbits(-123.25)), -123.25, 1e-6, "f32Bits/f32 roundtrip -123.25")
end

-- ---------------------------------------------- GetVarValue (integer reads)
do
	local h = host()
	local e = Ecl.NewEnemy({ x = 1.5, y = -2.5, z = 0 }, 42, 0, 0)
	e.currentContext = Ecl.NewContext(0, 0, 0.0)
	e.currentContext.int0 = 7
	e.currentContext.float0 = 1.5
	H.eq(Ecl.GetInt(e, iw(VAR.int0), h), 7, "GetInt reads int register")
	H.eq(Ecl.GetInt(e, 123, h), 123, "GetInt literal word")
	H.eq(Ecl.GetInt(e, 0xFFFFFFFF, h), -1, "GetInt literal word sign")
	H.eq(Ecl.GetInt(e, iw(VAR.float0), h), Ecl.s32(fbits(1.5)), "GetInt of float register returns raw f32 bits")
	H.eq(Ecl.GetInt(e, iw(VAR.posx), h), Ecl.s32(fbits(1.5)), "GetInt of enemy position returns raw bits")
	H.eq(Ecl.GetInt(e, iw(VAR.px), h), Ecl.s32(fbits(240)), "GetInt of player x returns raw bits")
	H.eq(Ecl.GetInt(e, iw(VAR.life), h), 42, "GetInt of enemy life")
	H.eq(Ecl.GetInt(e, iw(VAR.difficulty), h), 1, "GetInt difficulty")
	H.eq(Ecl.GetInt(e, iw(VAR.rank), h), 16, "GetInt rank")
	H.eq(Ecl.GetInt(e, iw(VAR.shot), h), 2, "GetInt player shot")
	H.eq(Ecl.GetInt(e, iw(VAR.timer), h), 0, "GetInt enemy timer")
	e.currentContext.float1 = -4.0
	e.currentContext.int1 = Ecl.s32(fbits(-4.0))
	H.eq(Ecl.GetFloat(e, fw(VAR.int1), h), -4.0, "GetFloat of int register reinterprets bits")
	H.near(Ecl.GetFloat(e, fw(VAR.float0), h), 1.5, 1e-9, "GetFloat of float register")
	H.near(Ecl.GetFloat(e, fbits(2.25), h), 2.25, 1e-9, "GetFloat literal f32 word")
	H.near(Ecl.GetFloat(e, iw(VAR.int0), h), 9.8e-45, 1e-48, "GetFloat of raw int var-id word is literal tiny f32")
	H.near(Ecl.GetFloat(e, fw(VAR.angle), h),
		math.atan2(400 + 2.5, 240 - 1.5), 1e-6, "GetFloat player angle")
	H.near(Ecl.GetFloat(e, fw(VAR.distance), h),
		math.sqrt((240 - 1.5) ^ 2 + (400 + 2.5) ^ 2 + (0 - 0) ^ 2), 1e-4, "GetFloat player distance")
	-- float(varId) needs the truncated float value to select the register.
	H.near(Ecl.GetFloat(e, fw(VAR.float1), h), -4.0, 1e-9, "GetFloat float(-10006) selects float1")
end

-- --------------------------------------------------- SetVar raw bit copies
do
	local e = run({ { frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), iw(VAR.float0) } } },
		function(en) en.currentContext.float0 = 1.5 end)
	H.eq(e.currentContext.int1, Ecl.s32(fbits(1.5)), "SET_INT from float var copies raw bits")
	e = run({ { frame = 0, op = OP.SET_FLOAT, offset = 0, args = { iw(VAR.float1), iw(VAR.int0) } } },
		function(en) en.currentContext.int0 = Ecl.s32(fbits(2.5)) end)
	H.near(e.currentContext.float1, 2.5, 1e-9, "SET_FLOAT from int var copies raw bits")
	e = run({ { frame = 0, op = OP.SET_FLOAT, offset = 0, args = { iw(VAR.float1), fbits(3.25) } } })
	H.near(e.currentContext.float1, 3.25, 1e-9, "SET_FLOAT literal copies f32 bits")
	e = run({ { frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 0xFFFFFFF6 } } })
	H.eq(e.currentContext.int1, -10, "SET_INT literal copies raw word")
	-- SET_VAR_SELF_* passes the position float pointer to SetVar: int target gets bits.
	e = run({ { frame = 0, op = OP.SET_VAR_SELF_X, offset = 0, args = { iw(VAR.int0) } } },
		function(en) en.position.x = 1.5 end)
	H.eq(e.currentContext.int0, Ecl.s32(fbits(1.5)), "SET_SELF_X to int copies f32 bits")
	e = run({ { frame = 0, op = OP.SET_VAR_SELF_Y, offset = 0, args = { iw(VAR.float0) } } },
		function(en) en.position.y = -2.5 end)
	H.near(e.currentContext.float0, -2.5, 1e-9, "SET_SELF_Y to float copies value")
	-- Read-only / unknown destinations are no-ops.
	e = run({ { frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.difficulty), 99 } } })
	H.eq(e.currentContext.int0, 0, "SET_INT to readonly does not touch registers")
	e = run({ { frame = 0, op = OP.SET_FLOAT, offset = 0, args = { 555, fbits(1.0) } } })
	H.near(e.currentContext.float0, 0.0, 1e-9, "SET_FLOAT literal destination no-op")
end

-- ---------------------------------------------------------- random setters
do
	local h = host({ randomInt = 7, randomFloat = 1.5 })
	local e = run({ { frame = 0, op = OP.SET_INT_RAND, offset = 0, args = { iw(VAR.int1), 10 } } }, nil, h)
	H.eq(e.currentContext.int1, 7, "SET_INT_RAND stores random int")
	e = run({ { frame = 0, op = OP.SET_INT_RAND_MIN, offset = 0, args = { iw(VAR.int1), 10, 5 } } }, nil, h)
	H.eq(e.currentContext.int1, 12, "SET_INT_RAND_MIN adds minimum")
	e = run({ { frame = 0, op = OP.SET_FLOAT_RAND, offset = 0, args = { iw(VAR.float1), fbits(2.0) } } }, nil, h)
	H.near(e.currentContext.float1, 1.5, 1e-9, "SET_FLOAT_RAND stores random float")
	e = run({ { frame = 0, op = OP.SET_FLOAT_RAND_MIN, offset = 0, args = { iw(VAR.float1), fbits(2.0), fbits(0.5) } } }, nil, h)
	H.near(e.currentContext.float1, 2.0, 1e-9, "SET_FLOAT_RAND_MIN adds minimum")
	-- Destination type is ignored by the raw SetVar copy: int dest gets f32 bits.
	e = run({ { frame = 0, op = OP.SET_FLOAT_RAND, offset = 0, args = { iw(VAR.int1), fbits(2.0) } } }, nil, h)
	H.eq(e.currentContext.int1, Ecl.s32(fbits(1.5)), "SET_FLOAT_RAND to int stores f32 bits")
	e = run({ { frame = 0, op = OP.SET_INT_RAND, offset = 0, args = { iw(VAR.float1), 10 } } }, nil, h)
	H.eq(Ecl.GetInt(e, iw(VAR.float1), h), 7, "SET_INT_RAND to float stores int bits")
end

-- -------------------------------------------------- math by destination type
do
	-- Float destination uses float operands even with MATH_INT_ADD.
	local e = run({ { frame = 0, op = OP.MATH_INT_ADD, offset = 0,
		args = { iw(VAR.float1), fbits(1.5), fbits(0.5) } } })
	H.near(e.currentContext.float1, 2.0, 1e-9, "MATH_INT_ADD to float destination uses float math")
	-- Int destination uses raw int operands even with MATH_FLOAT_ADD.
	e = run({ { frame = 0, op = OP.MATH_FLOAT_ADD, offset = 0,
		args = { iw(VAR.int2), iw(VAR.int0), iw(VAR.int1) } } },
		function(en) en.currentContext.int0 = 4; en.currentContext.int1 = 5 end)
	H.eq(e.currentContext.int2, 9, "MATH_FLOAT_ADD to int destination uses integer math")
	-- Float variables in an int destination read their raw bits.
	e = run({ { frame = 0, op = OP.MATH_INT_ADD, offset = 0,
		args = { iw(VAR.int2), iw(VAR.float0), iw(VAR.float1) } } },
		function(en) en.currentContext.float0 = 1.5; en.currentContext.float1 = 0.0 end)
	H.eq(e.currentContext.int2, Ecl.s32(fbits(1.5)), "int math on float variables adds raw bits")
	-- Float math on int variables reads reinterpreted bits.
	e = run({ { frame = 0, op = OP.SET_FLOAT, offset = 0, args = { iw(VAR.float2), iw(VAR.int0) } } },
		function(en) en.currentContext.int0 = Ecl.s32(fbits(1.5)) end)
	H.near(e.currentContext.float2, 1.5, 1e-9, "float copy from int bits")
	-- Integer div/mod truncate toward zero like C++.
	e = run({
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int0), Ecl.s32(-7) } },
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 2 } },
		{ frame = 0, op = OP.MATH_INT_DIV, offset = 0, args = { iw(VAR.int2), iw(VAR.int0), iw(VAR.int1) } },
		{ frame = 0, op = OP.MATH_INT_MOD, offset = 0, args = { iw(VAR.int3), iw(VAR.int0), iw(VAR.int1) } },
	})
	H.eq(e.currentContext.int2, -3, "integer division truncates toward zero")
	H.eq(e.currentContext.int3, -1, "integer modulo keeps dividend sign")
	-- Integer overflow wraps 32-bit.
	e = run({
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int0), 2147483647 } },
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 1 } },
		{ frame = 0, op = OP.MATH_INT_ADD, offset = 0, args = { iw(VAR.int2), iw(VAR.int0), iw(VAR.int1) } },
	})
	H.eq(e.currentContext.int2, -2147483648, "integer add wraps to negative int32")
	-- Float results are stored as single precision.
	e = run({ { frame = 0, op = OP.MATH_FLOAT_DIV, offset = 0,
		args = { iw(VAR.float1), fbits(1.0), fbits(3.0) } } })
	H.eq(fbits(e.currentContext.float1), Ecl.f32Bits(1.0 / 3.0), "float division result quantized to f32")
end

-- ----------------------------------------------------- inc/dec and normangle
do
	local e = run({ { frame = 0, op = OP.MATH_INC, offset = 0, args = { iw(VAR.float0) } } },
		function(en) en.currentContext.float0 = 1.5 end)
	H.eq(Ecl.GetInt(e, iw(VAR.float0), host()), Ecl.s32(fbits(1.5) + 1), "MATH_INC increments raw bits")
	e = run({ { frame = 0, op = OP.MATH_DEC, offset = 0, args = { iw(VAR.int0) } } },
		function(en) en.currentContext.int0 = 5 end)
	H.eq(e.currentContext.int0, 4, "MATH_DEC decrements int")
	-- MATH_NORMANGLE reads lhs storage as float regardless of declared type.
	e = run({ { frame = 0, op = OP.MATH_REDUCE_ANGLE, offset = 0, args = { iw(VAR.int0) } } },
		function(en) en.currentContext.int0 = Ecl.s32(fbits(4.0)) end)
	-- Source AddNormalizeAngle uses f32 ZUN_PI/ZUN_2PI; 4 - ZUN_2PI rounds to
	-- the stored result bits (not the double-pi approximation).
	local ZUN_2PI = 6.2831854820251465
	H.eq(e.currentContext.int0, Ecl.s32(fbits(4.0 - ZUN_2PI)), "normangle on int var reinterprets float bits")
	e = run({ { frame = 0, op = OP.MATH_REDUCE_ANGLE, offset = 0, args = { iw(VAR.float0) } } },
		function(en) en.currentContext.float0 = -4.0 end)
	H.near(e.currentContext.float0, -4.0 + ZUN_2PI, 1e-6, "normangle on float var")
end

-- ------------------------------------------------------- line angle (atan2)
do
	local e = run({ { frame = 0, op = OP.MATH_LINE_ANGLE, offset = 0,
		args = { iw(VAR.float0), fbits(1.0), fbits(2.0), fbits(5.0), fbits(8.0) } } })
	H.near(e.currentContext.float0, math.atan2(8 - 2, 5 - 1), 1e-6,
		"MATH_LINE_ANGLE = atan2(arg4-arg2, arg3-arg1)")
	-- Int destination is ignored (source requires float output type).
	e = run({ { frame = 0, op = OP.MATH_LINE_ANGLE, offset = 0,
		args = { iw(VAR.int0), fbits(1.0), fbits(2.0), fbits(5.0), fbits(8.0) } } })
	H.eq(e.currentContext.int0, 0, "MATH_LINE_ANGLE ignores int destination")
end

-- --------------------------------------------- LOOP raw counter / CALL regs
do
	-- LOOP decrements an int register and jumps while > 0.
	local loopInstrs = {
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int0), 3 } },
		{ frame = 0, op = OP.LOOP, offset = 0, args = { 0, 0, iw(VAR.int0) } },
	}
	local engine = Ecl.NewEngine({ subs = { { loopInstrs[1], loopInstrs[2], { frame = 1, op = OP.NOP, offset = 0, args = {} } } } })
	local e = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	e.currentContext = Ecl.NewContext(0, 0, 0)
	H.eq(Ecl.Run(e, engine, host()), true, "LOOP instruction run")
	H.eq(e.currentContext.int0, 2, "LOOP decrements counter")
	-- Direct check of raw bit decrement for a float register.
	local e2 = run({ { frame = 0, op = OP.LOOP, offset = 0, args = { 0, 0, iw(VAR.float0) } } },
		function(en) en.currentContext.float0 = 1.5 end)
	H.eq(Ecl.GetInt(e2, iw(VAR.float0), host()), Ecl.s32(fbits(1.5) - 1), "LOOP decrements raw bits")

	-- CALL preserves non-argument registers; var0/float0 come from call args.
	local callee = {
		{ frame = 0, op = OP.MATH_INT_ADD, offset = 0, args = { iw(VAR.int2), iw(VAR.int1), 1 } },
		{ frame = 0, op = OP.MATH_FLOAT_ADD, offset = 0, args = { iw(VAR.float2), fw(VAR.float1), fw(VAR.float0) } },
		{ frame = 0, op = OP.RET, offset = 0, args = {} },
	}
	local caller = {
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 7 } },
		{ frame = 0, op = OP.SET_FLOAT, offset = 0, args = { iw(VAR.float1), fbits(2.5) } },
		{ frame = 0, op = OP.CALL, offset = 0, args = { 1, 4, fbits(1.5) } },
	}
	local engine2 = Ecl.NewEngine({ subs = { {}, callee } })
	-- Build caller with a NOP tail.
	caller[#caller + 1] = { frame = 1, op = OP.NOP, offset = 0, args = {} }
	engine2 = Ecl.NewEngine({ subs = { caller, callee } })
	local c = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	c.currentContext = Ecl.NewContext(0, 0, 0)
	local ok, err = Ecl.Run(c, engine2, host())
	H.eq(ok, true, "CALL/RET program ran: " .. tostring(err))
	H.eq(c.currentContext.subId, 0, "RET restores caller context")
	H.eq(c.currentContext.int1, 7, "caller register restored after RET")
	H.near(c.currentContext.float1, 2.5, 1e-9, "caller float restored after RET")
	H.eq(c.stackDepth, 0, "call stack balanced")
	-- Inspect callee registers by spawning it directly with inherited values.
	local c2 = Ecl.Spawn(engine2, 1, { x = 0, y = 0, z = 0 }, 1, 0, 0)
	c2.currentContext.int0, c2.currentContext.int1 = 4, 7
	c2.currentContext.float0, c2.currentContext.float1 = 1.5, 2.5
	-- Direct RET without a caller is reported as an error after executing math.
	local ok2 = Ecl.Run(c2, engine2, host())
	H.eq(ok2, false, "direct RET without caller errors")
	H.eq(c2.currentContext.int2, 8, "callee inherited int1=7 and used int0=4")
	H.near(c2.currentContext.float2, 4.0, 1e-9, "callee inherited float1=2.5 and used float0=1.5")
end

-- ------------------------------------------- interrupts / context switching
do
	-- SetContextSub preserves registers and resets only subId/pc/time.
	local engine = Ecl.NewEngine({ subs = { { NOP }, { NOP } } })
	local e = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	e.currentContext = Ecl.NewContext(0, 0, 0)
	e.currentContext.int1, e.currentContext.float1 = 7, 2.5
	e.currentContext.counter2, e.currentContext.compareRegister = 3, -1
	H.eq(Ecl.SetContextSub(e, 1, engine), true, "SetContextSub succeeds")
	H.eq(e.currentContext.subId, 1, "SetContextSub changes sub id")
	H.eq(e.currentContext.pc, 1, "SetContextSub resets pc")
	H.eq(e.currentContext.time, 0, "SetContextSub resets time")
	H.eq(e.currentContext.int1, 7, "SetContextSub preserves int registers")
	H.near(e.currentContext.float1, 2.5, 1e-9, "SetContextSub preserves float registers")
	H.eq(e.currentContext.counter2, 3, "SetContextSub preserves counters")
	H.eq(e.currentContext.compareRegister, -1, "SetContextSub preserves compare register")

	-- ENEMY_INTERRUPT runs the interrupt sub immediately, inherits registers,
	-- and RET resumes at the instruction after ENEMY_INTERRUPT.
	local sub1 = {
		{ frame = 0, op = OP.MATH_INT_ADD, offset = 0, args = { iw(VAR.int2), iw(VAR.int1), 1 } },
		{ frame = 0, op = OP.MATH_FLOAT_ADD, offset = 0, args = { iw(VAR.float2), iw(VAR.float1), fbits(0.5) } },
		{ frame = 1, op = OP.NOP, offset = 0, args = {} },
	}
	local main = {
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 7 } },
		{ frame = 0, op = OP.SET_FLOAT, offset = 0, args = { iw(VAR.float1), fbits(2.5) } },
		{ frame = 0, op = OP.ENEMY_INTERRUPT_SET, offset = 0, args = { 1, 0 } },
		{ frame = 0, op = OP.ENEMY_INTERRUPT, offset = 0, args = { 0 } },
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int3), 9 } },
		{ frame = 1, op = OP.NOP, offset = 0, args = {} },
	}
	local eng = Ecl.NewEngine({ subs = { main, sub1 } })
	local en = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	en.currentContext = Ecl.NewContext(0, 0, 0)
	local ok, err = Ecl.Run(en, eng, host())
	H.eq(ok, true, "interrupt program ran: " .. tostring(err))
	H.eq(en.currentContext.subId, 1, "ENEMY_INTERRUPT switches to the interrupt sub")
	H.eq(en.currentContext.int1, 7, "interrupt sub inherited int1=7")
	H.near(en.currentContext.float1, 2.5, 1e-9, "interrupt sub inherited float1=2.5")
	H.eq(en.currentContext.int2, 8, "interrupt sub used inherited int1")
	H.near(en.currentContext.float2, 3.0, 1e-9, "interrupt sub used inherited float1")
	H.eq(en.stackDepth, 1, "caller frame saved on the call stack for the interrupt")

	-- A pending runInterrupt (timeline boss interrupt) skips the current
	-- instruction (source advances currentInstr before saving the frame).
	local main2 = {
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int0), 1 } },
		{ frame = 0, op = OP.SET_INT, offset = 0, args = { iw(VAR.int1), 2 } },
		{ frame = 1, op = OP.NOP, offset = 0, args = {} },
	}
	local interruptSub = {
		{ frame = 0, op = OP.MATH_FLOAT_ADD, offset = 0, args = { iw(VAR.float1), iw(VAR.float0), fbits(0.5) } },
		{ frame = 0, op = OP.MOVE_POSITION, offset = 0, args = { fw(VAR.float1), fbits(0), fbits(0) } },
		{ frame = 0, op = OP.RET, offset = 0, args = {} },
	}
	local eng2 = Ecl.NewEngine({ subs = { main2, interruptSub } })
	local en2 = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
	en2.currentContext = Ecl.NewContext(0, 0, 0)
	en2.interrupts[0] = 1
	en2.pendingInterrupt = 0
	en2.currentContext.float0 = 1.5
	local ok3, err3 = Ecl.Run(en2, eng2, host())
	H.eq(ok3, true, "pending interrupt program ran: " .. tostring(err3))
	H.eq(en2.currentContext.int0, 0, "pending interrupt skips the current instruction")
	H.eq(en2.currentContext.int1, 2, "next instruction runs after interrupt RET")
	H.near(en2.position.x, 2.0, 1e-6, "interrupt sub inherited float0 and moved the enemy")
	H.eq(en2.currentContext.subId, 0, "RET from pending interrupt returns to caller")
	H.eq(en2.stackDepth, 0, "pending interrupt stack balanced")
end

H.finish("ecl_numeric")
