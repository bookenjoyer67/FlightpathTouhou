-- Flightpath Touhou: emit a JSONL trace compatible with the headless th06
-- reference oracle (tools/oracle_stage1.sh). Run with luajit from the repo root:
--   luajit tools/lua_oracle_trace.lua --seed 4660 --max-ticks 600 \
--     --practice-stage 1 --difficulty 1 --actions local/generated/oracle/a_idle.txt \
--     --trace local/generated/oracle/lua_idle.jsonl [--auto-shoot] [--continue-after-hit]
--
-- The oracle seeds g_Rng at process start and consumes 2048 fixed RNG steps
-- before stage registration (then resets generationCount and consumes 2 more),
-- so the effective tick-1 state is RNG advanced 2050 steps from --seed with a
-- generation count of 2. This harness reproduces that convention so RNG state
-- can be compared tick by tick.

local function scriptDir()
	local src = debug.getinfo(1, "S").source
	if src:sub(1, 1) == "@" then src = src:sub(2) end
	return src:match("^(.*)/[^/]+$") or "."
end
local root = scriptDir() .. "/.."

local args = {}
local i = 1
while i <= #arg do
	local a = arg[i]
	if a == "--auto-shoot" or a == "--continue-after-hit" or a == "--headless" or a == "--god-mode" then
		args[a] = true
	elseif a == "--step" then
		args[a] = true
	elseif a:sub(1, 2) == "--" then
		args[a] = arg[i + 1]
		i = i + 1
	else
		error("unexpected argument: " .. tostring(a))
	end
	i = i + 1
end

local seed = tonumber(args["--seed"] or "0") or 0
local maxTicks = tonumber(args["--max-ticks"] or "0") or 0
local stageIndex = tonumber(args["--practice-stage"] or "1") or 1
local difficulty = tonumber(args["--difficulty"] or "1") or 1
local character = tonumber(args["--character"] or "0") or 0
local shotType = tonumber(args["--shot-type"] or "0") or 0
local actionsPath = args["--actions"]
local tracePath = args["--trace"]
local autoShoot = args["--auto-shoot"] and true or false
local continueAfterHit = args["--continue-after-hit"] and true or false
local godMode = args["--god-mode"] and true or false
assert(actionsPath and tracePath, "--actions and --trace are required")

dofile(root .. "/src/core.lua")
dofile(root .. "/src/ecl.lua")
dofile(root .. "/src/stage1_sim.lua")
dofile(root .. "/src/stage1_combat.lua")
dofile(root .. "/local/generated/FlightpathTouhou_Data/data.lua")

local T = FlightpathTouhou
local Sim, Combat = T.StageSim, T.Combat
local stage = (FlightpathTouhouData.stages and FlightpathTouhouData.stages[stageIndex])
	or FlightpathTouhouData["stage" .. stageIndex] or FlightpathTouhouData.stage1
assert(stage, "stage " .. stageIndex .. " is not in the local data pack")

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

local function advanceRng(s, steps)
	for _ = 1, steps do
		local a = (bxor16(s, 0x9630) - 0x6553) % 65536
		s = (math.floor(a / 16384) + a * 4) % 65536
	end
	return s
end

-- TouhouButton bit values from Controller.hpp (for the input column).
local ACTION_BITS = {
	stay = 0, up = 16, down = 32, left = 64, right = 128,
	up_left = 80, up_right = 144, down_left = 96, down_right = 160,
}
-- Lua 5.1 has no bitwise OR; helper for setting the focus/shoot bits.
local function bitOr(a, b)
	local r, bit = 0, 1
	while a > 0 or b > 0 do
		local abit, bbit = a % 2, b % 2
		if abit == 1 or bbit == 1 then r = r + bit end
		a, b = (a - abit) / 2, (b - bbit) / 2
		bit = bit * 2
	end
	return r
end

local actionCache = {}
local function decodeAction(name)
	if actionCache[name] then return actionCache[name] end
	local fast = name:match("^(.-)_fast$")
	local base = fast or name
	local bits = ACTION_BITS[base]
	if not bits then error("unknown action: " .. tostring(name)) end
	local input = { focus = not fast }
	for _, key in ipairs({ "up", "down", "left", "right" }) do
		local b = ({ up = 16, down = 32, left = 64, right = 128 })[key]
		if math.floor(bits / b) % 2 == 1 then input[key] = true end
	end
	local mask = bitOr(bits, (not fast) and 4 or 0)
	actionCache[name] = { input = input, mask = mask }
	return actionCache[name]
end

