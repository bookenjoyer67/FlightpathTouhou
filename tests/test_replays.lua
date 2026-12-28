-- 0.29.0 Phase F2 slice: deterministic plain-data replays (input-run
-- recording, validation/sanitization, playback parity through the play
-- window, Replays panel/commands, no save/score/Extra side effects).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: replays (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Replay, Scores = env.M, env.T, env.T.Play, env.T.Replay, env.T.Scores
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Replay ~= nil, "replay module loaded")
local db = rawget(_G, "FlightpathTouhouDB")
H.check(type(db.play.replays) == "table", "replay table created on boot")
H.eq(db.play.replays.version, 1, "replay table version 1")
H.eq(#db.play.replays.records, 0, "fresh replay table empty")
H.assertSerializable(db, "DB after boot")

-- ---------------------------------------------------------- input masks
do
	local mask = Replay.EncodeInput({ left = true, shoot = true, bomb = true })
	H.eq(mask, 1 + 32 + 64, "EncodeInput bit mask")
	local dec = Replay.DecodeInput(mask)
	H.eq(dec.left, true, "decode left")
	H.eq(dec.right, false, "decode right false")
	H.eq(dec.shoot, true, "decode shoot")
	H.eq(dec.bomb, true, "decode bomb")
	H.eq(dec.focus, false, "decode focus false")
	H.eq(Replay.DecodeInput(0).up, false, "decode zero mask")
	H.eq(Replay.EncodeInput(nil), 0, "EncodeInput nil")
end

-- ---------------------------------------------------------- recorder compression
do
	local rec = Replay.NewRecorder({
		stage = 2, difficulty = 2, character = 1, shot = 1, seed = 4660,
		practice = false,
	})
	Replay.RecordInput(rec, 0, 0)
	Replay.RecordInput(rec, 1, 0)
	Replay.RecordInput(rec, 2, 2)
	Replay.RecordInput(rec, 3, 2)
	Replay.RecordInput(rec, 4, 0)
	H.eq(#rec.runs, 3, "unchanged input ticks are compressed")
	H.eq(rec.runs[1].t, 0, "first input run tick 0")
	H.eq(rec.runs[2].t, 2, "second input run tick 2")
	H.eq(rec.runs[2].m, 2, "right mask stored")
	H.eq(rec.runs[3].t, 4, "third input run tick 4")
	Replay.RecordAdvance(rec, 5)
	Replay.RecordAdvance(rec, 5)
	Replay.RecordAdvance(rec, 12)
	H.eq(#rec.advances, 2, "advance ticks deduped")
	H.eq(rec.advances[1], 5, "first advance tick")
	H.eq(rec.advances[2], 12, "second advance tick")
	local record = Replay.Finish(rec, 20, { score = 123450, reason = "stopped" })
	H.check(record ~= nil, "Finish validates recorder")
	H.eq(record.version, 1, "finished version 1")
	H.eq(record.stage, 2, "finished stage")
	H.eq(record.difficulty, 2, "finished difficulty")
	H.eq(record.character, 1, "finished character")
	H.eq(record.shot, 1, "finished shot")
	H.eq(record.seed, 4660, "finished seed")
	H.eq(record.ticks, 20, "finished ticks")
	H.eq(record.score, 123450, "finished score")
	H.eq(record.reason, "stopped", "finished reason")
	H.eq(#record.runs, 3, "finished input runs")
	H.eq(#record.advances, 2, "finished advances")
	H.assertSerializable(record, "finished replay plain")

	-- Playback cursor semantics.
	local player = Replay.NewPlayer(record)
	H.eq(Replay.MaskAt(player, 0), 0, "mask at tick 0")
	local in2 = Replay.InputAt(player, 2)
	H.eq(in2.right, true, "input at tick 2 right")
	H.eq(in2.left, false, "input at tick 2 not left")
	H.eq(Replay.InputAt(player, 3).right, true, "input persists through tick 3")
	H.eq(Replay.InputAt(player, 4).right, false, "input returns to zero at tick 4")
	H.eq(Replay.PopAdvance(player, 4), false, "no advance at tick 4")
	H.eq(Replay.PopAdvance(player, 5), true, "advance consumed at tick 5")
	H.eq(Replay.PopAdvance(player, 5), false, "advance not repeated")
	H.eq(Replay.PopAdvance(player, 12), true, "second advance consumed")
	H.eq(Replay.PopAdvance(player, 13), false, "no more advances")
end

-- ---------------------------------------------------------- validation
do
	local function stageExists(id) return id >= 1 and id <= 7 end
	local base = {
		version = 1, stage = 2, difficulty = 1, character = 0, shot = 1,
		seed = 4660, practice = false, name = "", ticks = 10,
		runs = { { t = 0, m = 0 }, { t = 5, m = 32 } },
		advances = { 7 }, score = 5000, reason = "clear", savedAt = 1790000000,
	}
	local ok = Replay.Validate(base, stageExists)
	H.check(ok ~= nil, "valid replay accepted")
	H.eq(ok.shot, 1, "validated shot")
	H.eq(ok.reason, "clear", "validated reason")
	H.assertSerializable(ok, "validated replay plain")

	local legacy = Replay.Validate({ stage = 1, difficulty = 0, character = 1, shot = 0,
		seed = 7, ticks = 3, runs = { { t = 0, m = 0 } } }, stageExists)
	H.eq(legacy, nil, "unversioned replay rejected")

	local extra = Replay.Validate({ version = 1, stage = 1, difficulty = 1, character = 0,
		shot = 0, seed = 1, name = "", ticks = 2, runs = { { t = 0, m = 0 } },
		reason = "weird", unknownField = 42, runs2 = {} }, stageExists)
	H.check(extra ~= nil, "unknown fields ignored")
	H.eq(extra.reason, "unknown", "unknown reason coerced")
	H.eq(extra.unknownField, nil, "unknown field dropped")

	local function bad(reason, mutate)
		local r = T.CopyPlain(base)
		mutate(r)
		H.eq(Replay.Validate(r, stageExists), nil, "reject " .. reason)
	end
	H.eq(Replay.Validate("nope", stageExists), nil, "reject non-table replay")
	bad("missing version", function(r) r.version = nil end)
	bad("old version 0", function(r) r.version = 0 end)
	bad("future version", function(r) r.version = 99 end)
	bad("non-integer version", function(r) r.version = 1.5 end)
	bad("missing name", function(r) r.name = nil end)
	bad("non-string name", function(r) r.name = 42 end)
	bad("bad stage", function(r) r.stage = 0 end)
	bad("stage not in pack", function(r) r.stage = 99 end)
	bad("bad difficulty", function(r) r.difficulty = 5 end)
	bad("stage 7 non-Extra", function(r) r.stage = 7; r.difficulty = 1 end)
	bad("bad character", function(r) r.character = 2 end)
	bad("bad shot", function(r) r.shot = -1 end)
	bad("bad seed", function(r) r.seed = 70000 end)
	bad("zero ticks", function(r) r.ticks = 0 end)
	bad("fractional ticks", function(r) r.ticks = 1.5 end)
	bad("huge ticks", function(r) r.ticks = Replay.MAX_TICKS + 1 end)
	bad("missing runs", function(r) r.runs = nil end)
	bad("empty runs", function(r) r.runs = {} end)
	bad("run tick out of range", function(r) r.runs = { { t = 10, m = 0 } } end)
	bad("run mask out of range", function(r) r.runs = { { t = 0, m = 128 } } end)
	bad("run tick not increasing", function(r) r.runs = { { t = 2, m = 0 }, { t = 2, m = 1 } } end)
	bad("run tick decreasing", function(r) r.runs = { { t = 5, m = 0 }, { t = 2, m = 1 } } end)
	bad("run entry not table", function(r) r.runs = { "bad" } end)
	bad("advances not table", function(r) r.advances = 7 end)
	bad("negative advance", function(r) r.advances = { -1 } end)
	bad("advance past ticks", function(r) r.advances = { 11 } end)
	bad("advances not increasing", function(r) r.advances = { 3, 3 } end)
	bad("restore missing state", function(r) r.restore = { score = 0, lives = 3, bombs = 0, power = 0 } end)
	bad("bad restore lives", function(r) r.restore = { score = 0, lives = 0, bombs = 0, power = 0 } end)
	bad("bad restore power", function(r) r.restore = { score = 0, lives = 3, bombs = 0, power = 200 } end)
	bad("negative score", function(r) r.score = -1 end)
	bad("string score", function(r) r.score = "lots" end)
	bad("negative savedAt", function(r) r.savedAt = -1 end)
	do
		local fn = T.CopyPlain(base)
		fn.evil = function() end
		H.eq(Replay.Validate(fn, stageExists), nil, "reject function field")
		local mt = setmetatable(T.CopyPlain(base), { __index = {} })
		H.eq(Replay.Validate(mt, stageExists), nil, "reject metatable")
		local cyc = T.CopyPlain(base)
		cyc.self = cyc
		H.eq(Replay.Validate(cyc, stageExists), nil, "reject cycle")
	end
end

-- ---------------------------------------------------------- DB storage + sanitization
do
	local scratch = { play = { replays = { version = 1, records = {} } } }
	local function makeRecord(i, overrides)
		local r = {
			version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
			seed = i, name = "", ticks = 3, runs = { { t = 0, m = 0 } },
			score = i * 100, reason = "clear", savedAt = 1000 + i,
		}
		if overrides then for k, v in pairs(overrides) do r[k] = v end end
		return r
	end
	for i = 1, 6 do
		local added = Replay.Add(scratch, makeRecord(i), function() return true end)
		H.check(added ~= nil, "add replay " .. i)
	end
	local list = Replay.List(scratch)
	H.eq(#list, Replay.MAX_RECORDS, "records capped at MAX_RECORDS")
	H.eq(Replay.Get(scratch, 1).seed, 6, "index 1 is newest record")
	H.eq(Replay.Get(scratch, 5).seed, 2, "index 5 is oldest kept record")
	H.eq(Replay.GetLatest(scratch).seed, 6, "latest is newest")
	H.eq(Replay.Get(scratch, 6), nil, "out-of-range index nil")
	H.contains(Replay.Describe(Replay.Get(scratch, 1)), "Stage 1 - Normal - ReimuA", "describe stage/diff/shot")
	H.contains(Replay.Describe(Replay.Get(scratch, 1)), "seed 6", "describe seed")
	H.contains(Replay.Describe(Replay.Get(scratch, 1)), "score 600", "describe score")
	H.eq(Replay.Add(scratch, { version = 99 }, function() return true end), nil, "invalid record not added")
	H.assertSerializable(scratch, "replay DB plain")

	local corrupt = { play = { replays = {
		version = 1,
		records = {
			makeRecord(1),
			"junk",
			{ version = 1, stage = 99, difficulty = 1, character = 0, shot = 0,
				seed = 2, ticks = 3, runs = { { t = 0, m = 0 } } },
			makeRecord(3, { evil = function() end }),
			makeRecord(4, { score = 400 }),
			{ version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
				seed = 5, name = "", ticks = 3, runs = { { t = 0, m = 0 } } },
		},
		extra = function() end,
	} } }
	local state = Replay.Ensure(corrupt)
	H.eq(state.version, 1, "sanitized version 1")
	H.eq(state.extra, nil, "unknown replay field dropped")
	H.eq(#state.records, 3, "only valid plain records kept")
	H.eq(state.records[1].seed, 1, "valid first record kept")
	H.eq(state.records[2].seed, 4, "valid record after bad dropped")
	H.eq(state.records[3].seed, 5, "valid final record kept")
	H.assertSerializable(corrupt, "corrupt replays sanitized plain")

	local future = { play = { replays = { version = 99, records = { makeRecord(1) } } } }
	local fs = Replay.Ensure(future)
	H.eq(#fs.records, 0, "future replay version resets records")
	for label, container in pairs({
		bare = { makeRecord(1) },
		wrapper = { version = 1, replays = { makeRecord(1) } },
		newestFirst = { version = 1, newestFirst = true, records = { makeRecord(1) } },
	}) do
		local dbt = { play = { replays = container } }
		local st = Replay.Ensure(dbt)
		H.eq(#st.records, 0, "non-current replay container resets: " .. label)
		H.eq(st.version, Replay.VERSION, "reset container version: " .. label)
	end
	local singular = { play = { replay = makeRecord(1) } }
	H.eq(#Replay.Ensure(singular).records, 0, "singular play.replay is not read")
	Replay.Clear(scratch)
	H.eq(#Replay.List(scratch), 0, "Clear empties replay records")
end

-- ------------------------------------------------ Play recording + exact playback
H.check(Play._GetButtons().replaysFooter ~= nil, "footer Replays button exists")
-- Clear any save/scores state created by boot.
db.play.save = nil
local scoresBefore = T.CopyPlain(db.play.scores)
local extraBefore = db.play.extraUnlocked

local frame = Play._GetFrame()
local function snapshot(sim, combat)
	return {
		tick = sim.tick, timelineTime = sim.timelineTime,
		x = sim.player.x, y = sim.player.y,
		state = sim.player.state, lives = sim.player.lives,
		bombs = sim.player.bombs, power = sim.power,
		score = sim.score, rng = sim.rngSeed, graze = sim.graze or 0,
		shots = combat.shotsFired or 0,
	}
end
local function checkSnap(actual, expected, label)
	H.eq(actual.tick, expected.tick, label .. " tick")
	H.eq(actual.timelineTime, expected.timelineTime, label .. " timelineTime")
	H.near(actual.x, expected.x, 1e-9, label .. " player x")
	H.near(actual.y, expected.y, 1e-9, label .. " player y")
	H.eq(actual.state, expected.state, label .. " player state")
	H.eq(actual.lives, expected.lives, label .. " lives")
	H.eq(actual.bombs, expected.bombs, label .. " bombs")
	H.eq(actual.power, expected.power, label .. " power")
	H.eq(actual.score, expected.score, label .. " score")
	H.eq(actual.rng, expected.rng, label .. " RNG seed")
	H.eq(actual.graze, expected.graze, label .. " graze")
	H.eq(actual.shots, expected.shots, label .. " shotsFired")
end

Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "live run started")
H.eq(Play._GetReplayState().mode, "record", "live run records a replay")
H.check(Play.IsRecordingReplay(), "IsRecordingReplay")
H.check(not Play.IsReplay(), "not replaying live")
local sim = Play._GetSim()
local combat = Play._GetCombat()
H.eq(Play._GetHud().sub._text, "Normal  -  ReimuA", "live HUD tag not replay")
local liveBefore = snapshot(sim, combat)
local liveSnaps = {}

local function liveSteps(n)
	for _ = 1, n do
		env.step(1 / 60)
		liveSnaps[#liveSnaps + 1] = snapshot(Play._GetSim(), Play._GetCombat())
	end
end
env.keyDown(frame, "RIGHT")
liveSteps(20)
env.keyDown(frame, "LSHIFT")
liveSteps(10)
env.keyUp(frame, "LSHIFT")
env.keyUp(frame, "RIGHT")
env.keyDown(frame, "Z")
liveSteps(30)
env.keyUp(frame, "Z")
env.keyDown(frame, "UP")
liveSteps(12)
env.keyUp(frame, "UP")
env.keyDown(frame, "X")
liveSteps(2)
env.keyUp(frame, "X")
liveSteps(18)
local liveTicks = #liveSnaps
local finalLive = liveSnaps[#liveSnaps]
H.check(liveTicks >= 80, "live run recorded enough ticks")
H.eq(sim.player.gameOver, false, "live run still alive")
H.eq(Play._GetReplayState().mode, "record", "still recording during live run")
H.check(Play._GetReplayState().hasRecorder, "recorder active during live run")
-- Close commits the partial replay (reason "closed") and the normal run save.
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "live run closed")
db = rawget(_G, "FlightpathTouhouDB")
local list = Replay.List(db)
H.eq(#list, 1, "closing a live run commits one replay")
local rec1 = list[1]
H.eq(rec1.stage, 1, "recorded stage")
H.eq(rec1.difficulty, 1, "recorded difficulty")
H.eq(rec1.character, 0, "recorded character")
H.eq(rec1.shot, 0, "recorded shot")
H.eq(rec1.practice, false, "recorded practice false")
H.eq(rec1.ticks, liveTicks, "recorded tick count matches live steps")
H.eq(rec1.reason, "closed", "partial replay reason closed")
H.eq(rec1.score, finalLive.score, "recorded final score")
H.check(#rec1.runs >= 1, "recorded input runs")
H.assertSerializable(db, "DB after live recording")
H.check(db.play.save ~= nil, "live close still captures the run save")
H.eq(Play.DescribeReplay(rec1), Replay.Describe(rec1), "Play.DescribeReplay delegates")

-- StartReplay switches selection back to the recorded stage/selection.
db.play.save = nil
local highBeforeReplay = Scores.GetHighScore("ReimuA", "Normal")
local pscrBeforeReplay = Scores.GetPscr("ReimuA", 1, "Normal")
H.check(Play.SetStage(3), "switch away to stage 3 while hidden")
H.eq(Play._GetStageId(), 3, "active stage 3")
H.check(Play.StartReplay(rec1), "StartReplay accepts valid record")
H.eq(Play._GetPhase(), "playing", "replay starts playing")
H.check(Play.IsReplay(), "IsReplay true during playback")
H.eq(Play._GetReplayState().mode, "play", "replay mode play")
H.check(Play._IsCapturing(), "replay captures keyboard for pause")
H.eq(Play.GetStage(), 1, "replay switches to recorded stage")
H.eq(Play._GetStageId(), 1, "active stage follows replay")
H.eq(Play._GetSim().stageId, 1, "replay sim stage")
H.eq(Play._GetSim().difficulty, 1, "replay sim difficulty")
H.eq(Play._GetSim().rngSeed, liveBefore.rng, "replay starts from same RNG state")
H.eq(Play._GetHud().sub._text, "Replay  -  Normal  -  ReimuA", "replay HUD tag")
checkSnap(snapshot(Play._GetSim(), Play._GetCombat()), liveBefore, "replay tick 0")

local psim, pcombat = Play._GetSim(), Play._GetCombat()
for i = 1, liveTicks - 1 do
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "replay still playing at tick " .. i)
	H.eq(Play._GetReplayState().mode, "play", "replay mode still play tick " .. i)
	checkSnap(snapshot(psim, pcombat), liveSnaps[i], "replay parity tick " .. i)
end
env.step(1 / 60)
H.eq(Play._GetPhase(), "menu", "replay returns to menu after recorded ticks")
H.eq(Play.IsReplay(), false, "replay mode finished")
H.eq(Play._GetOverlayTitle(), "REPLAY FINISHED", "replay finished card title")
H.contains(Play._GetOverlayDesc(), "End of replay", "replay finished reason")
H.contains(Play._GetOverlayDesc(), "Stage 1 - Normal - ReimuA", "replay card describes record")
local result = Play._GetReplayResult()
H.check(result ~= nil, "replay result stored")
H.eq(result.replay, true, "replay result flagged")
H.eq(result.reason, "End of replay", "replay result reason")
H.eq(result.stage, 1, "replay result stage")
H.eq(result.ticks, liveTicks, "replay result ticks")
H.eq(result.score, finalLive.score, "replay result score")
H.eq(result.lives, finalLive.lives, "replay result lives")
H.eq(result.bombs, finalLive.bombs, "replay result bombs")
H.eq(result.power, finalLive.power, "replay result power")
H.eq(result.rngSeed, finalLive.rng, "replay result RNG")
H.near(result.playerX, finalLive.x, 1e-9, "replay result player x")
H.near(result.playerY, finalLive.y, 1e-9, "replay result player y")
H.eq(result.shotsFired, finalLive.shots, "replay result shots")
-- Playback must not write run saves, scores, replays or Extra unlocks.
H.eq(db.play.save, nil, "replay does not write a run save")
H.eq(#Replay.List(db), 1, "replay does not add another record")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), highBeforeReplay, "replay leaves high score table untouched")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), pscrBeforeReplay, "replay leaves practice best untouched")
H.eq(db.play.extraUnlocked, extraBefore, "replay leaves Extra unlock unchanged")
H.assertSerializable(db, "DB after replay playback")

-- ------------------------------------------------ Replays panel + commands
do
	local rb = Play._GetReplayButtons()
	H.check(rb.footer ~= nil and rb.panel ~= nil, "replay panel widgets exist")
	rb.footer:Click()
	H.check(Play.IsReplaysOpen(), "footer Replays opens the panel")
	H.eq(rb.title:GetText(), "REPLAYS", "replay panel title")
	H.contains(rb.desc:GetText(), "Stage 1 - Normal - ReimuA", "replay panel describes record")
	H.contains(rb.count:GetText(), "Replay 1 of 1", "replay panel count")
	H.check(rb.play.enabled, "Play Replay enabled with record")
	H.check(rb.clear.enabled, "Clear All enabled with record")
	H.check(not rb.prev.enabled and not rb.next.enabled, "cycling disabled with one record")
	rb.back:Click()
	H.check(not Play.IsReplaysOpen(), "Back closes replay panel")

	env.command("/fpttouhou replay list")
	H.check(H.findMessage(env, "Replays (1, newest first)") ~= nil, "replay list command")
	H.check(H.findMessage(env, "Stage 1 - Normal - ReimuA") ~= nil, "replay list shows record")
	env.command("/fpttouhou replay info 1")
	H.check(H.findMessage(env, "Input runs:") ~= nil, "replay info command")
	env.command("/fpttouhou replays")
	H.check(Play.IsReplaysOpen(), "/fpttouhou replays opens panel")
	Play.CloseReplays()
	env.command("/fpttouhou replay info 9")
	H.check(H.findMessage(env, "No replay #9") ~= nil, "replay info missing index")
	env.command("/fpttouhou replay play 1")
	H.check(Play.IsReplay(), "replay play command starts playback")
	H.eq(Play._GetPhase(), "playing", "replay play command phase")
	env.command("/fpttouhou replay stop")
	H.eq(Play._GetPhase(), "menu", "replay stop returns to menu")
	H.eq(Play._GetReplayResult().reason, "Stopped", "replay stop reason")
	H.check(H.findMessage(env, "Replay stopped.") ~= nil, "replay stop message")
	env.command("/fpttouhou replay stop")
	H.check(H.findMessage(env, "No replay is playing.") ~= nil, "replay stop when idle message")
	env.command("/fpttouhou help")
	H.check(H.findMessage(env, "/fpttouhou replay") ~= nil, "help mentions replay command")
end

-- ------------------------------------------------ dialogue advance recording
do
	H.check(Play.Open(), "reopen play window")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "live run for dialogue advance")
	sim = Play._GetSim()
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(sim.tick, 5, "five ticks before dialogue")
	sim.msgActive = true
	sim.msgScript = 0
	sim.msgAdvances = 0
	env.step(1 / 60)
	H.eq(sim.tick, 5, "dialogue freezes simulation steps")
	env.keyDown(frame, "Z")
	H.eq(sim.msgActive, false, "Z dismisses recorded dialogue")
	H.eq(sim.msgAdvances, 1, "dialogue advance counted")
	env.keyUp(frame, "Z")
	for _ = 1, 3 do env.step(1 / 60) end
	H.eq(sim.tick, 8, "three more ticks after dialogue")
	Play._GetButtons().closeFooter:Click()
	db = rawget(_G, "FlightpathTouhouDB")
	local rec = Replay.GetLatest(db)
	H.check(rec ~= nil, "dialogue run committed")
	H.eq(rec.ticks, 8, "dialogue run ticks")
	H.eq(#rec.advances, 1, "one dialogue advance recorded")
	H.eq(rec.advances[1], 5, "advance recorded at frozen tick 5")
	H.check(Play.StartReplay(rec), "dialogue replay starts")
	psim = Play._GetSim()
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(psim.tick, 5, "replay reached tick 5")
	-- Recreate the dialogue state at the recorded tick; playback must consume
	-- the recorded advance and continue stepping instead of stalling.
	psim.msgActive = true
	psim.msgScript = 0
	psim.msgAdvances = 0
	env.step(1 / 60)
	H.eq(psim.msgActive, false, "playback consumed recorded advance")
	H.eq(psim.msgAdvances, 1, "playback dialogue advance counted")
	H.eq(psim.tick, 6, "playback stepped past the dialogue tick")
	for _ = 1, 2 do env.step(1 / 60) end
	H.eq(Play._GetPhase(), "menu", "dialogue replay finished at record end")
	H.eq(Play._GetReplayResult().reason, "End of replay", "dialogue replay end reason")
end

-- ------------------------------------------------ game over + clear playback endings
do
	H.check(Play.Open(), "open menu for game-over recording")
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	env.step(1 / 60)
	env.step(1 / 60)
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "live game over")
	db = rawget(_G, "FlightpathTouhouDB")
	local rec = Replay.GetLatest(db)
	H.check(rec ~= nil, "game over commits a replay")
	H.eq(rec.reason, "gameover", "game over replay reason")
	H.eq(rec.ticks, 3, "game over replay ticks")
	H.check(rec.score >= 0, "game over replay score")

	-- Replay the game-over record; injecting gameOver at the last tick makes
	-- playback finish with the Game over card path.
	Play._GetButtons().resume:Click() -- Try Again starts a new live run
	H.eq(Play._GetPhase(), "playing", "Try Again live")
	Play._GetButtons().closeFooter:Click()
	H.check(Play.Open(), "menu reopened")
	H.check(Play.StartReplay(rec), "game over replay starts")
	psim = Play._GetSim()
	env.step(1 / 60)
	env.step(1 / 60)
	psim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "menu", "game over replay finishes")
	H.eq(Play._GetReplayResult().reason, "Game over", "game over replay result")

	-- Short synthetic clear record: clear detection ends playback at 30 ticks.
	local clearRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 1234, practice = false, name = "", ticks = 60,
		runs = { { t = 0, m = 0 } }, advances = {}, score = 0,
		reason = "clear", savedAt = 1,
	}, function(id) return id >= 1 and id <= 7 end)
	H.check(clearRec ~= nil, "synthetic clear replay valid")
	H.check(Play.StartReplay(clearRec), "synthetic clear replay starts")
	psim = Play._GetSim()
	psim.timeline = {}
	psim.enemies = {}
	psim.bossPresent = false
	psim.bosses = {}
	psim.player.invulnerable = 100000
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
	H.eq(Play._GetPhase(), "menu", "clear replay returns to menu")
	H.eq(Play._GetReplayResult().reason, "Stage clear", "clear replay result reason")
	H.eq(Play._GetReplayResult().ticks, 30, "clear replay ends at 30 clean ticks")
end

-- ------------------------------------------------ resume replay restore metadata
do
	H.check(Play.SetStage(2), "select stage 2 for restore replay")
	H.check(Play.Open(), "open stage 2 menu")
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	H.eq(sim.power, 64, "stage 2 fresh power 64")
	env.step(1 / 60)
	env.step(1 / 60)
	sim.score = 222222
	sim.guiScore = 222222
	sim.player.lives = 2
	sim.player.bombs = 1
	sim.power = 96
	sim.playerPower = 96
	Play.Pause("paused")
	Play._GetButtons().closeFooter:Click()
	H.check(Play.Open(), "menu reopened with saved run")
	db = rawget(_G, "FlightpathTouhouDB")
	H.check(db.play.save ~= nil, "stage 2 save exists")
	Play._GetButtons().continue:Click()
	H.eq(Play._GetPhase(), "playing", "Resume Run starts live run")
	sim = Play._GetSim()
	H.eq(sim.stageId, 2, "resumed sim stage 2")
	H.eq(sim.score, 222222, "resumed score")
	H.eq(sim.player.lives, 2, "resumed lives")
	env.step(1 / 60)
	env.step(1 / 60)
	Play._GetButtons().closeFooter:Click()
	rec = Replay.GetLatest(db)
	H.check(rec ~= nil, "resumed run committed replay")
	H.check(rec.restore ~= nil, "resumed replay stores restore snapshot")
	H.eq(rec.restore.score, 222222, "restore snapshot score")
	H.eq(rec.restore.lives, 2, "restore snapshot lives")
	H.eq(rec.restore.bombs, 1, "restore snapshot bombs")
	H.eq(rec.restore.power, 96, "restore snapshot power")
	H.eq(rec.stage, 2, "resumed replay stage 2")
	H.check(Play.StartReplay(rec), "restore replay starts")
	psim = Play._GetSim()
	H.eq(psim.stageId, 2, "restore replay stage 2")
	H.eq(psim.score, 222222, "restore replay restores score")
	H.eq(psim.player.lives, 2, "restore replay restores lives")
	H.eq(psim.player.bombs, 1, "restore replay restores bombs")
	H.eq(psim.power, 96, "restore replay restores power")
	Play.StopReplay()
end

-- ------------------------------------------------ clear/list formatting + cleanup
do
	env.command("/fpttouhou replay clear")
	H.eq(#Replay.List(rawget(_G, "FlightpathTouhouDB")), 0, "replay clear command empties records")
	H.check(H.findMessage(env, "Saved replays cleared.") ~= nil, "replay clear message")
	env.command("/fpttouhou replay list")
	H.check(H.findMessage(env, "No replays recorded yet") ~= nil, "replay list empty message")
	H.check(Play.OpenReplays(), "panel opens with no records")
	local rb = Play._GetReplayButtons()
	H.eq(rb.desc:GetText(), "No replays recorded yet.\nFinish or close a stage run to record one.", "empty replay panel text")
	H.eq(rb.count:GetText(), "0 replays", "empty replay count")
	H.check(not rb.play.enabled, "Play Replay disabled when empty")
	H.check(not rb.clear.enabled, "Clear All disabled when empty")
	Play.CloseReplays()
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB serializable at end")
end

M.messages = {}
H.finish("replays")
