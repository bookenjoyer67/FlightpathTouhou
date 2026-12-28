-- 0.42.0 optional-extra slice: finer intra-cell background substeps. The STD
-- background renderer spends spare per-frame cell budget on finer adaptive
-- cells bounded by the 256-cell budget and per-quad caps, reducing intra-cell
-- perspective/taper distortion while keeping all existing perf bounds intact.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

H.check(Bg.SUBSTEP_TOLERANCE > 0, "finer substep tolerance configured")
H.check(Bg.MAX_SUBGRID >= Bg.MAX_GRID, "substep grid cap bounded above base grid")
H.check(Bg.MAX_SUBSTRIPS >= Bg.MAX_STRIPS, "substep strip cap bounded above base strips")
H.eq(Bg.CELL_BUDGET, 256, "per-frame cell budget unchanged")

-- ------------------------------------------------------------ synthetic STD tests
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_ROTATION, -math.pi / 2, 0, 0), ins(0, OP.EXIT_HIDE) },
	},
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

-- 1. Disabling the substep pass reproduces the 0.36.0 coarse cell count;
--    enabling it refines the pitched quad further within bounded caps and
--    reduces the per-cell UV/perspective step (narrower cells).
local oldSub = Bg.SUBSTEP_TOLERANCE
local pitchedStd = makeStd({ { frame = 0, op = 2, args = { 0, 500, 0.9 } } },
	{ { script = 1, pos = { 192, -276, 0 }, size = { 128, 128 } } })
local bg = Bg.New(pitchedStd)
Bg.Step(bg)
Bg.SUBSTEP_TOLERANCE = 0
local baseQuads = Bg.CollectQuads(bg, {})
local baseCount = #baseQuads
H.eq(Bg.lastStats.refined, 0, "substeps disabled reports zero refined cells")
H.check(baseCount >= 1, "coarse pitched quad emits cells")
Bg.SUBSTEP_TOLERANCE = oldSub
local fineQuads = Bg.CollectQuads(bg, {})
local fineCount = #fineQuads
H.check(fineCount > baseCount, "substeps refine pitched quad when budget allows: " .. fineCount .. " vs " .. baseCount)
H.eq(Bg.lastStats.refined, fineCount - baseCount, "lastStats.refined counts added cells")
H.eq(Bg.lastStats.cells, fineCount, "lastStats.cells matches emitted cells")
H.eq(Bg.lastStats.substepTolerance, Bg.SUBSTEP_TOLERANCE, "lastStats reports substep tolerance")
local function maxVSpan(cells)
	local m = 0
	for _, q in ipairs(cells) do
		local dv = math.abs(q.v1 - q.v0)
		if dv > m then m = dv end
	end
	return m
end
local function maxHSpan(cells)
	local m = 0
	for _, q in ipairs(cells) do
		local du = math.abs(q.u1 - q.u0)
		if du > m then m = du end
	end
	return m
end
H.check(maxVSpan(fineQuads) < maxVSpan(baseQuads) - 1e-9, "refined cells have narrower vertical UV spans")
H.check(maxHSpan(fineQuads) <= maxHSpan(baseQuads) + 1e-9, "refined cells do not widen horizontal UV spans")
-- Cell union still covers the projected quad bbox.
local function bbox(cells)
	local x0, y0, x1, y1 = 1e30, 1e30, -1e30, -1e30
	for _, q in ipairs(cells) do
		if q.x < x0 then x0 = q.x end
		if q.y < y0 then y0 = q.y end
		if q.x + q.w > x1 then x1 = q.x + q.w end
		if q.y + q.h > y1 then y1 = q.y + q.h end
	end
	return x0, y0, x1, y1
end
local bx0, by0, bx1, by1 = bbox(baseQuads)
local fx0, fy0, fx1, fy1 = bbox(fineQuads)
H.near(fx0, bx0, 0.05, "refined union left matches base projection")
H.near(fx1, bx1, 0.05, "refined union right matches base projection")
H.near(fy0, by0, 0.05, "refined union top matches base projection")
H.near(fy1, by1, 0.05, "refined union bottom matches base projection")

-- 2. Refinement never exceeds the per-frame budget, is deterministic, and
--    never drops visible base cells on stages that fit the budget.
local many = {}
for i = 1, 10 do many[i] = { script = 1, pos = { 192, -276, 0 }, size = { 128, 128 } } end
bg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 500, 0.9 } } }, many))
Bg.Step(bg)
local oldBudget = Bg.CELL_BUDGET
Bg.CELL_BUDGET = 24
local tight = Bg.CollectQuads(bg, {})
H.check(#tight <= 24, "substeps respect a tight cell budget, got " .. #tight)
H.eq(Bg.lastStats.cells, #tight, "tight budget stats match")
local tight2 = Bg.CollectQuads(bg, {})
H.eq(#tight2, #tight, "tight budget refinement is deterministic")
Bg.CELL_BUDGET = oldBudget

-- 3. Fair refinement: spare cells are shared across quads rather than spent
--    all on the first quad.
bg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 500, 0.9 } } }, {
	{ script = 1, pos = { 192, -276, 0 }, size = { 128, 128 } },
	{ script = 1, pos = { 192, -276, 50 }, size = { 128, 128 } },
}))
Bg.Step(bg)
Bg.SUBSTEP_TOLERANCE = 0
local bothBase = Bg.CollectQuads(bg, {})
Bg.SUBSTEP_TOLERANCE = oldSub
local perZBase = {}
for _, q in ipairs(bothBase) do
	local k = math.floor((q.z or 0) + 0.5)
	perZBase[k] = (perZBase[k] or 0) + 1
