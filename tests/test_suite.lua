-- Multi-scenario suite, manual Stop keeping completed scenarios, and history cap.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0.0015 })
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

-- Quick suite via slash command.
env.command("/fptbench quick")
H.check(Bench.IsRunning(), "quick suite running")
local done = env.runUntil(function()
	return Bench.GetState() == "done" and not Bench.IsRunning()
end, 20)
H.check(done, "quick suite completed")
local rep = Bench.GetReport()
H.check(rep and not rep.interrupted, "quick suite produced a complete report")
H.eq(#rep.scenarios, 5, "quick suite runs five scenarios")
H.eq(rep.scenarios[1].id, "bare-0", "quick starts with hidden-view baseline")
H.eq(rep.scenarios[2].id, "base-0", "quick has loaded baseline")
H.eq(rep.scenarios[3].id, "add-250", "quick 250 additive")
H.eq(rep.scenarios[4].id, "add-640", "quick 640 additive")
H.eq(rep.scenarios[5].id, "alpha-640", "quick alpha at cap")
H.eq(rep.scenarios[1].count, 0, "bare-0 count")
H.eq(rep.scenarios[2].count, 0, "base-0 count")
H.eq(rep.scenarios[3].count, 250, "first quick count")
H.eq(rep.scenarios[4].count, 640, "quick cap count")
H.eq(rep.scenarios[1].blend, "NONE", "bare-0 blend")
H.eq(rep.scenarios[2].blend, "NONE", "base-0 blend")
H.eq(rep.scenarios[3].blend, "ADD", "250 quick blend")
H.eq(rep.scenarios[4].blend, "ADD", "640 quick blend")
H.eq(rep.scenarios[5].blend, "BLEND", "alpha scenario uses BLEND")
for i = 1, #rep.scenarios do
	H.near(rep.scenarios[i].fps, 60, 0.25, rep.scenarios[i].id .. " FPS in deterministic 60 Hz run")
	H.check(rep.scenarios[i].frames >= 118 and rep.scenarios[i].frames <= 122, rep.scenarios[i].id .. " frames ~120")
	H.eq(rep.scenarios[i].blendOk, true, rep.scenarios[i].id .. " blend accepted")
end
local bare, base, a250, a640, alpha = unpack(rep.scenarios)
H.eq(bare.texcoordUpdates, 0, "bare-0 does no sprite work")
H.eq(base.texcoordUpdates, 0, "base-0 has no sprites")
H.check(a250.texcoordUpdates > 0, "250 scenario churns atlas coordinates")
H.check(a640.texcoordUpdates > a250.texcoordUpdates * 2.2, "640 scenario churns 2.5x the atlas coordinates")
H.check(alpha.texcoordUpdates > a250.texcoordUpdates * 2.2, "alpha 640 scenario churns atlas coordinates")
H.check(a250.cpuAvgMs > base.cpuAvgMs, "250 sprites cost more UI work than base-0")
H.check(a640.cpuAvgMs > a250.cpuAvgMs, "640 sprites cost more UI work than 250 in the API-cost model")
H.check(bare.cpuAvgMs < base.cpuAvgMs, "bare-0 does less work than base-0")
H.check(base.vsBaseP50Ms == nil, "baseline itself has no delta")
H.check(a250.vsBaseP50Ms ~= nil and a640.vsBaseP50Ms ~= nil and alpha.vsBaseP50Ms ~= nil,
	"loaded scenarios carry deltas against base-0")
H.check(bare.vsBaseP50Ms ~= nil, "bare-0 carries a delta against base-0")
H.near(a640.vsBaseP50Ms, 0, 0.01, "deterministic 60 Hz mock gives zero p50 delta")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.last, rep, "quick report saved")
H.eq(#rawget(_G, "FlightpathTouhouDB").bench.history, 1, "one history entry after quick")
H.check(H.findMessage(env, "Benchmark complete: 5 scenarios"), "quick completion message")
H.check(H.findMessage(env, "vs base-0: p50"), "chat lines include baseline deltas")
H.check(env.btn("run").enabled, "Run enabled again")

-- Start the full suite through the Run button, let the first scenario (bare-0)
-- finish, then Stop. The hidden view must be restored and the result retained.
env.click("run")
H.check(Bench.IsRunning(), "full suite started from button")
H.check(Bench.GetProgress().total == 8, "full suite has eight scenarios")
H.eq(Bench.GetProgress().label, "bare-0", "full suite begins with bare-0")
H.check(not UI._GetView():IsShown(), "bare-0 hides the benchmark view")
local firstDone = env.runUntil(function()
	return #Bench.GetResults() >= 1
end, 10)
H.check(firstDone, "first full-suite scenario completed")
H.check(Bench.IsRunning(), "suite still running after first scenario")
H.eq(#Bench.GetResults(), 1, "one completed scenario before Stop")

env.command("/fptbench stop")
H.check(not Bench.IsRunning(), "Stop ends the suite")
H.check(UI._GetView():IsShown(), "Stop restores the benchmark view")
local stopped = Bench.GetReport()
H.check(stopped and stopped.interrupted == true, "stopped report marked interrupted")
H.eq(stopped.reason, "stopped by user", "stop reason recorded")
H.eq(#stopped.scenarios, 1, "completed scenario retained on Stop")
H.eq(stopped.scenarios[1].id, "bare-0", "kept scenario is the completed bare-0")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.last, stopped, "interrupted report saved as last")
H.eq(#rawget(_G, "FlightpathTouhouDB").bench.history, 2, "both runs in history")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.history[1].interrupted, false, "earlier history entry intact")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.history[2].interrupted, true, "new history entry interrupted")
H.check(H.findMessage(env, "Benchmark stopped (stopped by user). Keeping 1 completed scenario"), "stop message")
H.check(env.btn("run").enabled, "Run enabled after Stop")
H.check(not env.btn("stop").enabled, "Stop disabled after Stop")

-- Stop when idle is harmless.
env.command("/fptbench stop")
H.check(H.findMessage(env, "No benchmark is running"), "idle Stop reports not running")

-- A custom scenario after an interrupted run resets the state cleanly.
env.command("/fptbench custom 32 0.5")
H.check(Bench.IsRunning(), "custom run started after Stop")
local customDone = env.runUntil(function()
	return not Bench.IsRunning() and Bench.GetState() == "done"
end, 8)
H.check(customDone, "custom run after Stop completed")
local customRep = Bench.GetReport()
H.check(not customRep.interrupted, "new custom report not interrupted")
H.eq(#customRep.scenarios, 1, "custom report has one scenario")
H.eq(customRep.scenarios[1].count, 32, "custom count")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.last, customRep, "custom report saved")
H.eq(#rawget(_G, "FlightpathTouhouDB").bench.history, 3, "three history entries")

-- History is capped at five and each entry is an independent plain table.
local db = rawget(_G, "FlightpathTouhouDB")
for i = 1, 5 do
	local synthetic = {
		schema = Bench.SCHEMA,
		addonVersion = T.VERSION,
		startedAt = 1790000000 + i,
		finishedAt = 1790000000 + i,
		interrupted = false,
		client = { uiW = 1600, uiH = 900 },
		config = { viewW = 640, viewH = 480, warmup = 1, measure = 1, churn = 0.125 },
		scenarios = {
			{ id = "synthetic-" .. i, count = i, blend = "ADD", frames = 60, seconds = 1, fps = 60,
				p50Ms = 16.7, p95Ms = 16.8, p99Ms = 17, maxMs = 17.2, over20 = 0, over33 = 0,
				cpuAvgMs = 0.1, cpuP95Ms = 0.2, cpuMaxMs = 0.3, texcoordUpdates = 0, blendOk = true },
		},
	}
	T.Bench.OnFinished(synthetic, nil)
	H.eq(db.bench.last, synthetic, "synthetic report assigned as last")
	H.check(#db.bench.history <= 5, "history never exceeds five")
	H.check(db.bench.history[#db.bench.history] ~= synthetic, "synthetic entry copied into history")
end
H.eq(#db.bench.history, 5, "history trimmed to five")
H.eq(db.bench.history[5].scenarios[1].id, "synthetic-5", "newest synthetic entry kept at the end")
H.eq(db.bench.history[1].scenarios[1].id, "synthetic-1", "oldest surviving synthetic entry is first")
H.assertSerializable(db, "FlightpathTouhouDB")

env.command("/fptbench report")
H.check(H.findMessage(env, "synthetic-5: 60.0 fps"), "report command prints the last saved report")

H.finish("suite")
