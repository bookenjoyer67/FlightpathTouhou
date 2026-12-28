-- 0.96.0 Continue count UI: HUD continues counter (windowed + fullscreen
-- side/overlay layouts, no overlap), pause/gameover/clear/campaign/replay
-- finished cards, save/replay summaries, fresh-run reset, campaign carry,
-- save/resume and replay playback restore, and non-practice absent.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: continue_count (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Scores, Replay, Save = env.M, env.T, env.T.Play, env.T.Scores, env.T.Replay, env.T.Save
local Settings = T.Settings
local UIParent = rawget(_G, "UIParent")
H.eq(T.VERSION, "0.100.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")

local function assertInside(inner, outer, eps, label)
	eps = eps or 1e-6
	H.check(inner.left >= outer.left - eps, label .. ": left inside")
	H.check(inner.right <= outer.right + eps, label .. ": right inside")
	H.check(inner.bottom >= outer.bottom - eps, label .. ": bottom inside")
	H.check(inner.top <= outer.top + eps, label .. ": top inside")
end

local function assertNoOverlap(a, b, eps, label)
	eps = eps or 0.5
	local separated = a.right <= b.left + eps or b.right <= a.left + eps
		or a.top <= b.bottom + eps or b.top <= a.bottom + eps
	H.check(separated, label .. ": rects do not overlap")
end

local HUD_OTHER = {
	"title", "sub", "scoreCaption", "score", "high", "lives", "power",
	"graze", "boss", "spell", "hint1", "hint2", "hint3", "hint4",
	"hintMouse", "controlsCaption", "statusCaption", "hint5", "hint6",
}

local function assertContinuesHud(expectText, label)
	local st = Play._GetLayoutState()
	local h = Play._GetHud()
	local fs = h.continues
	H.check(fs ~= nil, label .. ": continues HUD label exists")
	H.eq(fs:GetText(), expectText, label .. ": continues HUD text")
	H.check(fs:IsShown(), label .. ": continues HUD label shown")
	local r = M.GetScreenRect(fs)
	H.check(r ~= nil and r.height > 0, label .. ": continues HUD rect valid")
	if expectText ~= "" then
		H.check(r.width > 0, label .. ": continues HUD nonzero width")
	end
	assertInside(r, st.hud, 0.5, label .. ": continues HUD inside HUD column")
	assertInside(r, st.frame, 0.5, label .. ": continues HUD inside screen")
	if expectText ~= "" then
		for i = 1, #HUD_OTHER do
			local o = h[HUD_OTHER[i]]
			if o ~= nil and o:IsShown() and o:GetText() ~= "" then
				assertNoOverlap(r, M.GetScreenRect(o), 0.5,
					label .. ": continues HUD vs " .. HUD_OTHER[i])
			end
		end
		if st.fullscreen and st.sideColumns then
			local cw = Play._GetChromeWidgets()
			local fixed = { { "title", cw.title }, { "badge", cw.badge },
				{ "status", cw.status }, { "fps", cw.fps } }
			for i = 1, #fixed do
				local o = fixed[i][2]
				if o ~= nil and o:IsShown() and o:GetText() ~= "" then
					assertNoOverlap(r, M.GetScreenRect(o), 0.5,
						label .. ": continues HUD vs chrome." .. fixed[i][1])
				end
			end
			for key, btn in pairs(cw.buttons or {}) do
				if btn ~= nil and btn:IsShown() then
					assertNoOverlap(r, M.GetScreenRect(btn), 0.5,
						label .. ": continues HUD vs button." .. tostring(key))
				end
			end
		end
	end
	return r
end

local function forceGameOverContinue(label)
	local sim = Play._GetSim()
	H.check(sim ~= nil, label .. ": sim active")
	sim.player.lives = 1
	sim.player.gameOver = true
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "gameover", label .. ": gameover card")
	H.check(Play._GetButtons().continueRun:IsShown(), label .. ": Continue shown")
	H.check(Play.Continue(), label .. ": Continue succeeds")
	H.eq(Play._GetPhase(), "playing", label .. ": playing after Continue")
	return Play._GetSim()
end

local function forceClear(label)
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	combat.godMode = true
	sim.player.invulnerable = 100000
	sim.timeline = {}
	sim.enemies = {}
	sim.bossPresent = false
	sim.bosses = {}
	if sim.pointItems == nil or sim.pointItems == 0 then sim.pointItems = 2 end
	sim.stageResultsFinished = 1
	env.runUntil(function() return Play._GetPhase() ~= "playing" end, 3)
	H.eq(Play._GetPhase(), "clear", label .. ": stage clear card")
