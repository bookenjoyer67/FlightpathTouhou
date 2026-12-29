-- 1.5.2 SavedVariables data-loss warning system: dirty tracking at every
-- persisted write path, clean boot, throttled chat reminders (10 min global /
-- once per event type per session / no per-checkpoint spam), footer marker
-- only while dirty+shown, before-overwrite cap warnings (replay 5/5, slots
-- 8/8, high-score #10 -> #11, leaderboard records/players/replay cache),
-- serialized-size estimate growth/clamping/threshold tiers, saveWarn on/off,
-- commands, Settings panel row, persistence/sanitization and zero steady-state
-- allocation/render counter churn.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: savewarn (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings, SW = env.M, env.T, env.T.Play, env.T.Settings, env.T.SaveWarn
H.eq(T.VERSION, "1.6.0", "addon version")
H.check(SW ~= nil, "SaveWarn module loaded")
local db = rawget(_G, "FlightpathTouhouDB")
local Save, Scores, Replay, LB = T.Save, T.Scores, T.Replay, T.Leaderboard

local function stageExists(id) return id >= 1 and id <= 7 end

local function reminderCount()
	local n = 0
	for i = 1, #M.messages do
		if tostring(M.messages[i]):find("Progress is saved in memory only", 1, true) then n = n + 1 end
	end
	return n
end
local function capWarnMessages()
	local out = {}
	for i = 1, #M.messages do
		local m = tostring(M.messages[i])
		if m:find("Save warning:", 1, true) then out[#out + 1] = m end
	end
	return out
end
local function resetDirty()
	SW.Reset()
	if Play.RefreshSaveWarnMarker then Play.RefreshSaveWarnMarker() end
	M.messages = {}
end
local function expectDirty(label, fn, reason)
	resetDirty()
	H.eq(SW.IsDirty(), false, label .. ": clean before write")
	fn()
	H.eq(SW.IsDirty(), true, label .. ": marks dirty")
	if reason then H.eq(SW.lastReason, reason, label .. ": dirty reason " .. tostring(reason)) end
end
local function makeReplay(seed, name, score)
	return {
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = seed, name = name or "", ticks = 4, runs = { { t = 0, m = 0 } },
		score = score or (seed * 100), reason = "clear", savedAt = 1000 + seed,
	}
end

-- ---------------------------------------------------------- boot defaults/status
H.assertSerializable(db, "DB plain after boot")
H.eq(SW.IsDirty(), false, "clean at boot")
H.eq(SW.dirtyCount, 0, "dirty counter zero at boot")
H.eq(db.play.saveWarn, true, "saveWarn persisted plain default true")
H.eq(db.play.saveWarnLimitKB, 256, "saveWarnLimitKB persisted plain default 256")
H.eq(Settings.GetSaveWarn(), true, "saveWarn getter default true")
H.eq(Settings.GetSaveWarnLimitKB(), 256, "limit default 256 KB")
H.eq(SW.DEFAULT_LIMIT_KB, 256, "default limit constant")
H.eq(SW.MIN_LIMIT_KB, 32, "min limit constant")
H.eq(SW.MAX_LIMIT_KB, 4096, "max limit constant")
H.eq(SW.REMINDER_COOLDOWN, 600, "reminder cooldown 10 min")
local summary = table.concat(Settings.SummaryLines(), "\n")
H.contains(summary, "saveWarn: on", "settings summary has saveWarn")
H.contains(summary, "saveWarnLimitKB: 256", "settings summary has saveWarn limit")
local st0 = SW.Status()
H.eq(st0.dirty, false, "status dirty no at boot")
H.eq(st0.warningsEnabled, true, "status warnings on")
local statusText0 = table.concat(SW.StatusLines(), "\n")
H.contains(statusText0, "dirty: no", "status lines dirty no")
H.contains(statusText0, "estimated persisted size:", "status lines estimate")
H.contains(statusText0, " KB", "status lines KB")
H.contains(statusText0, "last flush: unknown", "status lines last flush unknown")
H.contains(statusText0, "slots 1/8", "status lines slots 1/8")
H.contains(statusText0, "replays 0/5", "status lines replays 0/5")
H.contains(statusText0, "leaderboard 0 records/0 players", "status lines leaderboard counts")
H.contains(statusText0, "high-score entries 0", "status lines high-score count")
H.check(not Play._GetSaveWarnState().markerShown, "footer marker hidden while clean")
H.check(not tostring(Play._GetStatusText()):find("Unsaved - /reload", 1, true),
	"footer status has no marker while clean")

-- ---------------------------------------------------------- dirty marking every persisted write path
-- Play selection/stage/shot/difficulty/mode/ending/extra/settings.
expectDirty("SetCharacter", function() Play.SetCharacter(1) end, "selection")
Play.SetCharacter(0)
expectDirty("SetShotType", function() Play.SetShotType(1) end, "selection")
Play.SetShotType(0)
expectDirty("SetShotName", function() Play.SetShotName("marisab") end, "selection")
Play.SetShotName("reimua")
expectDirty("SetDifficulty", function() Play.SetDifficulty("hard") end, "selection")
Play.SetDifficulty("normal")
expectDirty("SetStage", function() Play.SetStage(2) end, "selection")
Play.SetStage(1)
expectDirty("SetMode", function() Play.SetMode("campaign") end, "settings")
Play.SetMode("arcade")
expectDirty("Settings.SetBool", function() Settings.SetBool("music", false) end, "settings")
Settings.SetBool("music", true)
expectDirty("Settings.SetFlag", function() Settings.SetFlag("showFps", true) end, "settings")
Settings.SetFlag("showFps", false)
expectDirty("Settings.SetPractice", function() Settings.SetPractice(true) end, "settings")
Settings.SetPractice(false)
expectDirty("Settings.SetLocale", function() Settings.SetLocale("en") end, "settings")
expectDirty("Settings.SetSubtitleDelay", function() Settings.SetSubtitleDelay(0.3) end, "settings")
Settings.SetSubtitleDelay(0.4)
expectDirty("Settings.SetMusicRoomIndex", function() Settings.SetMusicRoomIndex(2) end, "settings")
Settings.SetMusicRoomIndex(1)
expectDirty("Settings.SetKey", function() Settings.SetKey("shoot", "SPACE") end, "settings")
Settings.ResetKeys()
expectDirty("Settings.UnlockEnding", function() Settings.UnlockEnding("stage6") end, "ending")
Settings.SetEndingUnlocked("stage6", false)
expectDirty("Settings.SetExtraUnlocked", function() Settings.SetExtraUnlocked(true) end, "settings")
Settings.SetExtraUnlocked(false)

-- Scores: player name, high score, practice best, clear.
expectDirty("Scores.SetPlayerName", function() Scores.SetPlayerName("Tester") end, "score")
expectDirty("Scores.AddHighScore", function()
	Scores.AddHighScore("ReimuA", "Normal", 1500000, 2, "Tester")
end, "score")
expectDirty("Scores.RecordRun pscr", function()
	Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 1, score = 12345, practice = true })
end, "score")
expectDirty("Scores.Clear", function() Scores.Clear() end, "score")

-- Replays: add / rename / remove / clear.
resetDirty()
Replay.Clear(db)
expectDirty("Replay.Add", function()
	H.check(Replay.Add(db, makeReplay(1, "One", 1000)) ~= nil, "replay add")
end, "replay")
expectDirty("Replay.Rename", function()
	H.check(Replay.Rename(db, 1, "Renamed") ~= nil, "replay rename")
end, "replay")
expectDirty("Replay.Remove", function()
	H.check(Replay.Remove(db, 1) ~= nil, "replay remove")
end, "replay")
Replay.Add(db, makeReplay(2, "Two", 2000))
expectDirty("Replay.Clear", function() Replay.Clear(db) end, "replay")

-- Save: checkpoint write, slot create/select/rename/clear/delete, Clear.
Play.Close(false)
H.check(Play.Open(), "open play window")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "run started for save path tests")
local function resetDirtyKeepRun()
	resetDirty()