-- Parse <count> <action> / <action> lines into a flat per-tick action list.
local actions = {}
local f = assert(io.open(actionsPath, "r"))
for line in f:lines() do
	line = line:gsub("^%s+", ""):gsub("%s+$", "")
	if line ~= "" and line:sub(1, 1) ~= "#" then
		local countStr, name = line:match("^(%d+)%s+(%S+)$")
		local count = 1
		if countStr then
			count = tonumber(countStr)
		else
			name = line:match("^(%S+)$")
		end
		assert(name, "bad action line: " .. line)
		local decoded = decodeAction(name)
		for _ = 1, count do actions[#actions + 1] = decoded end
	end
end
f:close()

-- The oracle consumes 2048 fixed startup RNG steps before stage
-- registration; EnemyManager::AddedCallback then consumes 2 more for the
-- random-item counters (handled inside Sim.New).
local startSeed = advanceRng(seed % 65536, 2048)
-- GameManager::RegisterChain practice-start power quirk: practice stage 2
-- starts with 64 power, stage 3+ with 128 (stage 1 starts at 0).
local startPower = (stageIndex == 2) and 64 or ((stageIndex >= 3) and 128 or 0)
local sim = Sim.New(stage.ecl, {
	difficulty = difficulty, seed = startSeed,
	autoAdvanceDialogue = false,
	timedDialogue = true,
	dialogue = stage.dialogue,
	stageId = stageIndex,
	character = character, shotType = shotType,
	playerX = 192, playerY = 384,
	anmFiles = stage.anmFiles,
	playerPower = startPower,
})
local combat = Combat.Attach(sim, {
	lives = 3, bombs = 3, godMode = godMode,
	character = character, shotType = shotType,
})

local function esc(s)
	return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n") .. '"'
end
local function num(v)
	if v ~= v then return "null" end
	if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
	return string.format("%.9g", v)
end
local function bool(v) return v and "true" or "false" end
local function null(v) return v == nil and "null" or v end

local out = assert(io.open(tracePath, "w"))
local actionIndex = 1
local lastAction = { input = { focus = true }, mask = 4 }

for tick = 1, (maxTicks > 0 and maxTicks or 1e9) do
	local input, mask
	if tick == 1 then
		input, mask = {}, 0 -- the oracle applies the first action from tick 2
		lastAction = { input = input, mask = mask }
	else
		local a = actions[actionIndex]
		if not a then
			io.stderr:write("action stream exhausted at tick " .. tick .. "\n")
			break
		end
		actionIndex = actionIndex + 1
		lastAction = a
		input = {}
		for k, v in pairs(a.input) do input[k] = v end
		mask = a.mask
	end
	if autoShoot and tick > 1 then
		input.shoot = true
		mask = bitOr(mask, 1)
	end
	sim.input = input
	sim:Step()

	local pl = sim.player
	local terminal = "null"
	if not continueAfterHit and pl.state == Combat.PLAYER_STATE_DEAD then
		terminal = esc("physical-hit")
	end
	local itemParts, bulletParts, laserParts = {}, {}, {}
	if combat.itemSlots then
		for i = 1, #combat.itemSlots do
			local it = combat.itemSlots[i]
			if it and it.active then
				itemParts[#itemParts + 1] = string.format('{"x":%s,"y":%s,"type":%d,"state":%d}',
					num(it.x), num(it.y), it.type or 0, it.state or 0)
			end
		end
	end
	for i = 1, #combat.enemyBullets do
		local b = combat.enemyBullets[i]
		if b and b.active and b.state ~= 0 then
			bulletParts[#bulletParts + 1] = string.format('{"x":%s,"y":%s,"vx":%s,"vy":%s,"state":%d}',
				num(b.x), num(b.y), num(b.vx), num(b.vy), b.state)
		end
	end
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l and (l.active or l.inUse) then
			local lp = l.pos or {}
			laserParts[#laserParts + 1] = string.format(
				'{"x":%s,"y":%s,"angle":%s,"start":%s,"end":%s,"width":%s,"state":%d}',
				num(lp.x or l.x or 0), num(lp.y or l.y or 0), num(l.angle or 0),
				num(l.startOffset or 0), num(l.endOffset or 0),
				num(l.width or 0), l.state or 0)
		end
	end
	out:write(string.format(
		'{"tick":%d,"terminal_reason":%s,"scope":{"difficulty":%d,"character":%d,"shot_type":%d,"stage":%d},'
			.. '"initial_seed":%d,"rng_seed":%d,"rng_generation":%d,"input":%d,'
			.. '"player":{"x":%s,"y":%s,"state":%d},"lives":%d,"bombs":%d,"score":%d,"power":%d,'
			.. '"ecl_timeline":{"time":%d},"items":[%s],"bullets":[%s],"lasers":[%s]}\n',
		tick, terminal, difficulty, character, shotType, stageIndex, seed % 65536,
		sim.rngSeed % 65536, sim.rngGeneration or 0, mask,
		num(pl.x), num(pl.y), pl.state or 0,
		math.max(0, (pl.lives or 0) - 1), pl.bombs or 0, sim.score or 0, sim.power or 0,
		sim.timelineTime, table.concat(itemParts, ","), table.concat(bulletParts, ","),
		table.concat(laserParts, ",")))
	if terminal ~= "null" then break end
end
out:close()
