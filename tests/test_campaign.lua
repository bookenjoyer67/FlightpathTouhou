-- 0.91.0 Campaign mode slice: Arcade/Practice/Campaign mode selector states,
-- Stages 1->6 chain with carried lives/bombs/power/score/graze/high-score,
-- campaign save/checkpoint resume, whole-campaign replay round-trip/playback,
-- campaign high-score table + Extra/ending unlock, campaign leaderboard
-- encode/decode/merge/query + continued/practice exclusion.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: campaign (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Scores, LB, Settings, Replay, Save =
	env.M, env.T, env.T.Play, env.T.Scores, env.T.Leaderboard, env.T.Settings, env.T.Replay, env.T.Save
H.eq(T.VERSION, "0.100.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local function readDb() return rawget(_G, "FlightpathTouhouDB") end
local function advance(seconds, dt)
	dt = dt or 0.1
	for _ = 1, math.ceil(seconds / dt) do env.step(dt) end
end

-- Helper: clear the current stage instantly (empty timeline/enemies, invuln).
local function clearStageNow(withResults)
	local sim, combat = Play._GetSim(), Play._GetCombat()
	H.check(sim ~= nil and combat ~= nil, "sim active for clear")
	combat.godMode = true
	sim.player.invulnerable = 100000
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	if withResults ~= false then
		if sim.pointItems == nil or sim.pointItems == 0 then sim.pointItems = 2 end
		sim.stageResultsFinished = 1
	end
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 3)
end

-- ---------------------------------------------------------- mode selector states
Settings.SetPractice(false)
Settings.SetCampaign(false)
Scores.Clear()
Scores.SetPlayerName("Tester")
M.playerName = "Tester"
M.realmName = "TestRealm"
H.check(Play.SetStage(1), "select Stage 1")
H.check(Play.Open(), "open menu")
Play.SetDifficulty("normal")
Play.SetShotName("ReimuA")
local buttons = Play._GetButtons()
H.check(buttons.mode ~= nil, "Mode button exists")
H.eq(Play.GetMode(), "arcade", "default mode arcade")
H.eq(Settings.GetRunMode(), "arcade", "GetRunMode arcade")
H.eq(buttons.mode.label:GetText(), "Mode: Arcade", "mode button label Arcade")
H.eq(buttons.practice.label:GetText(), "Practice: Off", "practice label off")
H.eq(Play._GetHud().sub:GetText(), "Normal  -  ReimuA", "arcade HUD tag")
H.contains(Play._GetOverlayDesc(), "[Arcade mode", "arcade menu marker")
H.contains(Play._GetOverlayDesc(), "Arcade  -  Normal difficulty", "arcade menu mode prefix")
-- Mode cycle is Arcade <-> Campaign only; practice is an independent toggle.
buttons.mode:Click()
H.eq(Play.GetMode(), "campaign", "mode button cycles arcade -> campaign")
H.eq(Settings.GetCampaign(), true, "campaign flag set")
H.eq(Settings.GetPractice(), false, "practice flag unchanged by mode cycle")
H.eq(Settings.GetRunMode(), "campaign", "GetRunMode campaign")
H.eq(buttons.mode.label:GetText(), "Mode: Campaign", "mode button label Campaign")
H.eq(Play.GetStage(), 1, "entering campaign selects Stage 1")
H.eq(Play._GetHud().sub:GetText(), "Campaign  -  Stage 1  -  Normal  -  ReimuA", "campaign HUD tag")
H.contains(Play._GetOverlayDesc(), "[Campaign mode", "campaign menu marker")
H.contains(Play._GetOverlayDesc(), "Campaign  -  Normal difficulty", "campaign menu mode prefix")
H.contains(Play._GetOverlayDesc(), "Campaign high score (Normal - ReimuA): 1,000,000", "campaign menu high score")
H.eq(Play._GetButtons().resume.label:GetText(), "Start Campaign", "campaign Start label")
H.check(Play._GetMenuStyle().badge:find("CAMPAIGN", 1, true) ~= nil, "menu badge marks Campaign")
local campLayout = Play._GetOverlayLayout()
H.check(campLayout.descLines <= campLayout.descMaxLines, "campaign menu description fits its box")
H.contains(Play._GetHud().high:GetText(), "1,000,000", "campaign menu HUD high score")
buttons.mode:Click()
H.eq(Play.GetMode(), "arcade", "mode button cycles campaign -> arcade")
H.eq(Settings.GetCampaign(), false, "campaign cleared")
H.eq(Settings.GetPractice(), false, "practice unchanged by mode cycle")
-- Practice toggle is independent of arcade: on leaves campaign off.
buttons.practice:Click()
H.eq(Settings.GetPractice(), true, "practice toggle on in arcade")
H.eq(Settings.GetCampaign(), false, "practice toggle does not enable campaign")
H.eq(Play.GetMode(), "arcade", "arcade stays run mode with practice on")
H.eq(buttons.mode.label:GetText(), "Mode: Arcade", "mode label Arcade with practice on")
H.eq(buttons.practice.label:GetText(), "Practice: On", "practice label On")
H.eq(Play._GetHud().sub:GetText(), "Practice  -  Normal  -  ReimuA", "arcade+practice HUD tag")
H.contains(Play._GetOverlayDesc(), "[Arcade mode", "arcade+practice still Arcade mode marker")
H.contains(Play._GetOverlayDesc(), "[Practice ON", "practice toggle menu marker")
H.contains(Play._GetOverlayDesc(), "Arcade  -  Normal difficulty", "arcade+practice mode prefix")
H.eq(Play._GetButtons().resume.label:GetText(), "Start Stage 1 (Practice)", "arcade+practice Start label")
H.contains(Play._GetStatusText(), "Practice", "arcade+practice footer mentions Practice")
-- Switching Arcade -> Campaign with practice on keeps practice on.
buttons.mode:Click()
H.eq(Play.GetMode(), "campaign", "mode cycles to campaign with practice on")
H.eq(Settings.GetCampaign(), true, "campaign on")
H.eq(Settings.GetPractice(), true, "practice preserved across mode switch")
H.eq(Settings.GetRunMode(), "campaign", "run mode campaign with practice")
H.eq(buttons.mode.label:GetText(), "Mode: Campaign", "mode label Campaign with practice on")
H.eq(buttons.practice.label:GetText(), "Practice: On", "practice label On in campaign")
H.eq(Play._GetHud().sub:GetText(), "Campaign  -  Stage 1  -  Normal  -  ReimuA  -  Practice", "campaign+practice HUD tag")
H.contains(Play._GetOverlayDesc(), "[Campaign mode", "campaign+practice Campaign marker")
H.contains(Play._GetOverlayDesc(), "[Practice ON", "campaign+practice Practice marker")
H.contains(Play._GetOverlayDesc(), "Practice best Stage 1 (Normal - ReimuA): none", "campaign+practice practice best line")
H.eq(Play._GetButtons().resume.label:GetText(), "Start Campaign (Practice)", "campaign+practice Start label")
campLayout = Play._GetOverlayLayout()
H.check(campLayout.descLines <= campLayout.descMaxLines, "campaign+practice menu description fits its box")
H.contains(Play._GetHud().high:GetText(), "0", "campaign+practice menu HUD high uses pscr")
-- Turning practice off leaves campaign mode unchanged.
buttons.practice:Click()
H.eq(Settings.GetPractice(), false, "practice toggle off")
H.eq(Settings.GetCampaign(), true, "practice toggle off keeps campaign")
H.eq(Play.GetMode(), "campaign", "campaign stays run mode with practice off")
H.eq(buttons.practice.label:GetText(), "Practice: Off", "practice label Off")
H.eq(Play._GetHud().sub:GetText(), "Campaign  -  Stage 1  -  Normal  -  ReimuA", "campaign HUD without practice")
H.check(not Play._GetOverlayDesc():find("[Practice ON", 1, true), "practice marker hidden when off")
H.eq(Play._GetButtons().resume.label:GetText(), "Start Campaign", "campaign Start label restored")
-- Practice command while campaign toggles only practice.
env.command("/fpttouhou practice on")
H.eq(Settings.GetPractice(), true, "practice command on")
H.eq(Settings.GetCampaign(), true, "practice command leaves campaign on")
env.command("/fpttouhou practice off")
H.eq(Settings.GetPractice(), false, "practice command off")
H.eq(Settings.GetCampaign(), true, "practice command off leaves campaign on")
-- Settings run-mode API never changes practice.
Settings.SetPractice(true)
H.eq(Settings.SetRunMode("arcade"), "arcade", "SetRunMode arcade")
H.eq(Settings.GetCampaign(), false, "SetRunMode arcade clears campaign")
H.eq(Settings.GetPractice(), true, "SetRunMode arcade preserves practice")
H.eq(Settings.CycleRunMode(1), "campaign", "CycleRunMode toggles to campaign")
H.eq(Settings.GetCampaign(), true, "CycleRunMode campaign sets campaign")
H.eq(Settings.GetPractice(), true, "CycleRunMode preserves practice")
H.eq(Settings.CycleRunMode(1), "arcade", "CycleRunMode toggles back to arcade")
H.eq(Settings.GetCampaign(), false, "CycleRunMode arcade clears campaign")
H.eq(Settings.GetPractice(), true, "CycleRunMode arcade preserves practice")
H.eq(Settings.SetRunMode("practice"), nil, "practice is not a run mode")
H.eq(Settings.GetPractice(), true, "invalid SetRunMode leaves practice alone")
H.eq(Settings.GetRunMode(), "arcade", "GetRunMode ignores practice")
Settings.SetPractice(false)
Settings.SetCampaign(false)
-- Command + API set mode
env.command("/fpttouhou mode campaign")
H.check(H.findMessage(env, "mode: campaign") ~= nil, "mode command sets campaign")
H.eq(Play.GetMode(), "campaign", "GetMode campaign after command")
env.command("/fpttouhou mode status")
H.check(H.findMessage(env, "mode: campaign") ~= nil, "mode status prints campaign")
H.check(H.findMessage(env, "arcade|campaign") ~= nil, "mode status lists arcade|campaign only")
env.command("/fpttouhou mode practice")
H.check(H.findMessage(env, "usage: /fpttouhou mode") ~= nil, "mode command rejects practice")
env.command("/fpttouhou mode bogus")
H.check(H.findMessage(env, "usage: /fpttouhou mode") ~= nil, "mode command usage")
H.check(Play.SetMode("arcade"), "SetMode arcade")
H.eq(Play.GetMode(), "arcade", "SetMode arcade result")
H.check(Play.SetMode("campaign"), "SetMode campaign")
H.eq(Play.GetMode(), "campaign", "SetMode campaign result")
H.check(not Play.SetMode("practice"), "practice is not a SetMode target")
H.check(not Play.SetMode("bogus"), "invalid mode rejected")
-- Stage change away from 1 leaves campaign mode for arcade.
H.check(Play.SetStage(2), "select Stage 2")
H.eq(Play.GetMode(), "arcade", "selecting another stage exits campaign")
Play.SetMode("campaign")
H.eq(Play.GetStage(), 1, "campaign reselects Stage 1")
H.assertSerializable(readDb(), "DB plain after mode selector tests")

-- ---------------------------------------------------------- campaign chain 1->6 carry-over
H.check(Play.SetMode("campaign"), "campaign mode for chain")
Settings.SetExtraUnlocked(false)
if Settings.SetEndingUnlocked then Settings.SetEndingUnlocked("stage6", false) end
Scores.Clear()
Play.SetDifficulty(1)
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign Stage 1 playing")
H.check(Play.IsCampaign(), "Play.IsCampaign true")
local sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.stageId, 1, "campaign starts at Stage 1")
H.eq(sim.power, 0, "campaign Stage 1 starts at 0 power (source quirk)")
H.eq(sim.player.lives, 3, "campaign starts with 3 lives")
H.eq(sim.player.bombs, 3, "campaign starts with 3 bombs")
H.eq(sim.score, 0, "campaign starts at score 0")
H.eq(sim.highScore, 1000000, "campaign GM high score uses campaign table default")
H.eq(db.play.save.campaign, true, "campaign start save tagged campaign")
H.eq(db.play.save.stage, 1, "campaign start save stage 1")
-- Set carried values on Stage 1 and clear it.
sim.score = 12345
sim.guiScore = 12345
sim.graze = 12
sim.power = 50
sim.playerPower = 50
sim.player.lives = 2
sim.player.bombs = 2
clearStageNow()
H.eq(Play._GetPhase(), "clear", "campaign Stage 1 clear transition")
H.eq(Play._GetOverlayTitle(), "CAMPAIGN STAGE 1 CLEAR", "campaign intermediate clear title")
H.contains(Play._GetOverlayDesc(), "Next: Stage 2", "transition shows next stage")
H.check(Play._GetOverlayDesc():find("Campaign continues", 1, true) ~= nil, "transition mentions campaign continuation")
H.contains(Play._GetHud().sub:GetText(), "Campaign  -  Stage 1", "campaign HUD during clear")
H.eq(#Replay.List(readDb()), 0, "intermediate campaign clear does not commit replay")
local stage1Bonus = sim.stageScoreBonus or 0
H.check(stage1Bonus > 0, "stage results bonus applied on campaign clear")
local carryScore = sim.score
H.check(Play._GetButtons().resume.label:GetText() == "Next Stage", "transition button is Next Stage")
-- Click Next Stage
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign advanced to Stage 2")
H.eq(Play.GetStage(), 2, "active stage 2")
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.stageId, 2, "stage 2 sim")
H.near(sim.power, 50, 1e-9, "power carried to Stage 2 (quirk not reset)")
H.eq(sim.player.lives, 2, "lives carried to Stage 2")
H.eq(sim.player.bombs, 2, "bombs carried to Stage 2")
H.eq(sim.score, carryScore, "score carried to Stage 2")
H.eq(sim.graze, 12, "graze carried to Stage 2")
H.check(sim.highScore >= carryScore or sim.highScore == 1000000, "high score carried")
H.eq(db.play.save.campaign, true, "stage 2 start save campaign")
H.eq(db.play.save.stage, 2, "stage 2 start save stage")
H.contains(Play._GetHud().sub:GetText(), "Campaign  -  Stage 2", "campaign HUD Stage 2")
H.check(not Play._GetButtons().continueRun:IsShown(), "game over Continue hidden during campaign play")
-- Clear Stage 2 and let the automatic transition timer advance to Stage 3.
sim.score = 20000
sim.guiScore = 20000
sim.power = 30
sim.player.lives = 3
clearStageNow()
H.eq(Play._GetPhase(), "clear", "Stage 2 transition")
H.contains(Play._GetOverlayDesc(), "Next: Stage 3", "transition shows Stage 3")
advance(2.3)
H.eq(Play._GetPhase(), "playing", "auto transition starts Stage 3")
H.eq(Play.GetStage(), 3, "auto transition active stage 3")
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.stageId, 3, "stage 3 sim")
H.near(sim.power, 30, 1e-9, "power carried to Stage 3")
H.eq(sim.player.lives, 3, "lives carried to Stage 3")
-- Clear Stages 3, 4, 5 via button, accumulating carried state.
for stage = 3, 5 do
	sim = Play._GetSim()
	sim.score = stage * 10000
	sim.guiScore = stage * 10000
	sim.player.lives = 2
	sim.player.bombs = 1
	sim.power = 40 + stage
	clearStageNow()
	H.eq(Play._GetPhase(), "clear", "Stage " .. stage .. " clear transition")
	H.eq(Play._GetOverlayTitle(), "CAMPAIGN STAGE " .. stage .. " CLEAR", "Stage " .. stage .. " campaign title")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "advanced after Stage " .. stage)
	H.eq(Play.GetStage(), stage + 1, "active stage " .. (stage + 1))
