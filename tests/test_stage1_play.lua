-- Playable Stage 1 window: menu, capture, loop, pause, game over, clear, dialogue.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage1_play (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, UI, S1, Play = env.M, env.T, env.UI, env.T.Stage1, env.T.Play

H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Play ~= nil, "Play module loaded")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "level select auto-shows at login")
H.check(not S1.IsShown(), "import check hidden at login")
Play.Close()
H.check(S1.Show(true), "import check can be opened")
H.check(S1.IsShown(), "import check shown")
H.check(S1._playButton ~= nil, "Play Stage 1 button exists in the data-check window")

-- Open from the data-check window.
S1._playButton:Click()
H.check(Play.IsShown(), "play window opens")
H.eq(Play._GetPhase(), "menu", "starts in the menu phase")
local frame = Play._GetFrame()
H.check(frame ~= nil and frame:IsShown(), "play frame shown")
H.eq(Play._GetOverlayTitle(), "STAGE 1  -  MYSTIC FLIER", "menu title")
local buttons = Play._GetButtons()
H.check(buttons.resume:IsShown(), "Start button visible")
H.check(not buttons.restart:IsShown(), "card Restart hidden in menu")
H.check(not Play._IsCapturing(), "keyboard not captured in menu")
H.check(not buttons.pause.enabled, "footer Pause disabled in menu")
H.contains(Play._GetStatusText(), "Stage 1 menu", "footer menu status")
H.eq(Play._GetSim(), nil, "no simulation in menu")

-- Start Stage 1.
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Start enters playing phase")
H.check(Play._IsCapturing(), "keyboard captured while playing")
H.eq(frame.keyboardEnabled, true, "play frame keyboard enabled")
H.eq(frame.propagate, false, "keyboard propagation disabled")
local sim = Play._GetSim()
H.check(sim ~= nil, "simulation created")
H.check(Play._GetCombat() ~= nil, "combat layer attached")
H.eq(sim.timelineTime, 0, "fresh run starts at timeline time 0")
H.eq(sim.difficulty, 1, "Normal difficulty")
H.eq(sim.autoAdvanceDialogue, false, "dialogue waits for input")
H.eq(sim.player.lives, 3, "three lives")
H.eq(sim.player.bombs, 3, "three bombs")
H.eq(Play._GetHud().lives._text, "Lives 3   Bombs 3", "HUD lives/bombs initialized")
H.eq(buttons.pause.enabled, true, "pause enabled while playing")
H.eq(buttons.restartFooter.enabled, true, "restart enabled while playing")

