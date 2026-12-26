-- 0.43.0 optional-extra slice: best-effort replay compatibility across old
-- record/container format changes (missing/version aliases, legacy field
-- names/shapes, per-tick input arrays, old restore aliases, bare/legacy DB
-- containers) without breaking current v1 records or validation strictness.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00001 })
local T, Play, Replay = env.T, env.T.Play, env.T.Replay
H.eq(T.VERSION, "0.46.0", "addon version")
H.check(Replay ~= nil, "replay module loaded")
H.check(type(Replay.Migrate) == "function", "Replay.Migrate exists")

local function stageExists(id) return id >= 1 and id <= 7 end

-- ---------------------------------------------------------- legacy record shapes
do
	-- Unversioned legacy record: legacy selection aliases, hex seed string,
	-- numeric practice, per-tick input mask array (ticks derived), legacy
	-- dialogue-advance entry shape, numeric string score/timestamp, reason
	-- alias and slot-name alias.
	local legacy = {
		stageId = "3", diff = "Hard", character = "Reimu", shot = "B",
		rngSeed = "0x1234", practice = 1,
		inputs = { 0, 0, 32, 32, 0 },
		dialogueAdvances = { { tick = 2 }, { t = 4 } },
		finalScore = "12345", result = "stage_clear",
		timestamp = "1790000000", slotName = "  Legacy Run  ",
		unknownLegacyJunk = { 1, 2, 3 },
	}
	local rec, err = Replay.Migrate(legacy, stageExists)
	H.check(rec ~= nil, "legacy unversioned record migrates: " .. tostring(err))
	H.eq(rec.version, 1, "migrated output is current version 1")
	H.eq(rec.stage, 3, "legacy stageId string parsed")
	H.eq(rec.difficulty, 2, "legacy diff name parsed")
	H.eq(rec.character, 0, "legacy character name parsed")
	H.eq(rec.shot, 1, "legacy shot letter parsed")
	H.eq(rec.seed, 4660, "legacy hex rngSeed parsed")
	H.eq(rec.practice, true, "legacy numeric practice 1 -> true")
	H.eq(rec.ticks, 5, "legacy ticks derived from per-tick inputs length")
	H.eq(#rec.runs, 3, "per-tick inputs compressed to run changes")
	H.eq(rec.runs[1].t, 0, "first compressed run tick 0")
	H.eq(rec.runs[1].m, 0, "first compressed run mask 0")
	H.eq(rec.runs[2].t, 2, "second compressed run tick 2")
	H.eq(rec.runs[2].m, 32, "second compressed run mask 32")
	H.eq(rec.runs[3].t, 4, "third compressed run tick 4")
	H.eq(rec.runs[3].m, 0, "third compressed run mask 0")
	H.eq(#rec.advances, 2, "legacy dialogueAdvances table entries normalized")
	H.eq(rec.advances[1], 2, "advance tick from object field")
	H.eq(rec.advances[2], 4, "advance tick from short field")
	H.eq(rec.score, 12345, "legacy numeric string finalScore parsed")
	H.eq(rec.savedAt, 1790000000, "legacy numeric string timestamp parsed")
	H.eq(rec.reason, "clear", "legacy stage_clear reason alias mapped")
	H.eq(rec.name, "Legacy Run", "legacy slotName alias normalized")
	H.eq(rec.unknownLegacyJunk, nil, "legacy unknown field dropped")
	H.assertSerializable(rec, "migrated legacy record plain")

	-- Version-0 record with combined shotType and positional run arrays.
	local v0 = Replay.Validate({
		version = 0, stage = 1, difficulty = 0, shotType = 3,
		seed = 7, ticks = 4,
		runs = { { 0, 0 }, { 2, 32 } },
	}, stageExists)
	H.check(v0 ~= nil, "v0 shotType + positional runs migrate")
	H.eq(v0.character, 1, "shotType 3 -> Marisa")
	H.eq(v0.shot, 1, "shotType 3 -> shot B")
	H.eq(v0.runs[1].t, 0, "positional run t field")
	H.eq(v0.runs[1].m, 0, "positional run m field")
	H.eq(v0.runs[2].t, 2, "positional run second tick")
	H.eq(v0.runs[2].m, 32, "positional run second mask")
	H.eq(v0.practice, false, "missing practice defaults false")
	H.eq(v0.name, "", "missing legacy name becomes empty")

	-- Legacy run object aliases (tick/frame + mask/input) and shotType name.
	local aliasRuns = Replay.Validate({
		stage = 2, difficulty = "normal", shotType = "MarisaA",
		seed = "4660", practice = "yes", ticks = "5",
		runs = { { tick = 0, mask = 0 }, { frame = 1, input = 16 }, { t = 3, m = 0 } },
		advanceTicks = { 1, 4 },
		timestamp = 10, reason = "game_over",
	}, stageExists)
	H.check(aliasRuns ~= nil, "legacy run field aliases migrate")
	H.eq(aliasRuns.character, 1, "shotType MarisaA character")
	H.eq(aliasRuns.shot, 0, "shotType MarisaA shot")
	H.eq(aliasRuns.difficulty, 1, "difficulty normal name")
	H.eq(aliasRuns.seed, 4660, "numeric string seed")
	H.eq(aliasRuns.practice, true, "string practice yes -> true")
	H.eq(aliasRuns.ticks, 5, "numeric string ticks")
	H.eq(#aliasRuns.runs, 3, "alias runs kept")
	H.eq(aliasRuns.runs[2].t, 1, "tick alias parsed")
	H.eq(aliasRuns.runs[2].m, 16, "mask alias parsed")
	H.eq(aliasRuns.reason, "gameover", "game_over reason alias mapped")
	H.eq(#aliasRuns.advances, 2, "advanceTicks alias used")

	-- Legacy runs with no explicit ticks infer length through last run tick + 1;
	-- singular `input` mask array and `dialogueTicks` aliases also migrate.
	local inferred = Replay.Validate({
		stage = 1, difficulty = 1, shotType = 0, seed = 5,
		runs = { { t = 0, m = 0 }, { t = 4, m = 32 } },
	}, stageExists)
	H.check(inferred ~= nil, "legacy run table without ticks migrates")
	H.eq(inferred.ticks, 5, "legacy ticks inferred from last run tick + 1")
	local inputAlias = Replay.Validate({
		stage = 1, difficulty = 1, shotType = 0, seed = 5, ticks = 3,
		input = { 0, 32, 0 }, dialogueTicks = { 1 },
	}, stageExists)
	H.check(inputAlias ~= nil, "singular input array and dialogueTicks aliases migrate")
	H.eq(#inputAlias.runs, 3, "singular input array compressed to runs")
	H.eq(inputAlias.advances[1], 1, "dialogueTicks alias parsed")

	-- Legacy restore snapshot aliases (resume + livesRemaining etc.).
	local restored = Replay.Validate({
		stage = 2, difficulty = 1, shotType = 0, seed = 12, ticks = 4,
		inputs = { 0, 0, 0, 0 },
		resume = { finalScore = "222222", livesRemaining = "2",
			bombsRemaining = 1, playerPower = "96" },
	}, stageExists)
	H.check(restored ~= nil, "legacy resume restore snapshot migrates")
	H.eq(restored.restore.score, 222222, "legacy restore score parsed")
	H.eq(restored.restore.lives, 2, "legacy restore lives aliased/parsed")
	H.eq(restored.restore.bombs, 1, "legacy restore bombs aliased")
	H.eq(restored.restore.power, 96, "legacy restore power aliased/parsed")

	-- Alternates: frames table as per-tick inputs, msgAdvances, dialogs, and
	-- the singular legacy version alias `v`.
	local framesRec = Replay.Validate({
		stage = 1, difficulty = 1, shotType = "ReimuA",
		seed = 99, frames = { 0, 2, 2, 2 }, msgAdvances = { 3 },
		v = 0,
	}, stageExists)
	H.check(framesRec ~= nil, "legacy frames mask table + version alias v migrate")
	H.eq(framesRec.ticks, 4, "ticks derived from legacy frames table")
	H.eq(#framesRec.runs, 2, "legacy frames table compressed")
	H.eq(framesRec.runs[2].t, 1, "second frame run at tick 1")
	H.eq(framesRec.runs[2].m, 2, "second frame run mask 2")
	H.eq(framesRec.advances[1], 3, "msgAdvances alias")

	-- A current-numbered record using legacy shapes still migrates, while
	-- canonical current records take the unchanged strict path.
	local v1Legacy = Replay.Validate({
		version = 1, stageId = 1, difficulty = 1, shotType = 0, seed = 3,
		ticks = 2, inputs = { 0, 0 },
	}, stageExists)
	H.check(v1Legacy ~= nil, "legacy field shapes with version 1 migrate")
	H.eq(v1Legacy.version, 1, "v1 legacy stays current version")
	H.eq(v1Legacy.stage, 1, "v1 legacy stage alias")
	H.eq(#v1Legacy.runs, 1, "v1 legacy inputs compressed")
end

-- ---------------------------------------------------------- legacy rejection matrix
do
	local function bad(label, raw)
		H.eq(Replay.Validate(raw, stageExists), nil, "reject legacy " .. label)
	end
	bad("non-table", "legacy")
	bad("bad stage", { stageId = 99, difficulty = 0, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("bad difficulty name", { stage = 1, diff = "Nightmare", shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("stage 7 non-Extra", { stage = 7, diff = "Normal", shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("bad shotType", { stage = 1, difficulty = 1, shotType = 7, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("missing seed", { stage = 1, difficulty = 1, shotType = 0, ticks = 2, inputs = { 0, 0 } })
	bad("missing runs", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2 })
	bad("inputs wrong type", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = "0,0" })
	bad("empty inputs", { stage = 1, difficulty = 1, shotType = 0, seed = 1, inputs = {} })
	bad("invalid input mask", { stage = 1, difficulty = 1, shotType = 0, seed = 1, inputs = { 0, 128 } })
	bad("run tick past ticks", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, runs = { { 2, 0 } } })
	bad("advances wrong type", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 }, dialogueAdvances = 5 })
	bad("advance tick past ticks", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 }, dialogueAdvances = { 3 } })
	bad("bad restore lives", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 }, resume = { score = 0, livesRemaining = 0, bombs = 0, power = 0 } })
	bad("bad restore power", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 }, resume = { score = 0, lives = 2, bombs = 0, power = 200 } })
	bad("future version", { version = 99, v = 0, stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("negative version", { version = -1, stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("fractional version", { version = 0.5, stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } })
	bad("string score", { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 }, finalScore = "lots" })
	do
		local fn = { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } }
		fn.evil = function() end
		bad("function field", fn)
		local mt = setmetatable({
			stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 },
		}, { __index = {} })
		bad("metatable", mt)
		local cyc = { stage = 1, difficulty = 1, shotType = 0, seed = 1, ticks = 2, inputs = { 0, 0 } }
		cyc.self = cyc
		bad("cycle", cyc)
	end
end

-- ---------------------------------------------------------- current records unchanged
do
	local current = {
		version = 1, stage = 2, difficulty = 1, character = 1, shot = 0,
		seed = 4660, practice = false, name = "Current",
		ticks = 10, runs = { { t = 0, m = 0 }, { t = 5, m = 32 } },
		advances = { 7 }, score = 5000, reason = "clear", savedAt = 100,
		restore = { score = 100, lives = 3, bombs = 2, power = 64 },
	}
	local out1 = Replay.Validate(current, stageExists)
	local out2 = Replay.Validate(out1, stageExists)
	H.check(out1 ~= nil and out2 ~= nil, "current record validates twice")
	H.eq(out1.version, 1, "current version preserved")
	H.eq(out1.name, "Current", "current name preserved")
	H.eq(out1.stage, 2, "current stage preserved")
	H.eq(out1.character, 1, "current character preserved")
	H.eq(out1.shot, 0, "current shot preserved")
	H.eq(#out1.runs, 2, "current runs preserved")
	H.eq(#out2.runs, 2, "revalidated runs preserved")
	H.eq(out2.restore.power, 64, "current restore preserved")
	H.assertSerializable(out1, "current record plain")
	-- Corrupt current fields are still rejected (no legacy defaulting).
	local missingChar = T.CopyPlain(current)
	missingChar.character = nil
	H.eq(Replay.Validate(missingChar, stageExists) ~= nil, false, "current missing character rejected")
	local badScore = T.CopyPlain(current)
	badScore.score = "5000"
	H.eq(Replay.Validate(badScore, stageExists) ~= nil, false, "current numeric-string score rejected")
end

-- ---------------------------------------------------------- legacy DB containers
do
	local function legacyRecord(seed, overrides)
		local r = {
			stageId = 1, diff = "Normal", shotType = 0, rngSeed = seed,
			ticks = 3, inputs = { 0, 32, 32 }, finalScore = seed * 100,
			result = "clear", timestamp = 1000 + seed, slotName = "Legacy " .. seed,
		}
		if overrides then for k, v in pairs(overrides) do r[k] = v end end
		return r
	end
	-- Bare array container (oldest first).
	local scratch = { play = { replays = { legacyRecord(1), legacyRecord(2) } } }
	local state = Replay.Ensure(scratch)
	H.eq(state.version, 1, "bare array container normalized version 1")
	H.eq(#state.records, 2, "bare array records kept")
	H.eq(state.records[1].seed, 1, "bare array order oldest first")
	H.eq(state.records[2].seed, 2, "bare array order newest last")
	H.eq(state.records[1].version, 1, "container record upgraded to v1")
	H.eq(state.records[1].name, "Legacy 1", "container record legacy name kept")
	H.eq(Replay.Get(scratch, 1).seed, 2, "Get index 1 newest after migration")
	H.assertSerializable(scratch, "bare array container migrated plain")

	-- Legacy wrapper { replays = { ... } }.
	local wrapper = { play = { replays = { version = 0, replays = { legacyRecord(3) } } } }
	local ws = Replay.Ensure(wrapper)
	H.eq(#ws.records, 1, "legacy replays wrapper list unwrapped")
	H.eq(ws.records[1].seed, 3, "wrapped legacy record migrated")

	-- Single legacy record stored directly under play.replays.
	local single = { play = { replays = legacyRecord(4) } }
	local ss = Replay.Ensure(single)
	H.eq(#ss.records, 1, "single legacy record wrapped")
	H.eq(ss.records[1].seed, 4, "single legacy record migrated")

	-- Legacy container flagged newest-first gets canonical oldest→newest order.
	local newestFirst = { play = { replays = {
		version = 1, newestFirst = true,
		records = { legacyRecord(6), legacyRecord(5) },
	} } }
	local nfs = Replay.Ensure(newestFirst)
	H.eq(#nfs.records, 2, "newestFirst container keeps both")
	H.eq(nfs.records[1].seed, 5, "newestFirst reorders oldest first")
	H.eq(nfs.records[2].seed, 6, "newestFirst reorders newest last")
	H.eq(Replay.Get(newestFirst, 1).seed, 6, "Get(1) is newest after reorder")

	-- Legacy singular play.replay key fallback.
	local singular = { play = { replay = legacyRecord(7) } }
	local sg = Replay.Ensure(singular)
	H.eq(#sg.records, 1, "singular play.replay fallback migrated")
	H.eq(sg.records[1].seed, 7, "singular fallback record normalized")

	-- Corrupt records drop while valid legacy records survive; future
	-- container version still resets; legacy version aliases accepted.
	local mixed = { play = { replays = {
		version = 0,
		records = {
			legacyRecord(8),
			"junk",
			{ stageId = 99, diff = "Normal", shotType = 0, rngSeed = 1, ticks = 2, inputs = { 0, 0 } },
			legacyRecord(9, { finalScore = "bad" }),
			legacyRecord(10),
		},
	} } }
	local ms = Replay.Ensure(mixed)
	H.eq(#ms.records, 2, "only valid legacy container records kept")
	H.eq(ms.records[1].seed, 8, "first valid legacy record kept")
	H.eq(ms.records[2].seed, 10, "last valid legacy record kept")
	local future = { play = { replays = { version = 99, records = { legacyRecord(11) } } } }
	H.eq(#Replay.Ensure(future).records, 0, "future container version resets")
	local vAlias = { play = { replays = { v = 1, records = { legacyRecord(12) } } } }
	H.eq(#Replay.Ensure(vAlias).records, 1, "container version alias v accepted")

	-- Replay.Add accepts legacy records and stores normalized current records.
	local addDb = { play = { replays = { version = 1, records = {} } } }
	local added = Replay.Add(addDb, legacyRecord(13), stageExists)
	H.check(added ~= nil, "Add accepts legacy record")
	H.eq(added.version, 1, "Add stores current version")
	H.eq(added.character, 0, "Add migrated legacy shotType")
	H.eq(added.name, "Legacy 13", "Add migrated legacy slot name")
	H.assertSerializable(addDb, "Add legacy DB plain")
end

-- ---------------------------------------------------------- Play playback of migrated record
if hasPack then
	local db = rawget(_G, "FlightpathTouhouDB")
	H.check(Play.Open(), "open play window for legacy replay playback")
	env.command("/fpttouhou replay clear")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "live run started for legacy replay")
	local sim, combat = Play._GetSim(), Play._GetCombat()
	local function snap(s, c)
		return {
			tick = s.tick, timelineTime = s.timelineTime,
			x = s.player.x, y = s.player.y, state = s.player.state,
			lives = s.player.lives, bombs = s.player.bombs, power = s.power,
			score = s.score, rng = s.rngSeed, graze = s.graze or 0,
			shots = c.shotsFired or 0,
		}
	end
	local before = snap(sim, combat)
	local snaps = {}
	local frame = Play._GetFrame()
	env.keyDown(frame, "RIGHT")
	env.keyDown(frame, "Z")
	for i = 1, 12 do
		env.step(1 / 60)
		snaps[i] = snap(Play._GetSim(), Play._GetCombat())
	end
	env.keyUp(frame, "Z")
	env.keyUp(frame, "RIGHT")
	Play._GetButtons().closeFooter:Click()
	db = rawget(_G, "FlightpathTouhouDB")
	local liveRec = Replay.Get(db, 1)
	H.check(liveRec ~= nil, "live run committed current record")

	-- Convert the current record into a legacy v0-shaped record: legacy field
	-- names, per-tick input array instead of compressed runs, legacy reason,
	-- legacy restore absent, and no version field.
	local legacy = {
		stageId = liveRec.stage,
		diff = ({ [0] = "Easy", [1] = "Normal", [2] = "Hard", [3] = "Lunatic", [4] = "Extra" })[liveRec.difficulty],
		shotType = liveRec.character * 2 + liveRec.shot,
		rngSeed = liveRec.seed,
		practice = liveRec.practice and 1 or 0,
		ticks = liveRec.ticks,
		inputs = {},
		dialogueAdvances = {},
		finalScore = liveRec.score,
		result = "close",
		timestamp = liveRec.savedAt,
		slotName = "Migrated Playback",
	}
	local mask = 0
	for t = 0, liveRec.ticks - 1 do
		for _, run in ipairs(liveRec.runs) do
			if run.t == t then mask = run.m end
		end
		legacy.inputs[t + 1] = mask
	end
	for i, adv in ipairs(liveRec.advances) do legacy.dialogueAdvances[i] = { tick = adv } end
	local migrated, err = Replay.Migrate(legacy, stageExists)
	H.check(migrated ~= nil, "derived legacy record migrates: " .. tostring(err))
	H.eq(migrated.stage, liveRec.stage, "migrated playback stage")
	H.eq(migrated.difficulty, liveRec.difficulty, "migrated playback difficulty")
	H.eq(migrated.character, liveRec.character, "migrated playback character")
	H.eq(migrated.shot, liveRec.shot, "migrated playback shot")
	H.eq(migrated.seed, liveRec.seed, "migrated playback seed")
	H.eq(migrated.ticks, liveRec.ticks, "migrated playback ticks")
	H.eq(migrated.reason, "closed", "migrated reason alias close -> closed")
	H.eq(migrated.name, "Migrated Playback", "migrated slot name")
	local function masks(rec)
		local out, m = {}, 0
		local idx = 1
		for t = 0, rec.ticks - 1 do
			while idx <= #rec.runs and rec.runs[idx].t <= t do
				m = rec.runs[idx].m
				idx = idx + 1
			end
			out[t] = m
		end
		return out
	end
	local a, b = masks(liveRec), masks(migrated)
	local sameMasks = true
	for t = 0, liveRec.ticks - 1 do
		if a[t] ~= b[t] then sameMasks = false end
	end
	H.check(sameMasks, "per-tick legacy inputs reconstruct identical input masks")

	-- Put the legacy record through the legacy bare-array DB shape, Ensure it
	-- (as boot does), and play the normalized record through the play window.
	db.play.replays = { legacy }
	Replay.Ensure(db)
	H.eq(#Replay.List(db), 1, "legacy record persisted via Ensure")
	H.check(Play.StartReplay(Replay.Get(db, 1)), "start replay from migrated legacy record")
	H.eq(Play._GetPhase(), "playing", "migrated replay playing")
	H.eq(Play._GetSim().stageId, liveRec.stage, "migrated replay sim stage")
	H.eq(Play._GetSim().difficulty, liveRec.difficulty, "migrated replay sim difficulty")
	H.eq(Play._GetSim().rngSeed, before.rng, "migrated replay RNG seed")
	local psim, pcombat = Play._GetSim(), Play._GetCombat()
	local s0 = snap(psim, pcombat)
	H.eq(s0.tick, before.tick, "migrated replay tick 0")
	H.eq(s0.lives, before.lives, "migrated replay tick 0 lives")
	for i = 1, 11 do
		env.step(1 / 60)
		H.eq(Play._GetPhase(), "playing", "migrated replay still playing tick " .. i)
		local s = snap(Play._GetSim(), Play._GetCombat())
		local e = snaps[i]
		H.eq(s.tick, e.tick, "migrated replay tick " .. i)
		H.near(s.x, e.x, 1e-9, "migrated replay player x tick " .. i)
		H.near(s.y, e.y, 1e-9, "migrated replay player y tick " .. i)
		H.eq(s.score, e.score, "migrated replay score tick " .. i)
		H.eq(s.rng, e.rng, "migrated replay RNG tick " .. i)
		H.eq(s.shots, e.shots, "migrated replay shots tick " .. i)
	end
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "menu", "migrated replay finishes at recorded end")
	H.eq(Play._GetReplayResult().reason, "End of replay", "migrated replay end result")
	H.assertSerializable(db, "DB after migrated legacy playback plain")

	-- Also verify a synthetic legacy record with dialogueAdvances and legacy
	-- restore aliases plays: selection/state restored and advance consumed.
	local legacyAdv = {
		version = 0, stage = 2, diff = 1, shotType = 1, seed = 1234,
		ticks = 8, inputs = { 0, 0, 0, 0, 0, 0, 0, 0 },
		dialogueAdvances = { { tick = 3 } },
		resume = { finalScore = 11111, livesRemaining = 3, bombsRemaining = 2, playerPower = 64 },
	}
	local migAdv = Replay.Migrate(legacyAdv, stageExists)
	H.check(migAdv ~= nil, "legacy dialogue/restore record migrates")
	H.check(Play.StartReplay(migAdv), "migrated dialogue/restore record starts")
	local asim = Play._GetSim()
	H.eq(asim.stageId, 2, "migrated restored stage 2")
	H.eq(asim.score, 11111, "migrated restore score applied")
	H.eq(asim.player.lives, 3, "migrated restore lives applied")
	H.eq(asim.player.bombs, 2, "migrated restore bombs applied")
	for _ = 1, 3 do env.step(1 / 60) end
	H.eq(asim.tick, 3, "migrated dialogue replay reached tick 3")
	asim.msgActive = true
	asim.msgScript = 0
	asim.msgAdvances = 0
	env.step(1 / 60)
	H.eq(asim.msgActive, false, "migrated dialogue advance consumed")
	H.eq(asim.tick, 4, "migrated replay stepped past dialogue")
	Play.StopReplay()
	H.eq(Play._GetPhase(), "menu", "migrated dialogue replay stopped")
end

env.M.messages = {}
H.finish("replay_compat")