end
-- Now on Stage 6; verify carried state and finish campaign.
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.stageId, 6, "Stage 6 reached")
H.eq(sim.player.lives, 2, "lives carried to Stage 6")
H.eq(sim.player.bombs, 1, "bombs carried to Stage 6")
H.near(sim.power, 45, 1e-9, "power carried to Stage 6")
H.eq(sim.graze, 12, "graze carried to Stage 6")
H.check(sim.score >= 50000, "score carried through chain")
M.sentAddonMessages = {}
sim.score = 1234567
sim.guiScore = 1234567
clearStageNow()
H.eq(Play._GetPhase(), "clear", "campaign Stage 6 clear")
H.eq(Play._GetOverlayTitle(), "CAMPAIGN CLEAR", "campaign final clear title")
H.contains(Play._GetOverlayDesc(), "Campaign complete", "final card marks campaign complete")
H.contains(Play._GetOverlayDesc(), "Extra stage unlocked!", "campaign Normal Stage 6 unlocks Extra")
H.eq(Settings.GetExtraUnlocked(), true, "Extra unlocked by campaign Stage 6 Normal clear")
H.eq(Settings.GetEndingUnlocked("stage6"), true, "ending unlocked by campaign Stage 6 clear")
H.check(Play._GetButtons().ending:IsShown(), "View Ending available after campaign clear")
H.eq(db.play.save, nil, "campaign final clear clears run save")
-- Campaign high score table (whole-run total) separate from Arcade table.
local finalCampaignScore = sim.score
H.eq(finalCampaignScore, sim.score, "score snapshot")
local campScores = Scores.GetCampaignHighScores("ReimuA", "Normal")
H.eq(campScores[1].score, finalCampaignScore, "campaign high score table top = whole-run total")
H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), finalCampaignScore, "campaign high score getter")
H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "arcade high score table untouched by campaign")
H.eq(Scores.GetRankedStageBest("ReimuA", 1, "Normal"), 0, "campaign does not rank Arcade stage board")
H.eq(Scores.GetPscr("ReimuA", 1, "Normal"), 0, "campaign does not touch practice pscr")
H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), finalCampaignScore, "ranked campaign best")
H.contains(Play._GetOverlayDesc(), "Campaign high score (Normal - ReimuA):", "final card shows campaign high score")
-- Campaign replay committed as whole campaign with seeds and total ticks.
local campRec = Replay.GetLatest(readDb())
H.check(campRec ~= nil, "campaign final clear commits replay")
H.eq(campRec.campaign, true, "campaign replay flagged")
H.eq(campRec.reason, "clear", "campaign replay reason clear")
H.eq(campRec.stage, 1, "campaign replay starts Stage 1")
H.eq(#campRec.seeds, 6, "campaign replay records all 6 stage seeds")
H.eq(campRec.seeds[1], campRec.seed, "campaign replay first seed matches")
H.eq(campRec.score, finalCampaignScore, "campaign replay final score")
H.check(campRec.ticks >= 180, "campaign replay ticks span stages")
H.contains(Replay.Describe(campRec), "Campaign Stages 1-6", "campaign replay description")
H.assertSerializable(readDb(), "DB plain after campaign chain")

-- Campaign leaderboard: own record + encode/transport/merge/query
local own = LB.OwnBestForStageDiff(0, 1)
H.eq(own, finalCampaignScore, "own campaign best")
local ownShot = select(2, LB.OwnBestForStageDiff(0, 1))
H.eq(ownShot, 0, "own campaign best shot")
local records = LB.BuildOwnRecords()
local campOwn
for i = 1, #records do
	if records[i].stage == 0 and records[i].diff == 1 then campOwn = records[i] end
end
H.check(campOwn ~= nil, "BuildOwnRecords includes Campaign record")
H.eq(campOwn.score, finalCampaignScore, "campaign own record score")
H.eq(campOwn.campaign, true, "campaign own record marked")
-- Sync own replay (campaign replay attaches)
local ownRep, ownState = LB.GetOwnReplayFor(0, 1)
H.check(ownRep ~= nil and ownState == "available", "campaign own replay available")
H.eq(ownRep.campaign, true, "own campaign replay decodes campaign flag")
H.check(campOwn.replayChecksum ~= nil, "campaign own record carries replay checksum")
-- Encode records and merge peer campaign record
local msgs = LB.EncodeRecords({ { shot = 1, stage = 0, diff = 1, score = 7777777 } }, "xc1", "Mage")
H.check(msgs ~= nil, "campaign record encodes to transport")
H.check(msgs[1]:find(",0,1,7777777", 1, true) ~= nil, "campaign record token carries stage 0 marker")
local peerRecs = {
	{ shot = 1, stage = 0, diff = 1, score = 7777777 },
	{ shot = 0, stage = 0, diff = 2, score = 8888888 },
}
local pmsgs = LB.EncodeRecords(peerRecs, "xc2", "Rogue")
for i = 1, #pmsgs do M.EmitAddonMessage("FPTT", pmsgs[i], "GUILD", "Camper-Realm") end
local qCamp = LB.Query({ board = "guild", stage = 0, difficulty = 1 })
H.eq(qCamp.campaign, true, "campaign query flagged")
H.eq(qCamp.stage, 0, "campaign query stage 0")
H.eq(qCamp.total, 2, "campaign board has peer and own rows")
H.eq(qCamp.rows[1].name, "Camper", "peer campaign score ranks first")
H.eq(qCamp.rows[1].score, 7777777, "peer campaign score merged")
H.eq(qCamp.rows[1].shotName, "ReimuB", "peer campaign shot")
H.eq(qCamp.rows[2].isOwn, true, "own campaign row second")
H.eq(qCamp.rows[2].score, finalCampaignScore, "own campaign row score")
H.eq(qCamp.rows[2].shotName, "ReimuA", "own campaign row shot")
local qCamp2 = LB.Query({ board = "guild", campaign = true, difficulty = 2 })
H.eq(qCamp2.stage, 0, "opts.campaign query stage 0")
H.eq(qCamp2.rows[1].score, 8888888, "second peer campaign record")
-- Board panel Campaign selector
Play.Close()
H.check(Play.Open(), "open menu for campaign board UI")
H.check(Play.OpenLeaderboard("guild"), "open leaderboard panel")
local bb = Play._GetLeaderboardButtons()
H.check(bb.campaign ~= nil, "board panel has Campaign button")
bb.campaign:Click()
local bst = Play._GetLeaderboardState()
H.eq(bst.stage, 0, "Campaign board button selects stage 0")
H.eq(bb.stageLabel:GetText(), "Campaign", "board stage label Campaign")
H.eq(bb.campaign.label:GetText(), "Campaign [on]", "Campaign button active label")
local qUi = Play._GetLeaderboardState()
H.eq(qUi.rows[1].name, "Camper", "Campaign board panel row from peer")
H.eq(qUi.rows[1].score, 7777777, "Campaign board panel score")
bb.diffNext:Click()
H.eq(Play._GetLeaderboardState().difficulty, 2, "Campaign board difficulty cycles")
H.eq(Play._GetLeaderboardState().rows[1].score, 8888888, "Campaign board Lunatic rows")
bb.diffPrev:Click()
bb.campaign:Click()
H.check(Play._GetLeaderboardState().stage ~= 0, "Campaign button toggles back to stage board")
H.eq(bb.campaign.label:GetText(), "Campaign", "Campaign button inactive label")
Play.CloseLeaderboard()
env.command("/fpttouhou board campaign")
H.check(Play.IsLeaderboardOpen(), "board campaign command opens panel")
H.eq(Play._GetLeaderboardState().stage, 0, "board campaign command selects Campaign board")
Play.CloseLeaderboard()
-- Strict peer validation: campaign cannot have Extra difficulty and stage 0
-- requires a campaign-marked replay.
H.eq(LB.ValidBoardKey(0, 4), false, "campaign Extra rejected")
H.eq(LB.ValidBoardKey(0, 3), true, "campaign Lunatic accepted")
H.check(LB.EncodeRecords({ { shot = 0, stage = 0, diff = 4, score = 5000 } }, "xb", "Mage") == nil,
	"campaign Extra record rejected by encoder")
local badMsg = "FPTT|1|DATA|xb|1|1||0,0,4,5000"
M.EmitAddonMessage("FPTT", badMsg, "GUILD", "Bad-Realm")
H.eq(LB.GetState().entries["bad|realm"], nil, "hostile campaign Extra message dropped")
local nonCamp = Replay.Validate({
	version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
	seed = 1, practice = false, name = "", ticks = 5,
	runs = { { t = 0, m = 0 } }, advances = {}, score = 5000,
	reason = "clear", savedAt = 0,
})
H.check(nonCamp ~= nil and nonCamp.campaign == nil, "ordinary replay is not campaign")
local nonEnc = Replay.EncodeCompact(nonCamp)
H.check(not LB.ReplayMatchesBoard(Replay.DecodeCompact(nonEnc), 0, 1), "non-campaign replay rejected for campaign board")
-- Practice cannot enter campaign board.
Settings.SetPractice(true); Settings.SetCampaign(false)
Scores.RecordRun({ shot = "ReimuA", difficulty = "Normal", stage = 1, score = 9999999, practice = true })
H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), finalCampaignScore, "practice does not affect campaign best")
H.eq(LB.OnScoreRecorded({ practice = true, highEntry = { score = 9999999 }, stage = 1, difficulty = "Normal", score = 9999999 }), false,
	"practice result cannot broadcast campaign")
