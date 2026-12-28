-- 0.90.0 Continue slice: Game Over Continue revives in place with 3 lives
-- (tick/score/power/position/RNG continue), records the continued count in
-- save/replay metadata, replays a continued run identically, and disqualifies
-- continued runs from high scores, pscr, leaderboard records/broadcasts,
-- Extra and ending unlocks; practice continues work but stay unranked.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: continue (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Scores, LB, Settings = env.M, env.T, env.T.Play, env.T.Scores, env.T.Leaderboard, env.T.Settings
local Save, Replay, Checkpoint = T.Save, T.Replay, T.Checkpoint
H.eq(T.VERSION, "0.100.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local function readDb() return rawget(_G, "FlightpathTouhouDB") end
local frame = Play._GetFrame()

-- ---------------------------------------------------------- metadata validation
do
	local base = {
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = false, name = "", ticks = 10,
		runs = { { t = 0, m = 0 } }, advances = {}, score = 5000,
		reason = "clear", savedAt = 100,
	}
	local rec = Replay.Validate(base, function(id) return id >= 1 and id <= 7 end)
	H.check(rec ~= nil, "replay without continues validates")
	H.eq(rec.continues, 0, "legacy replay defaults continues to 0")
	base.continues = 2
	rec = Replay.Validate(base, function(id) return id >= 1 and id <= 7 end)
	H.eq(rec.continues, 2, "replay continues validated")
	base.continues = -1
	H.eq(Replay.Validate(base, function(id) return true end), nil, "negative continues rejected")
	base.continues = 1.5
	H.eq(Replay.Validate(base, function(id) return true end), nil, "fractional continues rejected")
	base.continues = 100
	H.eq(Replay.Validate(base, function(id) return true end), nil, "huge continues rejected")
	base.continues = 2
	local enc, err = Replay.EncodeCompact(rec, function(id) return id >= 1 and id <= 7 end)
	H.check(enc ~= nil, "continued replay encodes: " .. tostring(err))
	local dec = Replay.DecodeCompact(enc, function(id) return id >= 1 and id <= 7 end)
	H.check(dec ~= nil, "continued replay decodes")
	H.eq(dec.continues, 2, "compact roundtrip keeps continues")
	H.contains(Replay.Describe(dec), "(Continued x2)", "Describe marks multi-continue")
	base.continues = 0
	local plain = Replay.Validate(base, function(id) return true end)
	H.check(not Replay.Describe(plain):find("Continued", 1, true), "non-continued describe has no marker")
	base.continues = 1
	local one = Replay.Validate(base, function(id) return true end)
	H.contains(Replay.Describe(one), "(Continued)", "Describe marks one continue")
end

-- ---------------------------------------------------------- non-practice Arcade game over is final
local sim, combat
do
	Settings.SetPractice(false)
	Settings.SetExtraUnlocked(false)
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	M.playerName = "Tester"
	M.realmName = "TestRealm"
	Play.SetShotName("ReimuA")
	Play.SetDifficulty("Normal")
	H.check(Play.SetStage(1), "select Stage 1")
	H.check(Play.Open(), "open menu")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "non-practice arcade run started")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.practice, false, "sim practice false for non-practice run")
	H.eq(sim.continues, 0, "fresh run continues 0")
	for _ = 1, 10 do env.step(1 / 60) end
	sim.score = 2500000
	sim.guiScore = 2500000
	sim.power = 77
	sim.playerPower = 77
	sim.player.x = 123.5
	sim.player.y = 345.25
	sim.player.lives = 1
	local beforeTick = sim.tick
	local beforeRng = sim.rngSeed
	local beforeScore = sim.score
	local beforePower = sim.power
	local beforeX, beforeY = sim.player.x, sim.player.y
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "non-practice arcade game over card shown")
	local buttons = Play._GetButtons()
	H.check(buttons.continueRun ~= nil and not buttons.continueRun:IsShown(),
		"non-practice arcade game over hides Continue button")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 2500000,
		"non-practice arcade game over records high score normally")
	H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 2500000,
		"non-practice arcade game over records stage best normally")
	local overTick = sim.tick
	local overRng = sim.rngSeed
	H.eq(overTick, beforeTick + 1, "game over tick advanced")
	-- Direct simulation/combat continue is refused without practice.
	H.eq(combat:continueRun(), false, "Combat:continueRun refuses non-practice run")
	H.eq(combat:continueRun({ practice = true }), false,
		"Combat:continueRun refuses explicit practice flag on non-practice run")
	H.eq(Play.Continue(), false, "Play.Continue refuses non-practice arcade run")
	H.eq(Play._GetPhase(), "gameover", "non-practice phase stays gameover")
	H.eq(sim.player.gameOver, true, "non-practice player stays game over")
	H.eq(sim.continues, 0, "non-practice continues count stays 0")
	H.eq(sim.tick, overTick, "non-practice refused continue keeps tick")
	H.eq(sim.rngSeed, overRng, "non-practice refused continue keeps RNG")
	H.eq(sim.score, beforeScore, "non-practice refused continue keeps score")
	H.eq(sim.power, beforePower, "non-practice refused continue keeps power")
	H.near(sim.player.x, beforeX, 1e-9, "non-practice refused continue keeps x")
	H.near(sim.player.y, beforeY, 1e-9, "non-practice refused continue keeps y")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 2500000,
		"refused continue keeps provisional high score")
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.reason == "gameover" and rec.continues == 0 and rec.practice == false,
		"non-practice game over keeps committed ranked replay")
	H.eq(db.play.save, nil, "non-practice game over clears run save")
	-- Command path is refused too and leaves the card untouched.
	env.command("/fpttouhou continue")
	H.check(H.findMessage(env, "No practice game over to continue") ~= nil,
		"command continue reports practice-only refusal")
	H.eq(Play._GetPhase(), "gameover", "command continue keeps gameover phase")
	H.eq(sim.player.gameOver, true, "command continue keeps player game over")
	H.eq(sim.continues, 0, "command continue keeps continues 0")
	Play.Close()
