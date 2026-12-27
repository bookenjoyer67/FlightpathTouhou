-- Flightpath Touhou: full mid-stage checkpoint capture/restore (0.39.0).
--
-- Snapshots the complete gameplay state of StageSim + Combat into plain
-- SavedVariables data: ECL registers/call stacks, enemies, boss pointers,
-- enemy bullets, items, lasers, player/shot/bomb state, timeline/RNG/score
-- and spellcard progress. Presentation event logs and asset references are
-- intentionally not serialized; the play window builds fresh visual VMs from
-- the restored enemy/player state.
local T = FlightpathTouhou
local Checkpoint = {}
T.Checkpoint = Checkpoint

Checkpoint.STATE_VERSION = 1

local floor = math.floor
local MAX_TICK = 100000000
local MAX_ENEMIES = 512
local MAX_LASERS = 4096
local MAX_BULLETS = 640
local MAX_ITEMS = 513

local function isFiniteNumber(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFiniteNumber(v) and v == floor(v)
end

local function copyPlain(v, depth)
	local t = type(v)
	if t == "nil" or t == "boolean" or t == "number" or t == "string" then return v end
	if t ~= "table" then error("checkpoint: non-plain value " .. t) end
	if getmetatable(v) ~= nil then error("checkpoint: metatable in state") end
	depth = depth or 0
	if depth > 32 then error("checkpoint: state too deep") end
	local out = {}
	for k, val in pairs(v) do
		local kt = type(k)
		if kt ~= "string" and kt ~= "number" then error("checkpoint: bad key type " .. kt) end
		out[k] = copyPlain(val, depth + 1)
	end
	return out
end
Checkpoint.CopyPlain = copyPlain

-- Strict plain-data scan: rejects functions/userdata/metatables, cycles,
-- shared table references, non-finite numbers and excessive depth. This is
-- what protects SavedVariables from corrupt checkpoint payloads.
local function scanPlain(v, depth, seen)
	if depth > 24 then return false end
	local t = type(v)
	if t == "nil" or t == "boolean" or t == "string" then return true end
	if t == "number" then return isFiniteNumber(v) end
	if t ~= "table" then return false end
	if getmetatable(v) ~= nil then return false end
	if seen[v] then return false end
	seen[v] = true
	for k, val in pairs(v) do
		local kt = type(k)
		if kt ~= "string" and kt ~= "number" then return false end
		if kt == "number" and not isFiniteNumber(k) then return false end
		if not scanPlain(val, depth + 1, seen) then return false end
	end
	return true
end

local function checkArray(t, maxLen, label)
	if type(t) ~= "table" then return nil, label .. " must be a table" end
	local maxKey, count = 0, 0
	for k in pairs(t) do
		if not isInt(k) or k < 1 then return nil, label .. " has a non-array key" end
		if k > maxKey then maxKey = k end
		count = count + 1
	end
	if count ~= maxKey then return nil, label .. " is not contiguous" end
	if maxLen and maxKey > maxLen then return nil, label .. " is too large" end
	return maxKey
end

local function checkVec3(t, label)
	if type(t) ~= "table" then return false, label .. " must be a table" end
	if not isFiniteNumber(t.x) or not isFiniteNumber(t.y) then return false, label .. " has bad x/y" end
	if t.z ~= nil and not isFiniteNumber(t.z) then return false, label .. " has bad z" end
	return true
end

local function validateEnemy(e, idx)
	if type(e) ~= "table" then return false, "enemy " .. idx .. " is not a table" end
	local ok, err = checkVec3(e.position, "enemy " .. idx .. " position")
	if not ok then return false, err end
	local okAx, errAx = checkVec3(e.axisSpeed, "enemy " .. idx .. " axisSpeed")
	if not okAx then return false, errAx end
	if type(e.flags) ~= "table" then return false, "enemy " .. idx .. " flags" end
	if type(e.currentContext) ~= "table" then return false, "enemy " .. idx .. " context" end
	if not isInt(e.currentContext.subId) or e.currentContext.subId < 0 then
		return false, "enemy " .. idx .. " context subId"
	end
	if not isInt(e.currentContext.pc) or e.currentContext.pc < 1 then
		return false, "enemy " .. idx .. " context pc"
	end
	if not isFiniteNumber(e.currentContext.time) then
		return false, "enemy " .. idx .. " context time"
	end
	if type(e.savedContextStack) ~= "table" then
		return false, "enemy " .. idx .. " savedContextStack"
	end
	if not isFiniteNumber(e.life) or not isFiniteNumber(e.maxLife) then
		return false, "enemy " .. idx .. " life"
	end
	if e.life < 0 or e.maxLife < 0 then return false, "enemy " .. idx .. " negative life" end
	if type(e.bulletProps) ~= "table" or type(e.laserProps) ~= "table" then
		return false, "enemy " .. idx .. " props"
	end
	if e.anmMain ~= nil and not isFiniteNumber(e.anmMain) then
		return false, "enemy " .. idx .. " anmMain"
	end
	if e.slot ~= nil and (not isInt(e.slot) or e.slot < 0) then
		return false, "enemy " .. idx .. " slot"
	end
	return true
end

function Checkpoint.Validate(raw, meta, stageExists)
	if type(raw) ~= "table" then return nil, "checkpoint is not a table" end
	if not scanPlain(raw, 0, {}) then return nil, "checkpoint is not plain data" end
	if raw.version ~= Checkpoint.STATE_VERSION then return nil, "invalid checkpoint version" end
	if not isInt(raw.tick) or raw.tick < 0 or raw.tick > MAX_TICK then
		return nil, "invalid checkpoint tick"
	end
	if not isInt(raw.timelineTime) or raw.timelineTime < 0 or raw.timelineTime > MAX_TICK then
		return nil, "invalid checkpoint timelineTime"
	end
	local sim = raw.sim
	local combat = raw.combat
	if type(sim) ~= "table" or type(combat) ~= "table" then
		return nil, "checkpoint missing sim/combat state"
	end
	if not isInt(sim.stageId) or sim.stageId < 1 then return nil, "invalid checkpoint stage" end
	if stageExists and not stageExists(sim.stageId) then return nil, "checkpoint stage not in pack" end
	if sim.continues ~= nil and (not isInt(sim.continues) or sim.continues < 0 or sim.continues > 99) then
		return nil, "invalid checkpoint continues"
	end
	if meta then
		if sim.stageId ~= meta.stage then return nil, "checkpoint stage mismatch" end
		if sim.character ~= meta.character or sim.shotType ~= meta.shot then
			return nil, "checkpoint selection mismatch"
		end
		local wantDiff = (meta.stage >= 7) and 4 or meta.difficulty
		if sim.difficulty ~= wantDiff then return nil, "checkpoint difficulty mismatch" end
		if meta.tick ~= nil and sim.tick ~= meta.tick then return nil, "checkpoint tick mismatch" end
		if meta.continues ~= nil and sim.continues ~= nil and sim.continues ~= meta.continues then
			return nil, "checkpoint continues mismatch"
		end
	end
	if not isInt(sim.difficulty) or sim.difficulty < 0 or sim.difficulty > 4 then
		return nil, "invalid checkpoint difficulty"
	end
	if (sim.character ~= 0 and sim.character ~= 1) or (sim.shotType ~= 0 and sim.shotType ~= 1) then
		return nil, "invalid checkpoint character/shot"
	end
	if not isInt(sim.playerShot) or sim.playerShot < 0 or sim.playerShot > 3 then
		return nil, "invalid checkpoint playerShot"
	end
	if not isInt(sim.rngSeed) or sim.rngSeed < 0 or sim.rngSeed > 65535 then
		return nil, "invalid checkpoint RNG seed"
	end
	if not isInt(sim.rngGeneration) or sim.rngGeneration < 0 then
		return nil, "invalid checkpoint RNG generation"
	end
	if sim.tick ~= raw.tick or sim.timelineTime ~= raw.timelineTime then
		return nil, "checkpoint tick/time mismatch"
	end
	if not isFiniteNumber(sim.score) or sim.score < 0 or sim.score > 1e12 then
		return nil, "invalid checkpoint score"
	end
	if sim.guiScore ~= nil and (not isFiniteNumber(sim.guiScore) or sim.guiScore < 0 or sim.guiScore > 1e12) then
		return nil, "invalid checkpoint guiScore"
	end
	if not isFiniteNumber(sim.power) or sim.power < 0 or sim.power > 128 then
		return nil, "invalid checkpoint power"
	end
	if not isFiniteNumber(sim.playerPower) or sim.playerPower < 0 or sim.playerPower > 128 then
		return nil, "invalid checkpoint playerPower"
	end
	local pl = sim.player
	if type(pl) ~= "table" then return nil, "checkpoint missing player" end
	if not isFiniteNumber(pl.x) or not isFiniteNumber(pl.y) or not isFiniteNumber(pl.z) then
		return nil, "invalid checkpoint player position"
	end
	if not isInt(pl.lives) or pl.lives < 0 or pl.lives > 9 then return nil, "invalid checkpoint lives" end
	if not isInt(pl.bombs) or pl.bombs < 0 or pl.bombs > 16 then return nil, "invalid checkpoint bombs" end
	if type(pl.gameOver) ~= "boolean" then return nil, "invalid checkpoint gameOver" end
	if not isInt(sim.timelineIndex) or sim.timelineIndex < 1 or sim.timelineIndex > 1000000 then
		return nil, "invalid checkpoint timelineIndex"
	end
	if type(sim.exInsStarAngles) ~= "table" then return nil, "invalid checkpoint EX star state" end
	if type(sim.spellcardInfo) ~= "table" then return nil, "invalid checkpoint spellcard info" end
	if sim.msgActive ~= nil and type(sim.msgActive) ~= "boolean" then
		return nil, "invalid checkpoint msgActive"
	end

	-- Enemies + pointer tables.
	local enemyCount, err = checkArray(raw.enemies, MAX_ENEMIES, "enemies")
	if not enemyCount then return nil, err end
	for i = 1, enemyCount do
		local ok, msg = validateEnemy(raw.enemies[i], i)
		if not ok then return nil, msg end
	end
	local orderCount, oerr = checkArray(raw.enemyOrder, MAX_ENEMIES, "enemyOrder")
	if not orderCount then return nil, oerr end
	for i = 1, orderCount do
		local idx = raw.enemyOrder[i]
		if not isInt(idx) or idx < 1 or idx > enemyCount then return nil, "invalid enemyOrder reference" end
	end
	local bossCount, berr = checkArray(raw.bossRefs, 64, "bossRefs")
	if not bossCount then return nil, berr end
	for i = 1, bossCount do
		local ref = raw.bossRefs[i]
		if type(ref) ~= "table" then return nil, "invalid bossRef" end
		if type(ref.id) ~= "number" and type(ref.id) ~= "string" then return nil, "invalid bossRef id" end
		if not isInt(ref.enemy) or ref.enemy < 1 or ref.enemy > enemyCount then
			return nil, "invalid bossRef enemy"
		end
	end

	-- Canonical laser objects shared by enemy.lasers / combat.lasers / sim.lasers.
	local laserCount, lerr = checkArray(raw.lasers, MAX_LASERS, "lasers")
	if not laserCount then return nil, lerr end
	for i = 1, laserCount do
		local l = raw.lasers[i]
		if type(l) ~= "table" then return nil, "laser " .. i .. " is not a table" end
		if l.owner ~= nil and (not isInt(l.owner) or l.owner < 0 or l.owner > enemyCount) then
			return nil, "laser " .. i .. " owner"
		end
		if not isFiniteNumber(l.angle) or not isFiniteNumber(l.speed) then
			return nil, "laser " .. i .. " angle/speed"
		end
		if l.pos ~= nil then
			local ok, msg = checkVec3(l.pos, "laser " .. i .. " pos")
			if not ok then return nil, msg end
		end
	end
	local refsCount, rerr = checkArray(raw.enemyLaserRefs, MAX_ENEMIES, "enemyLaserRefs")
	if not refsCount then return nil, rerr end
	if refsCount ~= enemyCount then return nil, "enemyLaserRefs length mismatch" end
	for i = 1, refsCount do
		local refs = raw.enemyLaserRefs[i]
		if type(refs) ~= "table" then return nil, "enemyLaserRefs entry" end
		for k, ref in pairs(refs) do
			if k ~= "n" then
				if type(ref) ~= "table" or (type(ref.k) ~= "number" and type(ref.k) ~= "string") then
					return nil, "enemyLaserRefs ref"
				end
				if not isInt(ref.l) or ref.l < 1 or ref.l > laserCount then
					return nil, "enemyLaserRefs laser index"
				end
			end
		end
	end
	local simLaserCount, slerr = checkArray(raw.simLaserOrder, MAX_LASERS, "simLaserOrder")
	if not simLaserCount then return nil, slerr end
	for i = 1, simLaserCount do
		local idx = raw.simLaserOrder[i]
		if not isInt(idx) or idx < 1 or idx > laserCount then return nil, "simLaserOrder reference" end
	end
	local slotCount, scerr = checkArray(raw.combatLaserSlots, 64, "combatLaserSlots")
	if not slotCount then return nil, scerr end
	local seenSlot = {}
	for i = 1, slotCount do
		local ref = raw.combatLaserSlots[i]
		if type(ref) ~= "table" or not isInt(ref.slot) or ref.slot < 1 or ref.slot > 64 then
			return nil, "combatLaserSlots slot"
		end
		if not isInt(ref.laser) or ref.laser < 1 or ref.laser > laserCount then
			return nil, "combatLaserSlots laser"
		end
		if seenSlot[ref.slot] then return nil, "duplicate combatLaserSlots slot" end
		seenSlot[ref.slot] = true
	end

	-- Enemy bullets.
	local bulletCount, buerr = checkArray(raw.enemyBullets, MAX_BULLETS, "enemyBullets")
	if not bulletCount then return nil, buerr end
	for i = 1, bulletCount do
		local b = raw.enemyBullets[i]
		if b ~= false then
			if type(b) ~= "table" then return nil, "bullet " .. i .. " invalid" end
			if type(b.active) ~= "boolean" then return nil, "bullet " .. i .. " active" end
			if b.active then
				if not isFiniteNumber(b.x) or not isFiniteNumber(b.y) then return nil, "bullet " .. i .. " position" end
				if not isFiniteNumber(b.vx) or not isFiniteNumber(b.vy) then return nil, "bullet " .. i .. " velocity" end
				if not isFiniteNumber(b.angle) or not isFiniteNumber(b.speed) then return nil, "bullet " .. i .. " angle/speed" end
				if not isInt(b.state) or b.state < 1 or b.state > 5 then return nil, "bullet " .. i .. " state" end
				if not isInt(b.spriteType) or b.spriteType < 0 or b.spriteType > 9 then
					return nil, "bullet " .. i .. " spriteType"
				end
			end
		end
	end

	-- Item slots.
	local itemCount, ierr = checkArray(raw.itemSlots, MAX_ITEMS, "itemSlots")
	if not itemCount then return nil, ierr end
	for i = 1, itemCount do
		local it = raw.itemSlots[i]
		if it ~= false then
			if type(it) ~= "table" or type(it.active) ~= "boolean" then
				return nil, "item " .. i .. " invalid"
			end
			if it.active then
				if not isFiniteNumber(it.x) or not isFiniteNumber(it.y) then return nil, "item " .. i .. " position" end
				if not isInt(it.type) or not isInt(it.state) then return nil, "item " .. i .. " type/state" end
				if not isFiniteNumber(it.timer) then return nil, "item " .. i .. " timer" end
			end
		end
	end

	-- Combat scalar/state sanity.
	if combat.sim ~= nil then return nil, "checkpoint combat must not embed sim" end
	if not isInt(combat.nextBulletIndex) or combat.nextBulletIndex < 0 or combat.nextBulletIndex > MAX_BULLETS then
		return nil, "invalid nextBulletIndex"
	end
	if not isInt(combat.activeEnemyBullets) or combat.activeEnemyBullets < 0 or combat.activeEnemyBullets > MAX_BULLETS then
		return nil, "invalid activeEnemyBullets"
	end
	if not isInt(combat.nextItemIndex) or combat.nextItemIndex < 0 or combat.nextItemIndex > 512 then
		return nil, "invalid nextItemIndex"
	end
	if type(combat.bomb) ~= "table" or type(combat.bomb.active) ~= "boolean" then
		return nil, "invalid bomb state"
	end
	if type(combat.playerBullets) ~= "table" then return nil, "invalid playerBullets" end
	local pbCount, pberr = checkArray(combat.playerBullets, 128, "playerBullets")
	if not pbCount then return nil, pberr end
	if type(combat.laserTimers) ~= "table" then return nil, "invalid laserTimers" end
	if combat.godMode ~= nil and type(combat.godMode) ~= "boolean" then
		return nil, "invalid godMode"
	end
	if combat.character ~= 0 and combat.character ~= 1 then return nil, "invalid combat character" end
	if combat.shotType ~= 0 and combat.shotType ~= 1 then return nil, "invalid combat shot" end
	if combat.shotKey ~= combat.character * 2 + combat.shotType then return nil, "invalid combat shotKey" end
	if not isFiniteNumber(combat.subRank) or not isFiniteNumber(combat.grazes) then
		return nil, "invalid combat rank/grazes"
	end
	if sim.spellcards ~= nil then
		local scCount, scerr = checkArray(sim.spellcards, 256, "spellcards")
		if not scCount then return nil, scerr end
	end
	return T.CopyPlain(raw)
end

-- Capture -------------------------------------------------------------------

local SIM_SKIP = {
	engine = true, anmFiles = true, timeline = true, dialogue = true, combat = true,
	enemies = true, bosses = true, lasers = true,
	events = true, bossSetEvents = true, droppedItems = true, anms = true,
	anmInterrupts = true, particles = true, orbitEffects = true, orbitResets = true,
	sfx = true, sounds = true, bulletPatterns = true, spellcards = true, exInsCalls = true,
	_checkpointResumed = true,
}

local COMBAT_SKIP = {
	sim = true, options = true, events = true, items = true, itemSlots = true,
	enemyBullets = true, lasers = true, collisionCues = true,
}

local function copyFields(src, skip)
	local out = {}
	for k, v in pairs(src) do
		if not skip[k] then
			local tv = type(v)
			if tv ~= "function" then out[k] = copyPlain(v, 1) end
		end
	end
	return out
end

function Checkpoint.Capture(sim)
	if type(sim) ~= "table" then return nil end
	local combat = sim.combat
	if type(combat) ~= "table" then return nil end

	local simOut = copyFields(sim, SIM_SKIP)
	-- Keep spellcard banner metadata visible to the restored renderer
	-- without entity references.
	local scOut = {}
	local scList = sim.spellcards or {}
	for i = 1, #scList do
		local entry = scList[i]
		local c = {}
		for k, v in pairs(entry) do
			if k ~= "owner" and type(v) ~= "function" then c[k] = copyPlain(v, 1) end
		end
		scOut[i] = c
	end
	simOut.spellcards = scOut

	local enemyList, enemyIndex = {}, {}
	local function addEnemy(e)
		if type(e) ~= "table" then return 0 end
		local i = enemyIndex[e]
		if not i then
			i = #enemyList + 1
			enemyList[i] = e
			enemyIndex[e] = i
		end
		return i
	end
	local enemyOrder = {}
	local live = sim.enemies or {}
	for i = 1, #live do
		local idx = addEnemy(live[i])
		if idx > 0 then enemyOrder[#enemyOrder + 1] = idx end
	end
	local bossRefs = {}
	for id, enemy in pairs(sim.bosses or {}) do
		local idx = addEnemy(enemy)
		if idx > 0 then
			bossRefs[#bossRefs + 1] = {
				id = (type(id) == "number" and id or tostring(id)),
				enemy = idx,
			}
		end
	end
	table.sort(bossRefs, function(a, b) return tostring(a.id) < tostring(b.id) end)

	local laserList, laserIndex = {}, {}
	local function addLaser(l)
		if type(l) ~= "table" then return 0 end
		local i = laserIndex[l]
		if not i then
			i = #laserList + 1
			laserList[i] = l
			laserIndex[l] = i
		end
		return i
	end
	local simLaserOrder = {}
	local simLasers = sim.lasers or {}
	for i = 1, #simLasers do
		local idx = addLaser(simLasers[i])
		if idx > 0 then simLaserOrder[#simLaserOrder + 1] = idx end
	end

	local enemiesOut = {}
	local enemyLaserRefs = {}
	for i = 1, #enemyList do
		local e = enemyList[i]
		local out = {}
		for k, v in pairs(e) do
			if k ~= "lasers" and type(v) ~= "function" then out[k] = copyPlain(v, 1) end
		end
		enemiesOut[i] = out
		local refs = {}
		if type(e.lasers) == "table" then
			local keys = {}
			for k in pairs(e.lasers) do keys[#keys + 1] = k end
			table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
			for ki = 1, #keys do
				local k = keys[ki]
				local idx = addLaser(e.lasers[k])
				if idx > 0 then refs[#refs + 1] = { k = k, l = idx } end
			end
		end
		enemyLaserRefs[i] = refs
	end

	local combatSlots = {}
	local cLasers = combat.lasers or {}
	for slot = 1, #cLasers do
		local l = cLasers[slot]
		if type(l) == "table" and (l.inUse or l.active) then
			local idx = addLaser(l)
			if idx > 0 then combatSlots[#combatSlots + 1] = { slot = slot, laser = idx } end
		end
	end

	local lasersOut = {}
	for i = 1, #laserList do
		local l = laserList[i]
		local out = {}
		for k, v in pairs(l) do
			if k ~= "owner" and k ~= "props" and k ~= "pos" and type(v) ~= "function" then
				out[k] = copyPlain(v, 1)
			end
		end
		-- The laser render snapshot watcher keeps all draw fields and the
		-- position table's x/y behind a proxy state table (not raw pairs),
		-- so copy them explicitly into plain checkpoint data.
		out.sprite = copyPlain(l.sprite, 1)
		out.color = copyPlain(l.color, 1)
		out.width = copyPlain(l.width, 1)
		out.startTime = copyPlain(l.startTime, 1)
		out.endTime = copyPlain(l.endTime, 1)
		out.flags = copyPlain(l.flags, 1)
		out.angle = copyPlain(l.angle, 1)
		out.startOffset = copyPlain(l.startOffset, 1)
		out.endOffset = copyPlain(l.endOffset, 1)
		out.timer = copyPlain(l.timer, 1)
		out.state = copyPlain(l.state, 1)
		out.inUse = copyPlain(l.inUse, 1)
		if type(l.pos) == "table" then
			local pos = { x = copyPlain(l.pos.x, 1), y = copyPlain(l.pos.y, 1) }
			if l.pos.z ~= nil then pos.z = copyPlain(l.pos.z, 1) end
			out.pos = pos
		end
		out.owner = (type(l.owner) == "table" and enemyIndex[l.owner]) or 0
		lasersOut[i] = out
	end

	local combatOut = copyFields(combat, COMBAT_SKIP)

	local bulletsOut = {}
	local pool = combat.enemyBullets or {}
	local plen = #pool
	for i = 1, plen do
		local b = pool[i]
		if type(b) == "table" and b.active then
			local c = {}
			for k, v in pairs(b) do
				if k ~= "tpl" and type(v) ~= "function" then c[k] = copyPlain(v, 1) end
			end
			-- The render snapshot watcher keeps sprite/spriteOffset behind a
			-- proxy state table (not raw pairs), so copy them explicitly.
			c.sprite = copyPlain(b.sprite, 1)
			c.spriteOffset = copyPlain(b.spriteOffset, 1)
			c.angle = copyPlain(b.angle, 1)
			c.age = copyPlain(b.age, 1)
			bulletsOut[i] = c
		else
			bulletsOut[i] = false
		end
	end

	local itemsOut = {}
	local slots = combat.itemSlots or {}
	local ilen = #slots
	for i = 1, ilen do
		local it = slots[i]
		if type(it) == "table" and it.active then
			local c = {}
			for k, v in pairs(it) do
				if type(v) ~= "function" then c[k] = copyPlain(v, 1) end
			end
			-- Render snapshot watcher keeps active/type behind a proxy state.
			c.active = copyPlain(it.active, 1)
			c.type = copyPlain(it.type, 1)
			itemsOut[i] = c
		else
			itemsOut[i] = false
		end
	end

	return {
		version = Checkpoint.STATE_VERSION,
		tick = sim.tick or sim.timelineTime or 0,
		timelineTime = sim.timelineTime or 0,
		sim = simOut,
		enemies = enemiesOut,
		enemyOrder = enemyOrder,
		bossRefs = bossRefs,
		lasers = lasersOut,
		enemyLaserRefs = enemyLaserRefs,
		simLaserOrder = simLaserOrder,
		combatLaserSlots = combatSlots,
		combat = combatOut,
		enemyBullets = bulletsOut,
		itemSlots = itemsOut,
	}
end

-- Restore -------------------------------------------------------------------

local function restoreInto(sim, combat, state)
	local Combat = T.Combat
	local simState = state.sim
	-- Generic sim state (does not touch fresh asset refs or hook functions).
	for k, v in pairs(simState) do
		local tv = type(v)
		if tv ~= "function" and k ~= "combat" then
			sim[k] = copyPlain(v, 0)
		end
	end

	-- Canonical enemies.
	local enemies = {}
	for i = 1, #state.enemies do
		local e = copyPlain(state.enemies[i], 0)
		e.lasers = {}
		enemies[i] = e
	end

	-- Canonical lasers (enemy.lasers / combat.lasers / sim.lasers share them).
	local lasers = {}
	for i = 1, #state.lasers do
		local l = copyPlain(state.lasers[i], 0)
		local ownerRef = l.owner
		if type(ownerRef) == "number" and ownerRef > 0 then
			l.owner = enemies[ownerRef]
		else
			l.owner = nil
		end
		l.props = nil
		lasers[i] = l
	end
	local enemyLaserRefs = state.enemyLaserRefs or {}
	for i = 1, #enemies do
		local refs = enemyLaserRefs[i]
		if type(refs) == "table" then
			for ri = 1, #refs do
				local ref = refs[ri]
				local l = lasers[ref.l]
				if l and ref.k ~= nil then enemies[i].lasers[ref.k] = l end
			end
		end
	end

	local live = {}
	for i = 1, #state.enemyOrder do
		local e = enemies[state.enemyOrder[i]]
		if e then live[#live + 1] = e end
	end
	sim.enemies = live
	sim.bosses = {}
	for i = 1, #state.bossRefs do
		local ref = state.bossRefs[i]
		local e = enemies[ref.enemy]
		if e then sim.bosses[ref.id] = e end
	end
	sim.lasers = {}
	for i = 1, #state.simLaserOrder do
		local l = lasers[state.simLaserOrder[i]]
		if l then sim.lasers[#sim.lasers + 1] = l end
	end

	-- Generic combat state.
	for k, v in pairs(state.combat) do
		local tv = type(v)
		if tv ~= "function" and k ~= "sim" then
			combat[k] = copyPlain(v, 0)
		end
	end

	-- Enemy bullet pool: keep contiguous indices (Lua # iteration in
	-- updateEnemyBullets/render assumes a dense pool) and relink templates.
	local pool = {}
	local templates = (Combat and Combat.BULLET_TEMPLATES) or {}
	for i = 1, #state.enemyBullets do
		local src = state.enemyBullets[i]
		if src and src ~= false then
			local b = copyPlain(src, 0)
			if b.active then
				b.tpl = templates[(b.spriteType or 0) + 1] or templates[1]
			end
			pool[i] = b
		else
			pool[i] = { active = false }
		end
	end
	combat.enemyBullets = pool

	-- Item slots: same dense placeholder scheme; rebuild the active items list
	-- (combat.items aliases the active slot tables).
	local slots = {}
	for i = 1, #state.itemSlots do
		local src = state.itemSlots[i]
		if src and src ~= false then
			slots[i] = copyPlain(src, 0)
		else
			slots[i] = { active = false }
		end
	end
	combat.itemSlots = slots
	if combat.syncItems then combat:syncItems() else combat.items = {} end

	-- Restore laser slots (fresh Attach created 64 inactive stubs).
	if not combat.lasers then combat.lasers = {} end
	for i = 1, 64 do
		if type(combat.lasers[i]) ~= "table" then
			combat.lasers[i] = { active = false, inUse = false }
		else
			combat.lasers[i].active = false
			combat.lasers[i].inUse = false
		end
	end
	for i = 1, #state.combatLaserSlots do
		local ref = state.combatLaserSlots[i]
		local l = lasers[ref.laser]
		if l and ref.slot >= 1 and ref.slot <= 64 then combat.lasers[ref.slot] = l end
	end

	sim.combat = combat
	combat.sim = sim
	sim._checkpointResumed = true
	return true
end

function Checkpoint.Restore(sim, combat, state)
	if type(sim) ~= "table" or type(combat) ~= "table" then
		return false, "restore requires sim and combat"
	end
	if type(state) ~= "table" or state.version ~= Checkpoint.STATE_VERSION then
		return false, "invalid checkpoint state"
	end
	local ok, err = pcall(restoreInto, sim, combat, state)
	if not ok then return false, err end
	return true
end