-- Music: stage theme starts with play, switches with boss presence, follows pause/close.
local audio = FlightpathTouhouData.audio
H.check(audio ~= nil and audio.stage ~= nil and audio.boss ~= nil, "data pack exposes stage and boss audio")
local stageMusic, bossMusic = audio.stage.path, audio.boss.path
H.eq(M.music.playing, stageMusic, "stage theme starts when play begins")
H.eq(M.music.plays[#M.music.plays], stageMusic, "stage theme was requested through PlayMusic")
local playsBeforeBoss = #M.music.plays

-- One 60 Hz frame advances one tick and renders.
env.step(1 / 60)
H.eq(sim.timelineTime, 1, "one OnUpdate tick runs one 60 Hz step")
H.eq(sim.tick, 1, "simulation tick is 1")
H.eq(Play._GetPhase(), "playing", "still playing")

-- Boss presence switches to the boss theme; clearing switches back.
sim.bossPresent = true
env.step(1 / 60)
H.eq(M.music.playing, bossMusic, "boss theme starts while a boss is present")
H.check(#M.music.plays > playsBeforeBoss, "boss theme requested")
sim.bossPresent = false
env.step(1 / 60)
H.eq(M.music.playing, stageMusic, "stage theme resumes after the boss is gone")

-- Move right for ten ticks.
local tRight = sim.timelineTime
env.keyDown(frame, "RIGHT")
env.runUntil(function() return sim.timelineTime >= tRight + 10 end, 2)
H.near(sim.player.x, 232, 1e-3, "holding Right for 10 ticks moves player 40 px")
env.keyUp(frame, "RIGHT")

-- Focus + right for ten ticks.
local tFocus = sim.timelineTime
env.keyDown(frame, "LSHIFT")
env.keyDown(frame, "RIGHT")
env.runUntil(function() return sim.timelineTime >= tFocus + 10 end, 2)
H.near(sim.player.x, 252, 1e-3, "focused right for 10 ticks moves player 20 px")
env.keyUp(frame, "RIGHT")
env.keyUp(frame, "LSHIFT")

-- Shoot for ten ticks → two talismans.
local tShoot = sim.timelineTime
env.keyDown(frame, "Z")
local shotsBefore = Play._GetCombat().shotsFired
env.runUntil(function() return sim.timelineTime >= tShoot + 10 end, 2)
H.eq(Play._GetCombat().shotsFired, shotsBefore + 2, "holding Z for 10 ticks fires two shots")
env.keyUp(frame, "Z")

-- Bomb edge via keyboard.
local tBomb = sim.timelineTime
env.keyDown(frame, "X")
env.runUntil(function() return sim.timelineTime >= tBomb + 2 end, 2)
env.keyUp(frame, "X")
H.eq(sim.player.bombs, 2, "pressing X uses one bomb")
H.check(sim.player.invulnerable > 0, "bomb grants invulnerability")

-- Pause with Esc: capture released, overlay shown, simulation frozen.
local beforePause = sim.timelineTime
env.keyDown(frame, "ESCAPE")
H.eq(Play._GetPhase(), "paused", "Esc pauses")
H.check(not Play._IsCapturing(), "pause releases keyboard")
H.eq(frame.keyboardEnabled, false, "keyboard disabled while paused")
H.eq(Play._GetOverlayTitle(), "PAUSED", "pause card title")
H.check(buttons.resume:IsShown(), "Resume button visible")
H.check(buttons.restart:IsShown(), "Restart button visible on pause card")
H.eq(buttons.resume.label:GetText(), "Resume", "Resume label")
H.eq(M.music.playing, nil, "pause stops the music")
env.frames(10)
H.eq(sim.timelineTime, beforePause, "simulation does not advance while paused")
H.eq(M.music.playing, nil, "no music restart while paused")

-- Resume via card button.
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Resume returns to playing")
H.check(Play._IsCapturing(), "keyboard captured again")
H.eq(M.music.playing, stageMusic, "resume restarts the stage theme")
env.step(1 / 60)
H.eq(sim.timelineTime, beforePause + 1, "simulation resumes from the paused tick")

-- A long frame gap (> 0.5 s) pauses automatically instead of simulating.
env.step(0.75)
H.eq(Play._GetPhase(), "paused", "long frame gap pauses")
H.contains(Play._GetOverlayTitle(), "PAUSED", "gap shows pause card")
H.check(buttons.resume:IsShown(), "Resume available after gap pause")

-- Restart resets the simulation and recaptures.
local oldSim = sim
buttons.restart:Click()
H.eq(Play._GetPhase(), "playing", "Restart returns to playing")
sim = Play._GetSim()
H.check(sim ~= oldSim, "Restart creates a new simulation")
H.eq(sim.timelineTime, 0, "restarted sim starts at time 0")
H.eq(sim.player.lives, 3, "restarted lives 3")
H.eq(sim.player.bombs, 3, "restarted bombs 3")
H.check(Play._IsCapturing(), "Restart recaptures keyboard")

-- Run far enough to spawn real enemies and render them without errors.
env.keyDown(frame, "Z")
env.runUntil(function() return sim.timelineTime >= 150 end, 5)
env.keyUp(frame, "Z")
H.eq(Play._GetPhase(), "playing", "still playing at tick 150")
H.check(sim.spawnCount >= 1, "real first wave spawned during play")
H.eq(sim:FirstError(), nil, "no simulation errors during play")
H.check(Play._GetCombat().shotsFired >= 20, "player shots fired during the run")

-- Dialogue: setting msgActive pauses stepping and shows the banner; Z dismisses.
local tBeforeDialogue = sim.timelineTime
sim.msgActive = true
sim.msgAdvances = 0
env.step(1 / 60)
H.eq(sim.timelineTime, tBeforeDialogue, "dialogue freezes the stage")
H.check(Play._GetDialogueShown(), "dialogue banner shown")
H.contains(Play._GetStatusText(), "press Z or Enter", "footer shows dialogue hint")
env.keyDown(frame, "Z")
env.keyUp(frame, "Z")
H.eq(sim.msgActive, false, "Z dismisses dialogue")
H.eq(sim.msgAdvances, 1, "dialogue advance counted")
env.step(1 / 60)
H.eq(sim.timelineTime, tBeforeDialogue + 1, "stage resumes after dialogue")
H.check(not Play._GetDialogueShown(), "dialogue banner hidden after resume")

-- Game over path.
sim = Play._GetSim()
sim.player.lives = 1
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "game over detected")
H.check(not Play._IsCapturing(), "game over releases keyboard")
H.eq(Play._GetOverlayTitle(), "GAME OVER", "game over card title")
H.check(buttons.resume:IsShown(), "Try Again visible")
H.eq(buttons.resume.label:GetText(), "Try Again", "Try Again label")
H.check(not buttons.restart:IsShown(), "card Restart hidden on game over")
H.eq(M.music.playing, nil, "game over stops the music")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Try Again restarts")
sim = Play._GetSim()
H.eq(sim.timelineTime, 0, "Try Again starts fresh")
H.check(Play._IsCapturing(), "Try Again recaptures keyboard")
H.eq(M.music.playing, stageMusic, "Try Again starts the stage theme again")

-- Stage clear path: empty timeline and no enemies for 30 ticks.
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "stage clear detected after 30 clean ticks")
H.check(not Play._IsCapturing(), "clear releases keyboard")
H.eq(Play._GetOverlayTitle(), "STAGE 1 CLEAR", "clear card title")
H.eq(buttons.resume.label:GetText(), "Play Again", "Play Again label")
H.eq(M.music.playing, nil, "stage clear stops the music")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Play Again starts a new run")
H.check(Play._IsCapturing(), "Play Again recaptures keyboard")
H.eq(M.music.playing, stageMusic, "Play Again restarts the stage theme")

-- Close releases the keyboard, hides the window and clears the sim.
buttons.closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "Close sets hidden phase")
H.eq(M.music.playing, nil, "Close stops the music")
H.check(not Play.IsShown(), "play window hidden")
H.check(not Play._IsCapturing(), "Close releases capture")
H.eq(frame.keyboardEnabled, false, "keyboard disabled after Close")
H.eq(Play._GetSim(), nil, "simulation cleared on Close")
H.check(S1.IsShown(), "data-check window remains open underneath")

