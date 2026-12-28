-- 0.29.0 Phase F2 slice: plain-data high score files (top 10 per shot type x
-- difficulty), per-stage practice best table (pscr), menu/HUD/results display,
-- commands, sanitization and boot persistence.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: scores (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Scores = env.M, env.T, env.T.Play, env.T.Scores
local Settings = T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Scores ~= nil, "scores module loaded")
local db = rawget(_G, "FlightpathTouhouDB")
H.check(type(db.play.scores) == "table", "scores table created on boot")
H.eq(db.play.scores.version, 1, "scores version 1")
H.eq(Scores.GetPlayerName(), "Player", "default player name")
H.assertSerializable(db, "DB after boot")

-- ---------------------------------------------------------- naming helpers
H.eq(Scores.NormalizeShot("reimua"), "ReimuA", "normalize lowercase ReimuA")
H.eq(Scores.NormalizeShot("MarisaB"), "MarisaB", "normalize canonical MarisaB")
H.eq(Scores.NormalizeShot(2), "MarisaA", "normalize numeric shot id 2")
H.eq(Scores.NormalizeShot("bogus"), nil, "reject unknown shot")
H.eq(Scores.NormalizeDifficulty("normal"), "Normal", "normalize difficulty")
H.eq(Scores.NormalizeDifficulty(4), "Extra", "normalize numeric Extra")
H.eq(Scores.NormalizeDifficulty("nightmare"), nil, "reject unknown difficulty")
H.eq(Scores.ShotName(1, 1), "MarisaB", "character/shot pair name")
H.eq(Scores.FormatScore(2345678), "2,345,678", "score formatting")

