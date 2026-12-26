-- 0.26.0 Phase F3 slice: stage-start run save/restore (plain-data validation,
-- version migration, Resume Run card, stage quirks, periodic checkpoints,
-- landing save) and persisted settings (music/SFX toggles, auto-open/close,
-- keyboard remapping with validation, settings panel, commands).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: save_settings (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Flight = env.M, env.T, env.T.Play, env.T.Flight
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl
local Save, Settings = T.Save, T.Settings
H.eq(T.VERSION, "0.43.0", "addon version")
H.check(Save ~= nil and Settings ~= nil, "save and settings modules loaded")

-- ---------------------------------------------------------- pure validation
do
	local function stageExists(id) return id >= 1 and id <= 7 end
	local base = {
		version = 1, stage = 2, difficulty = 2, character = 1, shot = 1,
		seed = 4660, score = 123450, lives = 2, bombs = 1, power = 96,
		tick = 321, savedAt = 1790000000, reason = "pause",
	}
	local ok = Save.Validate(base, stageExists)
	H.check(ok ~= nil, "valid v1 save accepted")
	H.eq(ok.stage, 2, "validated stage")
	H.eq(ok.score, 123450, "validated score")
	H.assertSerializable(ok, "validated save")

	-- Version 0 migration with shotType alias and defaulted optional fields.
	local legacy = Save.Validate({
		stage = 3, difficulty = 0, character = 1, shotType = 1,
		seed = 7, score = 500, lives = 4, bombs = 2, power = 120,
	}, stageExists)
	H.check(legacy ~= nil, "version 0 legacy save migrates")
	H.eq(legacy.version, 1, "migrated version 1")
	H.eq(legacy.shot, 1, "migrated shotType alias")
	H.eq(legacy.reason, "migrated", "migrated reason")
	H.eq(legacy.tick, 0, "migrated default tick")

	-- Incompatible/corrupt saves are rejected.
	local bads = {
		{ "future version", { version = 99, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "missing stage", { version = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "stage not in pack", { version = 1, stage = 99, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "bad difficulty", { version = 1, stage = 1, difficulty = 9, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "bad character", { version = 1, stage = 1, difficulty = 1, character = 2, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "bad shot", { version = 1, stage = 1, difficulty = 1, character = 0, shot = -1, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "bad seed", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 70000, score = 0, lives = 3, bombs = 3, power = 0 } },
		{ "bad score type", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = "lots", lives = 3, bombs = 3, power = 0 } },
		{ "negative score", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = -5, lives = 3, bombs = 3, power = 0 } },
		{ "bad lives", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 0, bombs = 3, power = 0 } },
		{ "bad bombs", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 99, power = 0 } },
		{ "bad power", { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 200 } },
	}
	for _, case in ipairs(bads) do
		H.eq(Save.Validate(case[2], stageExists), nil, "reject " .. case[1])
	end
	H.eq(Save.Validate("nope", stageExists), nil, "reject non-table save")
	local fnSave = { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0, extra = function() end }
	H.eq(Save.Validate(fnSave, stageExists), nil, "reject function field")
	local mtSave = setmetatable({ version = 1, stage = 1 }, { __index = {} })
	H.eq(Save.Validate(mtSave, stageExists), nil, "reject metatable")
	local cyc = { version = 1, stage = 1, difficulty = 1, character = 0, shot = 0, seed = 1, score = 0, lives = 3, bombs = 3, power = 0 }
	cyc.self = cyc
	H.eq(Save.Validate(cyc, stageExists), nil, "reject cycle")

	-- Invalid save in SavedVariables is discarded on read and never kept.
	local db = { play = { save = { version = 1, stage = 99 } } }
	H.eq(Save.Read(db, stageExists), nil, "invalid saved run discarded")
	H.eq(db.play.save, nil, "discarded save removed from SavedVariables")
end

-- ------------------------------------------------ save lifecycle and UI
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu shown at login")
local buttons = Play._GetButtons()
H.check(buttons.continue ~= nil, "Resume Run button exists")
H.check(not buttons.continue:IsShown(), "Resume Run hidden without a save")
H.eq(buttons.resume.label:GetText(), "Start Stage 1", "Start label unchanged without save")
H.eq(Play._GetSave(), nil, "no save on fresh boot")

-- Stage 2 fresh start: source practice-start power quirk 64, save captured.
H.check(Play.SetStage(2), "select stage 2")
H.check(Play.Open(), "open stage 2 menu")
buttons = Play._GetButtons()
H.eq(buttons.resume.label:GetText(), "Start Stage 2", "Start Stage 2 label")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "stage 2 playing")
local sim = Play._GetSim()
local combat = Play._GetCombat()
H.eq(sim.stageId, 2, "stage 2 sim")
H.eq(sim.power, 64, "stage 2 starts at 64 power")
local rng0 = sim.rngSeed
local saved = rawget(_G, "FlightpathTouhouDB").play.save
H.check(saved ~= nil, "stage start captured a save")
H.eq(saved.version, 2, "save version 2 (mid-stage checkpoint)")
H.eq(saved.stage, 2, "save stage 2")
H.eq(saved.difficulty, 1, "save difficulty Normal")
H.eq(saved.character, 0, "save character Reimu")
H.eq(saved.shot, 0, "save shot A")
H.eq(saved.power, 64, "save stage-start power 64")
H.eq(saved.lives, 3, "save starting lives 3")
H.eq(saved.bombs, 3, "save starting bombs 3")
H.eq(saved.score, 0, "save starting score 0")
H.eq(saved.reason, "start", "save reason start")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB after start save")

-- Progress snapshot on pause and close; close card preserves the save.
sim.score = 123450
sim.guiScore = 123450
sim.player.lives = 2
sim.player.bombs = 1
sim.power = 96
sim.playerPower = 96
Play.Pause("paused")
buttons = Play._GetButtons()
H.check(not buttons.continue:IsShown(), "Resume Run hidden on pause card")
saved = rawget(_G, "FlightpathTouhouDB").play.save
H.eq(saved.score, 123450, "pause snapshot score")
H.eq(saved.lives, 2, "pause snapshot lives")
H.eq(saved.bombs, 1, "pause snapshot bombs")
H.eq(saved.power, 96, "pause snapshot power")
H.eq(saved.reason, "pause", "pause snapshot reason")
buttons.closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "closed after pause")
saved = rawget(_G, "FlightpathTouhouDB").play.save
H.check(saved ~= nil, "close keeps the save")
H.eq(saved.reason, "close", "close snapshot reason")
H.eq(saved.score, 123450, "close snapshot keeps score")

