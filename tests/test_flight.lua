-- Taxi-flight lifecycle integration: auto-open, auto-pause and landing behaviour.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: flight (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true })
local M, T, S1, Play, Flight = env.M, env.T, env.T.Stage1, env.T.Play, env.T.Flight

H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Flight ~= nil, "Flight module loaded")
H.eq(Flight.IsFlightActive(), false, "no flight at login")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "level select auto-shows at login")
Play.Close()
H.check(not Play.IsShown(), "play window closed before flight tests")
H.eq(Flight.Settings().autoOpen, true, "autoOpen defaults on")
H.eq(Flight.Settings().autoClose, true, "autoClose defaults on")

local function buttons() return Play._GetButtons() end
local function startFlightViaTaxi()
	M.taxi = true
	local ok = env.runUntil(function()
		return Flight.IsFlightActive() and Play.IsShown() and Play._GetPhase() == "menu"
	end, 3)
	H.check(ok, "taxi sample opened the Stage 1 card")
end
local function endFlightViaTaxi()
	M.taxi = false
	local ok = env.runUntil(function() return not Flight.IsFlightActive() end, 2)
	H.check(ok, "taxi false sample ended the flight")
end

-- ---------------------------------------------------------- auto-open + auto-close
startFlightViaTaxi()
H.eq(Play._GetPhase(), "menu", "card opens in menu phase")
H.check(not Play._IsCapturing(), "keyboard not captured until Start")
H.eq(Play._GetSim(), nil, "no sim before Start")
H.check(H.findMessage(env, "Taxi flight started - Stage 1 card opened") ~= nil, "chat announces flight card")

buttons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Start begins play")
H.check(Play._IsCapturing(), "keyboard captured in flight play")
H.eq(M.music.playing, FlightpathTouhouData.audio.stage.path, "stage music plays")

-- Landing with autoClose on: pause/close, release keys and stop music.
endFlightViaTaxi()
H.eq(Play._GetPhase(), "hidden", "landing closes play window with autoClose on")
H.check(not Play.IsShown(), "play window hidden after landing")
H.check(not Play._IsCapturing(), "landing releases capture")
H.eq(M.music.playing, nil, "landing stops music")
H.check(H.findMessage(env, "Flight ended - Stage 1 closed") ~= nil, "landing chat message")
H.eq(Play._GetSim(), nil, "closed run cleared")

-- ------------------------------------------- autoClose off: pause and keep card
env.command("/fpttouhou autoclose off")
H.eq(Flight.Settings().autoClose, false, "autoclose off saved")
startFlightViaTaxi()
buttons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing before landing with autoClose off")
endFlightViaTaxi()
H.check(Play.IsShown(), "window stays open when autoClose is off")
H.eq(Play._GetPhase(), "paused", "landing pauses when autoClose is off")
H.check(not Play._IsCapturing(), "keyboard released on landing pause")
H.eq(M.music.playing, nil, "music stopped on landing pause")
H.eq(Play._GetOverlayTitle(), "PAUSED", "pause card shown after landing")
H.check(Play._GetSim() ~= nil, "paused simulation retained with autoClose off")
H.check(H.findMessage(env, "Flight ended - Stage 1 paused; the card stays open") ~= nil, "landing pause message")
Play.Close()
H.check(not Play.IsShown(), "manual close after paused landing")
env.command("/fpttouhou autoclose on")
H.eq(Flight.Settings().autoClose, true, "autoclose restored on")

-- ------------------------------------------------------ autoOpen off: no card
env.command("/fpttouhou autoopen off")
H.eq(Flight.Settings().autoOpen, false, "autoopen off saved")
M.taxi = true
H.check(env.runUntil(function() return Flight.IsFlightActive() end, 3), "flight tracked with autoOpen off")
env.runUntil(function() return false end, 0.7)
H.check(not Play.IsShown(), "play window stays closed with autoOpen off")
H.eq(Play._GetPhase(), "hidden", "phase remains hidden")
endFlightViaTaxi()
env.command("/fpttouhou autoopen on")
H.eq(Flight.Settings().autoOpen, true, "autoopen restored on")