end

-- ---------------------------------------------------------- practice Arcade Continue revives in place
Settings.SetPractice(true)
Settings.SetExtraUnlocked(false)
Scores.Clear()
Replay.Clear(readDb())
Scores.SetPlayerName("Tester")
M.playerName = "Tester"
M.realmName = "TestRealm"
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
H.check(Play.SetStage(1), "select Stage 1 for practice continue")
H.check(Play.Open(), "open menu for practice continue")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run started")
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.practice, true, "sim practice true for practice run")
H.eq(sim.continues, 0, "fresh practice run continues 0")
for _ = 1, 10 do env.step(1 / 60) end
sim.score = 2500000
sim.guiScore = 2500000
sim.power = 77
sim.playerPower = 77
sim.player.x = 123.5
sim.player.y = 345.25
sim.player.lives = 1
local beforeTick = sim.tick
local beforeRng = sim.rngSeed
local beforeScore = sim.score
local beforePower = sim.power
local beforeX, beforeY = sim.player.x, sim.player.y
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "practice game over card shown")
local buttons = Play._GetButtons()
H.check(buttons.continueRun ~= nil and buttons.continueRun:IsShown(),
	"practice Continue button visible on game over card")
H.contains(buttons.continueRun.label:GetText(), "Continue", "Continue button label")
H.contains(Play._GetOverlayDesc(), "Try again", "game over card offers retry/continue choice")
H.check(Play.IsPractice(), "practice game over stays practice")
-- Provisional practice pscr exists before choosing Continue; Arcade high untouched.
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 2500000,
	"provisional practice gameover pscr recorded before continue")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000,
	"practice game over never inserts Arcade high score")
local overTick = sim.tick
local overRng = sim.rngSeed
H.eq(overTick, beforeTick + 1, "game over tick advanced")
-- Toggling practice off mid-gameover refuses Continue and leaves all state untouched.
Settings.SetPractice(false)
H.eq(Play.Continue(), false, "Continue refused after practice toggled off mid-gameover")
H.eq(combat:continueRun({ practice = true }), false,
	"direct continue refused after practice toggled off mid-gameover")
H.eq(Play._GetPhase(), "gameover", "toggled-off Continue keeps gameover phase")
H.eq(sim.player.gameOver, true, "toggled-off Continue keeps player game over")
H.eq(sim.continues, 0, "toggled-off Continue keeps continues 0")
H.eq(sim.player.lives, 1, "toggled-off Continue keeps lives")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 2500000,
	"toggled-off Continue leaves provisional pscr untouched")
