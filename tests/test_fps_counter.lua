-- Optional in-game FPS counter (0.59.0, play-window render rate 0.65.0):
-- persistent play.showFps default off, Settings panel toggle +
-- /fpttouhou fps [on|off|toggle], 0.5 s throttled measurement of the addon's
-- own Play.Render frames / elapsed play-window time (ignores WoW client
-- GetFramerate), shows --/0 when not rendering, allocation-free updates,
-- hidden in submenus/opaque cards, clean close/reopen.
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
H.eq(T.VERSION, "0.100.0", "addon version")

-- ------------------------------------------------------------ default off
H.eq(Settings.GetShowFps(), false, "showFps defaults off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, false, "showFps persisted plain false")
local fps = Play._GetFpsState()
H.eq(fps.enabled, false, "state reports disabled")
H.eq(fps.shown, false, "label not shown while off")
H.eq(fps.tickerShown, false, "ticker not shown while off")
H.check(fps.label ~= nil, "fps label exists")
H.check(not fps.labelVisible, "fps label hidden while off")
H.eq(fps.raw, 0, "no measured render fps while off")
H.contains(Play.GetPerfSummary(), "renderFps=0.0", "perf summary reports measured render fps")
H.contains(Play.GetPerfSummary(), "showFps=off", "perf summary reports fps setting")

-- No display/churn while off even if the WoW client framerate changes.
M.framerate = 37
local perf = Play._GetPerfMetrics()
local text0, calls0 = perf.textUpdates, M.textCalls
env.frames(180)
fps = Play._GetFpsState()
H.eq(fps.shown, false, "still hidden after frames")
H.eq(fps.text, "", "no fps text while off")
H.eq(fps.raw, 0, "still zero measured fps while off")
H.eq(perf.textUpdates, text0, "no text updates while off")
H.eq(M.textCalls, calls0, "no mock SetText calls while off")
H.contains(Play.GetPerfSummary(), "renderFps=0.0", "client framerate never leaks into perf summary")

-- ---------------------------------------------------- command + menu behavior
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
H.eq(fps.text, "FPS --", "menu readout is -- because nothing is rendering")
H.eq(fps.raw, 0, "menu readout does not use client framerate")
H.eq(fps.timer, 0, "menu measurement resets throttle timer")

-- Menu ticker windows never echo GetFramerate and never build/update text.
M.framerate = 144
local callsBefore = M.textCalls
env.frames(120)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS --", "menu stays -- across 2 s of ticks")
H.eq(fps.raw, 0, "menu raw render fps stays 0")
H.eq(M.textCalls, callsBefore, "no SetText churn while menu is not rendering")
H.contains(Play.GetPerfSummary(), "renderFps=0.0", "perf summary stays zero on menu")

-- ------------------------------------------------- settings panel + visibility
H.check(Play.OpenSettings(), "settings panel opens")
fps = Play._GetFpsState()
H.eq(fps.enabled, true, "still enabled inside settings")
H.eq(fps.shown, false, "fps hidden while submenu open")
H.check(not fps.labelVisible, "label hidden in submenu")
H.eq(fps.tickerShown, false, "ticker hidden in submenu")
H.eq(fps.raw, 0, "hidden submenu resets measured value")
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
H.eq(fps.text, "FPS --", "menu readout is -- after restore")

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
H.eq(fps.raw, 0, "raw reset after off")
callsBefore = M.textCalls
text0 = Play._GetPerfMetrics().textUpdates
M.framerate = 12
env.frames(120)
H.eq(M.textCalls, callsBefore, "no SetText after disabling")
H.eq(Play._GetPerfMetrics().textUpdates, text0, "no perf text churn after disabling")
H.eq(Play._GetFpsState().raw, 0, "no measurement after disabling")

-- Toggle command and status/usage.
env.command("/fpttouhou fps toggle")
H.check(H.findMessage(env, "fps: on") ~= nil, "fps toggle turns on")
H.eq(Settings.GetShowFps(), true, "toggle persisted on")
H.eq(Play._GetFpsState().text, "FPS --", "toggle on refreshes to --")
env.command("/fpttouhou fps status")
H.check(H.findMessage(env, "fps: on") ~= nil, "fps status prints on")
env.command("/fpttouhou fps toggle")
H.eq(Settings.GetShowFps(), false, "fps toggle turns off")
env.command("/fpttouhou fps bogus")
H.check(H.findMessage(env, "usage: /fpttouhou fps") ~= nil, "fps usage on bad argument")

-- ---------------------------------------------- gameplay render-rate tracking
env.command("/fpttouhou fps on")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing phase")
fps = Play._GetFpsState()
H.eq(fps.shown, true, "fps shown while playing")
H.check(fps.labelVisible, "fps visible while playing")
H.eq(fps.text, "FPS --", "playing start resets the measurement window")

-- Pause/resume gives a clean measurement window start (Resume does not render).
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused phase")
fps = Play._GetFpsState()
H.eq(fps.shown, false, "fps hidden on opaque pause card")
H.check(not fps.labelVisible, "fps label hidden on pause card")
H.eq(fps.tickerShown, false, "ticker hidden on pause card")
H.eq(fps.raw, 0, "paused resets measured fps")
H.eq(fps.text, "FPS --", "paused card readout is --")
Play.OpenSettings()
H.check(not Play._GetFpsState().shown, "fps hidden in settings from pause")
Play.CloseSettings()
H.check(not Play._GetFpsState().shown, "fps still hidden on pause card after submenu")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "resumed playing")
fps = Play._GetFpsState()
H.eq(fps.shown, true, "fps shown again while playing")
H.eq(fps.frames, 0, "resume starts with zero render frames counted")
H.eq(fps.timer, 0, "resume resets measurement time")

