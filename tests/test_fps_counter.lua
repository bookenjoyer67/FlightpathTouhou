-- Optional in-game FPS counter (0.59.0): persistent play.showFps default off,
-- Settings panel toggle + /fpttouhou fps [on|off|toggle], throttled
-- GetFramerate readout (2x/sec), no per-frame churn while off, hidden in
-- submenus/opaque cards, clean close/reopen.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: fps_counter (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
H.eq(T.VERSION, "0.59.0", "addon version")

-- ------------------------------------------------------------ default off
H.eq(Settings.GetShowFps(), false, "showFps defaults off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, false, "showFps persisted plain false")
local fps = Play._GetFpsState()
H.eq(fps.enabled, false, "state reports disabled")
H.eq(fps.shown, false, "label not shown while off")
H.eq(fps.tickerShown, false, "ticker not shown while off")
H.check(fps.label ~= nil, "fps label exists")
H.check(not fps.labelVisible, "fps label hidden while off")
H.contains(Play.GetPerfSummary(), "fps=60.0", "perf summary reports current framerate")
H.contains(Play.GetPerfSummary(), "showFps=off", "perf summary reports fps setting")

-- No display/churn while off even if the client framerate changes.
M.framerate = 37
local perf = Play._GetPerfMetrics()
local text0, calls0 = perf.textUpdates, M.textCalls
env.frames(180)
fps = Play._GetFpsState()
H.eq(fps.shown, false, "still hidden after frames")
H.eq(fps.text, "", "no fps text while off")
H.eq(perf.textUpdates, text0, "no text updates while off")
H.eq(M.textCalls, calls0, "no mock SetText calls while off")

-- ---------------------------------------------------- command + throttled poll
env.command("/fpttouhou fps on")
H.check(H.findMessage(env, "fps: on") ~= nil, "fps on command chat")
H.eq(Settings.GetShowFps(), true, "showFps enabled by command")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, true, "showFps persisted in SavedVariables")
H.contains(Play.GetPerfSummary(), "showFps=on", "perf summary follows setting")
fps = Play._GetFpsState()
H.eq(fps.enabled, true, "state reports enabled")
H.eq(fps.shown, true, "label shown on menu")
H.eq(fps.tickerShown, true, "ticker shown when enabled")
H.check(fps.labelVisible, "fps label visible on menu")
H.eq(fps.text, "FPS 37", "immediate readout from mock framerate")
H.eq(fps.raw, 37, "raw framerate stored")

-- Throttled at 2x/sec: no update before 0.5 s, then one update.
local callsBefore = M.textCalls
M.framerate = 44.6
env.step(1 / 60)
env.step(0.2)
H.eq(Play._GetFpsState().text, "FPS 37", "no update before throttle interval")
H.eq(M.textCalls, callsBefore, "no SetText before throttle interval")
env.step(0.2)
H.eq(Play._GetFpsState().text, "FPS 37", "still no update at 0.42s")
env.step(0.15)
H.eq(Play._GetFpsState().text, "FPS 45", "readout updates after 0.5s with rounding")
H.eq(M.textCalls, callsBefore + 1, "exactly one SetText for the poll")
H.eq(Play._GetFpsState().timer, 0, "timer reset after poll")

-- Same framerate does not churn SetText on later polls.
callsBefore = M.textCalls
env.frames(120)
H.eq(M.textCalls, callsBefore, "unchanged framerate causes no text churn")
H.eq(Play._GetFpsState().text, "FPS 45", "text stays current")

-- Second poll picks up a new value after another 0.5 s.
M.framerate = 59.4
env.frames(31)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS 59", "new framerate polled after 0.5s")
H.eq(M.textCalls, callsBefore + 1, "one text update for the new value")

-- ------------------------------------------------- settings panel + visibility
H.check(Play.OpenSettings(), "settings panel opens")
fps = Play._GetFpsState()
H.eq(fps.enabled, true, "still enabled inside settings")
H.eq(fps.shown, false, "fps hidden while submenu open")
H.check(not fps.labelVisible, "label hidden in submenu")
H.eq(fps.tickerShown, false, "ticker hidden in submenu")
local sb = Play._GetSettingsButtons()
H.check(sb.showFps ~= nil, "settings panel has FPS toggle button")
H.eq(sb.showFps.label:GetText(), "FPS counter: On", "FPS toggle label on")
sb.showFps:Click()
H.eq(Settings.GetShowFps(), false, "panel click turns fps off")
H.eq(sb.showFps.label:GetText(), "FPS counter: Off", "FPS toggle label off")
sb.showFps:Click()
H.eq(Settings.GetShowFps(), true, "panel click turns fps on")
H.eq(sb.showFps.label:GetText(), "FPS counter: On", "FPS toggle label on again")
H.check(not Play._GetFpsState().shown, "still hidden while panel open")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "settings closed")
fps = Play._GetFpsState()
H.eq(fps.shown, true, "fps shown after closing submenu")
H.check(fps.labelVisible, "fps label visible after closing submenu")
H.eq(fps.tickerShown, true, "ticker shown after closing submenu")
H.eq(fps.text, "FPS 59", "fresh text after menu restore")

