-- Flightpath Touhou: deterministic plain-data replays.
--
-- A replay stores the stage/difficulty/character/shot selection, the
-- stage-start RNG seed, an optional restore snapshot for runs resumed from a
-- save (resources, plus the embedded mid-stage checkpoint state for Save v2
-- runs), and compressed per-tick input masks plus the
-- simulation ticks at which dialogue was dismissed. The 60 Hz simulation is
-- deterministic for a fixed seed and input stream, so replaying the same
-- inputs at the same simulation ticks reproduces the run exactly.
--
-- Storage lives under FlightpathTouhouDB.play.replays as plain data only
-- (version 1, newest last in `records`, capped to a few records). Corrupt,
-- non-plain, wrong-type, out-of-range or future-version entries are dropped
-- or reset on boot.
local T = FlightpathTouhou
local Replay = {}
T.Replay = Replay
local floor = math.floor

Replay.VERSION = 1
Replay.MAX_RECORDS = 5
Replay.MAX_TICKS = 2000000
Replay.MAX_RUNS = 250000
Replay.MAX_ADVANCES = 20000
Replay.MAX_SCORE = 1e12
Replay.MAX_NAME = 24

local INPUT_ORDER = { "left", "right", "up", "down", "focus", "shoot", "bomb" }
local INPUT_BITS = { left = 1, right = 2, up = 4, down = 8, focus = 16, shoot = 32, bomb = 64 }
Replay.INPUT_BITS = INPUT_BITS

local VALID_REASONS = {
	clear = true, gameover = true, closed = true, stopped = true, unknown = true,
}
Replay.VALID_REASONS = VALID_REASONS

local REASON_LABELS = {
	clear = "Clear", gameover = "Game Over", closed = "Closed",
	stopped = "Stopped", unknown = "Unknown",
}

local DIFF_NAMES = { [0] = "Easy", [1] = "Normal", [2] = "Hard", [3] = "Lunatic", [4] = "Extra" }
local SHOT_NAMES = { "ReimuA", "ReimuB", "MarisaA", "MarisaB" }

local function isFinite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFinite(v) and v == math.floor(v)
end

-- SavedVariables are plain data only: reject functions, userdata, threads,
-- metatables, cycles/shared references and over-deep nesting.
local function isPlainData(root)
	local seen = {}
	local function walk(v, depth)
		-- Checkpoint states can be up to 24 levels deep; allow the replay
		-- wrapper (record/restore/state) around them.
		if depth > 32 then return false end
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
Replay.IsPlainData = isPlainData

local function now()
	if type(time) == "function" then
		local ok, value = pcall(time)
		if ok and isFinite(value) then return value end
	end
	return 0
end

------------------------------------------------------------------------
-- Legacy record format migration (0.43.0)
--
-- Replays written by older drafts/versions may omit `version` (treated as
-- version 0), use legacy field names/shapes (e.g. `shotType` instead of
-- character+shot, `stageId`/`diff`, numeric-string seeds, per-tick `inputs`
-- mask arrays or `{t,m}` positional run arrays, `dialogueAdvances`, legacy
-- restore aliases, `timestamp`), or live in an older DB container shape
-- (bare array of records / `{ replays = { ... } }`). Version 0 records are
-- migrated in memory to the current canonical shape before the normal strict
-- validation/plain-data checks run; current v1 records bypass this path and
-- keep their exact validation rules. Invalid legacy data is still rejected by
-- the canonical validator rather than silently accepted.
local DIFF_ALIASES = {
	easy = 0, normal = 1, hard = 2, lunatic = 3, extra = 4,
}
local SHOT_ALIASES = {
	reimua = 0, reimub = 1, marisaa = 2, marisab = 3,
	reimu_a = 0, reimu_b = 1, marisa_a = 2, marisa_b = 3,
}
local CHAR_ALIASES = { reimu = 0, marisa = 1 }
local REASON_ALIASES = {
	clear = "clear", stageclear = "clear", stage_clear = "clear",
	gameover = "gameover", game_over = "gameover", gameovered = "gameover",
	closed = "closed", close = "closed", quit = "closed",
	stopped = "stopped", stop = "stopped",
}

local function trimLower(v)
	if type(v) ~= "string" then return nil end
	local s = v:match("^%s*(.-)%s*$")
	return s and s:lower() or nil
end

