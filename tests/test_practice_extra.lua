-- 0.27.0 Phase F2 slice: practice mode (Stages 1-6, no run save writes,
-- labels/commands/flight) and Extra unlock (locked by default, Stage 6
-- Normal/Hard/Lunatic clear, command, selector behavior, Stage 7 still Extra).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: practice_extra (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Flight = env.M, env.T, env.T.Play, env.T.Flight
local Settings = T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")

-- ------------------------------------------------------------ defaults
H.eq(Settings.GetExtraUnlocked(), false, "Extra locked by default")
H.eq(Settings.GetPractice(), false, "practice off by default")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(db.play.extraUnlocked, false, "extraUnlocked persisted false")
H.eq(db.play.practice, false, "practice persisted false")
H.assertSerializable(db, "DB after boot defaults")

local buttons = Play._GetButtons()
H.check(buttons.practice ~= nil, "Practice button exists")
H.eq(buttons.practice.label:GetText(), "Practice: Off", "Practice button default label")
H.check(buttons.practice.enabled, "Practice button enabled on Stage 1 menu")
H.eq(Play._GetStageLabel(), "Stage 1 of 6  -  Mystic Flier", "locked selector lists Stages 1-6")
H.eq(#Play.ListStages(), 7, "ListStages still reports all imported stages")
H.eq(#Play.ListSelectableStages(), 6, "selectable stages exclude locked Extra")
H.contains(Play._GetOverlayDesc(), "Extra: locked", "menu mentions locked Extra")
H.contains(Play._GetOverlayDesc(), "in Arcade on Normal, Hard or Lunatic", "Extra hint uses Arcade mode wording")
H.contains(Play._GetOverlayDesc(), "Arcade mode", "menu marks Arcade mode")
H.contains(Play._GetOverlayDesc(), "practice on|off", "menu mentions practice command")
H.contains(Play._GetStatusText(), "menu (Arcade)", "footer menu marks Arcade mode")

-- Locked Extra: SetStage, stage command and /fptplay all reject Stage 7.
H.check(not Play.IsStageUnlocked(7), "Stage 7 locked")
H.check(not Play.SetStage(7), "SetStage(7) rejected while locked")
H.eq(Play.GetStage(), 1, "locked SetStage keeps current stage")
env.command("/fpttouhou stage 7")
H.check(H.findMessage(env, "Stage 7 (Extra) is locked") ~= nil, "stage 7 command reports locked")
env.command("/fptplay 7")
H.check(H.findMessage(env, "Stage 7 (Extra) is locked") ~= nil, "/fptplay 7 reports locked")
H.eq(Play.GetStage(), 1, "locked /fptplay keeps current stage")
env.command("/fpttouhou extra status")
H.check(H.findMessage(env, "extra: locked") ~= nil, "extra status locked")
env.command("/fpttouhou practice status")
H.check(H.findMessage(env, "practice: off") ~= nil, "practice status off")

-- Stage selector cycles Stages 1-6 while locked (wraps without Stage 7).
H.check(Play.SetStage(6), "select stage 6 while locked")
H.eq(Play._GetStageLabel(), "Stage 6 of 6  -  Rain of Blood over Elysium", "Stage 6 of 6 while locked")
H.contains(Play._GetOverlayDesc(), "Extra: locked", "Stage 6 menu notes locked Extra")
buttons = Play._GetButtons()
buttons.stageNext:Click()
H.eq(Play.GetStage(), 1, "locked Next wraps Stage 6 -> Stage 1")
buttons.stagePrev:Click()
H.eq(Play.GetStage(), 6, "locked Prev wraps Stage 1 -> Stage 6")

-- ------------------------------------------------------------ practice toggle
Play.SetStage(1)
buttons = Play._GetButtons()
buttons.practice:Click()
H.eq(Settings.GetPractice(), true, "Practice button turns practice on")
H.eq(db.play.practice, true, "practice persisted on")
H.eq(buttons.practice.label:GetText(), "Practice: On", "Practice button label On")
H.eq(buttons.resume.label:GetText(), "Start Stage 1 (Practice)", "Start label shows Practice tag")
H.contains(Play._GetOverlayDesc(), "[Arcade mode", "Arcade remains the run mode with practice on")
H.contains(Play._GetOverlayDesc(), "[Practice ON", "menu description marks Practice toggle")
H.eq(Play._GetHud().sub:GetText(), "Practice  -  Normal  -  ReimuA", "HUD label shows Practice")
H.contains(Play._GetStatusText(), "menu (Arcade)", "footer menu marks Arcade")
H.contains(Play._GetStatusText(), "Practice", "footer menu mentions Practice")
env.command("/fpttouhou practice status")
H.check(H.findMessage(env, "practice: on") ~= nil, "practice status on")
env.command("/fpttouhou practice off")
H.eq(Settings.GetPractice(), false, "practice command turns practice off")
H.eq(buttons.resume.label:GetText(), "Start Stage 1", "Start label restored after practice off")
H.eq(Play._GetHud().sub:GetText(), "Normal  -  ReimuA", "HUD label restored after practice off")
env.command("/fpttouhou practice on")
H.eq(Settings.GetPractice(), true, "practice command turns practice on")
H.eq(buttons.resume.label:GetText(), "Start Stage 1 (Practice)", "command refresh updates Start label")
H.assertSerializable(db, "DB after practice toggle")

-- Practice run on Stage 2: starts at 64 power, creates NO run save, pause/close
-- leave FlightpathTouhouDB.play.save untouched.
Play.SetStage(2)
Play.Open()
buttons = Play._GetButtons()
H.eq(buttons.resume.label:GetText(), "Start Stage 2 (Practice)", "practice Start Stage 2 label")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run playing")
H.check(Play.IsPractice(), "Play.IsPractice reports practice run")
local sim = Play._GetSim()
H.eq(sim.stageId, 2, "practice Stage 2 sim")
H.eq(sim.power, 64, "practice Stage 2 starts at 64 power")
H.eq(db.play.save, nil, "practice stage start writes no save")
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "practice paused")
H.eq(db.play.save, nil, "practice pause writes no save")
H.contains(Play._GetOverlayDesc(), "Stage 2 (Practice)", "pause card marks practice")
buttons = Play._GetButtons()
H.check(not buttons.practice.enabled, "practice toggle disabled on pause card")
buttons.closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "practice closed")
H.eq(db.play.save, nil, "practice close writes no save")

-- Practice game over writes no save and labels the card.
Play.Open()
Play._GetButtons().resume:Click()
sim = Play._GetSim()
local combat = Play._GetCombat()
combat.godMode = true
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "practice game over detected")
H.contains(Play._GetOverlayDesc(), "(Practice)", "game over card marks practice")
H.check(Play._GetButtons().continueRun:IsShown(), "practice game over shows Continue button")
H.check(Play.IsPractice(), "practice game over is a practice run")
H.eq(db.play.save, nil, "practice game over writes no save")
Play.Close()

