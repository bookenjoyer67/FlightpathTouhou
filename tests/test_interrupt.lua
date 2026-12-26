-- Interrupt paths (frame gaps, combat, loading, close, logout) and clients
-- without blend-mode support.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0.001 })
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

local function startCustom(count, seconds, blend)
	env.command("/fptbench custom " .. count .. " " .. seconds .. " " .. (blend or "add"))
	H.check(Bench.IsRunning(), "custom run should be active")
end

local function expectInterrupted(reasonPart, kept, label)
	local rep = Bench.GetReport()
	H.check(rep ~= nil, label .. ": report exists")
	H.eq(rep.interrupted, true, label .. ": interrupted flag")
	H.check(type(rep.reason) == "string" and rep.reason:find(reasonPart, 1, true),
		label .. ": reason contains '" .. reasonPart .. "', got " .. tostring(rep.reason))
	H.eq(#rep.scenarios, kept, label .. ": retained scenario count")
	H.eq(rawget(_G, "FlightpathTouhouDB").bench.last, rep, label .. ": interrupted report saved")
	H.check(not Bench.IsRunning(), label .. ": no longer running")
	H.check(env.btn("run").enabled, label .. ": Run enabled again")
	H.check(not env.btn("stop").enabled, label .. ": Stop disabled again")
	return rep
end

-- A long frame gap (alt-tab, loading hitch) mid-measurement aborts and saves.
startCustom(100, 3, "add")
env.frames(95)
H.check(Bench.GetState() == "measure" or Bench.GetState() == "warmup", "reached warmup/measure before the gap")
env.step(0.75)
expectInterrupted("frame gap of 0.75s", 0, "frame gap")
H.check(H.findMessage(env, "Benchmark stopped (frame gap of 0.75s). Keeping 0 completed scenario(s)."), "frame-gap chat message")

-- Finishing normally still works after an aborted run.
startCustom(24, 0.5, "add")
H.check(env.runUntil(function() return not Bench.IsRunning() and Bench.GetState() == "done" end, 8), "short run completed after abort")
H.check(Bench.GetReport().interrupted == false, "recovery run complete")
H.eq(#Bench.GetReport().scenarios, 1, "recovery run has a result")

-- Entering combat aborts measurement.
startCustom(64, 3, "add")
env.frames(8)
M.SendEvent("PLAYER_REGEN_DISABLED")
expectInterrupted("entered combat", 0, "combat")
H.check(H.findMessage(env, "Benchmark stopped (entered combat)"), "combat chat message")

-- Loading screen / re-entering the world aborts.
startCustom(64, 3, "add")
env.frames(8)
M.SendEvent("PLAYER_ENTERING_WORLD", false, false)
expectInterrupted("entered world / loading screen", 0, "loading")
H.check(UI.IsShown(), "loading-screen abort keeps the window open")

-- Closing the benchmark window aborts a running suite, hides the window, and
-- stops its OnUpdate loop.
startCustom(64, 3, "add")
env.frames(8)
env.click("close")
expectInterrupted("window closed", 0, "close button")
H.check(not UI.IsShown(), "Close hides the window after stopping")
M.ResetCounters()
env.frames(5)
H.eq(M.pointCalls, 0, "closed window stops animating")
H.eq(M.texcoordCalls, 0, "closed window stops updating sprites")

-- Logging out aborts and reaches SavedVariables through OnFinished.
env.command("/fptbench")
H.check(UI.IsShown(), "window reopened")
startCustom(64, 3, "add")
env.frames(8)
M.SendEvent("PLAYER_LOGOUT")
expectInterrupted("logout", 0, "logout")
H.check(H.findMessage(env, "Benchmark stopped (logout)"), "logout chat message")

-- Stopping while bare-0 has the view hidden must restore the view.
env.command("/fptbench full")
H.eq(Bench.GetProgress().label, "bare-0", "full suite begins with bare-0")
H.check(not UI._GetView():IsShown(), "bare-0 hides the view")
env.frames(4)
env.command("/fptbench stop")
H.check(not Bench.IsRunning(), "bare-0 suite stopped")
H.check(UI._GetView():IsShown(), "view restored after stopping during bare-0")
H.eq(Bench.GetReport().interrupted, true, "stopped bare-0 report interrupted")
H.eq(#Bench.GetReport().scenarios, 0, "no completed scenarios when stopped in bare-0")

-- A client that rejects SetBlendMode still gets a timing result, flagged in the
-- report and chat. BLEND is the real alpha mode; it must not silently fall back.
M.blendSupported = false
startCustom(100, 0.5, "alpha")
H.check(env.runUntil(function() return not Bench.IsRunning() and Bench.GetState() == "done" end, 8), "no-blend run completed")
local rep = Bench.GetReport()
H.eq(rep.interrupted, false, "no-blend report complete")
H.eq(rep.scenarios[1].blend, "BLEND", "no-blend scenario records BLEND as requested mode")
H.eq(rep.scenarios[1].blendOk, false, "no-blend result marked unsupported")
H.check(rep.scenarios[1].frames >= 29, "no-blend scenario still collected frames")
H.near(rep.scenarios[1].fps, 60, 0.3, "no-blend scenario still measures FPS")
H.check(H.findMessage(env, "(blend rejected - INVALID)"), "chat flags rejected blend mode as invalid")
M.blendSupported = true

-- With working blend modes, alpha-640 uses BLEND and is valid.
startCustom(64, 0.5, "alpha")
H.check(env.runUntil(function() return not Bench.IsRunning() and Bench.GetState() == "done" end, 8), "alpha run completed")
local alphaRep = Bench.GetReport()
H.eq(alphaRep.scenarios[1].blend, "BLEND", "alpha alias runs BLEND")
H.eq(alphaRep.scenarios[1].blendOk, true, "BLEND accepted by the client")

H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "FlightpathTouhouDB")
H.finish("interrupt")
