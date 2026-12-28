-- Complete full suite in the deterministic 60 Hz mock: baseline scenarios,
-- hidden-view measurement, real BLEND alpha, baseline deltas and export.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local env = H.boot({ apiCostMs = 0.0015 })
local M, T, UI, Bench = env.M, env.T, env.UI, env.Bench

local function visibleSpriteState()
	local _, view = env.refreshFrame()
	local total, additive, blended = 0, 0, 0
	for _, f in ipairs(M.Frames()) do
		if f.parent == view then
			for _, tex in ipairs(f.textures) do
				if tex.path and tex.path:find("atlas.tga", 1, true) and tex.visible then
					total = total + 1
					if tex.blend == "ADD" then additive = additive + 1 end
					if tex.blend == "BLEND" then blended = blended + 1 end
				end
			end
		end
	end
	return total, additive, blended
end

local expected = {
	["bare-0"] = { count = 0, shown = false, blend = "NONE" },
	["base-0"] = { count = 0, shown = true, blend = "NONE" },
	["add-100"] = { count = 100, shown = true, blend = "ADD" },
	["add-250"] = { count = 250, shown = true, blend = "ADD" },
	["add-400"] = { count = 400, shown = true, blend = "ADD" },
	["add-640"] = { count = 640, shown = true, blend = "ADD" },
	["alpha-640"] = { count = 640, shown = true, blend = "BLEND" },
	["base-0-end"] = { count = 0, shown = true, blend = "NONE" },
}

env.command("/fptbench run")
H.check(Bench.IsRunning(), "full suite running")
H.eq(Bench.GetProgress().total, 8, "full suite has eight scenarios")