-- /fptplay toggles the window from chat; /fpttouhou play opens it too.
env.command("/fptplay")
H.check(Play.IsShown(), "/fptplay opens the play window")
H.eq(Play._GetPhase(), "menu", "/fptplay opens at the menu")
env.command("/fptplay")
H.check(not Play.IsShown(), "/fptplay toggles it closed")
env.command("/fpttouhou play")
H.check(Play.IsShown(), "/fpttouhou play opens it")
H.eq(Play._GetPhase(), "menu", "menu phase")
H.check(buttons.resume:IsShown(), "menu Start visible")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou play") ~= nil, "help mentions play")
Play.Close()
H.check(not Play.IsShown(), "closed")

-- Background/header labels exist and the logical frame layout is stable.
H.eq(frame:GetWidth(), 656, "frame width")
H.eq(frame:GetHeight(), 576, "frame height")
local view = Play._GetView()
H.near(view:GetWidth(), 640, 0.01, "logical view width unchanged")
H.near(view:GetHeight(), 480, 0.01, "logical view height unchanged")

-- Default play window scale fills 96% of UIParent height (mock 1600x900 -> 1.5,
-- physical 984x864) while keeping the logical 656x576 frame coordinates.
H.near(Play._GetLayoutScale(), 1.5, 0.001, "default layout scale fits UIParent height")
H.near(frame.scale, 1.5, 0.001, "frame scale applied")
H.check(frame:GetWidth() * frame.scale >= 0.6 * 1600, "scaled window spans much of the screen width")
H.check(frame:GetHeight() * frame.scale >= 0.9 * 900, "scaled window fills most of the screen height")
H.check(frame:GetHeight() * frame.scale <= 900, "scaled window fits inside UIParent height")
H.check(frame:GetWidth() * frame.scale <= 1600, "scaled window fits inside UIParent width")

-- Screen/UI-scale changes refresh the scale; buttons still work after rescale.
UIParent:SetSize(1920, 1080)
M.SendEvent("DISPLAY_SIZE_CHANGED")
H.near(Play._GetLayoutScale(), 1.8, 0.001, "layout scale follows UIParent resize")
H.near(frame.scale, 1.8, 0.001, "frame scale updates on resize")
H.eq(frame:GetWidth(), 656, "logical frame width unchanged after rescale")
H.eq(frame:GetHeight(), 576, "logical frame height unchanged after rescale")
H.near(view:GetWidth(), 640, 0.01, "logical view width unchanged after rescale")
Play.Open()
H.eq(Play._GetPhase(), "menu", "play window reopens after rescale")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Start button works at the scaled layout")
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "Close works at the scaled layout")

M.messages = {}
H.finish("stage1_play")