end
H.check(Play._GetSave() ~= nil, "run checkpoint save exists")
resetDirtyKeepRun()
M.messages = {}
Play.CaptureProgress("checkpoint")
H.eq(SW.IsDirty(), true, "Save.Write checkpoint marks dirty")
H.eq(SW.lastReason, "checkpoint", "checkpoint dirty reason")
Play.Pause("paused")
Play.Close(false)

resetDirty()
Save.EnsureSlots(db, stageExists)
local slotDb = db
Save.ClearSlot(slotDb, 1, stageExists)
Save.RenameSlot(slotDb, 1, "Slot 1", stageExists)
-- Use a scratch copy for create/select/rename/delete path tests? Global DB
-- slot mutation is the real persisted path, so exercise it directly.
resetDirty()
local si = Save.CreateSlot(slotDb, "Slot Two", stageExists)
H.check(si ~= nil and si.index == 2, "create second slot")
H.eq(SW.IsDirty(), true, "Save.CreateSlot marks dirty")
H.eq(SW.lastReason, "slot", "create slot dirty reason")
expectDirty("Save.SelectSlot", function()
	local info, changed = Save.SelectSlot(slotDb, 1, stageExists)
	H.check(info ~= nil and changed == true, "select slot 1 switched")
end, "slot")
expectDirty("Save.RenameSlot", function()
	H.check(Save.RenameSlot(slotDb, 1, "Main", stageExists) ~= nil, "rename slot")
end, "slot")
expectDirty("Save.ClearSlot", function()
	H.check(Save.ClearSlot(slotDb, 1, stageExists) == true, "clear slot")
end, "save")
expectDirty("Save.DeleteSlot", function()
	H.check(Save.DeleteSlot(slotDb, 2, stageExists) ~= nil, "delete slot")
end, "slot")
expectDirty("Save.Clear", function() Save.Clear(slotDb) end, "save")
Save.RenameSlot(slotDb, 1, "Slot 1", stageExists)

