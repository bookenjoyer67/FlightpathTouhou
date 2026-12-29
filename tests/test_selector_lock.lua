-- 1.1.0: character/shot/difficulty selector lock during active/paused runs.
-- Selectors work normally on the menu and after stage end, but while a run
-- is playing or paused widget clicks and direct selection APIs cannot change
-- the active run's selection or make panel visuals diverge from the live sim.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: selector_lock (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
H.eq(T.VERSION, "1.1.2", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu auto-shows at login")

-- ------------------------------------------------------------ menu works normally
local b = Play._GetButtons()
H.eq(Play._GetPhase(), "menu", "menu phase")
H.eq(Play.AreSelectorsLocked(), false, "selectors unlocked on menu")
H.check(b.shotPrev.enabled and b.shotNext.enabled, "shot selectors enabled on menu")
H.check(b.diffPrev.enabled and b.diffNext.enabled, "difficulty selectors enabled on menu")
H.check(b.stagePrev.enabled and b.stageNext.enabled, "stage selectors enabled on menu")
H.check(b.practice.enabled and b.mode.enabled, "practice/mode enabled on menu")
Play.SetShotName("ReimuA")
Play.SetDifficulty("Normal")
b = Play._GetButtons()
b.shotNext:Click() -- ReimuA -> ReimuB
H.eq(Play.GetShotName(), "ReimuB", "menu shot selector works")
b.shotNext:Click() -- ReimuB -> MarisaA
b.shotNext:Click() -- MarisaA -> MarisaB
b.shotPrev:Click() -- MarisaB -> MarisaA
b.diffNext:Click() -- Normal -> Hard
H.eq(Play.GetShotName(), "MarisaA", "menu selection MarisaA")
H.eq(Play.GetDifficulty(), 2, "menu difficulty Hard")
H.eq(Play._GetShotLabel(), "MarisaA", "menu shot label updated")
H.eq(Play._GetDifficultyLabel(), "Hard", "menu difficulty label updated")
local charUI = Play._GetCharUI()
H.eq(charUI.shot:GetText(), "MarisaA", "menu character card shot updated")
H.eq(charUI.name:GetText(), "MARISA", "menu character card name updated")
H.eq(db.play.character, 1, "menu character persisted")
H.eq(db.play.shot, 0, "menu shot persisted")
H.eq(db.play.difficulty, 2, "menu difficulty persisted")
local portraitPathBefore = charUI.portrait.path
H.check(portraitPathBefore ~= nil and portraitPathBefore:find("face_chara_m_a", 1, true) ~= nil,
	"menu Marisa face portrait selected")

-- ------------------------------------------------------ locked while playing
b = Play._GetButtons()
b.resume:Click()
H.eq(Play._GetPhase(), "playing", "run starts")
H.check(Play._GetSim() ~= nil, "sim active")
local sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(Play.AreSelectorsLocked(), true, "selectors locked while playing")
H.check(not b.shotPrev.enabled and not b.shotNext.enabled, "shot selectors disabled while playing")
H.check(not b.diffPrev.enabled and not b.diffNext.enabled, "difficulty selectors disabled while playing")
H.check(not b.stagePrev.enabled and not b.stageNext.enabled, "stage selectors disabled while playing")
H.check(not b.practice.enabled and not b.mode.enabled, "practice/mode disabled while playing")
H.eq(sim.character, 1, "sim character Marisa")
H.eq(sim.shotType, 0, "sim shotType A")
H.eq(sim.difficulty, 2, "sim difficulty Hard")
H.eq(combat.shotKey, 2, "combat shot key MarisaA")
H.eq(Play.GetShotName(), "MarisaA", "selected shot MarisaA")
H.eq(Play.GetDifficultyName(), "Hard", "selected difficulty Hard")
local hudSub = Play._GetHud().sub:GetText()
H.eq(hudSub, "Hard  -  MarisaA", "HUD tag matches live run")
H.eq(charUI.shot:GetText(), "MarisaA", "character card shot matches live run")
H.eq(charUI.name:GetText(), "MARISA", "character card name matches live run")
H.eq(charUI.fullName:GetText(), "Marisa Kirisame", "character card full name")
H.eq(charUI.shotDesc:GetText(), "Magic Missiles", "character card shot description")
H.contains(charUI.diff:GetText(), "Hard difficulty", "character card difficulty")
H.eq(charUI.portrait.path, portraitPathBefore, "character portrait path")
local cardSnapshot = {
	shot = charUI.shot:GetText(), name = charUI.name:GetText(),
	desc = charUI.shotDesc:GetText(), diff = charUI.diff:GetText(),
	bomb = charUI.bomb:GetText(), portrait = charUI.portrait.path,
}

local function assertUnchanged(label)
	H.eq(sim.character, 1, label .. ": sim character unchanged")
	H.eq(sim.shotType, 0, label .. ": sim shot unchanged")
	H.eq(sim.difficulty, 2, label .. ": sim difficulty unchanged")
	H.eq(combat.shotKey, 2, label .. ": combat shot key unchanged")
	H.eq(Play.GetShotName(), "MarisaA", label .. ": selected shot unchanged")
	H.eq(Play.GetDifficulty(), 2, label .. ": selected difficulty unchanged")
	H.eq(Play.GetShotName(), Play.GetShotName(), label .. ": shot readable")
	H.eq(Play._GetShotLabel(), "MarisaA", label .. ": menu shot label unchanged")
	H.eq(Play._GetDifficultyLabel(), "Hard", label .. ": menu difficulty label unchanged")
	H.eq(Play._GetHud().sub:GetText(), hudSub, label .. ": HUD tag unchanged")
	H.eq(charUI.shot:GetText(), cardSnapshot.shot, label .. ": card shot unchanged")
	H.eq(charUI.name:GetText(), cardSnapshot.name, label .. ": card name unchanged")
	H.eq(charUI.shotDesc:GetText(), cardSnapshot.desc, label .. ": card shot desc unchanged")
	H.eq(charUI.diff:GetText(), cardSnapshot.diff, label .. ": card difficulty unchanged")
	H.eq(charUI.bomb:GetText(), cardSnapshot.bomb, label .. ": card bomb unchanged")
	H.eq(charUI.portrait.path, cardSnapshot.portrait, label .. ": portrait unchanged")
	H.eq(db.play.character, 1, label .. ": persisted character unchanged")
	H.eq(db.play.shot, 0, label .. ": persisted shot unchanged")
	H.eq(db.play.difficulty, 2, label .. ": persisted difficulty unchanged")
end

b.shotNext:Click()
b.shotPrev:Click()
b.diffNext:Click()
b.diffPrev:Click()
b.stageNext:Click()
b.stagePrev:Click()
assertUnchanged("disabled playing clicks")
H.eq(Play._GetStageId(), 1, "stage unchanged while playing")

H.check(not Play.SetCharacter(0), "SetCharacter refused while playing")
H.check(not Play.SetShotType(1), "SetShotType refused while playing")
H.check(not Play.SetShotName("ReimuB"), "SetShotName refused while playing")
H.check(not Play.SetDifficulty("Easy"), "SetDifficulty refused while playing")
assertUnchanged("playing API calls")

-- ------------------------------------------------------ locked while paused
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused")
b = Play._GetButtons()
H.check(Play.AreSelectorsLocked(), "selectors locked while paused")
H.check(not b.shotPrev.enabled and not b.shotNext.enabled, "shot selectors disabled on pause card")
H.check(not b.diffPrev.enabled and not b.diffNext.enabled, "difficulty selectors disabled on pause card")
H.check(not b.stagePrev.enabled and not b.stageNext.enabled, "stage selectors disabled on pause card")
H.check(not b.practice.enabled and not b.mode.enabled, "practice/mode disabled on pause card")
H.contains(Play._GetOverlayDesc(), "Hard", "pause card shows active difficulty")
H.contains(Play._GetOverlayDesc(), "MarisaA", "pause card shows active shot")
assertUnchanged("paused initial")

b.shotNext:Click()
b.shotPrev:Click()
b.diffNext:Click()
b.diffPrev:Click()
b.stageNext:Click()
assertUnchanged("disabled paused clicks")
H.eq(Play._GetStageId(), 1, "stage unchanged while paused")
H.check(not Play.SetCharacter(0), "SetCharacter refused while paused")
H.check(not Play.SetShotType(1), "SetShotType refused while paused")
H.check(not Play.SetShotName("ReimuB"), "SetShotName refused while paused")
H.check(not Play.SetDifficulty("Easy"), "SetDifficulty refused while paused")
assertUnchanged("paused API calls")
Play.Render()
assertUnchanged("paused render")

-- Resume still locked; closing to menu unlocks and the next run uses the
-- newly selected character/shot/difficulty.
Play.Resume()
H.eq(Play._GetPhase(), "playing", "resumed")
H.check(Play.AreSelectorsLocked(), "still locked after resume")
assertUnchanged("after resume")
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed")
H.check(Play.Open(), "reopen menu")
H.eq(Play._GetPhase(), "menu", "menu phase")
b = Play._GetButtons()
H.eq(Play.AreSelectorsLocked(), false, "selectors unlocked in menu")
H.check(b.shotPrev.enabled and b.shotNext.enabled, "shot selectors re-enabled in menu")
H.check(b.diffPrev.enabled and b.diffNext.enabled, "difficulty selectors re-enabled in menu")
H.check(b.stagePrev.enabled and b.stageNext.enabled, "stage selectors re-enabled in menu")
b.shotNext:Click() -- MarisaA -> MarisaB
b.diffPrev:Click() -- Hard -> Normal
H.eq(Play.GetShotName(), "MarisaB", "menu selection changes after run")
H.eq(Play.GetDifficulty(), 1, "menu difficulty changes after run")
H.eq(charUI.shot:GetText(), "MarisaB", "menu character card follows new selection")
H.eq(db.play.shot, 1, "menu shot persisted after unlock")
H.eq(db.play.difficulty, 1, "menu difficulty persisted after unlock")
b.resume:Click()
H.eq(Play._GetPhase(), "playing", "next run starts")
sim, combat = Play._GetSim(), Play._GetCombat()
H.eq(sim.character, 1, "next run character Marisa")
H.eq(sim.shotType, 1, "next run shot B")
H.eq(sim.difficulty, 1, "next run difficulty Normal")
H.eq(combat.shotKey, 3, "next run combat shot key MarisaB")
H.eq(Play._GetHud().sub:GetText(), "Normal  -  MarisaB", "next run HUD tag")

-- ------------------------------------------------------ unlocked after stage end
-- A cleared run shows the clear card; selectors are enabled for the next run
-- and its Restart uses the new selection.
combat.godMode = true
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "stage clear card")
H.eq(Play.AreSelectorsLocked(), false, "selectors unlocked after stage end")
b = Play._GetButtons()
H.check(b.shotPrev.enabled and b.shotNext.enabled, "shot selectors enabled on clear card")
H.check(b.diffPrev.enabled and b.diffNext.enabled, "difficulty selectors enabled on clear card")
local clearShot = Play.GetShotName()
b.shotNext:Click()
H.check(Play.GetShotName() ~= clearShot, "clear card selector changes next-run shot")
H.eq(Play.GetShotName(), "ReimuA", "MarisaB next cycles to ReimuA on clear card")
b.diffPrev:Click()
H.eq(Play.GetDifficulty(), 0, "clear card difficulty changes next-run")
H.eq(charUI.shot:GetText(), Play.GetShotName(), "clear card character panel follows next-run selection")
Play._GetButtons().resume:Click() -- Play Again -> Restart
H.eq(Play._GetPhase(), "playing", "restart after clear")
H.eq(Play._GetSim().character, 0, "restarted run character from clear-card selection")
H.eq(Play._GetSim().shotType, 0, "restarted run shot from clear-card selection")
H.eq(Play._GetSim().difficulty, 0, "restarted run difficulty from clear-card selection")
H.check(Play.AreSelectorsLocked(), "new run locked again")

-- Windowed layout metrics are untouched by selector locking.
Play.Close()
H.check(Play.Open(), "reopen menu after clear test")
local st = Play._GetLayoutState()
H.eq(st.fullscreen, false, "windowed mode")
H.near(st.frame.width, 984, 0.01, "windowed frame width unchanged")
H.near(st.playfield.width, 576, 0.01, "windowed playfield width unchanged")
H.near(st.playfield.height, 672, 0.01, "windowed playfield height unchanged")
H.near(st.hud.left, 968, 0.01, "windowed HUD left unchanged")

H.assertSerializable(db, "final DB plain")
H.finish("selector_lock")