local recBeforeToggle = Replay.GetLatest(readDb())
H.check(recBeforeToggle ~= nil and recBeforeToggle.reason == "gameover",
	"toggled-off Continue leaves gameover replay untouched")
-- Restore the toggle: Continue works again for the practice run.
Settings.SetPractice(true)
-- Continue: revive in place with 3 lives, roll back provisional scores/replay
M.sentAddonMessages = {}
H.check(Play.Continue(), "practice Play.Continue succeeds")
H.eq(Play._GetPhase(), "playing", "practice continue resumes playing")
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.tick, overTick, "continue does not reset tick")
H.eq(sim.score, beforeScore, "continue does not reset score")
H.eq(sim.power, beforePower, "continue does not reset power")
H.near(sim.player.x, beforeX, 1e-9, "continue does not reset position x")
H.near(sim.player.y, beforeY, 1e-9, "continue does not reset position y")
H.eq(sim.rngSeed, overRng, "continue does not reset RNG")
H.eq(sim.player.gameOver, false, "gameOver cleared")
H.eq(sim.player.lives, 3, "continue revives with 3 lives")
H.eq(sim.continues, 1, "continue count incremented")
H.check(Play.IsContinued(), "Play.IsContinued true")
H.eq(Play.GetContinueCount(), 1, "Play.GetContinueCount 1")
H.eq(Play._GetCombat().startBombs, sim.player.bombs, "bombs refilled to run start bombs")
H.eq(db.play.save, nil, "continued run has no pending run save")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "practice continue never inserts high score")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "provisional pscr rolled back on continue")
H.eq(#Replay.List(readDb()), 0, "provisional gameover replay rolled back on continue")
H.eq(LB.OwnBestForStageDiff(1, 1), 0, "continued run not an own leaderboard best")
H.eq(LB.OnScoreRecorded(Play._GetLastScoreResult() or { continued = true, highEntry = { score = 1 } }), false,
	"continued result cannot broadcast")
H.contains(Play._GetHud().sub:GetText(), "Continued", "HUD marks continued run")
H.contains(Play._GetHud().sub:GetText(), "Practice", "HUD marks practice run")
H.check(not Play._GetOverlayBackdrop().parent:IsShown(), "card hidden after continue")
-- Next tick revives through the normal spawn/invulnerable branch deterministically.
env.step(1 / 60)
H.eq(Play._GetPhase(), "playing", "still playing after continue tick")
H.eq(sim.player.gameOver, false, "alive after continue tick")
H.check(sim.player.state == T.Combat.PLAYER_STATE_INVULNERABLE, "continue uses spawn/invulnerable revive state")
H.check(sim.tick == overTick + 1, "tick continues after revive")
-- Continued practice runs never write a pending run save on pause/close/checkpoint.
Play.Pause("paused")
H.eq(db.play.save, nil, "continued run pause writes no save")
H.contains(Play._GetOverlayDesc(), "Continued", "pause card marks continued")
Play.Resume()
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "continued run closed")
H.eq(db.play.save, nil, "continued run close writes no save")
local contRec = Replay.GetLatest(readDb())
H.check(contRec ~= nil, "continued practice run replay committed")
H.eq(contRec.continues, 1, "replay metadata stores continues count")
H.eq(contRec.practice, true, "continued practice replay keeps practice flag")
H.contains(Replay.Describe(contRec), "(Continued)", "continued replay described")
H.assertSerializable(readDb(), "DB plain after continued practice arcade run")

-- ---------------------------------------------------------- continued practice run disqualification on clear
Play.Open()
Play._GetButtons().resume:Click()
sim, combat = Play._GetSim(), Play._GetCombat()
M.sentAddonMessages = {}
-- Trigger gameover+continue quickly on a fresh practice run with high score
env.step(1 / 60)
sim.score = 3333333
sim.guiScore = 3333333
sim.player.lives = 1
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "second practice run game over")
H.check(Play.Continue(), "second practice run continues")
sim, combat = Play._GetSim(), Play._GetCombat()
local savedPscr = Scores.GetPscr("ReimuA", 1, "Normal")
local savedHigh = Scores.GetHighScore("ReimuA", "Normal")
sim.score = 4444444
sim.guiScore = 4444444
sim.player.invulnerable = 100000
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "continued practice run clear")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count", "clear card marks continued disqualification")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), savedHigh, "continued practice clear adds no high score")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), savedPscr, "continued practice clear does not update pscr")
H.eq(LB.OwnBestForStageDiff(1, 1), 0, "continued clear publishes no leaderboard best")
H.eq(LB.OnScoreRecorded(Play._GetLastScoreResult()), false, "continued clear result not broadcast")
H.eq(db.play.save, nil, "continued clear leaves no save")
env.step(0.2)
local sawBroadcast = false
for _, msg in ipairs(M.sentAddonMessages) do
	if msg.text:find("4444444", 1, true) then sawBroadcast = true end
