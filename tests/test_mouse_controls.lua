-- Mouse controls in the play window: LMB shoot on the playfield, RMB bomb,
-- E as an alternate Bomb key, release on up/leave/pause/close/phase change,
-- buttons/panels/overlays swallowing clicks, replay capture/playback parity,
-- and windowed + fullscreen playfield hit rectangles.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: mouse_controls (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")

local PF_X, PF_Y, PF_W, PF_H = 32, 16, 384, 448
local function center(r)
	return (r.left + r.right) / 2, (r.bottom + r.top) / 2
end
local function assertRectNear(a, b, eps, label)
	H.near(a.left, b.left, eps, label .. " left")
	H.near(a.right, b.right, eps, label .. " right")
	H.near(a.bottom, b.bottom, eps, label .. " bottom")
	H.near(a.top, b.top, eps, label .. " top")
end

-- ------------------------------------------------------------ key bindings
H.eq(Settings.GetKey("bomb"), "X", "default bomb key remains X")
H.check(Settings.KeyIs("bomb", "X"), "X accepted as default bomb key")
H.check(Settings.KeyIs("bomb", "E"), "E accepted as alternate default bomb key")
H.eq(Settings.ALT_KEYS.bomb[1], "E", "bomb ALT_KEYS includes E")
local hasE = false
for _, key in ipairs(Settings.KeyChoices("bomb")) do
	if key == "E" then hasE = true end
end
H.check(hasE, "bomb remap choices include E")
H.eq(Settings.NormalizeKeyName("E"), "E", "key name E is valid for remapping")
H.eq(Settings.CycleKey("bomb", 1), "C", "bomb cycle starts X->C")
Settings.ResetKeys()
H.eq(Settings.GetKey("bomb"), "X", "Reset Keys restores bomb X")

-- ------------------------------------------------------------ windowed geometry
Play.Close()
H.check(Play.Open(), "open menu")
H.eq(Play._GetPhase(), "menu", "menu phase")
local frame = Play._GetFrame()
local zone = Play._GetMouseZone()
H.check(zone ~= nil, "playfield mouse zone exists")
H.check(zone.mouseEnabled == true, "playfield mouse zone is mouse enabled")
local layout = Play._GetLayoutState()
H.eq(layout.fullscreen, false, "windowed default layout")
local zr = M.GetScreenRect(zone)
assertRectNear(zr, layout.playfield, 1e-4, "windowed mouse zone equals playfield rect")
H.near(zr.width, PF_W * layout.playfieldScale, 1e-4, "windowed zone width")
H.near(zr.height, PF_H * layout.playfieldScale, 1e-4, "windowed zone height")

local cx, cy = center(zr)
-- Menu/overlay swallows clicks: no shooting/bombing through the card.
local menuTarget = M.MouseDown(cx, cy, "LeftButton")
H.check(menuTarget ~= zone, "menu card intercepts playfield click")
H.check(not Play._GetMouseState().shootHeld, "menu click does not hold shoot")
M.MouseUp(cx, cy, "LeftButton")
local menuTargetR = M.MouseDown(cx, cy, "RightButton")
H.check(menuTargetR ~= zone, "menu card intercepts right click")
H.check(not Play._GetMouseState().bombHeld, "menu right click does not hold bomb")
M.MouseUp(cx, cy, "RightButton")

-- Start Stage 1.
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "run started")
H.check(Play._IsCapturing(), "keyboard captured")
local sim, combat = Play._GetSim(), Play._GetCombat()
H.check(Play._GetHud().hintMouse:IsShown(), "mouse hint visible while playing")
H.contains(Play._GetHud().hintMouse:GetText(), "LMB", "HUD hint mentions LMB shoot")
H.contains(Play._GetHud().hintMouse:GetText(), "RMB", "HUD hint mentions RMB bomb")

-- ------------------------------------------------------------ LMB shoot + focus
local tShoot = sim.tick
local shotsBefore = combat.shotsFired
local target = M.MouseDown(cx, cy, "LeftButton")
H.eq(target, zone, "LMB down over playfield targets mouse zone")
H.check(Play._GetMouseState().shootHeld, "LMB down sets held shoot state")
H.check(not Play._GetMouseState().bombHeld, "LMB down does not set bomb state")
env.step(1 / 60)
H.eq(sim.input.shoot, true, "simulation input shoot comes from LMB held")
H.check(combat.shotsFired > shotsBefore, "LMB fires player shots")