-- Leaderboard: merge cache write, own replay cache write, limit enforcement.
resetDirty()
local lbState = LB.GetState()
LB.MergeRecords(lbState, "PeerA", "Realm", "Mage", "guild",
	{ { shot = 0, stage = 1, diff = 1, score = 500000 } }, 5000)
-- expectDirty wrapper can't inspect state directly before/after because reset
-- calls reset; use explicit check.
resetDirty()
LB.MergeRecords(LB.GetState(), "PeerB", "Realm", "Mage", "guild",
	{ { shot = 0, stage = 1, diff = 1, score = 500001 } }, 5001)
H.eq(SW.IsDirty(), true, "Leaderboard.MergeRecords marks dirty")
H.eq(SW.lastReason, "leaderboard", "leaderboard dirty reason")
resetDirty()
Scores.Clear()
Scores.SetPlayerName("Tester")
Scores.AddHighScore("ReimuA", "Normal", 2000000, 1, "Tester")
Replay.Clear(db)
Replay.Add(db, makeReplay(9, "Best", 2000000))
local ownState = LB.GetState()
ownState.ownReplays = {}
resetDirty()
LB.SyncOwnReplay(1, "Normal")
H.eq(SW.IsDirty(), true, "Leaderboard.SyncOwnReplay marks dirty")
H.eq(SW.lastReason, "leaderboard", "own replay cache dirty reason")

-- Settings saveWarn changes themselves are persisted mutations.
expectDirty("Settings.SetSaveWarn", function() Settings.SetSaveWarn(false) end, "settings")
Settings.SetSaveWarn(true)
resetDirty()

-- ---------------------------------------------------------- reminders: throttled/once per event
Settings.SetSaveWarn(true)
resetDirty()
SW.Tick(0)
M.messages = {}
Scores.AddHighScore("ReimuA", "Normal", 1600000, 1, "Tester")
H.eq(reminderCount(), 1, "first high score prints one reminder")
H.eq(M.messages[#M.messages] ~= nil and tostring(M.messages[#M.messages]):find(SW.REMINDER_TEXT, 1, true) ~= nil,
	true, "reminder chat text matches")
H.eq(SW.lastReminderType, "highscore", "reminder event type highscore")
M.messages = {}
Scores.AddHighScore("ReimuA", "Normal", 1700000, 1, "Tester")
H.eq(reminderCount(), 0, "second high score same session does not repeat event type")
M.messages = {}
Replay.Clear(db)
Replay.Add(db, makeReplay(10, "New", 9000))
H.eq(reminderCount(), 0, "different event throttled within 10 minutes")
M.Advance(601)
M.messages = {}
Replay.Add(db, makeReplay(11, "New2", 9001))
H.eq(reminderCount(), 1, "replay event reminds after 10 min cooldown")
H.eq(SW.lastReminderType, "replay", "reminder event type replay")
M.Advance(601)
M.messages = {}
Replay.Add(db, makeReplay(12, "New3", 9002))
H.eq(reminderCount(), 0, "replay event only once per session")
M.Advance(601)
M.messages = {}
Save.CreateSlot(db, "Reminder Slot", stageExists)
H.eq(reminderCount(), 1, "slot created event reminds after cooldown")
H.eq(SW.lastReminderType, "slot", "reminder event type slot")
-- Clean up extra slot later.

-- Session-running-a-while reminder and checkpoint after 5+ min unsaved play.
resetDirty()
Settings.SetBool("sfx", false)
M.messages = {}
SW.Tick(301)
H.eq(reminderCount(), 1, "dirty session running 5+ min prints reminder")
H.eq(SW.lastReminderType, "session", "session reminder type")
M.messages = {}
SW.Tick(10)
H.eq(reminderCount(), 0, "session reminder does not spam")
Settings.SetBool("sfx", true)

resetDirty()
Settings.SetBool("sfx", false)
SW.unsavedSeconds = 301
M.messages = {}
local savedSnap = nil
do
	-- Build a valid save snapshot via a short real run.
	Play.Close(false)
	H.check(Play.Open(), "reopen for checkpoint reminder")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "playing for checkpoint reminder")
	savedSnap = T.Save.Capture(Play._GetSim(), {
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, reason = "checkpoint",
	})
	Play.Pause("paused")
	Play.Close(false)
