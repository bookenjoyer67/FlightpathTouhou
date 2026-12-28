-- Core metric helpers and a complete single-scenario run with deterministic 60 Hz frames.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0.002 })
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

-- Helper math.
H.eq(T.Percentile({}, 0.95), 0, "empty percentile")
H.eq(T.Percentile({ 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, 0.50), 50, "p50 nearest rank")
H.eq(T.Percentile({ 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, 0.95), 100, "p95 nearest rank")
H.eq(T.Percentile({ 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, 0.01), 10, "low percentile clamps to first")
H.eq(T.Round(1.2345, 2), 1.23, "round positive")
H.eq(T.Round(-1.235, 2), -1.24, "round negative half away from zero")

local cfg = Bench.NormalizeConfig({ warmup = 0.1, measure = 100, churn = 0, blend = "alpha" })
H.eq(cfg.warmup, 0.25, "warmup clamps low")
H.eq(cfg.measure, 20, "measure clamps high")
H.eq(cfg.churn, 0, "churn zero allowed")
H.eq(cfg.churnEvery, 1, "churnEvery at least one")
H.eq(cfg.blend, "BLEND", "alpha alias maps to the client's BLEND mode")
H.eq(Bench.NormalizeConfig({ blend = "BLEND" }).blend, "BLEND", "BLEND accepted directly")
H.eq(Bench.NormalizeConfig({ blend = "bogus" }).blend, "ADD", "bad blend falls back")
H.eq(Bench.NormalizeConfig({ churn = 0.125 }).churnEvery, 8, "default churn every 8th sprite")
local full = Bench.FullScenarios()
H.eq(#full, 8, "full suite scenario count")
H.eq(full[1].label, "bare-0", "full suite starts with hidden-view baseline")
H.eq(full[1].bare, true, "bare-0 hides the view")
H.eq(full[1].count, 0, "bare-0 has no sprites")
H.eq(full[2].label, "base-0", "second scenario is the loaded baseline")
H.eq(full[2].bare, false, "base-0 shows the view")
H.eq(full[3].label, "add-100", "additive counts begin at 100")
H.eq(full[6].label, "add-640", "additive counts end at 640")
H.eq(full[7].label, "alpha-640", "alpha test follows add-640")
H.eq(full[7].blend, "BLEND", "alpha test uses BLEND, not ALPHA")
H.eq(full[7].count, 640, "alpha test at cap")
H.eq(full[8].label, "base-0-end", "full suite ends with a repeat baseline")
H.eq(full[8].bare, false, "base-0-end shows the view")
local quick = Bench.QuickScenarios()
H.eq(#quick, 5, "quick suite scenario count")
H.eq(quick[1].label, "bare-0", "quick suite bare baseline")
H.eq(quick[2].label, "base-0", "quick suite loaded baseline")
H.eq(quick[4].count, 640, "quick suite includes cap")
H.eq(quick[4].blend, "ADD", "quick 640 is additive")
H.eq(quick[5].blend, "BLEND", "quick suite includes a real alpha test")

-- Start a 100-sprite, half-second custom ADD scenario through the slash command.
env.command("/fptbench custom 100 0.5 add")
H.check(Bench.IsRunning(), "custom benchmark is running")
H.eq(Bench.GetState(), "delay", "suite starts in delay phase")
H.check(not env.btn("run").enabled, "Run disabled while running")
H.check(not env.btn("quick").enabled, "Quick disabled while running")
H.check(env.btn("stop").enabled, "Stop enabled while running")
H.check(UI.IsShown(), "window shown for command-started run")

-- Payload starts showing during delay: exactly 100 additive sprites.
local _, view = env.refreshFrame()
local shown, additive, alphaBlend = 0, 0, 0
for _, f in ipairs(M.Frames()) do
	if f.parent == view then
		for _, tex in ipairs(f.textures) do
			if tex.path and tex.path:find("atlas.tga", 1, true) then
				if tex.visible then shown = shown + 1 end
				if tex.visible and tex.blend == "ADD" then additive = additive + 1 end
				if tex.visible and tex.blend == "BLEND" then alphaBlend = alphaBlend + 1 end
			end
		end
	end
end
H.eq(shown, 100, "only the scenario's sprite count is shown")
H.eq(additive, 100, "ADD blend applied to active sprites")
H.eq(alphaBlend, 0, "no alpha-blended sprites remain")

local labels = {}
local sawWarmup, sawMeasure = false, false
local finished = env.runUntil(function()
	local p = Bench.GetProgress()
	if p.phase == "warmup" then sawWarmup = true end
	if p.phase == "measure" then sawMeasure = true end
	if p.running and p.phase == "measure" then
		local footer
		for _, fs in ipairs(env.refreshFrame().fontStrings) do
			if fs.text and fs.text:find("Measuring", 1, true) then footer = fs.text end
		end
		if footer and not labels[footer] then labels[footer] = true end
	end
	return not Bench.IsRunning() and Bench.GetState() == "done"
end, 10)
H.check(finished, "custom benchmark finished within its time budget")
H.check(sawWarmup, "observed warmup phase")
H.check(sawMeasure, "observed measure phase")
H.check(next(labels) ~= nil, "footer showed Measuring status during the run")

local rep = Bench.GetReport()
H.check(rep ~= nil, "report produced")
H.eq(rep.interrupted, false, "report is complete")
H.eq(rep.schema, Bench.SCHEMA, "schema")
H.eq(rep.addonVersion, T.VERSION, "report records addon version")
H.eq(#rep.scenarios, 1, "one scenario")
local r = rep.scenarios[1]
H.eq(r.count, 100, "result sprite count")
H.eq(r.blend, "ADD", "result blend")
H.eq(r.blendOk, true, "blend mode accepted")
H.eq(r.over20, 0, "no frame over 20 ms")
H.eq(r.over33, 0, "no frame over 33 ms")
H.near(r.p50Ms, 1000 / 60, 0.02, "p50 is one 60 Hz frame")
H.near(r.p95Ms, 1000 / 60, 0.05, "p95 is one 60 Hz frame")
H.near(r.fps, 60, 0.2, "average FPS")
H.check(r.frames >= 29 and r.frames <= 31, "about 30 measured frames, got " .. tostring(r.frames))
H.near(r.seconds, r.frames / 60, 0.03, "measured seconds match frame count")
H.check(r.cpuAvgMs > 0.05, "CPU metric sees mock draw-call work, got " .. tostring(r.cpuAvgMs))
H.check(r.cpuP95Ms >= r.cpuAvgMs, "CPU p95 not below average")
H.check(r.cpuMaxMs >= r.cpuP95Ms, "CPU max not below p95")
H.check(r.texcoordUpdates >= 300 and r.texcoordUpdates <= 450, "churn touches about 1/8 of sprites per frame, got " .. tostring(r.texcoordUpdates))

-- Persistence and UI state after completion.
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(db.bench.last, rep, "last saved report is the finished report")
H.eq(#db.bench.history, 1, "history gained one entry")
H.check(db.bench.history[1] ~= rep, "history is an independent copy")
H.assertSerializable(db, "FlightpathTouhouDB")
H.check(env.btn("run").enabled, "Run re-enabled after finish")
H.check(not env.btn("stop").enabled, "Stop disabled after finish")
H.check(H.findMessage(env, "Benchmark complete: 1 scenarios"), "completion message printed")
H.check(H.findMessage(env, "custom: 60.0 fps"), "result line printed to chat")
H.check(H.findMessage(env, "alpha-640") == nil, "no unrelated scenario printed")

-- Further frames after completion must not alter the saved report or measure anything.
local before = r.frames
env.frames(20)
H.eq(Bench.GetReport().scenarios[1].frames, before, "idle frames do not change the report")
H.check(Bench.IsRunning() == false, "not running after completion")

-- Export lines are stable and line-oriented.
local lines = Bench.ExportReport(rep)
H.eq(#lines, 4, "export has header + client + config + one scenario")
H.contains(lines[1], "FPTBENCH|schema=1|addon=0.100.0|interrupted=false", "export header")
H.contains(lines[2], "FPTBENCH|client|screen=1920x1080|ui=1600x900|scale=1|maxFPS=120|maxFPSForeground=120|vsync=0", "export client")
H.contains(lines[3], "FPTBENCH|config|view=640x480|sprites=640|atlas=512", "export config")
H.contains(lines[4], "FPTBENCH|custom|count=100|blend=ADD|", "export scenario")
H.contains(lines[4], "fps=60.0", "export contains FPS")
env.command("/fptbench export")
H.check(H.findMessage(env, "FPTBENCH|custom|count=100"), "export command prints scenario line")

H.finish("metrics")
