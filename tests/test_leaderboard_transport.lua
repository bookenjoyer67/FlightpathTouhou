-- Leaderboard replay transport optimization (0.80.0): compact v2 replay
-- encoding (upgraded to compact v3 in 1.2.1) (bit-packed runs/advances, second-order zigzag deltas) with v1
-- decode + cache migration, 255-byte RPL messages with computed headers,
-- adaptive send pacing/backoff/jitter, RPL priority queue, login best
-- broadcast jitter + improvement-only dedupe, one-at-a-time viewer fetch
-- with progress/cancel/retry, owner per-sender cooldown + round-robin
-- outbound transfers + stale expiry, and configurable peer replay byte budget.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: leaderboard_transport (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Scores, LB, Replay, Settings =
	env.M, env.T, env.T.Play, env.T.Scores, env.T.Leaderboard, env.T.Replay, env.T.Settings
H.eq(T.VERSION, "1.2.1", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local function stageExists(id) return id >= 1 and id <= 7 end

local function resetNet(seed)
	LB._ResetRuntimeForTests(seed or 1234567)
	LB.JoinServerChannel()
	M.sentAddonMessages = {}
	M.addonSendAttempts = {}
	M.addonSendPlan = {}
	M.channelLog = {}
end
local function advance(seconds, dt)
	dt = dt or 0.1
	local n = math.ceil(seconds / dt)
	for _ = 1, n do env.step(dt) end
end
local function emitGuild(prefix, text, sender)
	M.EmitAddonMessage(prefix, text, "GUILD", sender)
end
local function readDb() return rawget(_G, "FlightpathTouhouDB") end
local function stateEntries() return LB.GetState().entries end

local function makeReplay(fields)
	local r = {
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = false, name = "",
		ticks = 100, runs = { { t = 0, m = 0 } }, advances = {},
		score = 0, reason = "clear", savedAt = 1790000000,
	}
	for k, v in pairs(fields or {}) do r[k] = v end
	return r
end
local function makeRuns(count, step)
	local runs = {}
	for i = 0, count - 1 do
		runs[i + 1] = { t = i * step, m = (i * 7 + (i % 3)) % 128 }
	end
	return runs
end
local function makeAdvances(count, spacing)
	local out = {}
	for i = 1, count do out[i] = i * spacing + 1 end
	return out
end

-- ---------------------------------------------------------- compact v3 codec
do
	H.eq(Replay.COMPACT_VERSION, 3, "compact version is 3 (v3 encoder, v1/v2 decode)")
	local longRec = makeReplay({
		stage = 7, difficulty = 4, character = 1, shot = 1, seed = 31337,
		practice = false, name = "Extra Long", ticks = 62000,
		runs = makeRuns(3500, 12), advances = makeAdvances(30, 800),
		score = 144238770, reason = "clear", savedAt = 1790000000,
	})
	local enc, err = Replay.EncodeCompact(longRec, stageExists)
	H.check(enc ~= nil, "v2 long replay encodes: " .. tostring(err))
	H.eq(Replay.CompactVersion(enc), 3, "v3 payload version")
	H.check(enc:match("^[A-Za-z0-9_-]+$") ~= nil, "v2 payload base64url")
	H.check(not enc:find("|", 1, true) and not enc:find(",", 1, true) and not enc:find(";", 1, true),
		"v2 alphabet safe for protocol")
	local dec = Replay.DecodeCompact(enc, stageExists)
	H.check(dec ~= nil, "v2 long replay decodes")
	H.eq(dec.savedAt, 0, "v2 drops local savedAt")
	for _, k in ipairs({ "stage", "difficulty", "character", "shot", "seed",
		"ticks", "score", "reason", "practice", "name" }) do
		H.eq(dec[k], longRec[k], "v2 roundtrip " .. k)
	end
	H.eq(#dec.runs, #longRec.runs, "v2 roundtrip run count")
	H.eq(#dec.advances, #longRec.advances, "v2 roundtrip advance count")
	for _, i in ipairs({ 1, 2, 3, 500, #longRec.runs }) do
		H.eq(dec.runs[i].t, longRec.runs[i].t, "v2 run tick " .. i)
		H.eq(dec.runs[i].m, longRec.runs[i].m, "v2 run mask " .. i)
	end
	for _, i in ipairs({ 1, 2, 15, #longRec.advances }) do
		H.eq(dec.advances[i], longRec.advances[i], "v2 advance " .. i)
	end

	-- Paused/constant-spacing replay compresses especially well.
	local pausedRec = makeReplay({
		stage = 5, difficulty = 1, character = 0, shot = 1, seed = 4242,
		practice = true, name = "Long Paused Run", ticks = 13000,
		runs = makeRuns(1200, 10), advances = makeAdvances(40, 200),
		score = 7654321, reason = "closed", savedAt = 1791234567,
	})
	local pEnc = Replay.EncodeCompact(pausedRec, stageExists)
	H.check(pEnc ~= nil and #pEnc < 2500, "v2 paused replay compact: " .. tostring(pEnc and #pEnc))
	local pDec = Replay.DecodeCompact(pEnc, stageExists)
	H.eq(pDec.practice, true, "v2 paused practice roundtrip")
	H.eq(#pDec.runs, 1200, "v2 paused run count")
	H.eq(#pDec.advances, 40, "v2 paused advance count")

	-- All reason codes, zero seed, empty name and name variants roundtrip.
	for _, reason in ipairs({ "clear", "gameover", "closed", "stopped", "unknown" }) do
		for _, nm in ipairs({ "", "Named Replay" }) do
			local r = makeReplay({
				stage = 1, difficulty = 0, character = 0, shot = 0, seed = 0,
				name = nm, ticks = 50, runs = { { t = 0, m = 127 }, { t = 49, m = 0 } },
				advances = { 0, 49 }, score = 1, reason = reason,
			})
			local e = Replay.EncodeCompact(r, stageExists)
			local d = Replay.DecodeCompact(e, stageExists)
			H.eq(Replay.CompactVersion(e), 3, "v3 version " .. reason)
			H.eq(d.reason, reason, "v2 reason " .. reason)
			H.eq(d.name, nm, "v2 name '" .. nm .. "'")
			H.eq(d.seed, 0, "v2 zero seed")
			H.eq(d.advances[1], 0, "v2 advance 0")
			H.eq(d.advances[2], 49, "v2 advance last")
		end
	end

	-- Stored v1 payloads still decode; fresh v2 encode is smaller on the same record.
	local v1Short = "AQcEAQEAHgEAAAACf4AKAgAd"
	H.eq(Replay.CompactVersion(v1Short), 1, "detect stored v1 payload")
	local v1Rec = Replay.DecodeCompact(v1Short, stageExists)
	H.check(v1Rec ~= nil, "decode stored v1 Stage 7 payload")
	H.eq(v1Rec.stage, 7, "v1 Stage 7")
	H.eq(v1Rec.difficulty, 4, "v1 Extra")
	H.eq(v1Rec.seed, 0, "v1 zero seed")
	H.eq(v1Rec.reason, "clear", "v1 reason")
	H.eq(v1Rec.advances[1], 0, "v1 advance 0")
	H.eq(v1Rec.advances[2], 29, "v1 advance 29")
	H.eq(#v1Rec.runs, 2, "v1 run count")
	H.eq(v1Rec.runs[1].m, 127, "v1 run mask")
	local v1Saved = "AQEBAAC0JGSIJ4D3xNUGBQhWMSBTYXZlZAMAoBSAHgA"
	H.eq(Replay.CompactVersion(v1Saved), 1, "detect stored v1 saved sample")
	local v1SavedRec = Replay.DecodeCompact(v1Saved, stageExists)
	H.check(v1SavedRec ~= nil, "decode stored v1 saved sample")
	H.eq(v1SavedRec.name, "V1 Saved", "v1 name")
	H.eq(v1SavedRec.savedAt, 1790000000, "v1 savedAt preserved")
	H.eq(v1SavedRec.practice, true, "v1 practice")
	H.eq(#v1SavedRec.runs, 3, "v1 runs")
	local v2Saved = Replay.EncodeCompact(v1SavedRec, stageExists)
	H.eq(Replay.CompactVersion(v2Saved), 3, "re-encoded v1 payload is v3")
	H.check(#v2Saved < #v1Saved, "v2 re-encode smaller than v1 sample")
	local v2SavedRec = Replay.DecodeCompact(v2Saved, stageExists)
	H.eq(v2SavedRec.name, "V1 Saved", "v2 re-encode keeps name")
	H.eq(v2SavedRec.savedAt, 0, "v2 re-encode drops savedAt")
	H.eq(v2SavedRec.score, 5000, "v2 re-encode keeps score")
	H.eq(v2SavedRec.runs[2].t, 20, "v2 re-encode keeps runs")

	-- Restore snapshots remain non-encodable/unavailable.
	local restoreRec = makeReplay({ restore = { score = 0, lives = 3, bombs = 3, power = 0, state = {} } })
	H.check(Replay.Validate(restoreRec, stageExists) == nil, "invalid restore rejected")
	H.eq(Replay.DecodeCompact("not*base64", stageExists), nil, "bad alphabet")
	H.eq(Replay.DecodeCompact(v1Short:sub(1, #v1Short - 3), stageExists), nil, "truncated v1 rejected")
	H.eq(Replay.DecodeCompact(enc:sub(1, #enc - 3), stageExists), nil, "truncated v2 rejected")
	local tampered = enc:sub(1, 20) .. (enc:sub(21, 21) == "A" and "B" or "A") .. enc:sub(22)
	H.check(tampered ~= enc, "tampered text differs")
	H.check(LB.ChecksumHex(tampered) ~= LB.ChecksumHex(enc), "checksum detects v2 tamper")
	local tdec = Replay.DecodeCompact(tampered, stageExists)
	H.check(tdec == nil or Replay.EncodeCompact(tdec, stageExists) ~= enc,
		"tampered payload cannot silently equal original")
	H.check(Replay.DecodeCompact("B" .. enc:sub(2), stageExists) == nil, "flipped version rejected")
	-- Unsupported version byte (byte 3) rejected cleanly.
	H.eq(Replay.DecodeCompact("BAAAAAAAAAAAAAAAAA", stageExists), nil, "unsupported compact version")
end

-- ---------------------------------------------------------- cache migration v1 -> v2
do
	local v1 = "AQEBAAC0JGSIJ4D3xNUGBQhWMSBTYXZlZAMAoBSAHgA"
	local v1Sum = LB.ChecksumHex(v1)
	local now = M.fixedTime
	local scratch = { play = { leaderboard = {
		version = 1, lastSync = { guild = now, server = 0 },
		entries = {
			["oldpeer|realm"] = {
				name = "OldPeer", realm = "Realm", class = "Mage", updated = now,
				guild = { ["1:1"] = {
					score = 5000, shot = 0, stage = 1, diff = 1, updated = now,
					replayChecksum = v1Sum,
					replay = { checksum = v1Sum, enc = v1, at = now },
				} },
				server = {},
			},
		},
		ownReplays = {
			["1:1"] = {
				score = 5000, shot = 0, updated = now, checksum = v1Sum, enc = v1,
			},
		},
	} } }
	local st = LB.Ensure(scratch)
	local peerEnv = st.entries["oldpeer|realm"].guild["1:1"].replay
	H.check(peerEnv ~= nil, "v1 peer cache migrated")
	H.eq(Replay.CompactVersion(peerEnv.enc), 3, "peer cache re-encoded to v3")
	H.eq(peerEnv.checksum, LB.ChecksumHex(peerEnv.enc), "peer cache checksum matches v3 payload")
	H.eq(peerEnv.sourceChecksum, v1Sum, "peer cache preserves original advertised checksum")
	H.eq(peerEnv.at, now, "peer cache keeps timestamp")
	H.eq(st.entries["oldpeer|realm"].guild["1:1"].replayChecksum, v1Sum, "record keeps advertised checksum")
	local ownEnv = st.ownReplays["1:1"]
	H.check(ownEnv ~= nil and ownEnv.enc ~= nil, "v1 own replay migrated")
	H.eq(Replay.CompactVersion(ownEnv.enc), 3, "own replay re-encoded to v3")
	H.eq(ownEnv.checksum, LB.ChecksumHex(ownEnv.enc), "own replay checksum matches v3 payload")
	local ownRec = Replay.DecodeCompact(ownEnv.enc, stageExists)
	H.eq(ownRec.score, 5000, "own migrated replay score")
	H.eq(ownRec.name, "V1 Saved", "own migrated replay name")
	H.assertSerializable(scratch, "migrated leaderboard plain data")

	-- Stored legacy v2 payload is also migrated to current v3.
	local v2Legacy = "AtEQEjQgusQHC0V4cG9ydCBTbG90AwBAJUERArUm"
	H.eq(Replay.CompactVersion(v2Legacy), 2, "legacy v2 payload detected")
	local v2LegacySum = LB.ChecksumHex(v2Legacy)
	local now2 = M.fixedTime
	local scratch2 = { play = { leaderboard = {
		version = 1, lastSync = { guild = now2, server = 0 },
		entries = {},
		ownReplays = {
			["2:2"] = {
				score = 123450, shot = 3, updated = now2,
				checksum = v2LegacySum, enc = v2Legacy,
			},
		},
	} } }
	local st2 = LB.Ensure(scratch2)
	local ownEnv2 = st2.ownReplays["2:2"]
	H.check(ownEnv2 ~= nil and ownEnv2.enc ~= nil, "legacy v2 own replay migrated")
	H.eq(Replay.CompactVersion(ownEnv2.enc), 3, "legacy v2 own replay re-encoded to v3")
	H.eq(ownEnv2.checksum, LB.ChecksumHex(ownEnv2.enc), "v2 migrated replay checksum matches v3 payload")
	local ownRec2 = Replay.DecodeCompact(ownEnv2.enc, stageExists)
	H.eq(ownRec2.name, "Export Slot", "v2 migrated replay keeps name")
	H.eq(ownRec2.ticks, 32, "v2 migrated replay keeps ticks")
	H.assertSerializable(scratch2, "v2 migrated leaderboard plain data")

	-- Old peer DATA with the original v1 checksum does not clear the migrated cache.
	LB.MergeRecords(st, "OldPeer", "Realm", "Mage", "guild",
		{ { shot = 0, stage = 1, diff = 1, score = 5000, replayChecksum = v1Sum } }, now + 1)
	H.check(st.entries["oldpeer|realm"].guild["1:1"].replay ~= nil,
		"same original checksum keeps migrated cached replay")
	LB.MergeRecords(st, "OldPeer", "Realm", "Mage", "guild",
		{ { shot = 0, stage = 1, diff = 1, score = 5000, replayChecksum = "deadbeef" } }, now + 2)
	H.eq(st.entries["oldpeer|realm"].guild["1:1"].replay, nil,
		"changed checksum clears migrated replay")
end

-- ---------------------------------------------------------- 255-byte chunk framing
do
	H.eq(LB.MAX_MESSAGE, 255, "hard addon message limit")
	H.eq(LB.REPLAY_MAX_BYTES, 12288, "encoded replay cap")
	H.eq(LB.REPLAY_MAX_CHUNKS, 58, "max RPL chunks with 212 payload")
	local worstHeader = LB.ReplayChunkHeaderWidth("xxxxxxxxxxxxxxxx", "deadbeef", 58, 58)
	H.eq(worstHeader, 43, "worst-case RPL header width")
	H.eq(worstHeader + LB.REPLAY_CHUNK_PAYLOAD, LB.MAX_MESSAGE, "worst-case message exactly 255 bytes")
	local big = string.rep("A", LB.REPLAY_MAX_BYTES)
	local sum = LB.ChecksumHex(big)
	local chunks = LB.EncodeReplayChunks(big, sum, "xxxxxxxxxxxxxxxx")
	H.check(chunks ~= nil, "max-size encoded payload chunks")
	H.eq(#chunks, LB.REPLAY_MAX_CHUNKS, "max-size chunk count")
	for i = 1, #chunks do
		H.check(#chunks[i] <= LB.MAX_MESSAGE, "chunk <= 255 bytes (" .. i .. ")")
		local payloadLen = #chunks[i] - LB.ReplayChunkHeaderWidth("xxxxxxxxxxxxxxxx", sum, i, #chunks)
		H.check(payloadLen >= 1 and payloadLen <= LB.REPLAY_CHUNK_PAYLOAD, "payload within cap " .. i)
	end
	H.eq(#chunks[1], 254, "first chunk header (1-digit seq) uses 42 bytes")
	H.eq(#chunks[10], 255, "2-digit seq chunk uses full 255 bytes")
	H.eq(LB.EncodeReplayChunks(string.rep("A", LB.REPLAY_MAX_BYTES + 1), sum, "x"), nil,
		"oversized encoded replay rejected")
	H.eq(LB.EncodeReplayChunk(string.rep("A", LB.REPLAY_MAX_BYTES), sum, "x", 1, LB.REPLAY_MAX_CHUNKS + 1), nil,
		"invalid chunk count rejected")
	local shortChunks = LB.EncodeReplayChunks("AAAA", sum, "xr1")
	H.check(shortChunks ~= nil and #shortChunks == 1, "short payload single chunk")
	H.eq(#shortChunks[1], LB.ReplayChunkHeaderWidth("xr1", sum, 1, 1) + 4,
		"actual message length uses computed header width")
end

-- ---------------------------------------------------------- setup own best replay
local ownerReplay, ownerEnc, ownerChecksum
do
	resetNet()
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	M.playerName = "Tester"
	M.realmName = "TestRealm"
	M.className = "Mage"
	M.classToken = "MAGE"
	ownerReplay = Replay.Add(readDb(), makeReplay({
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660,
		name = "Owner", ticks = 4000, runs = makeRuns(400, 10),
		advances = makeAdvances(3, 500), score = 250000,
		reason = "clear", savedAt = 1790000000,
	}), stageExists)
	H.check(ownerReplay ~= nil, "owner replay stored")
	ownerEnc = Replay.EncodeCompact(ownerReplay, stageExists)
	ownerChecksum = LB.ChecksumHex(ownerEnc)
	Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 1, score = 250000, practice = false })
	LB.SyncOwnReplay(1, 1)
	local own = LB.GetOwnReplayFor(1, 1)
	H.check(own ~= nil and own.score == 250000, "owner best replay attached")
	local ex = LB.GetState().ownReplays["1:1"]
	H.check(ex and Replay.CompactVersion(ex.enc) == 3, "ownReplays stores v3 payload")
end

-- ---------------------------------------------------------- pacing: jitter/backoff
do
	-- Small jitter stays bounded and varies by PRNG seed.
	local seen = {}
	local minI, maxI = 999, 0
	for seed = 1, 8 do
		resetNet(seed)
		LB.RequestSync("guild", true)
		env.step(0.01)
		local interval = LB._GetStats().lastSendInterval
		H.check(interval >= LB.SEND_INTERVAL * (1 - LB.SEND_JITTER) - 1e-9
			and interval <= LB.SEND_INTERVAL * (1 + LB.SEND_JITTER) + 1e-9,
			"normal send interval jitter bounded")
		seen[string.format("%.6f", interval)] = true
		if interval < minI then minI = interval end
		if interval > maxI then maxI = interval end
	end
	local distinct = 0
	for _ in pairs(seen) do distinct = distinct + 1 end
	H.check(distinct >= 2, "jitter varies with seed")
	H.eq(LB._GetStats().sendBackoff, 0, "no backoff at normal rate")

	-- Failure / throttle-string returns increase backoff; successes decay it.
	resetNet(7)
	for i = 1, 6 do LB.RequestSync("guild", true) end
	H.eq(LB._GetStats().queued, 6, "six queued test messages")
	M.addonSendPlan = { false, "throttled", true, true, true, true }
	local function pumpTo(attempts)
		local start = M.addonSendAttempts
		for _ = 1, 500 do
			if #M.addonSendAttempts >= attempts then return true end
			env.step(0.05)
		end
		return false
	end
	H.check(pumpTo(1), "first attempt made")
	local s1 = LB._GetStats()
	H.eq(s1.sendFailures, 1, "false return counted failure")
	H.eq(s1.sendBackoff, 1, "backoff level after failure")
	H.eq(s1.lastSendOk, false, "last send marked failed")
	H.eq(s1.lastSendReason, "rejected", "false return reason")
	H.check(s1.lastSendInterval >= LB.SEND_INTERVAL * 2 * (1 - LB.SEND_JITTER) - 1e-9
		and s1.lastSendInterval <= LB.SEND_INTERVAL * 2 * (1 + LB.SEND_JITTER) + 1e-9,
		"next interval doubles with backoff")
	H.eq(#M.sentAddonMessages, 0, "failed send not counted as delivered")
	-- Not yet time for the backed-off retry.
	advance(s1.lastSendInterval * 0.5, 0.05)
	H.eq(#M.addonSendAttempts, 1, "backoff waits longer than normal interval")
	H.check(pumpTo(2), "throttle-string attempt made")
	local s2 = LB._GetStats()
	H.eq(s2.sendFailures, 2, "throttle string counted failure")
	H.eq(s2.lastSendReason, "throttled", "throttle reason")
	H.eq(s2.sendBackoff, 2, "backoff level doubles")
	H.check(s2.lastSendInterval >= LB.SEND_INTERVAL * 4 * (1 - LB.SEND_JITTER) - 1e-9
		and s2.lastSendInterval <= LB.SEND_INTERVAL * 4 * (1 + LB.SEND_JITTER) + 1e-9,
		"second backoff interval")
	H.check(pumpTo(3), "first success after backoff")
	local s3 = LB._GetStats()
	H.eq(s3.sendSuccesses, 1, "success counted")
	H.eq(s3.sendBackoff, 1, "success decays backoff one level")
	H.eq(#M.sentAddonMessages, 1, "successful send delivered")
	H.check(pumpTo(4), "second success")
	local s4 = LB._GetStats()
	H.eq(s4.sendBackoff, 0, "backoff returns to normal")
	H.check(s4.lastSendInterval >= LB.SEND_INTERVAL * (1 - LB.SEND_JITTER) - 1e-9
		and s4.lastSendInterval <= LB.SEND_INTERVAL * (1 + LB.SEND_JITTER) + 1e-9,
		"normal interval restored")
	H.check(pumpTo(6), "remaining queued messages delivered")
	H.eq(#M.sentAddonMessages, 4, "all non-failed messages delivered")
	H.eq(LB._GetStats().dropped >= 2, true, "failed sends counted dropped")
	resetNet()
end

-- ---------------------------------------------------------- priority, round-robin, cooldown, expiry
do
	-- Replay chunks jump ahead of queued DATA board broadcasts.
	resetNet()
	LB.SendRecords("guild", { { shot = 0, stage = 1, diff = 1, score = 111 } })
	H.check(LB._GetStats().queued >= 2, "normal broadcast queued before RREQ")
	emitGuild("FPTT", "FPTT|1|RREQ|rp1|Tester|TestRealm|1|1", "Asker-Realm")
	local out = LB._GetReplayOutState()
	H.eq(#out, 1, "owner replay transfer active")
	local expectedChunks = math.ceil(#ownerEnc / LB.REPLAY_CHUNK_PAYLOAD)
	H.eq(out[1].count, expectedChunks, "owner transfer chunk count")
	for _ = 1, 800 do
		if LB._GetStats().queued == 0 and #LB._GetReplayOutState() == 0 then break end
		env.step(0.05)
	end
	local types = {}
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|RPL|", 1, true) then types[#types + 1] = "RPL"
		elseif msg.text:find("|DATA|", 1, true) then types[#types + 1] = "DATA"
		elseif msg.text:find("|DONE|", 1, true) then types[#types + 1] = "DONE" end
	end
	H.check(#types >= expectedChunks + 2, "all queued messages sent")
	local sawNormal = false
	for i = 1, #types do
		if types[i] == "RPL" then
			H.check(not sawNormal, "no DATA broadcast sent before RPL chunks")
		else
			sawNormal = true
		end
	end
	-- Reconstruct payload from RPL chunks and verify new sends emit v2.
	local parts = {}
	local count, xfer
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|RPL|", 1, true) then
			local f1, f2, f3, f4, f5 = msg.text:match("^FPTT|1|RPL|([^|]+)|(%d+)|(%d+)|([^|]+)|(.+)$")
			H.check(f1 ~= nil and f4 == ownerChecksum, "RPL message parses")
			xfer = f1; count = tonumber(f3)
			parts[tonumber(f2)] = f5
			H.check(#msg.text <= LB.MAX_MESSAGE, "sent RPL chunk <= 255 bytes")
		end
	end
	local enc = table.concat(parts)
	H.eq(LB.ChecksumHex(enc), ownerChecksum, "reconstructed owner payload checksum")
	H.eq(Replay.CompactVersion(enc), 3, "new sends emit compact v3 only")
	local rec = Replay.DecodeCompact(enc, stageExists)
	H.check(rec and rec.score == 250000, "reconstructed payload decodes")
	H.eq(count, expectedChunks, "chunk count header matches payload")

	-- Round-robin fairness: two requesters interleave chunks one-for-one.
	resetNet()
	emitGuild("FPTT", "FPTT|1|RREQ|rra|Tester|TestRealm|1|1", "Alpha-Realm")
	emitGuild("FPTT", "FPTT|1|RREQ|rrb|Tester|TestRealm|1|1", "Beta-Realm")
	local outs = LB._GetReplayOutState()
	H.eq(#outs, 2, "one active transfer per requester")
	local xA, xB = outs[1].xferId, outs[2].xferId
	H.check(xA ~= xB, "distinct transfer ids")
	for _ = 1, 800 do
		if #LB._GetReplayOutState() == 0 and LB._GetStats().queued == 0 then break end
		env.step(0.05)
	end
	local seq = {}
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|RPL|", 1, true) then
			local x = msg.text:match("^FPTT|1|RPL|([^|]+)|")
			seq[#seq + 1] = x
		end
	end
	H.eq(#seq, expectedChunks * 2, "both transfers sent all chunks")
	for i = 1, #seq do
		local want = (i % 2 == 1) and xA or xB
		H.eq(seq[i], want, "round-robin chunk order " .. i)
	end

	-- Per-sender RREQ cooldown (45 s) suppresses repeated full queues.
	resetNet()
	local sentBefore = LB._GetStats().replaysSent
	emitGuild("FPTT", "FPTT|1|RREQ|rc1|Tester|TestRealm|1|1", "Spam-Realm")
	H.eq(LB._GetStats().replaysSent, sentBefore + 1, "first sender RREQ served")
	for _ = 1, 800 do
		if #LB._GetReplayOutState() == 0 and LB._GetStats().queued == 0 then break end
		env.step(0.05)
	end
	emitGuild("FPTT", "FPTT|1|RREQ|rc2|Tester|TestRealm|1|1", "Spam-Realm")
	H.eq(LB._GetStats().replaysSent, sentBefore + 1, "repeated RREQ within cooldown ignored")
	advance(20)
	emitGuild("FPTT", "FPTT|1|RREQ|rc3|Tester|TestRealm|1|1", "Spam-Realm")
	H.eq(LB._GetStats().replaysSent, sentBefore + 1, "still ignored well inside 45 s cooldown")
	advance(27)
	emitGuild("FPTT", "FPTT|1|RREQ|rc4|Tester|TestRealm|1|1", "Spam-Realm")
	H.eq(LB._GetStats().replaysSent, sentBefore + 2, "RREQ after cooldown served again")

	-- Active outbound transfers are bounded and stale transfers expire.
	resetNet()
	for i = 1, 5 do
		emitGuild("FPTT", "FPTT|1|RREQ|rm" .. i .. "|Tester|TestRealm|1|1", "Multi" .. i .. "-Realm")
	end
	H.eq(#LB._GetReplayOutState(), LB.MAX_REPLAY_OUT, "active outbound transfers bounded")
	H.check(LB._GetStats().replayAbandoned >= 1, "excess requester abandoned")
	resetNet()
	M.addonSendPlan = {}
	for i = 1, 12 do M.addonSendPlan[i] = false end
	emitGuild("FPTT", "FPTT|1|RREQ|re1|Tester|TestRealm|1|1", "Stale-Realm")
	H.eq(#LB._GetReplayOutState(), 1, "stale test transfer active")
	advance(31, 0.2)
	H.eq(#LB._GetReplayOutState(), 0, "stale outbound transfer expired")
	H.check(LB._GetStats().replayAbandoned >= 1, "stale expiry counted abandoned")
	-- Failed replay chunk send retries same seq without advancing.
	resetNet()
	M.addonSendPlan = { false, true, true, true, true, true, true, true, true, true }
	emitGuild("FPTT", "FPTT|1|RREQ|rf1|Tester|TestRealm|1|1", "Retry-Realm")
	env.step(0.01)
	H.eq(LB._GetStats().replayChunksSent, 0, "failed chunk not advanced")
	H.eq(#LB._GetReplayOutState(), 1, "transfer still active after chunk failure")
	for _ = 1, 500 do
		if #LB._GetReplayOutState() == 0 and LB._GetStats().queued == 0 then break end
		env.step(0.05)
	end
	H.eq(LB._GetStats().replayChunksSent, expectedChunks, "all chunks eventually sent after retry")
	resetNet()
end

-- ---------------------------------------------------------- login best broadcast jitter + dedupe
do
	local delays = {}
	local chosenSeed, chosenDelay = nil, nil
	for seed = 1, 20 do
		resetNet(seed)
		LB.OnLoginWorld()
		local d = LB._GetStats().loginBroadcastDelay
		H.check(type(d) == "number" and d >= 0 and d <= LB.LOGIN_BROADCAST_JITTER + 1e-9,
			"login best-broadcast delay within 0-10 s")
		delays[string.format("%.4f", d)] = true
		if d > 2 and d < 8 and not chosenSeed then chosenSeed = seed; chosenDelay = d end
	end
	local distinct = 0
	for _ in pairs(delays) do distinct = distinct + 1 end
	H.check(distinct >= 2, "login broadcast jitter varies by seed")
	H.check(chosenSeed ~= nil, "found seed with measurable login delay")

	resetNet(chosenSeed)
	M.sentAddonMessages = {}
	LB.OnLoginWorld()
	H.near(LB._GetStats().loginBroadcastDelay, chosenDelay, 1e-9, "deterministic login jitter replay")
	advance(chosenDelay - 0.5, 0.1)
	local function sawData()
		local n = 0
		for _, msg in ipairs(M.sentAddonMessages) do
			if msg.text:find("|DATA|", 1, true) then n = n + 1 end
		end
		return n > 0
	end
	H.check(not sawData(), "no best broadcast before jitter delay")
	advance(15, 0.1)
	H.check(sawData(), "best broadcast after jitter delay")
	local dataCount = 0
	local sawChecksum = false
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|DATA|", 1, true) then
			dataCount = dataCount + 1
			if msg.text:find("0,1,1,250000," .. ownerChecksum, 1, true) then sawChecksum = true end
		end
	end
	H.eq(dataCount, 2, "login broadcast sends once per board")
	H.check(sawChecksum, "login broadcast carries own best + v2 replay checksum")
	M.sentAddonMessages = {}
	advance(12, 0.2)
	H.check(not sawData(), "login broadcast happens once (no redundant repeats)")
	-- Unchanged best does not re-broadcast.
	M.sentAddonMessages = {}
	local again = LB.BroadcastBest(1, 1)
	H.eq(again, false, "unchanged best broadcast skipped")
	advance(2)
	H.check(not sawData(), "unchanged best sends no DATA")

	-- Non-improving top-10 entry does not broadcast; improving score does.
	local weak = Scores.RecordRun({ shot = "ReimuB", difficulty = "Normal", stage = 1, score = 150000, practice = false })
	H.check(weak.highEntry ~= nil, "weaker score still entered top 10")
	H.eq(LB.OnScoreRecorded(weak), false, "non-improving score not broadcast")
	advance(2)
	H.check(not sawData(), "non-improving score sends no DATA")
	local betterRec = Replay.Add(readDb(), makeReplay({
		stage = 1, difficulty = 1, character = 1, shot = 0, seed = 99,
		name = "Improved", ticks = 500, runs = makeRuns(50, 10), score = 300000,
		reason = "clear",
	}), stageExists)
	H.check(betterRec ~= nil, "improved replay added")
	local better = Scores.RecordRun({ shot = "MarisaA", difficulty = "Normal", stage = 1, score = 300000, practice = false })
	LB.SyncOwnReplay(1, 1)
	H.check(LB.OnScoreRecorded(better) ~= false, "improved score broadcast")
	advance(3, 0.1)
	H.check(sawData(), "improved score broadcasts DATA")
	resetNet()
end

-- ---------------------------------------------------------- viewer fetch UX: progress/cancel/retry/one-at-a-time
do
	M.playerName = "Viewer"
	M.realmName = "ViewerRealm"
	Scores.Clear()
	Scores.SetPlayerName("Viewer")
	readDb().play.leaderboard = nil
	LB.Ensure(readDb())
	resetNet()
	local peerReplay = Replay.Add(readDb(), makeReplay({
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660,
		name = "Peer", ticks = 7000, runs = makeRuns(600, 10),
		advances = makeAdvances(2, 900), score = 333333,
		reason = "clear",
	}), stageExists)
	H.check(peerReplay ~= nil, "peer replay stored")
	local peerEnc = Replay.EncodeCompact(peerReplay, stageExists)
	local peerSum = LB.ChecksumHex(peerEnc)
	local peerChunks = LB.EncodeReplayChunks(peerEnc, peerSum, "xpeer")
	H.check(peerChunks ~= nil and #peerChunks >= 4, "peer replay spans several chunks")
	local function seedPeer(name)
		local msgs = LB.EncodeRecords({
			{ shot = 0, stage = 1, diff = 1, score = 333333, replayChecksum = peerSum },
		}, "x" .. name:lower(), "Mage")
		for i = 1, #msgs do emitGuild("FPTT", msgs[i], name .. "-Realm") end
	end
	seedPeer("PeerA")
	seedPeer("PeerB")
	H.check(Play.OpenLeaderboard("guild"), "viewer board opens")
	local bb = Play._GetLeaderboardButtons()
	H.check(bb.cancel ~= nil and bb.retry ~= nil, "cancel and retry buttons exist")
	local function rowIndex(name)
		local q = Play._GetLeaderboardState()
		for i = 1, #q.rows do if q.rows[i].name == name then return i end end
		return nil
	end
	local ai, bi = rowIndex("PeerA"), rowIndex("PeerB")
	H.check(ai and bi, "peer rows present")
	bb.rowButtons[ai]:Click()
	H.eq(bb.watch.label:GetText(), "Fetch Replay", "remote row offers fetch")
	bb.watch:Click()
	local st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, true, "fetch active after Watch/Fetch")
	H.eq(st.watchLabel, "Fetching...", "selected active row shows Fetching label")
	H.eq(st.watchEnabled, false, "watch disabled while fetching")
	H.eq(st.cancelEnabled, true, "cancel enabled while fetching")
	H.eq(st.retryEnabled, false, "retry disabled while fetching")
	H.contains(st.statusText, "Waiting for replay from PeerA", "waiting progress shown")
	H.contains(st.flash, "requested", "request flash shown")
	-- One active fetch at a time: other remote row and API refused.
	bb.rowButtons[bi]:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.watchLabel, "Fetch Busy", "other remote row shows busy")
	H.eq(st.watchEnabled, false, "other remote row disabled during fetch")
	local okBusy, errBusy = LB.RequestReplay("guild", "PeerB", "Realm", 1, 1)
	H.eq(okBusy, false, "second replay fetch refused")
	H.eq(errBusy, "fetch busy", "busy error reason")
	-- Progress updates from chunks and refreshes the open panel.
	bb.rowButtons[ai]:Click()
	advance(0.5)
	emitGuild("FPTT", peerChunks[1], "PeerA-Realm")
	st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, true, "fetch active during chunks")
	H.eq(st.fetchGot, 1, "progress got 1")
	H.eq(st.fetchCount, #peerChunks, "progress count known")
	H.contains(st.statusText, "Fetching 1/" .. #peerChunks .. " from PeerA", "progress label")
	emitGuild("FPTT", peerChunks[2], "PeerA-Realm")
	st = Play._GetLeaderboardState()
	H.eq(st.fetchGot, 2, "progress got 2")
	H.contains(st.statusText, "Fetching 2/" .. #peerChunks, "progress updates")
	-- Cancel clears partial transfer, leaves retryable failure on selected row.
	bb.cancel:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, false, "cancel clears active fetch")
	H.eq(LB._GetReplayPendingCount(), 0, "cancel clears pending transfer")
	H.eq(st.cancelEnabled, false, "cancel disabled after cancel")
	H.eq(st.retryEnabled, true, "retry enabled after cancel")
	H.eq(st.selectedFailure, "cancelled", "cancel failure marker")
	H.eq(st.watchLabel, "Retry Replay", "watch offers retry after cancel")
	H.check(LB._GetStats().replayCancelled >= 1, "cancel stat incremented")
	H.contains(st.statusText, "Fetch failed: cancelled", "cancel status shown")
	-- Cancel command when idle reports no active fetch; while active cancels.
	env.command("/fpttouhou board cancel")
	H.contains(H.lastMessage(env), "No active replay fetch", "cancel command idle")
	bb.retry:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, true, "retry starts new fetch")
	H.contains(st.flash, "Retrying replay from PeerA", "retry flash")
	advance(0.5)
	emitGuild("FPTT", "FPTT|1|RREQ|rx|Viewer|ViewerRealm|1|1", "Nobody-Realm")
	M.messages = {}
	env.command("/fpttouhou board cancel")
	H.contains(H.lastMessage(env), "Replay fetch cancelled", "cancel command active")
	H.eq(Play._GetLeaderboardState().fetchActive, false, "command cancel clears fetch")
	-- Timeout on partial transfer produces retryable timeout state.
	bb.retry:Click()
	advance(0.5)
	emitGuild("FPTT", peerChunks[1], "PeerA-Realm")
	H.eq(Play._GetLeaderboardState().fetchGot, 1, "retry chunk received")
	local t0 = M.fixedTime
	M.fixedTime = M.fixedTime + 11
	advance(0.2)
	M.fixedTime = t0
	st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, false, "timeout clears fetch")
	H.eq(st.selectedFailure, "timeout", "timeout failure marker")
	H.eq(st.retryEnabled, true, "retry enabled after timeout")
	H.eq(st.watchLabel, "Retry Replay", "watch label retry after timeout")
	H.contains(st.statusText, "Fetch failed: timeout", "timeout status shown")
	-- Retry after timeout completes the transfer and caches the replay.
	bb.retry:Click()
	advance(0.5)
	H.eq(Play._GetLeaderboardState().fetchActive, true, "retry after timeout active")
	for i = 1, #peerChunks do emitGuild("FPTT", peerChunks[i], "PeerA-Realm") end
	st = Play._GetLeaderboardState()
	H.eq(st.fetchActive, false, "completed fetch cleared")
	H.check(st.retryEnabled == false, "retry disabled after success")
	local stored = stateEntries()["peera|realm"].guild["1:1"].replay
	H.check(stored ~= nil and Replay.CompactVersion(stored.enc) == 3, "fetched replay cached as v3")
	Play.RefreshLeaderboard()
	ai = rowIndex("PeerA")
	H.eq(Play._GetLeaderboardState().rows[ai].replayState, "available", "row available after fetch")
	bb.rowButtons[ai]:Click()
	H.eq(bb.watch.label:GetText(), "Watch Replay", "watch label after fetch")
	H.assertSerializable(readDb(), "DB plain after viewer fetch flows")

	-- Incoming v1 payload from an older peer is stored re-encoded as v2 with
	-- sourceChecksum and keeps matching the remote advertised checksum.
	local v1 = "AQEBAAC0JGSIJ4D3xNUGBQhWMSBTYXZlZAMAoBSAHgA"
	local v1Sum = LB.ChecksumHex(v1)
	local v1Chunks = LB.EncodeReplayChunks(v1, v1Sum, "xv1")
	local msgs = LB.EncodeRecords({
		{ shot = 0, stage = 1, diff = 1, score = 5000, replayChecksum = v1Sum },
	}, "xold", "Mage")
	for i = 1, #msgs do emitGuild("FPTT", msgs[i], "OldV1-Realm") end
	H.check(LB.RequestReplay("guild", "OldV1", "Realm", 1, 1), "request v1 peer replay")
	advance(0.5)
	for i = 1, #v1Chunks do emitGuild("FPTT", v1Chunks[i], "OldV1-Realm") end
	local recV1, stV1 = LB.GetPeerReplayFor("guild", "oldv1|realm", 1, 1)
	H.check(recV1 ~= nil and stV1 == "available", "v1 peer replay decodes")
	H.eq(recV1.score, 5000, "v1 peer replay score")
	local envV1 = stateEntries()["oldv1|realm"].guild["1:1"].replay
	H.eq(Replay.CompactVersion(envV1.enc), 3, "incoming v1 payload stored as v3")
	H.eq(envV1.sourceChecksum, v1Sum, "incoming v1 keeps source checksum")
	H.eq(stateEntries()["oldv1|realm"].guild["1:1"].replayChecksum, v1Sum, "advertised checksum preserved")
	H.assertSerializable(readDb(), "DB plain after v1 peer migration")
	Play.CloseLeaderboard()
	resetNet()
end

-- ---------------------------------------------------------- cache bytes budget + eviction order
do
	local oldBudget = LB.MAX_REPLAY_CACHE_BYTES
	LB.MAX_REPLAY_CACHE_BYTES = 2500
	local now = M.fixedTime
	local state = { entries = {}, ownReplays = {}, lastSync = { guild = 0, server = 0 } }
	state.ownReplays["1:1"] = {
		score = 250000, shot = 0, updated = now,
		checksum = ownerChecksum, enc = string.rep("Z", 10000),
	}
	for i = 1, 5 do
		local key = "p" .. i .. "|r"
		state.entries[key] = { name = "P" .. i, realm = "r", class = "", updated = now, guild = {}, server = {} }
		state.entries[key].guild["1:1"] = {
			score = 100 + i, shot = 0, stage = 1, diff = 1, updated = now,
			replay = { checksum = string.format("%08x", i), enc = string.rep("A", 1000), at = i },
		}
	end
	LB.EnforceReplayLimits(state, now)
	local kept = {}
	local total = 0
	for key, entry in pairs(state.entries) do
		for _, rec in pairs(entry.guild) do
			if rec.replay then kept[#kept + 1] = key; total = total + #rec.replay.enc end
		end
	end
	H.check(total <= 2500, "cache byte budget enforced")
	H.eq(#kept, 2, "oldest replicas dropped until under byte budget")
	H.eq(state.entries["p1|r"].guild["1:1"].replay, nil, "oldest p1 dropped")
	H.eq(state.entries["p2|r"].guild["1:1"].replay, nil, "p2 dropped")
	H.eq(state.entries["p3|r"].guild["1:1"].replay, nil, "p3 dropped")
	H.check(state.entries["p4|r"].guild["1:1"].replay ~= nil, "newer p4 kept")
	H.check(state.entries["p5|r"].guild["1:1"].replay ~= nil, "newest p5 kept")
	H.check(state.ownReplays["1:1"] ~= nil and #state.ownReplays["1:1"].enc == 10000,
		"ownReplays unaffected by peer replay byte budget")
	H.assertSerializable(state, "budgeted replay cache plain")

	-- Stale and duplicate replicas drop before useful unique replays.
	local state2 = { entries = {}, ownReplays = {}, lastSync = { guild = 0, server = 0 } }
	local function add2(name, at, checksum, advertised, size)
		local key = name:lower() .. "|r"
		state2.entries[key] = { name = name, realm = "r", class = "", updated = at, guild = {}, server = {} }
		state2.entries[key].guild["1:1"] = {
			score = 100, shot = 0, stage = 1, diff = 1, updated = at,
			replayChecksum = advertised,
			replay = { checksum = checksum, enc = string.rep("B", size or 1000), at = at },
		}
	end
	add2("Stale", 9, "aaaaaaaa", "ffffffff")       -- stale: advertised mismatch
	add2("DupA", 5, "bbbbbbbb", "bbbbbbbb")        -- duplicate replica pair
	add2("DupB", 5, "bbbbbbbb", "bbbbbbbb")
	add2("Unique", 5, "cccccccc", "cccccccc")      -- unique same timestamp
	LB.MAX_REPLAY_CACHE_BYTES = 2500
	LB.EnforceReplayLimits(state2, now)
	H.eq(state2.entries["stale|r"].guild["1:1"].replay, nil, "stale replay dropped first")
	local dupKept, uniqueKept = 0, state2.entries["unique|r"].guild["1:1"].replay ~= nil
	if state2.entries["dupa|r"].guild["1:1"].replay then dupKept = dupKept + 1 end
	if state2.entries["dupb|r"].guild["1:1"].replay then dupKept = dupKept + 1 end
	H.check(uniqueKept, "unique replica kept over duplicate copies")
	H.check(dupKept <= 1, "duplicate replicas trimmed before unique")
	H.assertSerializable(state2, "eviction-order replay cache plain")

	-- Existing count cap and record pruning still apply alongside bytes.
	LB.MAX_REPLAY_CACHE_BYTES = oldBudget
	local state3 = { entries = {}, ownReplays = {}, lastSync = { guild = 0, server = 0 } }
	for i = 1, 20 do
		local key = "q" .. i .. "|r"
		state3.entries[key] = { name = "Q" .. i, realm = "r", class = "", updated = now, guild = {}, server = {} }
		state3.entries[key].guild["1:1"] = {
			score = 100 + i, shot = 0, stage = 1, diff = 1, updated = now,
			replay = { checksum = string.format("%08x", i), enc = string.rep("C", 100), at = i },
		}
	end
	LB.EnforceReplayLimits(state3, now)
	local count3 = 0
	for _, entry in pairs(state3.entries) do
		for _, rec in pairs(entry.guild) do if rec.replay then count3 = count3 + 1 end end
	end
	H.eq(count3, LB.MAX_CACHED_REPLAYS, "count cap still enforced")
	H.eq(state3.entries["q1|r"].guild["1:1"].replay, nil, "oldest dropped by count cap")
	H.check(state3.entries["q20|r"].guild["1:1"].replay ~= nil, "newest kept under count cap")
	H.eq(LB.MAX_REPLAY_CACHE_BYTES, 1024 * 1024, "default configurable byte budget restored")
end

-- ---------------------------------------------------------- board layout includes new buttons
do
	H.check(Play.OpenLeaderboard("guild"), "open board for layout check")
	local bb = Play._GetLeaderboardButtons()
	local layout = Play._GetSubmenuLayout().board
	local function centered(w, h)
		local p = w.points and w.points[#w.points]
		local x, y = (p and p.x or 0), (p and p.y or 0)
		local ww = w.w or 0
		local hh = h or w.h or 0
		return { left = x - ww / 2, right = x + ww / 2, top = y + hh / 2, bottom = y - hh / 2 }
	end
	local function overlaps(a, b)
		return a.left < b.right and b.left < a.right and a.top > b.bottom and b.top > a.bottom
	end
	local widgets = {
		bb.pagePrev, bb.pageLabel, bb.pageNext, bb.watch, bb.cancel, bb.retry,
		bb.refresh, bb.share, bb.back, bb.status, bb.note,
	}
	local rects = {}
	for i = 1, #widgets do
		local w = widgets[i]
		H.check(w ~= nil, "board widget exists " .. i)
		local r = centered(w, w.h or 18)
		H.check(r.left >= -layout.w / 2 and r.right <= layout.w / 2, "widget fits width " .. i)
		H.check(r.top <= layout.h / 2 and r.bottom >= -layout.h / 2, "widget fits height " .. i)
		rects[#rects + 1] = r
	end
	for i = 1, #rects do
		for j = i + 1, #rects do
			H.check(not overlaps(rects[i], rects[j]), "board widgets no overlap (" .. i .. "/" .. j .. ")")
		end
	end
	Play.CloseLeaderboard()
end

H.finish("leaderboard_transport")