end
H.check(savedSnap ~= nil, "captured checkpoint snapshot")
resetDirty()
Settings.SetBool("sfx", false)
SW.unsavedSeconds = 301
M.messages = {}
Save.Write(db, savedSnap)
H.eq(reminderCount(), 1, "checkpoint after 5+ min unsaved play reminds")
H.eq(SW.lastReminderType, "checkpoint", "checkpoint reminder type")
-- Checkpoints without 5+ min unsaved play never spam.
resetDirty()
M.messages = {}
Save.Write(db, savedSnap)
Save.Write(db, savedSnap)
for _ = 1, 20 do env.step(1 / 60) end
H.eq(reminderCount(), 0, "no reminder spam on early checkpoints/ticks")

-- ---------------------------------------------------------- footer marker only dirty+shown
Play.Close(false)
H.check(Play.Open(), "reopen menu for marker tests")
Settings.SetSaveWarn(true)
resetDirty()
H.eq(Play._GetPhase(), "menu", "menu phase")
H.check(not Play._GetSaveWarnState().markerShown, "marker hidden when clean")
H.check(not tostring(Play._GetStatusText()):find("Unsaved - /reload", 1, true),
	"status has no marker when clean")
Settings.SetBool("autoOpen", false)
H.eq(SW.markerVisible, true, "markerVisible true when dirty+warnings on")
H.check(Play._GetSaveWarnState().markerShown, "marker shown when dirty and play window shown")
H.contains(tostring(Play._GetStatusText()), "Unsaved - /reload", "footer status shows marker")
Play.Render()
local p0 = Play._GetPerfMetrics()
for _ = 1, 8 do
	env.step(1 / 60)
	Play.Render()
end
local p1 = Play._GetPerfMetrics()
H.eq(p1.textUpdates, p0.textUpdates, "dirty marker causes no steady text updates")
H.eq(p1.apiPoint, p0.apiPoint, "dirty marker causes no steady point churn")
H.contains(tostring(Play._GetStatusText()), "Unsaved - /reload", "marker persists")
-- Turning warnings off hides marker while dirty stays tracked.
Settings.SetSaveWarn(false)
H.eq(SW.IsDirty(), true, "dirty remains tracked when warnings off")
H.eq(SW.markerVisible, false, "markerVisible false when warnings off")
H.check(not Play._GetSaveWarnState().markerShown, "marker hidden when warnings off")
H.check(not tostring(Play._GetStatusText()):find("Unsaved - /reload", 1, true),
	"status marker removed when warnings off")
M.messages = {}
Replay.Clear(db)
Replay.Add(db, makeReplay(20, "OffWarn", 100))
H.eq(reminderCount(), 0, "no chat reminder when warnings off")
-- Turning warnings back on shows marker again because state is still dirty.
Settings.SetSaveWarn(true)
H.eq(SW.markerVisible, true, "marker returns when warnings re-enabled while dirty")
H.contains(tostring(Play._GetStatusText()), "Unsaved - /reload", "status marker returns")
-- Closing hides marker; reopening shows it again (still dirty).
Play.Close(false)
H.check(not Play._GetSaveWarnState().markerShown, "marker hidden while play window closed")
H.check(Play.Open(), "reopen play window with dirty state")
H.check(Play._GetSaveWarnState().markerShown, "marker returns after reopen while dirty")
H.contains(tostring(Play._GetStatusText()), "Unsaved - /reload", "status marker after reopen")

-- ---------------------------------------------------------- before-overwrite cap warnings
-- Replay 5/5 full: 6th warns naming the oldest slot/record, write proceeds.
Settings.SetSaveWarn(true)
M.Advance(601)
Replay.Clear(db)
for i = 1, Replay.MAX_RECORDS do
	Replay.Add(db, makeReplay(100 + i, i == 1 and "Oldest Replay" or ("Replay " .. i), 1000 + i))
