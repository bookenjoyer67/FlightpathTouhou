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
Replay.COMPACT_VERSION = 3
Replay.MAX_RECORDS = 5
Replay.MAX_TICKS = 2000000
Replay.MAX_RUNS = 250000
Replay.MAX_ADVANCES = 20000
Replay.MAX_SCORE = 1e12
Replay.MAX_NAME = 24
Replay.MAX_COMPACT_NAME = 64

-- Portable text export/import (1.1.0): a single FPTR1 line wrapping the
-- existing compact replay payload with a 32-bit FNV-1a checksum and the
-- local savedAt timestamp. Rejects oversized text before decoding.
Replay.EXPORT_PREFIX = "FPTR1:"
Replay.MAX_EXPORT_LENGTH = 65535
Replay.MAX_EXPORT_PAYLOAD = 49152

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
local REASON_ORDER = { "clear", "gameover", "closed", "stopped", "unknown" }
local REASON_CODES = {}
for i = 1, #REASON_ORDER do REASON_CODES[REASON_ORDER[i]] = i - 1 end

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
	local campaign = meta.campaign == true
	local seed = floor(tonumber(meta.seed) or 0) % 65536
	local seeds = nil
	if campaign then
		seeds = {}
		if type(meta.seeds) == "table" and #meta.seeds > 0 then
			for i = 1, #meta.seeds do seeds[i] = floor(tonumber(meta.seeds[i]) or 0) % 65536 end
		else
			seeds[1] = seed
		end
	end
	return {
		stage = floor(tonumber(meta.stage) or 1),
		difficulty = floor(tonumber(meta.difficulty) or 1),
		character = floor(tonumber(meta.character) or 0),
		shot = floor(tonumber(meta.shot) or 0),
		seed = seed,
		practice = meta.practice == true,
		campaign = campaign,
		seeds = seeds,
		continues = floor(tonumber(meta.continues) or 0),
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
	if type(raw.state) ~= "table" or not (T.Checkpoint and T.Checkpoint.Validate) then
		return nil
	end
	local state = T.Checkpoint.Validate(raw.state, meta, stageExists)
	if not state then return nil end
	out.state = state
	return out
end

-- Validate and normalize a replay record. Returns a fresh plain-data table
-- (unknown fields dropped) or nil on failure.
function Replay.Validate(raw, stageExists)
	if type(raw) ~= "table" then return nil, "not a table" end
	if not isPlainData(raw) then return nil, "not plain data" end
	local version = raw.version
	if not isInt(version) or version ~= Replay.VERSION then
		return nil, "unsupported replay version"
	end
	local r = raw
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
	local continues = r.continues
	if continues == nil then continues = 0 end
	if not isInt(continues) or continues < 0 or continues > 99 then return nil, "invalid continues" end
	if r.campaign ~= nil and type(r.campaign) ~= "boolean" then return nil, "invalid campaign flag" end
	local campaign = r.campaign == true
	-- Campaign + practice is a valid unranked run (and may continue like any
	-- practice run); a ranked campaign run can never be continued.
	if campaign and continues > 0 and not practice then
		return nil, "campaign replay cannot be continued"
	end
	local seeds = nil
	if campaign then
		if stage > 6 then return nil, "invalid campaign stage" end
		if difficulty == 4 then return nil, "invalid campaign difficulty" end
		if type(r.seeds) ~= "table" then return nil, "missing campaign seeds" end
		local count = #r.seeds
		if count < 1 or count > 6 or stage + count - 1 > 6 then
			return nil, "invalid campaign seed count"
		end
		seeds = {}
		for i = 1, count do
			local seed = r.seeds[i]
			if not isInt(seed) or seed < 0 or seed > 65535 then return nil, "invalid campaign seed" end
			seeds[i] = seed
		end
		if seeds[1] ~= seed then return nil, "campaign seed mismatch" end
	end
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
	-- Slot name metadata is required in current records; blank means unnamed.
	if type(r.name) ~= "string" then return nil, "invalid name" end
	local name = Replay.NormalizeName(r.name)

	local out = {
		version = Replay.VERSION,
		stage = stage,
		difficulty = difficulty,
		character = character,
		shot = shot,
		seed = seed,
		practice = practice,
		continues = continues,
		name = name,
		ticks = ticks,
		runs = runs,
		advances = advances,
		score = floor(score),
		reason = reason,
		savedAt = savedAt,
	}
	if campaign then
		out.campaign = true
		out.seeds = seeds
	end
	if restore then out.restore = restore end
	return out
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
		campaign = rec.campaign == true,
		seeds = rec.campaign == true and rec.seeds or nil,
		continues = meta.continues ~= nil and meta.continues or rec.continues,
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

------------------------------------------------------------------------ compact wire encoding
-- Compact ASCII transport form for replay export/import and leaderboard
-- replay verification.
-- v3 (current, emitted only): same 2-byte metadata header (stage/difficulty/
-- character/shot + reason/practice/name/continues/campaign/restore flags),
-- 16-bit seed, varint ticks/score/continues, compact campaign seed tail
-- (first seed already in the header), optional name, optional restore
-- snapshot (score/health bytes + a compact interned binary encoding of the
-- checkpoint state), then an adaptive bitstream for input runs: 3-bit
-- single-button XOR mask tokens (escape for multi-button/zero changes) and
-- either variable-parameter Rice delta ticks or second-order zigzag deltas
-- (whichever is smaller for the record). Dialogue advances keep the v2
-- second-order zigzag bitstream. Wrapped in a URL-safe base64 alphabet;
-- savedAt is local-only metadata and decodes as 0 in compact form.
-- DecodeCompact still accepts stored v1 payloads (LEB128 delta*128+mask
-- runs) and v2 payloads (7-bit masks + adaptive tags with no restore state).
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local B64VAL = {}
for i = 1, #B64 do B64VAL[B64:sub(i, i)] = i - 1 end

local POW2 = {}
for i = 0, 40 do POW2[i] = 2 ^ i end

local function b64encode(bytes)
	local out = {}
	local i = 1
	local len = #bytes
	while i <= len do
		local a = string.byte(bytes, i) or 0
		local b = string.byte(bytes, i + 1)
		local c = string.byte(bytes, i + 2)
		local c1 = floor(a / 4)
		local c2 = (a % 4) * 16 + floor((b or 0) / 16)
		out[#out + 1] = B64:sub(c1 + 1, c1 + 1)
		out[#out + 1] = B64:sub(c2 + 1, c2 + 1)
		if b then
			local c3 = (b % 16) * 4 + floor((c or 0) / 64)
			out[#out + 1] = B64:sub(c3 + 1, c3 + 1)
		end
		if c then
			local c4 = c % 64
			out[#out + 1] = B64:sub(c4 + 1, c4 + 1)
		end
		i = i + 3
	end
	return table.concat(out)
end

local function b64decode(text)
	if type(text) ~= "string" then return nil end
	local len = #text
	if len == 0 or len % 4 == 1 then return nil end
	local vals = {}
	for i = 1, len do
		local v = B64VAL[text:sub(i, i)]
		if v == nil then return nil end
		vals[i] = v
	end
	local out = {}
	local i = 1
	while i <= len do
		local v1 = vals[i]
		local v2 = vals[i + 1]
		if v1 == nil or v2 == nil then return nil end
		local v3 = vals[i + 2]
		local v4 = vals[i + 3]
		out[#out + 1] = string.char(v1 * 4 + floor(v2 / 16))
		if v3 then
			out[#out + 1] = string.char((v2 % 16) * 16 + floor(v3 / 4))
			if v4 then
				out[#out + 1] = string.char((v3 % 4) * 64 + v4)
			elseif v3 % 4 ~= 0 then
				return nil
			end
		elseif v2 % 16 ~= 0 then
			return nil
		end
		i = i + 4
	end
	return table.concat(out)
end

-- Decode the first byte (version) from the first two base64 digits.
function Replay.CompactVersion(text)
	if type(text) ~= "string" or #text < 2 or #text % 4 == 1 then return nil end
	local v1 = B64VAL[text:sub(1, 1)]
	local v2 = B64VAL[text:sub(2, 2)]
	if v1 == nil or v2 == nil then return nil end
	return v1 * 4 + floor(v2 / 16)
end

local function writeVarint(buf, n)
	n = floor(tonumber(n) or 0)
	if n < 0 then n = 0 end
	repeat
		local b = n % 128
		n = floor(n / 128)
		if n > 0 then b = b + 128 end
		buf[#buf + 1] = string.char(b)
	until n == 0
end

local function readVarint(bytes, pos)
	local value, mult = 0, 1
	for _ = 1, 8 do
		if pos > #bytes then return nil, pos end
		local b = string.byte(bytes, pos)
		pos = pos + 1
		value = value + (b % 128) * mult
		if b < 128 then return value, pos end
		mult = mult * 128
		if mult > 281474976710656 then return nil, pos end
	end
	return nil, pos
end

local function newBitWriter()
	return { parts = {}, acc = 0, nbits = 0 }
end

local function bwWrite(w, value, count)
	w.acc = w.acc + value * POW2[w.nbits]
	w.nbits = w.nbits + count
	while w.nbits >= 8 do
		w.parts[#w.parts + 1] = string.char(w.acc % 256)
		w.acc = floor(w.acc / 256)
		w.nbits = w.nbits - 8
	end
end

local function bwFinish(w)
	if w.nbits > 0 then
		w.parts[#w.parts + 1] = string.char(w.acc)
		w.acc, w.nbits = 0, 0
	end
	return table.concat(w.parts)
end

local function brRead(r, count)
	while r.nbits < count do
		if r.pos > #r.bytes then return nil end
		local b = string.byte(r.bytes, r.pos)
		r.pos = r.pos + 1
		r.acc = r.acc + b * POW2[r.nbits]
		r.nbits = r.nbits + 8
	end
	local v = r.acc % POW2[count]
	r.acc = floor(r.acc / POW2[count])
	r.nbits = r.nbits - count
	return v
end

-- Discard zero padding bits to the next byte boundary; false on non-zero pad.
local function brAlign(r)
	if r.nbits > 0 then
		if r.acc ~= 0 then return false end
		r.acc, r.nbits = 0, 0
	end
	return true
end

local function writeZigzag(w, z)
	if z == 0 then
		bwWrite(w, 0, 2)
	elseif z <= 32 then
		bwWrite(w, 1 + (z - 1) * 4, 7)
	elseif z <= 544 then
		bwWrite(w, 2 + (z - 33) * 4, 11)
	else
		bwWrite(w, 3 + (z - 545) * 4, 24)
	end
end

local function readZigzag(r)
	local pre = brRead(r, 2)
	if pre == nil then return nil end
	if pre == 0 then return 0 end
	if pre == 1 then
		local v = brRead(r, 5)
		if v == nil then return nil end
		return 1 + v
	elseif pre == 2 then
		local v = brRead(r, 9)
		if v == nil then return nil end
		return 33 + v
	end
	local v = brRead(r, 22)
	if v == nil then return nil end
	return 545 + v
end

local function zigzagEncodeSigned(v)
	if v >= 0 then return v * 2 end
	return -v * 2 - 1
end

local function zigzagDecodeSigned(z)
	if z % 2 == 0 then return z / 2 end
	return -(z + 1) / 2
end

-- ------------------------------------------------------------ v3 state encoding
-- Generic compact binary encoding for plain-data checkpoint state (numbers,
-- booleans, strings with dynamic interning, arrays and maps). Floats use
-- IEEE-754 double little-endian bytes via pure Lua arithmetic so values
-- round-trip exactly without string.pack.
local SMALL_INT_BASE = 7
local SMALL_INT_MAX_Z = 248

local function xor7(a, b)
	local r, bit = 0, 1
	for _ = 1, 7 do
		local aa, bb = a % 2, b % 2
		if aa ~= bb then r = r + bit end
		a = (a - aa) / 2
		b = (b - bb) / 2
		bit = bit * 2
	end
	return r
end
local SINGLE_BIT_INDEX = { [1] = 0, [2] = 1, [4] = 2, [8] = 3, [16] = 4, [32] = 5, [64] = 6 }

local function doubleToBytes(n)
	if n == 0 then return "\0\0\0\0\0\0\0\0" end
	local neg = n < 0
	local a = neg and -n or n
	local m, e = math.frexp(a)
	local exp = e - 1 + 1023
	local frac
	if exp <= 0 then
		exp = 0
		frac = floor(a * (2 ^ 1022) * 4503599627370496)
	else
		frac = floor((m * 2 - 1) * 4503599627370496)
	end
	local low = frac % 4294967296
	local high = floor(frac / 4294967296) + exp * 1048576 + (neg and 2147483648 or 0)
	local bytes = {}
	for i = 1, 4 do
		bytes[i] = string.char(low % 256)
		low = floor(low / 256)
	end
	for i = 5, 8 do
		bytes[i] = string.char(high % 256)
		high = floor(high / 256)
	end
	return table.concat(bytes)
end

local function bytesToDouble(bytes, pos)
	if pos + 7 > #bytes then return nil end
	local b1, b2, b3, b4, b5, b6, b7, b8 = string.byte(bytes, pos, pos + 7)
	local low = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	local high = b5 + b6 * 256 + b7 * 65536 + b8 * 16777216
	local neg = high >= 2147483648
	if neg then high = high - 2147483648 end
	local exp = floor(high / 1048576)
	local fracHigh = high % 1048576
	local frac = fracHigh * 4294967296 + low
	local v
	if exp == 0 then
		if frac == 0 then v = 0
		else v = frac * 4.9406564584124654e-324 end
	else
		if math.ldexp then
			v = math.ldexp(1 + frac / 4503599627370496, exp - 1023)
		else
			v = (1 + frac / 4503599627370496) * (2 ^ (exp - 1023))
		end
	end
	if neg then v = -v end
	return v, pos + 8
end

local function writeStateString(buf, strings, strMap, s)
	local idx = strMap[s]
	if idx then
		writeVarint(buf, idx)
	else
		idx = #strings + 1
		strings[idx] = s
		strMap[s] = idx
		writeVarint(buf, 0)
		writeVarint(buf, #s)
		buf[#buf + 1] = s
	end
end

local function encodeStateValue(buf, v, strings, strMap)
	local t = type(v)
	if t == "boolean" then
		buf[#buf + 1] = v and "\1" or "\0"
	elseif t == "string" then
		buf[#buf + 1] = "\2"
		writeStateString(buf, strings, strMap, v)
	elseif t == "number" then
		if v == floor(v) and v == v and v ~= math.huge and v ~= -math.huge
			and math.abs(v) <= 2251799813685248 then
			local z = zigzagEncodeSigned(v)
			if z <= SMALL_INT_MAX_Z then
				buf[#buf + 1] = string.char(SMALL_INT_BASE + z)
			else
				buf[#buf + 1] = "\3"
				writeVarint(buf, z)
			end
		else
			buf[#buf + 1] = "\4"
			buf[#buf + 1] = doubleToBytes(v)
		end
	elseif t == "table" then
		local count, maxKey, isArray = 0, 0, true
		for k in pairs(v) do
			count = count + 1
			if isArray then
				if type(k) == "number" and k == floor(k) and k >= 1 then
					if k > maxKey then maxKey = k end
				else
					isArray = false
				end
			end
		end
		if isArray and maxKey == count then
			buf[#buf + 1] = "\5"
			writeVarint(buf, count)
			for i = 1, count do
				encodeStateValue(buf, v[i], strings, strMap)
			end
		else
			local keys = {}
			for k in pairs(v) do keys[#keys + 1] = k end
			table.sort(keys, function(a, b)
				local ta, tb = type(a), type(b)
				if ta ~= tb then return ta == "number" end
				return a < b
			end)
			buf[#buf + 1] = "\6"
			writeVarint(buf, count)
			for i = 1, #keys do
				local k = keys[i]
				encodeStateValue(buf, k, strings, strMap)
				encodeStateValue(buf, v[k], strings, strMap)
			end
		end
	else
		error("compact replay: unsupported state value " .. t)
	end
end

local function readStateString(r)
	local tok, pos = readVarint(r.bytes, r.pos)
	if not tok then return nil end
	r.pos = pos
	if tok == 0 then
		local len
		len, pos = readVarint(r.bytes, r.pos)
		if not len or r.pos + len - 1 > #r.bytes then return nil end
		r.pos = pos
		local s = r.bytes:sub(r.pos, r.pos + len - 1)
		r.pos = r.pos + len
		r.strings[#r.strings + 1] = s
		return s
	end
	return r.strings[tok]
end

local function readStateValue(r, depth)
	if depth > 32 then return nil end
	if r.pos > #r.bytes then return nil end
	local code = string.byte(r.bytes, r.pos)
	r.pos = r.pos + 1
	if code == 0 then return false end
	if code == 1 then return true end
	if code == 2 then return readStateString(r) end
	if code == 3 then
		local z, pos = readVarint(r.bytes, r.pos)
		if not z then return nil end
		r.pos = pos
		return zigzagDecodeSigned(z)
	end
	if code == 4 then
		local v, pos = bytesToDouble(r.bytes, r.pos)
		if v == nil then return nil end
		r.pos = pos
		return v
	end
	if code == 5 then
		local count, pos = readVarint(r.bytes, r.pos)
		if not count or count > #r.bytes - r.pos + 1 then return nil end
		r.pos = pos
		local out = {}
		for i = 1, count do
			local v = readStateValue(r, depth + 1)
			if v == nil then return nil end
			out[i] = v
		end
		return out
	end
	if code == 6 then
		local count, pos = readVarint(r.bytes, r.pos)
		if not count or count > floor((#r.bytes - r.pos + 1) / 2) then return nil end
		r.pos = pos
		local out = {}
		for _ = 1, count do
			local k = readStateValue(r, depth + 1)
			if type(k) ~= "string" and type(k) ~= "number" then return nil end
			local v = readStateValue(r, depth + 1)
			if v == nil then return nil end
			out[k] = v
		end
		return out
	end
	return zigzagDecodeSigned(code - SMALL_INT_BASE)
end

local function zigzagBitCost(d2)
	local z = zigzagEncodeSigned(d2)
	if z == 0 then return 2 end
	if z <= 32 then return 7 end
	if z <= 544 then return 11 end
	return 24
end

local function riceBits(delta, k)
	local v = delta - 1
	local q = floor(v / POW2[k])
	if q < 31 then return q + 1 + k end
	return 32 + 21
end

local function writeRice(w, delta, k)
	local v = delta - 1
	local q = floor(v / POW2[k])
	if q < 31 then
		for _ = 1, q do bwWrite(w, 1, 1) end
		bwWrite(w, 0, 1)
		if k > 0 then bwWrite(w, v - q * POW2[k], k) end
	else
		for _ = 1, 31 do bwWrite(w, 1, 1) end
		bwWrite(w, 1, 1)
		bwWrite(w, v, 21)
	end
end

local function readRice(r, k)
	local q = 0
	while q < 31 do
		local bit = brRead(r, 1)
		if bit == nil then return nil end
		if bit == 0 then break end
		q = q + 1
	end
	if q == 31 then
		local marker = brRead(r, 1)
		if marker ~= 1 then return nil end
		local v = brRead(r, 21)
		if v == nil then return nil end
		return v + 1
	end
	local rem = 0
	if k > 0 then
		rem = brRead(r, k)
		if rem == nil then return nil end
	end
	return q * POW2[k] + rem + 1
end

local function writeMaskToken(w, prevMask, mask)
	local xo = xor7(prevMask, mask)
	local idx = SINGLE_BIT_INDEX[xo]
	if idx then
		bwWrite(w, idx, 3)
	else
		bwWrite(w, 7, 3)
		bwWrite(w, xo, 7)
	end
end

local function readMaskToken(r, prevMask)
	local sym = brRead(r, 3)
	if sym == nil then return nil end
	local xo
	if sym < 7 then
		xo = POW2[sym]
	else
		xo = brRead(r, 7)
		if xo == nil then return nil end
	end
	return xor7(prevMask, xo)
end

-- Encode a validated replay record into compact ASCII (v3; no chunking/
-- checksum; the leaderboard transport adds those). Returns text or nil, err.
function Replay.EncodeCompact(record, stageExists)
	local rec = Replay.Validate(record, stageExists)
	if not rec then return nil, "invalid replay" end
	local buf = {}
	buf[#buf + 1] = string.char(Replay.COMPACT_VERSION)
	local meta1 = (rec.stage - 1) + rec.difficulty * 8 + rec.character * 64 + rec.shot * 128
	buf[#buf + 1] = string.char(meta1)
	local name = rec.name or ""
	local hasName = #name > 0
	local reasonCode = REASON_CODES[rec.reason]
	if reasonCode == nil then reasonCode = #REASON_ORDER - 1 end
	local continues = floor(tonumber(rec.continues) or 0)
	local hasContinues = continues > 0
	local campaign = rec.campaign == true
	local restore = rec.restore
	local hasRestore = restore ~= nil
	local meta2 = reasonCode + (rec.practice and 8 or 0) + (hasName and 16 or 0)
		+ (hasContinues and 32 or 0) + (campaign and 64 or 0) + (hasRestore and 128 or 0)
	buf[#buf + 1] = string.char(meta2)
	buf[#buf + 1] = string.char(floor(rec.seed / 256) % 256, rec.seed % 256)
	writeVarint(buf, rec.ticks)
	writeVarint(buf, floor(tonumber(rec.score) or 0))
	if hasContinues then writeVarint(buf, continues) end
	if campaign then
		local seeds = rec.seeds or {}
		writeVarint(buf, #seeds)
		for i = 2, #seeds do
			buf[#buf + 1] = string.char(floor(seeds[i] / 256) % 256, seeds[i] % 256)
		end
	end
	if hasName then
		writeVarint(buf, #name)
		buf[#buf + 1] = name
	end
	if hasRestore then
		writeVarint(buf, floor(tonumber(restore.score) or 0))
		local b1 = (restore.lives - 1) + restore.bombs * 16
		buf[#buf + 1] = string.char(b1, restore.power)
		local sbuf = {}
		encodeStateValue(sbuf, restore.state, {}, {})
		local sbytes = table.concat(sbuf)
		writeVarint(buf, #sbytes)
		buf[#buf + 1] = sbytes
	end
	local runs = rec.runs or {}
	writeVarint(buf, #runs)
	-- Pick the smaller of direct adaptive Rice deltas or second-order
	-- zigzag deltas for the whole run list. Ties prefer Rice.
	local maskCost = 0
	local prevMask = 0
	for i = 1, #runs do
		local r = runs[i]
		local xo = xor7(prevMask, r.m)
		maskCost = maskCost + (SINGLE_BIT_INDEX[xo] and 3 or 10)
		prevMask = r.m
	end
	local bestK, bestRice = 0, nil
	for k = 0, 7 do
		local cost = 3
		local prevT = -1
		for i = 1, #runs do
			local delta = runs[i].t - prevT
			cost = cost + riceBits(delta, k)
			prevT = runs[i].t
		end
		if bestRice == nil or cost < bestRice then bestRice = cost; bestK = k end
	end
	local zigCost = 0
	local prevT, prevDelta = -1, 1
	for i = 1, #runs do
		local delta = runs[i].t - prevT
		local d2 = delta - prevDelta
		zigCost = zigCost + zigzagBitCost(d2)
		prevT, prevDelta = runs[i].t, delta
	end
	local direct = bestRice <= zigCost
	local bw = newBitWriter()
	if direct then
		bwWrite(bw, 0, 1)
		bwWrite(bw, bestK, 3)
	else
		bwWrite(bw, 1, 1)
	end
	prevMask = 0
	prevT, prevDelta = -1, 1
	for i = 1, #runs do
		local r = runs[i]
		writeMaskToken(bw, prevMask, r.m)
		local delta = r.t - prevT
		if direct then
			writeRice(bw, delta, bestK)
		else
			local d2 = delta - prevDelta
			writeZigzag(bw, zigzagEncodeSigned(d2))
			prevDelta = delta
		end
		prevMask = r.m
		prevT = r.t
	end
	buf[#buf + 1] = bwFinish(bw)
	local advances = rec.advances or {}
	writeVarint(buf, #advances)
	local bw2 = newBitWriter()
	prevT, prevDelta = 0, 0
	for i = 1, #advances do
		local t = advances[i]
		local delta = t - prevT
		local d2 = delta - prevDelta
		writeZigzag(bw2, zigzagEncodeSigned(d2))
		prevT, prevDelta = t, delta
	end
	buf[#buf + 1] = bwFinish(bw2)
	return b64encode(table.concat(buf))
end

local function decodeV1Bytes(bytes)
	local pos = 2
	local function nextVar()
		local v
		v, pos = readVarint(bytes, pos)
		return v
	end
	local stage = nextVar()
	local difficulty = nextVar()
	local character = nextVar()
	local shot = nextVar()
	local seed = nextVar()
	local ticks = nextVar()
	local score = nextVar()
	local savedAt = nextVar()
	if not stage or not difficulty or not character or not shot or not seed
		or not ticks or not score or not savedAt then
		return nil, "truncated replay header"
	end
	if pos > #bytes then return nil, "truncated replay flags" end
	local flags = string.byte(bytes, pos)
	pos = pos + 1
	local practice = (flags % 2) == 1
	local reasonCode = floor(flags / 2)
	if reasonCode < 0 or reasonCode >= #REASON_ORDER then return nil, "invalid replay reason" end
	local nameLen = nextVar()
	if not nameLen or nameLen > Replay.MAX_COMPACT_NAME or pos + nameLen - 1 > #bytes then
		return nil, "invalid replay name"
	end
	local name = ""
	if nameLen > 0 then
		name = bytes:sub(pos, pos + nameLen - 1)
		pos = pos + nameLen
	end
	if not ticks or ticks < 1 or ticks > Replay.MAX_TICKS then return nil, "invalid replay ticks" end
	local runCount = nextVar()
	if not runCount or runCount < 1 or runCount > Replay.MAX_RUNS then
		return nil, "invalid replay run count"
	end
	local runs = {}
	local prevT = 0
	for i = 1, runCount do
		local v = nextVar()
		if not v then return nil, "truncated replay runs" end
		local delta = floor(v / 128)
		local mask = v % 128
		local t = prevT + delta
		if t < 0 or t >= ticks then return nil, "invalid replay run tick" end
		if i > 1 and t <= prevT then return nil, "replay runs not increasing" end
		prevT = t
		runs[i] = { t = t, m = mask }
	end
	local advCount = nextVar()
	if not advCount or advCount < 0 or advCount > Replay.MAX_ADVANCES then
		return nil, "invalid replay advance count"
	end
	local advances = {}
	local prevA = 0
	for i = 1, advCount do
		local delta = nextVar()
		if not delta then return nil, "truncated replay advances" end
		local t = prevA + delta
		if t < 0 or t > ticks then return nil, "invalid replay advance tick" end
		if i > 1 and t <= prevA then return nil, "replay advances not increasing" end
		prevA = t
		advances[i] = t
	end
	if pos <= #bytes then return nil, "trailing replay bytes" end
	local raw = {
		version = Replay.VERSION,
		stage = stage, difficulty = difficulty, character = character, shot = shot,
		seed = seed, practice = practice, name = name, ticks = ticks,
		runs = runs, advances = advances, score = score,
		reason = REASON_ORDER[reasonCode + 1], savedAt = savedAt,
	}
	local rec, err = Replay.Validate(raw, stageExists)
	if not rec then return nil, err or "invalid replay" end
	return rec
end

local function decodeV2Bytes(bytes, stageExists)
	if #bytes < 5 then return nil, "truncated replay header" end
	local meta1 = string.byte(bytes, 2)
	local meta2 = string.byte(bytes, 3)
	local stage = (meta1 % 8) + 1
	local difficulty = floor(meta1 / 8) % 8
	local character = floor(meta1 / 64) % 2
	local shot = floor(meta1 / 128)
	if difficulty > 4 then return nil, "invalid replay difficulty" end
	local reasonCode = meta2 % 8
	if reasonCode >= #REASON_ORDER then return nil, "invalid replay reason" end
	local practice = floor(meta2 / 8) % 2 == 1
	local hasName = floor(meta2 / 16) % 2 == 1
	local hasContinues = floor(meta2 / 32) % 2 == 1
	local campaign = floor(meta2 / 64) % 2 == 1
	if floor(meta2 / 128) ~= 0 then return nil, "invalid replay flags" end
	local seed = string.byte(bytes, 4) * 256 + string.byte(bytes, 5)
	local pos = 6
	local ticks
	ticks, pos = readVarint(bytes, pos)
	if not ticks or ticks < 1 or ticks > Replay.MAX_TICKS then return nil, "invalid replay ticks" end
	local score
	score, pos = readVarint(bytes, pos)
	if not score then return nil, "truncated replay score" end
	local continues = 0
	if hasContinues then
		continues, pos = readVarint(bytes, pos)
		if not continues or continues < 1 or continues > 99 then return nil, "invalid replay continues" end
	end
	local seeds = nil
	if campaign then
		local count
		count, pos = readVarint(bytes, pos)
		if not count or count < 1 or count > 6 then return nil, "invalid campaign seed count" end
		seeds = {}
		for i = 1, count do
			local s
			s, pos = readVarint(bytes, pos)
			if not s or s > 65535 then return nil, "invalid campaign seed" end
			seeds[i] = s
		end
		if seeds[1] ~= seed then return nil, "campaign seed mismatch" end
	end
	local name = ""
	if hasName then
		local nameLen
		nameLen, pos = readVarint(bytes, pos)
		if not nameLen or nameLen < 1 or nameLen > Replay.MAX_COMPACT_NAME
			or pos + nameLen - 1 > #bytes then
			return nil, "invalid replay name"
		end
		name = bytes:sub(pos, pos + nameLen - 1)
		pos = pos + nameLen
	end
	local runCount
	runCount, pos = readVarint(bytes, pos)
	if not runCount or runCount < 1 or runCount > Replay.MAX_RUNS then
		return nil, "invalid replay run count"
	end
	local br = { bytes = bytes, pos = pos, acc = 0, nbits = 0 }
	local runs = {}
	local prevT, prevDelta = 0, 0
	for i = 1, runCount do
		local mask = brRead(br, 7)
		local z = readZigzag(br)
		if mask == nil or z == nil then return nil, "truncated replay runs" end
		local d2 = zigzagDecodeSigned(z)
		local delta = prevDelta + d2
		if delta < 0 then return nil, "invalid replay run delta" end
		local t = prevT + delta
		if t < 0 or t >= ticks then return nil, "invalid replay run tick" end
		if i > 1 and t <= prevT then return nil, "replay runs not increasing" end
		runs[i] = { t = t, m = mask }
		prevT, prevDelta = t, delta
	end
	if not brAlign(br) then return nil, "invalid replay padding" end
	pos = br.pos
	local advCount
	advCount, pos = readVarint(bytes, pos)
	if not advCount or advCount < 0 or advCount > Replay.MAX_ADVANCES then
		return nil, "invalid replay advance count"
	end
	local br2 = { bytes = bytes, pos = pos, acc = 0, nbits = 0 }
	local advances = {}
	prevT, prevDelta = 0, 0
	for i = 1, advCount do
		local z = readZigzag(br2)
		if z == nil then return nil, "truncated replay advances" end
		local d2 = zigzagDecodeSigned(z)
		local delta = prevDelta + d2
		if delta < 0 then return nil, "invalid replay advance delta" end
		local t = prevT + delta
		if t < 0 or t > ticks then return nil, "invalid replay advance tick" end
		if i > 1 and t <= prevT then return nil, "replay advances not increasing" end
		advances[i] = t
		prevT, prevDelta = t, delta
	end
	if not brAlign(br2) then return nil, "invalid replay padding" end
	if br2.pos - 1 ~= #bytes then return nil, "trailing replay bytes" end
	local raw = {
		version = Replay.VERSION,
		stage = stage, difficulty = difficulty, character = character, shot = shot,
		seed = seed, practice = practice, continues = continues,
		campaign = campaign, seeds = seeds, name = name, ticks = ticks,
		runs = runs, advances = advances, score = score,
		reason = REASON_ORDER[reasonCode + 1], savedAt = 0,
	}
	local rec, err = Replay.Validate(raw, stageExists)
	if not rec then return nil, err or "invalid replay" end
	return rec
end

local function decodeV3Bytes(bytes, stageExists)
	if #bytes < 5 then return nil, "truncated replay header" end
	local meta1 = string.byte(bytes, 2)
	local meta2 = string.byte(bytes, 3)
	local stage = (meta1 % 8) + 1
	local difficulty = floor(meta1 / 8) % 8
	local character = floor(meta1 / 64) % 2
	local shot = floor(meta1 / 128)
	if difficulty > 4 then return nil, "invalid replay difficulty" end
	local reasonCode = meta2 % 8
	if reasonCode >= #REASON_ORDER then return nil, "invalid replay reason" end
	local practice = floor(meta2 / 8) % 2 == 1
	local hasName = floor(meta2 / 16) % 2 == 1
	local hasContinues = floor(meta2 / 32) % 2 == 1
	local campaign = floor(meta2 / 64) % 2 == 1
	local hasRestore = floor(meta2 / 128) % 2 == 1
	local seed = string.byte(bytes, 4) * 256 + string.byte(bytes, 5)
	local pos = 6
	local ticks
	ticks, pos = readVarint(bytes, pos)
	if not ticks or ticks < 1 or ticks > Replay.MAX_TICKS then return nil, "invalid replay ticks" end
	local score
	score, pos = readVarint(bytes, pos)
	if not score then return nil, "truncated replay score" end
	local continues = 0
	if hasContinues then
		continues, pos = readVarint(bytes, pos)
		if not continues or continues < 1 or continues > 99 then return nil, "invalid replay continues" end
	end
	local seeds = nil
	if campaign then
		local count
		count, pos = readVarint(bytes, pos)
		if not count or count < 1 or count > 6 then return nil, "invalid campaign seed count" end
		seeds = { seed }
		for i = 2, count do
			if pos + 1 > #bytes then return nil, "truncated campaign seeds" end
			seeds[i] = string.byte(bytes, pos) * 256 + string.byte(bytes, pos + 1)
			pos = pos + 2
		end
	end
	local name = ""
	if hasName then
		local nameLen
		nameLen, pos = readVarint(bytes, pos)
		if not nameLen or nameLen < 1 or nameLen > Replay.MAX_COMPACT_NAME
			or pos + nameLen - 1 > #bytes then
			return nil, "invalid replay name"
		end
		name = bytes:sub(pos, pos + nameLen - 1)
		pos = pos + nameLen
	end
	local restore = nil
	if hasRestore then
		local rscore
		rscore, pos = readVarint(bytes, pos)
		if not rscore or pos + 1 > #bytes then return nil, "truncated restore snapshot" end
		local b1 = string.byte(bytes, pos)
		local b2 = string.byte(bytes, pos + 1)
		pos = pos + 2
		local lives = (b1 % 16) + 1
		local bombs = floor(b1 / 16)
		local power = b2
		if b1 > 136 or lives < 1 or lives > 9 or bombs < 0 or bombs > 8 or power > 128 then
			return nil, "invalid restore snapshot"
		end
		local stateLen
		stateLen, pos = readVarint(bytes, pos)
		if not stateLen or stateLen < 1 or pos + stateLen - 1 > #bytes then
			return nil, "truncated restore state"
		end
		local subbytes = bytes:sub(pos, pos + stateLen - 1)
		pos = pos + stateLen
		local sr = { bytes = subbytes, pos = 1, strings = {} }
		local state = readStateValue(sr, 0)
		if type(state) ~= "table" or sr.pos ~= stateLen + 1 then
			return nil, "invalid restore state"
		end
		restore = { score = rscore, lives = lives, bombs = bombs, power = power, state = state }
	end
	local runCount
	runCount, pos = readVarint(bytes, pos)
	if not runCount or runCount < 1 or runCount > Replay.MAX_RUNS then
		return nil, "invalid replay run count"
	end
	local br = { bytes = bytes, pos = pos, acc = 0, nbits = 0 }
	local mode = brRead(br, 1)
	if mode == nil then return nil, "truncated replay runs" end
	local runs = {}
	local prevMask = 0
	local prevT, prevDelta = -1, 1
	if mode == 0 then
		local k = brRead(br, 3)
		if k == nil or k > 7 then return nil, "invalid replay rice parameter" end
		for i = 1, runCount do
			local mask = readMaskToken(br, prevMask)
			if mask == nil then return nil, "truncated replay runs" end
			local delta = readRice(br, k)
			if delta == nil then return nil, "truncated replay runs" end
			local t = prevT + delta
			if t < 0 or t >= ticks then return nil, "invalid replay run tick" end
			if i > 1 and t <= prevT then return nil, "replay runs not increasing" end
			runs[i] = { t = t, m = mask }
			prevT = t
			prevMask = mask
		end
	else
		for i = 1, runCount do
			local mask = readMaskToken(br, prevMask)
			if mask == nil then return nil, "truncated replay runs" end
			local z = readZigzag(br)
			if z == nil then return nil, "truncated replay runs" end
			local d2 = zigzagDecodeSigned(z)
			local delta = prevDelta + d2
			if delta < 1 then return nil, "invalid replay run delta" end
			local t = prevT + delta
			if t < 0 or t >= ticks then return nil, "invalid replay run tick" end
			if i > 1 and t <= prevT then return nil, "replay runs not increasing" end
			runs[i] = { t = t, m = mask }
			prevT, prevDelta = t, delta
			prevMask = mask
		end
	end
	if not brAlign(br) then return nil, "invalid replay padding" end
	pos = br.pos
	local advCount
	advCount, pos = readVarint(bytes, pos)
	if not advCount or advCount < 0 or advCount > Replay.MAX_ADVANCES then
		return nil, "invalid replay advance count"
	end
	local br2 = { bytes = bytes, pos = pos, acc = 0, nbits = 0 }
	local advances = {}
	prevT, prevDelta = 0, 0
	for i = 1, advCount do
		local z = readZigzag(br2)
		if z == nil then return nil, "truncated replay advances" end
		local d2 = zigzagDecodeSigned(z)
		local delta = prevDelta + d2
		if delta < 0 then return nil, "invalid replay advance delta" end
		local t = prevT + delta
		if t < 0 or t > ticks then return nil, "invalid replay advance tick" end
		if i > 1 and t <= prevT then return nil, "replay advances not increasing" end
		advances[i] = t
		prevT, prevDelta = t, delta
	end
	if not brAlign(br2) then return nil, "invalid replay padding" end
	if br2.pos - 1 ~= #bytes then return nil, "trailing replay bytes" end
	local raw = {
		version = Replay.VERSION,
		stage = stage, difficulty = difficulty, character = character, shot = shot,
		seed = seed, practice = practice, continues = continues,
		campaign = campaign, seeds = seeds, name = name, ticks = ticks,
		runs = runs, advances = advances, score = score,
		reason = REASON_ORDER[reasonCode + 1], savedAt = 0,
	}
	if restore then raw.restore = restore end
	local rec, err = Replay.Validate(raw, stageExists)
	if not rec then return nil, err or "invalid replay" end
	return rec
end

-- Strictly decode compact ASCII back into a validated plain replay record.
-- Accepts stored v1 payloads (for migration/display) and v2/v3 payloads.
function Replay.DecodeCompact(text, stageExists)
	if type(text) ~= "string" or #text == 0 or #text > 65536 then
		return nil, "invalid compact replay"
	end
	local bytes = b64decode(text)
	if not bytes or #bytes < 2 then return nil, "invalid base64" end
	local version = string.byte(bytes, 1)
	if version == 1 then
		return decodeV1Bytes(bytes)
	elseif version == 2 then
		return decodeV2Bytes(bytes, stageExists)
	elseif version == 3 then
		return decodeV3Bytes(bytes, stageExists)
	end
	return nil, "unsupported compact version"
end

-- 32-bit FNV-1a hex checksum (same algorithm as the leaderboard replay
-- transport, implemented locally with exact Lua 5.1 arithmetic so exports
-- do not depend on the leaderboard module being loaded).
local function bxor8(a, b)
	local r, bit = 0, 1
	for _ = 1, 8 do
		local aa, bb = a % 2, b % 2
		if aa ~= bb then r = r + bit end
		a = (a - aa) / 2
		b = (b - bb) / 2
		bit = bit * 2
	end
	return r
end

function Replay.ExportChecksum(text)
	if type(text) ~= "string" then return nil end
	local h = 2166136261
	for i = 1, #text do
		local byte = string.byte(text, i)
		local lo8 = h % 256
		h = h - lo8 + bxor8(lo8, byte)
		local lo = h % 65536
		local hi = floor(h / 65536)
		local p = lo * 16777619
		local q = hi * 16777619 + floor(p / 65536)
		h = (q % 65536) * 65536 + (p % 65536)
	end
	return string.format("%08x", h)
end

local function trimSpace(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Encode a validated replay into one portable text line:
-- FPTR1:<8-hex-fnv1a>:<savedAt>:<compact-v3-base64url>
-- Uses the compact v3 encoder (smaller input encoding and optional restore
-- checkpoint state; oversized lines fail cleanly). Returns line or nil, err.
function Replay.EncodeExport(record, stageExists)
	if type(record) ~= "table" then return nil, "invalid replay" end
	local rec, err = Replay.Validate(record, stageExists)
	if not rec then return nil, err or "invalid replay" end
	local enc, cerr = Replay.EncodeCompact(rec, stageExists)
	if not enc then return nil, cerr or "invalid replay" end
	if #enc > Replay.MAX_EXPORT_PAYLOAD then
		return nil, "export data too long"
	end
	local savedAt = floor(tonumber(rec.savedAt) or 0)
	if savedAt < 0 then savedAt = 0 end
	local base = tostring(savedAt) .. ":" .. enc
	local checksum = Replay.ExportChecksum(base)
	local line = Replay.EXPORT_PREFIX .. checksum .. ":" .. base
	if #line > Replay.MAX_EXPORT_LENGTH then
		return nil, "export data too long"
	end
	return line
end

-- Decode and validate one FPTR1 export line back into a fresh validated
-- replay record (preserving savedAt). Returns record or nil, err.
function Replay.DecodeExport(text, stageExists)
	if type(text) ~= "string" then return nil, "invalid export data" end
	if #text == 0 then return nil, "empty export data" end
	if #text > Replay.MAX_EXPORT_LENGTH then return nil, "export data too long" end
	local line = trimSpace(text)
	local prefix = Replay.EXPORT_PREFIX
	if line:sub(1, #prefix) ~= prefix then
		return nil, "missing FPTR1 prefix"
	end
	local rest = line:sub(#prefix + 1)
	local checksum, savedText, enc = rest:match("^([0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]):(%d+):([A-Za-z0-9_%-]+)$")
	if not checksum or not savedText or not enc then
		return nil, "malformed export line"
	end
	if #enc > Replay.MAX_EXPORT_PAYLOAD then
		return nil, "export data too long"
	end
	local savedAt = tonumber(savedText)
	if not savedAt or not isFinite(savedAt) or savedAt < 0 or savedAt > 1e15 then
		return nil, "invalid export timestamp"
	end
	local base = savedText .. ":" .. enc
	if Replay.ExportChecksum(base) ~= checksum then
		return nil, "export checksum mismatch"
	end
	local rec, err = Replay.DecodeCompact(enc, stageExists)
	if not rec then return nil, err or "invalid replay" end
	rec.savedAt = floor(savedAt)
	return rec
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

-- Validate/rebuild FlightpathTouhouDB.play.replays as plain data. Only the
-- current container shape { version = 1, records = { ... } } is accepted;
-- invalid/future data is dropped or reset.
function Replay.Ensure(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then db = dataDB() end
	if type(db.play) ~= "table" then db.play = {} end
	local raw = db.play.replays
	local state = { version = Replay.VERSION, records = {} }
	if type(raw) == "table"
		and raw.version == Replay.VERSION and type(raw.records) == "table"
		and raw.newestFirst == nil and raw.newest_first == nil and raw.order == nil then
		for i = 1, #raw.records do
			local rec = Replay.Validate(raw.records[i])
			if rec then state.records[#state.records + 1] = rec end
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
	if #state.records >= Replay.MAX_RECORDS then
		local oldest = state.records[1]
		if oldest and T.SaveWarn and T.SaveWarn.WarnCap then
			T.SaveWarn.WarnCap("replay", string.format(
				"replay slots are full (%d/%d): adding a new replay will replace the oldest saved replay in slot %d - %s. Type /reload first to write the current replays to disk before it is overwritten.",
				#state.records, Replay.MAX_RECORDS, #state.records, Replay.Describe(oldest)))
		end
	end
	state.records[#state.records + 1] = rec
	while #state.records > Replay.MAX_RECORDS do table.remove(state.records, 1) end
	if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("replay", "replay") end
	if db == rawget(_G, "FlightpathTouhouDB") and T.Leaderboard and T.Leaderboard.OnReplayAdded then
		pcall(T.Leaderboard.OnReplayAdded, rec)
	end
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
	if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("replay") end
	return rec
end

-- Delete one recorded slot by newest-first index. Returns the removed record
-- or nil on bad index. Other slots keep their relative order/names.
function Replay.Remove(db, index)
	local state = Replay.Ensure(db)
	local records = state.records
	index = floor(tonumber(index) or 0)
	if index < 1 or index > #records then return nil end
	local removed = table.remove(records, #records - index + 1)
	if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("replay") end
	return removed
end

function Replay.Clear(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then db = dataDB() end
	if type(db.play) ~= "table" then db.play = {} end
	db.play.replays = { version = Replay.VERSION, records = {} }
	if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("replay") end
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
	local continues = floor(tonumber(rec.continues) or 0)
	local suffix = (rec.practice and " (Practice)" or "")
		.. ((continues > 0) and (" (Continued" .. ((continues > 1) and (" x" .. tostring(continues)) or "") .. ")") or "")
		.. ((continues > 0) and (" - Continues used: " .. continues) or "")
	local text
	if rec.campaign == true then
		local firstStage = floor(tonumber(rec.stage) or 1)
		local lastStage = firstStage + math.max(1, #(rec.seeds or {})) - 1
		text = string.format("Campaign Stages %d-%d - %s - %s - seed %d - %d ticks - %s - score %s%s",
			firstStage, lastStage, Replay.StageName(rec), Replay.ShotName(rec),
			floor(tonumber(rec.seed) or 0), floor(tonumber(rec.ticks) or 0),
			reason, Replay.FormatScore(rec.score or 0), suffix)
	else
		text = string.format("Stage %d - %s - %s - seed %d - %d ticks - %s - score %s%s",
			floor(tonumber(rec.stage) or 1), Replay.StageName(rec), Replay.ShotName(rec),
			floor(tonumber(rec.seed) or 0), floor(tonumber(rec.ticks) or 0),
			reason, Replay.FormatScore(rec.score or 0), suffix)
	end
	local name = Replay.NormalizeName(rec.name)
	if name ~= "" then return "[" .. name .. "] " .. text end
	return text
end

return Replay