end
H.check(not sawBroadcast, "no continued score broadcast sent")
local clearRec = Replay.GetLatest(readDb())
H.check(clearRec ~= nil and clearRec.reason == "clear" and clearRec.practice == true,
	"continued clear practice replay committed")
H.eq(clearRec.continues, 1, "continued clear replay stores continues")
Play.Close()

-- ---------------------------------------------------------- stage 6 continued practice clear: no Extra/ending unlock
Settings.SetExtraUnlocked(false)
Settings.SetPractice(true)
Settings.SetEndingUnlocked("stage6", false)
Scores.Clear()
H.check(Play.SetStage(6), "select Stage 6")
Play.Open()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 6 run started")
sim, combat = Play._GetSim(), Play._GetCombat()
env.step(1 / 60)
sim.player.lives = 1
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "Stage 6 game over")
H.check(Play.Continue(), "Stage 6 continue")
sim, combat = Play._GetSim(), Play._GetCombat()
sim.score = 5555555
sim.guiScore = 5555555
sim.player.invulnerable = 100000
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "Stage 6 continued clear")
H.eq(Settings.GetExtraUnlocked(), false, "continued Stage 6 clear does not unlock Extra")
H.eq(Settings.GetEndingUnlocked("stage6"), false, "continued Stage 6 clear does not unlock ending")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count", "Stage 6 clear card marks disqualification")
H.check(not Play._GetButtons().ending:IsShown(), "continued clear shows no View Ending")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "continued Stage 6 clear adds no high score")
Play.Close()

-- ---------------------------------------------------------- save metadata persists continues
do
	Settings.SetExtraUnlocked(false)
	Settings.SetPractice(false)
	Play.SetStage(2)
	Play.Open()
	Play._GetButtons().resume:Click()
	sim, combat = Play._GetSim(), Play._GetCombat()
	env.step(1 / 60)
	sim.continues = 1
	local snap = Save.Capture(sim, {
		stage = 2, difficulty = 1, character = 0, shot = 0, seed = 4660, reason = "checkpoint",
	})
	H.check(snap ~= nil, "save capture with continues valid")
	H.eq(snap.continues, 1, "save header stores continues")
	local validated = Save.Validate(snap, function(id) return id >= 1 and id <= 7 end)
	H.check(validated ~= nil, "save with continues validates")
	H.eq(validated.continues, 1, "validated save keeps continues")
	sim.continues = 0
	local snap0 = Save.Capture(sim, {
		stage = 2, difficulty = 1, character = 0, shot = 0, seed = 4660, reason = "checkpoint",
	})
	H.eq(snap0.continues, 0, "non-continued save stores continues 0")
	local bad = T.CopyPlain(snap)
	bad.continues = -1
	H.eq(Save.Validate(bad, nil), nil, "negative save continues rejected")
	Play.Pause("paused")
	Play._GetButtons().closeFooter:Click()
	db = readDb()
	-- Force the continued save directly and Resume: restored sim keeps the
	-- continues count and disqualifies its clear.
	db.play.save = validated
	Play.Open()
	H.check(Play._GetButtons().continue:IsShown(), "continued save is resumable")
	Play._GetButtons().continue:Click()
	H.eq(Play._GetPhase(), "playing", "resumed continued save playing")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.continues, 1, "restored sim keeps continues count")
	H.check(Play.IsContinued(), "resumed run flagged continued")
	sim.score = 6666666
	sim.guiScore = 6666666
	sim.player.invulnerable = 100000
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
	H.eq(Play._GetPhase(), "clear", "resumed continued run clear")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "resumed continued clear adds no high score")
	Play.Close()
end