-- 31 play-window render ticks in 31/60 s -> 60 FPS, ignoring GetFramerate=137.
M.framerate = 137
env.frames(15, 1 / 60)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS --", "no readout before the 0.5 s window completes")
H.eq(fps.frames, 15, "render ticks are counted per Play.Render")
H.eq(fps.raw, 0, "raw stays zero before first window")
env.frames(16, 1 / 60)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS 60", "31 render ticks in 31/60 s displays 60 FPS")
H.near(fps.raw, 60, 0.05, "measured render fps is 60")
H.eq(fps.timer, 0, "timer reset after measurement window")
H.eq(fps.frames, 0, "frame counter reset after measurement window")
H.contains(Play.GetPerfSummary(), "renderFps=60.0", "perf summary exposes measured render fps")

-- Same rounded render rate causes no FPS label SetText churn.
local labelSetTexts = 0
local origSetText = fps.label.SetText
fps.label.SetText = function(self, text)
	labelSetTexts = labelSetTexts + 1
	return origSetText(self, text)
end
env.frames(31, 1 / 60)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS 60", "steady render rate stays at 60 FPS")
H.eq(labelSetTexts, 0, "unchanged rounded render fps causes no SetText")
fps.label.SetText = origSetText

-- Lower play-window render rate (16 ticks in 16/30 s -> 30 FPS) is measured
-- from the addon's own render calls, even while GetFramerate reports 12.
Play.Pause("paused")
Play._GetButtons().resume:Click()
M.framerate = 12
env.frames(16, 1 / 30)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS 30", "16 render ticks in 16/30 s displays 30 FPS")
H.near(fps.raw, 30, 0.05, "measured render fps follows the play window rate")
H.contains(Play.GetPerfSummary(), "renderFps=30.0", "perf summary follows play-window rate")

-- ------------------------------------------------------ clean close/reopen
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed")
fps = Play._GetFpsState()
H.eq(fps.shown, false, "fps hidden after close")
H.eq(fps.tickerShown, false, "ticker hidden after close")
H.check(not fps.labelVisible, "label hidden after close")
H.eq(fps.raw, 0, "raw reset after close")
H.eq(fps.frames, 0, "frame counter reset after close")
H.eq(fps.timer, 0, "timer reset after close")
H.eq(fps.text, "FPS --", "closed window shows -- not a stale rate")
H.contains(Play.GetPerfSummary(), "renderFps=0.0", "perf summary zero while closed")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, true, "showFps persisted through close")
callsBefore = M.textCalls
text0 = Play._GetPerfMetrics().textUpdates
M.framerate = 33
env.frames(120)
H.eq(M.textCalls, callsBefore, "no text updates while window closed")
H.eq(Play._GetPerfMetrics().textUpdates, text0, "no perf text churn while closed")
H.eq(Play._GetFpsState().raw, 0, "still zero while closed")
H.check(Play.Open(), "reopen")
fps = Play._GetFpsState()
H.eq(fps.enabled, true, "fps setting survives reopen")
H.eq(fps.shown, true, "fps shown after reopen on menu")
H.check(fps.labelVisible, "fps label visible after reopen")
H.eq(fps.tickerShown, true, "ticker shown after reopen")
H.eq(fps.text, "FPS --", "reopen resets readout to --")
H.eq(fps.raw, 0, "reopen resets measured rate")
H.eq(fps.timer, 0, "reopen resets measurement timer")
H.eq(fps.frames, 0, "reopen resets render frame count")

-- Re-measuring after reopen starts from a clean window (no stale frames/time).
Play._GetButtons().resume:Click()
Play.Pause("paused")
Play._GetButtons().resume:Click()
M.framerate = 99
env.frames(31, 1 / 60)
fps = Play._GetFpsState()
H.eq(fps.text, "FPS 60", "fresh reopen measurement gives 60 FPS")
H.near(fps.raw, 60, 0.05, "fresh reopen raw rate is 60")

-- ------------------------------------------------- sanitize corrupt setting
local env2 = H.boot({ dataPack = true, seed = { play = { showFps = "yes", music = true } } })
H.eq(env2.T.Settings.GetShowFps(), false, "non-boolean showFps sanitized to false")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showFps, false, "sanitized plain false persisted")
H.eq(env2.T.Play._GetFpsState().shown, false, "sanitized setting keeps counter hidden")

print("ALL OK: fps_counter")