end
H.eq(#Replay.List(db), 5, "five replays stored")
M.messages = {}
local added6 = Replay.Add(db, makeReplay(106, "Sixth", 2000))
H.check(added6 ~= nil, "sixth replay still added")
local msgs = capWarnMessages()
H.eq(#msgs, 1, "one replay cap warning")
local m1 = tostring(msgs[1])
H.contains(m1, "replay slots are full (5/5)", "replay warning cap count")
H.contains(m1, "Oldest Replay", "replay warning names replaced record")
H.contains(m1, "slot 5", "replay warning names oldest slot index")
H.contains(m1, "/reload", "replay warning suggests reload")
H.eq(#Replay.List(db), 5, "replay cap still 5 after add")
H.eq(Replay.Get(db, 5).name, "Replay 2", "oldest replay evicted as before")

-- Slots 8/8: new slot warns naming slots/active + reload, refusal unchanged.
local slotScratch = { play = {} }
Save.EnsureSlots(slotScratch, stageExists)
Save.RenameSlot(slotScratch, 1, "Alpha", stageExists)
for i = 2, Save.MAX_SLOTS do
	local s = Save.CreateSlot(slotScratch, "Slot " .. i, stageExists)
	H.check(s ~= nil, "scratch slot created " .. i)
end
H.eq(#Save.ListSlots(slotScratch, stageExists), 8, "scratch slots 8")
M.messages = {}
local over, oerr = Save.CreateSlot(slotScratch, "Too Many", stageExists)
H.eq(over, nil, "ninth slot refused as before")
H.check(type(oerr) == "string" and oerr:find("all save slots", 1, true), "existing max-slot error unchanged")
local sm = capWarnMessages()
H.eq(#sm, 1, "one slot cap warning")
H.contains(sm[1], "save slots are full (8/8", "slot warning cap count")
H.contains(sm[1], "Alpha", "slot warning names slot")
H.contains(sm[1], "Slot 8", "slot warning lists slots")
H.contains(sm[1], "/reload", "slot warning suggests reload")

-- High score full top-10: new score pushes #10 to rank 11 (warns, proceeds).
Scores.Clear()
Scores.SetPlayerName("Tester")
M.Advance(601)
for i = 1, 10 do
	local sc = 1910000 + (10 - i) * 10000 -- 2,000,000 down to 1,910,000
	local rank = Scores.AddHighScore("ReimuA", "Normal", sc, 1, "P" .. tostring(i))
	H.check(rank ~= nil, "seed high score " .. i)
end
local persisted = db.play.scores.high["ReimuA"]["Normal"]
H.eq(#persisted, 10, "ten real persisted high scores")
M.messages = {}
local rank11 = Scores.AddHighScore("ReimuA", "Normal", 1950000, 2, "NewGuy")
H.eq(rank11, 6, "new score inserts at rank 6")
local hm = capWarnMessages()
H.eq(#hm, 1, "one high-score cap warning")
H.contains(hm[1], "high score table Normal - ReimuA is full (top 10)", "high score warning table/cap")
H.contains(hm[1], "new score 1,950,000", "high score warning names new score")
H.contains(hm[1], "#10 P10", "high score warning names dropped #10 entry")
H.contains(hm[1], "1,910,000", "high score warning names dropped score")
H.contains(hm[1], "/reload", "high score warning suggests reload")
H.eq(#db.play.scores.high["ReimuA"]["Normal"], 10, "high score table still 10")
M.messages = {}
-- Pushing only a default placeholder out is not a user-data warning.
Scores.Clear()
Scores.AddHighScore("ReimuB", "Hard", 1500000, 1, "Tester")
H.eq(#capWarnMessages(), 0, "default placeholder eviction does not warn")

-- Leaderboard records cap: 501st record drops oldest cached peer.
local lbScratch = { entries = {}, lastSync = { guild = 0, server = 0 }, ownReplays = {} }
for i = 1, LB.MAX_RECORDS do
	LB.MergeRecords(lbScratch, "Peer" .. tostring(i), "Realm", "Mage", "guild",
		{ { shot = 0, stage = 1, diff = 0, score = 1000 + i } }, 100000 + i)
end
M.messages = {}
LB.MergeRecords(lbScratch, "Overflow", "Realm", "Mage", "guild",
	{ { shot = 0, stage = 1, diff = 0, score = 999999 } }, 200000)
local lm = capWarnMessages()
H.eq(#lm, 1, "one leaderboard records cap warning")
H.contains(lm[1], "leaderboard cache is full (501/500 records)", "leaderboard warning cap count")
H.contains(lm[1], "Peer1-Realm", "leaderboard warning names oldest dropped record")
H.contains(lm[1], "/reload", "leaderboard warning suggests reload")
H.check(lbScratch.entries["peer1|realm"] == nil, "oldest peer record evicted as before")
-- Players cap warning (temporarily raise record cap so only players limit hits).
local oldMaxRecords = LB.MAX_RECORDS
LB.MAX_RECORDS = 10000
local playerState = { entries = {}, lastSync = { guild = 0, server = 0 }, ownReplays = {} }
for i = 1, LB.MAX_PLAYERS + 1 do
	playerState.entries["p" .. i .. "|r"] = {
		name = "Player" .. tostring(i), realm = "R", updated = 100 + i,
		guild = { ["1:0"] = { score = 100 + i, shot = 0, stage = 1, diff = 0, updated = 100 + i } },
		server = {},
	}
end
M.messages = {}
LB.EnforceLimits(playerState, 1000)
local pm = capWarnMessages()
LB.MAX_RECORDS = oldMaxRecords
H.eq(#pm, 1, "one leaderboard players cap warning")
H.contains(pm[1], "leaderboard cache is full (501/500 players)", "players warning cap count")
H.contains(pm[1], "Player1-R", "players warning names oldest dropped player")
H.contains(pm[1], "/reload", "players warning suggests reload")
H.check(playerState.entries["p1|r"] == nil, "oldest player evicted as before")
-- Leaderboard cached replay cache cap warning.
local oldMaxCached = LB.MAX_CACHED_REPLAYS
LB.MAX_CACHED_REPLAYS = 2
local replayState = { entries = {}, lastSync = { guild = 0, server = 0 }, ownReplays = {} }
for i = 1, 3 do
	replayState.entries["rp" .. i .. "|r"] = {
		name = "ReplayPeer" .. tostring(i), realm = "R", updated = 100 + i,
		guild = { ["1:1"] = {
			score = 100 + i, shot = 0, stage = 1, diff = 1, updated = 100 + i,
			replay = { checksum = "deadbeef", enc = string.rep("a", 10 * i), at = 100 + i },
		} },
		server = {},
	}
end
M.messages = {}
LB.EnforceReplayLimits(replayState, 1000)
local rm = capWarnMessages()
LB.MAX_CACHED_REPLAYS = oldMaxCached
H.eq(#rm, 1, "one leaderboard replay cache warning")
H.contains(rm[1], "leaderboard replay cache is full (3/2 replays", "replay cache warning cap count")
H.contains(rm[1], "ReplayPeer1-R", "replay cache warning names dropped peer replay")
H.contains(rm[1], "/reload", "replay cache warning suggests reload")
H.check(replayState.entries["rp1|r"].guild["1:1"].replay == nil, "oldest cached replay evicted as before")

-- Warnings off: no reminders, no marker, no cap warnings; status still reports.
Settings.SetSaveWarn(false)
M.messages = {}
SW.Reset()
Play.RefreshSaveWarnMarker()
Settings.SetBool("autoOpen", false) -- marks dirty via settings write; warning path off
Replay.Clear(db)
for i = 1, Replay.MAX_RECORDS do Replay.Add(db, makeReplay(300 + i, "Quiet" .. i, 10 + i)) end
Replay.Add(db, makeReplay(400, "Quiet6", 99))
Scores.Clear()
Scores.SetPlayerName("Tester")
for i = 1, 10 do Scores.AddHighScore("ReimuA", "Normal", 1910000 + (10 - i) * 10000, 1, "P" .. tostring(i)) end
Scores.AddHighScore("ReimuA", "Normal", 1950000, 1, "NewGuy")
H.eq(reminderCount(), 0, "no reminders when warnings off")
H.eq(#capWarnMessages(), 0, "no cap warnings when warnings off")
H.eq(SW.IsDirty(), true, "dirty still tracked when warnings off")
H.eq(SW.markerVisible, false, "marker hidden when warnings off")
H.check(not Play._GetSaveWarnState().markerShown, "footer marker hidden when warnings off")
local stOff = SW.Status()
H.eq(stOff.warningsEnabled, false, "status reports warnings off")
H.eq(stOff.dirty, true, "status reports dirty while warnings off")
H.check(stOff.estimateKB > 0, "status still reports estimate while warnings off")
H.check(stOff.counts.replays == 5, "status still reports counts while warnings off")
Settings.SetSaveWarn(true)

-- ---------------------------------------------------------- size estimate / threshold tiers / clamping
Settings.SetSaveWarn(true)
Settings.SetSaveWarnLimitKB(256)
SW.Reset()
Play.RefreshSaveWarnMarker()
db.play.__savewarn_blob = nil
SW.EstimateNow()
local baseBytes = SW.estimateBytes
H.check(baseBytes > 0, "base estimate positive")
H.eq(SW.estimateCapped, false, "normal estimate not capped")
-- Clamp tests.
H.eq(Settings.SetSaveWarnLimitKB(1), 32, "limit clamps low to 32 KB")
H.eq(Settings.GetSaveWarnLimitKB(), 32, "low clamp persisted")
H.eq(Settings.SetSaveWarnLimitKB(99999), 4096, "limit clamps high to 4096 KB")
H.eq(Settings.GetSaveWarnLimitKB(), 4096, "high clamp persisted")
H.eq(Settings.SetSaveWarnLimitKB("bad"), nil, "bad limit rejected")
local limitKB = math.max(32, math.ceil(baseBytes / 1024) + 4)
Settings.SetSaveWarnLimitKB(limitKB)
SW.Reset()
Play.RefreshSaveWarnMarker()
SW.EstimateNow()
baseBytes = SW.estimateBytes
M.Advance(601)
M.messages = {}
local target1KB = limitKB + 1
db.play.__savewarn_blob = string.rep("x", target1KB * 1024 - baseBytes)
SW.EstimateNow()
local s1 = capWarnMessages()
H.eq(#s1, 1, "size threshold crossing warns once")
H.contains(s1[1], "estimated saved data is", "size warning text")
H.contains(s1[1], "limit " .. tostring(limitKB) .. " KB", "size warning names limit")
H.contains(s1[1], "/reload", "size warning suggests reload")
H.contains(s1[1], "Per-category caps exist", "size warning mentions per-category caps")
H.eq(SW.limitWarnTier, 1, "tier 1 after first crossing")
M.messages = {}
SW.EstimateNow()
H.eq(#capWarnMessages(), 0, "same size threshold does not warn again")
-- +50% threshold warns once more.
local threshold2 = limitKB * 1.5
local target2KB = math.floor(limitKB * 1.6)
db.play.__savewarn_blob = string.rep("y", target2KB * 1024 - baseBytes)
SW.EstimateNow()
local s2 = capWarnMessages()
H.eq(#s2, 1, "50% growth warns again")
H.contains(s2[1], string.format("threshold %.0f KB", threshold2), "second threshold names +50% threshold")
H.contains(s2[1], "+50%", "second threshold names +50%")
H.eq(SW.limitWarnTier, 2, "tier 2 after 50% growth")
-- Next +50% warns once more.
local threshold3 = limitKB * 2.25
local target3KB = math.floor(limitKB * 2.5)
M.messages = {}
db.play.__savewarn_blob = string.rep("z", target3KB * 1024 - baseBytes)
SW.EstimateNow()
local s3 = capWarnMessages()
H.eq(#s3, 1, "next 50% growth warns again")
H.contains(s3[1], string.format("threshold %.0f KB", threshold3), "third threshold names next threshold")
H.eq(SW.limitWarnTier, 3, "tier 3 after next growth")
-- Shrinking resets tiers silently (no chat) so a future crossing warns again.
M.messages = {}
db.play.__savewarn_blob = "small"
SW.EstimateNow()
H.eq(#capWarnMessages(), 0, "shrinking does not warn")
H.eq(SW.limitWarnTier, 0, "tier resets after shrinking below limit")
-- Off suppresses threshold warning but status still sees estimate.
Settings.SetSaveWarn(false)
db.play.__savewarn_blob = string.rep("q", (limitKB + 1) * 1024 - baseBytes)
M.messages = {}
SW.EstimateNow()
H.eq(#capWarnMessages(), 0, "threshold warning suppressed when warnings off")
local stBig = SW.Status()
H.check(stBig.estimateKB >= limitKB + 1, "status report shows big estimate while warnings off")
H.eq(stBig.warningsEnabled, false, "status reports off")
Settings.SetSaveWarn(true)
db.play.__savewarn_blob = nil
Settings.SetSaveWarnLimitKB(256)
SW.Reset()
Play.RefreshSaveWarnMarker()
SW.EstimateNow()
H.eq(SW.limitWarnTier, 0, "tier reset after restoring limit/blob")

-- ---------------------------------------------------------- commands / Settings panel / persistence
M.messages = {}
env.command("/fpttouhou savewarn status")
H.check(H.findMessage(env, "save warnings: on") ~= nil, "status command prints warnings on")
H.check(H.findMessage(env, "dirty:") ~= nil, "status command prints dirty")
H.check(H.findMessage(env, "estimated persisted size:") ~= nil, "status command prints estimate")
H.check(H.findMessage(env, "last flush: unknown") ~= nil, "status command prints last flush")
H.check(H.findMessage(env, "counts: slots") ~= nil, "status command prints counts")
M.messages = {}
env.command("/fpttouhou savewarn off")
H.eq(Settings.GetSaveWarn(), false, "command off persists plain false")
H.eq(db.play.saveWarn, false, "db saveWarn false")
H.check(H.findMessage(env, "save warnings: off") ~= nil, "command prints off")
M.messages = {}
env.command("/fpttouhou savewarn status")
H.check(H.findMessage(env, "save warnings: off") ~= nil, "status still reports off")
H.check(H.findMessage(env, "dirty:") ~= nil, "status reports state when off")
M.messages = {}
env.command("/fpttouhou savewarn toggle")
H.eq(Settings.GetSaveWarn(), true, "command toggle on")
M.messages = {}
env.command("/fpttouhou savewarn limit 64")
H.eq(Settings.GetSaveWarnLimitKB(), 64, "limit command sets 64")
H.check(H.findMessage(env, "save warnings limit: 64 KB") ~= nil, "limit command prints value")
env.command("/fpttouhou savewarn limit 1")
H.eq(Settings.GetSaveWarnLimitKB(), 32, "limit command clamps low")
env.command("/fpttouhou savewarn limit 99999")
H.eq(Settings.GetSaveWarnLimitKB(), 4096, "limit command clamps high")
M.messages = {}
env.command("/fpttouhou savewarn limit nope")
H.check(H.findMessage(env, "usage: /fpttouhou savewarn limit") ~= nil, "bad limit usage")
Settings.SetSaveWarnLimitKB(256)
M.messages = {}
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou savewarn") ~= nil, "help lists savewarn command")

-- Settings panel 14th toggle row and click/persistence.
Play.Close(false)
H.check(Play.Open(), "open play window for settings panel")
H.check(Play.OpenSettings(), "open settings panel")
local sb = Play._GetSettingsButtons()
H.check(sb.saveWarn ~= nil, "settings panel has Save warnings row")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: On", "save warnings label on")
Settings.SetSaveWarn(true)
sb.saveWarn:Click()
H.eq(Settings.GetSaveWarn(), false, "panel toggle turns save warnings off")
H.eq(db.play.saveWarn, false, "panel toggle persists plain false")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: Off", "label off immediately")
H.eq(SW.markerVisible, false, "marker hidden after panel toggle off")
sb.saveWarn:Click()
H.eq(Settings.GetSaveWarn(), true, "panel toggle turns save warnings on")
H.eq(db.play.saveWarn, true, "panel toggle persists plain true")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: On", "label on again")
M.messages = {}
env.command("/fpttouhou savewarn off")
H.eq(Settings.GetSaveWarn(), false, "command off while panel open")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: Off", "panel label follows command")
env.command("/fpttouhou savewarn on")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: On", "panel label follows command on")
Play.CloseSettings()

-- Persistence/sanitization across reloads.
local envOff = H.boot({ dataPack = true, seed = { play = { saveWarn = false, saveWarnLimitKB = 128 } } })
H.eq(envOff.T.Settings.GetSaveWarn(), false, "reload keeps saveWarn off")
H.eq(envOff.T.Settings.GetSaveWarnLimitKB(), 128, "reload keeps limit 128")
H.eq(envOff.T.SaveWarn.IsDirty(), false, "clean after reload with saved settings")
local envDefault = H.boot({ dataPack = true, seed = { play = { saveWarn = "bad", saveWarnLimitKB = "oops" } } })
H.eq(envDefault.T.Settings.GetSaveWarn(), true, "corrupt saveWarn resets default on")
H.eq(envDefault.T.Settings.GetSaveWarnLimitKB(), 256, "corrupt limit resets default 256")
H.eq(envDefault.T.SaveWarn.IsDirty(), false, "clean after corrupt boot")
local envLow = H.boot({ dataPack = true, seed = { play = { saveWarnLimitKB = 5 } } })
H.eq(envLow.T.Settings.GetSaveWarnLimitKB(), 32, "low persisted limit clamps 32 on boot")
local envHigh = H.boot({ dataPack = true, seed = { play = { saveWarnLimitKB = 99999 } } })
H.eq(envHigh.T.Settings.GetSaveWarnLimitKB(), 4096, "high persisted limit clamps 4096 on boot")

-- ---------------------------------------------------------- zero steady-state allocation / no churn
local envFinal = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local SW2 = envFinal.T.SaveWarn
local Play2 = envFinal.T.Play
SW2.Reset()
Play2.RefreshSaveWarnMarker()
SW2.MarkDirty("test", nil)
collectgarbage("collect")
local beforeKB = collectgarbage("count")
for _ = 1, 10000 do SW2.MarkDirty("checkpoint", nil) end
collectgarbage("collect")
local afterKB = collectgarbage("count")
H.check(afterKB - beforeKB < 2, "repeated MarkDirty is zero-allocation steady state (delta " .. tostring(afterKB - beforeKB) .. " KB)")
SW2.EstimateNow()
SW2.sizeDirty = false
collectgarbage("collect")
beforeKB = collectgarbage("count")
for _ = 1, 200 do SW2.Tick(0.01) end
collectgarbage("collect")
afterKB = collectgarbage("count")
H.check(afterKB - beforeKB < 2, "dirty Tick before estimate throttle is zero-allocation (delta " .. tostring(afterKB - beforeKB) .. " KB)")

print("ALL OK: savewarn")
