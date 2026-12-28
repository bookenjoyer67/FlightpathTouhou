-- 0.36.0 F4 real-client performance tuning: deterministic render metrics,
-- pooled background cell tables, adaptive/capped background subdivision,
-- allocation-free bullet/item draw path, cached HUD/footer formatting and
-- guarded pooled-texture API updates.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

local function poolItemCount()
	local n = 0
	for _, pool in pairs(Play._GetTexturePools()) do n = n + #pool.items end
	return n
end

-- ------------------------------------------------------------ real pack mock render
if hasPack then
	Play.SetExtraUnlocked(true)
	H.check(Play.Open(), "play window opens for performance render check")
	H.eq(Play._GetPhase(), "menu", "menu phase at open")
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 45 do env.step(1 / 60) end

	local st = Play._GetRenderStats()
	H.check(st.bgCells ~= nil, "render stats expose bgCells")
	H.check(st.bgCells <= Bg.CELL_BUDGET, "bg cell count respects the per-frame budget, got " .. tostring(st.bgCells))
	H.eq(st.bgCells, st.bgVisible, "bgCells matches collected cells")
	H.check((st.bgDrawn or 0) <= (st.bgCells or 0), "bgDrawn <= collected cells")
	H.check((st.drawCalls or 0) >= (st.bgDrawn or 0), "drawCalls includes bg draws")
	H.check(st.bgBudget == Bg.CELL_BUDGET, "bgBudget reported")
	H.check(st.bgTolerance == Bg.CELL_TOLERANCE, "bgTolerance reported")
	H.check((Bg.CELL_TOLERANCE or 0) > 0, "adaptive bg tolerance configured")

	-- Direct repeated Render at the same visual tick must be idempotent: no
	-- pool growth, no texture property churn, no HUD/footer formatting churn.
	local poolsBefore = poolItemCount()
	local tcBefore, blendBefore, rotBefore, textBefore = env.M.texcoordCalls, env.M.blendCalls, env.M.rotationCalls, env.M.textCalls
	local perf = Play._GetPerfMetrics()
	local f0, pool0 = perf.frames, perf.poolCreated
	Play.Render()
	st = Play._GetRenderStats()
	H.eq(perf.frames, f0 + 1, "perf frame counter increments per Render")
	H.eq(st.poolCreated, 0, "steady Render creates no pooled textures")
	H.eq(perf.poolCreated, pool0, "cumulative poolCreated unchanged on steady Render")
	H.eq(poolItemCount(), poolsBefore, "texture pool item count unchanged on steady Render")
	H.eq(st.apiPoint, 0, "steady Render does no SetPoint pool updates")
	H.eq(st.apiSize, 0, "steady Render does no SetSize pool updates")
	H.eq(st.apiTexCoord, 0, "steady Render does no SetTexCoord pool updates")
	H.eq(st.apiColor, 0, "steady Render does no SetVertexColor pool updates")
	H.eq(st.apiBlend, 0, "steady Render does no blend updates")
	H.eq(st.apiRotate, 0, "steady Render does no rotation updates")
	H.eq(st.textUpdates, 0, "steady Render does no HUD text updates")
	H.eq(st.hudFormats, 0, "steady Render formats no HUD strings")
	H.eq(env.M.texcoordCalls - tcBefore, st.apiTexCoord, "mock SetTexCoord calls match apiTexCoord")
	H.eq(env.M.blendCalls - blendBefore, st.apiBlend, "mock SetBlendMode calls match apiBlend")
	H.eq(env.M.rotationCalls - rotBefore, st.apiRotate, "mock SetRotation calls match apiRotate")
	H.eq(env.M.textCalls - textBefore, st.textUpdates, "mock SetText calls match textUpdates")
	H.check((st.drawCalls or 0) > 0, "steady Render still draws the frame")

	-- HUD cache: changing score formats the string exactly once, then the
	-- following unchanged frame is free again.
	local oldScore = sim.score or 0
	sim.score = oldScore + 123456
	Play.Render()
	st = Play._GetRenderStats()
	H.check(st.hudFormats >= 1, "score change reformats HUD once")
	H.check(st.textUpdates >= 1, "score change updates HUD text once")
	H.eq(Play._GetHud().score:GetText(), T.Scores.FormatScore(sim.score), "HUD score text updated")
	Play.Render()
	st = Play._GetRenderStats()
	H.eq(st.hudFormats, 0, "unchanged score formats nothing on the next frame")
	H.eq(st.textUpdates, 0, "unchanged score updates no text on the next frame")
	sim.score = oldScore

	-- Footer cache: OpenUpdate steady frames skip rebuilding the status string.
	perf = Play._GetPerfMetrics()
	local ff0, fs0, ft0 = perf.footerFormats, perf.footerSkips, perf.textUpdates
	env.step(1 / 60)
	perf = Play._GetPerfMetrics()
	H.eq(perf.footerFormats, ff0, "steady OnUpdate does not rebuild footer text")
	H.check(perf.footerSkips > fs0, "steady OnUpdate uses the footer cache")
	H.check(perf.poolCreated == pool0, "steady OnUpdate creates no pool textures")

	-- Pause changes the footer once; a refreshed footer afterwards is cached.
	Play.Pause("paused")
	local ffPause = Play._GetPerfMetrics().footerFormats
	Play.RefreshSettings()
	local fsBefore = Play._GetPerfMetrics().footerSkips
	Play.RefreshSettings()
	perf = Play._GetPerfMetrics()
	H.eq(perf.footerFormats, ffPause, "unchanged paused footer is not reformatted")
	H.check(perf.footerSkips > fsBefore, "unchanged paused footer hits the cache")
	Play.Close()

	-- All stages: bounded background cells and idempotent steady Render.
	for sid = 1, 7 do
		Play.Open()
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local s = Play._GetSim()
		s.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local first = Play._GetRenderStats()
		H.check((first.bgCells or 0) <= Bg.CELL_BUDGET, "stage " .. sid .. " bgCells <= budget")
		H.check((first.bgCells or 0) > 0, "stage " .. sid .. " draws background cells")
		H.check(first.bgCoarsened ~= nil and first.bgDropped ~= nil, "stage " .. sid .. " reports bg adaptive stats")
		Play.Render()
		local second = Play._GetRenderStats()
		H.eq(second.poolCreated, 0, "stage " .. sid .. " steady render creates no textures")
		H.eq(second.apiPoint, 0, "stage " .. sid .. " steady render has no point churn")
		H.eq(second.apiTexCoord, 0, "stage " .. sid .. " steady render has no texcoord churn")
		H.eq(second.apiColor, 0, "stage " .. sid .. " steady render has no color churn")
		H.eq(second.textUpdates, 0, "stage " .. sid .. " steady render has no text churn")
		H.eq(second.hudFormats, 0, "stage " .. sid .. " steady render has no HUD formats")
		Play.Close()
	end

	-- Dense bullet stress: 300 active enemy bullets through the cached fast
	-- path; second unchanged frame does zero texture updates, moving them
	-- only updates their points.
	Play.Open()
	H.check(Play.SetStage(1), "stage 1 for dense bullet test")
	Play._GetButtons().resume:Click()
	local sim2 = Play._GetSim()
	sim2.autoAdvanceDialogue = true
	for _ = 1, 10 do env.step(1 / 60) end
	local combat = Play._GetCombat()
	local pool = combat.enemyBullets
	for i = 1, 300 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = 0
		b.x = 16 + (i % 120) * 1.8
		b.y = 24 + math.floor(i / 120) * 60 + (i % 7)
		b.angle = i * 0.07
		b.age = 10
		b.spriteOffset = 0
		b.color = 0
	end
	Play.Render() -- warms the bullet pool for the dense frame
	local dense = Play._GetRenderStats()
	H.check((dense.enemyBullets or 0) >= 300, "dense frame counts 300 enemy bullets, got " .. tostring(dense.enemyBullets))
	H.check(dense.poolCreated >= 0, "dense warm frame reports pool growth")
	local poolCountDense = poolItemCount()
	Play.Render()
	dense = Play._GetRenderStats()
	H.eq(dense.poolCreated, 0, "steady dense frame creates no textures")
	H.eq(poolItemCount(), poolCountDense, "dense pool size stable")
	H.eq(dense.apiPoint, 0, "steady dense frame does no point updates")
	H.eq(dense.apiTexCoord, 0, "fast bullet path does no texcoord churn")
	H.eq(dense.apiColor, 0, "fast bullet path does no color churn")
	H.eq(dense.textUpdates, 0, "dense frame updates no text")
	H.check((dense.drawCalls or 0) >= 300, "dense frame draws >= 300 calls")
	for i = 1, 300 do
		if pool[i] then pool[i].x = pool[i].x + 0.5 end
	end
	Play.Render()
	dense = Play._GetRenderStats()
	H.check((dense.apiPoint or 0) >= 300, "moving dense bullets updates their points")
	H.check((dense.apiPoint or 0) <= 360, "dense frame point updates bounded, got " .. tostring(dense.apiPoint))
	H.eq(dense.apiTexCoord, 0, "moving bullets still do no texcoord churn")
	Play.Close()

	-- Perf command summary/reset.
	env.command("/fpttouhou perf")
	local msg = H.findMessage(env, "Render perf:")
	H.check(msg ~= nil, "/fpttouhou perf prints a summary")
	H.contains(msg, "frames=", "perf summary includes frames")
	env.command("/fpttouhou perf reset")
	H.check(H.findMessage(env, "perf counters reset") ~= nil, "perf reset message")
	local reset = Play._GetPerfMetrics()
	H.eq(reset.frames, 0, "perf frames reset")
	H.eq(reset.drawCalls, 0, "perf drawCalls reset")
	H.eq(reset.poolCreated, 0, "perf poolCreated reset")
	H.contains(Play.GetPerfSummary(), "frames=0", "summary after reset")