Settings.SetPractice(false)

-- ---------------------------------------------------------- campaign + practice (independent toggle, unranked)
do
	Settings.SetCampaign(true)
	Settings.SetPractice(true)
	Settings.SetExtraUnlocked(false)
	if Settings.SetEndingUnlocked then
		Settings.SetEndingUnlocked("stage6", false)
		Settings.SetEndingUnlocked("extra", false)
	end
	Scores.Clear()
	Scores.SetPlayerName("Tester")
	M.sentAddonMessages = {}
	LB._ResetRuntimeForTests()
	LB.JoinServerChannel()
	M.sentAddonMessages = {}
	Play.SetDifficulty(1)
	Play.SetShotName("ReimuA")
	Play.Close()
	H.check(Play.SetStage(1), "select Stage 1 for campaign+practice")
	H.check(Play.Open(), "open menu for campaign+practice")
	Play.RefreshMenu()
	H.eq(Play.GetMode(), "campaign", "campaign run mode with practice on")
	H.eq(Settings.GetCampaign(), true, "campaign flag true")
	H.eq(Settings.GetPractice(), true, "practice flag true")
	H.eq(Play._GetButtons().mode.label:GetText(), "Mode: Campaign", "campaign+practice mode label Campaign")
	H.eq(Play._GetButtons().practice.label:GetText(), "Practice: On", "campaign+practice practice label On")
	H.eq(Play._GetButtons().resume.label:GetText(), "Start Campaign (Practice)", "campaign+practice Start label")
	H.contains(Play._GetHud().sub:GetText(), "Campaign  -  Stage 1", "campaign+practice HUD Campaign tag")
	H.contains(Play._GetHud().sub:GetText(), "Practice", "campaign+practice HUD Practice tag")
	H.contains(Play._GetOverlayDesc(), "[Practice ON", "campaign+practice menu marks practice")
	H.eq(Play._GetHud().high:GetText(), "High 0", "campaign+practice HUD high uses practice pscr")
	local campHighBefore = Scores.GetCampaignHighScore("ReimuA", "Normal")
	local arcadeHighBefore = Scores.GetHighScore("ReimuA", "Normal")
	local function clearCampaignPracticeStage(stage, score)
		sim = Play._GetSim()
		combat = Play._GetCombat()
		H.check(sim ~= nil and combat ~= nil, "campaign+practice sim active Stage " .. stage)
		combat.godMode = true
		sim.player.invulnerable = 100000
		sim.timeline = {}
		sim.enemies = {}
		sim.bossPresent = false
		sim.bosses = {}
		if sim.pointItems == nil or sim.pointItems == 0 then sim.pointItems = 2 end
		sim.stageResultsFinished = 1
		sim.score = score
		sim.guiScore = score
		env.runUntil(function() return Play._GetPhase() ~= "playing" end, 3)
		H.eq(Play._GetPhase(), "clear", "campaign+practice Stage " .. stage .. " clear")
	end
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0, "campaign+practice starts with no ranked campaign best")
	H.eq(LB.OwnBestForStageDiff(0, 1), 0, "campaign+practice starts with no own campaign board best")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign+practice run playing")
	H.check(Play.IsCampaign(), "campaign+practice IsCampaign")
	H.check(Play.IsPractice(), "campaign+practice IsPractice")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.highScore, 0, "campaign+practice starts from practice pscr not campaign default")
	H.eq(db.play.save, nil, "campaign+practice start writes no save")
	for stage = 1, 5 do
		clearCampaignPracticeStage(stage, stage * 100000)
		H.eq(Play._GetOverlayTitle(), "CAMPAIGN STAGE " .. stage .. " PRACTICE CLEAR",
			"campaign+practice Stage " .. stage .. " title")
		H.contains(Play._GetOverlayDesc(), "(Practice)", "campaign+practice Stage " .. stage .. " card marks practice")
		H.contains(Play._GetOverlayDesc(), "Practice best Stage " .. stage,
			"campaign+practice Stage " .. stage .. " card shows practice best")
		H.contains(Play._GetOverlayDesc(), "unranked run", "campaign+practice Stage " .. stage .. " card notes unranked")
		H.check(sim.score > stage * 100000, "campaign+practice Stage " .. stage .. " results bonus applied")
		H.eq(Scores.GetPscr("ReimuA", stage, "Normal"), sim.score,
			"campaign+practice updates pscr Stage " .. stage)
		H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
			"campaign+practice Stage " .. stage .. " leaves campaign high table alone")
		H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore,
			"campaign+practice Stage " .. stage .. " leaves arcade high table alone")
		H.eq(db.play.save, nil, "campaign+practice Stage " .. stage .. " writes no save")
		Play._GetButtons().resume:Click()
		H.eq(Play._GetPhase(), "playing", "campaign+practice advanced after Stage " .. stage)
	end
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.stageId, 6, "campaign+practice reached Stage 6")
	H.eq(sim.highScore, 0, "campaign+practice Stage 6 high uses pscr")
	H.contains(Play._GetHud().sub:GetText(), "Practice", "campaign+practice Stage 6 HUD Practice tag")
	clearCampaignPracticeStage(6, 6000000)
	H.eq(Play._GetOverlayTitle(), "CAMPAIGN PRACTICE CLEAR", "campaign+practice final title")
	H.contains(Play._GetOverlayDesc(), "Campaign complete", "campaign+practice final card campaign complete")
	H.contains(Play._GetOverlayDesc(), "(Practice)", "campaign+practice final card marks practice")
	H.contains(Play._GetOverlayDesc(), "Practice best Stage 6", "campaign+practice final card shows practice best")
	H.contains(Play._GetOverlayDesc(), "not unlocked", "campaign+practice final card explains no Extra unlock")
	H.contains(Play._GetOverlayDesc(), "Practice run - no saved run was changed",
		"campaign+practice final card no save note")
	H.check(sim.score >= 6000000, "campaign+practice final score kept")
	H.eq(Scores.GetPscr("ReimuA", 6, "Normal"), sim.score, "campaign+practice final updates pscr Stage 6")
	H.eq(Settings.GetExtraUnlocked(), false, "campaign+practice clear does not unlock Extra")
	H.eq(Settings.GetEndingUnlocked("stage6"), false, "campaign+practice clear does not unlock Stage 6 ending")
	H.eq(Settings.GetEndingUnlocked("extra"), false, "campaign+practice clear does not unlock Extra ending")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), campHighBefore,
		"campaign+practice clear leaves campaign high score table alone")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), arcadeHighBefore,
		"campaign+practice clear leaves arcade high score table alone")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 0,
		"campaign+practice clear is not ranked on campaign board")
	H.eq(Scores.GetRankedStageBest("ReimuA", 6, "Normal"), 0,
		"campaign+practice clear is not ranked on arcade board")
	H.eq(LB.OwnBestForStageDiff(0, 1), 0, "campaign+practice own campaign best remains 0")
	H.eq(LB.OwnBestForStageDiff(6, 1), 0, "campaign+practice own arcade best remains 0")
	local res = Play._GetLastScoreResult()
	H.check(res ~= nil and res.practice == true and res.campaign == true, "campaign+practice result flags")
	H.eq(res.highRank, nil, "campaign+practice result never inserts high score")
	H.eq(LB.OnScoreRecorded(res), false, "campaign+practice result cannot broadcast")
	H.eq(#M.sentAddonMessages, 0, "campaign+practice clear sends no leaderboard messages")
	H.eq(db.play.save, nil, "campaign+practice final clear writes no save")
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.campaign == true and rec.practice == true, "campaign+practice replay flags")
	H.eq(rec.reason, "clear", "campaign+practice replay reason")
	H.contains(Replay.Describe(rec), "(Practice)", "campaign+practice replay describe marks practice")
	H.eq(LB.OnReplayAdded(rec), nil, "campaign+practice replay never syncs to board")
	local enc, encErr = Replay.EncodeCompact(rec)
	H.check(enc ~= nil, "campaign+practice replay encodes compact: " .. tostring(encErr))
	local dec = Replay.DecodeCompact(enc)
	H.check(dec ~= nil and dec.campaign == true and dec.practice == true,
		"campaign+practice compact roundtrip keeps both flags")
	H.assertSerializable(readDb(), "DB plain after campaign+practice")
	Play.Close()
	Settings.SetPractice(false)
	Settings.SetCampaign(false)
	H.check(Play.Open(), "reopen menu after campaign+practice")