-- Focus/slow-move stays active alongside LMB shooting (Shift + LMB + Right).
local x0 = sim.player.x
env.keyDown(frame, "LSHIFT")
env.keyDown(frame, "RIGHT")
local tFocus = sim.tick
env.runUntil(function() return sim.tick >= tFocus + 10 end, 2)
H.near(sim.player.x - x0, 20, 1e-3, "Shift + LMB uses focused slow movement")
H.eq(sim.input.focus, true, "focus bit active during Shift + LMB")
H.eq(sim.input.shoot, true, "shoot bit active during Shift + LMB")
env.keyUp(frame, "RIGHT")
env.keyUp(frame, "LSHIFT")
H.check(sim.tick >= tShoot + 11, "advanced while holding LMB")

-- Release clears held state and stops new shots.
M.MouseUp(cx, cy, "LeftButton")
H.check(not Play._GetMouseState().shootHeld, "LMB up clears held shoot state")
env.step(1 / 60)
H.eq(sim.input.shoot, false, "LMB up clears simulation shoot input")
-- Source shot-timer quirk: the 30-tick burst started by the hold finishes,
-- then no new burst starts without another held shoot input.
local tNoFire = sim.tick
env.runUntil(function() return sim.tick >= tNoFire + 50 end, 2)
H.eq(sim.player.shotTimer, -1, "shot burst finished after release")
local shotsAfterRelease = combat.shotsFired
env.runUntil(function() return sim.tick >= tNoFire + 70 end, 2)
H.eq(combat.shotsFired, shotsAfterRelease, "no shots fired after LMB release")

-- Leaving the playfield releases held state.
M.MouseDown(cx, cy, "LeftButton")
H.check(Play._GetMouseState().shootHeld, "re-armed shoot for leave test")
M.MouseLeave(zone)
H.check(not Play._GetMouseState().shootHeld, "leaving playfield releases held shoot")
M.MouseDown(cx, cy, "RightButton")
H.check(Play._GetMouseState().bombHeld, "armed bomb for leave test")
M.MouseLeave(zone)
H.check(not Play._GetMouseState().bombHeld, "leaving playfield releases held bomb")

-- Phase change/pause releases held state; resuming does not stick shooting.
M.MouseDown(cx, cy, "LeftButton")
H.check(Play._GetMouseState().shootHeld, "armed shoot before pause")
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused via phase change")
H.check(not Play._GetMouseState().shootHeld, "pause clears held shoot state")
Play.Resume()
H.eq(Play._GetPhase(), "playing", "resumed")
env.step(1 / 60)
H.eq(sim.input.shoot, false, "shooting does not stick after resume")

-- Window hide/close also releases held mouse state.
M.MouseDown(cx, cy, "LeftButton")
H.check(Play._GetMouseState().shootHeld, "armed shoot before close")
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed window")
H.check(not Play._GetMouseState().shootHeld, "close releases held shoot state")
H.check(Play.Open(), "reopen menu")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "fresh run for bombs")
sim, combat = Play._GetSim(), Play._GetCombat()

-- ------------------------------------------------------------ RMB bomb edge
local bombsBefore = sim.player.bombs
target = M.MouseDown(cx, cy, "RightButton")
H.eq(target, zone, "RMB down over playfield targets mouse zone")
H.check(Play._GetMouseState().bombHeld, "RMB down sets held bomb state")
H.check(not Play._GetMouseState().shootHeld, "RMB down does not hold shoot")
local tBomb = sim.tick
env.runUntil(function() return sim.tick >= tBomb + 2 end, 1)
H.eq(sim.player.bombs, bombsBefore - 1, "RMB press-edge triggers one bomb")
H.check(sim.player.invulnerable > 0, "RMB bomb grants invulnerability")
-- Holding RMB must not retrigger the bomb (press-edge semantics).
local tHold = sim.tick
env.runUntil(function() return sim.tick >= tHold + 6 end, 1)
H.eq(sim.player.bombs, bombsBefore - 1, "holding RMB consumes only one bomb")
M.MouseUp(cx, cy, "RightButton")
H.check(not Play._GetMouseState().bombHeld, "RMB up clears held bomb state")
env.step(1 / 60)
H.eq(sim.input.bomb, false, "RMB up clears simulation bomb input")

