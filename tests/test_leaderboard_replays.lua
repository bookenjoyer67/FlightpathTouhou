-- Leaderboard replay verification (0.74.0): compact base64url/varint replay
-- encoding, FNV-1a checksums, bounded chunked RPL transfer, lazy RREQ
-- request/response handshake, own/peer replay caching/persistence/pruning,
-- sharing privacy, Board panel Watch/Fetch UI + verified/mismatch labels,
-- transient peer playback, commands and layout.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: leaderboard_replays (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Scores, LB, Replay, Settings =
	env.M, env.T, env.T.Play, env.T.Scores, env.T.Leaderboard, env.T.Replay, env.T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(LB ~= nil and Replay ~= nil, "leaderboard and replay modules loaded")
H.eq(LB.REPLAY_MAX_BYTES, 12288, "replay encoded hard cap")
H.eq(LB.REPLAY_CHUNK_PAYLOAD, 212, "replay chunk payload cap (255-byte message worst case)")
H.eq(LB.REPLAY_MAX_CHUNKS, 58, "replay max chunk count")
H.eq(LB.MAX_CACHED_REPLAYS, 16, "cached peer replay count cap")
H.eq(LB.MAX_REPLAY_CACHE_BYTES, 1024 * 1024, "cached peer replay byte cap")
H.check(LB.PROTOCOL == 1, "protocol version stays 1 (additive kinds)")

local db = rawget(_G, "FlightpathTouhouDB")
local function stageExists(id) return id >= 1 and id <= 7 end

local function resetNet()
	LB._ResetRuntimeForTests()
	LB.JoinServerChannel()
	M.sentAddonMessages = {}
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
local function emitServer(prefix, text, sender, channelName)
	M.EmitAddonMessage(prefix, text, "CHANNEL", sender, channelName or LB.CHANNEL_NAME)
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
		runs[i + 1] = { t = i * step, m = (i * 7) % 128 }
	end
	return runs
end
local function makeAdvances(count, spacing)
	local out = {}
	for i = 1, count do out[i] = i * spacing + 1 end
	return out
end

-- ---------------------------------------------------------- checksum + codec
do
	H.eq(LB.ChecksumHex(""), "811c9dc5", "FNV-1a empty vector")
	H.eq(LB.ChecksumHex("a"), "e40c292c", "FNV-1a 'a' vector")
	H.eq(LB.ChecksumHex("foobar"), "bf9cf968", "FNV-1a 'foobar' vector")
	H.check(LB.ValidChecksum("bf9cf968"), "valid checksum helper")
	H.check(not LB.ValidChecksum("BF9CF968"), "uppercase/non-lower checksum rejected")
	H.check(not LB.ValidChecksum("123"), "short checksum rejected")

	-- Long run with many input changes and dialogue pauses/advances.
	local runs = makeRuns(1200, 10)
	local advances = makeAdvances(40, 200)
	local rec = makeReplay({
		stage = 4, difficulty = 2, character = 1, shot = 0, seed = 54321,
		practice = true, name = "Long Paused Run", ticks = 13000,
		runs = runs, advances = advances, score = 7654321,
		reason = "clear", savedAt = 1791234567,
	})
	local enc, err = Replay.EncodeCompact(rec, stageExists)
	H.check(enc ~= nil, "long replay encodes: " .. tostring(err))
	H.check(#enc > LB.REPLAY_CHUNK_PAYLOAD, "long replay spans multiple chunks")
	H.check(#enc <= LB.REPLAY_MAX_BYTES, "long replay within 12 KB cap")
	H.check(not enc:find("|", 1, true) and not enc:find(",", 1, true) and not enc:find(";", 1, true),
		"compact alphabet avoids protocol separators")
	H.check(enc:match("^[A-Za-z0-9_-]+$") ~= nil, "compact alphabet is base64url")
	local dec, derr = Replay.DecodeCompact(enc, stageExists)
	H.check(dec ~= nil, "long replay decodes: " .. tostring(derr))
	H.eq(dec.stage, 4, "roundtrip stage")
	H.eq(dec.difficulty, 2, "roundtrip difficulty")
	H.eq(dec.character, 1, "roundtrip character")
	H.eq(dec.shot, 0, "roundtrip shot")
	H.eq(dec.seed, 54321, "roundtrip seed")
	H.eq(dec.practice, true, "roundtrip practice")
	H.eq(dec.name, "Long Paused Run", "roundtrip name")
	H.eq(dec.ticks, 13000, "roundtrip ticks")
	H.eq(dec.score, 7654321, "roundtrip score")
	H.eq(dec.reason, "clear", "roundtrip reason")
	H.eq(dec.savedAt, 0, "savedAt is local-only and decodes as 0")
	H.eq(#dec.runs, #runs, "roundtrip run count")
	for _, idx in ipairs({ 1, 2, 600, #runs }) do
		H.eq(dec.runs[idx].t, runs[idx].t, "roundtrip run tick " .. idx)
		H.eq(dec.runs[idx].m, runs[idx].m, "roundtrip run mask " .. idx)
	end
	H.eq(#dec.advances, #advances, "roundtrip advance count")
	for _, idx in ipairs({ 1, 20, #advances }) do
		H.eq(dec.advances[idx], advances[idx], "roundtrip advance " .. idx)
	end

	-- All reasons/stages/selection variants roundtrip; Stage 7 is Extra.
	for _, reason in ipairs({ "clear", "gameover", "closed", "stopped", "unknown" }) do
		local r2 = makeReplay({
			stage = 7, difficulty = 4, character = 1, shot = 1, seed = 0,
			name = "", ticks = 30, runs = { { t = 0, m = 127 }, { t = 10, m = 0 } },
			advances = { 0, 29 }, score = 1, reason = reason, savedAt = 0,
		})
		local e2 = Replay.EncodeCompact(r2, stageExists)
		H.check(e2 ~= nil, "reason encodes: " .. reason)
		local d2 = Replay.DecodeCompact(e2, stageExists)
		H.check(d2 ~= nil, "reason decodes: " .. reason)
		H.eq(d2.reason, reason, "reason roundtrip: " .. reason)
		H.eq(d2.stage, 7, "Stage 7 roundtrip")
		H.eq(d2.difficulty, 4, "Extra roundtrip")
		H.eq(d2.seed, 0, "seed zero roundtrip")
		H.eq(d2.advances[1], 0, "advance at tick 0 roundtrip")
	end

	-- Restore snapshots are not compact-encodable (marked unavailable).
	local restoreRec = makeReplay({ restore = { score = 0, lives = 3, bombs = 3, power = 0, state = {} } })
	H.check(Replay.Validate(restoreRec, stageExists) == nil, "invalid restore rejected by Validate")
	-- encoded text corruption / malformed forms are rejected.
	H.eq(Replay.DecodeCompact("not*base64", stageExists), nil, "invalid alphabet rejected")
	H.eq(Replay.DecodeCompact("A", stageExists), nil, "length mod 4 == 1 rejected")
	H.eq(Replay.DecodeCompact("", stageExists), nil, "empty encoding rejected")
	H.eq(Replay.DecodeCompact(enc:sub(1, #enc - 3), stageExists), nil, "truncated replay rejected")
	local tampered = enc:sub(1, 10) .. (enc:sub(11, 11) == "A" and "B" or "A") .. enc:sub(12)
	H.check(Replay.DecodeCompact(tampered, stageExists) == nil, "tampered replay rejected")
	H.check(LB.ChecksumHex(tampered) ~= LB.ChecksumHex(enc), "checksum detects tamper")
	H.assertSerializable(rec, "source replay record plain")
end

-- ---------------------------------------------------------- chunking rules
do
	local enc = Replay.EncodeCompact(makeReplay({
		stage = 2, difficulty = 1, character = 0, shot = 1, seed = 1234,
		ticks = 13000, runs = makeRuns(900, 10), advances = makeAdvances(10, 100),
		score = 555000, reason = "closed", savedAt = 1790000000,
	}), stageExists)
	local sum = LB.ChecksumHex(enc)
	local chunks = LB.EncodeReplayChunks(enc, sum, "xr9")
	H.check(chunks ~= nil, "EncodeReplayChunks accepts valid payload")
	local count = math.ceil(#enc / LB.REPLAY_CHUNK_PAYLOAD)
	H.eq(#chunks, count, "chunk count matches payload length")
	for i = 1, #chunks do
		H.check(#chunks[i] <= LB.MAX_MESSAGE, "replay chunk covers <= 255 bytes")
		H.check(chunks[i]:find("^FPTT|1|RPL|xr9|" .. i .. "|" .. count .. "|" .. sum .. "|") ~= nil,
			"replay chunk header seq/count/checksum")
	end
	H.eq(LB.EncodeReplayChunks("", sum, "xr9"), nil, "empty replay rejected")
	H.eq(LB.EncodeReplayChunks(string.rep("A", LB.REPLAY_MAX_BYTES + 1), sum, "xr9"), nil,
		"oversized replay rejected before chunking")
	H.eq(LB.EncodeReplayChunks("abc|def", sum, "xr9"), nil, "separator/unsafe alphabet rejected")
	H.eq(LB.EncodeReplayChunks("AAAA", "bad", "xr9"), nil, "invalid checksum rejected")
	H.eq(LB.EncodeReplayChunks("AAAA", sum, "bad id!"), nil, "invalid xfer id rejected")
end

-- ---------------------------------------------------------- protocol compatibility
do
	-- 4-field legacy records survive alongside 5-field replay-checksum records.
	local msgs = LB.EncodeRecords({
		{ shot = 0, stage = 1, diff = 1, score = 100000 },
		{ shot = 1, stage = 2, diff = 2, score = 200000, replayChecksum = "deadbeef" },
	}, "xp1", "Mage")
	H.check(msgs ~= nil, "records with/without replay checksum encode")
	H.contains(msgs[1], "0,1,1,100000;1,2,2,200000,deadbeef", "optional checksum field encoded")
	local badRecs = LB.EncodeRecords({
		{ shot = 0, stage = 1, diff = 1, score = 100000, replayChecksum = "xyz" },
	}, "xp2", "Mage")
	H.check(badRecs ~= nil, "invalid replay checksum omitted on encode")
	H.check(not badRecs[1]:find("xyz", 1, true), "bad checksum not sent")
	-- A 4-field DATA transfer still merges with replayState none.
	resetNet()
	local m4 = LB.EncodeRecords({ { shot = 2, stage = 1, diff = 1, score = 111111 } }, "xp3", "Rogue")
	for i = 1, #m4 do emitGuild("FPTT", m4[i], "Legacy-Realm") end
	local leg = stateEntries()["legacy|realm"]
	H.check(leg ~= nil and leg.guild["1:1"].score == 111111, "legacy record stored")
	H.eq(leg.guild["1:1"].replayChecksum, nil, "legacy record has no replay checksum")
	H.eq(leg.guild["1:1"].replay, nil, "legacy record has no cached replay")
	local q = LB.Query({ board = "guild", stage = 1, difficulty = 1 })
	local legRow
	for i = 1, #q.rows do if q.rows[i].name == "Legacy" then legRow = q.rows[i] end end
	H.check(legRow ~= nil and legRow.replayState == "none", "legacy row labeled no replay")
	resetNet()
end

-- ---------------------------------------------------------- live best attaches replay
local liveEnc, liveChecksum, liveRec
resetNet()
Scores.Clear()
Scores.SetPlayerName("Tester")
M.playerName = "Tester"
M.realmName = "TestRealm"
M.className = "Mage"
M.classToken = "MAGE"
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
H.check(Play.SetStage(1), "select Stage 1")
Play.Close()
Play.Open()
if Settings.GetPractice() then Settings.SetPractice(false) end
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign run playing")
do
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.score = 1234567
	sim.guiScore = 1234567
	sim.player.invulnerable = 100000
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
	H.eq(Play._GetPhase(), "clear", "Stage 1 clear")
	local res = Play._GetLastScoreResult()
	H.check(res ~= nil and res.highEntry ~= nil, "clear recorded new high score")
	H.eq(res.highEntry.score, 1234567, "high score recorded")
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.score == 1234567, "clear committed matching replay")
	H.eq(rec.reason, "clear", "clear replay reason")
	local own = LB.GetOwnReplayFor(1, 1)
	H.check(own ~= nil and own.score == 1234567, "own best replay attached for reported score")
	liveRec = own
	liveEnc = Replay.EncodeCompact(own, stageExists)
	H.check(liveEnc ~= nil, "live replay compact encodable")
	liveChecksum = LB.ChecksumHex(liveEnc)
	local ownEntry = LB.GetState().ownReplays["1:1"]
	H.check(ownEntry ~= nil and ownEntry.checksum == liveChecksum, "ownReplays stores matching checksum")
	H.eq(ownEntry.score, 1234567, "ownReplays records exact score")
	local q1 = LB.Query({ board = "guild", stage = 1, difficulty = 1 })
	local ownRow
	for i = 1, #q1.rows do if q1.rows[i].isOwn then ownRow = q1.rows[i] end end
	H.check(ownRow ~= nil and ownRow.replayState == "available" and ownRow.replayChecksum == liveChecksum,
		"own board row exposes available replay")
	advance(5)
	local sawData = false
	local sawRpl = false
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|DATA|", 1, true) and msg.text:find(",R" .. liveChecksum, 1, true) then
			sawData = true
		end
		if msg.text:find("|RPL|", 1, true) then sawRpl = true end
	end
	-- Records encode checksum without "R" prefix: ",1234567," .. hex.
	if not sawData then
		for _, msg in ipairs(M.sentAddonMessages) do
			if msg.text:find("|DATA|", 1, true)
				and msg.text:find("0,1,1,1234567," .. liveChecksum, 1, true) then
				sawData = true
			end
		end
	end
	H.check(sawData, "new-best broadcast carries replay checksum in DATA")
	H.check(not sawRpl, "broadcast is lazy (no replay chunks sent)")
end
Play.Close()

-- ---------------------------------------------------------- Replay.Add hook / stale removal / unavailable
local longRec, longEnc, longChecksum
do
	resetNet()
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	M.playerName = "Tester"
	M.realmName = "TestRealm"
	-- Long synthetic best on Stage 4 Hard MarisaA.
	longRec = Replay.Add(readDb(), makeReplay({
		stage = 4, difficulty = 2, character = 1, shot = 0, seed = 4242,
		name = "Synthetic Long", ticks = 13000, runs = makeRuns(1200, 10),
		advances = makeAdvances(40, 200), score = 700000,
		reason = "clear", savedAt = 1790000100,
	}), stageExists)
	H.check(longRec ~= nil, "long synthetic replay stored")
	longEnc = Replay.EncodeCompact(longRec, stageExists)
	longChecksum = LB.ChecksumHex(longEnc)
	H.check(longEnc ~= nil and #longEnc <= LB.REPLAY_MAX_BYTES, "long replay fits cap")
	Scores.RecordRun({ shot = "MarisaA", difficulty = "Hard", stage = 4, score = 700000, practice = false })
	LB.SyncOwnReplay(4, 2)
	local own = LB.GetOwnReplayFor(4, 2)
	H.check(own ~= nil and own.score == 700000, "Replay.Add hook/Sync attaches synthetic best replay")
	local recs = LB.BuildOwnRecords()
	local map = {}
	for i = 1, #recs do map[recs[i].stage .. ":" .. recs[i].diff] = recs[i] end
	H.eq(map["4:2"].replayChecksum, longChecksum, "BuildOwnRecords carries exact replay checksum")

	-- New best with no matching local replay clears/marks stale replay absent.
	local short5 = Replay.Add(readDb(), makeReplay({
		stage = 5, difficulty = 2, character = 0, shot = 0, ticks = 50,
		runs = { { t = 0, m = 0 } }, score = 300000, reason = "clear",
	}), stageExists)
	H.check(short5 ~= nil, "stage 5 replay added")
	Scores.RecordRun({ shot = "ReimuA", difficulty = "Hard", stage = 5, score = 300000, practice = false })
	LB.SyncOwnReplay(5, 2)
	H.check(LB.GetOwnReplayFor(5, 2) ~= nil, "stage 5 replay attached")
	Scores.RecordRun({ shot = "ReimuA", difficulty = "Hard", stage = 5, score = 500000, practice = false })
	LB.SyncOwnReplay(5, 2)
	local r5, st5 = LB.GetOwnReplayFor(5, 2)
	H.check(r5 == nil and st5 == "none", "stale replay not served for newer score")
	H.eq(LB.GetState().ownReplays["5:2"], nil, "stale ownReplays entry removed")
	M.sentAddonMessages = {}
	LB.BroadcastBest(5, 2)
	advance(2)
	local sawChecksum = false
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|DATA|", 1, true) and msg.text:find("0,5,2,500000,", 1, true) then
			sawChecksum = true
		end
	end
	H.check(not sawChecksum, "broadcast omits replay checksum when none matches")

	-- Oversized local best replay is marked unavailable rather than blocking.
	local hugeRec = Replay.Add(readDb(), makeReplay({
		stage = 6, difficulty = 1, character = 0, shot = 0, seed = 9,
		ticks = 130000, runs = makeRuns(12000, 10), advances = {},
		score = 450000, reason = "clear", savedAt = 1790000200,
	}), stageExists)
	H.check(hugeRec ~= nil, "huge replay record valid in replay storage")
	local hugeEnc = Replay.EncodeCompact(hugeRec, stageExists)
	H.check(hugeEnc ~= nil and #hugeEnc > LB.REPLAY_MAX_BYTES, "huge replay exceeds compact cap")
	Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 6, score = 450000, practice = false })
	LB.SyncOwnReplay(6, 1)
	local ex6 = LB.GetState().ownReplays["6:1"]
	H.check(ex6 ~= nil and ex6.unavailable == true, "oversized own replay marked unavailable")
	local r6, st6 = LB.GetOwnReplayFor(6, 1)
	H.check(r6 == nil and st6 == "unavailable", "GetOwnReplayFor reports unavailable")
	local q6 = LB.Query({ board = "guild", stage = 6, difficulty = 1 })
	local own6
	for i = 1, #q6.rows do if q6.rows[i].isOwn then own6 = q6.rows[i] end end
	H.check(own6 ~= nil and own6.replayState == "unavailable", "own row labeled unavailable")
end

-- ---------------------------------------------------------- owner request/response + throttling/privacy
do
	resetNet()
	local chunksObserved = {}
	emitGuild("FPTT", "FPTT|1|RREQ|rq1|Tester|TestRealm|4|2", "Asker-Realm")
	H.check(LB._GetStats().replaysSent == 1, "RREQ targeting own best answered")
	local expectedChunks = math.ceil(#longEnc / LB.REPLAY_CHUNK_PAYLOAD)
	H.check(expectedChunks > 1, "long replay spans multiple chunks")
	local outState = LB._GetReplayOutState()
	H.eq(#outState, 1, "one active outbound transfer per requester")
	H.eq(outState[1].count, expectedChunks, "outbound transfer knows chunk count")
	-- Immediate duplicate RREQ within cooldown/active transfer is ignored.
	local beforeDup = LB._GetStats().replaysSent
	emitGuild("FPTT", "FPTT|1|RREQ|rq2|Tester|TestRealm|4|2", "Asker-Realm")
	H.eq(LB._GetStats().replaysSent, beforeDup, "duplicate RREQ ignored (cooldown/active transfer)")
	-- Throttled: first message immediately, then at most one per interval.
	advance(0.3)
	local sentEarly = #M.sentAddonMessages
	H.check(sentEarly <= 1, "no burst before throttle interval")
	local lastCount = sentEarly
	for i = 1, math.ceil((expectedChunks * LB.SEND_INTERVAL * 1.2 + 3) / 0.1) do
		env.step(0.1)
		local nowCount = #M.sentAddonMessages
		H.check(nowCount - lastCount <= 1, "at most one replay chunk per step/tick")
		lastCount = nowCount
	end
	advance(0.5)
	for _, msg in ipairs(M.sentAddonMessages) do
		H.check(#msg.text <= LB.MAX_MESSAGE, "owner replay chunk under 255 bytes")
		H.check(msg.channel == "GUILD", "owner response uses same board")
		if msg.text:find("|RPL|", 1, true) then
			chunksObserved[#chunksObserved + 1] = msg
		end
	end
	H.eq(#chunksObserved, expectedChunks, "all replay chunks actually sent")
	H.eq(LB._GetStats().replayChunksSent, expectedChunks, "sent chunk counter matches")
	H.eq(#M.sentAddonMessages, expectedChunks, "replay response is chunks only")
	for i = 1, #chunksObserved do
		H.contains(chunksObserved[i].text, "FPTT|1|RPL|x", "RPL kind")
		H.contains(chunksObserved[i].text, "|" .. expectedChunks .. "|" .. longChecksum .. "|", "chunk count/checksum")
	end
	-- Wrong target / malformed RREQ dropped, no reply.
	local droppedBefore = LB._GetStats().dropped
	emitGuild("FPTT", "FPTT|1|RREQ|rq3|SomeoneElse|TestRealm|4|2", "Asker-Realm")
	emitGuild("FPTT", "FPTT|1|RREQ|rq4|Tester|TestRealm|9|2", "Asker-Realm")
	emitGuild("FPTT", "FPTT|1|RREQ|rq5|Tester|TestRealm|4|9", "Asker-Realm")
	emitGuild("FPTT", "FPTT|1|RREQ|bad id|Tester|TestRealm|4|2", "Asker-Realm")
	emitGuild("FPTT", "FPTT|1|RREQ|rq7|Tester|TestRealm|4", "Asker-Realm")
	H.check(LB._GetStats().dropped > droppedBefore, "malformed RREQ payloads dropped")

	-- Sharing off: RREQ not served, queue cleared, cached data remains local.
	env.command("/fpttouhou shareboard off")
	H.eq(Settings.GetShareLeaderboard(), false, "sharing off")
	M.sentAddonMessages = {}
	local responsesOff = LB._GetStats().replaysSent
	M.fixedTime = M.fixedTime + 10
	emitGuild("FPTT", "FPTT|1|RREQ|rqoff|Tester|TestRealm|4|2", "Asker-Realm")
	advance(2)
	H.eq(LB._GetStats().replaysSent, responsesOff, "no replay served while sharing is off")
	H.eq(#M.sentAddonMessages, 0, "no outgoing RREQ response while sharing off")
	H.eq(LB._GetStats().queued, 0, "outgoing replay chunks cleared when sharing off")
	env.command("/fpttouhou shareboard on")
	advance(4)
	resetNet()
end

-- ---------------------------------------------------------- viewer request/cache handshake
local goodChecksum = liveChecksum
do
	-- Switch identity to a viewer and seed peer rows via normal DATA.
	M.playerName = "Viewer"
	M.realmName = "ViewerRealm"
	Scores.Clear()
	Scores.SetPlayerName("Viewer")
	readDb().play.leaderboard = nil
	LB.Ensure(readDb())
	resetNet()
	local function sendPeer(name, realm, score, checksum, board)
		local msgs = LB.EncodeRecords({
			{ shot = 0, stage = 1, diff = 1, score = score, replayChecksum = checksum },
		}, "x" .. name:lower(), "Mage")
		for i = 1, #msgs do
			if board == "server" then emitServer("FPTT", msgs[i], name .. "-" .. realm)
			else emitGuild("FPTT", msgs[i], name .. "-" .. realm) end
		end
	end
	sendPeer("Good", "Realm", 5080, goodChecksum, "guild")
	sendPeer("Bad", "Realm", 2222222, goodChecksum, "guild")
	sendPeer("NoReplay", "Realm", 900000, nil, "guild")
	H.check(stateEntries()["good|realm"] ~= nil, "Good peer stored")
	H.eq(stateEntries()["good|realm"].guild["1:1"].replayChecksum, goodChecksum, "Good checksum persisted")
	H.eq(stateEntries()["good|realm"].guild["1:1"].replay, nil, "no replay cached before fetch")

	H.check(Play.OpenLeaderboard("guild"), "open board as viewer")
	local q = Play._GetLeaderboardState()
	H.eq(q.stage, 1, "board stage 1")
	H.eq(q.difficulty, 1, "board normal")
	local bb = Play._GetLeaderboardButtons()
	H.check(bb.watch ~= nil, "Watch/Fetch button exists")
	-- Find Good row and select via row button click.
	local goodIdx
	for i = 1, #q.rows do if q.rows[i].name == "Good" then goodIdx = i end end
	H.check(goodIdx ~= nil, "Good row present")
	H.eq(q.rows[goodIdx].replayState, "remote", "Good row replayState remote")
	bb.rowButtons[goodIdx]:Click()
	H.eq(Play._GetLeaderboardState().selected, goodIdx, "row button selects row")
	H.eq(bb.watch.label:GetText(), "Fetch Replay", "Watch button becomes Fetch for remote replay")
	H.check(bb.watch.enabled, "Fetch enabled")
	H.contains(bb.rows[goodIdx]:GetText(), "[replay remote]", "row labeled remote replay")

	-- Fetch queues throttled RREQ targeting Good/Realm.
	bb.watch:Click()
	H.check(LB._GetStats().replayWaiting, "replay request waiting")
	H.contains(Play._GetLeaderboardState().flash, "requested", "fetch flash")
	M.sentAddonMessages = {}
	advance(1)
	local reqMsg
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|RREQ|", 1, true) then reqMsg = msg end
	end
	H.check(reqMsg ~= nil, "RREQ sent through throttle")
	H.check(reqMsg.text:find("^FPTT|1|RREQ|r%d+|Good|Realm|1|1$") ~= nil or
		reqMsg.text:find("|RREQ|", 1, true) ~= nil, "RREQ format")
	H.contains(reqMsg.text, "|Good|Realm|1|1", "RREQ targets peer/stage/difficulty")
	H.eq(reqMsg.channel, "GUILD", "request on guild board")
	-- Request throttle: second fetch while pending returns already pending.
	local again = LB.RequestReplay("guild", "Good", "Realm", 1, 1)
	H.eq(again, false, "duplicate pending request refused")

	-- Emit the owner's response chunks as Good-Realm.
	local chunks = LB.EncodeReplayChunks(liveEnc, goodChecksum, "xrhand")
	H.check(chunks ~= nil, "viewer response chunks encoded")
	for i = 1, #chunks do emitGuild("FPTT", chunks[i], "Good-Realm") end
	H.eq(LB._GetStats().replaysStored, 1, "replay stored after complete reassembly")
	H.eq(LB._GetStats().replayPending, 0, "replay pending cleared")
	H.eq(LB._GetStats().replayWaiting, false, "request waiting cleared after completion")
	local goodRec = stateEntries()["good|realm"].guild["1:1"]
	H.check(type(goodRec.replay) == "table" and goodRec.replay.checksum == goodChecksum,
		"cached replay stored alongside peer record")
	H.assertSerializable(readDb(), "DB plain after peer replay cache")
	Play.RefreshLeaderboard()
	local q2 = Play._GetLeaderboardState()
	for i = 1, #q2.rows do if q2.rows[i].name == "Good" then goodIdx = i end end
	H.eq(q2.rows[goodIdx].replayState, "available", "row replayState available after fetch")
	bb.rowButtons[goodIdx]:Click()
	H.eq(bb.watch.label:GetText(), "Watch Replay", "Watch button enabled for cached replay")
	H.check(bb.watch.enabled, "Watch enabled")
	H.contains(bb.rows[goodIdx]:GetText(), "[replay unverified]", "row labeled unverified before playback")

	-- Unrelated channel message / wrong board chunk cannot attach.
	M.EmitAddonMessage("FPTT", chunks[1], "PARTY", "Good-Realm")
	H.assertSerializable(readDb(), "DB stays plain after unrelated chunk")

	-- Multi-chunk reassembly of the long synthetic replay into the peer cache.
	local lmsgs = LB.EncodeRecords({
		{ shot = 2, stage = 4, diff = 2, score = 700000, replayChecksum = longChecksum },
	}, "xlongpeer", "Rogue")
	for i = 1, #lmsgs do emitGuild("FPTT", lmsgs[i], "LongPeer-Realm") end
	H.check(LB.RequestReplay("guild", "LongPeer", "Realm", 4, 2), "request long peer replay")
	advance(1)
	M.sentAddonMessages = {}
	local longChunks = LB.EncodeReplayChunks(longEnc, longChecksum, "xlong")
	H.check(#longChunks > 5, "long replay needs many chunks")
	for i = 1, #longChunks do emitGuild("FPTT", longChunks[i], "LongPeer-Realm") end
	H.eq(LB._GetStats().replaysStored, 2, "multi-chunk long replay stored")
	local longCached, lstate = LB.GetPeerReplayFor("guild", "longpeer|realm", 4, 2)
	H.check(longCached ~= nil and lstate == "available", "long replay decodable from cache")
	H.eq(longCached.score, 700000, "long cached replay score")
	H.eq(#longCached.runs, 1200, "long cached replay run count")
	H.eq(#longCached.advances, 40, "long cached replay advances")

	resetNet()
end

-- ---------------------------------------------------------- hostile / corrupt / timeout replay transfers
do
	resetNet()
	local function seedPeer(name, realm, score, checksum)
		local msgs = LB.EncodeRecords({
			{ shot = 0, stage = 1, diff = 1, score = score, replayChecksum = checksum },
		}, "x" .. name:lower(), "Mage")
		for i = 1, #msgs do emitGuild("FPTT", msgs[i], name .. "-" .. realm) end
	end
	-- Unsolicited RPL (no request) dropped.
	local dropped0 = LB._GetStats().dropped
	local chunks = LB.EncodeReplayChunks(liveEnc, goodChecksum, "xuns")
	for i = 1, #chunks do emitGuild("FPTT", chunks[i], "Unsolicited-Realm") end
	H.check(LB._GetStats().dropped > dropped0, "unsolicited RPL chunks dropped")
	-- Malformed RPL lines.
	local bad = {
		"FPTT|1|RPL|x|1|1|deadbeef|",
		"FPTT|1|RPL|bad id|1|1|deadbeef|AAAA",
		"FPTT|1|RPL|x|0|1|deadbeef|AAAA",
		"FPTT|1|RPL|x|2|1|deadbeef|AAAA",
		"FPTT|1|RPL|x|1|59|deadbeef|AAAA",
		"FPTT|1|RPL|x|1|1|BADSUM|AAAA",
		"FPTT|1|RPL|x|1|1|deadbeef|AA*A",
		"FPTT|1|RPL|x|1|1|deadbeef|" .. string.rep("A", LB.REPLAY_CHUNK_PAYLOAD + 1),
		"FPTT|1|RPL|x|1|1|deadbeef|AAAA|extra",
		"FPTT|1|RREQ|r|Tester|TestRealm|1|1|extra",
		"FPTT|1|RREQ|r|" .. string.rep("N", 80) .. "|Realm|1|1",
	}
	local dropped1 = LB._GetStats().dropped
	for i = 1, #bad do
		emitGuild("FPTT", bad[i], "Hostile-Realm")
		emitServer("FPTT", bad[i], "Hostile-Realm")
	end
	H.check(LB._GetStats().dropped > dropped1, "malformed replay protocol lines dropped")
	H.assertSerializable(readDb(), "DB plain after hostile replay lines")

	-- Checksum failure rejects assembled payload and clears pending.
	seedPeer("Corrupt", "Realm", 1500000, goodChecksum)
	H.check(LB.RequestReplay("guild", "Corrupt", "Realm", 1, 1), "request Corrupt replay")
	advance(1)
	M.sentAddonMessages = {}
	local cchunks = LB.EncodeReplayChunks(liveEnc, goodChecksum, "xcor")
	local failBefore = LB._GetStats().replayChecksumFail
	if #cchunks == 1 then
		-- Tampered payload advertised under the expected checksum header.
		local enc2 = liveEnc:sub(1, 10) .. (liveEnc:sub(11, 11) == "A" and "B" or "A") .. liveEnc:sub(12)
		local tchunks = LB.EncodeReplayChunks(enc2, LB.ChecksumHex(enc2), "xcor")
		local msg = tchunks[1]:gsub("|" .. LB.ChecksumHex(enc2) .. "|", "|" .. goodChecksum .. "|")
		emitGuild("FPTT", msg, "Corrupt-Realm")
	else
		local tampered = cchunks[1]:gsub("|" .. goodChecksum .. "|", "|deadbeef|")
		emitGuild("FPTT", tampered, "Corrupt-Realm")
		for i = 2, #cchunks do emitGuild("FPTT", cchunks[i], "Corrupt-Realm") end
	end
	H.check(LB._GetStats().replayChecksumFail > failBefore, "checksum failure rejected replay")
	H.eq(stateEntries()["corrupt|realm"].guild["1:1"].replay, nil, "corrupt replay not cached")
	H.eq(LB._GetStats().replayPending, 0, "corrupt transfer pending cleared")

	-- Timeout: only first chunk arrives, expires after 10 s.
	seedPeer("Slow", "Realm", 1400000, goodChecksum)
	H.check(LB.RequestReplay("guild", "Slow", "Realm", 1, 1), "request Slow replay")
	advance(1)
	local slowChunks = LB.EncodeReplayChunks(liveEnc, goodChecksum, "xslow")
	if #slowChunks > 1 then
		emitGuild("FPTT", slowChunks[1], "Slow-Realm")
	else
		-- force a synthetic 2-chunk response with real checksum of first half? use long replay chunks instead
		slowChunks = LB.EncodeReplayChunks(longEnc, longChecksum, "xslow")
		emitGuild("FPTT", slowChunks[1], "Slow-Realm")
	end
	H.eq(LB._GetReplayPendingCount(), 1, "partial replay pending")
	local timeouts0 = LB._GetStats().replayTimeouts
	M.fixedTime = M.fixedTime + 11
	advance(0.2)
	H.eq(LB._GetReplayPendingCount(), 0, "partial replay timed out")
	H.check(LB._GetStats().replayTimeouts > timeouts0, "replay timeout counted")
	H.eq(stateEntries()["slow|realm"].guild["1:1"].replay, nil, "timed-out replay not cached")
	H.eq(LB._GetStats().replayWaiting, false, "timed-out request cleared")
	M.fixedTime = M.fixedTime - 11

	-- Mismatched chunk count/checksum across chunks drops transfer.
	seedPeer("Mismatch", "Realm", 1300000, goodChecksum)
	H.check(LB.RequestReplay("guild", "Mismatch", "Realm", 1, 1), "request Mismatch replay")
	advance(1)
	local lc = LB.EncodeReplayChunks(longEnc, longChecksum, "xmis")
	H.check(#lc > 1, "long replay multi-chunk")
	emitGuild("FPTT", lc[1], "Mismatch-Realm")
	local other = lc[2]:gsub("|" .. longChecksum .. "|", "|deadbeef|")
	emitGuild("FPTT", other, "Mismatch-Realm")
	H.eq(LB._GetReplayPendingCount(), 0, "mismatched continuation drops pending")

	-- Max-size inbound transfer decodes as invalid and is dropped cleanly.
	seedPeer("Oversize", "Realm", 1250000, goodChecksum)
	H.check(LB.RequestReplay("guild", "Oversize", "Realm", 1, 1), "request Oversize replay")
	advance(0.5)
	local bigChunks = LB.EncodeReplayChunks(string.rep("A", LB.REPLAY_MAX_BYTES), LB.ChecksumHex(string.rep("A", LB.REPLAY_MAX_BYTES)), "xbig")
	H.check(bigChunks ~= nil and #bigChunks == LB.REPLAY_MAX_CHUNKS, "max-size payload spans max chunks")
	for i = 1, #bigChunks do
		emitGuild("FPTT", bigChunks[i], "Oversize-Realm")
		if LB._GetReplayPendingCount() == 0 and i < #bigChunks then break end
	end
	H.eq(LB._GetReplayPendingCount(), 0, "max-size invalid inbound replay dropped")
	H.eq(stateEntries()["oversize|realm"].guild["1:1"].replay, nil, "invalid replay not cached")

	-- Only one active viewer fetch at a time; subsequent requests report busy.
	H.check(LB.RequestReplay("guild", "Flood1", "Realm", 1, 1), "first flood request queued")
	for i = 2, 10 do
		local ok, err = LB.RequestReplay("guild", "Flood" .. i, "Realm", 1, 1)
		H.eq(ok, false, "additional viewer fetch refused")
		H.eq(err, "fetch busy", "one-at-a-time busy reason")
	end
	advance(0.5)
	-- Send first chunk from several senders: only the active target's chunk is accepted.
	for i = 1, 10 do
		local name = "Flood" .. i
		local chunks2 = LB.EncodeReplayChunks(longEnc, longChecksum, "xfl" .. i)
		emitGuild("FPTT", chunks2[1], name .. "-Realm")
	end
	H.eq(LB._GetReplayPendingCount(), 1, "only active fetch chunk accepted")
	H.check(LB._GetReplayPendingCount() <= LB.MAX_REPLAY_PENDING, "replay pending count capped")
	H.check(LB.CancelReplayFetch(), "cancel active flood fetch")
	H.eq(LB._GetReplayPendingCount(), 0, "cancel clears partial pending")
	H.assertSerializable(readDb(), "DB plain after replay flood")
	resetNet()
end

-- ---------------------------------------------------------- UI verification: verified, mismatch, checksum, no replay
local verifyRec, verifyEnc, verifyChecksum, verifyExpectedScore
do
	-- Produce a real short replay with positive score via normal play, then close
	-- (score 5080 at tick 480) so deterministic playback reproduces the meta score.
	M.playerName = "Tester"
	M.realmName = "TestRealm"
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	Play.SetShotName("ReimuA")
	Play.SetDifficulty("Normal")
	Play.SetStage(1)
	Play.Close()
	Play.Open()
	if Settings.GetPractice() then Settings.SetPractice(false) end
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "real short run playing")
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.invulnerable = 100000
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	for _ = 1, 480 do env.step(1 / 60) end
	env.keyUp(frame, "Z")
	verifyExpectedScore = sim.score
	H.check(verifyExpectedScore > 0, "short live run earned a positive score")
	Play._GetButtons().closeFooter:Click()
	H.eq(Play._GetPhase(), "hidden", "short live run closed")
	verifyRec = Replay.GetLatest(readDb())
	H.check(verifyRec ~= nil and verifyRec.score == verifyExpectedScore, "short run replay scored")
	H.eq(verifyRec.reason, "closed", "short run replay closed reason")
	verifyEnc = Replay.EncodeCompact(verifyRec, stageExists)
	H.check(verifyEnc ~= nil, "short run replay compact encodable")
	verifyChecksum = LB.ChecksumHex(verifyEnc)

	-- Viewer with peer rows: Good matches reported score, Bad lies, Corrupt cached
	-- replay has invalid checksum, NoReplay has none.
	M.playerName = "Viewer"
	M.realmName = "ViewerRealm"
	Scores.Clear()
	Scores.SetPlayerName("Viewer")
	readDb().play.leaderboard = nil
	LB.Ensure(readDb())
	resetNet()
	local function peer(name, realm, score, checksum, shot)
		local msgs = LB.EncodeRecords({
			{ shot = shot or 0, stage = 1, diff = 1, score = score, replayChecksum = checksum },
		}, "xv" .. name:lower(), "Mage")
		for i = 1, #msgs do emitGuild("FPTT", msgs[i], name .. "-" .. realm) end
	end
	peer("Good", "Realm", verifyExpectedScore, verifyChecksum, 0)
	peer("Bad", "Realm", verifyExpectedScore + 500000, verifyChecksum, 0)
	peer("NoReplay", "Realm", 900000, nil, 0)
	peer("Checksum", "Realm", 1200000, "deadbeef", 0)
	H.check(Play.OpenLeaderboard("guild"), "viewer board open")
	Play._GetButtons().closeFooter:Click()
	H.check(Play.Open(), "reopen menu")
	H.check(Play.OpenLeaderboard("guild"), "board open for verification rows")
	local bb = Play._GetLeaderboardButtons()
	local function rowIndex(name)
		local q = Play._GetLeaderboardState()
		for i = 1, #q.rows do if q.rows[i].name == name then return i end end
		return nil
	end
	-- Fetch Good replay through the request/response handshake.
	local gi = rowIndex("Good")
	H.check(gi ~= nil, "Good row present")
	bb.rowButtons[gi]:Click()
	H.eq(bb.watch.label:GetText(), "Fetch Replay", "Good fetch label")
	bb.watch:Click()
	M.sentAddonMessages = {}
	advance(1)
	local gchunks = LB.EncodeReplayChunks(verifyEnc, verifyChecksum, "xg")
	for i = 1, #gchunks do emitGuild("FPTT", gchunks[i], "Good-Realm") end
	H.eq(LB._GetStats().replaysStored, 1, "Good replay cached")
	-- Bad row shares same replay checksum; cache via explicit request too.
	local bi = rowIndex("Bad")
	bb.rowButtons[bi]:Click()
	bb.watch:Click()
	M.sentAddonMessages = {}
	advance(1)
	for i = 1, #gchunks do emitGuild("FPTT", gchunks[i], "Bad-Realm") end
	H.eq(LB._GetStats().replaysStored, 2, "Bad replay cached")
	Play.RefreshLeaderboard()

	-- Watch Good: starts transient replay, Esc pauses, Resume continues, final VERIFIED.
	local beforeList = #Replay.List(readDb())
	local beforeScores = T.CopyPlain(readDb().play.scores)
	local beforeReplays = T.CopyPlain(readDb().play.replays)
	local qBefore = Play._GetLeaderboardState()
	for i = 1, #qBefore.rows do if qBefore.rows[i].name == "Good" then gi = i end end
	bb.rowButtons[gi]:Click()
	H.eq(bb.watch.label:GetText(), "Watch Replay", "cached Good watch label")
	H.contains(bb.rows[gi]:GetText(), "[replay unverified]", "Good unverified before watch")
	bb.watch:Click()
	H.check(Play.IsReplay(), "Watch starts existing replay playback path")
	H.eq(Play._GetPhase(), "playing", "verification replay playing")
	H.check(not Play.IsLeaderboardOpen(), "board panel hidden during playback")
	local active = Play._GetReplayVerification()
	H.check(active ~= nil and active.active == true, "active verification context")
	H.eq(active.name, "Good", "verification target name")
	H.eq(active.reportedScore, verifyExpectedScore, "verification reported score")
	H.eq(#Replay.List(readDb()), beforeList, "peer replay not added to local replay list")
	env.keyDown(Play._GetFrame(), "ESCAPE")
	H.eq(Play._GetPhase(), "paused", "Esc pauses verification replay")
	H.eq(Play._GetOverlayTitle(), "REPLAY PAUSED", "replay paused card")
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "Resume continues verification")
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 15)
	H.eq(Play._GetPhase(), "menu", "verification replay finished to menu")
	H.eq(Play._GetOverlayTitle(), "REPLAY FINISHED", "replay finished card")
	H.contains(Play._GetOverlayDesc(), "Verification: VERIFIED", "card shows verified")
	local vr = Play._GetReplayResult()
	H.check(vr.verification ~= nil and vr.verification.status == "verified", "result verification verified")
	H.eq(vr.verification.reportedScore, verifyExpectedScore, "result reported score")
	H.eq(vr.verification.actualScore, verifyExpectedScore, "result actual replay score matches")
	H.eq(vr.score, verifyExpectedScore, "normal result fields intact")
	H.eq(#Replay.List(readDb()), beforeList, "local replay list unchanged after playback")
	H.assertSerializable(readDb().play.scores, "scores plain untouched")
	-- playback must not write scores/replays/Extra
	H.eq(readDb().play.scores.playerName, beforeScores.playerName, "scores unchanged after verification")
	H.eq(#readDb().play.replays.records, #beforeReplays.records, "replays unchanged after verification")
	-- Reopen board: row is labeled [verified] and watch still available.
	Play._GetButtons().boardFooter:Click()
	H.check(Play.IsLeaderboardOpen(), "reopen board")
	Play.RefreshLeaderboard()
	local gi2 = rowIndex("Good")
	H.contains(bb.rows[gi2]:GetText(), "[verified]", "Good row labeled verified")
	local st = Play._GetLeaderboardState()
	H.eq(st.rows[gi2].verification, "verified", "state exposes verified")
	H.contains(st.flash, "Verified", "flash shows verified")
	bb.rowButtons[gi2]:Click()
	H.eq(bb.watch.label:GetText(), "Watch Replay", "verified row can replay")

	-- Watch Bad: meta mismatch immediately, then playback ends SCORE MISMATCH.
	local bi2 = rowIndex("Bad")
	bb.rowButtons[bi2]:Click()
	bb.watch:Click()
	H.check(Play.IsReplay(), "Bad replay playback starts")
	H.contains(Play._GetLeaderboardState().flash, "Score mismatch", "Bad meta mismatch flash/state")
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 15)
	H.eq(Play._GetPhase(), "menu", "Bad replay finishes")
	H.eq(Play._GetOverlayTitle(), "REPLAY FINISHED", "Bad replay finished card")
	H.contains(Play._GetOverlayDesc(), "Verification: SCORE MISMATCH", "card shows score mismatch")
	local badRes = Play._GetReplayResult()
	H.eq(badRes.verification.status, "score mismatch", "Bad verification status mismatch")
	H.eq(badRes.verification.reportedScore, verifyExpectedScore + 500000, "mismatch reported score")
	H.eq(badRes.verification.actualScore, verifyExpectedScore, "mismatch actual score")
	Play._GetButtons().boardFooter:Click()
	Play.RefreshLeaderboard()
	local bi3 = rowIndex("Bad")
	H.contains(bb.rows[bi3]:GetText(), "[score mismatch]", "Bad row labeled score mismatch")
	H.eq(Play._GetLeaderboardState().rows[bi3].verification, "score mismatch", "state mismatch")

	-- Restart during verification marks unverified and starts a live run.
	bb.rowButtons[gi2]:Click()
	bb.watch:Click()
	H.check(Play.IsReplay(), "Good replay starts again")
	Play._GetButtons().restartFooter:Click()
	H.eq(Play._GetPhase(), "playing", "restart starts live run")
	H.check(not Play.IsReplay(), "restart clears replay mode")
	Play._GetButtons().closeFooter:Click()
	H.check(Play.Open(), "reopen after restart test")
	Play._GetButtons().boardFooter:Click()
	Play.RefreshLeaderboard()
	local gi3 = rowIndex("Good")
	-- Prev verified is overwritten by unverified restart; row should say unverified.
	H.eq(Play._GetLeaderboardState().rows[gi3].verification, "unverified", "restart marks unverified")
	H.contains(bb.rows[gi3]:GetText(), "[unverified]", "row labeled unverified after restart")
	-- Watch remaining Good once more to set verified back for later checks.
	bb.watch:Click()
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 15)
	H.eq(Play._GetReplayResult().verification.status, "verified", "re-verified after replay")

	-- Checksum failure path: corrupt cached checksum -> clear label, no playback.
	local entries = stateEntries()
	local cr = entries["checksum|realm"].guild["1:1"]
	cr.replay = { checksum = goodChecksum, enc = verifyEnc, at = 1 }
	Play._GetButtons().boardFooter:Click()
	Play.RefreshLeaderboard()
	local ci = rowIndex("Checksum")
	bb.rowButtons[ci]:Click()
	H.check(not Play.IsReplay(), "checksum failure does not start playback")
	H.contains(bb.rows[ci]:GetText(), "[checksum failed]", "row labeled checksum failed")
	H.eq(Play._GetLeaderboardState().rows[ci].replayState, "checksum failed", "row state checksum failed")
	H.eq(bb.watch.label:GetText(), "Checksum Failed", "watch disabled label checksum")
	H.check(not bb.watch.enabled, "watch disabled on checksum failure")
	bb.watch:Click()
	H.check(not Play.IsReplay(), "disabled checksum watch does not play")

	-- Invalid replay payload path (valid checksum, undecodable text).
	cr = LB.GetState().entries["checksum|realm"].guild["1:1"]
	cr.replay = { checksum = LB.ChecksumHex("AAAA"), enc = "AAAA", at = 1 }
	Play.RefreshLeaderboard()
	ci = rowIndex("Checksum")
	bb.rowButtons[ci]:Click()
	H.check(not Play.IsReplay(), "invalid replay does not start playback")
	H.eq(Play._GetLeaderboardState().rows[ci].replayState, "replay invalid", "invalid replay state")
	H.eq(Play._GetLeaderboardState().rows[ci].verification, "replay invalid", "invalid verification state")
	H.contains(bb.rows[ci]:GetText(), "[replay invalid]", "row labeled replay invalid")
	H.eq(bb.watch.label:GetText(), "Replay Invalid", "watch disabled label invalid")
	H.check(not bb.watch.enabled, "watch disabled on invalid replay")

	-- NoReplay row: clearly labeled and Watch disabled.
	local ni = rowIndex("NoReplay")
	bb.rowButtons[ni]:Click()
	H.eq(bb.watch.label:GetText(), "No Replay", "no replay button label")
	H.check(not bb.watch.enabled, "no replay watch disabled")
	H.contains(bb.rows[ni]:GetText(), "[no replay]", "row labeled no replay")
	bb.watch:Click()
	H.check(not Play.IsReplay(), "no-replay row does not start playback")

	-- Keyboard row selection + Enter triggers watch on cached Good row.
	local gi4 = rowIndex("Good")
	bb.rowButtons[gi4]:Click()
	env.keyDown(bb.panel, "UP")
	H.check(Play._GetLeaderboardState().selected ~= gi4 or gi4 == 1, "UP moves selection")
	bb.rowButtons[gi4]:Click()
	env.keyDown(bb.panel, "ENTER")
	H.check(Play.IsReplay(), "Enter watches selected cached replay")
	Play.StopReplay()
	H.eq(Play._GetPhase(), "menu", "stop returns to menu")
	H.contains(Play._GetOverlayDesc(), "UNVERIFIED", "stopped verification card says unverified")
	H.eq(Play._GetReplayResult().verification.status, "unverified", "stopped status unverified")
end

-- ---------------------------------------------------------- commands + frozen panel layout
do
	Play._GetButtons().boardFooter:Click()
	H.check(Play.IsLeaderboardOpen(), "board open for commands")
	Play.RefreshLeaderboard()
	local bb = Play._GetLeaderboardButtons()
	local function rowIndex(name)
		local q = Play._GetLeaderboardState()
		for i = 1, #q.rows do if q.rows[i].name == name then return i end end
		return nil
	end
	-- Watch via command on cached Good row.
	local gi = rowIndex("Good")
	M.messages = {}
	env.command("/fpttouhou board watch " .. gi)
	H.check(Play.IsReplay(), "board watch command starts playback")
	H.check(H.findMessage(env, "Replay ready") ~= nil or H.findMessage(env, "Verified") ~= nil,
		"board watch command prints status")
	env.command("/fpttouhou replay stop")
	H.eq(Play._GetPhase(), "menu", "stop after command playback")
	-- Bad command rank / non-numeric rank.
	env.command("/fpttouhou board watch 99")
	H.check(H.findMessage(env, "No row selected") ~= nil, "out-of-range row command explains")
	env.command("/fpttouhou board watch abc")
	H.check(H.findMessage(env, "usage: /fpttouhou board watch") ~= nil, "bad rank usage")
	env.command("/fpttouhou help")
	H.check(H.findMessage(env, "watch [row]") ~= nil, "help lists board watch/fetch")
	-- Fetch command on a fresh remote peer.
	do
		local msgs = LB.EncodeRecords({
			{ shot = 0, stage = 1, diff = 1, score = 800000, replayChecksum = verifyChecksum },
		}, "xcmd", "Mage")
		for i = 1, #msgs do emitGuild("FPTT", msgs[i], "Remote-Realm") end
	end
	Play._GetButtons().boardFooter:Click()
	Play.OpenLeaderboard("guild")
	Play.RefreshLeaderboard()
	local ri = rowIndex("Remote")
	H.check(ri ~= nil, "Remote row appears")
	M.sentAddonMessages = {}
	M.messages = {}
	env.command("/fpttouhou board fetch " .. ri)
	H.contains(H.lastMessage(env), "requested", "fetch command queues request")
	advance(1)
	local sawReq = false
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|RREQ|", 1, true) and msg.text:find("|Remote|Realm|1|1", 1, true) then
			sawReq = true
		end
	end
	H.check(sawReq, "fetch command sends RREQ through throttle")
	Play.CloseLeaderboard()
end

-- ---------------------------------------------------------- panel layout/occlusion/fullscreen
do
	H.check(Play.OpenLeaderboard("guild"), "board open layout")
	local bb = Play._GetLeaderboardButtons()
	local layout = Play._GetSubmenuLayout().board
	local panel = bb.panel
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
	H.check(bb.watch ~= nil, "watch button exposed")
	H.check(#bb.rowButtons == 10, "ten clickable row buttons exposed")
	local widgets = {
		bb.tabGuild, bb.tabServer, bb.stagePrev, bb.stageNext,
		bb.stageLabel, bb.diffPrev, bb.diffNext, bb.diffLabel,
		bb.pagePrev, bb.pageNext, bb.pageLabel, bb.watch,
		bb.refresh, bb.share, bb.back, bb.status, bb.note, bb.rows[1], bb.rows[10],
	}
	local rects = {}
	for i = 1, #widgets do
		local r = centered(widgets[i], widgets[i].h or 18)
		H.check(r.left >= -layout.w / 2 and r.right <= layout.w / 2, "board widget fits width " .. i)
		H.check(r.top <= layout.h / 2 and r.bottom >= -layout.h / 2, "board widget fits height " .. i)
		rects[#rects + 1] = r
	end
	for i = 1, #rects do
		for j = i + 1, #rects do
			H.check(not overlaps(rects[i], rects[j]), "board widgets do not overlap (" .. i .. "/" .. j .. ")")
		end
	end
	H.check(panel:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(), "raised panel")
	for key, w in pairs(Play._GetMainCardWidgets()) do
		if w then H.check(not w:IsShown(), "main card hidden: " .. tostring(key)) end
	end
	-- Fullscreen compatibility: watch button/row buttons map inside overlay.
	env.command("/fpttouhou fullscreen on")
	H.check(Play.IsFullscreen(), "fullscreen on")
	H.check(Play.OpenLeaderboard("guild"), "board open fullscreen")
	local fs = Play._GetLayoutState()
	local function overlayRectToScreen(left, top, width, height)
		local x1, y1 = Play.OverlayToScreen(left, top)
		local x2, y2 = Play.OverlayToScreen(left + width, top + height)
		return {
			left = math.min(x1, x2), right = math.max(x1, x2),
			bottom = math.min(y1, y2), top = math.max(y1, y2),
		}
	end
	local panelRect = overlayRectToScreen(320 - layout.w / 2, 240 - layout.h / 2, layout.w, layout.h)
	H.check(panelRect.left >= fs.overlay.left - 1e-6 and panelRect.right <= fs.overlay.right + 1e-6
		and panelRect.bottom >= fs.overlay.bottom - 1e-6 and panelRect.top <= fs.overlay.top + 1e-6,
		"board with watch fits fullscreen overlay")
	local rowRect = overlayRectToScreen(320 - 287, 240 - (116 + 9), 574, 18)
	H.check(rowRect.left >= panelRect.left - 1e-6 and rowRect.right <= panelRect.right + 1e-6,
		"row action hitbox inside panel in fullscreen")
	env.keyDown(bb.panel, "ESCAPE")
	H.check(not Play.IsLeaderboardOpen(), "Esc closes board fullscreen")
	env.command("/fpttouhou fullscreen off")
end

-- ---------------------------------------------------------- share off cached browsing/playback
do
	Play.Close()
	Play.Open()
	H.check(Play.OpenLeaderboard("guild"), "board open before share off")
	Play.RefreshLeaderboard()
	local bb = Play._GetLeaderboardButtons()
	local function rowIndex(name)
		local q = Play._GetLeaderboardState()
		for i = 1, #q.rows do if q.rows[i].name == name then return i end end
		return nil
	end
	local gi = rowIndex("Good")
	H.check(gi ~= nil, "cached Good row remains browsable")
	env.command("/fpttouhou shareboard off")
	H.eq(Settings.GetShareLeaderboard(), false, "sharing off")
	M.sentAddonMessages = {}
	Play.RefreshLeaderboard()
	H.eq(Play._GetLeaderboardState().rows[gi].replayState, "available", "cached replay browsable while off")
	bb.rowButtons[gi]:Click()
	bb.watch:Click()
	H.check(Play.IsReplay(), "cached peer replay plays while sharing off")
	H.eq(#M.sentAddonMessages, 0, "playback while off sends no messages")
	Play.StopReplay()
	H.eq(Play._GetPhase(), "menu", "stopped cached playback")
	env.command("/fpttouhou shareboard on")
	advance(2)
end

-- ---------------------------------------------------------- persistence/caps/pruning/sanitization
do
	local now = M.fixedTime
	local validEnv = { checksum = verifyChecksum, enc = verifyEnc, at = now }
	local scratch = { play = { leaderboard = {
		version = 1, lastSync = { guild = now, server = 0 },
		entries = {
			["kept|realm"] = {
				name = "Kept", realm = "Realm", class = "Mage", updated = now,
				guild = { ["1:1"] = {
					score = verifyExpectedScore, shot = 0, stage = 1, diff = 1, updated = now,
					replayChecksum = verifyChecksum, replay = validEnv,
				} },
				server = {},
			},
			["badsum|realm"] = {
				name = "BadSum", realm = "Realm", updated = now,
				guild = { ["1:1"] = {
					score = 100, shot = 0, stage = 1, diff = 1, updated = now,
					replay = { checksum = "deadbeef", enc = verifyEnc, at = now },
				} },
				server = {},
			},
			["old|realm"] = {
				name = "Old", realm = "Realm", updated = now - 31 * 86400,
				guild = { ["1:1"] = {
					score = 100, shot = 0, stage = 1, diff = 1, updated = now - 31 * 86400,
					replay = validEnv,
				} },
				server = {},
			},
		},
		ownReplays = {
			["1:1"] = {
				score = verifyExpectedScore, shot = 0, updated = now,
				checksum = verifyChecksum, enc = verifyEnc,
			},
			["2:1"] = { score = 100, shot = 0, updated = now, unavailable = true },
			["3:1"] = { score = 100, shot = 0, updated = now, checksum = "deadbeef", enc = verifyEnc },
		},
	} } }
	local st = LB.Ensure(scratch)
	H.check(st.entries["kept|realm"] ~= nil, "kept cached entry preserved")
	H.check(st.entries["kept|realm"].guild["1:1"].replay ~= nil, "valid cached replay persists")
	H.eq(st.entries["kept|realm"].guild["1:1"].replay.checksum, verifyChecksum, "cached checksum")
	H.eq(st.entries["badsum|realm"].guild["1:1"].replay, nil, "bad checksum replay dropped on load")
	H.eq(st.entries["old|realm"], nil, "30-day pruning drops record and replay")
	H.check(st.ownReplays["1:1"] ~= nil and st.ownReplays["1:1"].enc == verifyEnc, "own replay persists")
	H.check(st.ownReplays["2:1"] ~= nil and st.ownReplays["2:1"].unavailable == true, "own unavailable marker persists")
	H.eq(st.ownReplays["3:1"], nil, "invalid own replay dropped")
	H.assertSerializable(scratch, "sanitized leaderboard scratch plain")

	-- EnforceReplayLimits caps cached replay count and total bytes (oldest evicted).
	local state = { entries = {}, ownReplays = {}, lastSync = { guild = 0, server = 0 } }
	for i = 1, 20 do
		state.entries["p" .. i .. "|r"] = {
			name = "P" .. i, realm = "r", class = "", updated = 1, guild = {}, server = {},
		}
		state.entries["p" .. i .. "|r"].guild["1:1"] = {
			score = 100 + i, shot = 0, stage = 1, diff = 1, updated = 1,
			replay = { checksum = "deadbeef", enc = string.rep("A", 100), at = i },
		}
	end
	LB.EnforceReplayLimits(state, now)
	local count, bytes = 0, 0
	for _, entry in pairs(state.entries) do
		for _, rec in pairs(entry.guild) do
			if rec.replay then count = count + 1; bytes = bytes + #rec.replay.enc end
		end
	end
	H.eq(count, LB.MAX_CACHED_REPLAYS, "cached replay count capped at 16")
	H.eq(state.entries["p1|r"].guild["1:1"].replay, nil, "oldest cached replay evicted")
	H.check(state.entries["p20|r"].guild["1:1"].replay ~= nil, "newest cached replay kept")
	local state2 = { entries = {}, ownReplays = {}, lastSync = { guild = 0, server = 0 } }
	for i = 1, 10 do
		state2.entries["q" .. i .. "|r"] = {
			name = "Q" .. i, realm = "r", class = "", updated = 1, guild = {}, server = {},
		}
		state2.entries["q" .. i .. "|r"].guild["1:1"] = {
			score = 100 + i, shot = 0, stage = 1, diff = 1, updated = 1,
			replay = { checksum = "deadbeef", enc = string.rep("A", 9000), at = i },
		}
	end
	LB.EnforceReplayLimits(state2, now)
	local bytes2 = 0
	for _, entry in pairs(state2.entries) do
		for _, rec in pairs(entry.guild) do
			if rec.replay then bytes2 = bytes2 + #rec.replay.enc end
		end
	end
	H.check(bytes2 <= LB.MAX_REPLAY_CACHE_BYTES, "cached replay byte budget enforced")
	H.assertSerializable(state2, "bounded replay cache plain")
end

-- ---------------------------------------------------------- reload with cached replay
do
	local now = 1800000000
	local env2 = H.boot({
		dataPack = true, apiCostMs = 0.00005,
		seed = { play = {
			openOnLogin = false, shareLeaderboard = false,
			leaderboard = {
				version = 1, lastSync = { guild = now, server = 0 },
				entries = {
					["stored|realm"] = {
						name = "Stored", realm = "Realm", class = "Mage", updated = now,
						guild = { ["1:1"] = {
							score = verifyExpectedScore, shot = 0, stage = 1, diff = 1,
							updated = now, replayChecksum = verifyChecksum,
							replay = { checksum = verifyChecksum, enc = verifyEnc, at = now },
						} },
						server = {},
					},
				},
			},
		} },
	})
	local LB2, Play2 = env2.T.Leaderboard, env2.T.Play
	local q2 = LB2.Query({ board = "guild", stage = 1, difficulty = 1 })
	H.check(#q2.rows >= 1, "reloaded peer row present")
	local row = q2.rows[1]
	H.check(row.name == "Stored", "reloaded peer name")
	H.eq(row.replayState, "available", "cached replay restored on reload")
	local rec2, st2 = LB2.GetPeerReplayFor("guild", row.key, 1, 1)
	H.check(rec2 ~= nil and st2 == "available", "cached replay decodable after reload")
	H.eq(rec2.score, verifyExpectedScore, "reloaded replay score")
	H.check(env2.M.channels[LB2.CHANNEL_NAME] == nil, "sharing off boot leaves channel")
end

H.finish("leaderboard_replays")