-- Switch the menu stage to 1 while hidden: Resume Run still points at the
-- saved Stage 2 run and restores the saved selection and snapshot.
H.check(Play.SetStage(1), "select stage 1 while hidden")
H.check(Play.Open(), "open stage 1 menu")
buttons = Play._GetButtons()
H.check(buttons.continue:IsShown(), "Resume Run shown when a compatible save exists")
H.eq(buttons.continue.label:GetText(), "Resume Run", "Resume Run label")
H.eq(Play._GetOverlayTitle(), "STAGE 1  -  MYSTIC FLIER", "menu title still follows selected stage")
local desc = Play._GetOverlayDesc()
H.contains(desc, "Saved run: Stage 2  -  Normal  -  ReimuA", "menu shows saved stage/difficulty/shot")
H.contains(desc, "123,450", "menu shows saved score")
H.contains(desc, "Lives 2", "menu shows saved lives")
H.contains(desc, "Bombs 1", "menu shows saved bombs")
H.contains(desc, "Power 96", "menu shows saved power")
H.contains(Play._GetStatusText(), "Resume Run", "footer mentions Resume Run")
buttons.continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run starts playing")
H.eq(Play.GetStage(), 2, "Resume Run switches to saved stage")
H.eq(rawget(_G, "FlightpathTouhouDB").play.stage, 2, "saved stage selection persisted")
sim = Play._GetSim()
combat = Play._GetCombat()
H.eq(sim.timelineTime, 0, "resumed tick-0 checkpoint restores timeline 0")
H.eq(sim.tick, 0, "resumed tick-0 checkpoint restores tick 0")
H.eq(sim.stageId, 2, "resumed stage 2")
H.eq(sim.difficulty, 1, "resumed difficulty Normal")
H.eq(sim.score, 123450, "resumed score snapshot")
H.eq(sim.guiScore, 123450, "resumed guiScore snapshot")
H.eq(sim.player.lives, 2, "resumed lives snapshot")
H.eq(sim.player.bombs, 1, "resumed bombs snapshot")
H.eq(combat.startBombs, 3, "mid-stage checkpoint preserves respawn bombs")
H.eq(sim.power, 96, "resumed power snapshot")
H.eq(sim.playerPower, 96, "resumed playerPower snapshot")
H.eq(sim.rngSeed, rng0, "resumed run reuses the saved stage-start RNG seed")
H.eq(rawget(_G, "FlightpathTouhouDB").play.save.reason, "resume", "resume refreshes save reason")
H.check(Play._IsCapturing(), "resumed run captures keyboard")