end

-- ------------------------------------------------------------ synthetic STD tests
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = { [1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) } },
} } } })
local function makeStd(script, quads)
	local objQuads = {}
	for i, q in ipairs(quads) do
		objQuads[i] = { type = 0, anmScript = q.script or 1, pos = q.pos or { 192, 224, 0 }, size = q.size or { 0, 0 } }
	end
	return {
		objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = objQuads } },
		instances = { { id = 0, pos = { 0, 0, 0 } } },
		script = script or {},
	}
end

-- 1. CollectQuads reuses pooled cell tables when passed the same output buffer.
local bg = Bg.New(makeStd({}, { { script = 1 } }))
local buf = {}
local first = Bg.CollectQuads(bg, buf)[1]
H.check(first ~= nil, "flat synthetic cell emitted")
H.eq(Bg.lastStats.cells, 1, "lastStats reports cell count")
H.eq(Bg.lastStats.tolerance, Bg.CELL_TOLERANCE, "lastStats reports tolerance")
bg.posX = 25
local second = Bg.CollectQuads(bg, buf)[1]
H.check(rawequal(first, second), "CollectQuads reuses the same cell table object")
local expectedX = 184 - 25
H.near(second.x, expectedX, 1e-4, "reused cell table carries new geometry")

-- 2. Per-frame cell budget deterministically caps emitted cells.
local many = {}
for i = 1, 12 do many[i] = { script = 1, pos = { 64 + (i % 3) * 128, -276, 0 }, size = { 128, 128 } } end
local pitched = makeStd({ { frame = 0, op = 2, args = { 0, 500, 0.9 } } }, many)
bg = Bg.New(pitched)
Bg.Step(bg)
local oldBudget = Bg.CELL_BUDGET
Bg.CELL_TOLERANCE = 1e-9
local oldCells = #Bg.CollectQuads(bg, {})
Bg.CELL_TOLERANCE = 3.0
H.check(oldCells > 10, "pitched quads produce more than budget cells before cap, got " .. oldCells)
Bg.CELL_BUDGET = 10
local capped = Bg.CollectQuads(bg, {})
H.check(#capped <= 10, "cell budget caps emitted cells, got " .. #capped)
H.eq(Bg.lastStats.cells, #capped, "lastStats cells matches capped output")
H.check((Bg.lastStats.coarsened + Bg.lastStats.dropped) > 0, "budget coarsens/drops cells deterministically")
local capped2 = Bg.CollectQuads(bg, {})
H.eq(#capped2, #capped, "cell budget is deterministic across calls")
Bg.CELL_BUDGET = oldBudget
Bg.CELL_TOLERANCE = 3.0

-- 3. Adaptive detail never adds cells relative to the fixed-pixel grid.
Bg.CELL_TOLERANCE = 1e-9
local fixedGrid = #Bg.CollectQuads(bg, {})
Bg.CELL_TOLERANCE = 3.0
local adaptive = #Bg.CollectQuads(bg, {})
H.check(adaptive <= fixedGrid, "adaptive grid never exceeds fixed grid, got " .. adaptive .. " vs " .. fixedGrid)

-- 4. Out-of-plane rotated quad still subdivides into >= 2 cells (visual test).
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_ROTATION, -math.pi / 2, 0, 0), ins(0, OP.EXIT_HIDE) },
	},
} } } })
bg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 700, 0.7 } } },
	{ { script = 1, pos = { 192, -476, 0 }, size = { 96, 96 } } }))
Bg.Step(bg)
H.check(#Bg.CollectQuads(bg, {}) >= 2, "out-of-plane quad still subdivides")

-- 5. Render perf summary exists even without a rendered frame.
H.contains(Play.GetPerfSummary(), "frames=", "perf summary text available")

H.finish("perf_tuning")