-- Parse a legacy numeric value: numbers pass through, numeric/hex strings are
-- accepted for old SavedVariables that stored numbers as strings. Non-numeric
-- values are returned unchanged so the canonical validator can reject them.
local function compatNumber(v)
	if type(v) == "number" then return v end
	if type(v) ~= "string" then return v end
	local s = v:match("^%s*(.-)%s*$")
	if not s or s == "" then return v end
	local n = tonumber(s)
	if n == nil and s:match("^0[xX]%x+$") then n = tonumber(s:sub(3), 16) end
	if n == nil then return v end
	return n
end

local function parseDifficulty(v)
	if type(v) == "number" then return v end
	local key = trimLower(v)
	if key and DIFF_ALIASES[key] ~= nil then return DIFF_ALIASES[key] end
	return compatNumber(v)
end

local function parseCharacter(v)
	if type(v) == "number" then return v end
	local key = trimLower(v)
	if key and CHAR_ALIASES[key] ~= nil then return CHAR_ALIASES[key] end
	return compatNumber(v)
end

local function parseShotType(v)
	if type(v) == "number" then return v end
	local key = trimLower(v)
	if key and SHOT_ALIASES[key] ~= nil then return SHOT_ALIASES[key] end
	if key == "a" then return 0 end
	if key == "b" then return 1 end
	return compatNumber(v)
end

local function parseShotPart(v, character)
	if type(v) == "number" then return v end
	local key = trimLower(v)
	if key and SHOT_ALIASES[key] ~= nil then
		return SHOT_ALIASES[key] % 2, math.floor(SHOT_ALIASES[key] / 2)
	end
	if key == "a" then return 0 end
	if key == "b" then return 1 end
	return compatNumber(v)
end