local seen, order = {}, {}
local function checkCurrentScenario()
	local p = Bench.GetProgress()
	if not p.running then return end
	if not seen[p.label] then
		seen[p.label] = true
		order[#order + 1] = p.label
		local exp = expected[p.label]
		H.check(exp ~= nil, "unexpected scenario label " .. tostring(p.label))
		H.eq(p.count, exp.count, p.label .. " count")
		H.eq(p.blend, exp.blend, p.label .. " blend")
		local _, view = env.refreshFrame()
		H.eq(view:IsShown(), exp.shown, p.label .. " view visibility")
		if exp.shown then
			local total, additive, blended = visibleSpriteState()
			H.eq(total, exp.count, p.label .. " visible sprite count")
			if exp.blend == "ADD" then
				H.eq(additive, exp.count, p.label .. " sprites use ADD")
				H.eq(blended, 0, p.label .. " no BLEND sprites")
			elseif exp.blend == "BLEND" then
				H.eq(blended, exp.count, p.label .. " sprites use BLEND")
				H.eq(additive, 0, p.label .. " no ADD sprites")
			end
		end
	end
end

-- Drive with OnUpdate hooks: inspect after each step while the scenario label is stable.
local done = false
for _ = 1, 60 * 60 do
	env.step(1 / 60)
	checkCurrentScenario()
	if Bench.GetState() == "done" and not Bench.IsRunning() then
		done = true
		break
	end
end
H.check(done, "full suite completed within 60 simulated seconds")
H.eq(#order, 8, "all eight scenarios were observed")
local expectedOrder = { "bare-0", "base-0", "add-100", "add-250", "add-400", "add-640", "alpha-640", "base-0-end" }
for i = 1, #expectedOrder do H.eq(order[i], expectedOrder[i], "scenario order " .. i) end

local rep = Bench.GetReport()
H.check(rep and not rep.interrupted, "full report complete")
H.eq(#rep.scenarios, 8, "full report has eight results")
H.eq(rep.config.currentBare, nil, "temporary flags not persisted in config")
H.eq(rep.config.currentBlend, nil, "temporary blend flag not persisted")

for i = 1, #rep.scenarios do
	local r = rep.scenarios[i]
	local exp = expected[r.id]
	H.eq(r.blendOk, true, r.id .. " blend accepted")
	H.eq(r.count, exp.count, r.id .. " result count")
	H.eq(r.blend, exp.blend, r.id .. " result blend")
	H.near(r.fps, 60, 0.25, r.id .. " FPS")
	H.check(r.frames >= 238 and r.frames <= 243, r.id .. " measured frames ~240, got " .. tostring(r.frames))
	H.near(r.p50Ms, 1000 / 60, 0.02, r.id .. " p50")
	H.eq(r.over33, 0, r.id .. " no frames over 33 ms")
end

local r = {}
for i = 1, #rep.scenarios do r[rep.scenarios[i].id] = rep.scenarios[i] end
H.check(r["bare-0"].cpuAvgMs < r["base-0"].cpuAvgMs, "bare-0 CPU below base-0")
H.check(r["base-0"].cpuAvgMs < r["add-100"].cpuAvgMs, "base-0 CPU below add-100")
H.check(r["add-100"].cpuAvgMs < r["add-640"].cpuAvgMs, "CPU grows with sprite count")
H.check(r["alpha-640"].texcoordUpdates > r["add-250"].texcoordUpdates * 2, "alpha-640 churns the atlas")
H.eq(r["base-0"].texcoordUpdates, 0, "base-0 no atlas churn")
H.eq(r["bare-0"].texcoordUpdates, 0, "bare-0 no atlas churn")
H.check(r["add-640"].texcoordUpdates > 18000 and r["add-640"].texcoordUpdates < 20400, "add-640 texcoord volume ~19200")

H.check(r["base-0"].vsBaseP50Ms == nil, "base-0 has no self-delta")
H.check(r["add-640"].vsBaseP50Ms ~= nil, "add-640 has baseline delta")
H.near(r["add-640"].vsBaseP50Ms, 0, 0.01, "deterministic mock p50 delta is zero")
H.near(r["add-640"].vsBaseFps, 0, 0.01, "deterministic mock FPS delta is zero")
H.check(r["bare-0"].vsBaseP50Ms ~= nil, "bare-0 has delta against loaded baseline")
H.check(r["base-0-end"].vsBaseP50Ms ~= nil, "base-0-end has drift delta")

-- Client info includes both FPS caps.
H.eq(rep.client.maxFPS, "120", "maxFPS captured")
H.eq(rep.client.maxFPSForeground, "120", "maxFPSForeground captured")
H.eq(rep.client.vsync, "0", "vsync captured")

-- UI restored, report saved and serializable.
H.check(UI._GetView():IsShown(), "view restored after suite")
H.eq(rawget(_G, "FlightpathTouhouDB").bench.last, rep, "full report saved")
H.eq(#rawget(_G, "FlightpathTouhouDB").bench.history, 1, "one history entry")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "FlightpathTouhouDB")
H.check(env.btn("run").enabled, "Run re-enabled")
H.check(not env.btn("stop").enabled, "Stop disabled")

-- Chat output carries caps, deltas and the real alpha mode without invalid flags.
local clientLine = H.findMessage(env, "client: screen=")
H.contains(clientLine, "maxFPSForeground=120", "chat client line includes foreground cap")
local addLine = H.findMessage(env, "add-640: 60.0 fps")
H.check(addLine ~= nil, "chat add-640 line printed")
H.contains(addLine, "vs base-0: p50 +0.00 ms, +0.0 fps", "chat add-640 line includes delta")
local baseLine = H.findMessage(env, "base-0: 60.0 fps")
H.check(baseLine ~= nil, "chat base-0 line printed")
H.check(not baseLine:find("vs base-0", 1, true), "base-0 line has no self-delta")
local alphaLine = H.findMessage(env, "alpha-640: 60.0 fps")
H.check(alphaLine ~= nil, "chat alpha-640 line printed")
H.check(not alphaLine:find("INVALID", 1, true), "valid alpha run is not flagged invalid")
H.contains(alphaLine, "vs base-0:", "alpha line has delta")

-- Export: header + client + config + 8 scenarios.
local lines = Bench.ExportReport(rep)
H.eq(#lines, 11, "export line count")
H.contains(lines[1], "FPTBENCH|schema=1|addon=0.100.0|interrupted=false", "export header version")
H.contains(lines[2], "maxFPS=120|maxFPSForeground=120|vsync=0", "export client caps")
local byPrefix = {}
for i = 4, #lines do
	local id = lines[i]:match("^FPTBENCH|([^|]+)|")
	byPrefix[id] = lines[i]
end
H.check(byPrefix["base-0"] ~= nil and not byPrefix["base-0"]:find("vsbase", 1, true), "base-0 export has no delta")
H.contains(byPrefix["add-640"], "|blend=ADD|", "add-640 export blend")
H.contains(byPrefix["add-640"], "|vsbase_p50=+0.00|vsbase_fps=+0.00", "add-640 export delta")
H.contains(byPrefix["alpha-640"], "|blend=BLEND|", "alpha-640 export uses BLEND")
H.contains(byPrefix["alpha-640"], "|blend_ok=true", "alpha-640 export valid")
H.check(byPrefix["base-0-end"] ~= nil and byPrefix["base-0-end"]:find("vsbase_p50=", 1, true) ~= nil, "base-0-end export has drift delta")

H.finish("full_suite")