end

-- Campaign game over is final: Continue is hidden/refused, score/replay/board
-- finalize normally and no run save is written; continued campaign states are
-- rejected everywhere.
do
	Scores.Clear()
	Settings.SetExtraUnlocked(false)
	if Settings.SetEndingUnlocked then Settings.SetEndingUnlocked("stage6", false) end
	Play.SetMode("arcade")
	Play.SetMode("campaign")
	Play.RefreshMenu()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign game over test run started")
	sim, combat = Play._GetSim(), Play._GetCombat()
	env.step(1 / 60)
	sim.score = 5000000
	sim.guiScore = 5000000
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "campaign game over")
	H.check(not Play._GetButtons().continueRun:IsShown(), "campaign game over hides Continue button")
	H.eq(combat:continueRun(), false, "Combat:continueRun refuses non-practice campaign run")
	H.eq(combat:continueRun({ practice = true }), false,
		"Combat:continueRun refuses explicit practice flag on non-practice campaign run")
	H.eq(Play.Continue(), false, "Play.Continue refuses in campaign")
	H.eq(Play._GetPhase(), "gameover", "campaign phase stays gameover after refused Continue")
	H.eq(sim.player.gameOver, true, "player stays game over after refused Continue")
	H.eq(sim.continues, 0, "campaign game over never increments continues")
	H.eq(db.play.save, nil, "campaign game over writes no run save")
	H.contains(Play._GetOverlayDesc(), "(Campaign)", "campaign game over card marker")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), 5000000, "campaign gameover records campaign high score")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 5000000, "campaign gameover ranked best")
	H.eq(LB.OwnBestForStageDiff(0, 1), 5000000, "campaign gameover own campaign board best")
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.campaign == true, "campaign gameover commits campaign replay")
	H.eq(rec.reason, "gameover", "campaign gameover replay reason")
	H.eq(rec.continues, 0, "campaign replay has no continues")
	-- Continued campaign records are rejected at validation/compact/start.
	local badRec = T.CopyPlain(rec)
	badRec.continues = 1
	H.eq(Replay.Validate(badRec, function(id) return id >= 1 and id <= 7 end), nil,
		"continued campaign replay rejected by Validate")
	H.eq(Replay.EncodeCompact(badRec), nil, "continued campaign replay cannot encode compact")
	local enc = Replay.EncodeCompact(rec)
	H.check(enc ~= nil, "valid campaign replay encodes compact")
	H.check(Replay.DecodeCompact(enc) ~= nil, "valid campaign replay decodes compact")
	H.eq(Play.StartReplay(badRec), false, "StartReplay rejects continued campaign record")
	-- Continued campaign saves/states are rejected.
	local snap = Save.Capture(sim, {
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660, reason = "checkpoint", campaign = true,
	})
	H.check(snap ~= nil, "campaign save snapshot valid")
	local badSave = T.CopyPlain(snap)
	badSave.continues = 1
	H.eq(Save.Validate(badSave, function(id) return id >= 1 and id <= 7 end), nil,
		"continued campaign save rejected")
	sim.continues = 1
	H.eq(Save.Capture(sim, {
		stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660, reason = "checkpoint", campaign = true,
	}), nil, "Save.Capture refuses continued campaign state")
	sim.continues = 0
	-- Defensive score guard: continued campaign results never rank.
	local badResult = Scores.RecordRun({
		shot = "ReimuA", difficulty = "Normal", stage = 1,
		score = 9999999, campaign = true, continues = 1,
	})
	H.check(badResult ~= nil and badResult.disqualified == true and badResult.continued == true,
		"continued campaign result disqualified")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), 5000000, "continued campaign result adds no score")
	H.eq(Scores.GetRankedCampaignBest("ReimuA", "Normal"), 5000000, "continued campaign result not ranked")
	H.eq(LB.OnScoreRecorded(badResult), false, "continued campaign result not broadcast")
	Play.Close()