-- Submenu hides again, and disabling through the command hides everything.
Play.OpenReplays()
H.check(not Play._GetFpsState().shown, "fps hidden in replays submenu")
Play.CloseReplays()
H.check(Play._GetFpsState().shown, "fps restored after replays")
env.command("/fpttouhou fps off")
H.check(H.findMessage(env, "fps: off") ~= nil, "fps off command chat")
H.eq(Settings.GetShowFps(), false, "fps off command updates setting")
fps = Play._GetFpsState()
H.eq(fps.shown, false, "label hidden after off")
H.eq(fps.tickerShown, false, "ticker hidden after off")
H.check(not fps.labelVisible, "label not visible after off")
callsBefore = M.textCalls
text0 = Play._GetPerfMetrics().textUpdates
M.framerate = 12
env.frames(120)
H.eq(M.textCalls, callsBefore, "no SetText after disabling")
H.eq(Play._GetPerfMetrics().textUpdates, text0, "no perf text churn after disabling")
H.eq(Play._GetFpsState().text, "FPS 59", "last text retained but hidden")

-- Toggle command and status/usage.
env.command("/fpttouhou fps toggle")
H.check(H.findMessage(env, "fps: on") ~= nil, "fps toggle turns on")
H.eq(Settings.GetShowFps(), true, "toggle persisted on")
H.eq(Play._GetFpsState().text, "FPS 12", "toggle on refreshes immediately")
env.command("/fpttouhou fps status")
H.check(H.findMessage(env, "fps: on") ~= nil, "fps status prints on")
env.command("/fpttouhou fps toggle")
H.eq(Settings.GetShowFps(), false, "fps toggle turns off")
env.command("/fpttouhou fps bogus")
H.check(H.findMessage(env, "usage: /fpttouhou fps") ~= nil, "fps usage on bad argument")

-- -------------------------------------------------- gameplay + pause/cards
env.command("/fpttouhou fps on")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing phase")
fps = Play._GetFpsState()
H.eq(fps.shown, true, "fps shown while playing")
H.check(fps.labelVisible, "fps visible while playing")
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused phase")
fps = Play._GetFpsState()
H.eq(fps.shown, false, "fps hidden on opaque pause card")
H.check(not fps.labelVisible, "fps label hidden on pause card")
H.eq(fps.tickerShown, false, "ticker hidden on pause card")
Play.OpenSettings()
H.check(not Play._GetFpsState().shown, "fps hidden in settings from pause")
Play.CloseSettings()
H.check(not Play._GetFpsState().shown, "fps still hidden on pause card after submenu")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "resumed playing")
H.eq(Play._GetFpsState().shown, true, "fps shown again while playing")

-- ------------------------------------------------------ clean close/reopen
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed")
fps = Play._GetFpsState()
H.eq(fps.shown, false, "fps hidden after close")
H.eq(fps.tickerShown, false, "ticker hidden after close")
H.check(not fps.labelVisible, "label hidden after close")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, true, "showFps persisted through close")
callsBefore = M.textCalls
text0 = Play._GetPerfMetrics().textUpdates
M.framerate = 33
env.frames(120)
H.eq(M.textCalls, callsBefore, "no text updates while window closed")
H.eq(Play._GetPerfMetrics().textUpdates, text0, "no perf text churn while closed")
H.check(Play.Open(), "reopen")
fps = Play._GetFpsState()
H.eq(fps.enabled, true, "fps setting survives reopen")
H.eq(fps.shown, true, "fps shown after reopen on menu")
H.check(fps.labelVisible, "fps label visible after reopen")
H.eq(fps.tickerShown, true, "ticker shown after reopen")
H.eq(fps.text, "FPS 33", "reopen refreshes readout")
H.eq(fps.timer, 0, "reopen resets throttle timer")

-- ------------------------------------------------- sanitize corrupt setting
local env2 = H.boot({ dataPack = true, seed = { play = { showFps = "yes", music = true } } })
H.eq(env2.T.Settings.GetShowFps(), false, "non-boolean showFps sanitized to false")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, false, "sanitized plain false persisted")
H.eq(env2.T.Play._GetFpsState().shown, false, "sanitized setting keeps counter hidden")

print("ALL OK: fps_counter")
