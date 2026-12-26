-- Flightpath Touhou: plain-data stage-start run save with validation and
-- version migration. The save stores the stage/difficulty/character/shot
-- selection, the stage-start RNG seed and the run snapshot (score, lives,
-- bombs, power). Resuming restarts the saved stage from its beginning with
-- that seed and snapshot; enemy/bullet positions are not serialized.
local T = FlightpathTouhou
local Save = {}
T.Save = Save

Save.VERSION = 1

local VALID_REASONS = {
	start = true, checkpoint = true, pause = true, landing = true,
	close = true, resume = true, migrated = true,
}
Save.VALID_REASONS = VALID_REASONS

local function isFiniteNumber(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFiniteNumber(v) and v == math.floor(v)
end

-- SavedVariables are plain data only: reject functions, userdata, threads,
-- metatables, cycles/shared table references and over-deep nesting.
local function isPlainData(root)
	local seen = {}
	local function walk(v, depth)
		if depth > 16 then return false end
		local t = type(v)
		if t == "nil" or t == "boolean" or t == "number" or t == "string" then return true end
		if t ~= "table" then return false end
		if getmetatable(v) ~= nil then return false end
		if seen[v] then return false end
		seen[v] = true
		for k, val in pairs(v) do
			local kt = type(k)
			if kt ~= "string" and kt ~= "number" then return false end
			if not walk(val, depth + 1) then return false end
		end
		return true
	end
	return walk(root, 0)
end
Save.IsPlainData = isPlainData

-- Version 0 is an unversioned draft shape (also accepts shotType); it is
-- upgraded in memory to version 1. Unknown/future versions are rejected.
local function migrate(raw)
	local version = raw.version
	if version == nil then version = 0 end
	if not isInt(version) or version < 0 then return nil, "invalid version" end
	if version > Save.VERSION then return nil, "unsupported future version" end
	if version == 0 then
		return {
			version = 1,
			stage = raw.stage,
			difficulty = raw.difficulty,
			character = raw.character ~= nil and raw.character or 0,
			shot = raw.shot ~= nil and raw.shot or (raw.shotType ~= nil and raw.shotType or 0),
			seed = raw.seed,
			score = raw.score,
			lives = raw.lives,
			bombs = raw.bombs,
			power = raw.power,
			tick = raw.tick ~= nil and raw.tick or 0,
			savedAt = raw.savedAt ~= nil and raw.savedAt or 0,
			reason = "migrated",
		}
	end
	return raw
end

local function validateFields(r, stageExists)
	local stage = r.stage
	if not isInt(stage) or stage < 1 then return nil, "invalid stage" end
	if stageExists and not stageExists(stage) then return nil, "stage not in pack" end
	local difficulty = r.difficulty
	if not isInt(difficulty) or difficulty < 0 or difficulty > 3 then return nil, "invalid difficulty" end
	local character = r.character
	if character ~= 0 and character ~= 1 then return nil, "invalid character" end
	local shot = r.shot
	if shot ~= 0 and shot ~= 1 then return nil, "invalid shot" end
	local seed = r.seed
	if not isInt(seed) or seed < 0 or seed > 65535 then return nil, "invalid seed" end
	local score = r.score
	if not isFiniteNumber(score) or score < 0 or score > 1e12 then return nil, "invalid score" end
	local lives = r.lives
	if not isInt(lives) or lives < 1 or lives > 9 then return nil, "invalid lives" end
	local bombs = r.bombs
	if not isInt(bombs) or bombs < 0 or bombs > 8 then return nil, "invalid bombs" end
	local power = r.power
	if not isInt(power) or power < 0 or power > 128 then return nil, "invalid power" end
	local tick = r.tick
	if tick == nil then tick = 0 end
	if not isInt(tick) or tick < 0 or tick > 100000000 then return nil, "invalid tick" end
	local savedAt = r.savedAt
	if savedAt == nil then savedAt = 0 end
	if not isFiniteNumber(savedAt) or savedAt < 0 then return nil, "invalid savedAt" end
	local reason = r.reason
	if type(reason) ~= "string" or not VALID_REASONS[reason] then reason = "checkpoint" end
	return {
		version = 1,
		stage = stage,
		difficulty = difficulty,
		character = character,
		shot = shot,
		seed = seed,
		score = math.floor(score),
		lives = lives,
		bombs = bombs,
		power = power,
		tick = tick,
		savedAt = savedAt,
		reason = reason,
	}
end

function Save.Validate(raw, stageExists)
	if type(raw) ~= "table" then return nil, "not a table" end
	if not isPlainData(raw) then return nil, "not plain data" end
	local migrated, err = migrate(raw)
	if not migrated then return nil, err end
	return validateFields(migrated, stageExists)
end

function Save.Capture(sim, meta)
	meta = meta or {}
	if type(sim) ~= "table" or type(sim.player) ~= "table" then return nil end
	local now = 0
	if type(time) == "function" then
		local ok, value = pcall(time)
		if ok and type(value) == "number" then now = value end
	end
	local raw = {
		version = Save.VERSION,
		stage = meta.stage,
		difficulty = meta.difficulty,
		character = meta.character,
		shot = meta.shot,
		seed = meta.seed,
		score = sim.score or 0,
		lives = sim.player.lives or 1,
		bombs = sim.player.bombs or 0,
		power = sim.power or 0,
		tick = sim.tick or sim.timelineTime or 0,
		savedAt = meta.savedAt or now,
		reason = meta.reason or "checkpoint",
	}
	return Save.Validate(raw, nil)
end

function Save.Read(db, stageExists)
	if type(db) ~= "table" or type(db.play) ~= "table" then return nil end
	local raw = db.play.save
	if raw == nil then return nil end
	local save, err = Save.Validate(raw, stageExists)
	if not save then
		db.play.save = nil
		Save.lastError = err
		return nil
	end
	-- Persist the migrated/normalized copy so corrupt extra fields or old
	-- layouts are cleaned up in SavedVariables as well.
	db.play.save = save
	return save
end

function Save.Write(db, snapshot)
	if type(db) ~= "table" then return nil end
	if type(db.play) ~= "table" then db.play = {} end
	local save = Save.Validate(snapshot, nil)
	if not save then return nil end
	db.play.save = save
	return save
end

function Save.Clear(db)
	if type(db) == "table" and type(db.play) == "table" then
		db.play.save = nil
	end
end

return Save