end
Bg.CELL_BUDGET = #bothBase + 2
local shared = Bg.CollectQuads(bg, {})
Bg.CELL_BUDGET = oldBudget
local perZFine = {}
for _, q in ipairs(shared) do
	local k = math.floor((q.z or 0) + 0.5)
	perZFine[k] = (perZFine[k] or 0) + 1
end
local sawBase, grewBoth = 0, true
for k, baseN in pairs(perZBase) do
	sawBase = sawBase + 1
	if (perZFine[k] or 0) <= baseN then grewBoth = false end
end
H.check(sawBase >= 2, "synthetic two-depth quads grouped by depth")
H.check(grewBoth, "spare budget refines both quads fairly")

-- 4. Per-quad caps bound refinement even with unlimited budget; out-of-plane
--    3D quads still refine within the bounded grid caps.
bg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 600, 0.8 } } },
	{ { script = 1, pos = { 192, -276, 0 }, size = { 256, 256 } } }))
Bg.Step(bg)
Bg.CELL_BUDGET = 0
Bg.CELL_TOLERANCE = 1e-9
local maxPitched = Bg.CollectQuads(bg, {})
H.check(#maxPitched <= Bg.MAX_SUBSTRIPS, "pitched substep cap bounds cells, got " .. #maxPitched)
H.check(Bg.lastStats.refined > 0, "unlimited-budget refinement used")
Bg.CELL_TOLERANCE = 3.0
bg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 700, 0.7 } } },
	{ { script = 2, pos = { 192, -476, 0 }, size = { 256, 256 } } }))
Bg.Step(bg)
Bg.CELL_TOLERANCE = 1e-9
local maxRot = Bg.CollectQuads(bg, {})
H.check(#maxRot <= Bg.MAX_SUBGRID * Bg.MAX_SUBGRID, "out-of-plane substep cap bounds cells, got " .. #maxRot)
H.check(#maxRot >= 2, "out-of-plane quad still subdivides")
Bg.CELL_TOLERANCE = 3.0
Bg.CELL_BUDGET = oldBudget
Bg.SUBSTEP_TOLERANCE = oldSub

-- ------------------------------------------------------------ real pack mock render
if hasPack then
	Play.SetExtraUnlocked(true)
	Play.ResetPerf()
	local baseByStage, fineByStage = {}, {}
	local refinedSomewhere = false
	for sid = 1, 7 do
		H.check(Play.Open(), "open for stage " .. sid .. " substeps")
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 20 do env.step(1 / 60) end
		Play.Render()
		local st = Play._GetRenderStats()
		local v = Play._GetVisual()
		H.check(st.bgCells <= Bg.CELL_BUDGET, "stage " .. sid .. " bgCells <= budget")
		H.check((st.bgRefined or 0) > 0, "stage " .. sid .. " spent spare budget on finer substeps")
		H.eq(st.bgRefined, Bg.lastStats.refined, "stage " .. sid .. " bgRefined matches lastStats")
		H.eq(Bg.lastStats.dropped, 0, "stage " .. sid .. " refinement never drops base cells")
		H.eq(st.bgSubstepTolerance, Bg.SUBSTEP_TOLERANCE, "stage " .. sid .. " reports substep tolerance")
		local savedSub = Bg.SUBSTEP_TOLERANCE
		Bg.SUBSTEP_TOLERANCE = 0
		local baseCells = #Bg.CollectQuads(v.bg, {})
		Bg.SUBSTEP_TOLERANCE = savedSub
		local fineCells = #Bg.CollectQuads(v.bg, {})
		H.eq(fineCells, st.bgCells, "stage " .. sid .. " render cells match direct collect")
		H.check(fineCells >= baseCells, "stage " .. sid .. " substeps only add cells")
		H.check(fineCells <= Bg.CELL_BUDGET, "stage " .. sid .. " substeps stay within budget")
		baseByStage[sid], fineByStage[sid] = baseCells, fineCells
		if fineCells > baseCells then refinedSomewhere = true end
		-- Steady render remains churn-free after the refinement pass.
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(st2.poolCreated, 0, "stage " .. sid .. " steady frame creates no textures")
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady frame has no point churn")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady frame has no color churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady frame has no blend churn")
		Play.Close()
	end
	H.check(refinedSomewhere, "real-pack stages use finer substeps")
	H.check(fineByStage[1] <= Bg.CELL_BUDGET, "Stage 1 refined cell count bounded by budget")
	H.check(fineByStage[1] > 60, "Stage 1 keeps rich background cell detail")
	H.check(baseByStage[1] < fineByStage[1], "Stage 1 count grows from coarse baseline")
	H.check(fineByStage[3] > baseByStage[3], "Stage 3 sky/walls refined")
	H.check(fineByStage[4] > baseByStage[4], "Stage 4 floor/ceiling refined")
	local perf = Play._GetPerfMetrics()
	H.check((perf.bgRefinedTotal or 0) > 0, "cumulative bgRefinedTotal counted")
	H.contains(Play.GetPerfSummary(), "bgRefined=", "perf summary includes bgRefined")
end

H.finish("bg_substeps")