end

-- ---------------------------------------------------------- non-practice absent
Settings.SetPractice(false)
Settings.SetCampaign(false)
Settings.SetExtraUnlocked(false)
Scores.Clear()
Replay.Clear(db)
Scores.SetPlayerName("Tester")
M.playerName = "Tester"
M.realmName = "TestRealm"
Play.SetFullscreen(false)
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
H.check(Play.SetStage(1), "select Stage 1 non-practice")
H.check(Play.Open(), "open menu non-practice")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "non-practice run playing")
Play.Render()
assertContinuesHud("", "windowed non-practice fresh")
local sim = Play._GetSim()
sim.player.lives = 1
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "non-practice game over")
H.check(not Play._GetButtons().continueRun:IsShown(), "non-practice hides Continue")
H.check(not Play._GetOverlayDesc():find("Continues used", 1, true),
	"non-practice game over has no Continues used text")
H.check(not Play._GetOverlayDesc():find("Continued", 1, true),
	"non-practice game over has no Continued marker")
Play.Close()

-- ---------------------------------------------------------- windowed HUD + cards
Settings.SetPractice(true)
Settings.SetCampaign(false)
Replay.Clear(db)
H.check(Play.Open(), "open menu practice")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run playing")
sim = Play._GetSim()
H.eq(sim.continues, 0, "fresh practice continues 0")
H.eq(Play.GetContinueCount(), 0, "fresh practice GetContinueCount 0")
Play.Render()
assertContinuesHud("", "windowed fresh practice")
H.check(not Play._GetHud().continues:GetText():find("Continues", 1, true),
	"fresh HUD hides continues label text")
Play.Pause("paused")
H.check(not Play._GetOverlayDesc():find("Continues used", 1, true),
	"pause card at 0 has no Continues used")
Play.Resume()
sim = forceGameOverContinue("windowed first continue")
H.eq(sim.continues, 1, "sim continues 1 after first Continue")
H.eq(Play.GetContinueCount(), 1, "GetContinueCount 1")
assertContinuesHud("Continues 1", "windowed after continue 1")
H.contains(Play._GetHud().sub:GetText(), "Continued", "HUD sub still marks Continued")
Play.Pause("paused")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "pause card includes continue count")
H.contains(Play._GetOverlayDesc(), "Continued", "pause card keeps Continued marker")
Play.Resume()
assertContinuesHud("Continues 1", "windowed after pause resume")
sim = forceGameOverContinue("windowed second continue")
H.eq(sim.continues, 2, "sim continues 2 after second Continue")
H.eq(Play.GetContinueCount(), 2, "GetContinueCount 2")
assertContinuesHud("Continues 2", "windowed after continue 2")
-- Final game over (no third continue): card shows count + disqualification.
sim.player.lives = 1
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "continued final game over")
H.contains(Play._GetOverlayDesc(), "Continues used: 2", "game over card includes continue count")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count",
	"game over card keeps disqualification line")
-- Fresh restart resets the counter and HUD text.
Play.Restart()
H.eq(Play._GetPhase(), "playing", "restarted run playing")
sim = Play._GetSim()
H.eq(sim.continues, 0, "restarted run continues reset 0")
H.eq(Play.GetContinueCount(), 0, "restarted GetContinueCount 0")
Play.Render()
assertContinuesHud("", "windowed after restart")
-- Practice clear card with a continue count.
sim = forceGameOverContinue("practice clear continue")
H.eq(sim.continues, 1, "practice clear continue count 1")
sim.score = 123456
sim.guiScore = 123456
forceClear("practice clear")
H.eq(Play._GetOverlayTitle(), "STAGE 1 PRACTICE CLEAR", "practice clear title")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "practice clear card includes count")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count",
	"practice clear card keeps Continued disqualification")
Play.Close()