-- Stage 3 fresh start uses source power 128 and overwrites the save.
Play.Close()
H.check(Play.SetStage(3), "select stage 3")
Play.Open()
buttons = Play._GetButtons()
H.eq(buttons.resume.label:GetText(), "Start Stage 3", "Start label fresh stage 3")
buttons.resume:Click()
sim = Play._GetSim()
H.eq(sim.stageId, 3, "stage 3 sim")
H.eq(sim.power, 128, "stage 3 starts at 128 power")
saved = rawget(_G, "FlightpathTouhouDB").play.save
H.eq(saved.stage, 3, "stage 3 fresh save")
H.eq(saved.power, 128, "stage 3 save power 128")

-- Stage 7 forces Extra difficulty and Extra lives index on both fresh start
-- and Resume Run; saved resources are applied (Extra unlocked here).
Play.Close()
H.check(Play.SetExtraUnlocked(true), "unlock Extra for Stage 7 checks")
H.check(Play.SetStage(7), "select stage 7")
Play.Open()
H.eq(Play._GetDifficultyLabel(), "Extra", "stage 7 label Extra")
Play._GetButtons().resume:Click()
sim = Play._GetSim()
H.eq(sim.stageId, 7, "stage 7 sim")
H.eq(sim.difficulty, 4, "stage 7 fresh forces Extra")
H.eq(sim.livesEarned, 4, "stage 7 Extra lives index 4")
saved = rawget(_G, "FlightpathTouhouDB").play.save
H.eq(saved.stage, 7, "stage 7 save")
sim.score = 5000
sim.guiScore = 5000
sim.player.lives = 2
sim.player.bombs = 1
sim.power = 77
sim.playerPower = 77
Play.Pause("paused")
Play.Close()
Play.Open()
buttons = Play._GetButtons()
H.check(buttons.continue:IsShown(), "Stage 7 resume button visible")
H.contains(Play._GetOverlayDesc(), "Stage 7  -  Extra", "Stage 7 menu shows Extra saved run")
buttons.continue:Click()
sim = Play._GetSim()
H.eq(sim.difficulty, 4, "resumed stage 7 stays Extra")
H.eq(sim.livesEarned, 4, "resumed Extra lives index 4")
H.eq(sim.player.lives, 2, "resumed stage 7 lives")
H.eq(sim.player.bombs, 1, "resumed stage 7 bombs")
H.eq(sim.power, 77, "resumed stage 7 power")
H.eq(sim.score, 5000, "resumed stage 7 score")

-- Game over and stage clear finish the run and clear the resume save.
Play.Close()
H.check(Play.SetStage(1), "select stage 1")
Play.Open()
Play._GetButtons().resume:Click()
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
H.check(rawget(_G, "FlightpathTouhouDB").play.save ~= nil, "run has a save before game over")
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "game over detected")
H.eq(rawget(_G, "FlightpathTouhouDB").play.save, nil, "game over clears save")
Play.Close()
Play.Open()
H.check(not Play._GetButtons().continue:IsShown(), "Resume Run hidden after game over")

-- Clear path: empty timeline/enemies for 30 ticks clears the save.
Play._GetButtons().resume:Click()
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
H.check(rawget(_G, "FlightpathTouhouDB").play.save ~= nil, "run has a save before clear")
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "stage clear detected")
H.eq(rawget(_G, "FlightpathTouhouDB").play.save, nil, "stage clear clears save")
Play.Close()