-- Practice Stage 6 Normal clear: no save, does NOT unlock Extra.
Play.SetStage(6)
Play.Open()
Play._GetButtons().resume:Click()
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
H.eq(sim.power, 128, "practice Stage 6 starts at 128 power")
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "practice Stage 6 clear detected")
H.eq(Play._GetOverlayTitle(), "STAGE 6 PRACTICE CLEAR", "practice clear card title")
H.contains(Play._GetOverlayDesc(), "not unlocked", "practice clear explains no Extra unlock")
H.eq(Settings.GetExtraUnlocked(), false, "practice clear does not unlock Extra")
H.eq(db.play.extraUnlocked, false, "practice clear keeps persisted Extra locked")
H.eq(db.play.save, nil, "practice clear writes no save")
H.eq(T.Scores.GetRankedStageBest("ReimuA", 6, "Normal"), 0, "practice clear cannot rank leaderboard")
H.eq(T.Leaderboard.OnScoreRecorded(Play._GetLastScoreResult()), false, "practice clear result cannot broadcast")
Play.Close()

-- ------------------------------------------------------------ Extra unlock via Stage 6 clear
Settings.SetPractice(false)
Play.SetDifficulty("normal")
Play.SetStage(6)
Play.Open()
H.eq(Play._GetButtons().resume.label:GetText(), "Start Stage 6", "normal Stage 6 Start label")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "normal Stage 6 playing")
H.check(not Play.IsPractice(), "normal run is not practice")
H.check(db.play.save ~= nil, "normal run captures a save")
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "Stage 6 Normal clear detected")
H.check(Play.IsExtraUnlocked(), "Stage 6 Normal clear unlocks Extra")
H.eq(Settings.GetExtraUnlocked(), true, "extraUnlocked setting set")
H.eq(db.play.extraUnlocked, true, "extraUnlocked persisted true")
H.eq(Play._GetOverlayTitle(), "STAGE 6 CLEAR", "normal clear card title")
H.contains(Play._GetOverlayDesc(), "Extra stage unlocked!", "Stage 6 clear mentions Extra unlock")
H.eq(db.play.save, nil, "normal Stage 6 clear clears the run save")
H.eq(Play._GetStageLabel(), "Stage 6 of 7  -  Rain of Blood over Elysium", "selector now lists 7 stages")
Play.Close()

