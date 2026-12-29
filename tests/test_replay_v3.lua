-- 1.2.1: compact v3 replay encoding + raised FPTR1 export caps.
-- Covers v3 encode/decode round-trips (single/multi-button masks, direct
-- Rice and second-order zigzag tick modes, campaign/practice/continues/
-- blank/named records, dialogue advances), legacy v1/v2 decoding, the new
-- 65535-char / 49152-byte FPTR1 limits, and clean rejection of malformed
-- or oversized v3 payloads.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0 })
local T, Replay = env.T, env.T.Replay
H.eq(T.VERSION, "1.2.1", "addon version")
local function stageExists(id) return id >= 1 and id <= 7 end

local function same(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for k, v in pairs(a) do
		if not same(v, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

H.eq(Replay.COMPACT_VERSION, 3, "compact version 3")
H.eq(Replay.MAX_EXPORT_LENGTH, 65535, "FPTR1 line cap 65535")
H.eq(Replay.MAX_EXPORT_PAYLOAD, 49152, "FPTR1 payload cap 49152")
H.eq(Replay.EXPORT_PREFIX, "FPTR1:", "export prefix")

-- ---------------------------------------------------------- legacy decoding
do
	-- Real compact v2 FPTR1 line produced before v3.
	local legacy = "FPTR1:f7a493b9:1790000000:AtEQEjQgusQHC0V4cG9ydCBTbG90AwBAJUERArUm"
	local rec = Replay.DecodeExport(legacy, stageExists)
	H.check(rec ~= nil, "legacy compact v2 FPTR1 line decodes")
	H.eq(rec.stage, 2, "v2 stage")
	H.eq(rec.name, "Export Slot", "v2 name")
	H.eq(#rec.runs, 3, "v2 run count")
	H.eq(rec.runs[2].m, 32, "v2 masks")
	H.eq(#rec.advances, 2, "v2 advances")
	H.eq(rec.savedAt, 1790000000, "v2 savedAt")
	local payload = legacy:match("^FPTR1:[^:]+:[^:]+:(.+)$")
	H.eq(Replay.CompactVersion(payload), 2, "legacy payload detected as v2")
	local upgradable = Replay.EncodeExport(rec, stageExists)
	H.check(upgradable ~= nil, "legacy record re-exports")
	H.eq(Replay.CompactVersion(upgradable:match("^FPTR1:[^:]+:[^:]+:(.+)$")), 3,
		"re-export emits v3")
	H.check(same(Replay.DecodeExport(upgradable, stageExists), rec), "re-export round-trip")
	-- Stored v1 compact payloads still decode.
	local v1 = Replay.DecodeCompact("AQcEAQEAHgEAAAACf4AKAgAd", stageExists)
	H.check(v1 ~= nil, "stored v1 payload still decodes")
	H.eq(v1.stage, 7, "v1 stage")
	H.eq(v1.difficulty, 4, "v1 Extra")
	H.eq(v1.runs[1].m, 127, "v1 mask")
end

-- ---------------------------------------------------------- v3 round-trips
do
	local reasons = { "clear", "gameover", "closed", "stopped", "unknown" }
	local names = { "", "Named", "A B C", string.rep("x", 24) }
	for _, reason in ipairs(reasons) do
		for _, nm in ipairs(names) do
			local rawRuns, t = {}, 0
			local masks = { 0, 32, 34, 35, 127, 64, 0, 1, 3, 7, 15, 31, 63, 127 }
			for i = 1, 37 do
				t = t + ((i * 7 + #nm) % 13) + 1
				rawRuns[i] = { t = t, m = masks[(i + #reason) % #masks + 1] }
			end
			local rec = {
				version = 1, stage = 3, difficulty = 2, character = 1, shot = 0,
				seed = 0, practice = (reason == "gameover"), continues = 0,
				name = nm, ticks = t + 1, runs = rawRuns,
				advances = { 0, 5, t }, score = 987654321,
				reason = reason, savedAt = 1790000000,
			}
			if reason == "gameover" then rec.continues = 2 end
			local valid = Replay.Validate(rec, stageExists)
			H.check(valid ~= nil, "fixture validates " .. reason .. "/" .. #nm)
			local enc, err = Replay.EncodeCompact(valid, stageExists)
			H.check(enc ~= nil, "encodes " .. reason .. ": " .. tostring(err))
			H.eq(Replay.CompactVersion(enc), 3, "compact v3 " .. reason)
			local dec, derr = Replay.DecodeCompact(enc, stageExists)
			H.check(dec ~= nil, "decodes " .. reason .. ": " .. tostring(derr))
			H.eq(dec.savedAt, 0, "compact decode savedAt 0")
			dec.savedAt = valid.savedAt
			H.check(same(dec, valid), "round-trip equality " .. reason .. "/" .. #nm)
			local line, lerr = Replay.EncodeExport(valid, stageExists)
			H.check(line ~= nil, "export line " .. reason .. ": " .. tostring(lerr))
			H.check(#line <= Replay.MAX_EXPORT_LENGTH, "line within cap " .. reason)
			H.eq(Replay.CompactVersion(line:match("^FPTR1:[^:]+:[^:]+:(.+)$")), 3,
				"export payload v3 " .. reason)
			H.check(same(Replay.DecodeExport(line, stageExists), valid),
				"export round-trip " .. reason .. "/" .. #nm)
		end
	end

	-- Campaign seeds: first seed lives in the header, remaining seeds 2 bytes.
	local camp = Replay.Validate({
		version = 1, stage = 2, difficulty = 1, character = 0, shot = 1,
		seed = 65535, practice = false, campaign = true, seeds = { 65535, 0, 1234, 65534 },
		name = "Camp", ticks = 100, runs = { { t = 0, m = 0 }, { t = 99, m = 32 } },
		advances = { 50 }, score = 5, reason = "clear", savedAt = 1,
	}, stageExists)
	local campLine = Replay.EncodeExport(camp, stageExists)
	H.check(campLine ~= nil, "campaign export encodes")
	local campDec = Replay.DecodeExport(campLine, stageExists)
	H.check(same(campDec, camp), "campaign seeds round-trip")
	H.eq(#campDec.seeds, 4, "campaign seed count")

	-- Constant-spacing runs exercise the second-order zigzag mode.
	local spaced = {}
	for i = 0, 199 do spaced[i + 1] = { t = i * 12, m = (i % 2 == 0) and 0 or 32 } end
	local spacedRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = false, name = "Spaced", ticks = 2401,
		runs = spaced, advances = {}, score = 100, reason = "clear", savedAt = 2,
	}, stageExists)
	local spacedEnc, spacedErr = Replay.EncodeCompact(spacedRec, stageExists)
	H.check(spacedEnc ~= nil, "spaced record encodes: " .. tostring(spacedErr))
	H.check(#spacedEnc < 600, "spaced record compact with zigzag mode (" .. #spacedEnc .. ")")
	local spacedDec = Replay.DecodeCompact(spacedEnc, stageExists)
	spacedDec.savedAt = spacedRec.savedAt
	H.check(same(spacedDec, spacedRec), "spaced record round-trip")

	-- Irregular deltas exercise direct Rice mode and multi-button masks.
	local irregular = {}
	local t, mask, x = 0, 0, 99
	for i = 1, 300 do
		x = (x * 1103515245 + 12345) % 2147483648
		t = t + (x % 250) + 1
		x = (x * 1103515245 + 12345) % 2147483648
		local bit = 2 ^ (x % 7)
		if (mask % (bit * 2)) >= bit then mask = mask - bit else mask = mask + bit end
		if (x % 5) == 0 then
			local b2 = 2 ^ ((x + 3) % 7)
			if (mask % (b2 * 2)) >= b2 then mask = mask - b2 else mask = mask + b2 end
		end
		irregular[i] = { t = t, m = mask }
	end
	local irrRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 1, practice = false, name = "Irregular", ticks = t + 1,
		runs = irregular, advances = { 1, 2, 3, t }, score = 0,
		reason = "closed", savedAt = 3,
	}, stageExists)
	local irrEnc, irrErr = Replay.EncodeCompact(irrRec, stageExists)
	H.check(irrEnc ~= nil, "irregular record encodes: " .. tostring(irrErr))
	local irrDec = Replay.DecodeCompact(irrEnc, stageExists)
	irrDec.savedAt = irrRec.savedAt
	H.check(same(irrDec, irrRec), "irregular record round-trip")
end

-- ---------------------------------------------------------- caps + rejection
do
	local hugeLine = "FPTR1:" .. string.rep("A", Replay.MAX_EXPORT_LENGTH + 1)
	local r1, e1 = Replay.DecodeExport(hugeLine, stageExists)
	H.eq(r1, nil, "line over 65535 rejected")
	H.contains(tostring(e1), "too long", "line cap message")
	local hugePayload = "FPTR1:00000000:0:" .. string.rep("A", Replay.MAX_EXPORT_PAYLOAD + 1)
	local r2, e2 = Replay.DecodeExport(hugePayload, stageExists)
	H.eq(r2, nil, "payload over 49152 rejected")
	H.contains(tostring(e2), "too long", "payload cap message")

	-- Oversized record cannot export (clean error, no crash).
	local bigRuns, t, m, x = {}, 0, 0, 4321
	for i = 1, 30000 do
		x = (x * 1103515245 + 12345) % 2147483648
		t = t + 1 + (x % 19)
		x = (x * 1103515245 + 12345) % 2147483648
		local bit = 2 ^ (x % 7)
		if (m % (bit * 2)) >= bit then m = m - bit elseif (x % 3) == 0 then m = m + bit end
		bigRuns[i] = { t = t, m = m }
	end
	local bigRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 1, practice = false, name = "Big", ticks = t + 1,
		runs = bigRuns, advances = {}, score = 1, reason = "clear", savedAt = 1,
	}, stageExists)
	local bigLine, bigErr = Replay.EncodeExport(bigRec, stageExists)
	H.eq(bigLine, nil, "oversized record export rejected")
	H.contains(tostring(bigErr), "too long", "oversized record error is too long")

	-- Malformed/tampered v3 payloads.
	local small = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 7, practice = false, name = "Small", ticks = 10,
		runs = { { t = 0, m = 0 }, { t = 5, m = 32 } }, advances = { 3 },
		score = 42, reason = "clear", savedAt = 4,
	}, stageExists)
	local line = Replay.EncodeExport(small, stageExists)
	local prefix, payload = line:match("^(FPTR1:[^:]+:[^:]+:)(.+)$")
	H.check(prefix ~= nil, "split line")
	local flipped = payload:sub(1, -2) .. (payload:sub(-1) == "A" and "B" or "A")
	local bad = Replay.DecodeExport(prefix .. flipped, stageExists)
	H.eq(bad, nil, "tampered v3 export rejected")
	local raw = Replay.EncodeCompact(small, stageExists)
	H.eq(Replay.DecodeCompact(raw:sub(1, #raw - 4), stageExists), nil, "truncated v3 compact rejected")
	H.eq(Replay.DecodeCompact("B" .. raw:sub(2), stageExists), nil, "wrong compact version rejected")
	-- Unsupported version byte 4.
	H.eq(Replay.DecodeCompact("BAAAAAAAAAAAAAAAAA", stageExists), nil, "unsupported compact version")
end

H.finish("replay_v3")
