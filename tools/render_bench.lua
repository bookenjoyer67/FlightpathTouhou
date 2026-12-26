-- Offline dense-frame render benchmark for Flightpath Touhou (dev tool).
-- Boots the addon against the local private data pack with the mock WoW client,
-- fills each stage with a dense bullet/item/laser/particle/spell-cloud scene,
-- renders it repeatedly and reports the deterministic render counters plus
-- LuaJIT CPU time and allocation churn per Render frame.
--
-- Run from the repo root:  luajit tools/render_bench.lua [frames] [stages]
local root = debug.getinfo(1, "S").source:sub(2):match("^(.*)/tools/[^/]+$") or "."
local H = dofile(root .. "/tests/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end
if not hasPack then
	io.stderr:write("render_bench: local data pack missing (" .. H.DATA_DIR .. ")\n")
	os.exit(2)
end

local FRAMES = tonumber(arg and arg[1]) or 120
local stageArg = arg and arg[2]
local stages = {}
if stageArg and stageArg ~= "" then
	for n in tostring(stageArg):gmatch("%d+") do stages[#stages + 1] = tonumber(n) end
else
	stages = { 1, 2, 3, 4, 5, 6, 7 }
end

local env = H.boot({ dataPack = true, apiCostMs = 0.001 })
local T = env.T
local Play, Anm = T.Play, T.Anm
Play.SetExtraUnlocked(true)

local function measure(stageId, moving)
	Play.Open()
	assert(Play.SetStage(stageId), "select stage " .. stageId)
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	local combat = Play._GetCombat()
	Play.Render()
	local visual = Play._GetVisual()

	-- 400 active bullets distributed across all 10 templates.
	local pool = combat.enemyBullets
	for i = 1, 400 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 8 + ((i - 1) % 25) * 15.2
		b.y = 8 + (math.floor((i - 1) / 25) % 25) * 17.4
		b.angle = i * 0.11
		b.age = 10
		b.spriteOffset = i % 4
		b.color = 0
	end
	-- 80 active items (all seven item types).
	for i = 1, 80 do
		combat:spawnItem(12 + (i % 20) * 18, 12 + (math.floor(i / 20) % 4) * 40, i % 7, 0)
	end
	-- 8 active lasers covering width growth, fading and origin orbs.
	for i = 1, 8 do
		local l = combat.lasers[i]
		l.props = nil
		l.pos = { x = 30 + (i - 1) * 44, y = 12 }
		l.angle = (i - 1) * 0.7
		l.speed = 0
		l.startOffset = (i % 2 == 0) and 0 or 12
		l.endOffset = 360
		l.startLength = 360
		l.width = 18 + i
		l.startTime = 30
		l.duration = 300
		l.endTime = 30
		l.timer = 10 + i
		l.state = (i % 2 == 0) and 0 or 2
		l.flags = 0
		l.color = i - 1
		l.sprite = i % 4
		l.active = true
		l.inUse = true
	end
	-- 40 particle / effect visuals covering normal, spark, bubble, spell and
	-- bat-tail scripts (bullet_fx scripts 3,4,5,9,10,15,18,19).
	local fxScripts = { 3, 4, 5, 9, 10, 15, 18, 19 }
	visual.fx = {}
	for i = 1, 40 do
		local vm = Anm.NewVM("bullet_fx", fxScripts[(i - 1) % #fxScripts + 1])
		Anm.Step(vm)
		vm.visible = true
		visual.fx[i] = {
			kind = (fxScripts[(i - 1) % #fxScripts + 1] == 19) and 19 or 4,
			vm = vm,
			timer = 0, initialized = true,
			pos1x = 16 + (i * 37) % 340,
			pos1y = 16 + (i * 53) % 400,
		}
	end
	-- Spellcard declaration cloud background + banner.
	sim.spellcardActive = true
	sim.spellcardCount = (sim.spellcardCount or 0) + 1
	local spvm = Anm.NewVM(visual.effectsKey or "effects", 0)
	Anm.Step(spvm)
	spvm.visible = true
	spvm.a = 220
	visual.spellVM = spvm
	-- Warm frame: grows pools to steady size and JIT-warms the draw path.
	Play.Render()
	for _ = 1, 30 do Play.Render() end

	local frames = FRAMES
	-- Measure CPU/allocation over frames with GC stopped; moving mode shifts
	-- every bullet each frame so SetPoint updates are included.
	local m0 = collectgarbage("count")
	local t0 = os.clock()
	local api0 = debugprofilestop()
	collectgarbage("stop")
	for f = 1, frames do
		if moving then
			for i = 1, 400 do
				local b = pool[i]
				if b then b.x = b.x + ((i % 3) - 1) * 0.3; b.y = b.y + 0.17 end
			end
		end
		Play.Render()
	end
	local cpu = (os.clock() - t0) * 1000
	local api = debugprofilestop() - api0
	local m1 = collectgarbage("count")
	collectgarbage("restart")
	collectgarbage("collect")
	local allocB = (m1 - m0) * 1024 / frames

	local perf = Play._GetPerfMetrics()
	local st = Play._GetRenderStats()
	local res = {
		stage = stageId, moving = moving, frames = frames,
		cpuMs = cpu / frames, apiMs = api / frames, allocB = allocB,
		bgCells = st.bgCells or 0, bgDrawn = st.bgDrawn or 0, bgFogAdd = st.bgFogAdd or 0,
		drawCalls = st.drawCalls or 0,
		bullets = st.enemyBullets or 0, items = st.items or 0, lasers = st.lasers or 0,
		effects = st.effects or 0, enemies = st.enemies or 0,
		apiPoint = st.apiPoint or 0, apiSize = st.apiSize or 0,
		apiTexCoord = st.apiTexCoord or 0, apiColor = st.apiColor or 0,
		apiBlend = st.apiBlend or 0, apiRotate = st.apiRotate or 0,
		apiShow = st.apiShow or 0, apiHide = st.apiHide or 0,
		poolCreated = st.poolCreated or 0,
		hudFmt = st.hudFormats or 0, text = st.textUpdates or 0,
	}
	Play.Close()
	return res
end

local function fmtHex(n) return string.format("%.1f", n) end

print(string.format("render_bench frames=%d", FRAMES))
local cols = {
	{ "stage", "%5d", "stage" }, { "mode", "%-7s", "mode" },
	{ "cpu/f", "%6.3f", "cpuMs" }, { "api/f", "%6.3f", "apiMs" },
	{ "allocB/f", "%8.0f", "allocB" }, { "draws", "%5d", "drawCalls" },
	{ "bg", "%3d", "bgDrawn" }, { "fogAdd", "%6d", "bgFogAdd" },
	{ "bullets", "%8d", "bullets" }, { "items", "%5d", "items" },
	{ "lasers", "%6d", "lasers" }, { "fx", "%3d", "effects" },
	{ "point", "%5d", "apiPoint" }, { "size", "%5d", "apiSize" },
	{ "tc", "%5d", "apiTexCoord" }, { "color", "%5d", "apiColor" },
	{ "blend", "%5d", "apiBlend" }, { "rotate", "%4d", "apiRotate" },
	{ "show", "%4d", "apiShow" }, { "hide", "%4d", "apiHide" },
	{ "pool", "%4d", "poolCreated" }, { "hud", "%3d", "hudFmt" },
	{ "text", "%4d", "text" },
}
do
	local header = {}
	for i, c in ipairs(cols) do header[i] = c[1] end
	print(table.concat(header, " "))
end
for _, sid in ipairs(stages) do
	for _, mode in ipairs({ { false, "steady" }, { true, "moving" } }) do
		local r = measure(sid, mode[1])
		local args = {}
		for i, c in ipairs(cols) do
			if c[3] == "mode" then args[i] = mode[2] else args[i] = r[c[3]] end
		end
		local fmt = {}
		for i, c in ipairs(cols) do fmt[i] = c[2] end
		print(string.format(table.concat(fmt, " "), unpack(args)))
	end
end