end

-- ---------------------------------------------------------- campaign save/checkpoint resume
do
	Scores.Clear()
	Settings.SetCampaign(false)
	Settings.SetPractice(false)
	if Settings.SetEndingUnlocked then Settings.SetEndingUnlocked("stage6", false) end
	Settings.SetExtraUnlocked(true)
	Play.SetDifficulty(2) -- Hard
	Play.SetShotName("MarisaA")
	H.check(Play.SetMode("campaign"), "campaign mode for save test")
	H.check(Play.Open(), "open menu for save test")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign save Stage 1 playing")
	sim, combat = Play._GetSim(), Play._GetCombat()
	-- Advance to Stage 2 via clear + transition.
	sim.score = 5000; sim.guiScore = 5000
	clearStageNow()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign save Stage 2 playing")
	H.eq(Play.GetStage(), 2, "at Stage 2")
	sim, combat = Play._GetSim(), Play._GetCombat()
	sim.score = 55555
	sim.guiScore = 55555
	sim.player.lives = 2
	sim.player.bombs = 1
	sim.power = 77
	sim.playerPower = 77
	sim.graze = 34
	-- Checkpoint/pause save.
	Play.Pause("paused")
	H.eq(Play._GetPhase(), "paused", "campaign paused")
	local saved = db.play.save
	H.check(saved ~= nil, "campaign pause writes save")
	H.eq(saved.campaign, true, "campaign save header campaign")
	H.eq(saved.stage, 2, "campaign save stage 2")
	H.eq(saved.score, 55555, "campaign save score")
	H.contains(Play.DescribeSave(saved), "Campaign  -  Stage 2", "save summary tags Campaign")
	Play.Close()
	H.check(Play.Open(), "reopen menu for campaign resume")
	local saveLayout = Play._GetOverlayLayout()
	H.check(saveLayout.descLines <= saveLayout.descMaxLines, "campaign menu with save fits its box")
	H.check(Play._GetButtons().continue:IsShown(), "Resume Run shown for campaign save")
	Play._GetButtons().continue:Click()
	H.eq(Play._GetPhase(), "playing", "campaign resumed")
	H.eq(Play.GetStage(), 2, "resumed campaign at Stage 2")
	H.check(Play.IsCampaign(), "resumed run is campaign")
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.stageId, 2, "resumed sim stage 2")
	H.eq(sim.score, 55555, "resumed campaign score")
	H.eq(sim.player.lives, 2, "resumed campaign lives")
	H.eq(sim.player.bombs, 1, "resumed campaign bombs")
	H.near(sim.power, 77, 1e-9, "resumed campaign power")
	H.eq(sim.graze, 34, "resumed campaign graze")
	H.eq(sim.continues, 0, "resumed campaign continues 0")
	-- Continue campaign from Stage 2 to Stage 3 resumes seed progression.
	clearStageNow()
	H.eq(Play._GetPhase(), "clear", "resumed campaign clear Stage 2")
	H.contains(Play._GetOverlayDesc(), "Next: Stage 3", "resumed campaign transitions to Stage 3")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "resumed campaign Stage 3 playing")
	H.eq(Play.GetStage(), 3, "resumed campaign reaches Stage 3")
	Play.Close()
	db = readDb()
	-- Replay of resumed campaign embeds restore state and campaign seeds.
	local resumedRec = Replay.GetLatest(db)
	H.check(resumedRec ~= nil, "resumed campaign close commits replay")
	H.eq(resumedRec.campaign, true, "resumed campaign replay flagged")
	H.check(resumedRec.restore ~= nil, "resumed campaign replay embeds restore snapshot")
	H.eq(resumedRec.stage, 2, "resumed campaign replay starts Stage 2")
	H.eq(#resumedRec.seeds, 2, "resumed campaign replay seeds stages 2-3")
	-- Compact round-trip requires no restore; validate a fresh campaign record.
	Play.SetMode("arcade")
	Play.SetMode("campaign")
	Play.SetDifficulty(1)
	Play.SetShotName("ReimuA")
	H.check(Play.Open(), "open menu for campaign roundtrip")
	Play.RefreshMenu()
	Play._GetButtons().resume:Click()
	sim, combat = Play._GetSim(), Play._GetCombat()
	clearStageNow()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign roundtrip Stage 2")
	clearStageNow()
	Play._GetButtons().resume:Click()
	H.eq(Play.GetStage(), 3, "campaign roundtrip Stage 3")
	-- Close mid-Stage 3 to commit a campaign replay with seeds 1..3.
	Play._GetButtons().closeFooter:Click()
	local rtRec = Replay.GetLatest(readDb())
	H.check(rtRec ~= nil and rtRec.campaign == true, "campaign roundtrip replay committed")
	H.eq(#rtRec.seeds, 3, "roundtrip replay seeds 3 stages")
	local enc, err = Replay.EncodeCompact(rtRec)
	H.check(enc ~= nil, "campaign replay encodes compact: " .. tostring(err))
	local dec = Replay.DecodeCompact(enc)
	H.check(dec ~= nil, "campaign replay compact decodes")
	H.eq(dec.campaign, true, "compact roundtrip campaign flag")
	H.eq(#dec.seeds, 3, "compact roundtrip seeds count")
	for i = 1, #rtRec.seeds do H.eq(dec.seeds[i], rtRec.seeds[i], "compact roundtrip seed " .. i) end
	H.eq(dec.ticks, rtRec.ticks, "compact roundtrip ticks")
	H.contains(Replay.Describe(dec), "Campaign Stages 1-3", "compact decoded description")
end

-- ---------------------------------------------------------- campaign replay playback runs all stages
do
	-- Build a fresh campaign recording of Stages 1-2 cleared in place, then
	-- play it back and confirm automatic stage transitions and carried state.
	Scores.Clear()
	Play.SetMode("campaign")
	Play.SetDifficulty(1)
	Play.SetShotName("ReimuA")
	H.check(Play.Open(), "open menu for campaign replay recording")
	Play.RefreshMenu()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "replay campaign live Stage 1")
	sim, combat = Play._GetSim(), Play._GetCombat()
	sim.score = 1111; sim.guiScore = 1111; sim.graze = 5; sim.power = 22; sim.playerPower = 22
	sim.player.lives = 2; sim.player.bombs = 2
	clearStageNow(false)
	Play._GetButtons().resume:Click()
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.stageId, 2, "replay campaign live Stage 2")
	clearStageNow(false)
	Play._GetButtons().resume:Click()
	sim, combat = Play._GetSim(), Play._GetCombat()
	H.eq(sim.stageId, 3, "replay campaign live Stage 3")
	-- Run a few controlled ticks on Stage 3 (no inputs) then close.
	for _ = 1, 5 do env.step(1 / 60) end
	local liveScore = sim.score
	local liveLives = sim.player.lives
	local liveBombs = sim.player.bombs
	local livePower = sim.power
	local liveGraze = sim.graze
	local liveTick = sim.tick
	Play._GetButtons().closeFooter:Click()
	local rec = Replay.GetLatest(readDb())
	H.check(rec ~= nil and rec.campaign == true, "live campaign replay committed")
	H.eq(#rec.seeds, 3, "live campaign replay seeds 3 stages")
	H.check(rec.restore == nil, "fresh campaign replay has no restore")
	-- Start playback; inject empty timeline clears on each stage matching live.
	Play.Open()
	H.check(Play.StartReplay(rec), "campaign replay starts")
	H.eq(Play._GetPhase(), "playing", "campaign replay playing")
	H.eq(Play.GetStage(), 1, "campaign replay starts Stage 1")
	H.check(Play.IsCampaign(), "replay campaign flag")
	local psim, pcombat = Play._GetSim(), Play._GetCombat()
	H.eq(psim.stageId, 1, "replay sim Stage 1")
	H.check(Play._GetHud().sub:GetText():find("Replay") ~= nil and Play._GetHud().sub:GetText():find("Campaign", 1, true) ~= nil,
		"replay HUD tag marks Campaign")
	-- Recreate the same initial stage-1 state injection as the live recording
	-- (the recorded input/seed stream then determines all subsequent carry).
	psim.score = 1111; psim.guiScore = 1111; psim.graze = 5; psim.power = 22; psim.playerPower = 22
	psim.player.lives = 2; psim.player.bombs = 2
	for stage = 1, 2 do
		psim, pcombat = Play._GetSim(), Play._GetCombat()
		H.eq(psim.stageId, stage, "replay reached stage " .. stage)
		psim.timeline = {}
		psim.enemies = {}
		psim.bossPresent = false
		psim.bosses = {}
		psim.player.invulnerable = 100000
		-- step until clear transition to next stage
		local guard = 0
		while Play.GetStage() == stage and Play._GetPhase() == "playing" and guard < 80 do
			env.step(1 / 60)
			guard = guard + 1
		end
		H.check(guard >= 30, "replay stage " .. stage .. " cleared in at least 30 ticks")
	end
	H.eq(Play.GetStage(), 3, "replay transitioned to Stage 3")
	-- Finish the recorded Stage 3 ticks to the close boundary.
	local guard2 = 0
	while Play._GetPhase() == "playing" and guard2 < 30 do env.step(1 / 60); guard2 = guard2 + 1 end
	H.eq(guard2, 5, "replay stage 3 ran remaining recorded ticks")
	H.eq(Play._GetPhase(), "menu", "campaign replay finished to menu")
	local rr = Play._GetReplayResult()
	H.check(rr ~= nil, "campaign replay result stored")
	H.eq(rr.reason, "End of replay", "campaign replay end reason (closed record)")
	H.eq(rr.score, liveScore, "campaign replay final score matches live")
	H.eq(rr.lives, liveLives, "campaign replay lives match")
	H.eq(rr.bombs, liveBombs, "campaign replay bombs match")
	H.eq(rr.power, livePower, "campaign replay power matches")
	H.eq(rr.campaign, true, "campaign replay result flagged")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), 1000000, "campaign replay writes no campaign score")
	Play.Close()