local function normalizeLegacyRuns(rawRuns, sourceWasInputs)
	if type(rawRuns) ~= "table" or #rawRuns == 0 then return rawRuns end
	local first = rawRuns[1]
	local perTick = false
	if sourceWasInputs and type(first) ~= "table" then
		perTick = true
	elseif type(first) == "number" then
		-- Unversioned draft may have stored a plain per-tick mask array in
		-- `runs` as well; positional run entries are always tables.
		perTick = true
	end
	if perTick then
		local runs = {}
		local lastMask, firstRun = nil, false
		for i = 1, #rawRuns do
			local m = compatNumber(rawRuns[i])
			if type(m) == "number" then m = floor(m) end
			if not isInt(m) or m < 0 or m > 127 then
				-- Preserve an invalid value so validation rejects the record.
				runs[#runs + 1] = { t = i - 1, m = m }
			elseif not firstRun or m ~= lastMask then
				runs[#runs + 1] = { t = i - 1, m = m }
				firstRun, lastMask = true, m
			end
		end
		return runs
	end
	local runs = {}
	for i = 1, #rawRuns do
		local e = rawRuns[i]
		if type(e) == "table" then
			local t = e.t
			if t == nil then t = e.tick end
			if t == nil then t = e.frame end
			if t == nil then t = e[1] end
			local m = e.m
			if m == nil then m = e.mask end
			if m == nil then m = e.input end
			if m == nil then m = e[2] end
			runs[i] = { t = compatNumber(t), m = compatNumber(m) }
		else
			runs[i] = e
		end
	end
	return runs
end

local function normalizeLegacyAdvances(rawAdv)
	if type(rawAdv) ~= "table" then return rawAdv end
	local advances = {}
	for i = 1, #rawAdv do
		local e = rawAdv[i]
		if type(e) == "table" then
			local t = e.tick
			if t == nil then t = e.t end
			if t == nil then t = e[1] end
			advances[i] = compatNumber(t)
		else
			advances[i] = compatNumber(e)
		end
	end
	return advances
end

local function normalizeLegacyRestore(rawRestore)
	if type(rawRestore) ~= "table" then return rawRestore end
	local out = {}
	local score = rawRestore.score
	if score == nil then score = rawRestore.finalScore end
	local lives = rawRestore.lives
	if lives == nil then lives = rawRestore.livesRemaining end
	if lives == nil then lives = rawRestore.playerLives end
	local bombs = rawRestore.bombs
	if bombs == nil then bombs = rawRestore.bombsRemaining end
	local power = rawRestore.power
	if power == nil then power = rawRestore.playerPower end
	local state = rawRestore.state
	if state == nil then state = rawRestore.checkpoint end
	if state == nil then state = rawRestore.checkpointState end
	if score ~= nil then out.score = compatNumber(score) end
	if lives ~= nil then out.lives = compatNumber(lives) end
	if bombs ~= nil then out.bombs = compatNumber(bombs) end
	if power ~= nil then out.power = compatNumber(power) end
	if state ~= nil then out.state = state end
	return out
end

-- Map an unversioned/version-0 record onto the canonical v1 field set.
-- Missing canonical fields are filled from legacy aliases only; present but
-- invalid canonical fields are left untouched so strict validation rejects
-- them instead of masking corruption.
local function migrateLegacyRecord(raw)
	local out = {}
	-- Selection.
	local stage = raw.stage
	if stage == nil then stage = raw.stageId end
	if stage == nil then stage = raw.stage_id end
	if stage == nil then stage = raw.level end
	out.stage = compatNumber(stage)

	local difficulty = raw.difficulty
	if difficulty == nil then difficulty = raw.diff end
	if difficulty == nil then difficulty = raw.difficultyName end
	if difficulty == nil then difficulty = raw.difficulty_name end
	out.difficulty = parseDifficulty(difficulty)

	local character, shot = raw.character, raw.shot
	if character ~= nil then character = parseCharacter(character) end
	if shot ~= nil then
		local s, c = parseShotPart(shot, character)
		if c ~= nil and character == nil then character = c end
		shot = s
	end
	local legacyShot = raw.shotType
	if legacyShot == nil then legacyShot = raw.shot_type end
	if legacyShot == nil then legacyShot = raw.shotName end
	if legacyShot == nil then legacyShot = raw.shot_name end
	if (character == nil or shot == nil) and legacyShot ~= nil then
		local idx = parseShotType(legacyShot)
		if type(idx) == "number" then
			character = math.floor(idx / 2)
			shot = idx % 2
		else
			if character == nil then character = idx end
			if shot == nil then shot = idx end
		end
	end
	if character == nil then character = 0 end
	if shot == nil then shot = 0 end
	out.character, out.shot = character, shot

	-- Seed / practice / ticks.
	local seed = raw.seed
	if seed == nil then seed = raw.rngSeed end
	if seed == nil then seed = raw.rng_seed end
	if seed == nil then seed = raw.rng end
	out.seed = compatNumber(seed)
	if raw.practice ~= nil then
		local p = raw.practice
		if type(p) == "number" then out.practice = (p ~= 0)
		elseif type(p) == "string" then
			local k = trimLower(p)
			out.practice = (k == "true" or k == "1" or k == "yes" or k == "on")
		else out.practice = (p == true) end
	else out.practice = false end

	-- Input runs: canonical `runs`, legacy `inputs` / `inputRuns` / `masks` /
	-- `frames` arrays (per-tick masks or positional run entries).
	local rawRuns = raw.runs
	local sourceWasInputs = false
	if rawRuns == nil then
		local candidates = { raw.inputs, raw.inputRuns, raw.input_runs, raw.masks, raw.inputMasks, raw.input }
		for i = 1, #candidates do
			if candidates[i] ~= nil then
				rawRuns = candidates[i]
				sourceWasInputs = true
				break
			end
		end
	end
	if rawRuns == nil and type(raw.frames) == "table" then
		rawRuns = raw.frames
		sourceWasInputs = true
	end
	if type(rawRuns) == "table" then
		local normalized = normalizeLegacyRuns(rawRuns, sourceWasInputs)
		out.runs = normalized
	else
		out.runs = rawRuns
	end

	-- Ticks: explicit canonical/aliases first; otherwise derived from a
	-- legacy per-tick mask array length.
	local ticks = raw.ticks
	if ticks == nil then ticks = raw.tickCount end
	if ticks == nil then ticks = raw.tick_count end
	if ticks == nil then ticks = raw.totalTicks end
	if ticks == nil then ticks = raw.total_ticks end
	if ticks == nil and type(raw.frames) == "number" then ticks = raw.frames end
	if ticks == nil and type(rawRuns) == "table" then
		-- Per-tick mask arrays imply one tick per entry; legacy positional/
		-- object run tables without an explicit ticks field extend through
		-- their last recorded run tick + 1.
		if type(rawRuns[1]) ~= "table" and #rawRuns > 0 then
			local onlyNumbers = true
			for i = 1, #rawRuns do
				if type(compatNumber(rawRuns[i])) ~= "number" then onlyNumbers = false; break end
			end
			if onlyNumbers then ticks = #rawRuns end
		elseif type(rawRuns[1]) == "table" and #rawRuns > 0 then
			local maxT, any = nil, false
			for i = 1, #rawRuns do
				local e = rawRuns[i]
				if type(e) == "table" then
					local t = e.t
					if t == nil then t = e.tick end
					if t == nil then t = e.frame end
					if t == nil then t = e[1] end
					t = compatNumber(t)
					if isInt(t) and t >= 0 then
						if maxT == nil or t > maxT then maxT = t end
						any = true
					end
				end
			end
			if any then ticks = maxT + 1 end
		end
	end
	out.ticks = compatNumber(ticks)

	-- Dialogue advances.
	local rawAdv = raw.advances
	if rawAdv == nil then rawAdv = raw.dialogueAdvances end
	if rawAdv == nil then rawAdv = raw.dialogue_advances end
	if rawAdv == nil then rawAdv = raw.dialogAdvances end
	if rawAdv == nil then rawAdv = raw.advanceTicks end
	if rawAdv == nil then rawAdv = raw.msgAdvances end
	if rawAdv == nil then rawAdv = raw.dialogueTicks end
	if rawAdv ~= nil then out.advances = normalizeLegacyAdvances(rawAdv)
	else out.advances = nil end

	-- Restore snapshot.
	local rawRestore = raw.restore
	if rawRestore == nil then rawRestore = raw.resume end
	if rawRestore == nil then rawRestore = raw.resumeState end
	if rawRestore == nil then rawRestore = raw.restoreSnapshot end
	if rawRestore ~= nil then out.restore = normalizeLegacyRestore(rawRestore) end

	-- Score / savedAt / reason / name.
	local score = raw.score
	if score == nil then score = raw.finalScore end
	if score == nil then score = raw.hiScore end
	if score ~= nil then out.score = compatNumber(score) end
	local savedAt = raw.savedAt
	if savedAt == nil then savedAt = raw.timestamp end
	if savedAt == nil then savedAt = raw.saved_at end
	if savedAt ~= nil then out.savedAt = compatNumber(savedAt) end
	local reason = raw.reason
	if reason == nil then reason = raw.result end
	if type(reason) == "string" then
		local key = trimLower(reason)
		if key and REASON_ALIASES[key] ~= nil then reason = REASON_ALIASES[key] end
	end
	out.reason = reason
	local name = raw.name
	if name == nil then name = raw.slotName end
	if name == nil then name = raw.slot_name end
	if name == nil then name = raw.label end
	if name == nil then name = raw.title end
	out.name = name
	return out
end

-- User-facing replay slot names are plain optional metadata: strip control
-- characters, collapse whitespace, trim and cap at MAX_NAME characters. An
-- empty name means "unnamed" (the record stays playable and Describe falls
-- back to the original auto summary).
function Replay.NormalizeName(raw)
	if type(raw) ~= "string" then return "" end
	local s = raw:gsub("[%c]", " ")
	s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if #s > Replay.MAX_NAME then
		s = s:sub(1, Replay.MAX_NAME)
		s = s:gsub("%s+$", "")
	end
	return s
end

function Replay.EncodeInput(input)
	if type(input) ~= "table" then return 0 end
	local mask = 0
	for i = 1, #INPUT_ORDER do
		local name = INPUT_ORDER[i]
		if input[name] then mask = mask + INPUT_BITS[name] end
	end
	return mask
end

function Replay.DecodeInput(mask)
	mask = floor(tonumber(mask) or 0)
	local out = {}
	for i = 1, #INPUT_ORDER do
		local name = INPUT_ORDER[i]
		local bit = INPUT_BITS[name]
		out[name] = (mask % (bit * 2)) >= bit
	end
	return out
end

-- In-memory recorder for a live run. RecordInput stores only input changes
-- (run-length compressed), keyed by the simulation tick before Step.
function Replay.NewRecorder(meta)
	meta = meta or {}
	local restore = meta.restore
	local recRestore = nil
	if type(restore) == "table" then
		recRestore = {
			score = floor(tonumber(restore.score) or 0),
			lives = floor(tonumber(restore.lives) or 3),
			bombs = floor(tonumber(restore.bombs) or 3),
			power = floor(tonumber(restore.power) or 0),
		}
		if type(restore.state) == "table" and T.CopyPlain then
			recRestore.state = T.CopyPlain(restore.state)
		end
	end
	return {
		stage = floor(tonumber(meta.stage) or 1),
		difficulty = floor(tonumber(meta.difficulty) or 1),
		character = floor(tonumber(meta.character) or 0),
		shot = floor(tonumber(meta.shot) or 0),
		seed = floor(tonumber(meta.seed) or 0) % 65536,
		practice = meta.practice == true,
		name = Replay.NormalizeName(meta.name),
		restore = recRestore,
		runs = {},
		advances = {},
		lastMask = nil,
	}
end

function Replay.RecordInput(rec, tick, mask)
	if type(rec) ~= "table" then return end
	tick = floor(tonumber(tick) or 0)
	mask = floor(tonumber(mask) or 0) % 128
	if tick < 0 then return end
	if rec.lastMask == mask and #rec.runs > 0 then return end
	local runs = rec.runs
	if #runs > 0 and runs[#runs].t == tick then
		runs[#runs].m = mask
	elseif #runs == 0 or tick > runs[#runs].t then
		runs[#runs + 1] = { t = tick, m = mask }
	else
		return
	end
	rec.lastMask = mask
end

function Replay.RecordAdvance(rec, tick)
	if type(rec) ~= "table" then return end
	tick = floor(tonumber(tick) or 0)
	if tick < 0 then return end
	local list = rec.advances
	if #list > 0 and list[#list] >= tick then return end
	list[#list + 1] = tick
end

local function normalizeRestore(raw, meta, stageExists)
	if raw == nil then return nil end
	if type(raw) ~= "table" then return nil end
	local score = raw.score
	if not isFinite(score) or score < 0 or score > Replay.MAX_SCORE then return nil end
	local lives = raw.lives
	if not isInt(lives) or lives < 1 or lives > 9 then return nil end
	local bombs = raw.bombs
	if not isInt(bombs) or bombs < 0 or bombs > 8 then return nil end
	local power = raw.power
	if not isInt(power) or power < 0 or power > 128 then return nil end
	local out = {
		score = floor(score),
		lives = lives,
		bombs = bombs,
		power = power,
	}
	if raw.state ~= nil then
		if type(raw.state) ~= "table" or not (T.Checkpoint and T.Checkpoint.Validate) then
			return nil
		end
		local state = T.Checkpoint.Validate(raw.state, meta, stageExists)
		if not state then return nil end
		out.state = state
	end
	return out
end

-- True when a record uses legacy version aliases or legacy field shapes that
-- the migration path should normalize even if it carries a current version
-- number. Current canonical records return false and take the strict path.
local function hasLegacyReplayShape(raw)
	if raw.v ~= nil or raw.replayVersion ~= nil or raw.formatVersion ~= nil
		or raw.schema ~= nil then return true end
	if raw.stage == nil and (raw.stageId ~= nil or raw.stage_id ~= nil or raw.level ~= nil) then return true end
	if raw.difficulty == nil and (raw.diff ~= nil or raw.difficultyName ~= nil or raw.difficulty_name ~= nil) then return true end
	if (raw.character == nil or raw.shot == nil)
		and (raw.shotType ~= nil or raw.shot_type ~= nil or raw.shotName ~= nil or raw.shot_name ~= nil) then
		return true
	end
	if raw.seed == nil and (raw.rngSeed ~= nil or raw.rng_seed ~= nil or raw.rng ~= nil) then return true end
	if raw.runs == nil and (raw.inputs ~= nil or raw.inputRuns ~= nil or raw.input_runs ~= nil
		or raw.masks ~= nil or raw.inputMasks ~= nil or raw.input ~= nil
		or type(raw.frames) == "table") then
		return true
	end
	if raw.ticks == nil and (raw.tickCount ~= nil or raw.tick_count ~= nil
		or raw.totalTicks ~= nil or raw.total_ticks ~= nil or type(raw.frames) == "number") then
		return true
	end
	if raw.advances == nil and (raw.dialogueAdvances ~= nil or raw.dialogue_advances ~= nil
		or raw.dialogAdvances ~= nil or raw.advanceTicks ~= nil or raw.msgAdvances ~= nil
		or raw.dialogueTicks ~= nil) then
		return true
	end
	if raw.restore == nil and (raw.resume ~= nil or raw.resumeState ~= nil or raw.restoreSnapshot ~= nil) then
		return true
	end
	if raw.score == nil and (raw.finalScore ~= nil or raw.hiScore ~= nil) then return true end
	if raw.savedAt == nil and (raw.timestamp ~= nil or raw.saved_at ~= nil) then return true end
	if raw.reason == nil and raw.result ~= nil then return true end
	if raw.name == nil and (raw.slotName ~= nil or raw.slot_name ~= nil
		or raw.label ~= nil or raw.title ~= nil) then
		return true
	end
	return false
end

-- Validate and normalize a replay record. Returns a fresh plain-data table
-- (unknown fields dropped) or nil on failure.
function Replay.Validate(raw, stageExists)
	if type(raw) ~= "table" then return nil, "not a table" end
	if not isPlainData(raw) then return nil, "not plain data" end
	local version = raw.version
	if version == nil then
		version = raw.v
		if version == nil then version = raw.replayVersion end
		if version == nil then version = raw.formatVersion end
		if version == nil then version = raw.schema end
		if version == nil then version = 0 end
	end
	if type(version) == "string" then
		local n = compatNumber(version)
		if type(n) == "number" then version = n end
	end
	if not isInt(version) or version < 0 then return nil, "invalid version" end
	if version > Replay.VERSION then return nil, "unsupported future version" end
	-- Version 0 / unversioned records are migrated from their legacy field
	-- shapes before strict canonical validation. Current records are
	-- validated exactly as before.
	local r = raw
	if version == 0 or hasLegacyReplayShape(raw) then r = migrateLegacyRecord(raw) end
	local stage = r.stage
	if not isInt(stage) or stage < 1 then return nil, "invalid stage" end
	if stageExists and not stageExists(stage) then return nil, "stage not in pack" end
	local difficulty = r.difficulty
	if not isInt(difficulty) or difficulty < 0 or difficulty > 4 then return nil, "invalid difficulty" end
	if stage >= 7 and difficulty ~= 4 then return nil, "Stage 7 replays must be Extra" end
	local character = r.character
	if character ~= 0 and character ~= 1 then return nil, "invalid character" end
	local shot = r.shot
	if shot ~= 0 and shot ~= 1 then return nil, "invalid shot" end
	local seed = r.seed
	if not isInt(seed) or seed < 0 or seed > 65535 then return nil, "invalid seed" end
	local practice = r.practice == true
	local ticks = r.ticks
	if not isInt(ticks) or ticks < 1 or ticks > Replay.MAX_TICKS then return nil, "invalid ticks" end

	local rawRuns = r.runs
	if type(rawRuns) ~= "table" then return nil, "missing input runs" end
	if #rawRuns < 1 or #rawRuns > Replay.MAX_RUNS then return nil, "invalid input run count" end
	local runs = {}
	local prevT = -1
	for i = 1, #rawRuns do
		local e = rawRuns[i]
		if type(e) ~= "table" then return nil, "invalid input run entry" end
		local t, m = e.t, e.m
		if not isInt(t) or t < 0 or t >= ticks then return nil, "invalid input run tick" end
		if t <= prevT then return nil, "input runs not strictly increasing" end
		if not isInt(m) or m < 0 or m > 127 then return nil, "invalid input mask" end
		prevT = t
		runs[i] = { t = t, m = m }
	end

	local rawAdv = r.advances
	local advances = {}
	if rawAdv ~= nil then
		if type(rawAdv) ~= "table" then return nil, "invalid advances" end
		if #rawAdv > Replay.MAX_ADVANCES then return nil, "too many advances" end
		local prevA = -1
		for i = 1, #rawAdv do
			local t = rawAdv[i]
			if not isInt(t) or t < 0 or t > ticks then return nil, "invalid advance tick" end
			if t <= prevA then return nil, "advances not strictly increasing" end
			prevA = t
			advances[i] = t
		end
	end

	local restore = nil
	if r.restore ~= nil then
		restore = normalizeRestore(r.restore, {
			stage = stage, difficulty = difficulty, character = character, shot = shot,
		}, stageExists)
		if not restore then return nil, "invalid restore snapshot" end
	end

	local score = r.score
	if score == nil then score = 0 end
	if not isFinite(score) or score < 0 or score > Replay.MAX_SCORE then return nil, "invalid score" end
	local savedAt = r.savedAt
	if savedAt == nil then savedAt = 0 end
	if not isFinite(savedAt) or savedAt < 0 then return nil, "invalid savedAt" end
	local reason = r.reason
	if type(reason) ~= "string" or not VALID_REASONS[reason] then reason = "unknown" end
	-- Optional slot name metadata: missing/corrupt names degrade to "" so old
	-- records keep playing instead of being dropped.
	local name = Replay.NormalizeName(r.name)

	local out = {
		version = Replay.VERSION,
		stage = stage,
		difficulty = difficulty,
		character = character,
		shot = shot,
		seed = seed,
		practice = practice,
		name = name,
		ticks = ticks,
		runs = runs,
		advances = advances,
		score = floor(score),
		reason = reason,
		savedAt = savedAt,
	}
	if restore then out.restore = restore end
	return out
end

-- Explicit migration helper: validate and upgrade a current or legacy record
-- to the current plain-data shape. Replay.Validate already does this
-- automatically (including from Replay.Ensure/StartReplay); exposed for
-- callers and tests that want to migrate raw records directly.
function Replay.Migrate(raw, stageExists)
	return Replay.Validate(raw, stageExists)
end

-- Build a validated record from an in-memory recorder at run end.
function Replay.Finish(rec, ticks, meta)
	if type(rec) ~= "table" then return nil end
	meta = meta or {}
	local raw = {
		version = Replay.VERSION,
		stage = rec.stage,
		difficulty = rec.difficulty,
		character = rec.character,
		shot = rec.shot,
		seed = rec.seed,
		practice = rec.practice == true,
		name = meta.name ~= nil and meta.name or rec.name,
		ticks = floor(tonumber(ticks) or 0),
		runs = rec.runs,
		advances = rec.advances,
		score = meta.score or 0,
		reason = meta.reason or "unknown",
		savedAt = meta.savedAt ~= nil and meta.savedAt or now(),
		restore = rec.restore,
	}
	return Replay.Validate(raw, meta.stageExists)
end

-- Playback cursor: feed the same tick values that were recorded before Step.
function Replay.NewPlayer(record)
	return {
		record = record,
		runIndex = 1,
		currentMask = 0,
		advanceIndex = 1,
	}
end

function Replay.MaskAt(player, tick)
	if type(player) ~= "table" or type(player.record) ~= "table" then return 0 end
	tick = floor(tonumber(tick) or 0)
	local runs = player.record.runs or {}
	while player.runIndex <= #runs and runs[player.runIndex].t <= tick do
		player.currentMask = runs[player.runIndex].m
		player.runIndex = player.runIndex + 1
	end
	return player.currentMask
end

function Replay.InputAt(player, tick)
	return Replay.DecodeInput(Replay.MaskAt(player, tick))
end

function Replay.PopAdvance(player, tick)
	if type(player) ~= "table" or type(player.record) ~= "table" then return false end
	tick = floor(tonumber(tick) or 0)
	local advances = player.record.advances or {}
	local idx = player.advanceIndex
	if idx <= #advances and advances[idx] == tick then
		idx = idx + 1
		while idx <= #advances and advances[idx] == tick do idx = idx + 1 end
		player.advanceIndex = idx
		return true
	end
	if idx <= #advances and advances[idx] < tick then
		-- Skip stale entries (should not happen with deterministic ticks).
		while idx <= #advances and advances[idx] < tick do idx = idx + 1 end
		player.advanceIndex = idx
		if idx <= #advances and advances[idx] == tick then
			idx = idx + 1
			while idx <= #advances and advances[idx] == tick do idx = idx + 1 end
			player.advanceIndex = idx
			return true
		end
	end
	return false
end

local function dataDB()
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then
		db = {}
		rawset(_G, "FlightpathTouhouDB", db)
	end
	if type(db.play) ~= "table" then db.play = {} end
	return db
end

-- Pick the raw record list from a current or legacy DB container shape.
local function replayContainerList(raw)
	if type(raw) ~= "table" then return nil, false end
	local version = raw.version
	if version == nil then version = raw.v end
	if version == nil then version = raw.replayVersion end
	if version == nil then version = raw.formatVersion end
	if version == nil then version = raw.schema end
	if version ~= nil then
		if type(version) == "string" then
			local n = compatNumber(version)
			if type(n) == "number" then version = n end
		end
		if not isInt(version) or version < 0 or version > Replay.VERSION then
			return nil, false
		end
	end
	local newestFirst = raw.newestFirst == true or raw.newest_first == true
		or raw.newestFirst == 1 or raw.order == "newest-first"
		or raw.order == "newestFirst"
	if type(raw.records) == "table" then
		return raw.records, newestFirst
	end
	-- Legacy wrappers: { replays = { ... } }, a bare array of records, or a
	-- single record table stored directly under play.replays.
	if type(raw.replays) == "table" then
		return raw.replays, newestFirst
	end
	if raw.stage ~= nil or raw.stageId ~= nil or raw.runs ~= nil
		or raw.inputs ~= nil or raw.inputRuns ~= nil then
		return { raw }, newestFirst
	end
	if #raw > 0 then
		return raw, newestFirst
	end
	return nil, newestFirst
end

-- Validate/rebuild FlightpathTouhouDB.play.replays as plain data. Older
-- container/record shapes are migrated best-effort; invalid/future data is
-- dropped or reset exactly like before.
function Replay.Ensure(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then db = dataDB() end
	if type(db.play) ~= "table" then db.play = {} end
	local raw = db.play.replays
	if raw == nil and db.play.replay ~= nil then raw = db.play.replay end
	local state = { version = Replay.VERSION, records = {} }
	local list, newestFirst = replayContainerList(raw)
	if type(list) == "table" then
		if newestFirst then
			-- Legacy container flagged newest-first: append oldest→newest so
			-- state.records keeps the canonical oldest→newest order.
			for i = #list, 1, -1 do
				local rec = Replay.Validate(list[i])
				if rec then state.records[#state.records + 1] = rec end
			end
		else
			for i = 1, #list do
				local rec = Replay.Validate(list[i])
				if rec then state.records[#state.records + 1] = rec end
			end
		end
		while #state.records > Replay.MAX_RECORDS do table.remove(state.records, 1) end
	end
	db.play.replays = state
	return state
end

function Replay.Add(db, record, stageExists)
	local rec = Replay.Validate(record, stageExists)
	if not rec then return nil end
	local state = Replay.Ensure(db)
	state.records[#state.records + 1] = rec
	while #state.records > Replay.MAX_RECORDS do table.remove(state.records, 1) end
	return rec
end

function Replay.List(db)
	return Replay.Ensure(db).records
end

-- index 1 = newest record.
function Replay.Get(db, index)
	local records = Replay.Ensure(db).records
	if #records == 0 then return nil end
	index = floor(tonumber(index) or 1)
	if index < 1 or index > #records then return nil end
	return records[#records - index + 1]
end

function Replay.GetLatest(db)
	local records = Replay.Ensure(db).records
	return records[#records]
end

-- Rename a recorded slot by newest-first index (1 = newest, same index used
-- by the panel and commands). Returns the updated record or nil on bad index.
function Replay.Rename(db, index, name)
	local state = Replay.Ensure(db)
	local records = state.records
	index = floor(tonumber(index) or 0)
	if index < 1 or index > #records then return nil end
	local rec = records[#records - index + 1]
	rec.name = Replay.NormalizeName(name)
	return rec
end

-- Delete one recorded slot by newest-first index. Returns the removed record
-- or nil on bad index. Other slots keep their relative order/names.
function Replay.Remove(db, index)
	local state = Replay.Ensure(db)
	local records = state.records
	index = floor(tonumber(index) or 0)
	if index < 1 or index > #records then return nil end
	return table.remove(records, #records - index + 1)
end

function Replay.Clear(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then db = dataDB() end
	if type(db.play) ~= "table" then db.play = {} end
	db.play.replays = { version = Replay.VERSION, records = {} }
	return db.play.replays
end

function Replay.StageName(rec)
	local stage = floor(tonumber(rec and rec.stage) or 1)
	local diff = floor(tonumber(rec and rec.difficulty) or 1)
	if stage >= 7 then diff = 4 end
	return DIFF_NAMES[diff] or "Normal"
end

function Replay.ShotName(rec)
	local char = floor(tonumber(rec and rec.character) or 0)
	local shot = floor(tonumber(rec and rec.shot) or 0)
	local idx = char * 2 + shot
	if idx < 0 or idx > 3 then idx = 0 end
	return SHOT_NAMES[idx + 1]
end

function Replay.FormatScore(n)
	if T.Scores and T.Scores.FormatScore then return T.Scores.FormatScore(n) end
	return tostring(math.floor(tonumber(n) or 0))
end

function Replay.Describe(rec)
	if type(rec) ~= "table" then return "No replay." end
	local reason = REASON_LABELS[rec.reason] or "Unknown"
	local text = string.format("Stage %d - %s - %s - seed %d - %d ticks - %s - score %s%s",
		floor(tonumber(rec.stage) or 1), Replay.StageName(rec), Replay.ShotName(rec),
		floor(tonumber(rec.seed) or 0), floor(tonumber(rec.ticks) or 0),
		reason, Replay.FormatScore(rec.score or 0),
		rec.practice and " (Practice)" or "")
	local name = Replay.NormalizeName(rec.name)
	if name ~= "" then return "[" .. name .. "] " .. text end
	return text
end

return Replay