-- Periodic checkpoint every 300 ticks while playing.
Play.SetStage(1)
Play.Open()
Play._GetButtons().resume:Click()
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
sim.score = 777
sim.guiScore = 777
local checkpointed = false
for _ = 1, 340 do
	env.step(1 / 60)
	local sv = rawget(_G, "FlightpathTouhouDB").play.save
	if sv and sv.tick >= 300 then
		checkpointed = true
		H.eq(sv.reason, "checkpoint", "periodic save reason")
		H.eq(sv.tick, 300, "periodic checkpoint tick")
		H.eq(sv.score, sim.score, "periodic checkpoint score snapshot")
		H.eq(sv.lives, sim.player.lives, "periodic checkpoint lives snapshot")
		H.eq(sv.bombs, sim.player.bombs, "periodic checkpoint bombs snapshot")
		H.eq(sv.power, sim.power, "periodic checkpoint power snapshot")
		H.check(type(sv.seed) == "number" and sv.seed >= 0 and sv.seed <= 65535, "periodic save has seed")
		break
	end
end
H.check(checkpointed, "periodic checkpoint written by tick 300")
Play.Close()

-- Flight landing with autoClose on saves the run and closes the window.
env.command("/fpttouhou autoclose on")
env.command("/fpttouhou debug taxi on")
H.check(env.runUntil(function() return Flight.IsFlightActive() and Play.IsShown() and Play._GetPhase() == "menu" end, 3),
	"debug taxi opens menu")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing on taxi flight")
sim = Play._GetSim()
sim.score = 24680
sim.guiScore = 24680
sim.player.lives = 2
sim.player.bombs = 2
sim.power = 80
sim.playerPower = 80
env.command("/fpttouhou debug taxi off")
H.check(env.runUntil(function() return not Flight.IsFlightActive() and not Play.IsShown() end, 3),
	"landing closes and saves the run")
saved = rawget(_G, "FlightpathTouhouDB").play.save
H.check(saved ~= nil, "landing leaves a resume save")
H.eq(saved.reason, "landing", "landing save reason")
H.eq(saved.score, 24680, "landing save score")
H.eq(saved.lives, 2, "landing save lives")
H.eq(saved.bombs, 2, "landing save bombs")
H.eq(saved.power, 80, "landing save power")
H.check(H.findMessage(env, "Flight ended - Stage 1 closed; run saved") ~= nil, "landing chat mentions saved run")
env.command("/fpttouhou debug taxi auto")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB after landing save")

-- ------------------------------------------------------------ settings UI
-- Fresh boot for settings defaults/gating/key remapping.
local env2 = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M2, T2, Play2 = env2.M, env2.T, env2.T.Play
local S2 = T2.Settings
H.eq(S2.GetBool("music"), true, "music defaults on")
H.eq(S2.GetBool("sfx"), true, "sfx defaults on")
H.eq(S2.GetBool("autoOpen"), true, "autoOpen defaults on")
H.eq(S2.GetBool("autoClose"), true, "autoClose defaults on")
H.eq(S2.GetKey("shoot"), "Z", "default shoot key Z")
H.eq(S2.GetKey("bomb"), "X", "default bomb key X")
H.eq(S2.GetKey("focus"), "LSHIFT", "default focus key LSHIFT")
H.eq(S2.GetKey("pause"), "P", "default pause key P")

local sb2 = Play2._GetSettingsButtons()
H.check(sb2.footer ~= nil, "footer settings button exists")
H.check(not Play2.IsSettingsOpen(), "settings panel starts hidden")
sb2.footer:Click()
H.check(Play2.IsSettingsOpen(), "footer Settings opens the panel")
H.eq(sb2.music.label:GetText(), "Music: On", "music toggle label")
sb2.music:Click()
H.eq(S2.GetBool("music"), false, "music toggled off")
H.eq(sb2.music.label:GetText(), "Music: Off", "music toggle label off")
sb2.sfx:Click()
H.eq(S2.GetBool("sfx"), false, "sfx toggled off")
sb2.autoOpen:Click()
H.eq(S2.GetBool("autoOpen"), false, "autoOpen toggled off from settings")
H.eq(T2.Flight.Settings().autoOpen, false, "flight sees autoOpen off")
sb2.autoClose:Click()
H.eq(T2.Flight.Settings().autoClose, false, "flight sees autoClose off")
sb2.music:Click()
sb2.sfx:Click()
sb2.autoOpen:Click()
sb2.autoClose:Click()
H.eq(S2.GetBool("music"), true, "music toggled back on")
H.eq(S2.GetBool("sfx"), true, "sfx toggled back on")
H.eq(S2.GetBool("autoOpen"), true, "autoOpen toggled back on")
H.eq(S2.GetBool("autoClose"), true, "autoClose toggled back on")
sb2.back:Click()
H.check(not Play2.IsSettingsOpen(), "Back closes settings panel")
H.check(Play2._GetPhase() == "menu", "still in menu after closing settings")