-- ------------------------------------------- combat / loading / death pauses
startFlightViaTaxi()
buttons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing before combat")
M.SendEvent("PLAYER_REGEN_DISABLED")
H.eq(Play._GetPhase(), "paused", "combat pauses the game")
H.check(not Play._IsCapturing(), "combat releases keyboard")
H.eq(M.music.playing, nil, "combat pause stops music")
H.eq(Play._GetOverlayTitle(), "PAUSED", "combat pause card")
H.check(Play.IsShown(), "window stays open on combat pause")
H.check(H.findMessage(env, "Entered combat - Stage 1 paused") ~= nil, "combat pause message")
Play.Close()
endFlightViaTaxi()

-- Loading screen pauses a playing run.
env.command("/fptplay")
buttons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing before loading screen")
M.SendEvent("PLAYER_ENTERING_WORLD", false, false)
H.eq(Play._GetPhase(), "paused", "loading screen pauses")
H.check(not Play._IsCapturing(), "loading screen releases keyboard")
H.check(Play.IsShown(), "window stays open after loading pause")

-- Resume, then player death pauses too.
buttons().resume:Click()
H.eq(Play._GetPhase(), "playing", "resumed")
H.eq(M.music.playing, FlightpathTouhouData.audio.stage.path, "music restarts on resume")
M.SendEvent("PLAYER_DEAD")
H.eq(Play._GetPhase(), "paused", "player death pauses")
H.check(not Play._IsCapturing(), "death releases keyboard")
H.eq(M.music.playing, nil, "death pause stops music")

-- Logout closes the window and releases everything.
buttons().resume:Click()
M.SendEvent("PLAYER_LOGOUT")
H.check(not Play.IsShown(), "logout closes the play window")
H.eq(Play._GetPhase(), "hidden", "logout hides phase")
H.check(not Play._IsCapturing(), "logout releases keyboard")
H.eq(M.music.playing, nil, "logout stops music")

-- ------------------------------------------- debug taxi and command output
env.command("/fpttouhou debug taxi on")
H.check(env.runUntil(function() return Flight.IsFlightActive() and Play.IsShown() end, 2), "debug taxi on opens the card")
H.eq(Flight.GetDebugTaxi(), true, "debug taxi override on")
H.eq(Play._GetPhase(), "menu", "debug flight opens menu")
env.command("/fpttouhou debug taxi off")
H.check(env.runUntil(function() return not Flight.IsFlightActive() end, 2), "debug taxi off ends the simulated flight")
H.check(env.runUntil(function() return not Play.IsShown() end, 0.5), "debug taxi off closes the card (autoClose on)")
H.eq(Flight.GetDebugTaxi(), false, "debug taxi override off")
env.command("/fpttouhou debug taxi auto")
H.eq(Flight.GetDebugTaxi(), nil, "debug taxi auto restores UnitOnTaxi")

env.command("/fpttouhou autoopen status")
H.check(H.findMessage(env, "autoopen: on") ~= nil, "autoopen status")
env.command("/fpttouhou autoclose status")
H.check(H.findMessage(env, "autoclose: on") ~= nil, "autoclose status")
env.command("/fpttouhou autoopen maybe")
H.check(H.findMessage(env, "usage: /fpttouhou autoopen on|off") ~= nil, "autoopen usage")
env.command("/fpttouhou debug taxi nonsense")
H.check(H.findMessage(env, "usage: /fpttouhou debug taxi on|off|auto") ~= nil, "debug taxi usage")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou autoopen on|off") ~= nil, "help mentions autoopen")
H.check(H.findMessage(env, "/fpttouhou autoclose on|off") ~= nil, "help mentions autoclose")
H.check(H.findMessage(env, "/fpttouhou debug taxi on|off|auto") ~= nil, "help mentions debug taxi")

-- A real UnitOnTaxi=true state works alongside the auto override.
M.taxi = true
H.check(env.runUntil(function() return Flight.IsFlightActive() and Play.IsShown() end, 2), "real taxi opens card after debug auto")
endFlightViaTaxi()
H.check(env.runUntil(function() return not Play.IsShown() end, 0.5), "real taxi end closes card")

H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "FlightpathTouhouDB")
H.finish("flight")