-- ---------------------------------------------------------- campaign continue refused (final game over)
do
	Settings.SetPractice(false)
	Settings.SetCampaign(true)
	Settings.SetExtraUnlocked(false)
	Scores.Clear()
	if T.Settings.SetEndingUnlocked then T.Settings.SetEndingUnlocked("stage6", false) end
	Play.SetStage(1)
	Play.Open()
	Play.RefreshMenu()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign run started")
	H.check(Play.IsCampaign(), "campaign flag active")
	sim, combat = Play._GetSim(), Play._GetCombat()
	env.step(1 / 60)
	sim.score = 3456789
	sim.guiScore = 3456789
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "campaign game over")
	local campButtons = Play._GetButtons()
	H.check(not campButtons.continueRun:IsShown(), "campaign game over hides Continue button")
	M.sentAddonMessages = {}
	H.eq(Play.Continue(), false, "Play.Continue refuses in campaign mode")
	H.eq(Play._GetPhase(), "gameover", "campaign phase stays gameover")
	H.eq(sim.player.gameOver, true, "campaign player stays game over")
	H.eq(sim.continues, 0, "campaign continues count stays 0")
	H.eq(db.play.save, nil, "campaign game over leaves no run save")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), 3456789, "campaign game over keeps campaign high score")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "campaign game over does not touch Arcade table")
	local campRec = Replay.GetLatest(readDb())
	H.check(campRec ~= nil and campRec.campaign == true and campRec.reason == "gameover",
		"campaign game over replay stays committed")
	H.eq(campRec.continues, 0, "campaign game over replay has no continues")
	env.step(0.2)
	-- Continued campaign replay/save validation stays rejected.
	local badRec = T.CopyPlain(campRec)
	badRec.continues = 1
	H.eq(Replay.Validate(badRec, function(id) return id >= 1 and id <= 7 end), nil,
		"continued campaign replay rejected")
	H.eq(Play.StartReplay(badRec), false, "continued campaign replay cannot start")
	Play.Close()
	Play.SetMode("arcade")
	Settings.SetCampaign(false)
end

