-- In-game cross-player leaderboard: guild GUILD addon messages and a
-- dedicated "FlightpathTouhou" custom chat channel (CHANNEL), FPTT protocol
-- REQ/DATA/CHUNK/DONE with chunk reassembly/timeout, strict payload
-- validation, SavedVariables cache (plain data, dedupe, 30-day prune, 500
-- record cap), sharing privacy toggle, new-high-score broadcast, throttled
-- outgoing queue, panel layout/occlusion/commands and fullscreen layout.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: leaderboard (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Scores, LB, Settings = env.M, env.T, env.T.Play, env.T.Scores, env.T.Leaderboard, env.T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(LB ~= nil, "leaderboard module loaded")
H.check(Scores ~= nil and Settings ~= nil, "score and settings modules loaded")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(LB.PREFIX, "FPTT", "addon message prefix")
H.eq(LB.CHANNEL_NAME, "FlightpathTouhou", "custom server channel name")
H.eq(LB.MAX_RECORDS, 500, "saved cache record cap")
H.eq(LB.PRUNE_SECONDS, 30 * 86400, "30-day prune window")
H.check(M.addonPrefixes["FPTT"] == true, "prefix registered at addon load")
H.eq(db.play.leaderboard.version, 1, "leaderboard table created on boot")
H.assertSerializable(db, "DB after boot")

-- ---------------------------------------------------------- defaults + login
H.eq(Settings.GetShareLeaderboard(), true, "sharing defaults on")
H.eq(db.play.shareLeaderboard, true, "shareLeaderboard persisted plain true")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "shareLeaderboard: on", "settings summary includes sharing")
H.check(M.channels[LB.CHANNEL_NAME] ~= nil, "server custom channel joined when sharing is on")
H.eq(#M.sentAddonMessages, 0, "no addon messages sent immediately at login")
env.step(0.5)
H.eq(#M.sentAddonMessages, 0, "login request delayed (no flood)")
env.step(1.2)
H.check(#M.sentAddonMessages >= 1, "delayed login request queued")
-- Advance enough to drain the two login REQ messages under the 0.5-1 s
-- throttle; verify they are REQ messages on GUILD + CHANNEL only.
local sawGuildReq, sawServerReq = false, false
for _, msg in ipairs(M.sentAddonMessages) do
	H.eq(msg.prefix, "FPTT", "outgoing prefix")
	H.check(#msg.text <= LB.MAX_MESSAGE, "outgoing message under hard limit")
	H.check(msg.text:find("^FPTT|1|REQ|", 1) ~= nil, "login request is REQ")
	if msg.channel == "GUILD" then sawGuildReq = true end
	if msg.channel == "CHANNEL" then
		sawServerReq = true
		H.eq(msg.target, M.channels[LB.CHANNEL_NAME], "CHANNEL send uses channel id target")
	end
end
H.check(#M.sentAddonMessages <= 2, "login sent at most two throttled requests")
for _ = 1, 30 do env.step(0.1) end
sawGuildReq, sawServerReq = false, false
for _, msg in ipairs(M.sentAddonMessages) do
	if msg.text:find("|REQ|", 1, true) and msg.channel == "GUILD" then sawGuildReq = true end
	if msg.text:find("|REQ|", 1, true) and msg.channel == "CHANNEL" then sawServerReq = true end
end
H.check(sawGuildReq, "guild login REQ sent")
H.check(sawServerReq, "server login REQ sent")
H.eq(LB._GetStats().tickerShown, false, "leaderboard ticker hidden once idle")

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

resetNet()

-- ---------------------------------------------------------- scores -> own bests
Scores.Clear()
Scores.SetPlayerName("Tester")
M.playerName = "Tester"
M.realmName = "TestRealm"
M.className = "Mage"
M.classToken = "MAGE"
H.eq(Scores.GetStageBest("ReimuA", 1, 1), 0, "fresh stage best 0 (defaults excluded)")
local function record(shot, diff, stage, score, practice)
	return Scores.RecordRun({ shot = shot, difficulty = diff, stage = stage, score = score, practice = practice })
end
record("ReimuA", "Normal", 1, 800000, false)
record("ReimuB", "Normal", 1, 900000, false)
record("MarisaA", "Hard", 3, 2500000, false)
Scores.AddHighScore("ReimuB", "Normal", 400000, 4)
record("MarisaB", "Extra", 7, 3000000, false)
H.eq(Scores.GetStageBest("ReimuA", 1, 1), 800000, "stage best keeps pscr")
H.eq(Scores.GetStageBest("ReimuB", 1, 1), 900000, "stage best B")
H.eq(Scores.GetStageBest("ReimuB", 4, 1), 400000, "stage best matching-stage persisted high entry")
H.eq(Scores.GetStageBest("MarisaA", 7, 4), 0, "non-Extra shot has no Stage 7 Extra best")
H.eq(Scores.GetStageBest("MarisaB", 7, 4), 3000000, "Extra Stage 7 best from Extra table")
H.eq(Scores.GetStageBest("ReimuA", 7, 1), 0, "Stage 7 Normal is not represented")
H.eq(Scores.GetStageBest("ReimuA", 1, 4), 0, "Stages 1-6 Extra is not represented")
-- Ranked getter excludes practice pscr entirely.
H.eq(Scores.GetRankedStageBest("ReimuA", 1, 1), 800000, "ranked stage best from high-score entry")
H.eq(Scores.GetRankedStageBest("ReimuB", 4, 1), 400000, "ranked stage best matching stage")
H.eq(Scores.GetRankedStageBest("MarisaB", 7, 4), 3000000, "ranked Extra best")
H.eq(Scores.GetRankedStageBest("ReimuA", 2, 1), 0, "no ranked best before high score")
-- A practice run sets only pscr; it must never become a ranked best.
local practiceRes = record("MarisaA", "Normal", 2, 9500000, true)
H.eq(practiceRes.practice, true, "practice result flagged")
H.eq(practiceRes.pscrUpdated, true, "practice pscr updated")
H.eq(practiceRes.highEntry, nil, "practice has no high entry")
H.eq(Scores.GetPscr("MarisaA", 2, "Normal"), 9500000, "practice pscr stored")
H.eq(Scores.GetStageBest("MarisaA", 2, 1), 9500000, "combined stage best still sees pscr")
H.eq(Scores.GetRankedStageBest("MarisaA", 2, 1), 0, "ranked best excludes practice pscr")
H.eq(LB.OwnBestForStageDiff(2, 1), 0, "practice pscr does not create a ranked own best")
H.eq(LB.OnScoreRecorded(practiceRes), false, "practice result cannot broadcast")
H.eq(LB.SyncOwnReplay(2, 1), nil, "practice pscr produces no own replay entry")
local own = LB.BuildOwnRecords()
local ownMap = {}
for i = 1, #own do ownMap[own[i].stage .. ":" .. own[i].diff] = own[i] end
H.check(ownMap["1:1"] ~= nil, "own records include Stage 1 Normal")
H.eq(ownMap["1:1"].score, 900000, "own stage/diff record picks best across shots")
H.eq(ownMap["1:1"].shot, 1, "best shot ReimuB recorded")
H.eq(ownMap["7:4"].score, 3000000, "own Stage 7 Extra record")
H.eq(ownMap["7:4"].shot, 3, "Extra shot MarisaB")
H.eq(ownMap["5:1"], nil, "unachieved stage/default placeholders not published")
H.eq(ownMap["2:1"], nil, "practice-only pscr never published as own record")
for i = 1, #own do
	H.check(own[i].score > 0 and own[i].score <= LB.MAX_SCORE, "own record score valid")
	H.check(LB.ValidStageDiff(own[i].stage, own[i].diff), "own record stage/diff valid")
end
-- Practice replays are never synced/submitted; a real matching replay is.
do
	local function addRec(practice, score)
		local rec, err = T.Replay.Validate({
			version = 1, stage = 1, difficulty = 1, character = 0, shot = 1,
			seed = 4660, practice = practice, name = "", ticks = 1,
			runs = { { t = 0, m = 0 } }, advances = {}, score = score,
			reason = "clear", savedAt = 0,
		})
		H.check(rec ~= nil, "valid replay record for leaderboard sync: " .. tostring(err))
		T.Replay.Add(rawget(_G, "FlightpathTouhouDB"), rec)
		return rec
	end
	rawget(_G, "FlightpathTouhouDB").play.replays = { version = 1, records = {} }
	addRec(true, 900000)
	LB.OnReplayAdded(T.Replay.GetLatest(rawget(_G, "FlightpathTouhouDB")))
	H.eq(LB.SyncOwnReplay(1, 1), nil, "practice replay not synced")
	local rec, state = LB.GetOwnReplayFor(1, 1)
	H.check(rec == nil and state == "none", "practice replay never offered for own best")
	addRec(false, 900000)
	LB.OnReplayAdded(T.Replay.GetLatest(rawget(_G, "FlightpathTouhouDB")))
	local ownRec, ownState = LB.GetOwnReplayFor(1, 1)
	H.check(ownRec ~= nil and ownState == "available", "ranked replay attached for high score")
	H.eq(ownRec.practice, false, "attached replay is non-practice")
end
-- Campaign + practice is allowed (independent flags) but never ranks on the
-- Campaign board or Arcade boards: pscr may update locally only.
do
	local campHighBefore = Scores.GetCampaignHighScore("ReimuA", "Normal")
	local arcadeHighBefore = Scores.GetHighScore("ReimuA", "Normal")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0, "no ranked campaign best before")
	local res = Scores.RecordRun({
		shot = "ReimuA", difficulty = "Normal", stage = 3, score = 8888888,
		practice = true, campaign = true,
	})
	H.check(res ~= nil and res.practice == true and res.campaign == true,
		"campaign+practice result flagged both")
	H.eq(res.pscrUpdated, true, "campaign+practice updates local pscr")
	H.eq(Scores.GetPscr("ReimuA", 3, "Normal"), 8888888, "campaign+practice pscr Stage 3 stored")
	H.eq(res.highRank, nil, "campaign+practice never inserts campaign high score")
	H.eq(res.highEntry, nil, "campaign+practice has no high entry")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
		"campaign+practice leaves campaign high score table alone")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore,
		"campaign+practice leaves arcade high score table alone")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0,
		"campaign+practice not a ranked campaign best")
	H.eq(Scores.GetRankedStageBest("ReimuA", 3, "Normal"), 0,
		"campaign+practice not a ranked arcade best")
	H.eq(LB.OwnBestForStageDiff(0, 1), 0, "campaign+practice no own campaign board best")
	H.eq(LB.OwnBestForStageDiff(3, 1), 0, "campaign+practice no own arcade board best")
	H.eq(LB.OnScoreRecorded(res), false, "campaign+practice result cannot broadcast")
	H.eq(LB.SyncOwnReplay(0, 1), nil, "campaign+practice produces no own campaign replay entry")
	H.eq(LB.SyncOwnReplay(3, 1), nil, "campaign+practice produces no own arcade replay entry")
	local records = LB.BuildOwnRecords()
	for i = 1, #records do
		H.check(not (records[i].stage == 3 and records[i].diff == 1),
			"campaign+practice never published as own arcade record")
		H.check(records[i].stage ~= 0, "campaign+practice never published as own campaign record")
	end
	local rec, err = T.Replay.Validate({
		version = 1, stage = 2, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = true, campaign = true, seeds = { 4660 },
		name = "", ticks = 5, runs = { { t = 0, m = 0 } }, advances = {},
		score = 8888888, reason = "clear", savedAt = 0,
	})
	H.check(rec ~= nil, "campaign+practice replay validates: " .. tostring(err))
	H.eq(LB.OnReplayAdded(rec), nil, "campaign+practice replay never syncs to leaderboard")
	H.contains(T.Replay.Describe(rec), "(Practice)", "campaign+practice replay described as practice")
	local enc = T.Replay.EncodeCompact(rec)
	local dec = enc and T.Replay.DecodeCompact(enc)
	H.check(dec ~= nil and dec.practice == true and dec.campaign == true,
		"campaign+practice replay compact roundtrip keeps both flags")
end

local function readDb()
	return rawget(_G, "FlightpathTouhouDB")
end
local function stateEntries()
	return readDb().play.leaderboard.entries
end
local function countStateRecords()
	local n = 0
	for _, entry in pairs(stateEntries()) do
		for _, src in ipairs({ "guild", "server" }) do
			if type(entry[src]) == "table" then
				for _ in pairs(entry[src]) do n = n + 1 end
			end
		end
	end
	return n
end

-- ---------------------------------------------------------- protocol encoding
do
	local records = {}
	for i = 1, 12 do
		records[i] = { shot = (i - 1) % 4, stage = ((i - 1) % 6) + 1, diff = 1, score = 100000 + i * 1000 }
	end
	local msgs = LB.EncodeRecords(records, "x9", "Mage")
	H.check(msgs ~= nil, "EncodeRecords produces a transfer")
	H.eq(#msgs, 4, "12 records chunk into 5+5+2 plus DONE")
	H.contains(msgs[1], "FPTT|1|DATA|x9|1|3|Mage|", "first message DATA with xfer/class")
	H.contains(msgs[2], "FPTT|1|CHUNK|x9|2|3|Mage|", "continuation CHUNK")
	H.contains(msgs[3], "FPTT|1|CHUNK|x9|3|3|Mage|", "last CHUNK")
	H.eq(msgs[4], "FPTT|1|DONE|x9", "DONE terminator")
	for i = 1, #msgs do H.check(#msgs[i] <= LB.MAX_MESSAGE, "encoded message <= max") end
	H.eq(LB.EncodeRecords(records, "bad id!", "Mage"), nil, "invalid xfer id rejected")
	local big = {}
	for i = 1, 65 do big[i] = records[1] end
	H.eq(LB.EncodeRecords(big, "x1", "Mage"), nil, "oversized transfer rejected")
	H.eq(LB.EncodeRecords({}, "x1", "Mage"), nil, "empty transfer rejected")
	local badClass = LB.EncodeRecords(records, "x2", string.rep("c", 80) .. "|evil")
	H.check(badClass ~= nil, "hostile class sanitized before encoding")
	H.check(#badClass[1] <= LB.MAX_MESSAGE, "sanitized class keeps message bounded")
	H.check(not badClass[1]:find("|evil", 1, true), "pipe/class injection stripped")
end

-- ---------------------------------------------------------- chunked reassembly + dedupe
do
	local state = LB.GetState()
	local before = state.entries["alice|realm"]
	H.eq(before, nil, "no Alice entry before transfer")
	local recs = {
		{ shot = 0, stage = 1, diff = 1, score = 500000 },
		{ shot = 1, stage = 2, diff = 2, score = 700000 },
	}
	local msgs = LB.EncodeRecords(recs, "x9", "Rogue")
	-- Deliver everything except DONE: not merged yet.
	for i = 1, #msgs - 1 do emitGuild("FPTT", msgs[i], "Alice-Realm") end
	H.eq(stateEntries()["alice|realm"], nil, "incomplete transfer not merged before DONE")
	H.eq(LB._GetPendingCount(), 1, "pending transfer held in memory")
	emitGuild("FPTT", msgs[#msgs], "Alice-Realm")
	local a = stateEntries()["alice|realm"]
	H.check(a ~= nil, "Alice entry stored after DONE")
	H.eq(a.name, "Alice", "peer name")
	H.eq(a.realm, "Realm", "peer realm")
	H.eq(a.class, "Rogue", "peer class")
	H.check(type(a.updated) == "number" and a.updated > 0, "peer last-seen timestamp")
	H.eq(a.guild["1:1"].score, 500000, "guild record score")
	H.eq(a.guild["1:1"].shot, 0, "guild record shot")
	H.eq(a.guild["1:1"].stage, 1, "guild record stage")
	H.eq(a.guild["1:1"].diff, 1, "guild record difficulty")
	H.eq(a.guild["2:2"].score, 700000, "second record in same transfer")
	H.eq(state.entries["ALICE|realm"], nil, "key normalized lower name|realm")
	H.assertSerializable(readDb(), "DB plain after peer merge")
	H.eq(LB._GetPendingCount(), 0, "pending transfer cleared after DONE")

	-- Duplicate transfer with same/lower score does not duplicate or downgrade.
	local oldUpdated = a.updated
	M.Advance(5)
	local lower = LB.EncodeRecords({ { shot = 3, stage = 1, diff = 1, score = 400000 } }, "xa", "Rogue")
	for i = 1, #lower do emitGuild("FPTT", lower[i], "Alice-Realm") end
	a = stateEntries()["alice|realm"]
	H.eq(a.guild["1:1"].score, 500000, "lower duplicate score ignored")
	H.eq(a.guild["1:1"].shot, 0, "lower duplicate shot ignored")
	H.check(a.guild["1:1"].updated > oldUpdated, "last-seen refreshed on duplicate")
	H.assertSerializable(readDb(), "DB plain after dedupe")

	-- Higher score replaces the entry.
	local higher = LB.EncodeRecords({ { shot = 2, stage = 1, diff = 1, score = 900000 } }, "xb", "Rogue")
	for i = 1, #higher do emitGuild("FPTT", higher[i], "Alice-Realm") end
	a = stateEntries()["alice|realm"]
	H.eq(a.guild["1:1"].score, 900000, "higher score updates entry")
	H.eq(a.guild["1:1"].shot, 2, "higher score shot updates")
end

-- ---------------------------------------------------------- reassembly timeout
do
	resetNet()
	local msgs = LB.EncodeRecords({ { shot = 0, stage = 3, diff = 1, score = 123456 } }, "xt", "Priest")
	-- Send first chunk only of a 2-chunk transfer to leave it pending.
	local two = {}
	for i = 1, 6 do two[i] = { shot = 0, stage = 3, diff = 1, score = 100000 + i } end
	local tmsgs = LB.EncodeRecords(two, "xt", "Priest")
	H.check(#tmsgs >= 3, "multi-chunk timeout transfer")
	emitGuild("FPTT", tmsgs[1], "Timeout-TestRealm")
	H.eq(LB._GetPendingCount(), 1, "partial transfer pending")
	M.fixedTime = M.fixedTime + 11
	advance(0.2)
	H.eq(LB._GetPendingCount(), 0, "reassembly timed out after 10 s")
	H.eq(stateEntries()["timeout|testrealm"], nil, "timed-out transfer never merged")
	M.fixedTime = M.fixedTime - 11
	resetNet()
end

-- ---------------------------------------------------------- malformed / hostile payloads
do
	local dropped0 = LB._GetStats().dropped
	local bad = {
		"", "FPTT", "FPTT|1", "FPTT|1|NOPE|1", "FPTT|2|REQ|q1", "FPTT|1|REQ|",
		"FPTT|1|REQ|bad id", "FPTT|1|REQ|q1|extra", "FPTT|1|DONE|nope",
		"FPTT|1|DATA|x|1|1||0,1,1,0", "FPTT|1|DATA|x|1|1||-1,1,1,5",
		"FPTT|1|DATA|x|1|1||0,8,1,5", "FPTT|1|DATA|x|1|1||0,1,4,5",
		"FPTT|1|DATA|x|1|1||0,1,1,4294967296", "FPTT|1|DATA|x|1|1||0,1,1,1e3",
		"FPTT|1|DATA|x|1|1||0,1,1,5;", "FPTT|1|DATA|x|1|1||0,1,1,5;0,1,1,6;0,1,1,7;0,1,1,8;0,1,1,9;0,1,1,10",
		"FPTT|1|DATA|x|2|1||0,1,1,5", "FPTT|1|DATA|bad!|1|1||0,1,1,5",
		"FPTT|1|DATA|x|1|1||0,1,1,5|extra", "FPTT|1|DATA|x|1|1||garbage",
		string.rep("A", LB.MAX_MESSAGE + 1),
	}
	for i = 1, #bad do
		emitGuild("FPTT", bad[i], "Hostile-Realm")
		emitServer("FPTT", bad[i], "Hostile-Realm")
	end
	-- Oversized sender / non-FPTT prefix / other channel / PARTY ignored.
	emitGuild("FPTT", "FPTT|1|REQ|q1", string.rep("S", 200))
	emitGuild("OTHER", "FPTT|1|REQ|q1", "Hostile-Realm")
	M.EmitAddonMessage("FPTT", "FPTT|1|REQ|q1", "CHANNEL", "Hostile-Realm", "SomeOtherChannel")
	M.EmitAddonMessage("FPTT", "FPTT|1|REQ|q1", "PARTY", "Hostile-Realm")
	-- Self echo ignored.
	emitGuild("FPTT", "FPTT|1|REQ|q1", "Tester-TestRealm")
	-- Too many pending transfers from one sender/global are bounded.
	for i = 1, 25 do
		emitGuild("FPTT", "FPTT|1|DATA|f" .. i .. "|1|2||0,1,1,5", "Flood-Realm")
	end
	H.check(LB._GetPendingCount() <= LB.MAX_PENDING, "pending transfer count bounded")
	H.check(LB._GetStats().dropped > dropped0, "malformed payloads counted as dropped")
	H.eq(#M.sentAddonMessages, 0, "malformed/hostile payloads caused no replies")
	H.assertSerializable(readDb(), "DB plain after hostile messages")
	-- No hostile entry with oversized names/classes was stored.
	for key, entry in pairs(stateEntries()) do
		H.check(#tostring(key) <= (LB.MAX_NAME + 1 + LB.MAX_REALM + 2), "entry key length bounded")
		H.check(#tostring(entry.name) <= LB.MAX_NAME, "entry name length bounded")
		H.check(#tostring(entry.realm) <= LB.MAX_REALM, "entry realm length bounded")
		H.check(#tostring(entry.class) <= LB.MAX_CLASS, "entry class length bounded")
	end
	resetNet()
end

-- ---------------------------------------------------------- guild vs server board filtering
do
	-- Alice guild entry exists from above; add Bob via server channel.
	local srecs = LB.EncodeRecords({ { shot = 3, stage = 1, diff = 1, score = 650000 } }, "xs", "Warrior")
	for i = 1, #srecs do emitServer("FPTT", srecs[i], "Bob-OtherRealm") end
	H.check(stateEntries()["bob|otherrealm"] ~= nil, "server channel peer stored")
	H.eq(stateEntries()["alice|realm"].server["1:1"], nil, "guild peer not in server board")
	H.eq(stateEntries()["bob|otherrealm"].guild["1:1"], nil, "server peer not in guild board")
	local qg = LB.Query({ board = "guild", stage = 1, difficulty = 1 })
	local qs = LB.Query({ board = "server", stage = 1, difficulty = 1 })
	local function names(q)
		local t = {}
		for i = 1, #q.rows do t[#t + 1] = q.rows[i].name .. ":" .. tostring(q.rows[i].score) end
		return table.concat(t, ",")
	end
	H.contains(names(qg), "Alice:900000", "guild board has guild peer")
	H.check(not names(qg):find("Bob", 1, true), "guild board excludes server-only peer")
	H.contains(names(qs), "Bob:650000", "server board has server peer")
	H.check(not names(qs):find("Alice", 1, true), "server board excludes guild-only peer")
	H.contains(names(qg), "Tester:900000", "own row appears on guild board")
	H.contains(names(qs), "Tester:900000", "own row appears on server board even if not shared")
	local ownRow
	for i = 1, #qg.rows do if qg.rows[i].isOwn then ownRow = qg.rows[i] end end
	H.check(ownRow ~= nil, "own row flagged")
	H.eq(ownRow.shotName, "ReimuB", "own row shot/character")
	H.eq(ownRow.rank, 1, "own row rank computed")
	-- Wrong channel name is ignored.
	local before = stateEntries()["eve|realm"]
	local wrecs = LB.EncodeRecords({ { shot = 0, stage = 1, diff = 1, score = 111111 } }, "xw", "")
	for i = 1, #wrecs do emitServer("FPTT", wrecs[i], "Eve-Realm", "NotTheBoardChannel") end
	H.eq(stateEntries()["eve|realm"], before, "message on another custom channel ignored")
	-- Server message without a matching channel index is ignored too.
	M.SendEvent("CHAT_MSG_ADDON", "FPTT", wrecs[#wrecs], "CHANNEL", "Eve-Realm", nil, nil, nil, 999, nil)
	H.eq(stateEntries()["eve|realm"], nil, "wrong channel index ignored")
end

-- ---------------------------------------------------------- sorting / ranks / paging / filters
do
	local state = LB.GetState()
	local now = M.fixedTime
	for i = 1, 12 do
		local name = string.format("Peer%02d", i)
		LB.MergeRecords(state, name, "Realm", "Mage", "guild", {
			{ shot = i % 4, stage = 2, diff = 2, score = 100000 + i * 1000 },
		}, now)
	end
	local q1 = LB.Query({ board = "guild", stage = 2, difficulty = 2, page = 1, perPage = 10 })
	H.eq(q1.total, 13, "12 peers + Alice entry for Stage 2 Hard")
	H.eq(q1.pageCount, 2, "two pages of 10")
	H.eq(#q1.rows, 10, "page 1 has 10 rows")
	H.eq(q1.rows[1].rank, 1, "page 1 first rank")
	H.eq(q1.rows[1].name, "Alice", "highest score first (Alice 700,000)")
	H.eq(q1.rows[1].score, 700000, "Alice score first")
	H.eq(q1.rows[2].score, 112000, "second score")
	H.eq(q1.rows[10].score, 104000, "tenth score")
	H.eq(q1.difficultyName, "Hard", "difficulty name")
	local q2 = LB.Query({ board = "guild", stage = 2, difficulty = 2, page = 2, perPage = 10 })
	H.eq(#q2.rows, 3, "page 2 has 3 rows")
	H.eq(q2.rows[1].rank, 11, "rank continues across pages")
	H.eq(q2.rows[1].score, 103000, "page 2 first score")
	H.eq(q2.rows[2].score, 102000, "page 2 second score")
	H.eq(q2.rows[3].score, 101000, "page 2 last score")
	local q3 = LB.Query({ board = "guild", stage = 2, difficulty = 2, page = 99, perPage = 10 })
	H.eq(q3.page, 2, "page clamps to last page")
	-- Stage/difficulty filtering.
	local qn = LB.Query({ board = "guild", stage = 2, difficulty = 1 })
	H.eq(qn.total, 0, "Normal Stage 2 has no entries (records on Hard)")
	local qs3 = LB.Query({ board = "guild", stage = 3, difficulty = 2 })
	H.eq(#qs3.rows, 1, "Stage 3 Hard only own MarisaA best")
	H.eq(qs3.rows[1].isOwn, true, "Stage 3 Hard own row")
	H.eq(qs3.rows[1].shotName, "MarisaA", "Stage 3 Hard shot")
	H.eq(qs3.rows[1].score, 2500000, "Stage 3 Hard score")
	-- Stage 7/Extra forced and represented.
	local q7 = LB.Query({ board = "guild", stage = 7, difficulty = 1 })
	H.eq(q7.difficulty, 4, "Stage 7 forces Extra difficulty")
	H.eq(q7.rows[1].isOwn, true, "Stage 7 Extra own row")
	H.eq(q7.rows[1].score, 3000000, "Stage 7 Extra score")
	H.eq(q7.difficultyName, "Extra", "Extra difficulty name")
	local emptyQ = LB.Query({ board = "guild", stage = 5, difficulty = 0 })
	H.eq(emptyQ.total, 0, "unrepresented stage/diff empty query")
	H.check(emptyQ.pageCount >= 1, "empty query has one page")
end

-- ---------------------------------------------------------- persisted cap + pruning + sanitization
do
	local scratch = { play = {} }
	local st = LB.Ensure(scratch)
	H.eq(st.version, 1, "scratch version 1")
	local now = M.fixedTime
	-- 30 players x 20 records = 600 > cap 500; oldest dropped deterministically.
	for p = 1, 30 do
		local recs = {}
		for s = 1, 5 do
			for d = 0, 3 do
				recs[#recs + 1] = { shot = 0, stage = s, diff = d, score = 1000 + p * 10 + s + d }
			end
		end
		LB.MergeRecords(st, "Cap" .. p, "Realm", "Mage", "guild", recs, now + p)
	end
	local count = 0
	for _, entry in pairs(st.entries) do
		for _, src in ipairs({ "guild", "server" }) do
			for _ in pairs(entry[src]) do count = count + 1 end
		end
	end
	H.eq(count, LB.MAX_RECORDS, "record cache capped at 500")
	H.check(st.entries["cap1|realm"] == nil or next(st.entries["cap1|realm"].guild) == nil,
		"oldest peer records pruned by cap")
	H.check(st.entries["cap30|realm"] ~= nil and next(st.entries["cap30|realm"].guild) ~= nil,
		"newest peer records kept")
	H.assertSerializable(scratch, "capped scratch DB plain")

	-- 30-day prune: one old entry and one recent entry.
	M.fixedTime = 1800000000
	local now2 = M.fixedTime
	local pr = { play = { leaderboard = {
		version = 1, lastSync = { guild = now2 - 100, server = 0 },
		entries = {
			["old|realm"] = {
				name = "Old", realm = "Realm", class = "Mage", updated = now2 - 31 * 86400,
				guild = { ["1:1"] = { score = 123, shot = 0, stage = 1, diff = 1, updated = now2 - 31 * 86400 } },
				server = {},
			},
			["recent|realm"] = {
				name = "Recent", realm = "Realm", class = "Rogue", updated = now2 - 10 * 86400,
				guild = { ["1:1"] = { score = 456, shot = 1, stage = 1, diff = 1, updated = now2 - 10 * 86400 } },
				server = {},
			},
			["bad|realm"] = {
				name = "Bad", realm = "Realm", class = function() end, updated = now2,
				guild = {
					["9:1"] = { score = 100, shot = 0, updated = now2 },
					["1:1"] = { score = -5, shot = 0, updated = now2 },
				},
				server = { ["1:4"] = { score = 100, shot = 0, updated = now2 } },
				evil = function() end,
			},
		},
	} } }
	local pst = LB.Ensure(pr)
	H.eq(pst.entries["old|realm"], nil, "entry not seen 30+ days pruned")
	H.check(pst.entries["recent|realm"] ~= nil, "recent entry kept")
	H.eq(pst.entries["recent|realm"].guild["1:1"].score, 456, "recent score kept")
	H.check(pst.entries["bad|realm"] == nil or next(pst.entries["bad|realm"].guild) == nil,
		"invalid records (bad stage/negative/Extra on stage1) dropped")
	H.eq(pst.lastSync.guild, now2 - 100, "lastSync sanitized")
	H.eq(pst.lastSync.server, 0, "lastSync server default 0")
	H.assertSerializable(pr, "pruned scratch DB plain")

	local future = { play = { leaderboard = { version = 99, entries = { ["x|y"] = { name = "X", realm = "Y" } } } } }
	local fst = LB.Ensure(future)
	H.eq(fst.version, 1, "future version resets")
	H.eq(next(fst.entries), nil, "future version drops entries")
	H.assertSerializable(future, "future leaderboard reset plain")
	local corrupt = { play = { leaderboard = "corrupt" } }
	LB.Ensure(corrupt)
	H.eq(type(corrupt.play.leaderboard.entries), "table", "corrupt leaderboard table reset")
	M.fixedTime = 1790000000
	resetNet()
end

-- ---------------------------------------------------------- share toggle + privacy
do
	env.command("/fpttouhou shareboard off")
	H.check(H.findMessage(env, "shareboard: off") ~= nil, "shareboard off command")
	H.eq(Settings.GetShareLeaderboard(), false, "sharing setting off")
	H.eq(readDb().play.shareLeaderboard, false, "sharing off persisted plain")
	H.check(M.channels[LB.CHANNEL_NAME] == nil, "custom channel left when sharing off")
	local left = false
	for i = #M.channelLog, 1, -1 do
		if M.channelLog[i].op == "leave" then left = true; break end
	end
	H.check(left, "LeaveChannel recorded")
	H.eq(LB._GetStats().joined, false, "runtime reports channel left")
	H.eq(LB._GetStats().tickerShown, false, "ticker hidden when idle/off")
	M.sentAddonMessages = {}
	-- New high score while off: no broadcast.
	local res = record("ReimuA", "Normal", 1, 1500000, false)
	H.check(res.highEntry ~= nil, "offline high score recorded")
	LB.OnScoreRecorded(res)
	advance(3)
	H.eq(#M.sentAddonMessages, 0, "no outgoing broadcast while sharing is off")
	-- Incoming REQ is not answered while off.
	local respBefore = LB._GetStats().responses
	emitGuild("FPTT", "FPTT|1|REQ|qoff", "Asker-Realm")
	advance(2)
	H.eq(LB._GetStats().responses, respBefore, "REQ not answered while sharing off")
	H.eq(#M.sentAddonMessages, 0, "no outgoing response while sharing off")
	-- Cached entries remain browsable/updatable (inbound guild message still accepted).
	local cached = LB.EncodeRecords({ { shot = 2, stage = 4, diff = 1, score = 333333 } }, "xc", "Druid")
	for i = 1, #cached do emitGuild("FPTT", cached[i], "Cached-Realm") end
	H.check(stateEntries()["cached|realm"] ~= nil, "cached peer entries still received/updated while off")
	H.check(Play.OpenLeaderboard("guild"), "panel opens while sharing off")
	local bs = Play._GetLeaderboardState()
	H.eq(bs.share, false, "panel state share off")
	H.contains(bs.statusText, "Share: Off", "status line shows share off")
	H.contains(bs.statusText, "cached only", "status notes cached-only browsing")
	local qoff = LB.Query({ board = "guild", stage = 4, difficulty = 1 })
	local sawCached = false
	for i = 1, #qoff.rows do if qoff.rows[i].name == "Cached" then sawCached = true end end
	H.check(sawCached, "cached entries browsable while off")
	-- Refresh while off queues nothing.
	Play._GetLeaderboardButtons().refresh:Click()
	advance(1)
	H.eq(#M.sentAddonMessages, 0, "refresh sends nothing while sharing off")
	H.contains(Play._GetLeaderboardState().flash, "cached entries only", "refresh explains cached-only mode")
	-- Server tab open does not join channel while off.
	Play._GetLeaderboardButtons().tabServer:Click()
	H.eq(M.channels[LB.CHANNEL_NAME], nil, "server tab does not join channel while sharing off")
	H.eq(#M.sentAddonMessages, 0, "server tab causes no sends while off")

	-- Toggle back on: joins channel, schedules request, allows broadcasts/replies.
	env.command("/fpttouhou shareboard toggle")
	H.check(H.findMessage(env, "shareboard: on") ~= nil, "shareboard toggle on")
	H.eq(Settings.GetShareLeaderboard(), true, "sharing on")
	H.check(M.channels[LB.CHANNEL_NAME] ~= nil, "channel rejoined when sharing on")
	H.check(LB._GetStats().loginDelay ~= nil, "sharing on schedules throttled request")
	advance(4)
	H.check(#M.sentAddonMessages > 0, "requests sent after enabling")
	-- Panel share button toggle.
	H.check(Play.OpenLeaderboard("guild"), "open board for share button")
	local bb = Play._GetLeaderboardButtons()
	bb.share:Click()
	H.eq(Settings.GetShareLeaderboard(), false, "panel Share button turns sharing off")
	H.eq(Play._GetLeaderboardState().share, false, "panel state reflects off")
	bb.share:Click()
	H.eq(Settings.GetShareLeaderboard(), true, "panel Share button turns sharing back on")
	advance(3)
	Play.CloseLeaderboard()
	-- Settings panel toggle.
	Play.OpenSettings()
	local sb = Play._GetSettingsButtons()
	H.check(sb.shareLeaderboard ~= nil, "settings panel has Share leaderboard toggle")
	H.check(sb.shareboard == sb.shareLeaderboard, "shareboard alias exposed")
	H.eq(sb.shareLeaderboard.label:GetText(), "Share leaderboard: On", "share toggle label on")
	sb.shareLeaderboard:Click()
	H.eq(Settings.GetShareLeaderboard(), false, "settings toggle turns sharing off")
	H.eq(sb.shareLeaderboard.label:GetText(), "Share leaderboard: Off", "share toggle label off")
	H.check(M.channels[LB.CHANNEL_NAME] == nil, "settings toggle off leaves channel")
	sb.shareLeaderboard:Click()
	H.eq(Settings.GetShareLeaderboard(), true, "settings toggle turns sharing on")
	H.check(M.channels[LB.CHANNEL_NAME] ~= nil, "settings toggle on rejoins channel")
	advance(3)
	sb.back:Click()
end

-- ---------------------------------------------------------- new high score broadcast via play run
do
	resetNet()
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	Play.SetShotName("ReimuA")
	Play.SetDifficulty("Normal")
	H.check(Play.SetStage(1), "select Stage 1")
	Play.Close()
	Play.Open()
	if Settings.GetPractice() then Settings.SetPractice(false) end
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign run playing")
	local sim, combat = Play._GetSim(), Play._GetCombat()
	H.check(sim ~= nil and combat ~= nil, "sim active")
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
	H.eq(res.highEntry.score, 1234567, "broadcast high score result")
	advance(5)
	local sawGuildData, sawServerData, sawDone, sawReq = false, false, false, false
	for _, msg in ipairs(M.sentAddonMessages) do
		H.eq(msg.prefix, "FPTT", "broadcast prefix")
		H.check(#msg.text <= LB.MAX_MESSAGE, "broadcast under hard limit")
		if msg.text:find("|DATA|", 1, true) and msg.text:find("0,1,1,1234567", 1, true) then
			if msg.channel == "GUILD" then sawGuildData = true end
			if msg.channel == "CHANNEL" then sawServerData = true end
		end
		if msg.text:find("|DONE|", 1, true) then sawDone = true end
		if msg.text:find("|REQ|", 1, true) then sawReq = true end
	end
	H.check(sawGuildData, "new high score broadcast over GUILD (ReimuA Normal Stage 1)")
	H.check(sawServerData, "new high score broadcast over custom CHANNEL")
	H.check(sawDone, "broadcast transfer terminated with DONE")
	H.check(not sawReq, "high-score broadcast never sends REQ / ping-pong")
	-- Queue drains at <=1 message / 0.5 s: 4 messages need >= 1.8 s.
	H.check(#M.sentAddonMessages <= 4, "small update uses minimal chunk count")
	Play.Close()
	resetNet()
end

-- ---------------------------------------------------------- REQ throttling / no ping-pong
do
	local state = LB.GetState()
	LB.MergeRecords(state, "Asker", "Realm", "Mage", "guild", {}, M.fixedTime)
	resetNet()
	local before = LB._GetStats().responses
	local req = "FPTT|1|REQ|q1"
	emitGuild("FPTT", req, "Asker-Realm")
	emitGuild("FPTT", req, "Asker-Realm")
	H.eq(LB._GetStats().responses, 1, "first REQ answered once")
	H.check(LB._GetStats().queued >= 2, "response queues DATA/CHUNK and DONE")
	-- Throttled sends: no more than one message per adaptive interval.
	advance(0.3)
	H.eq(#M.sentAddonMessages, 1, "at most one message in first 0.3 s")
	advance(0.8)
	H.check(#M.sentAddonMessages >= 2, "second message after adaptive interval")
	advance(5)
	local sawReqOut = false
	local sawDataOut, sawDoneOut = false, false
	for _, msg in ipairs(M.sentAddonMessages) do
		if msg.text:find("|REQ|", 1, true) then sawReqOut = true end
		if msg.text:find("|DATA|", 1, true) then sawDataOut = true end
		if msg.text:find("|DONE|", 1, true) then sawDoneOut = true end
	end
	H.check(not sawReqOut, "answering REQ never sends another REQ")
	H.check(sawDataOut and sawDoneOut, "answer contains own DATA + DONE")
	-- Same sender REQ outside the cooldown is answered again (and duplicate
	-- bursts inside the cooldown were already collapsed above).
	local respBefore2 = LB._GetStats().responses
	emitGuild("FPTT", req, "Asker-Realm")
	H.eq(LB._GetStats().responses, respBefore2 + 1, "REQ after cooldown answered")
	advance(3)
	-- Receiving DATA/DONE never causes outgoing traffic.
	M.sentAddonMessages = {}
	local msgs = LB.EncodeRecords({ { shot = 0, stage = 1, diff = 1, score = 777777 } }, "xy", "Mage")
	for i = 1, #msgs do emitGuild("FPTT", msgs[i], "Quiet-Realm") end
	advance(2)
	H.eq(#M.sentAddonMessages, 0, "inbound DATA/DONE never triggers outgoing ping-pong")
	H.check(stateEntries()["quiet|realm"] ~= nil, "inbound data merged")
	resetNet()
end

-- ---------------------------------------------------------- global-API fallback (no C_ChatInfo)
do
	local savedCC = rawget(_G, "C_ChatInfo")
	rawset(_G, "C_ChatInfo", nil)
	M.sentAddonMessages = {}
	LB.RegisterPrefix()
	H.check(M.addonPrefixes["FPTT"] == true, "global RegisterAddonMessagePrefix fallback")
	LB.RequestSync("guild", true)
	advance(1)
	H.check(#M.sentAddonMessages >= 1, "global SendAddonMessage fallback sends")
	H.eq(M.sentAddonMessages[1].prefix, "FPTT", "global fallback prefix")
	rawset(_G, "C_ChatInfo", savedCC)
	resetNet()
end

-- ---------------------------------------------------------- panel layout / UI / commands
do
	Play.Close()
	H.check(Play.Open(), "reopen menu")
	Play.SetStage(1)
	Play.RefreshMenu()
	-- Restore local own-row scores used by the panel selector checks (the
	-- broadcast run above cleared the score files).
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	record("MarisaA", "Hard", 3, 2500000, false)
	record("MarisaB", "Extra", 7, 3000000, false)
	record("ReimuB", "Normal", 1, 900000, false)
	local bb = Play._GetLeaderboardButtons()
	H.check(bb.footer ~= nil, "Board footer button exists")
	H.eq(bb.footer.label:GetText(), "Board", "footer Board label")
	H.check(bb.panel ~= nil, "leaderboard panel exists")
	H.check(not Play.IsLeaderboardOpen(), "panel hidden initially")
	-- Open via footer.
	bb.footer:Click()
	H.check(Play.IsLeaderboardOpen(), "footer Board opens panel")
	H.check(not Play.IsSettingsOpen() and not Play.IsReplaysOpen(), "other submenus closed")
	local layout = Play._GetSubmenuLayout().board
	H.check(layout ~= nil, "board submenu layout exists")
	H.eq(bb.panel.submenuW, layout.w, "panel width matches layout")
	H.eq(bb.panel.submenuH, layout.h, "panel height matches layout")
	H.check(layout.w <= 640 and layout.h <= 480, "panel fits view")
	local overlay = Play._GetOverlayBackdrop().parent
	H.eq(bb.panel.parent, overlay, "panel parented to overlay")
	H.check(bb.panel:GetFrameLevel() > overlay:GetFrameLevel(), "panel raised above card")
	H.check(bb.panel.bg.color[4] >= 0.999, "panel background opaque")
	local main = Play._GetMainCardWidgets()
	for key, w in pairs(main) do
		if w then H.check(not w:IsShown(), "main card hidden while board open: " .. tostring(key)) end
	end
	-- All panel widgets fit and buttons do not overlap.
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
		bb.tabGuild, bb.tabServer, bb.stagePrev, bb.stageNext,
		bb.stageLabel, bb.diffPrev, bb.diffNext, bb.diffLabel,
		bb.pagePrev, bb.pageNext, bb.pageLabel, bb.watch, bb.refresh, bb.share, bb.back,
		bb.status, bb.note, bb.rows[1], bb.rows[10],
	}
	local rects = {}
	for i = 1, #widgets do
		local w = widgets[i]
		H.check(w ~= nil, "board widget exists: " .. i)
		local r = centered(w, w.h or 18)
		H.check(r.left >= -layout.w / 2 and r.right <= layout.w / 2, "board widget fits width " .. i)
		H.check(r.top <= layout.h / 2 and r.bottom >= -layout.h / 2, "board widget fits height " .. i)
		rects[#rects + 1] = r
	end
	for i = 1, #rects do
		for j = i + 1, #rects do
			H.check(not overlaps(rects[i], rects[j]), "board widgets do not overlap (" .. i .. "/" .. j .. ")")
		end
	end
	H.contains(bb.note:GetText(), "No backend", "honest no-backend note")
	H.contains(bb.note:GetText(), "client-reported", "honest client-reported note")
	-- Default tab/selectors and pagination controls.
	local st = Play._GetLeaderboardState()
	H.eq(st.open, true, "panel state open")
	H.eq(st.board, "guild", "default guild tab")
	H.eq(bb.tabGuild:GetText(), "Guild [on]", "active guild tab label")
	H.eq(bb.tabServer:GetText(), "Server", "inactive server tab label")
	H.eq(st.stage, 1, "default stage 1")
	H.check(st.difficulty == 1, "default difficulty Normal")
	-- Stage/difficulty selector cycles.
	local qStage3Hard = LB.Query({ board = "guild", stage = 3, difficulty = 2 })
	bb.stageNext:Click(); bb.stageNext:Click() -- stage 3
	bb.diffNext:Click() -- Hard (1 -> 2)
	st = Play._GetLeaderboardState()
	H.eq(st.stage, 3, "stage selector advances to 3")
	H.eq(st.difficulty, 2, "difficulty selector advances to Hard")
	H.eq(bb.stageLabel:GetText(), "Stage 3", "stage label updated")
	H.eq(bb.diffLabel:GetText(), "Hard", "difficulty label updated")
	H.check(#st.rows == 1 and st.rows[1].isOwn and st.rows[1].shotName == "MarisaA", "stage/diff filter shows own Stage 3 Hard row")
	H.contains(bb.rows[1]:GetText(), "[you]", "own row text marked [you]")
	H.contains(bb.rows[1]:GetText(), "2,500,000", "row uses Scores.FormatScore")
	H.check(bb.highlights[1]:IsShown(), "own row highlight shown")
	H.check(not bb.highlights[2]:IsShown(), "non-own row highlight hidden")
	H.eq(bb.rows[1].textColor and bb.rows[1].textColor[1], 1.0, "own row gold text color")
	-- Stage 7 forces Extra and disables difficulty buttons.
	for _ = 1, 4 do bb.stageNext:Click() end -- 3 -> 4,5,6,7
	st = Play._GetLeaderboardState()
	H.eq(st.stage, 7, "stage 7 selected")
	H.eq(st.difficulty, 4, "stage 7 forces Extra difficulty")
	H.eq(bb.diffLabel:GetText(), "Extra", "Extra difficulty label")
	H.check(not bb.diffPrev.enabled and not bb.diffNext.enabled, "difficulty disabled on Stage 7")
	H.eq(st.rows[1].score, 3000000, "Stage 7 Extra own row shown")
	-- Prev moves to Stage 6 and resets Extra difficulty to Normal.
	bb.stagePrev:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.stage, 6, "stage prev moves from 7 to 6")
	H.eq(st.difficulty, 1, "leaving Stage 7 resets Extra to Normal")
	-- Empty state on Stage 5.
	bb.stagePrev:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.stage, 5, "stage 5 selected")
	H.eq(st.total, 0, "Stage 5 has no entries")
	H.contains(bb.rows[1]:GetText(), "No entries cached", "empty-state message")
	H.contains(bb.status:GetText(), "Share: On", "status line shows sharing on")
	H.contains(bb.status:GetText(), "last sync:", "status line shows last sync")
	H.contains(bb.status:GetText(), "players cached", "status line shows cached entries")
	-- Pagination (12 peers + Alice on Stage 2 Hard; no own row there).
	bb.tabGuild:Click()
	for _ = 1, 3 do bb.stagePrev:Click() end -- 5 -> 4,3,2
	st = Play._GetLeaderboardState()
	H.eq(st.stage, 2, "stage 2 selected via prev")
	-- set difficulty Hard (currently 1)
	bb.diffNext:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.difficulty, 2, "Hard selected")
	-- Ensure data has 13 rows (12 peers + Alice): scratch cap tests didn't touch main DB.
	H.eq(st.total, 13, "Stage 2 Hard has 13 entries")
	H.eq(st.pageCount, 2, "page count 2")
	H.eq(#st.rows, 10, "page 1 shows 10 rows")
	H.check(bb.pageNext.enabled and bb.pagePrev.enabled, "page buttons enabled")
	bb.pageNext:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.page, 2, "next page")
	H.eq(#st.rows, 3, "page 2 shows 3 rows")
	H.eq(st.rows[1].rank, 11, "page 2 rank 11")
	bb.pagePrev:Click()
	H.eq(Play._GetLeaderboardState().page, 1, "prev page")
	-- Server tab switch + filtering.
	bb.tabServer:Click()
	st = Play._GetLeaderboardState()
	H.eq(st.board, "server", "server tab selected")
	H.eq(bb.tabServer:GetText(), "Server [on]", "server tab label active")
	H.eq(bb.tabGuild:GetText(), "Guild", "guild tab label inactive")
	-- Refresh button sends request (sharing on) and shows flash.
	M.sentAddonMessages = {}
	bb.refresh:Click()
	H.check(Play._GetLeaderboardState().flash ~= nil, "refresh shows status flash")
	advance(1)
	H.check(#M.sentAddonMessages >= 1, "refresh sends a throttled request")
	-- Esc closes the board and restores main card.
	env.keyDown(bb.panel, "ESCAPE")
	H.check(not Play.IsLeaderboardOpen(), "Esc on panel closes leaderboard")
	H.check(Play._GetMainCardWidgets().title:IsShown(), "main card restored after close")
	-- Footer toggles closed and open; Esc via play frame also closes.
	bb.footer:Click()
	H.check(Play.IsLeaderboardOpen(), "footer reopens board")
	env.keyDown(Play._GetFrame(), "ESCAPE")
	H.check(not Play.IsLeaderboardOpen(), "Esc via play frame closes leaderboard")
	-- Opening settings hides board (only one submenu at a time).
	bb.footer:Click()
	H.check(Play.OpenSettings(), "settings opens over board")
	H.check(not Play.IsLeaderboardOpen(), "opening settings closes board")
	Play.CloseSettings()
	H.check(Play._GetMainCardWidgets().title:IsShown(), "card restored after settings close")

	-- Commands.
	env.command("/fpttouhou board")
	H.check(Play.IsLeaderboardOpen(), "/fpttouhou board opens panel")
	H.check(H.findMessage(env, "Leaderboard opened:") ~= nil, "board command message")
	env.command("/fpttouhou board server")
	H.eq(Play._GetLeaderboardState().board, "server", "board server command selects server tab")
	H.check(H.findMessage(env, "server board") ~= nil, "board server message")
	env.command("/fpttouhou board guild")
	H.eq(Play._GetLeaderboardState().board, "guild", "board guild command selects guild tab")
	env.command("/fpttouhou board status")
	H.check(H.findMessage(env, "Guild board:") ~= nil, "board status prints guild status")
	H.check(H.findMessage(env, "Server board:") ~= nil, "board status prints server status")
	env.command("/fpttouhou board bogus")
	H.check(H.findMessage(env, "usage: /fpttouhou board") ~= nil, "board usage on bad arg")
	env.command("/fpttouhou shareboard status")
	H.check(H.findMessage(env, "shareboard: on") ~= nil, "shareboard status")
	env.command("/fpttouhou help")
	H.check(H.findMessage(env, "/fpttouhou board") ~= nil, "help lists board")
	H.check(H.findMessage(env, "/fpttouhou shareboard") ~= nil, "help lists shareboard")
	Play.CloseLeaderboard()
end

-- ---------------------------------------------------------- fullscreen layout compatibility
do
	env.command("/fpttouhou fullscreen on")
	H.check(Play.IsFullscreen(), "fullscreen enabled")
	H.check(Play.OpenLeaderboard("server"), "board opens in fullscreen")
	local bb = Play._GetLeaderboardButtons()
	local fs = Play._GetLayoutState()
	H.check(fs.content.width > 0 and fs.content.height > 0, "fullscreen content rect")
	H.check(fs.overlay.width > 0 and fs.overlay.height > 0, "fullscreen overlay rect")
	local function overlayRectToScreen(left, top, width, height)
		local x1, y1 = Play.OverlayToScreen(left, top)
		local x2, y2 = Play.OverlayToScreen(left + width, top + height)
		return {
			left = math.min(x1, x2), right = math.max(x1, x2),
			bottom = math.min(y1, y2), top = math.max(y1, y2),
		}
	end
	local function assertInside(inner, outer, label)
		H.check(inner.left >= outer.left - 1e-6, label .. ": left inside")
		H.check(inner.right <= outer.right + 1e-6, label .. ": right inside")
		H.check(inner.bottom >= outer.bottom - 1e-6, label .. ": bottom inside")
		H.check(inner.top <= outer.top + 1e-6, label .. ": top inside")
	end
	local layout = Play._GetSubmenuLayout().board
	local panelRect = overlayRectToScreen(320 - layout.w / 2, 240 - layout.h / 2, layout.w, layout.h)
	assertInside(panelRect, fs.overlay, "board panel inside fullscreen overlay")
	assertInside(panelRect, fs.content, "board panel inside fullscreen content")
	assertInside(panelRect, fs.frame, "board panel inside fullscreen UIParent")
	H.check(bb.panel:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(),
		"board raised above card in fullscreen")
	H.check(not Play._GetMainCardWidgets().title:IsShown(), "main card hidden while board open in fullscreen")
	local fb = bb.footer
	H.check(fb ~= nil, "footer board button exists in fullscreen")
	-- Fullscreen has no header/footer strips: the Board button is relocated
	-- into the right side panel chrome area (or compact chrome card on narrow
	-- screens) and its real screen rect stays inside that panel and screen.
	H.eq(fs.headerHidden, true, "fullscreen header hidden")
	H.eq(fs.footerHidden, true, "fullscreen footer hidden")
	H.check(fs.chrome ~= nil and fs.chrome.width > 0, "fullscreen chrome panel exists")
	local br = M.GetScreenRect(fb)
	H.check(br ~= nil and br.width > 0 and br.height > 0, "board button real screen rect valid")
	H.check(br.left >= fs.chrome.left - 1e-6 and br.right <= fs.chrome.right + 1e-6
		and br.bottom >= fs.chrome.bottom - 1e-6 and br.top <= fs.chrome.top + 1e-6,
		"board button inside fullscreen chrome area")
	H.check(br.left >= fs.frame.left - 1e-6 and br.right <= fs.frame.right + 1e-6
		and br.bottom >= fs.frame.bottom - 1e-6 and br.top <= fs.frame.top + 1e-6,
		"board button inside fullscreen screen bounds")
	if fs.sideColumns then
		H.check(br.left >= fs.hud.left - 1e-6 and br.right <= fs.hud.right + 1e-6
			and br.bottom >= fs.hud.bottom - 1e-6 and br.top <= fs.hud.top + 1e-6,
			"board button inside fullscreen side stats panel")
	end
	local layB = Play._GetChromeLayout().buttons.board
	H.check(layB ~= nil, "board button chrome layout exists")
	local bx1, by1 = Play.ChromeToScreen(layB.x + layB.w / 2, layB.y + layB.h / 2)
	H.check(bx1 >= br.left - 1e-3 and bx1 <= br.right + 1e-3
		and by1 >= br.bottom - 1e-3 and by1 <= br.top + 1e-3,
		"board button center matches chrome hit-mapping helper")
	env.keyDown(bb.panel, "ESCAPE")
	H.check(not Play.IsLeaderboardOpen(), "Esc closes board in fullscreen")
	env.command("/fpttouhou fullscreen off")
end

-- ---------------------------------------------------------- play-window close cleanup
do
	resetNet()
	env.command("/fpttouhou fullscreen off")
	Play.Close()
	-- Window is closed: no timers/queue/pending and channel left cleanly.
	H.eq(LB._GetStats().queued, 0, "no queue after window close")
	H.eq(LB._GetPendingCount(), 0, "no pending reassembly after window close")
	H.eq(LB._GetStats().tickerShown, false, "ticker hidden after window close")
	H.eq(M.channels[LB.CHANNEL_NAME], nil, "custom channel left on window close")
	-- Reopen rejoins the channel when sharing is on; then put a pending
	-- transfer and queued broadcast, close again and verify close clears them.
	Play.Open()
	H.check(M.channels[LB.CHANNEL_NAME] ~= nil, "channel rejoined on reopen")
	H.eq(LB._GetStats().tickerShown, false, "no ticker/timer on reopen")
	emitGuild("FPTT", "FPTT|1|DATA|zz|1|2||0,1,1,100", "Pending-Realm")
	LB.BroadcastBest(1, 1)
	H.check(LB._GetStats().queued > 0 or LB._GetPendingCount() > 0, "queued/pending work before close")
	Play.Close()
	H.eq(LB._GetStats().queued, 0, "queue cleared on close")
	H.eq(LB._GetPendingCount(), 0, "pending cleared on close")
	H.eq(LB._GetStats().tickerShown, false, "ticker hidden on close")
	H.eq(M.channels[LB.CHANNEL_NAME], nil, "channel left on close")
	Play.Open()
	H.check(M.channels[LB.CHANNEL_NAME] ~= nil, "channel rejoined again")
end

-- ---------------------------------------------------------- logout cleanup
do
	resetNet()
	-- Queue some output then logout; timers/queue/pending/channel are cleared.
	local msgs = LB.EncodeRecords({ { shot = 0, stage = 1, diff = 1, score = 111 } }, "xl", "Mage")
	for i = 1, #msgs do emitGuild("FPTT", msgs[i], "Pending-Realm") end
	-- Leave a pending transfer incomplete.
	emitGuild("FPTT", "FPTT|1|DATA|zz|1|2||0,1,1,100", "Pending-Realm")
	LB.BroadcastBest(1, 1)
	H.check(LB._GetStats().queued > 0 or LB._GetPendingCount() > 0, "queued/pending work before logout")
	M.SendEvent("PLAYER_LOGOUT")
	H.eq(LB._GetStats().queued, 0, "queue cleared on logout")
	H.eq(LB._GetPendingCount(), 0, "pending reassembly cleared on logout")
	H.eq(LB._GetStats().tickerShown, false, "ticker hidden on logout")
	H.eq(M.channels[LB.CHANNEL_NAME], nil, "custom channel left on logout")
	H.assertSerializable(readDb(), "DB plain after logout")
end

-- ---------------------------------------------------------- reload persistence
do
	local now = 1800000000
	local env2 = H.boot({
		dataPack = true, apiCostMs = 0.00005,
		seed = { play = {
			openOnLogin = false, shareLeaderboard = false,
			leaderboard = {
				version = 1,
				lastSync = { guild = now, server = now - 50 },
				entries = {
					["stored|realm"] = {
						name = "Stored", realm = "Realm", class = "Warlock", updated = now - 10,
						guild = { ["1:1"] = { score = 222222, shot = 1, stage = 1, diff = 1, updated = now - 10 } },
						server = { ["7:4"] = { score = 777777, shot = 3, stage = 7, diff = 4, updated = now - 20 } },
					},
				},
			},
		} },
	})
	local T2, LB2, S2 = env2.T, env2.T.Leaderboard, env2.T.Settings
	H.eq(T2.Leaderboard, LB2, "reload boot leaderboard module")
	H.eq(S2.GetShareLeaderboard(), false, "restored shareLeaderboard off")
	local qg2 = LB2.Query({ board = "guild", stage = 1, difficulty = 1 })
	H.eq(qg2.rows[1].name, "Stored", "restored guild entry persisted")
	H.eq(qg2.rows[1].score, 222222, "restored guild score")
	H.eq(qg2.rows[1].class, "Warlock", "restored class")
	H.eq(qg2.lastSync, now, "restored lastSync")
	local qs2 = LB2.Query({ board = "server", stage = 7, difficulty = 4 })
	H.eq(qs2.rows[1].name, "Stored", "restored server Extra entry")
	H.eq(qs2.rows[1].score, 777777, "restored server Extra score")
	H.check(env2.M.channels[LB.CHANNEL_NAME] == nil, "share off boot does not join custom channel")
end

H.finish("leaderboard")