-- ---------------------------------------------------------- default high score table
local hs = Scores.GetHighScores("ReimuA", "Normal")
H.eq(#hs, 10, "default high score list has 10 slots")
H.eq(hs[1].score, 1000000, "default top score 1,000,000")
H.eq(hs[10].score, 100000, "default bottom score 100,000")
H.eq(hs[1].stage, 1, "default stage 1")
H.eq(hs[1].name, "Nanashi ", "default placeholder name")
H.eq(hs[1].isDefault, true, "default entry marked")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "fresh high score is 1,000,000")
H.eq(Scores.GetHighScore("MarisaB", "Extra"), 1000000, "Extra table has defaults too")
H.eq(#Scores.GetHighScores("MarisaB", "Lunatic"), 10, "per-shot/difficulty table")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "fresh practice best is 0")
H.eq(Scores.GetPscr("ReimuA", 7, "Extra"), 0, "no pscr for Extra")

-- ---------------------------------------------------------- player name
H.eq(Scores.SetPlayerName("Tester"), "Tester", "set player name")
H.eq(Scores.GetPlayerName(), "Tester", "read player name")
H.eq(Scores.SetPlayerName(""), nil, "reject empty player name")
H.eq(Scores.SetPlayerName("   "), nil, "reject blank player name")
H.eq(Scores.SetPlayerName("123456789ABCDEF"), "12345678", "truncate player name to 8 chars")
Scores.SetPlayerName("Tester")

-- ---------------------------------------------------------- insertion rules
local rank, entry = Scores.AddHighScore("ReimuA", "Normal", 50000, 2)
H.eq(rank, nil, "score below default top 10 rejected")
H.eq(entry, nil, "rejected score has no entry")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "rejected score keeps default high")
H.eq(#Scores.GetHighScores("ReimuA", "Normal"), 10, "rejected score keeps 10 slots")

rank, entry = Scores.AddHighScore("ReimuA", "Normal", 1234567, 3)
H.eq(rank, 1, "1,234,567 ranks 1st")
H.eq(entry.score, 1234567, "entry score")
H.eq(entry.stage, 3, "entry stage")
H.eq(entry.name, "Tester", "entry uses player name")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1234567, "high score updated")
hs = Scores.GetHighScores("ReimuA", "Normal")
H.eq(#hs, 10, "still 10 slots")
H.eq(hs[1].score, 1234567, "persisted entry first")
H.eq(hs[1].isDefault, false, "persisted entry not default")
H.eq(hs[10].score, 200000, "lowest default pushed out")
H.eq(#db.play.scores.high["ReimuA"]["Normal"], 1, "one persisted entry stored")

-- Tie: new score goes before equal existing entries (source LinkScore).
rank, entry = Scores.AddHighScore("ReimuA", "Normal", 1000000, 1)
H.eq(rank, 2, "equal-score entry ranks 2nd")
hs = Scores.GetHighScores("ReimuA", "Normal")
H.eq(hs[1].score, 1234567, "top still 1,234,567")
H.eq(hs[2].score, 1000000, "new equal score before default")
H.eq(hs[2].isDefault, false, "new equal score persisted")
H.eq(hs[3].isDefault, true, "default equal score after")
H.eq(#db.play.scores.high["ReimuA"]["Normal"], 2, "two persisted entries stored")

-- Tie with the 10th default slot is accepted and pushes out the old default.
rank, entry = Scores.AddHighScore("ReimuB", "Hard", 100000, 4)
H.eq(rank, 10, "100,000 ties into 10th slot")
local rb = Scores.GetHighScores("ReimuB", "Hard")
H.eq(rb[10].score, 100000, "10th slot score")
H.eq(rb[10].stage, 4, "10th slot is the new entry")
H.eq(rb[10].isDefault, false, "10th slot persisted override")
rank, entry = Scores.AddHighScore("ReimuB", "Hard", 90000, 1)
H.eq(rank, nil, "90,000 rejected once all top slots exceed it")

-- Name override and per-table isolation.
rank, entry = Scores.AddHighScore("MarisaA", "Hard", 2000500, 2, "ABC")
H.eq(rank, 1, "named entry accepted")
H.eq(entry.name, "ABC", "explicit name used")
H.eq(Scores.GetHighScore("MarisaA", "Hard"), 2000500, "MarisaA Hard updated")
H.eq(Scores.GetHighScore("ReimuA", "Hard"), 1000000, "other shot table untouched")
H.eq(Scores.GetHighScore("MarisaA", "Normal"), 1000000, "other difficulty table untouched")

-- Persisted list caps at the top 10 entries.
for i = 1, 12 do
	local r = Scores.AddHighScore("MarisaA", "Hard", 2001000 + i * 1000, 1)
	H.check(r ~= nil, "increasing MarisaA score accepted " .. i)
end
H.eq(Scores.GetHighScore("MarisaA", "Hard"), 2013000, "top score after 12 inserts")
H.eq(#db.play.scores.high["MarisaA"]["Hard"], 10, "persisted list capped at 10")
H.assertSerializable(db, "DB after high-score inserts")

-- ---------------------------------------------------------- practice best / RecordRun
local r = Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 2, score = 500000, practice = true })
H.eq(r.practice, true, "practice run result")
H.eq(r.pscrUpdated, true, "practice best updated")
H.eq(r.pscrScore, 500000, "practice best score")
H.eq(r.highRank, nil, "practice run never inserts high score")
H.eq(r.highEntry, nil, "practice run has no high entry")
H.eq(Scores.GetPscr("ReimuA", 2, "Normal"), 500000, "pscr stage 2 stored")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1234567, "practice run leaves high score table alone")
H.eq(#db.play.scores.high["ReimuA"]["Normal"], 2, "practice run leaves stored high entries alone")
H.eq(Scores.GetRankedStageBest("ReimuA", 2, "Normal"), 0, "practice pscr is not a ranked stage best")
H.eq(Scores.GetStageBest("ReimuA", 2, "Normal"), 500000, "combined stage best includes pscr")

r = Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 2, score = 400000, practice = true })
H.eq(r.pscrUpdated, false, "lower practice score is not a new best")
H.eq(r.pscrScore, 500000, "lower practice score reports existing best")
H.eq(Scores.GetPscr("ReimuA", 2, "Normal"), 500000, "pscr keeps higher score")

r = Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 2, score = 1500000, practice = false })
H.eq(r.practice, false, "campaign run result")
H.eq(r.pscrUpdated, true, "campaign run updates stage best")
H.eq(r.pscrScore, 1500000, "campaign stage best")
H.eq(r.highRank, 1, "campaign score ranks 1st")
H.eq(r.highEntry.score, 1500000, "campaign high entry")
H.eq(r.highEntry.name, "Tester", "campaign high entry name")
H.eq(r.highScore, 1500000, "campaign high score returned")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1500000, "arcade high score persisted")
H.eq(Scores.GetPscr("ReimuA", 2, "Normal"), 1500000, "arcade pscr persisted")
H.eq(Scores.GetRankedStageBest("ReimuA", 2, "Normal"), 1500000, "arcade high score is ranked stage best")

-- Extra difficulty updates the Extra high-score table only (no pscr).
r = Scores.RecordRun({ shot = "MarisaB", difficulty = "Extra", stage = 7, score = 2500000, practice = false })
H.eq(r.highRank, 1, "Extra score ranks 1st in Extra table")
H.eq(r.highScore, 2500000, "Extra high score")
H.eq(r.pscrUpdated, false, "Extra/stage 7 does not touch pscr")
H.eq(Scores.GetHighScore("MarisaB", "Extra"), 2500000, "Extra high table updated")
H.eq(Scores.GetPscr("MarisaB", 7, "Extra"), 0, "no stage 7 pscr")
H.eq(Scores.GetHighScore("MarisaB", "Normal"), 1000000, "Extra does not touch Normal table")
H.eq(Scores.HighScoreForRun("MarisaB", "Extra", 7, false), 2500000, "run high score uses Extra table")
H.eq(Scores.HighScoreForRun("ReimuA", "Normal", 2, true), 1500000, "practice run high score uses pscr")
H.eq(Scores.HighScoreForRun("ReimuA", "Normal", 1, true), 0, "practice run pscr zero when unset")

r = Scores.RecordRun({ shot = "ReimuB", difficulty = "Easy", stage = 6, score = 300000, practice = false })
H.eq(r.pscrUpdated, true, "Stage 6 Easy campaign updates pscr")
H.eq(Scores.GetPscr("ReimuB", 6, "Easy"), 300000, "Stage 6 pscr stored")
H.check(r.highRank ~= nil and r.highRank >= 1 and r.highRank <= 10, "Stage 6 Easy high score ranks")
H.eq(Scores.GetHighScores("ReimuB", "Easy")[r.highRank].score, 300000, "ranked entry matches score")

-- Campaign + practice: pscr updates locally, neither high-score table changes.
local campHighBefore = Scores.GetCampaignHighScore("ReimuA", "Normal")
local arcadeHighBefore = Scores.GetHighScore("ReimuA", "Normal")
local arcadeRankedBefore = Scores.GetRankedStageBest("ReimuA", 3, "Normal")
r = Scores.RecordRun({
	shot = "ReimuA", difficulty = "Normal", stage = 3, score = 987654,
	practice = true, campaign = true,
})
H.eq(r.practice, true, "campaign+practice result practice flag")
H.eq(r.campaign, true, "campaign+practice result campaign flag")
H.eq(r.pscrUpdated, true, "campaign+practice updates pscr")
H.eq(r.pscrScore, 987654, "campaign+practice pscr score")
H.eq(r.highRank, nil, "campaign+practice never ranks campaign high score")
H.eq(r.highEntry, nil, "campaign+practice has no high entry")
H.eq(Scores.GetPscr("ReimuA", 3, "Normal"), 987654, "campaign+practice pscr stored Stage 3")
H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore, "campaign high table unchanged")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore, "arcade high table unchanged")
H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0, "campaign+practice not ranked campaign")
H.eq(Scores.GetRankedStageBest("ReimuA", 3, "Normal"), arcadeRankedBefore,
	"campaign+practice does not change ranked arcade best")