-- Stage 7 selectable after unlock; still forced Extra; practice unavailable.
Play.SetStage(7)
Play.Open()
H.eq(Play._GetOverlayTitle(), "STAGE 7  -  SISTER OF SCARLET", "Stage 7 menu opens when unlocked")
H.eq(Play._GetDifficultyLabel(), "Extra", "Stage 7 difficulty Extra")
buttons = Play._GetButtons()
H.eq(buttons.practice.label:GetText(), "Practice: N/A", "practice unavailable label on Stage 7")
H.check(not buttons.practice.enabled, "practice disabled on Stage 7")
env.command("/fpttouhou practice on")
H.check(H.findMessage(env, "not available for Stage 7") ~= nil, "practice command rejects Stage 7")
H.eq(Settings.GetPractice(), false, "practice stays off for Stage 7")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 7 starts after unlock")
H.eq(Play._GetSim().difficulty, 4, "Stage 7 still forces Extra")
H.check(not Play.IsPractice(), "Stage 7 is never a practice run")
Play.Close()

-- Extra lock/unlock commands (locking from Stage 7 moves selection to 6).
env.command("/fpttouhou extra status")
H.check(H.findMessage(env, "extra: unlocked") ~= nil, "extra status unlocked")
env.command("/fpttouhou extra lock")
H.check(H.findMessage(env, "Extra stage locked") ~= nil, "extra lock command")
H.eq(Settings.GetExtraUnlocked(), false, "extra lock clears flag")
H.eq(Play.GetStage(), 6, "locking from Stage 7 returns selection to Stage 6")
H.check(not Play.SetStage(7), "Stage 7 locked again")
env.command("/fpttouhou extra unlock")
H.check(H.findMessage(env, "Extra stage unlocked") ~= nil, "extra unlock command")
H.check(Play.SetStage(7), "Stage 7 selectable again after command unlock")
env.command("/fpttouhou extra lock")
H.eq(Play.GetStage(), 6, "selection falls back to 6 when locking while hidden")

-- Stage 6 Easy clear does NOT unlock; Hard and Lunatic DO.
for _, case in ipairs({ { 0, false }, { 2, true }, { 3, true } }) do
	local diff, shouldUnlock = case[1], case[2]
	Settings.SetExtraUnlocked(false)
	Settings.SetPractice(false)
	Play.Close()
	Play.SetDifficulty(diff)
	Play.SetStage(6)
	Play.Open()
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	combat.godMode = true
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	sim.player.invulnerable = 100000
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
	H.eq(Play._GetPhase(), "clear", "Stage 6 difficulty " .. diff .. " clear")
	H.eq(Play.IsExtraUnlocked(), shouldUnlock, "Stage 6 difficulty " .. diff .. " Extra unlock state")
	Play.Close()
end
Settings.SetExtraUnlocked(true)

-- ------------------------------------------------------------ practice preserves an existing run save
Settings.SetPractice(false)
Play.SetDifficulty("normal")
Play.SetStage(1)
Play.Open()
Play._GetButtons().resume:Click()
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
sim.score = 43210
sim.guiScore = 43210
sim.player.lives = 2
Play.Pause("paused")
Play.Close()
local savedBefore = db.play.save
H.check(savedBefore ~= nil and savedBefore.score == 43210, "campaign save exists before practice")
Settings.SetPractice(true)
Play.Open()
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1", "menu still shows saved run while practice mode on")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run starts with saved run present")
H.eq(Play._GetSim().score, 0, "practice run starts fresh (not from saved run)")
H.eq(db.play.save.score, 43210, "practice start leaves saved run untouched")
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "practice Stage 1 clear")
H.eq(db.play.save.score, 43210, "practice clear leaves saved run untouched")
Play.Close()

-- Resume Run from practice mode turns practice off and restores the save.
Play.Open()
H.eq(Play._GetButtons().continue.label:GetText(), "Resume Run", "Resume Run available while practice on")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run starts playing")
H.eq(Settings.GetPractice(), false, "Resume Run turns practice off")
H.check(not Play.IsPractice(), "resumed run is not practice")
sim = Play._GetSim()
H.eq(sim.score, 43210, "resumed saved score")
H.eq(sim.player.lives, 2, "resumed saved lives")
Play.Close()

-- Flight landing with a practice run ends without saving (existing save kept).
Settings.SetPractice(true)
Play.Open()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice Stage 1 run for flight")
H.check(Play.IsPractice(), "flight run is a practice run")
env.command("/fpttouhou debug taxi on")
env.runUntil(function() return Flight.IsFlightActive() end, 3)
env.command("/fpttouhou debug taxi off")
H.check(env.runUntil(function() return not Flight.IsFlightActive() and not Play.IsShown() end, 3),
	"landing closes practice window")