-- ------------------------------------------------------------ E key and X key bombs
Play.Restart()
H.eq(Play._GetPhase(), "playing", "restart for E key")
sim = Play._GetSim()
bombsBefore = sim.player.bombs
env.keyDown(frame, "E")
local tE = sim.tick
env.runUntil(function() return sim.tick >= tE + 2 end, 1)
env.keyUp(frame, "E")
H.eq(sim.player.bombs, bombsBefore - 1, "pressing E triggers a bomb")
H.check(sim.player.invulnerable > 0, "E bomb grants invulnerability")

Play.Restart()
sim = Play._GetSim()
bombsBefore = sim.player.bombs
env.keyDown(frame, "X")
local tX = sim.tick
env.runUntil(function() return sim.tick >= tX + 2 end, 1)
env.keyUp(frame, "X")
H.eq(sim.player.bombs, bombsBefore - 1, "pressing X still triggers a bomb")

-- ------------------------------------------------------------ buttons/panels swallow
Play.Restart()
sim = Play._GetSim()
H.eq(Play._GetPhase(), "playing", "fresh run for UI click tests")
local buttons = Play._GetButtons()
local pauseRect = M.GetScreenRect(buttons.pause)
local pux, puy = center(pauseRect)
local hitBtn = M.MouseDown(pux, puy, "LeftButton")
H.eq(hitBtn, buttons.pause, "footer Pause button is top mouse target")
H.check(not Play._GetMouseState().shootHeld, "clicking Pause button does not shoot")
M.MouseUp(pux, puy, "LeftButton")
M.MouseDown(pux, puy, "RightButton")
H.check(not Play._GetMouseState().bombHeld, "right-clicking Pause button does not bomb")
M.MouseUp(pux, puy, "RightButton")
H.eq(Play._GetPhase(), "playing", "button test did not activate Pause")

-- Clicking the footer Settings button still opens its panel (and pauses).
local settingsRect = M.GetScreenRect(buttons.settingsFooter)
local sux, suy = center(settingsRect)
local hitSettings = M.ClickAt(sux, suy, "LeftButton")
H.eq(hitSettings, buttons.settingsFooter, "footer Settings button is top mouse target")
H.check(Play.IsSettingsOpen(), "footer Settings button click still works")
H.eq(Play._GetPhase(), "paused", "opening Settings pauses")
-- The opaque submenu panel is the top target and swallows left/right clicks.
local panel = Play._GetSubmenuPanels().settings
local pr = M.GetScreenRect(panel)
local tx, ty = pr.left + 12, pr.top - 8
H.eq(M.MouseTargetAt(tx, ty), panel, "settings panel is top mouse target")
M.MouseDown(tx, ty, "LeftButton")
H.check(not Play._GetMouseState().shootHeld, "panel click does not hold shoot")
M.MouseUp(tx, ty, "LeftButton")
M.MouseDown(tx, ty, "RightButton")
H.check(not Play._GetMouseState().bombHeld, "panel right-click does not hold bomb")
M.MouseUp(tx, ty, "RightButton")
Play.CloseSettings()
H.check(not Play.IsSettingsOpen(), "settings panel closed")

-- Overlay Start button click works from the menu and does not go to the playfield.
Play.Close()
H.check(Play.Open(), "reopen menu for overlay button test")
local startRect = M.GetScreenRect(Play._GetButtons().resume)
local scx, scy = center(startRect)
local hitStart = M.MouseTargetAt(scx, scy)
H.eq(hitStart, Play._GetButtons().resume, "menu Start button is top mouse target")
H.check(hitStart ~= zone, "menu Start button is not the playfield zone")