-- ---------------------------------------------------------- sanitization / validation
do
	local corrupt = {
		play = { scores = {
			version = 1,
			playerName = 123,
			high = {
				ReimuA = {
					Normal = {
						{ score = 2000000, stage = 2, name = "Good" },
						{ score = -5, stage = 2, name = "Neg" },
						{ score = "lots" },
						{ score = 100000, stage = 120, name = 42 },
						"junk",
						{ score = 1500000, stage = 1, name = { nested = true } },
					},
					Lunatic = { { score = 1.5 } },
				},
				Unknown = { Normal = { { score = 9999999 } } },
			},
			pscr = {
				ReimuA = {
					["1"] = { Normal = 12345, Hard = -1, Lunatic = "bad" },
					["7"] = { Normal = 999 },
					["2"] = { Normal = 777, Extra = 500 },
				},
				Unknown = { ["1"] = { Normal = 123 } },
			},
			evil = function() end,
		} },
	}
	local state = Scores.Ensure(corrupt)
	H.eq(state.playerName, "Player", "invalid player name sanitized")
	H.eq(type(state.evil), "nil", "unknown fields dropped")
	local list = state.high["ReimuA"]["Normal"]
	H.eq(#list, 3, "only valid high entries kept")
	H.eq(list[1].score, 2000000, "valid high entry sorted first")
	H.eq(list[1].name, "Good", "valid high entry name kept")
	H.eq(list[2].score, 1500000, "valid high entry sorted second")
	H.eq(list[2].name, "Player", "non-string name falls back")
	H.eq(list[3].score, 100000, "valid score with bad stage kept")
	H.eq(list[3].stage, 1, "invalid stage coerced to 1")
	H.eq(list[3].name, "Player", "numeric name falls back")
	H.eq(state.high["ReimuA"]["Lunatic"], nil, "non-integer score table dropped")
	H.eq(state.high["Unknown"], nil, "unknown shot dropped")
	H.eq(state.pscr["ReimuA"]["1"]["Normal"], 12345, "valid pscr kept")
	H.eq(state.pscr["ReimuA"]["1"]["Hard"], nil, "negative pscr dropped")
	H.eq(state.pscr["ReimuA"]["1"]["Lunatic"], nil, "non-numeric pscr dropped")
	H.eq(state.pscr["ReimuA"]["7"], nil, "stage 7 pscr dropped")
	H.eq(state.pscr["ReimuA"]["2"]["Normal"], 777, "valid stage 2 pscr kept")
	H.eq(state.pscr["ReimuA"]["2"]["Extra"], nil, "Extra pscr dropped")
	H.eq(state.pscr["Unknown"], nil, "unknown pscr shot dropped")
	H.assertSerializable(corrupt, "sanitized corrupt scores plain")

	local future = { play = { scores = {
		version = 99, playerName = "Future",
		high = { ReimuA = { Normal = { { score = 5, stage = 1, name = "X" } } } },
		pscr = { ReimuA = { ["1"] = { Normal = 999 } } },
	} } }
	local fs = Scores.Ensure(future)
	H.eq(fs.version, 1, "future scores version resets to supported version")
	H.eq(fs.playerName, "Player", "future scores reset player name")
	H.eq(fs.high["ReimuA"], nil, "future scores reset high scores")
	H.eq(fs.pscr["ReimuA"], nil, "future scores reset pscr")
	H.assertSerializable(future, "future scores reset plain")
end

-- Clear records for the Play integration checks; player name resets to default.
Scores.Clear()
Scores.SetPlayerName("Player")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "clear restores default high scores")
H.eq(Scores.GetPscr("ReimuA", 2, "Normal"), 0, "clear resets practice bests")

-- ---------------------------------------------------------- Play menu / HUD integration
H.check(Play.IsShown() and Play._GetPhase() == "menu", "play menu shown at login")
H.contains(Play._GetOverlayDesc(), "High score (Normal - ReimuA): 1,000,000", "menu shows fresh high score")
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): none", "menu shows no practice best")
H.eq(Play._GetHud().high:GetText(), "High 1,000,000", "menu HUD high score label")