-- ---------------------------------------------------------- campaign + practice continue allowed, unranked
do
	Settings.SetCampaign(true)
	Settings.SetPractice(true)
	Settings.SetExtraUnlocked(false)
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	M.playerName = "Tester"
	M.realmName = "TestRealm"
	if T.Settings.SetEndingUnlocked then
		T.Settings.SetEndingUnlocked("stage6", false)
		T.Settings.SetEndingUnlocked("extra", false)
	end
	LB._ResetRuntimeForTests()
	LB.JoinServerChannel()
	M.sentAddonMessages = {}
	Play.Close()
	Play.SetShotName("ReimuA")
	Play.SetDifficulty("Normal")
	H.check(Play.SetStage(1), "select Stage 1 for campaign+practice continue")
	H.check(Play.Open(), "open menu for campaign+practice continue")
	Play.RefreshMenu()
	H.eq(Play.GetMode(), "campaign", "campaign mode with practice toggle on")
	local campHighBefore = Scores.GetCampaignHighScore("ReimuA", "Normal")
	local arcadeHighBefore = Scores.GetHighScore("ReimuA", "Normal")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign+practice run started")
	H.check(Play.IsCampaign(), "campaign+practice campaign flag")
	H.check(Play.IsPractice(), "campaign+practice practice flag")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(db.play.save, nil, "campaign+practice start writes no save")
	env.step(1 / 60)
	sim.score = 4321000
	sim.guiScore = 4321000
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "campaign+practice game over")
	H.check(Play._GetButtons().continueRun:IsShown(), "campaign+practice game over shows Continue")
	H.contains(Play._GetOverlayDesc(), "(Campaign)", "campaign+practice game over marks Campaign")
	H.contains(Play._GetOverlayDesc(), "(Practice)", "campaign+practice game over marks Practice")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
		"campaign+practice game over never inserts campaign high score")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore,
		"campaign+practice game over never inserts arcade high score")
	H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 4321000, "campaign+practice game over updates pscr")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0, "campaign+practice game over unranked campaign")
	H.eq(Scores.GetRankedStageBest("ReimuA", 1, "Normal"), 0, "campaign+practice game over unranked arcade")
	H.eq(LB.OwnBestForStageDiff(0, 1), 0, "campaign+practice no own campaign board best")
	H.eq(LB.OwnBestForStageDiff(1, 1), 0, "campaign+practice no own arcade board best")
	local gameOverRes = Play._GetLastScoreResult()
	H.check(gameOverRes ~= nil and gameOverRes.practice == true and gameOverRes.campaign == true,
		"campaign+practice game over result flags")
	H.eq(LB.OnScoreRecorded(gameOverRes), false, "campaign+practice result cannot broadcast")
	H.eq(db.play.save, nil, "campaign+practice game over writes no save")
	H.check(Play.Continue(), "campaign+practice Continue allowed")
	H.eq(Play._GetPhase(), "playing", "campaign+practice continues playing")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.continues, 1, "campaign+practice continue counted")
	H.eq(sim.player.lives, 3, "campaign+practice continue revives with 3 lives")
	H.check(Play.IsCampaign() and Play.IsPractice(), "campaign+practice stays campaign+practice")
	H.contains(Play._GetHud().sub:GetText(), "Practice", "continued campaign+practice HUD marks Practice")
	H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "continue rolls back provisional pscr")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
		"continue keeps campaign high score table untouched")
	-- Second game over finalizes the continued campaign+practice run unranked.
	env.step(1 / 60)
	sim.score = 9999999
	sim.guiScore = 9999999
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "continued campaign+practice final game over")
	H.contains(Play._GetOverlayDesc(), "Continued - score does not count",
		"continued campaign+practice card marked continued")
	H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "continued campaign+practice does not update pscr")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
		"continued campaign+practice adds no campaign high score")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore,
		"continued campaign+practice adds no arcade high score")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0,
		"continued campaign+practice not ranked")
	H.eq(Settings.GetExtraUnlocked(), false, "campaign+practice no Extra unlock")
	H.eq(db.play.save, nil, "campaign+practice never writes a save")
	H.eq(#M.sentAddonMessages, 0, "campaign+practice sends no leaderboard messages")
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.practice == true and rec.campaign == true,
		"continued campaign+practice replay keeps both flags")
	H.eq(rec.continues, 1, "continued campaign+practice replay stores continues")
	H.check(Replay.Validate(rec, function(id) return id >= 1 and id <= 7 end) ~= nil,
		"continued campaign+practice replay validates")
	local enc = Replay.EncodeCompact(rec)
	H.check(enc ~= nil, "continued campaign+practice replay encodes compact")
	local dec = Replay.DecodeCompact(enc)
	H.check(dec ~= nil and dec.practice == true and dec.campaign == true and dec.continues == 1,
		"continued campaign+practice compact roundtrip keeps flags and continues")
	H.eq(LB.OnReplayAdded(rec), nil, "campaign+practice replay never syncs to leaderboard")
	Play.Close()
	Play.SetMode("arcade")
	Settings.SetPractice(false)
	Settings.SetCampaign(false)
	H.check(Play.StartReplay(rec), "continued campaign+practice replay starts")
	H.eq(Play._GetPhase(), "playing", "campaign+practice replay playing")
	H.check(Play.IsCampaign(), "playback restores campaign flag")
	H.check(Play.IsPractice(), "playback restores practice flag")
	H.contains(Play._GetHud().sub:GetText(), "Campaign", "replay HUD marks Campaign")
	H.contains(Play._GetHud().sub:GetText(), "Practice", "replay HUD marks Practice")
	H.eq(Play._GetSim().stageId, 1, "campaign+practice replay starts Stage 1")
	Play.Close()
	Settings.SetPractice(false)
	Settings.SetCampaign(false)
end