-- ---------------------------------------------------------- fullscreen layouts
Settings.SetPractice(true)
Settings.SetCampaign(false)
Replay.Clear(db)
Play.SetFullscreen(false)
H.check(Play.Open(), "open menu fullscreen count")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "fullscreen count run playing")
sim = forceGameOverContinue("fullscreen layout continue")
H.eq(sim.continues, 1, "fullscreen run continues 1")
H.check(Play.SetFullscreen(true), "enable fullscreen")
local sideShapes = {
	{ 1920, 1080, "1920x1080 side" },
	{ 2560, 1440, "2560x1440 side" },
	{ 1366, 768, "1366x768 side" },
	{ 1920, 1200, "1920x1200 side" },
}
for i = 1, #sideShapes do
	local w, h, label = sideShapes[i][1], sideShapes[i][2], sideShapes[i][3]
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	Play.Render()
	local st = Play._GetLayoutState()
	H.eq(st.fullscreen, true, label .. ": fullscreen")
	H.eq(st.sideColumns, true, label .. ": side columns")
	H.eq(st.hudOverlay, false, label .. ": side HUD")
	assertContinuesHud("Continues 1", label)
end
local narrowShapes = {
	{ 1024, 768, "1024x768 overlay" },
	{ 800, 1200, "800x1200 overlay" },
	{ 1000, 1000, "1000x1000 overlay" },
}
for i = 1, #narrowShapes do
	local w, h, label = narrowShapes[i][1], narrowShapes[i][2], narrowShapes[i][3]
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	Play.Render()
	local st = Play._GetLayoutState()
	H.eq(st.fullscreen, true, label .. ": fullscreen")
	H.eq(st.hudOverlay, true, label .. ": overlay HUD")
	assertContinuesHud("Continues 1", label)
end
UIParent:SetSize(1600, 900)
M.SendEvent("DISPLAY_SIZE_CHANGED")
Play.SetFullscreen(false)
Play.Render()
H.eq(Play.IsFullscreen(), false, "fullscreen off restores windowed")
assertContinuesHud("Continues 1", "windowed after fullscreen restore")
Play.Close()

-- ---------------------------------------------------------- replay description + playback
Settings.SetPractice(true)
Settings.SetCampaign(false)
Replay.Clear(db)
H.check(Play.Open(), "open menu replay count")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "replay count run playing")
sim = forceGameOverContinue("replay count continue")
H.eq(sim.continues, 1, "replay count run continues 1")
for _ = 1, 5 do env.step(1 / 60) end
local finalTick = sim.tick
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "continued replay run closed")
local rec = Replay.GetLatest(db)
H.check(rec ~= nil and rec.continues == 1, "replay record stores one continue")
H.contains(Replay.Describe(rec), "Continues used: 1", "Replay.Describe includes continue count")
H.contains(Replay.Describe(rec), "(Continued)", "Replay.Describe keeps Continued marker")
H.contains(Play.DescribeReplay(rec), "Continues used: 1", "Play.DescribeReplay includes continue count")
H.check(Play.OpenReplays(), "open replays panel")
local rb = Play._GetReplayButtons()
H.contains(rb.desc:GetText(), "Continues used: 1", "replay panel listing includes continue count")
H.contains(rb.desc:GetText(), "(Continued)", "replay panel listing keeps Continued marker")
Play.CloseReplays()
Play.Close()
-- Natural-death continued practice run so deterministic input playback
-- reproduces the game-over tick and auto-continues.
Settings.SetPractice(true)
Settings.SetCampaign(false)
Replay.Clear(db)
H.check(Play.Open(), "open menu natural replay count")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "natural replay count run playing")
sim = Play._GetSim()
local naturalOver = false
for _ = 1, 12000 do
	env.step(1 / 60)
	if Play._GetPhase() == "gameover" and sim.player.gameOver then naturalOver = true; break end
	if Play._GetPhase() ~= "playing" then break end
end
H.check(naturalOver, "natural death reached for count replay")
H.check(Play.Continue(), "natural death Continue for count replay")
H.eq(Play._GetPhase(), "playing", "natural continue playing")
sim = Play._GetSim()
H.eq(sim.continues, 1, "natural continue count 1")
assertContinuesHud("Continues 1", "natural continue HUD count")
for _ = 1, 20 do env.step(1 / 60) end
local naturalFinalTick = sim.tick
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "natural continued replay committed")
rec = Replay.GetLatest(db)
H.check(rec ~= nil and rec.continues == 1, "natural replay record stores one continue")
-- Start replay: fresh playback starts at 0, auto-continues at recorded death.
H.check(Play.Open(), "reopen for replay playback")
H.check(Play.StartReplay(rec), "start continued replay")
H.eq(Play._GetPhase(), "playing", "replay playing")
local psim = Play._GetSim()
H.eq(psim.continues, 0, "replay playback starts at continues 0")
Play.Render()
assertContinuesHud("", "replay playback before auto-continue")
local sawHudCount = false
local sawSimContinue = false
for _ = 1, naturalFinalTick + 1 do
	env.step(1 / 60)
	if (tonumber(psim.continues) or 0) > 0 then
		sawSimContinue = true
		if Play._GetHud().continues:GetText() == "Continues 1" then sawHudCount = true end
	end
	if Play._GetPhase() ~= "playing" then break end