Play.SetShotName("MarisaB")
Play.SetDifficulty("Hard")
H.contains(Play._GetOverlayDesc(), "High score (Hard - MarisaB): 1,000,000", "menu high score follows selectors")
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Hard - MarisaB): none", "practice best follows selectors")
H.eq(Play._GetHud().high:GetText(), "High 1,000,000", "HUD high follows selectors")

env.command("/fpttouhou name Ace")
H.check(H.findMessage(env, "Player name: Ace") ~= nil, "name command sets player name")
H.eq(Scores.GetPlayerName(), "Ace", "player name stored")
H.eq(db.play.scores.playerName, "Ace", "player name persisted")
env.command("/fpttouhou name")
H.check(H.findMessage(env, "Player name: Ace") ~= nil, "name command shows current name")
env.command("/fpttouhou name    ")
H.check(H.findMessage(env, "Player name: Ace") ~= nil, "blank name command only prints")
env.command("/fpttouhou name ThisNameIsTooLong")
H.check(H.findMessage(env, "Player name: ThisName") ~= nil, "name command truncates to 8 chars")
env.command("/fpttouhou name Ace")

env.command("/fpttouhou scores")
H.check(H.findMessage(env, "High scores - Hard - MarisaB") ~= nil, "scores command uses current selection")
H.check(H.findMessage(env, "1. 1,000,000  Stage 1  Nanashi ") ~= nil, "scores command lists default top entry")
H.check(H.findMessage(env, "Practice best Stage 1 (Hard - MarisaB): 0") ~= nil, "scores command lists practice best")
env.command("/fpttouhou scores reimua normal")
H.check(H.findMessage(env, "High scores - Normal - ReimuA") ~= nil, "scores command accepts shot/difficulty")
env.command("/fpttouhou scores bogus")
H.check(H.findMessage(env, "Unknown shot 'bogus'") ~= nil, "scores command rejects unknown shot")
env.command("/fpttouhou scores reimua bogus")
H.check(H.findMessage(env, "Unknown difficulty 'bogus'") ~= nil, "scores command rejects unknown difficulty")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou scores") ~= nil, "help mentions scores")
H.check(H.findMessage(env, "/fpttouhou name") ~= nil, "help mentions name")

-- ---------------------------------------------------------- campaign clear records high score + pscr
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
H.check(Play.SetStage(1), "select Stage 1")
Play.Close()
Play.Open()
H.eq(Play._GetPhase(), "menu", "menu phase before campaign run")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign run playing")
local sim = Play._GetSim()
local combat = Play._GetCombat()
H.eq(sim.highScore, 1000000, "fresh campaign loads source default high score")
H.eq(Play._GetHud().high:GetText(), "High 1,000,000", "HUD high score during play")
combat.godMode = true
sim.score = 2345678
sim.guiScore = 2345678
sim.player.invulnerable = 100000
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "campaign Stage 1 clear")
local res = Play._GetLastScoreResult()
H.check(res ~= nil, "clear recorded a score result")
H.eq(res.practice, false, "campaign result not practice")
H.eq(res.highRank, 1, "campaign clear rank 1")
H.eq(res.highScore, 2345678, "campaign clear high score")
H.eq(res.highEntry.name, "Ace", "campaign clear uses player name")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 2345678, "campaign clear persists high score")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 2345678, "campaign clear persists stage best")
H.contains(Play._GetOverlayDesc(), "High score (Normal - ReimuA): 2,345,678", "clear card shows high score")
H.contains(Play._GetOverlayDesc(), "New high score!  Rank #1 - 2,345,678 (Ace)", "clear card shows new high score")
H.contains(Play._GetOverlayDesc(), "Stage best Stage 1 (Normal - ReimuA): 2,345,678", "clear card shows stage best")
H.eq(Scores.GetHighScore("MarisaB", "Hard"), 1000000, "clear leaves other tables untouched")
H.eq(db.play.save, nil, "campaign clear still clears the run save")
H.assertSerializable(db, "DB after campaign clear")