-- ---------------------------------------------------------- practice continue works, stays unranked
do
	Settings.SetPractice(true)
	Settings.SetExtraUnlocked(false)
	Scores.Clear()
	if T.Settings.SetEndingUnlocked then T.Settings.SetEndingUnlocked("stage6", false) end
	Play.SetStage(1)
	Play.Open()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "practice run started")
	sim, combat = Play._GetSim(), Play._GetCombat()
	env.step(1 / 60)
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "practice game over")
	H.check(Play._GetButtons().continueRun:IsShown(), "practice game over shows Continue")
	H.check(Play.Continue(), "practice Continue works")
	H.eq(Play._GetPhase(), "playing", "practice continues playing")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.player.lives, 3, "practice continue revives with 3 lives")
	H.eq(sim.continues, 1, "practice continue counted")
	H.check(Play.IsPractice(), "still practice run")
	sim.score = 9999999
	sim.guiScore = 9999999
	sim.player.invulnerable = 100000
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
	H.eq(Play._GetPhase(), "clear", "practice continued clear")
	H.contains(Play._GetOverlayDesc(), "Continued - score does not count", "practice continued clear card marked")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "practice continue adds no high score")
	H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "practice continue does not update pscr")
	H.eq(db.play.save, nil, "practice continue writes no save")
	H.eq(Settings.GetExtraUnlocked(), false, "practice continue never unlocks Extra")
	Play.Close()
	Settings.SetPractice(false)
end

-- ---------------------------------------------------------- replay a continued practice run identically
do
	Scores.Clear()
	Settings.SetPractice(true)
	Settings.SetExtraUnlocked(true)
	-- Use a deterministic natural death on Stage 7? No: Stage 1 no-input run
	-- reaches a natural game over; record it, continue once, then replay.
	Play.SetStage(1)
	Play.SetDifficulty("normal")
	Play.SetShotName("ReimuA")
	Play.Open()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "natural-death run started")
	sim, combat = Play._GetSim(), Play._GetCombat()
	local realGameOver = false
	for _ = 1, 12000 do
		env.step(1 / 60)
		if Play._GetPhase() == "gameover" and sim.player.gameOver then realGameOver = true; break end
		if Play._GetPhase() ~= "playing" then break end
	end
	H.check(realGameOver, "natural game over reached for replay test")
	local deathTick = sim.tick
	local deathRng = sim.rngSeed
	local deathScore = sim.score
	H.check(Play.Continue(), "natural death continue")
	H.eq(Play._GetPhase(), "playing", "natural continue playing")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.tick, deathTick, "continue kept tick")
	H.eq(sim.rngSeed, deathRng, "continue kept RNG")
	for _ = 1, 20 do env.step(1 / 60) end
	local finalTick = sim.tick
	local finalRng = sim.rngSeed
	local finalScore = sim.score
	local finalX, finalY = sim.player.x, sim.player.y
	local finalLives = sim.player.lives
	local finalContinues = sim.continues
	H.eq(finalContinues, 1, "one continue used")
	Play._GetButtons().closeFooter:Click()
	db = readDb()
	local rec = Replay.GetLatest(db)
	H.check(rec ~= nil, "continued run replay committed")
	H.eq(rec.continues, 1, "replay metadata continues")
	H.eq(rec.ticks, finalTick, "replay ticks cover whole continued run")
	H.check(deathTick < finalTick, "continued run extends past death tick")
	-- Play back: auto-continues at the recorded game-over tick and reaches the
	-- exact final state.
	Play.Open()
	H.check(Play.StartReplay(rec), "continued replay starts")
	H.eq(Play._GetPhase(), "playing", "replay playing")
	local psim = Play._GetSim()
	local sawContinue = false
	for _ = 1, finalTick do
		env.step(1 / 60)
		if (tonumber(psim.continues) or 0) > 0 then sawContinue = true end
		if Play._GetPhase() ~= "playing" then break end
	end
	H.check(sawContinue, "replay auto-continued at game-over tick")
	H.eq(psim.continues, 1, "replay ends with one continue")
	-- One more step reaches record end and returns to menu.
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "menu", "continued replay finished")
	local rr = Play._GetReplayResult()
	H.check(rr ~= nil, "continued replay result stored")
	H.eq(rr.reason, "End of replay", "continued replay end reason")
	H.eq(rr.ticks, finalTick, "continued replay final ticks")
	H.eq(rr.score, finalScore, "continued replay final score")
	H.eq(rr.rngSeed, finalRng, "continued replay final RNG")
	H.near(rr.playerX, finalX, 1e-9, "continued replay final x")
	H.near(rr.playerY, finalY, 1e-9, "continued replay final y")
	H.eq(rr.lives, finalLives, "continued replay final lives")
	H.eq(rr.continues, 1, "continued replay result continues")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "replayed continued run writes no high score")
	Play.Close()
end

H.assertSerializable(readDb(), "DB plain at end of continue tests")
H.finish("continue")