end
H.check(sawSimContinue, "replay auto-continued")
H.check(sawHudCount, "replay HUD updates continue count after auto-continue")
H.eq(psim.continues, 1, "replay playback restores continue count 1")
H.eq(Play._GetPhase(), "menu", "continued replay finished to menu")
H.eq(Play._GetOverlayTitle(), "REPLAY FINISHED", "replay finished card")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "replay finished card includes continue count")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count",
	"replay finished card keeps Continued disqualification")
local rr = Play._GetReplayResult()
H.check(rr ~= nil and rr.continues == 1, "replay result carries continue count")
Play.Close()

-- ---------------------------------------------------------- save / resume restore
Settings.SetPractice(false)
Settings.SetCampaign(false)
Replay.Clear(db)
H.check(Play.SetStage(2), "select Stage 2 for save count")
H.check(Play.Open(), "open menu for save count")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "save count run playing")
sim = Play._GetSim()
env.step(1 / 60)
sim.continues = 1
local snap = Save.Capture(sim, {
	stage = 2, difficulty = 1, character = 0, shot = 0, seed = 4660, reason = "checkpoint",
})
H.check(snap ~= nil and snap.continues == 1, "save captures continues count 1")
local validated = Save.Validate(snap, function(id) return id >= 1 and id <= 7 end)
H.check(validated ~= nil, "continued save validates")
H.contains(Play.DescribeSave(validated), "Continues used: 1", "save summary line includes continue count")
H.contains(Play.SummarizeSave(validated), "Continues used: 1", "summarize save includes continue count")
Play.Pause("paused")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "pause card of restored-count sim includes count")
Play._GetButtons().closeFooter:Click()
db.play.save = validated
Play.Open()
H.check(Play._GetButtons().continue:IsShown(), "continued save resumable")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "continued save resumed")
sim = Play._GetSim()
H.eq(sim.continues, 1, "resumed sim restores continues 1")
H.eq(Play.GetContinueCount(), 1, "resumed run GetContinueCount 1")
Play.Render()
assertContinuesHud("Continues 1", "resumed save HUD count")
Play.Close()

-- ---------------------------------------------------------- campaign + practice carry
Settings.SetPractice(true)
Settings.SetCampaign(false)
H.check(Play.SetMode("campaign"), "select campaign for practice carry")
Settings.SetPractice(true)
Replay.Clear(db)
H.check(Play.Open(), "open menu campaign practice carry")
Play.RefreshMenu()
H.eq(Play.GetMode(), "campaign", "campaign mode with practice")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign practice run playing")
sim = forceGameOverContinue("campaign carry continue")
H.eq(sim.continues, 1, "campaign practice continue counted")
assertContinuesHud("Continues 1", "campaign practice after continue")
sim.score = 50000
sim.guiScore = 50000
forceClear("campaign practice stage 1")
H.eq(Play._GetOverlayTitle(), "CAMPAIGN STAGE 1 PRACTICE CLEAR", "campaign practice clear title")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "campaign transition card includes count")
H.contains(Play._GetOverlayDesc(), "Continued - score does not count",
	"campaign transition card keeps Continued marker")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign advanced to Stage 2")
H.eq(Play.GetStage(), 2, "carried campaign at Stage 2")
sim = Play._GetSim()
H.eq(sim.continues, 1, "campaign carries continues across stages")
assertContinuesHud("Continues 1", "campaign Stage 2 carried count")
Play.Pause("paused")
H.contains(Play._GetOverlayDesc(), "Continues used: 1", "campaign Stage 2 pause card includes count")
Play.Close()
Settings.SetPractice(false)
Settings.SetCampaign(false)

H.assertSerializable(db, "DB plain after continue count tests")
H.finish("continue_count")
