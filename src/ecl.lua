-- Flightpath Touhou: Lua implementation of the Touhou 6 ECL virtual machine.
--
-- The decoded bytecode comes from FlightpathTouhou_Data (private, generated from
-- the player's own copy). This module is pure logic: the caller supplies a host
-- table for RNG, rank interpolation, player position, bullet spawning, enemy
-- creation, lasers and presentation hooks. Run() advances one ECL context by one
-- 60 Hz tick, mirroring EclManager::RunEcl in GensokyoClub/th06 (1.02h).
local T = FlightpathTouhou
local Ecl = {}
T.Ecl = Ecl

local floor = math.floor
local atan2 = math.atan2 or math.atan
-- Source ZUN_PI/ZUN_2PI are f32 constants (utils::AddNormalizeAngle keeps +f32pi).
local PI = 3.1415927410125732
local TWO_PI = 6.2831854820251465
local HALF_PI = 1.5707963705062866
Ecl.MAX_STACK = 7
Ecl.MAX_STEPS_PER_TICK = 100000

-- EclOpcode enum in 1.02h order (BUILT_SINCE(100) entries are present in TH06).
local OP_NAMES = {
	"NOP", "ENEMY_DELETE", "JUMP", "LOOP", "SET_INT", "SET_FLOAT", "SET_INT_RAND", "SET_INT_RAND_MIN",
	"SET_FLOAT_RAND", "SET_FLOAT_RAND_MIN", "SET_VAR_SELF_X", "SET_VAR_SELF_Y", "SET_VAR_SELF_Z",
	"MATH_INT_ADD", "MATH_INT_SUB", "MATH_INT_MUL", "MATH_INT_DIV", "MATH_INT_MOD", "MATH_INC", "MATH_DEC",
	"MATH_FLOAT_ADD", "MATH_FLOAT_SUB", "MATH_FLOAT_MUL", "MATH_FLOAT_DIV", "MATH_FLOAT_MOD",
	"MATH_LINE_ANGLE", "MATH_REDUCE_ANGLE", "CMP_INT", "CMP_FLOAT", "JUMP_LSS", "JUMP_LEQ", "JUMP_EQU",
	"JUMP_GRE", "JUMP_GEQ", "JUMP_NEQ", "CALL", "RET", "CALL_LSS", "CALL_LEQ", "CALL_EQU", "CALL_GRE",
	"CALL_GEQ", "CALL_NEQ", "MOVE_POSITION", "MOVE_AXIS_SPEED", "MOVE_VELOCITY", "MOVE_ANGULAR_VELOCITY",
	"MOVE_SPEED", "MOVE_ACCELERATION", "MOVE_RAND", "MOVE_RAND_IN_BOUNDS", "MOVE_TOWARDS_PLAYER",
	"MOVE_VELOCITY_INTERP_DECELERATE", "MOVE_VELOCITY_INTERP_DECELERATE_FAST", "MOVE_VELOCITY_INTERP_ACCELERATE",
	"MOVE_VELOCITY_INTERP_ACCELERATE_FAST", "MOVE_POSITION_INTERP_LINEAR", "MOVE_POSITION_INTERP_DECELERATE",
	"MOVE_POSITION_INTERP_DECELERATE_FAST", "MOVE_POSITION_INTERP_ACCELERATE", "MOVE_POSITION_INTERP_ACCELERATE_FAST",
	"MOVE_AS_INTERP_DECELERATE", "MOVE_AS_INTERP_DECELERATE_FAST", "MOVE_AS_INTERP_ACCELERATE",
	"MOVE_AS_INTERP_ACCELERATE_FAST", "MOVE_BOUNDS_SET", "MOVE_BOUNDS_DISABLE", "BULLET_FAN_AIMED", "BULLET_FAN",
	"BULLET_CIRCLE_AIMED", "BULLET_CIRCLE", "BULLET_OFFSET_CIRCLE_AIMED", "BULLET_OFFSET_CIRCLE",
	"BULLET_RANDOM_ANGLE", "BULLET_RANDOM_SPEED", "BULLET_RANDOM", "SHOOT_INTERVAL", "SHOOT_INTERVAL_DELAYED",
	"SHOOT_DISABLE", "SHOOT_ENABLE", "SHOOT_NOW", "SHOOT_OFFSET", "BULLET_EFFECTS", "BULLET_CANCEL",
	"BULLET_SOUND", "LASER_CREATE", "LASER_CREATE_AIMED", "LASER_INDEX", "LASER_ROTATE",
	"LASER_ROTATE_FROM_PLAYER", "LASER_OFFSET", "LASER_TEST", "LASER_CANCEL", "SPELLCARD_START",
	"SPELLCARD_END", "ENEMY_CREATE", "ENEMY_KILL_ALL", "ANM_SET_MAIN", "ANM_SET_POSES", "ANM_SET_SLOT",
	"ANM_DEATH_EFFECTS", "BOSS_SET", "ORBIT_EFFECT", "ENEMY_SET_HITBOX", "ENEMY_FLAG_COLLISION",
	"ENEMY_FLAG_CAN_TAKE_DAMAGE", "EFFECT_SOUND", "ENEMY_FLAGS_DEATH", "DEATH_CALLBACK_SUB", "ENEMY_INTERRUPT_SET",
	"ENEMY_INTERRUPT", "ENEMY_LIFE_SET", "PHASE_TIMER_SET", "LIFE_CALLBACK_THRESHOLD", "LIFE_CALLBACK_SUB",
	"TIMER_CALLBACK_THRESHOLD", "TIMER_CALLBACK_SUB", "ENEMY_FLAG_INTERACTABLE", "EFFECT_PARTICLE", "DROP_ITEMS",
	"ANM_FLAG_ROTATION", "EX_INS_CALL", "EX_INS_REPEAT", "ECL_TIME_ADD", "DROP_ITEM_ID", "STD_UNPAUSE",
	"BOSS_SET_LIFE_COUNT", "DEBUG_WATCH", "ANM_INTERRUPT_MAIN", "ANM_INTERRUPT_SLOT", "ENEMY_FLAG_DISABLE_CALLSTACK",
	"BULLET_RANK_INFLUENCE", "ENEMY_FLAG_INVISIBLE", "PHASE_ADVANCE", "LASER_CLEAR_ALL", "SPELLCARD_FLAG_TIMEOUT",
}
local OP = {}
for i, name in ipairs(OP_NAMES) do OP[name] = i - 1 end
Ecl.OP = OP
Ecl.OP_NAMES = OP_NAMES

------------------------------------------------------------------------ raw words / floats
local function s32(word)
	word = (word or 0) % 4294967296
	if word < 0 then word = word + 4294967296 end
	if word >= 2147483648 then return word - 4294967296 end
	return word
end

local function u32(value)
	value = value % 4294967296
	if value < 0 then value = value + 4294967296 end
	return value
end

local function s16(value)
	value = floor(tonumber(value) or 0) % 65536
	if value >= 32768 then value = value - 65536 end
	return value
end

-- IEEE-754 single -> Lua double from the raw argument word.
local function f32(word)
	word = word or 0
	if word < 0 or word >= 4294967296 then word = u32(word) end
	local sign = 1
	if word >= 2147483648 then sign = -1; word = word - 2147483648 end
	local exp = floor(word / 8388608)
	local mant = word - exp * 8388608
	if exp == 0 then
		if mant == 0 then return sign * 0.0 end
		return sign * (mant / 8388608) * 2 ^ (-126)
	elseif exp == 255 then
		if mant == 0 then return sign * math.huge end
		return 0 / 0
	end
	return sign * (1 + mant / 8388608) * 2 ^ (exp - 127)
end
Ecl.f32 = f32
Ecl.s32 = s32

-- IEEE-754 single bit pattern from a Lua number (round-to-nearest-even).
local function f32Bits(value)
	if value ~= value then return 0x7FC00000 end
	local sign = 0
	if value < 0 then sign = 0x80000000; value = -value end
	if value == math.huge then return sign + 0x7F800000 end
	if value == 0 then return sign end
	local m, e = math.frexp(value)
	local exp = e - 1 + 127
	if exp <= 0 then
		local scaled = value * 2 ^ 149
		local mant = floor(scaled)
		local rem = scaled - mant
		if rem > 0.5 or (rem == 0.5 and mant % 2 == 1) then mant = mant + 1 end
		if mant >= 0x800000 then return sign + 0x00800000 end
		return sign + mant
	elseif exp >= 255 then
		return sign + 0x7F800000
	end
	local scaled = (m * 2 - 1) * 0x800000
	local mant = floor(scaled)
	local rem = scaled - mant
	if rem > 0.5 or (rem == 0.5 and mant % 2 == 1) then mant = mant + 1 end
	if mant >= 0x800000 then
		mant = 0
		exp = exp + 1
		if exp >= 255 then return sign + 0x7F800000 end
	end
	return sign + exp * 0x800000 + mant
end
Ecl.f32Bits = f32Bits

local function toF32(value)
	return f32(f32Bits(value))
end
Ecl.ToF32 = toF32

local function truncToInt(value)
	if value >= 0 then return floor(value) end
	return -floor(-value)
end

local function idiv(a, b)
	if b == 0 then return 0 end
	return truncToInt(a / b)
end

local function imod(a, b)
	if b == 0 then return 0 end
	return a - idiv(a, b) * b
end

local function reduceAngle(angle)
	while angle > PI do
		angle = angle - TWO_PI
	end
	while angle < -PI do
		angle = angle + TWO_PI
	end
	return angle
end
Ecl.ReduceAngle = reduceAngle

-- utils::AddNormalizeAngle bounds its loops to 18 iterations per direction.
local function addNormalizeAngle(angle, add)
	local i = 0
	angle = angle + add
	while angle > PI do
		angle = angle - TWO_PI
		if i > 16 then break end
		i = i + 1
	end
	while angle < -PI do
		angle = angle + TWO_PI
		if i > 16 then break end
		i = i + 1
	end
	return angle
end

-- Inline zero-terminated byte string in raw instruction words, starting at a
-- 1-based word index. ECL strings are Shift-JIS bytes; the host interprets them.
local function inlineString(args, startWord, maxBytes)
	local bytes = {}
	for wi = startWord, #args do
		local w = args[wi] or 0
		for b = 0, 3 do
			if #bytes >= (maxBytes or 1024) then break end
			local byte = floor(w / (256 ^ b)) % 256
			if byte == 0 then return table.concat(bytes) end
			bytes[#bytes + 1] = string.char(byte)
		end
	end
	return table.concat(bytes)
end
Ecl.InlineString = inlineString

------------------------------------------------------------------------ variables
local function varId(word)
	local id = s32(word)
	if id >= -10025 and id <= -10001 then return id end
	return nil
end

-- ECL variable kinds for reads/writes. Read-only variables return true as third value.
local function variableInfo(enemy, word)
	local id = varId(word)
	if not id then return nil end
	if id == -10001 then return "int", "int0" end
	if id == -10002 then return "int", "int1" end
	if id == -10003 then return "int", "int2" end
	if id == -10004 then return "int", "int3" end
	if id == -10005 then return "float", "float0" end
	if id == -10006 then return "float", "float1" end
	if id == -10007 then return "float", "float2" end
	if id == -10008 then return "float", "float3" end
	if id == -10009 then return "int", "counter0" end
	if id == -10010 then return "int", "counter1" end
	if id == -10011 then return "int", "counter2" end
	if id == -10012 then return "int", "counter3" end
	if id == -10013 then return "int", "difficulty", true end
	if id == -10014 then return "int", "rank", true end
	if id == -10015 then return "float", "position.x" end
	if id == -10016 then return "float", "position.y" end
	if id == -10017 then return "float", "position.z" end
	if id == -10018 then return "float", "player.x", true end
	if id == -10019 then return "float", "player.y", true end
	if id == -10020 then return "float", "player.z", true end
	if id == -10021 then return "float", "player.angle", true end
	if id == -10022 then return "int", "phaseTimer" end
	if id == -10023 then return "float", "player.distance", true end
	if id == -10024 then return "int", "life" end
	if id == -10025 then return "int", "player.shot", true end
	return nil
end

local function hook(host, name, ...)
	local fn = host and host[name]
	if type(fn) == "function" then return fn(host, ...) end
end

local function difficulty(host)
	local v = hook(host, "getDifficulty")
	if type(v) ~= "number" then return 1 end
	return v
end

local function gameSpeed(host)
	local v = hook(host, "gameSpeed")
	if type(v) ~= "number" then return 1.0 end
	return v
end

local function playerPosition(host)
	if host and type(host.playerPosition) == "function" then
		local x, y, z = host:playerPosition()
		return x or 0, y or 0, z or 0
	end
	local p = host and host.player
	if type(p) == "table" then
		return p.x or p[1] or 0, p.y or p[2] or 0, p.z or p[3] or 0
	end
	return 0, 0, 0
end

local function angleToPoint(enemy, host, x, y)
	if host and type(host.angleToPlayer) == "function" then
		return host:angleToPlayer(enemy, x, y)
	end
	local px, py = playerPosition(host)
	local rx, ry = px - x, py - y
	if rx == 0 and ry == 0 then return HALF_PI end
	return atan2(ry, rx)
end

local function playerAngle(enemy, host)
	return angleToPoint(enemy, host, enemy.position.x, enemy.position.y)
end

local function playerDistance(enemy, host)
	local px, py, pz = playerPosition(host)
	local dx, dy, dz = px - enemy.position.x, py - enemy.position.y, pz - enemy.position.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function intFieldValue(enemy, field, host)
	local ctx = enemy.currentContext
	if field == "difficulty" then return truncToInt(difficulty(host)) end
	if field == "rank" then
		local r = hook(host, "getRank")
		return truncToInt(type(r) == "number" and r or 0)
	end
	if field == "phaseTimer" then return truncToInt(enemy.phaseTimer or 0) end
	if field == "life" then return truncToInt(enemy.life or 0) end
	if field == "player.shot" then
		local s = hook(host, "getPlayerShot")
		return truncToInt(type(s) == "number" and s or 0)
	end
	if ctx[field] ~= nil then return truncToInt(ctx[field]) end
	return 0
end

local function floatFieldValue(enemy, field, host)
	local ctx = enemy.currentContext
	if field == "position.x" then return enemy.position.x
	elseif field == "position.y" then return enemy.position.y
	elseif field == "position.z" then return enemy.position.z
	elseif field == "player.x" then return (playerPosition(host))
	elseif field == "player.y" then return select(2, playerPosition(host))
	elseif field == "player.z" then return select(3, playerPosition(host))
	elseif field == "player.angle" then return playerAngle(enemy, host)
	elseif field == "player.distance" then return playerDistance(enemy, host)
	end
	if ctx[field] ~= nil then return ctx[field] end
	return 0.0
end

-- GetVar(&word) dereferenced as a raw 32-bit value: int variables give their
-- value, float variables give their IEEE-754 bits, and unknown ids are the raw
-- operand word itself.
local function varBits(enemy, word, host)
	local kind, field = variableInfo(enemy, word)
	if not kind then return u32(word or 0) end
	if kind == "int" then
		return u32(intFieldValue(enemy, field, host))
	end
	return f32Bits(floatFieldValue(enemy, field, host))
end

-- SetVar(lhs, raw bits): copies bits into the destination variable's storage
-- type (int variables store the signed word; float variables reinterpret the
-- bits as f32), matching the original's raw pointer copy.
local function writeBits(enemy, word, bits, host)
	local kind, field, readonly = variableInfo(enemy, word)
	if not kind or readonly then return end
	if kind == "int" then
		local value = s32(bits)
		if field == "phaseTimer" then enemy.phaseTimer = value
		elseif field == "life" then enemy.life = value
		else enemy.currentContext[field] = value end
	else
		local value = f32(bits)
		if field == "position.x" then enemy.position.x = value
		elseif field == "position.y" then enemy.position.y = value
		elseif field == "position.z" then enemy.position.z = value
		else enemy.currentContext[field] = value end
	end
end

-- GetVarValue: integer variables give their value; float/read-only float
-- variables give their raw f32 bits as a signed i32; literals are raw words.
local function getInt(enemy, word, host)
	word = word or 0
	local id = varId(word)
	if not id then return s32(word) end
	local kind, field = variableInfo(enemy, word)
	if kind == "int" then return intFieldValue(enemy, field, host) end
	return s32(f32Bits(floatFieldValue(enemy, field, host)))
end
Ecl.GetInt = getInt

-- GetVarFloatValue: the operand is a float word whose truncated value selects
-- a variable id (float(varId) encoding); otherwise it is a literal f32.
-- Float destinations return their value; int destinations reinterpret bits.
local function getFloat(enemy, word, host)
	word = word or 0
	local raw = f32(word)
	local asInt = truncToInt(raw)
	if asInt >= -10025 and asInt <= -10001 then
		local kind, field = variableInfo(enemy, asInt)
		if kind then
			if kind == "float" then return floatFieldValue(enemy, field, host) end
			return f32(u32(intFieldValue(enemy, field, host)))
		end
	end
	return raw
end
Ecl.GetFloat = getFloat

-- Numeric typed write helper (quantizes float values to single precision).
local function setNumber(enemy, word, value)
	local kind, field, readonly = variableInfo(enemy, word)
	if not kind or readonly then return end
	if kind == "int" then
		writeBits(enemy, word, u32(truncToInt(value)), nil)
	else
		writeBits(enemy, word, f32Bits(value), nil)
	end
end

local function targetReadonly(enemy, word)
	local _, _, readonly = variableInfo(enemy, word)
	return readonly == true
end

-- EclSetVar(out, rhsWord): raw 32-bit copy from the rhs storage/variable.
local function assignFromWord(enemy, outWord, rhsWord, host)
	writeBits(enemy, outWord, varBits(enemy, rhsWord, host), host)
end
Ecl.AssignFromWord = assignFromWord

-- GetVar(&word) dereferenced as a float: float variables give their value, int
-- variables reinterpret bits, literals are f32(raw word).
local function readStorageFloat(enemy, word, host)
	local kind, field = variableInfo(enemy, word)
	if not kind then return f32(word or 0) end
	if kind == "float" then return floatFieldValue(enemy, field, host) end
	return f32(u32(intFieldValue(enemy, field, host)))
end

------------------------------------------------------------------------ state
local function newContext(subId, int0, float0)
	return {
		subId = subId or 0, pc = 1, time = 0,
		int0 = int0 or 0, int1 = 0, int2 = 0, int3 = 0,
		float0 = float0 or 0.0, float1 = 0.0, float2 = 0.0, float3 = 0.0,
		counter0 = 0, counter1 = 0, counter2 = 0, counter3 = 0,
		compareRegister = 0, funcSetFunc = nil,
	}
end

local function copyContext(ctx)
	local out = {}
	for k, v in pairs(ctx) do out[k] = v end
	return out
end

local function newEnemy(position, life, itemDrop, score)
	local p = position or { x = 0, y = 0, z = 0 }
	local enemy = {
		position = { x = p.x or p[1] or 0, y = p.y or p[2] or 0, z = p.z or p[3] or 0 },
		axisSpeed = { x = 0, y = 0, z = 0 },
		angle = 0.0, speed = 0.0, acceleration = 0.0, angularVelocity = 0.0,
		life = life or 1, maxLife = life or 1, itemDrop = itemDrop or 0, score = score or 0,
		flags = {
			movementMode = 0, moveInterpMode = 0, shootingDisabled = false, mirrored = false,
			isSlotOccupied = true, isInteractable = false, hasContactHitbox = false,
			hasBeenInBounds = false, isBoss = false, isDamageable = true, deathMode = 0,
			rotateAnm = false, hasMovementBounds = false, disableCallStack = false,
			isInvisible = false, isTimeoutSpell = false,
		},
		hitboxSize = { x = 0, y = 0, z = 0 },
		moveLimit = { left = 0, top = 0, right = 0, bottom = 0 },
		moveInterpOffset = { x = 0, y = 0, z = 0 },
		moveInterpInitialPos = { x = 0, y = 0, z = 0 },
		moveInterpDuration = 0, moveInterpTime = 0,
		shootInterval = 0, shootIntervalTimer = 0,
		exInsFunc6Angle = 0, exInsFunc6Timer = 0, exInsFunc6TimerPrev = 0,
		exInsFunc10Timer = 0, anmExLeft = -1, effectIdx = 0,
		shootOffset = { x = 0, y = 0, z = 0 },
		bulletProps = {
			position = { x = 0, y = 0, z = 0 }, sprite = 0, color = 0, aimMode = 0,
			count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
			flags = 0, unk_4a = 0, shootSfx = 0,
			exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		},
		laserProps = {
			position = { x = 0, y = 0, z = 0 }, sprite = 0, color = 0, angle1 = 0, speed1 = 0,
			startOffset = 0, endOffset = 0, maxLength = 0, maxWidth = 0, startTime = 0,
			duration = 0, despawnDuration = 0, hitboxStartTime = 0, hitboxEndDelay = 0,
			flags = 0, aimMode = 0,
		},
		lasers = {}, laserStore = 0,
		orbitEffectCount = 0,
		bulletRankSpeedLow = 0, bulletRankSpeedHigh = 0,
		bulletRankAmount1Low = 0, bulletRankAmount1High = 0,
		bulletRankAmount2Low = 0, bulletRankAmount2High = 0,
		phaseTimer = 0, deathCallbackSub = -1, lifeCallbackThreshold = -1, lifeCallbackSub = -1,
		timerCallbackThreshold = -1, timerCallbackSub = -1,
		deathParticle = 0, deathSparkParticle = 0, unkParticle = 0,
		anmPoseDefault = -1, anmPoseNeutralFromLeft = -1, anmPoseNeutralFromRight = -1,
		anmPoseLeft = -1, anmPoseRight = -1, anmPoseCurrent = 0, anmPoseSerial = 0,
		interrupts = {}, pendingInterrupt = -1,
		savedContextStack = {}, stackDepth = 0,
		currentContext = newContext(0, 0, 0.0),
	}
	return enemy
end
Ecl.NewEnemy = newEnemy

function Ecl.NewContext(subId, int0, float0)
	return newContext(subId, int0, float0)
end

function Ecl.NewEngine(eclData)
	assert(type(eclData) == "table" and type(eclData.subs) == "table", "ECL data with subs is required")
	local maps = {}
	for si, sub in ipairs(eclData.subs) do
		local map = {}
		for i, instr in ipairs(sub) do
			if instr.offset then map[instr.offset] = i end
		end
		maps[si] = map
	end
	return { data = eclData, subs = eclData.subs, maps = maps, timeline = eclData.timeline or {} }
end

-- CallEclSub only changes subId, instruction pointer and script time; all
-- registers (int/float/counters/compare/funcSetFunc) are inherited from the
-- previous context, so callbacks and interrupts keep the caller's registers.
function Ecl.SetContextSub(enemy, subId, engine)
	if not engine.subs[subId + 1] then return false, "invalid sub " .. tostring(subId) end
	local ctx = enemy.currentContext and copyContext(enemy.currentContext) or newContext(subId, 0, 0.0)
	ctx.subId = subId
	ctx.pc = 1
	ctx.time = 0
	enemy.currentContext = ctx
	return true
end

local function clampPos(enemy)
	if not enemy.flags.hasMovementBounds then return end
	local p, lim = enemy.position, enemy.moveLimit
	if p.x < lim.left then p.x = lim.left elseif p.x > lim.right then p.x = lim.right end
	if p.y < lim.top then p.y = lim.top elseif p.y > lim.bottom then p.y = lim.bottom end
end

local function spawnBullets(enemy, host)
	hook(host, "spawnBullets", enemy, enemy.bulletProps)
end

local function playerPointForLaser(laser, host, fallbackEnemy)
	if laser and laser.pos then return angleToPoint(fallbackEnemy, host, laser.pos.x, laser.pos.y) end
	return playerAngle(fallbackEnemy, host)
end

local function moveDirTime(enemy, instr, host)
	local a = instr.args
	local duration = getInt(enemy, a[1], host)
	local angle = getFloat(enemy, a[2], host)
	local speed = f32(a[3])
	local off = enemy.moveInterpOffset
	off.x = math.cos(angle) * speed * duration / 2.0
	off.y = math.sin(angle) * speed * duration / 2.0
	off.z = 0
	local init = enemy.moveInterpInitialPos
	init.x, init.y, init.z = enemy.position.x, enemy.position.y, enemy.position.z
	enemy.moveInterpDuration, enemy.moveInterpTime = duration, duration
	enemy.flags.movementMode = 2
end

local function movePosTime(enemy, instr, host)
	local a = instr.args
	local duration = getInt(enemy, a[1], host)
	local nx, ny, nz = getFloat(enemy, a[2], host), getFloat(enemy, a[3], host), getFloat(enemy, a[4], host)
	local p = enemy.position
	local off = enemy.moveInterpOffset
	off.x, off.y, off.z = nx - p.x, ny - p.y, nz - p.z
	local init = enemy.moveInterpInitialPos
	init.x, init.y, init.z = p.x, p.y, p.z
	enemy.moveInterpDuration, enemy.moveInterpTime = duration, duration
	enemy.flags.movementMode = 2
	enemy.axisSpeed.x, enemy.axisSpeed.y, enemy.axisSpeed.z = 0, 0, 0
end

local function moveAsTime(enemy, instr, host)
	local duration = getInt(enemy, instr.args[1], host)
	local angle, speed = enemy.angle, enemy.speed
	local off = enemy.moveInterpOffset
	off.x = math.cos(angle) * speed * duration / 2.0
	off.y = math.sin(angle) * speed * duration / 2.0
	off.z = 0
	local p, init = enemy.position, enemy.moveInterpInitialPos
	init.x, init.y, init.z = p.x, p.y, p.z
	enemy.moveInterpDuration, enemy.moveInterpTime = duration, duration
	enemy.flags.movementMode = 2
end

local function bankInterpolate(enemy)
	if enemy.flags.movementMode == 1 then
		local dt = gameSpeed(enemy._host)
		enemy.angle = reduceAngle(enemy.angle + dt * enemy.angularVelocity)
		enemy.speed = toF32(enemy.speed + dt * enemy.acceleration)
		-- Source sincosmul stores f32 results (sinf/cosf), which matters at
		-- exact bounds tangencies such as an enemy at y=-16 with half-height16.
		enemy.axisSpeed.x = toF32(math.cos(enemy.angle) * enemy.speed)
		enemy.axisSpeed.y = toF32(math.sin(enemy.angle) * enemy.speed)
		enemy.axisSpeed.z = 0
	elseif enemy.flags.movementMode == 2 then
		enemy.moveInterpTime = enemy.moveInterpTime - 1
		local duration = enemy.moveInterpDuration
		local t = duration ~= 0 and (enemy.moveInterpTime / duration) or 0
		if t >= 1.0 then t = 1.0 end
		local mode = enemy.flags.moveInterpMode
		if mode == 0 then t = 1.0 - t
		elseif mode == 1 then t = 1.0 - t * t
		elseif mode == 2 then t = 1.0 - t * t * t * t
		elseif mode == 3 then t = 1.0 - t; t = t * t
		elseif mode == 4 then t = 1.0 - t; t = t * t * t * t end
		local o, init, p, sp = enemy.moveInterpOffset, enemy.moveInterpInitialPos, enemy.position, enemy.axisSpeed
		sp.x = toF32(t * o.x + init.x - p.x)
		sp.y = toF32(t * o.y + init.y - p.y)
		sp.z = 0
		enemy.angle = atan2(sp.y, sp.x)
		if enemy.moveInterpTime <= 0 then
			enemy.flags.movementMode = 0
			p.x, p.y = init.x + o.x, init.y + o.y
			sp.x, sp.y, sp.z = 0, 0, 0
		end
	end
end

local function randLerpInt(host, low, high)
	local fn = host and host.rankLerpInt
	if type(fn) == "function" then return fn(host, low, high) end
	return low
end

local function randLerpFloat(host, low, high)
	local fn = host and host.rankLerpFloat
	if type(fn) == "function" then return fn(host, low, high) end
	return low
end

local function randomInt(host, range)
	if range <= 0 then return 0 end
	local fn = host and host.randomInt
	if type(fn) == "function" then return fn(host, range) end
	return floor(math.random() * range)
end

local function randomFloat(host, range)
	local fn = host and host.randomFloat
	if type(fn) == "function" then return fn(host, range) end
	return math.random() * range
end

local function finishTick(enemy, host)
	enemy._host = host
	bankInterpolate(enemy)
	enemy._host = nil
	if enemy.life > 0 then
		if enemy.shootInterval > 0 then
			enemy.shootIntervalTimer = enemy.shootIntervalTimer + 1
			if enemy.shootIntervalTimer >= enemy.shootInterval then
				local bp = enemy.bulletProps
				bp.position.x = enemy.position.x + enemy.shootOffset.x
				bp.position.y = enemy.position.y + enemy.shootOffset.y
				bp.position.z = enemy.position.z + enemy.shootOffset.z
				spawnBullets(enemy, host)
				enemy.shootIntervalTimer = 0
			end
		end
		-- Pose scripts are handled by the ANM host; ECL only updates them.
		local ctx = enemy.currentContext
		if ctx.funcSetFunc then hook(host, "exIns", enemy, ctx.funcSetFunc, nil) end
	end
	enemy.currentContext.time = enemy.currentContext.time + 1
end

-- Lua 5.1 has no bitwise operators; difficulty masks are powers of two.
local function difficultyMask(diff)
	if diff < 0 or diff > 8 then return 0 end
	return 2 ^ diff
end

local function compareCondition(op, cmp)
	if op == OP.JUMP_LSS or op == OP.CALL_LSS then return cmp < 0 end
	if op == OP.JUMP_LEQ or op == OP.CALL_LEQ then return cmp <= 0 end
	if op == OP.JUMP_EQU or op == OP.CALL_EQU then return cmp == 0 end
	if op == OP.JUMP_GRE or op == OP.CALL_GRE then return cmp > 0 end
	if op == OP.JUMP_GEQ or op == OP.CALL_GEQ then return cmp >= 0 end
	if op == OP.JUMP_NEQ or op == OP.CALL_NEQ then return cmp ~= 0 end
	return false
end

local function doCall(enemy, subId, i0, f0)
	if not enemy.currentContext then return false end
	local depth = enemy.stackDepth
	-- Matches EclManager::RunEcl: the slot at depth==MAX is a dummy that is
	-- overwritten by overflow calls while stackDepth stays at MAX. CallEclSub
	-- only changes subId/time/instruction pointer; other registers are
	-- inherited from the caller, then var0/float0 are set from call args.
	if not enemy.flags.disableCallStack then
		enemy.savedContextStack[depth + 1] = copyContext(enemy.currentContext)
	end
	local ctx = copyContext(enemy.currentContext)
	ctx.subId = subId
	ctx.pc = 1
	ctx.time = 0
	ctx.int0 = i0 or 0
	ctx.float0 = f0 or 0.0
	enemy.currentContext = ctx
	if not enemy.flags.disableCallStack and depth < Ecl.MAX_STACK then
		enemy.stackDepth = depth + 1
	end
	return true
end

------------------------------------------------------------------------ dispatch
-- Runs one due instruction. Returns "next" or "jumped"; mutates pc/time/context.
local function stepInstruction(enemy, instr, pc, subMap, engine, host)
	local op = instr.op
	local a = instr.args
	local ctx = enemy.currentContext

	-- Control flow ---------------------------------------------------------
	if op == OP.JUMP or op == OP.JUMP_LSS or op == OP.JUMP_LEQ or op == OP.JUMP_EQU
		or op == OP.JUMP_GRE or op == OP.JUMP_GEQ or op == OP.JUMP_NEQ then
		local take = true
		if op ~= OP.JUMP then take = compareCondition(op, ctx.compareRegister) end
		if take then
			local target = instr.offset + s32(a[2])
			local newPc = subMap[target]
			if not newPc then return "next", "bad jump target " .. tostring(target) end
			ctx.time = s32(a[1])
			return "jumped", newPc
		end
		return "next"
	elseif op == OP.LOOP then
		local varWord = a[3]
		local count = s32(getInt(enemy, varWord, host)) - 1
		writeBits(enemy, varWord, u32(count), host)
		if count > 0 then
			local target = instr.offset + s32(a[2])
			local newPc = subMap[target]
			if not newPc then return "next", "bad loop target " .. tostring(target) end
			ctx.time = s32(a[1])
			return "jumped", newPc
		end
		return "next"
	elseif op == OP.CALL or op == OP.CALL_LSS or op == OP.CALL_LEQ or op == OP.CALL_EQU
		or op == OP.CALL_GRE or op == OP.CALL_GEQ or op == OP.CALL_NEQ then
		local take = true
		if op ~= OP.CALL then
			local lhs, rhs = getInt(enemy, a[4], host), s32(a[5])
			local cmp = lhs == rhs and 0 or (lhs < rhs and -1 or 1)
			take = compareCondition(op, cmp)
		end
		if take then
			ctx.pc = pc + 1
			local ok, err = doCall(enemy, s32(a[1]), s32(a[2]), f32(a[3]))
			if not ok then return "next", err end
			return "restart"
		end
		return "next"
	elseif op == OP.RET then
		local depth = enemy.stackDepth - 1
		if depth < 0 then return "next", "return with empty call stack" end
		local saved = enemy.savedContextStack[depth + 1]
		if not saved then return "next", "return with missing saved context" end
		enemy.stackDepth = depth
		enemy.currentContext = saved
		return "restart"
	elseif op == OP.ENEMY_DELETE then
		return "delete"
	elseif op == OP.ENEMY_INTERRUPT then
		enemy.pendingInterrupt = s32(a[1])
		return "restart"
	end

	-- Variables and math ---------------------------------------------------
	if op == OP.SET_INT or op == OP.SET_FLOAT then
		assignFromWord(enemy, a[1], a[2], host)
	elseif op == OP.SET_VAR_SELF_X then
		writeBits(enemy, a[1], f32Bits(enemy.position.x), host)
	elseif op == OP.SET_VAR_SELF_Y then
		writeBits(enemy, a[1], f32Bits(enemy.position.y), host)
	elseif op == OP.SET_VAR_SELF_Z then
		writeBits(enemy, a[1], f32Bits(enemy.position.z), host)
	elseif op == OP.SET_INT_RAND then
		local range = getInt(enemy, a[2], host)
		writeBits(enemy, a[1], u32(randomInt(host, range)), host)
	elseif op == OP.SET_INT_RAND_MIN then
		local range = getInt(enemy, a[2], host)
		local value = randomInt(host, range) + getInt(enemy, a[3], host)
		writeBits(enemy, a[1], u32(value), host)
	elseif op == OP.SET_FLOAT_RAND then
		local value = randomFloat(host, getFloat(enemy, a[2], host))
		writeBits(enemy, a[1], f32Bits(value), host)
	elseif op == OP.SET_FLOAT_RAND_MIN then
		local value = randomFloat(host, getFloat(enemy, a[2], host)) + getFloat(enemy, a[3], host)
		writeBits(enemy, a[1], f32Bits(value), host)
	elseif op == OP.MATH_REDUCE_ANGLE then
		local angle = addNormalizeAngle(readStorageFloat(enemy, a[1], host), 0.0)
		writeBits(enemy, a[1], f32Bits(angle), host)
	elseif op == OP.MATH_LINE_ANGLE then
		if variableInfo(enemy, a[1]) == "float" then
			-- Source MathAtan2: atan2(arg4 - arg2, arg3 - arg1) where operand
			-- words are arg1=a[2], arg2=a[3], arg3=a[4], arg4=a[5].
			local arg1, arg2 = getFloat(enemy, a[2], host), getFloat(enemy, a[3], host)
			local arg3, arg4 = getFloat(enemy, a[4], host), getFloat(enemy, a[5], host)
			writeBits(enemy, a[1], f32Bits(atan2(arg4 - arg2, arg3 - arg1)), host)
		end
	elseif op == OP.MATH_INC then
		local bits = varBits(enemy, a[1], host)
		writeBits(enemy, a[1], u32(s32(bits) + 1), host)
	elseif op == OP.MATH_DEC then
		local bits = varBits(enemy, a[1], host)
		writeBits(enemy, a[1], u32(s32(bits) - 1), host)
	elseif op >= OP.MATH_INT_ADD and op <= OP.MATH_FLOAT_MOD then
		local kind = variableInfo(enemy, a[1])
		if kind then
			local oper = op
			local isAdd = oper == OP.MATH_INT_ADD or oper == OP.MATH_FLOAT_ADD
			local isSub = oper == OP.MATH_INT_SUB or oper == OP.MATH_FLOAT_SUB
			local isMul = oper == OP.MATH_INT_MUL or oper == OP.MATH_FLOAT_MUL
			local isDiv = oper == OP.MATH_INT_DIV or oper == OP.MATH_FLOAT_DIV
			if kind == "float" then
				local l, r = getFloat(enemy, a[2], host), getFloat(enemy, a[3], host)
				local res
				if isAdd then res = l + r
				elseif isSub then res = l - r
				elseif isMul then res = l * r
				elseif isDiv then res = l / r
				else res = math.fmod(l, r) end
				writeBits(enemy, a[1], f32Bits(res), host)
			else
				local l, r = getInt(enemy, a[2], host), getInt(enemy, a[3], host)
				local res
				if isAdd then res = l + r
				elseif isSub then res = l - r
				elseif isMul then res = l * r
				elseif isDiv then res = idiv(l, r)
				else res = imod(l, r) end
				writeBits(enemy, a[1], u32(res), host)
			end
		end
	elseif op == OP.CMP_INT then
		local l, r = getInt(enemy, a[1], host), getInt(enemy, a[2], host)
		ctx.compareRegister = l == r and 0 or (l < r and -1 or 1)
	elseif op == OP.CMP_FLOAT then
		local l, r = getFloat(enemy, a[1], host), getFloat(enemy, a[2], host)
		ctx.compareRegister = l == r and 0 or (l < r and -1 or 1)

	-- Movement -------------------------------------------------------------
	elseif op == OP.MOVE_POSITION then
		enemy.position.x, enemy.position.y, enemy.position.z = getFloat(enemy, a[1], host), getFloat(enemy, a[2], host), getFloat(enemy, a[3], host)
		clampPos(enemy)
	elseif op == OP.MOVE_AXIS_SPEED then
		enemy.axisSpeed.x, enemy.axisSpeed.y, enemy.axisSpeed.z = getFloat(enemy, a[1], host), getFloat(enemy, a[2], host), getFloat(enemy, a[3], host)
		enemy.flags.movementMode = 0
	elseif op == OP.MOVE_VELOCITY then
		enemy.angle = getFloat(enemy, a[1], host)
		enemy.speed = getFloat(enemy, a[2], host)
		enemy.flags.movementMode = 1
	elseif op == OP.MOVE_ANGULAR_VELOCITY then
		enemy.angularVelocity = getFloat(enemy, a[1], host)
		enemy.flags.movementMode = 1
	elseif op == OP.MOVE_SPEED then
		enemy.speed = getFloat(enemy, a[1], host)
		enemy.flags.movementMode = 1
	elseif op == OP.MOVE_ACCELERATION then
		enemy.acceleration = getFloat(enemy, a[1], host)
		enemy.flags.movementMode = 1
	elseif op == OP.MOVE_RAND or op == OP.MOVE_RAND_IN_BOUNDS then
		local lo, hi = getFloat(enemy, a[1], host), getFloat(enemy, a[2], host)
		enemy.angle = randomFloat(host, hi - lo) + lo
		if op == OP.MOVE_RAND_IN_BOUNDS then
			local lim, p = enemy.moveLimit, enemy.position
			if p.x < lim.left + 96 then
				if enemy.angle > HALF_PI then enemy.angle = PI - enemy.angle
				elseif enemy.angle < -HALF_PI then enemy.angle = -PI - enemy.angle end
			end
			if p.x > lim.right - 96 then
				if enemy.angle < HALF_PI and enemy.angle >= 0 then enemy.angle = PI - enemy.angle
				elseif enemy.angle > -HALF_PI and enemy.angle <= 0 then enemy.angle = -PI - enemy.angle end
			end
			if p.y < lim.top + 48 and enemy.angle < 0 then enemy.angle = -enemy.angle end
			if p.y > lim.bottom - 48 and enemy.angle > 0 then enemy.angle = -enemy.angle end
		end
	elseif op == OP.MOVE_TOWARDS_PLAYER then
		enemy.angle = playerAngle(enemy, host) + f32(a[1])
		enemy.speed = getFloat(enemy, a[2], host)
		enemy.flags.movementMode = 1
	elseif op == OP.MOVE_BOUNDS_SET then
		enemy.moveLimit.left, enemy.moveLimit.top = f32(a[1]), f32(a[2])
		enemy.moveLimit.right, enemy.moveLimit.bottom = f32(a[3]), f32(a[4])
		enemy.flags.hasMovementBounds = true
	elseif op == OP.MOVE_BOUNDS_DISABLE then
		enemy.flags.hasMovementBounds = false
	elseif op >= OP.MOVE_VELOCITY_INTERP_DECELERATE and op <= OP.MOVE_VELOCITY_INTERP_ACCELERATE_FAST then
		moveDirTime(enemy, instr, host)
		enemy.flags.moveInterpMode = op - OP.MOVE_VELOCITY_INTERP_DECELERATE + 1
	elseif op >= OP.MOVE_POSITION_INTERP_LINEAR and op <= OP.MOVE_POSITION_INTERP_ACCELERATE_FAST then
		movePosTime(enemy, instr, host)
		enemy.flags.moveInterpMode = op - OP.MOVE_POSITION_INTERP_LINEAR
	elseif op >= OP.MOVE_AS_INTERP_DECELERATE and op <= OP.MOVE_AS_INTERP_ACCELERATE_FAST then
		moveAsTime(enemy, instr, host)
		enemy.flags.moveInterpMode = op - OP.MOVE_AS_INTERP_DECELERATE + 1

	-- Bullets --------------------------------------------------------------
	elseif op >= OP.BULLET_FAN_AIMED and op <= OP.BULLET_RANDOM then
		local bp = enemy.bulletProps
		bp.sprite = s32(a[1]) % 65536
		if bp.sprite >= 32768 then bp.sprite = bp.sprite - 65536 end
		bp.aimMode = op - OP.BULLET_FAN_AIMED
		bp.count1 = getInt(enemy, a[2], host) + randLerpInt(host, enemy.bulletRankAmount1Low, enemy.bulletRankAmount1High)
		if bp.count1 <= 0 then bp.count1 = 1 end
		bp.count2 = getInt(enemy, a[3], host) + randLerpInt(host, enemy.bulletRankAmount2Low, enemy.bulletRankAmount2High)
		if bp.count2 <= 0 then bp.count2 = 1 end
		bp.position.x = enemy.position.x + enemy.shootOffset.x
		bp.position.y = enemy.position.y + enemy.shootOffset.y
		bp.position.z = enemy.position.z + enemy.shootOffset.z
		bp.angle1 = addNormalizeAngle(getFloat(enemy, a[6], host), 0.0)
		bp.speed1 = getFloat(enemy, a[4], host)
		if bp.speed1 ~= 0 then
			bp.speed1 = bp.speed1 + randLerpFloat(host, enemy.bulletRankSpeedLow, enemy.bulletRankSpeedHigh)
			if bp.speed1 < 0.3 then bp.speed1 = 0.3 end
		end
		bp.angle2 = getFloat(enemy, a[7], host)
		bp.speed2 = getFloat(enemy, a[5], host) + randLerpFloat(host, enemy.bulletRankSpeedLow, enemy.bulletRankSpeedHigh) / 2.0
		if bp.speed2 < 0.3 then bp.speed2 = 0.3 end
		bp.unk_4a = 0
		bp.flags = s32(a[8])
		local colorWord = u32((floor((a[1] or 0) / 65536) % 65536))
		if colorWord >= 32768 then colorWord = colorWord - 65536; colorWord = u32(colorWord) end
		bp.color = getInt(enemy, colorWord, host)
		if not enemy.flags.shootingDisabled then spawnBullets(enemy, host) end
	elseif op == OP.BULLET_EFFECTS then
		local bp = enemy.bulletProps
		for i = 1, 4 do bp.exInts[i] = getInt(enemy, a[i], host) end
		for i = 1, 4 do bp.exFloats[i] = getFloat(enemy, a[4 + i], host) end
	elseif op == OP.SHOOT_INTERVAL then
		local n = s32(a[1])
		enemy.shootInterval = n + randLerpInt(host, idiv(n, 5), idiv(-n, 5))
		enemy.shootIntervalTimer = 0
	elseif op == OP.SHOOT_INTERVAL_DELAYED then
		local n = s32(a[1])
		enemy.shootInterval = n + randLerpInt(host, idiv(n, 5), idiv(-n, 5))
		if enemy.shootInterval ~= 0 then enemy.shootIntervalTimer = randomInt(host, enemy.shootInterval) end
	elseif op == OP.SHOOT_DISABLE then
		enemy.flags.shootingDisabled = true
	elseif op == OP.SHOOT_ENABLE then
		enemy.flags.shootingDisabled = false
	elseif op == OP.SHOOT_NOW then
		local bp = enemy.bulletProps
		bp.position.x = enemy.position.x + enemy.shootOffset.x
		bp.position.y = enemy.position.y + enemy.shootOffset.y
		bp.position.z = enemy.position.z + enemy.shootOffset.z
		spawnBullets(enemy, host)
	elseif op == OP.SHOOT_OFFSET then
		enemy.shootOffset.x, enemy.shootOffset.y, enemy.shootOffset.z = getFloat(enemy, a[1], host), getFloat(enemy, a[2], host), getFloat(enemy, a[3], host)
	elseif op == OP.BULLET_CANCEL then
		hook(host, "cancelBullets", enemy)
	elseif op == OP.BULLET_SOUND then
		local sfx = s32(a[1])
		local valid = hook(host, "isValidSfx", sfx)
		if valid == nil then valid = sfx > 0 end
		if valid then
			enemy.bulletProps.shootSfx = sfx
			local fl = enemy.bulletProps.flags or 0
			if fl % 1024 < 512 then fl = fl + 512 end -- EX_SPAWN_SOUND (0x200), idempotent OR
			enemy.bulletProps.flags = fl
		else
			local fl = enemy.bulletProps.flags or 0
			if fl % 1024 >= 512 then fl = fl - 512 end
			enemy.bulletProps.flags = fl
		end

	-- Lasers ---------------------------------------------------------------
	elseif op == OP.LASER_CREATE or op == OP.LASER_CREATE_AIMED then
		local lp = enemy.laserProps
		lp.position.x = enemy.position.x + enemy.shootOffset.x
		lp.position.y = enemy.position.y + enemy.shootOffset.y
		lp.position.z = enemy.position.z + enemy.shootOffset.z
		lp.sprite = s32(a[1]) % 65536
		if lp.sprite >= 32768 then lp.sprite = lp.sprite - 65536 end
		lp.color = floor((a[1] or 0) / 65536) % 65536
		if lp.color >= 32768 then lp.color = lp.color - 65536 end
		lp.angle1 = getFloat(enemy, a[2], host)
		lp.speed1 = getFloat(enemy, a[3], host)
		lp.startOffset, lp.endOffset = getFloat(enemy, a[4], host), getFloat(enemy, a[5], host)
		lp.maxLength, lp.maxWidth = getFloat(enemy, a[6], host), f32(a[7])
		lp.startTime, lp.duration, lp.despawnDuration = s32(a[8]), s32(a[9]), s32(a[10])
		lp.hitboxStartTime, lp.hitboxEndDelay = s32(a[11]), s32(a[12])
		lp.flags = s32(a[13])
		lp.aimMode = (op == OP.LASER_CREATE_AIMED) and 1 or 0
		enemy.lasers[enemy.laserStore] = hook(host, "spawnLaser", enemy, lp)
	elseif op == OP.LASER_INDEX then
		enemy.laserStore = getInt(enemy, a[1], host)
	elseif op == OP.LASER_ROTATE then
		local laser = enemy.lasers[s32(a[1])]
		if laser then laser.angle = (laser.angle or 0) + getFloat(enemy, a[2], host) end
	elseif op == OP.LASER_ROTATE_FROM_PLAYER then
		local laser = enemy.lasers[s32(a[1])]
		if laser then laser.angle = playerPointForLaser(laser, host, enemy) + getFloat(enemy, a[2], host) end
	elseif op == OP.LASER_OFFSET then
		local laser = enemy.lasers[s32(a[1])]
		if laser then
			laser.pos = laser.pos or { x = 0, y = 0, z = 0 }
			laser.pos.x = enemy.position.x + f32(a[2])
			laser.pos.y = enemy.position.y + f32(a[3])
			laser.pos.z = enemy.position.z + f32(a[4])
		end
	elseif op == OP.LASER_TEST then
		local laser = enemy.lasers[s32(a[1])]
		ctx.compareRegister = (laser and laser.inUse) and 0 or 1
	elseif op == OP.LASER_CANCEL then
		local laser = enemy.lasers[s32(a[1])]
		if laser and laser.inUse then
			if not hook(host, "cancelLaser", laser) then laser.state = 2; laser.timer = 0 end
		end
	elseif op == OP.LASER_CLEAR_ALL then
		enemy.lasers = {}

	-- Spell cards ----------------------------------------------------------
	elseif op == OP.SPELLCARD_START then
		local sprite = (a[1] or 0) % 65536
		local id = floor((a[1] or 0) / 65536) % 65536
		local name = inlineString(a, 2, 34)
		enemy.bulletProps.position.x = enemy.position.x + enemy.shootOffset.x
		hook(host, "showSpellcard", enemy, sprite, id, name)
		hook(host, "cancelBullets", enemy)
		hook(host, "cancelAllBullets", enemy)
		hook(host, "resetRank", enemy)
	elseif op == OP.SPELLCARD_END then
		hook(host, "endSpellcard", enemy)

	-- Enemies and presentation --------------------------------------------
	elseif op == OP.ENEMY_CREATE then
		local subId = s32(a[1])
		local pos = { x = getFloat(enemy, a[2], host), y = getFloat(enemy, a[3], host), z = getFloat(enemy, a[4], host) }
		local life = s32(a[5]) % 65536
		if life >= 32768 then life = life - 65536 end
		local itemDrop = floor((a[5] or 0) / 65536) % 65536
		if itemDrop >= 32768 then itemDrop = itemDrop - 65536 end
		hook(host, "spawnEnemy", enemy, subId, pos, life, itemDrop, s32(a[6]))
	elseif op == OP.ENEMY_KILL_ALL then
		hook(host, "killAllEnemies", enemy)
	elseif op == OP.ANM_SET_MAIN then
		hook(host, "setAnm", enemy, nil, s32(a[1]))
	elseif op == OP.ANM_SET_SLOT then
		hook(host, "setAnm", enemy, s32(a[1]), s32(a[2]))
	elseif op == OP.ANM_SET_POSES then
		-- EclRawInstrAnmSetPosesArgs is five little-endian i16 values packed
		-- into three 32-bit words: default/farLeft, farRight/left, right.
		local w0, w1, w2 = u32(a[1] or 0), u32(a[2] or 0), u32(a[3] or 0)
		enemy.anmPoseDefault = s16(w0 % 65536)
		enemy.anmPoseNeutralFromLeft = s16(floor(w0 / 65536) % 65536)
		enemy.anmPoseNeutralFromRight = s16(w1 % 65536)
		enemy.anmPoseLeft = s16(floor(w1 / 65536) % 65536)
		enemy.anmPoseRight = s16(w2 % 65536)
		enemy.anmPoseCurrent = 0
		enemy.anmPoseSerial = (enemy.anmPoseSerial or 0) + 1
	elseif op == OP.ANM_DEATH_EFFECTS then
		local w = a[1] or 0
		enemy.deathParticle = s32(w % 256)
		enemy.deathSparkParticle = s32(floor(w / 256) % 256)
		enemy.unkParticle = s32(floor(w / 65536) % 256)
	elseif op == OP.ANM_FLAG_ROTATION then
		enemy.flags.rotateAnm = (s32(a[1]) ~= 0)
	elseif op == OP.ANM_INTERRUPT_MAIN then
		hook(host, "anmInterrupt", enemy, nil, s32(a[1]))
	elseif op == OP.ANM_INTERRUPT_SLOT then
		hook(host, "anmInterrupt", enemy, s32(a[1]), s32(a[2]))
	elseif op == OP.BOSS_SET then
		local id = s32(a[1])
		local old = enemy.bossId
		if id >= 0 then
			enemy.flags.isBoss = true
			enemy.bossId = id
			hook(host, "setBoss", enemy, id, old)
		else
			enemy.flags.isBoss = false
			hook(host, "setBoss", enemy, nil, old or enemy.bossId)
			enemy.bossId = nil
		end
	elseif op == OP.ORBIT_EFFECT then
		enemy.orbitEffectCount = enemy.orbitEffectCount + 1
		hook(host, "spawnOrbitEffect", enemy, s32(a[1]), { x = f32(a[2]), y = f32(a[3]), z = f32(a[4]) }, f32(a[5]))
	elseif op == OP.ENEMY_SET_HITBOX then
		enemy.hitboxSize.x, enemy.hitboxSize.y, enemy.hitboxSize.z = f32(a[1]), f32(a[2]), f32(a[3])
	elseif op == OP.ENEMY_FLAG_COLLISION then
		enemy.flags.hasContactHitbox = (s32(a[1]) ~= 0)
	elseif op == OP.ENEMY_FLAG_CAN_TAKE_DAMAGE then
		enemy.flags.isDamageable = (s32(a[1]) ~= 0)
	elseif op == OP.EFFECT_SOUND then
		hook(host, "playSound", s32(a[1]))
	elseif op == OP.ENEMY_FLAGS_DEATH then
		enemy.flags.deathMode = s32(a[1])
	elseif op == OP.DEATH_CALLBACK_SUB then
		enemy.deathCallbackSub = s32(a[1])
	elseif op == OP.ENEMY_INTERRUPT_SET then
		enemy.interrupts[s32(a[2])] = s32(a[1])
	elseif op == OP.ENEMY_LIFE_SET then
		enemy.life, enemy.maxLife = s32(a[1]), s32(a[1])
	elseif op == OP.PHASE_TIMER_SET then
		enemy.phaseTimer = s32(a[1])
	elseif op == OP.LIFE_CALLBACK_THRESHOLD then
		enemy.lifeCallbackThreshold = s32(a[1])
	elseif op == OP.LIFE_CALLBACK_SUB then
		enemy.lifeCallbackSub = s32(a[1])
	elseif op == OP.TIMER_CALLBACK_THRESHOLD then
		enemy.timerCallbackThreshold = s32(a[1])
		enemy.phaseTimer = 0
	elseif op == OP.TIMER_CALLBACK_SUB then
		enemy.timerCallbackSub = s32(a[1])
	elseif op == OP.ENEMY_FLAG_INTERACTABLE then
		enemy.flags.isInteractable = (s32(a[1]) ~= 0)
	elseif op == OP.EFFECT_PARTICLE then
		hook(host, "spawnParticles", s32(a[1]), enemy.position, s32(a[2]), a[3])
	elseif op == OP.DROP_ITEMS then
		hook(host, "dropItems", enemy, s32(a[1]))
	elseif op == OP.EX_INS_CALL then
		hook(host, "exIns", enemy, s32(a[1]), instr)
	elseif op == OP.EX_INS_REPEAT then
		local id = s32(a[1])
		ctx.funcSetFunc = id >= 0 and id or nil
	elseif op == OP.ECL_TIME_ADD then
		ctx.time = ctx.time + getInt(enemy, a[1], host)
	elseif op == OP.DROP_ITEM_ID then
		hook(host, "dropItem", enemy, s32(a[1]))
	elseif op == OP.STD_UNPAUSE then
		hook(host, "stdUnpause")
	elseif op == OP.BOSS_SET_LIFE_COUNT then
		hook(host, "bossSetLifeCount", s32(a[1]))
	elseif op == OP.ENEMY_FLAG_DISABLE_CALLSTACK then
		enemy.flags.disableCallStack = (s32(a[1]) ~= 0)
	elseif op == OP.BULLET_RANK_INFLUENCE then
		enemy.bulletRankSpeedLow, enemy.bulletRankSpeedHigh = f32(a[1]), f32(a[2])
		enemy.bulletRankAmount1Low, enemy.bulletRankAmount1High = s32(a[3]), s32(a[4])
		enemy.bulletRankAmount2Low, enemy.bulletRankAmount2High = s32(a[5]), s32(a[6])
	elseif op == OP.ENEMY_FLAG_INVISIBLE then
		enemy.flags.isInvisible = (s32(a[1]) ~= 0)
	elseif op == OP.PHASE_ADVANCE then
		enemy.timerCallbackSub = enemy.deathCallbackSub
		enemy.phaseTimer = 0
	elseif op == OP.SPELLCARD_FLAG_TIMEOUT then
		enemy.flags.isTimeoutSpell = (s32(a[1]) ~= 0)
	-- NOP and DEBUG_WATCH fall through as no-ops.
	end
	return "next"
end

------------------------------------------------------------------------ public run
-- Advances one enemy's ECL context by one tick. Returns true on success, or
-- false plus a reason ("delete", "bad jump target ...", "call stack overflow").
function Ecl.Run(enemy, engine, host)
	host = host or {}
	local totalSteps = 0
	while true do
		local ctx = enemy.currentContext
		-- Pending interrupt (set by the timeline's boss-interrupt entry or ENEMY_INTERRUPT).
		if enemy.pendingInterrupt and enemy.pendingInterrupt >= 0 then
			local pending = enemy.pendingInterrupt
			enemy.pendingInterrupt = -1
			local subId = enemy.interrupts[pending]
			if subId == nil then return false, "missing interrupt " .. tostring(pending) end
			ctx.pc = (ctx.pc or 1) + 1
			local depth = enemy.stackDepth
			if not enemy.flags.disableCallStack then
				enemy.savedContextStack[depth + 1] = copyContext(ctx)
			end
			-- HANDLE_INTERRUPT calls CallEclSub: registers are inherited, only
			-- subId/pc/time change (no var0/float0 args for interrupts).
			local nextCtx = copyContext(ctx)
			nextCtx.subId = subId
			nextCtx.pc = 1
			nextCtx.time = 0
			enemy.currentContext = nextCtx
			if depth < Ecl.MAX_STACK then enemy.stackDepth = depth + 1 end
			ctx = enemy.currentContext
		end

		local sub = engine.subs[ctx.subId + 1]
		if not sub then return false, "invalid sub " .. tostring(ctx.subId) end
		local subMap = engine.maps[ctx.subId + 1] or {}
		local pc = ctx.pc or 1
		local restart = false
		local difficulty_ = difficulty(host)

		while true do
			totalSteps = totalSteps + 1
			if totalSteps > Ecl.MAX_STEPS_PER_TICK then return false, "instruction budget exceeded" end
			local instr = sub[pc]
			if not instr then return false, "pc out of range in sub " .. tostring(ctx.subId) .. " at " .. tostring(pc) end
			if instr.frame ~= ctx.time then break end

			local action, detail = "next", nil
			local nextPc = pc + 1
			local bit = difficultyMask(difficulty_)
			local mask = instr.rank or 255
			if bit > 0 and (mask % (bit * 2)) >= bit then
				action, detail = stepInstruction(enemy, instr, pc, subMap, engine, host)
			end

			if action == "delete" then return false, "delete" end
			if action == "next" and detail then return false, detail end
			if action == "restart" then restart = true; break end
			if action == "jumped" then
				pc = detail
			else
				pc = nextPc
			end
		end

		if not restart then
			enemy.currentContext.pc = pc
			finishTick(enemy, host)
			return true
		end
		-- CALL, RET or interrupt: restart from the (possibly new) current context.
	end
end

-- Builds an enemy already positioned at the start of a subroutine (for tests
-- and for timeline-spawned enemies).
function Ecl.Spawn(engine, subId, position, life, itemDrop, score)
	local enemy = newEnemy(position, life, itemDrop, score)
	if engine.subs[subId + 1] then enemy.currentContext = newContext(subId, 0, 0.0) end
	return enemy
end

-- Small, self-contained verification used by /fpttouhou selftest and the UI
-- button. It runs real Stage 1 bytecode on the client's own Lua 5.1 runtime.
function Ecl.SelfTest(eclData)
	local function close(a, b, eps) return math.abs(a - b) <= (eps or 1e-4) end
	local function makeHost(diff)
		local h = { difficulty = diff, bullets = {}, sounds = {}, player = { x = 240, y = 400, z = 0 } }
		function h:getDifficulty() return self.difficulty end
		function h:getRank() return 0 end
		function h:getPlayerShot() return 0 end
		function h:playerPosition() return self.player.x, self.player.y, self.player.z end
		function h:gameSpeed() return 1.0 end
		function h:rankLerpInt(low) return low end
		function h:rankLerpFloat(low) return low end
		function h:randomInt() return 0 end
		function h:randomFloat() return 0 end
		function h:spawnBullets(enemy, p)
			self.bullets[#self.bullets + 1] = {
				color = p.color, count1 = p.count1, count2 = p.count2, angle1 = p.angle1,
				speed1 = p.speed1, speed2 = p.speed2, flags = p.flags, exFloats = { p.exFloats[1], p.exFloats[2], p.exFloats[3], p.exFloats[4] },
			}
		end
		function h:playSound(id) self.sounds[#self.sounds + 1] = id end
		return h
	end

	-- 1. Real Sub0 on Lunatic: run through the first interval shot.
	local ok, err = pcall(function()
		local engine = Ecl.NewEngine(eclData)
		local host = makeHost(3)
		local enemy = Ecl.Spawn(engine, 0, { x = 100, y = 50, z = 0 }, 8, -1, 300)
		for tick = 0, 143 do
			local ran, why = Ecl.Run(enemy, engine, host)
			if not ran then error("Sub0 tick " .. tick .. ": " .. tostring(why)) end
		end
		if not close(enemy.angularVelocity, 0.019634955, 1e-6) then error("Sub0 angular velocity at frame 120 wrong") end
		if #host.bullets ~= 1 then error("Sub0 expected one shot by tick 143, got " .. #host.bullets) end
		local b = host.bullets[1]
		if b.color ~= 6 or b.count1 ~= 1 or b.count2 ~= 1 or not close(b.speed1, 3.0, 1e-5) or not close(b.speed2, 0.3, 1e-5) or b.flags ~= 4 then
			error("Sub0 bullet properties mismatch")
		end
		return b
	end)
	if not ok then return false, "Sub0 failed: " .. tostring(err) end

	-- 2. Real Sub4 via CALL/RET on Normal with I0=6 (color), F0=0.5 (angle).
	ok, err = pcall(function()
		local subs = {
			{
				{ frame = 0, op = OP.CALL, offset = 0, args = { 5, 6, 0x3f000000 } },
				{ frame = 0, op = OP.ENEMY_DELETE, offset = 12, args = {} },
			},
		}
		for i = 1, #eclData.subs do subs[i + 1] = eclData.subs[i] end
		local engine = Ecl.NewEngine({ subs = subs })
		local host = makeHost(1)
		local caller = Ecl.Spawn(engine, 0, { x = 80, y = 60, z = 0 }, 10, 0, 100)
		local ran, why = Ecl.Run(caller, engine, host)
		if ran ~= false or why ~= "delete" then error("Sub4 wrapper did not finish cleanly (" .. tostring(ran) .. "," .. tostring(why) .. ")") end
		if caller.stackDepth ~= 0 then error("Sub4 call stack not balanced") end
		if #host.bullets ~= 1 then error("Sub4 expected one bullet pattern, got " .. #host.bullets) end
		local b = host.bullets[1]
		if b.color ~= 6 or b.count1 ~= 14 or b.count2 ~= 1 or b.flags ~= 21 then error("Sub4 bullet properties mismatch") end
		if not close(b.angle1, 0.5, 1e-5) or not close(b.exFloats[1], 0.02, 1e-5) then error("Sub4 variable operands mismatch") end
		if #host.sounds ~= 1 or host.sounds[1] ~= 9 then error("Sub4 sound hook mismatch") end
	end)
	if not ok then return false, "Sub4 failed: " .. tostring(err) end

	return true, "Sub0 Lunatic fired at tick 143 (color 6, 1 bullet); Sub4 CALL/RET produced color 6, count 14, angle 0.50, sound 9"
end

return Ecl