-- ------------------------------------------------------------ replay records + plays mouse input
local db = rawget(_G, "FlightpathTouhouDB")
if T.Replay and T.Replay.Clear then T.Replay.Clear(db) end
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "live run for mouse replay")
H.eq(Play._GetReplayState().mode, "record", "live run records replay")
sim, combat = Play._GetSim(), Play._GetCombat()
local function snap()
	return {
		tick = sim.tick, timelineTime = sim.timelineTime,
		x = sim.player.x, y = sim.player.y,
		lives = sim.player.lives, bombs = sim.player.bombs,
		power = sim.power, score = sim.score, rng = sim.rngSeed,
		graze = sim.graze or 0, shots = combat.shotsFired or 0,
	}
end
local function checkSnap(actual, expected, label)
	H.eq(actual.tick, expected.tick, label .. " tick")
	H.eq(actual.timelineTime, expected.timelineTime, label .. " timelineTime")
	H.near(actual.x, expected.x, 1e-9, label .. " x")
	H.near(actual.y, expected.y, 1e-9, label .. " y")
	H.eq(actual.lives, expected.lives, label .. " lives")
	H.eq(actual.bombs, expected.bombs, label .. " bombs")
	H.eq(actual.power, expected.power, label .. " power")
	H.eq(actual.score, expected.score, label .. " score")
	H.eq(actual.rng, expected.rng, label .. " rng")
	H.eq(actual.graze, expected.graze, label .. " graze")
	H.eq(actual.shots, expected.shots, label .. " shots")