-- Menu after close shows the updated high score + practice best.
Play.Close()
Play.Open()
H.contains(Play._GetOverlayDesc(), "High score (Normal - ReimuA): 2,345,678", "menu shows updated high score")
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): 2,345,678", "menu shows updated practice best")
H.eq(Play._GetHud().high:GetText(), "High 2,345,678", "menu HUD shows updated high score")
env.command("/fpttouhou scores reimua normal")
H.check(H.findMessage(env, "1. 2,345,678  Stage 1  Ace") ~= nil, "scores command lists achieved entry")
H.check(H.findMessage(env, "Practice best Stage 1 (Normal - ReimuA): 2,345,678") ~= nil, "scores command lists updated practice best")

-- ---------------------------------------------------------- practice clear updates pscr only
Play.Close()
Settings.SetPractice(true)
Play.Open()
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): 2,345,678", "practice menu shows stage best")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run playing")
sim = Play._GetSim()
combat = Play._GetCombat()
H.eq(sim.highScore, 2345678, "practice run loads stage best as high score")
combat.godMode = true
sim.score = 3000000
sim.guiScore = 3000000
sim.player.invulnerable = 100000
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "practice Stage 1 clear")
res = Play._GetLastScoreResult()
H.eq(res.practice, true, "practice result flagged")
H.eq(res.pscrUpdated, true, "practice clear updates stage best")
H.eq(res.pscrScore, 3000000, "practice clear best score")
H.eq(res.highRank, nil, "practice clear never inserts high score")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 2345678, "practice clear keeps campaign high score")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 3000000, "practice clear updates pscr")
H.eq(Scores.GetRankedStageBest("ReimuA", 1, "Normal"), 2345678, "practice clear cannot raise ranked best")
H.eq(Scores.GetStageBest("ReimuA", 1, "Normal"), 3000000, "combined stage best still sees pscr")
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): 3,000,000  (new practice best!)",
	"practice clear card shows new practice best")
H.contains(Play._GetOverlayDesc(), "not unlocked", "practice clear keeps Extra lock note")
H.eq(db.play.save, nil, "practice clear writes no run save")
H.eq(Settings.GetExtraUnlocked(), false, "practice clear does not unlock Extra")

-- ---------------------------------------------------------- campaign game over records per shot/difficulty
Play.Close()
Settings.SetPractice(false)
Play.SetShotName("MarisaB")
Play.SetDifficulty("Hard")
H.check(Play.SetStage(1), "select Stage 1 for MarisaB Hard")
Play.Close()
Play.Open()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "MarisaB Hard run playing")
sim = Play._GetSim()
combat = Play._GetCombat()
H.eq(sim.highScore, 1000000, "MarisaB Hard starts at its own high score")
combat.godMode = true
sim.score = 1750000
sim.guiScore = 1750000
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "MarisaB Hard game over")
res = Play._GetLastScoreResult()
H.eq(res.practice, false, "game over campaign result")
H.eq(res.highRank, 1, "game over high score rank 1")
H.eq(res.highScore, 1750000, "game over high score")
H.eq(Scores.GetHighScore("MarisaB", "Hard"), 1750000, "game over persists MarisaB Hard high score")
H.eq(Scores.GetPscr("MarisaB", 1, "Hard"), 1750000, "game over persists stage best")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 2345678, "game over leaves ReimuA Normal high score")
H.contains(Play._GetOverlayDesc(), "High score (Hard - MarisaB): 1,750,000", "game over card shows high score")
H.contains(Play._GetOverlayDesc(), "New high score!  Rank #1 - 1,750,000 (Ace)", "game over card shows rank")

-- Stage 7 Extra menu shows its own Extra high score table and no practice best.
Play.Close()
Settings.SetExtraUnlocked(true)
H.check(Play.SetStage(7), "select Stage 7 after unlock")
Play.Open()
H.contains(Play._GetOverlayDesc(), "High score (Extra - MarisaB): 1,000,000", "Stage 7 menu shows Extra high score")
H.check(not string.find(Play._GetOverlayDesc(), "Practice best Stage 7", 1, true), "Stage 7 has no practice best line")
H.eq(Play._GetHud().high:GetText(), "High 1,000,000", "Stage 7 HUD high score")