end

-- Campaign continuation disqualification in save/replay metadata already covered
-- above; verify campaign gameover without continue records campaign high score.
do
	Scores.Clear()
	Play.SetMode("campaign")
	Play.SetDifficulty(1)
	Play.SetShotName("ReimuA")
	H.check(Play.Open(), "open menu for campaign gameover test")
	Play.RefreshMenu()
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "campaign gameover test run")
	sim, combat = Play._GetSim(), Play._GetCombat()
	env.step(1 / 60)
	sim.score = 3456789
	sim.guiScore = 3456789
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", "campaign game over")
	H.check(not Play._GetButtons().continueRun:IsShown(), "campaign game over hides Continue")
	H.eq(Play.Continue(), false, "campaign game over refuses Continue")
	H.eq(Play._GetPhase(), "gameover", "campaign game over remains final")
	H.contains(Play._GetOverlayDesc(), "(Campaign)", "campaign game over card marker")
	H.eq(Scores.GetCampaignHighScore("ReimuA", "Normal"), 3456789, "campaign gameover records campaign high score")
	H.eq(Scores.GetHighScore("ReimuA", "Normal"), 1000000, "campaign gameover does not touch Arcade table")
	H.eq(db.play.save, nil, "campaign gameover clears save")
	Play.Close()
end

H.assertSerializable(readDb(), "DB plain at end of campaign tests")
H.finish("campaign")