end
local liveStart = snap()
local liveSnaps = {}
local function liveStep(n)
	for _ = 1, n do
		env.step(1 / 60)
		liveSnaps[#liveSnaps + 1] = snap()
	end
end
M.MouseDown(cx, cy, "LeftButton")
liveStep(12)
M.MouseDown(cx, cy, "RightButton")
liveStep(2)
M.MouseUp(cx, cy, "RightButton")
liveStep(8)
M.MouseUp(cx, cy, "LeftButton")
liveStep(5)
local liveTicks = #liveSnaps
H.check(liveTicks >= 27, "recorded enough mouse-input ticks")
local finalLive = liveSnaps[#liveSnaps]
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "live mouse run closed")
local rec = T.Replay.GetLatest(db)
H.check(rec ~= nil, "mouse run committed a replay")
H.eq(rec.ticks, liveTicks, "mouse replay ticks match live steps")
local sawShoot, sawBomb = false, false
for _, run in ipairs(rec.runs) do
	if run.m >= 32 then sawShoot = true end
	if run.m >= 64 then sawBomb = true end
end
H.check(sawShoot, "replay runs capture mouse shoot bit")
H.check(sawBomb, "replay runs capture right-click bomb bit")
H.assertSerializable(db, "DB after mouse replay commit")

H.check(Play.StartReplay(rec), "mouse replay starts")
H.eq(Play._GetPhase(), "playing", "replay playing")
local psim, pcombat = Play._GetSim(), Play._GetCombat()
local function psnap()
	return {
		tick = psim.tick, timelineTime = psim.timelineTime,
		x = psim.player.x, y = psim.player.y,
		lives = psim.player.lives, bombs = psim.player.bombs,
		power = psim.power, score = psim.score, rng = psim.rngSeed,
		graze = psim.graze or 0, shots = pcombat.shotsFired or 0,
	}
end
checkSnap(psnap(), liveStart, "mouse replay tick 0")
for i = 1, liveTicks - 1 do
	env.step(1 / 60)
	H.eq(Play._GetPhase(), "playing", "replay still playing at tick " .. i)
	checkSnap(psnap(), liveSnaps[i], "mouse replay parity tick " .. i)
end
env.step(1 / 60)
H.eq(Play._GetPhase(), "menu", "mouse replay finished")
H.eq(Play._GetReplayResult().reason, "End of replay", "mouse replay end reason")
H.eq(Play._GetReplayResult().bombs, finalLive.bombs, "mouse replay final bombs")
H.eq(Play._GetReplayResult().shotsFired, finalLive.shots, "mouse replay final shots")

-- ------------------------------------------------------------ fullscreen hit area + side panels
H.check(Play.SetFullscreen(true), "enable fullscreen layout")
layout = Play._GetLayoutState()
H.eq(layout.fullscreen, true, "fullscreen active")
H.check(layout.sideColumns, "wide test screen uses side panels")
zr = M.GetScreenRect(zone)
assertRectNear(zr, layout.playfield, 1e-3, "fullscreen mouse zone equals centered playfield")
H.check(zr.left > 0 and zr.right < layout.uiW, "fullscreen playfield centered away from edges")
local fcx, fcy = center(zr)
H.eq(Play._GetButtons().resume:IsShown(), true, "menu Start shown in fullscreen")
local menuFsTarget = M.MouseTargetAt(fcx, fcy)
H.check(menuFsTarget ~= nil and menuFsTarget ~= zone, "fullscreen menu card intercepts playfield click")

-- Start a run in fullscreen and use the playfield hit area.
Play.Restart()
H.eq(Play._GetPhase(), "playing", "fullscreen run started")
sim, combat = Play._GetSim(), Play._GetCombat()
local pfTarget = M.MouseTargetAt(fcx, fcy)
H.eq(pfTarget, zone, "fullscreen playfield center targets mouse zone")

-- Side panels are outside the playfield and do not shoot or bomb.
local charRect = layout.char
local chx, chy = center(charRect)
local charTarget = M.MouseTargetAt(chx, chy)
H.check(charTarget ~= nil and charTarget ~= zone, "left side panel intercepts clicks")
local hudRect = layout.hud
local hx, hy = hudRect.left + 12, hudRect.top - 12
local hudTarget = M.MouseTargetAt(hx, hy)
H.check(hudTarget ~= nil and hudTarget ~= zone, "right side panel intercepts clicks")
M.MouseDown(chx, chy, "LeftButton")
H.check(not Play._GetMouseState().shootHeld, "clicking left side panel does not shoot")
M.MouseDown(hx, hy, "RightButton")
H.check(not Play._GetMouseState().bombHeld, "clicking right side panel does not bomb")
M.MouseUp(hx, hy, "RightButton")
local bombsFs = sim.player.bombs
local tFsSide = sim.tick
env.runUntil(function() return sim.tick >= tFsSide + 2 end, 1)
H.eq(sim.player.bombs, bombsFs, "side panel right click does not bomb")

local targetFs = M.MouseDown(fcx, fcy, "LeftButton")
H.eq(targetFs, zone, "fullscreen LMB down hits playfield zone")
H.check(Play._GetMouseState().shootHeld, "fullscreen LMB holds shoot")
local shotsFs = combat.shotsFired
env.step(1 / 60)
H.eq(sim.input.shoot, true, "fullscreen LMB drives simulation shoot")
H.check(combat.shotsFired > shotsFs, "fullscreen LMB fires player shots")
M.MouseUp(fcx, fcy, "LeftButton")
H.check(not Play._GetMouseState().shootHeld, "fullscreen LMB up releases shoot")

M.MouseDown(fcx, fcy, "RightButton")
H.check(Play._GetMouseState().bombHeld, "fullscreen RMB holds bomb")
local tFsBomb = sim.tick
env.runUntil(function() return sim.tick >= tFsBomb + 2 end, 1)
H.eq(sim.player.bombs, bombsFs - 1, "fullscreen RMB triggers bomb")
M.MouseUp(fcx, fcy, "RightButton")
H.check(not Play._GetMouseState().bombHeld, "fullscreen RMB up releases bomb")

-- Restore windowed geometry and hit area exactly.
Play.SetFullscreen(false)
layout = Play._GetLayoutState()
H.eq(layout.fullscreen, false, "windowed restored")
H.eq(Settings.GetPlayFullscreen(), false, "fullscreen setting off")
zr = M.GetScreenRect(zone)
assertRectNear(zr, layout.playfield, 1e-4, "windowed mouse zone restored after fullscreen")
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed at end")
H.check(Play.Open(), "reopen menu at end")
H.check(not Play._GetMouseState().shootHeld and not Play._GetMouseState().bombHeld,
	"no held mouse state in menu")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "final DB plain data")

M.messages = {}
H.finish("mouse_controls")