H.check(H.findMessage(env, "practice run; no run saved") ~= nil, "landing chat marks practice run")
H.eq(db.play.save.score, 43210, "practice landing keeps existing campaign save")
env.command("/fpttouhou debug taxi auto")
env.command("/fpttouhou practice off")
Play.Close()
H.assertSerializable(db, "DB after practice/extra flows")

-- ------------------------------------------------------------ boot persistence + sanitization
local env3 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = { extraUnlocked = true, practice = true, stage = 7, difficulty = 1, character = 0, shot = 0 } },
})
local T3, Play3 = env3.T, env3.T.Play
H.eq(T3.Settings.GetExtraUnlocked(), true, "restored Extra unlock")
H.eq(T3.Settings.GetPractice(), true, "restored practice setting")
H.eq(Play3.GetStage(), 7, "restored Stage 7 selection when unlocked")
H.eq(Play3._GetStageLabel(), "Stage 7 of 7  -  Sister of Scarlet", "restored Stage 7 of 7 label")
H.eq(Play3._GetButtons().practice.label:GetText(), "Practice: N/A", "restored Stage 7 practice label N/A")
H.check(not Play3.IsPractice(), "restored Stage 7 is never practice even with practice toggle on")
H.eq(Play3.GetDifficultyName(), "Extra", "restored Stage 7 Extra label")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "restored practice/extra DB plain")

-- SavedVariables normalization keeps campaign+practice both true (independent
-- flags) and exposes only arcade/campaign run modes.
local envBoth = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = { practice = true, campaign = true, stage = 1, difficulty = 1, character = 0, shot = 0 } },
})
local TBoth, PlayBoth = envBoth.T, envBoth.T.Play
H.eq(TBoth.Settings.GetPractice(), true, "both flags: practice preserved")
H.eq(TBoth.Settings.GetCampaign(), true, "both flags: campaign preserved")
H.eq(TBoth.Settings.GetRunMode(), "campaign", "both flags: run mode campaign")
H.eq(PlayBoth.GetMode(), "campaign", "both flags: Play.GetMode campaign")
H.eq(PlayBoth._GetButtons().mode.label:GetText(), "Mode: Campaign", "both flags: mode label Campaign")
H.eq(PlayBoth._GetButtons().practice.label:GetText(), "Practice: On", "both flags: practice label On")
H.contains(PlayBoth._GetOverlayDesc(), "[Campaign mode", "both flags: campaign marker")
H.contains(PlayBoth._GetOverlayDesc(), "[Practice ON", "both flags: practice marker")
local dbBoth = rawget(_G, "FlightpathTouhouDB")
H.eq(dbBoth.play.practice, true, "both flags: persisted practice true")
H.eq(dbBoth.play.campaign, true, "both flags: persisted campaign true")
TBoth.Settings.SetPractice(false)
H.eq(TBoth.Settings.GetCampaign(), true, "both flags: turning practice off keeps campaign")
H.eq(TBoth.Settings.GetRunMode(), "campaign", "both flags: campaign remains run mode")
H.assertSerializable(dbBoth, "both flags DB plain")

local env4 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = { extraUnlocked = "yes", practice = 1, stage = 7, difficulty = 1, character = 0, shot = 0 } },
})
local T4, Play4 = env4.T, env4.T.Play
H.eq(T4.Settings.GetExtraUnlocked(), false, "non-boolean extraUnlocked reset to false")
H.eq(T4.Settings.GetPractice(), false, "non-boolean practice reset to false")
H.eq(Play4.GetStage(), 1, "locked saved Stage 7 selection falls back to Stage 1")
H.eq(Play4._GetStageLabel(), "Stage 1 of 6  -  Mystic Flier", "sanitized boot selector lists 1-6")
H.check(not Play4.SetStage(7), "sanitized boot keeps Stage 7 locked")
H.eq(rawget(_G, "FlightpathTouhouDB").play.extraUnlocked, false, "sanitized extraUnlocked stored")
H.eq(rawget(_G, "FlightpathTouhouDB").play.practice, false, "sanitized practice stored")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "sanitized DB plain")

env4.command("/fpttouhou help")
H.check(H.findMessage(env4, "/fpttouhou practice") ~= nil, "help mentions practice")
H.check(H.findMessage(env4, "/fpttouhou extra") ~= nil, "help mentions extra")

H.finish("practice_extra")