-- Music off: starting/resuming a run does not call PlayMusic; music on starts.
S2.SetBool("music", false)
local playsBefore = #M2.music.plays
Play2._GetButtons().resume:Click()
H.eq(Play2._GetPhase(), "playing", "playing with music off")
env2.step(1 / 60)
H.eq(M2.music.playing, nil, "no music while music setting is off")
H.eq(#M2.music.plays, playsBefore, "PlayMusic not called while music off")
Play2.Pause("paused")
H.eq(Play2._GetPhase(), "paused", "paused for settings")
-- Footer Settings while paused opens the panel without capturing keys.
Play2._GetSettingsButtons().footer:Click()
H.check(Play2.IsSettingsOpen(), "settings panel opens from pause")
H.check(not Play2._IsCapturing(), "keyboard released while settings open")
Play2._GetSettingsButtons().music:Click()
H.eq(S2.GetBool("music"), true, "music back on via panel")
Play2._GetSettingsButtons().back:Click()
Play2._GetButtons().resume:Click()
H.eq(Play2._GetPhase(), "playing", "resumed after settings")
H.check(M2.music.playing ~= nil, "music starts when setting is on")
H.check(#M2.music.plays > playsBefore, "PlayMusic called after enabling music")

-- SFX toggle gates PlaySoundFile.
local sim2 = Play2._GetSim()
Play2._GetCombat().godMode = true
sim2.player.state = T2.Combat.PLAYER_STATE_ALIVE
sim2.player.bulletGracePeriod = 0
env2.step(1 / 60)
local soundsBefore = #M2.music.sounds
sim2:playSfx(30)
env2.step(1 / 60)
H.check(#M2.music.sounds > soundsBefore, "SFX plays while sfx setting is on")
S2.SetBool("sfx", false)
local soundsMuted = #M2.music.sounds
sim2:playSfx(30)
env2.step(1 / 60)
H.eq(#M2.music.sounds, soundsMuted, "SFX muted while sfx setting is off")
S2.SetBool("sfx", true)
sim2:playSfx(30)
env2.step(1 / 60)
H.check(#M2.music.sounds > soundsMuted, "SFX resumes after enabling")
Play2.Pause("paused")
Play2.Close()

-- Keyboard remap via settings panel buttons and persistence.
Play2.SetStage(1)
Play2.Open()
Play2.OpenSettings()
sb2 = Play2._GetSettingsButtons()
for _ = 1, 3 do sb2.keyNext("shoot"):Click() end
H.eq(S2.GetKey("shoot"), "J", "shoot remapped to J via panel")
H.eq(sb2.keyValue("shoot"):GetText(), "J", "shoot value label J")
H.contains(Play2._GetHud().hint2._text, "J  shoot", "HUD shoot hint follows remap")
sb2.keyNext("bomb"):Click()
H.eq(S2.GetKey("bomb"), "C", "bomb remapped to C via panel")
H.eq(Play2._GetHud().hint2._text, "J  shoot    C  bomb", "HUD bomb hint follows remap")
for _ = 1, 2 do sb2.keyNext("pause"):Click() end
H.eq(S2.GetKey("pause"), "TAB", "pause remapped to TAB via panel")
H.contains(Play2._GetHud().hint4._text, "Tab  pause", "HUD pause hint follows remap")
sb2.back:Click()
H.check(not Play2.IsSettingsOpen(), "settings closed before input test")

Play2._GetButtons().resume:Click()
H.eq(Play2._GetPhase(), "playing", "playing with remapped keys")
local frame2 = Play2._GetFrame()
sim2 = Play2._GetSim()
local c2 = Play2._GetCombat()
c2.godMode = true
sim2.player.state = T2.Combat.PLAYER_STATE_ALIVE
sim2.player.stateTimer = 0
sim2.player.bulletGracePeriod = 0
env2.step(1 / 60)
-- Old shoot key Z no longer fires; remapped J fires.
local shots0 = c2.shotsFired
env2.keyDown(frame2, "Z")
env2.step(1 / 60)
env2.step(1 / 60)
env2.keyUp(frame2, "Z")
H.eq(c2.shotsFired, shots0, "old shoot key Z ignored after remap")
env2.keyDown(frame2, "J")
env2.step(1 / 60)
env2.step(1 / 60)
env2.keyUp(frame2, "J")
H.check(c2.shotsFired > shots0, "remapped shoot key J fires")
-- Old bomb key X ignored; remapped C bombs.
sim2.player.bombs = 3
env2.keyDown(frame2, "X")
env2.step(1 / 60)
env2.keyUp(frame2, "X")
H.eq(sim2.player.bombs, 3, "old bomb key X ignored after remap")
env2.keyDown(frame2, "C")
env2.step(1 / 60)
env2.keyUp(frame2, "C")
H.eq(sim2.player.bombs, 2, "remapped bomb key C uses a bomb")
-- Pause: old P ignored, remapped TAB pauses (Esc remains a safety key).
env2.keyDown(frame2, "P")
env2.keyUp(frame2, "P")
H.eq(Play2._GetPhase(), "playing", "old pause key P ignored after remap")
env2.keyDown(frame2, "TAB")
H.eq(Play2._GetPhase(), "paused", "remapped pause key TAB pauses")
H.check(not Play2._IsCapturing(), "remapped pause releases keyboard")
Play2._GetButtons().resume:Click()
-- Esc still pauses for safety.
env2.keyDown(frame2, "ESCAPE")
H.eq(Play2._GetPhase(), "paused", "Esc always pauses")
Play2.Close()

-- Reset keys restores defaults; focus/right remap via command works in play.
Play2.Open()
Play2.OpenSettings()
Play2._GetSettingsButtons().resetKeys:Click()
H.eq(S2.GetKey("shoot"), "Z", "reset keys restores shoot Z")
H.eq(S2.GetKey("bomb"), "X", "reset keys restores bomb X")
H.eq(S2.GetKey("pause"), "P", "reset keys restores pause P")
Play2._GetSettingsButtons().back:Click()
Play2.Close()
env2.command("/fpttouhou key focus rctrl")
H.check(H.findMessage(env2, "Key focus: RCTRL") ~= nil, "key command remaps focus")
H.eq(S2.GetKey("focus"), "RCTRL", "focus persisted RCTRL")
env2.command("/fpttouhou key right d")
H.check(H.findMessage(env2, "Key right: D") ~= nil, "key command remaps right")
H.contains(Play2._GetHud().hint3._text, "RCtrl  focus", "HUD focus hint follows command remap")
Play2.Open()
Play2._GetButtons().resume:Click()
sim2 = Play2._GetSim()
c2 = Play2._GetCombat()
c2.godMode = true
sim2.player.state = T2.Combat.PLAYER_STATE_ALIVE
sim2.player.stateTimer = 0
sim2.player.bulletGracePeriod = 0
sim2.player.x, sim2.player.y = 100, 300
env2.step(1 / 60)
env2.keyDown(frame2, "RIGHT")
env2.step(1 / 60)
env2.keyUp(frame2, "RIGHT")
H.near(sim2.player.x, 100, 1e-9, "old RIGHT key ignored after move remap")
env2.keyDown(frame2, "D")
env2.keyDown(frame2, "RCTRL")
for _ = 1, 10 do env2.step(1 / 60) end
env2.keyUp(frame2, "D")
env2.keyUp(frame2, "RCTRL")
-- Player moved 10 focused ticks at Reimu focused speed 2.
H.check(sim2.player.x > 115, "remapped right D moves the player")
H.check(sim2.player.x < 125, "remapped focus RCTRL slows to focused speed")
Play2.Close()
env2.command("/fpttouhou key shoot q")
H.check(H.findMessage(env2, "Invalid key 'q'") ~= nil, "invalid key rejected")
env2.command("/fpttouhou key")
H.check(H.findMessage(env2, "Keys:") ~= nil, "key command lists bindings")
env2.command("/fpttouhou music status")
H.check(H.findMessage(env2, "music: on") ~= nil, "music status command")
env2.command("/fpttouhou music off")
H.check(H.findMessage(env2, "music: off") ~= nil, "music off command")
env2.command("/fpttouhou sfx off")
H.check(H.findMessage(env2, "sfx: off") ~= nil, "sfx off command")
env2.command("/fpttouhou sfx on")
H.check(H.findMessage(env2, "sfx: on") ~= nil, "sfx on command")
env2.command("/fpttouhou settings")
H.check(Play2.IsSettingsOpen(), "settings command opens panel")
Play2.CloseSettings()
Play2.Close()
env2.command("/fpttouhou save")
H.check(H.findMessage(env2, "Stage 1") ~= nil, "save command describes saved run")
Play2.Open()
H.check(Play2._GetButtons().continue:IsShown(), "Resume Run visible before save clear")
env2.command("/fpttouhou save clear")
H.check(H.findMessage(env2, "Saved run cleared") ~= nil, "save clear command")
H.check(not Play2._GetButtons().continue:IsShown(), "save clear hides Resume Run in menu")
H.check(not string.find(Play2._GetOverlayDesc(), "Saved run:", 1, true), "save clear removes saved summary from menu")
Play2.Close()
env2.command("/fpttouhou save")
H.check(H.findMessage(env2, "No saved run") ~= nil, "save command without save")
env2.command("/fpttouhou resume")
H.check(H.findMessage(env2, "No compatible saved run") ~= nil, "resume without save is friendly")
env2.command("/fpttouhou help")
H.check(H.findMessage(env2, "/fpttouhou music") ~= nil, "help mentions music")
H.check(H.findMessage(env2, "/fpttouhou sfx") ~= nil, "help mentions sfx")
H.check(H.findMessage(env2, "/fpttouhou key") ~= nil, "help mentions key")
H.check(H.findMessage(env2, "/fpttouhou save") ~= nil, "help mentions save")
H.check(H.findMessage(env2, "/fpttouhou resume") ~= nil, "help mentions resume")
env2.command("/fpttouhou music on")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "settings DB plain")

-- Restored settings on boot; invalid keys reset to defaults; corrupt save
-- discarded; HUD hints and menu description follow restored bindings.
local env3 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = {
		music = false, sfx = false, autoOpen = false, autoClose = false,
		keys = { shoot = "J", bomb = "NOTAKEY", focus = "RCTRL", left = "A",
			extra = "Z", [1] = function() end },
		save = { version = 1, stage = 99, difficulty = 1, character = 0, shot = 0,
			seed = 1, score = 0, lives = 3, bombs = 3, power = 0 },
	} },
})
local T3, Play3 = env3.T, env3.T.Play
local S3 = T3.Settings
H.eq(S3.GetBool("music"), false, "restored music off")
H.eq(S3.GetBool("sfx"), false, "restored sfx off")
H.eq(S3.GetBool("autoOpen"), false, "restored autoOpen off")
H.eq(S3.GetBool("autoClose"), false, "restored autoClose off")
H.eq(S3.GetKey("shoot"), "J", "restored shoot J")
H.eq(S3.GetKey("bomb"), "X", "invalid bomb key reset to X")
H.eq(S3.GetKey("focus"), "RCTRL", "restored focus RCTRL")
H.eq(S3.GetKey("left"), "A", "restored left A")
H.eq(rawget(_G, "FlightpathTouhouDB").play.keys.extra, nil, "unknown key field dropped")
H.contains(Play3._GetHud().hint2._text, "J  shoot    X  bomb", "restored HUD hints")
H.contains(Play3._GetHud().hint3._text, "RCtrl  focus", "restored focus hint")
H.contains(Play3._GetHud().hint1._text, "A", "restored move hint shows A")
H.contains(Play3._GetOverlayDesc(), "J shoot", "restored menu description shows remapped shoot")
H.eq(rawget(_G, "FlightpathTouhouDB").play.save, nil, "incompatible save discarded on boot")
H.check(not Play3._GetButtons().continue:IsShown(), "Resume Run hidden for discarded save")
H.check(H.findMessage(env3, "Taxi flight started") == nil, "no spurious taxi message")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "restored DB plain data")

H.finish("save_settings")