-- Clear via command resets records and refreshes the menu.
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
Play.SetStage(1)
env.command("/fpttouhou scores clear")
H.check(H.findMessage(env, "High scores and practice bests cleared") ~= nil, "scores clear command message")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "scores clear resets high table")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "scores clear resets pscr")
H.contains(Play._GetOverlayDesc(), "High score (Normal - ReimuA): 1,000,000", "scores clear refreshes menu")
H.eq(Play._GetHud().high:GetText(), "High 1,000,000", "scores clear refreshes HUD")

-- ---------------------------------------------------------- boot persistence + sanitization
local env2 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = {
		extraUnlocked = false, practice = false,
		stage = 1, difficulty = 1, character = 0, shot = 0,
		scores = {
			version = 1, playerName = "Ace",
			high = {
				ReimuA = { Normal = {
					{ score = 2345678, stage = 1, name = "Ace" },
					{ score = 1234567, stage = 3, name = "Ace" },
				} },
			},
			pscr = { ReimuA = { ["1"] = { Normal = 3000000 } } },
		},
	} },
})
local T2, Play2, Scores2 = env2.T, env2.T.Play, env2.T.Scores
H.eq(Scores2.GetHighScore("ReimuA", "Normal"), 2345678, "restored high score")
H.eq(#Scores2.GetHighScores("ReimuA", "Normal"), 10, "restored list merges with defaults")
H.eq(Scores2.GetPscr("ReimuA", 1, "Normal"), 3000000, "restored practice best")
H.eq(Scores2.GetPlayerName(), "Ace", "restored player name")
H.contains(Play2._GetOverlayDesc(), "High score (Normal - ReimuA): 2,345,678", "restored menu high score")
H.contains(Play2._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): 3,000,000", "restored menu practice best")
H.eq(Play2._GetHud().high:GetText(), "High 2,345,678", "restored menu HUD high score")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "restored scores DB plain")

-- Corrupt function name in a stored entry is replaced, future version resets.
local env3 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = {
		extraUnlocked = false, practice = false,
		stage = 1, difficulty = 1, character = 0, shot = 0,
		scores = {
			version = 1, playerName = "Ok",
			high = { ReimuA = { Normal = {
				{ score = 2500000, stage = 2, name = function() end },
				{ score = -1, stage = 1, name = "Bad" },
			} } },
			pscr = { ReimuA = { ["1"] = { Normal = 123456 } } },
		},
	} },
})
local Scores3 = env3.T.Scores
H.eq(Scores3.GetHighScore("ReimuA", "Normal"), 2500000, "corrupt-name entry kept with sanitized score")
H.eq(Scores3.GetHighScores("ReimuA", "Normal")[1].name, "Player", "function name dropped and replaced")
H.eq(Scores3.GetPscr("ReimuA", 1, "Normal"), 123456, "valid pscr kept next to bad entry")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "corrupt entry DB plain")

local env4 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = {
		extraUnlocked = false, practice = false,
		stage = 1, difficulty = 1, character = 0, shot = 0,
		scores = {
			version = 99, playerName = "Bad",
			high = { ReimuA = { Normal = { { score = 9999999, stage = 1, name = "X" } } } },
			pscr = { ReimuA = { ["1"] = { Normal = 999 } } },
		},
	} },
})
local Scores4, Play4 = env4.T.Scores, env4.T.Play
H.eq(Scores4.GetHighScore("ReimuA", "Normal"), 1000000, "future scores version resets to defaults")
H.eq(Scores4.GetPscr("ReimuA", 1, "Normal"), 0, "future scores version resets pscr")
H.eq(Scores4.GetPlayerName(), "Player", "future scores version resets player name")
H.contains(Play4._GetOverlayDesc(), "High score (Normal - ReimuA): 1,000,000", "future scores reset menu")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "future scores DB plain")

H.finish("scores")
