-- 0.55.0 render performance slice: division-free background AABB culling,
-- hoisted per-instance quad offsets, pass-1 resolved single-cell jobs,
-- incremental strip row edges with per-row bbox reuse, row-linear grid
-- vertex evaluation, sorted-check background sort fast path, lighter
-- background cell counters and specialized opaque bullet placement.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
if jit then jit.off() end

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

local KEYS = {
	"sheet", "x", "y", "w", "h", "u0", "v0", "u1", "v1",
	"r", "g", "b", "a", "blendAdd", "z", "zLevel", "fog", "vz", "billboard",
}
local function assertSameCells(a, b, msg)
	H.eq(#a, #b, msg .. " cell count")
	for i = 1, #a do
		local qa, qb = a[i], b[i]
		for k = 1, #KEYS do
			local key = KEYS[k]
			if qa[key] ~= qb[key] then
				error(string.format("FAIL: %s cell %d field %s (%s vs %s)",
					msg, i, key, tostring(qa[key]), tostring(qb[key])), 2)
			end
		end
	end
end

-- ------------------------------------------------ sorted sort fast path
local sortFn = Play._GetRenderCaches().sortBackgroundCells
local sc = {
	{ x = 0, y = 0, w = 4, h = 4, z = 2, zLevel = 0 },
	{ x = 1, y = 1, w = 4, h = 4, z = 2, zLevel = 1 },
	{ x = 2, y = 2, w = 4, h = 4, z = 3, zLevel = 0 },
}
local same = sortFn(sc)
H.check(same == sc, "sorted fast path returns same array")
H.eq(sc[1].x, 0, "sorted fast path keeps cell 1")
H.eq(sc[3].z, 3, "sorted fast path keeps cell 3")
local unsorted = {
	{ x = 10, y = 0, w = 4, h = 4, z = 5, zLevel = 0 },
	{ x = 11, y = 0, w = 4, h = 4, z = 1, zLevel = 2 },
	{ x = 12, y = 0, w = 4, h = 4, z = 1, zLevel = 1 },
	{ x = 13, y = 0, w = 4, h = 4, z = 1, zLevel = 1 },
	{ x = 14, y = 0, w = 4, h = 4, z = 0, zLevel = 9 },
}
sortFn(unsorted)
H.eq(unsorted[1].z, 0, "unsorted cells sort by z/zLevel")
H.eq(unsorted[2].z, 1, "unsorted z=1 run starts")
H.eq(unsorted[2].zLevel, 1, "z=1 level 1 before level 2")
H.eq(unsorted[3].zLevel, 1, "equal run stability keeps level-1 neighbors")
H.eq(unsorted[4].zLevel, 2, "z=1 level 2 follows")
H.eq(unsorted[5].z, 5, "largest z last")
H.check(Play._GetRenderCaches().bgSortScratch ~= nil, "sort scratch created")

-- ------------------------------------------------ synthetic pitched cells
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = { [1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_ROTATION, -math.pi / 2, 0, 0), ins(0, OP.EXIT_HIDE) } },
} } } })
local function makeStd(quads, instances, script, size)
	local objQuads = {}
	for i, q in ipairs(quads) do
		objQuads[i] = {
			type = 0, anmScript = q.script or 1,
			pos = q.pos or { 0, 0, 0 }, size = q.size or { 16, 16 },
		}
	end
	return {
		objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = size or { 0, 0, 0 }, quads = objQuads } },
		instances = instances,
		script = script or {},
	}
end
local pitch = { { frame = 0, op = 2, args = { 0, 500, 0.9 } } }
-- Single-cell job resolved in pass 1: flat camera + centred quad.
local bg1 = Bg.New(makeStd({ { script = 1, pos = { 0, 0, 0 } } }, { { id = 0, pos = { 192, 224, 0 } } }, {}))
local cells1 = Bg.CollectQuads(bg1, {})
H.eq(#cells1, 1, "pitched single quad emits one cell")
H.eq(Bg.lastStats.cells, 1, "single cell stats")
H.check(cells1[1].w > 0 and cells1[1].h > 0, "single cell positive size")
H.check(cells1[1].fog >= 0 and cells1[1].fog <= 1, "single cell fog in range")
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local cells1off = Bg.CollectQuads(bg1, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(cells1, cells1off, "single-cell cull parity")

-- Tall pitched quad: multi-row strip job (incremental row edges + row bboxes).
local bgTall = Bg.New(makeStd(
	{ { script = 1, pos = { 192, -276, 0 }, size = { 128, 512 } } },
	{ { id = 0, pos = { 0, 0, 0 } } }, pitch))
Bg.Step(bgTall)
local tall = Bg.CollectQuads(bgTall, {})
H.check(#tall >= 2, "tall pitched quad subdivides into strips, got " .. #tall)
local uMinY, uMaxY = 1e30, -1e30
for _, c in ipairs(tall) do
	H.check(c.w > 0 and c.h > 0, "strip cell positive size")
	H.check(c.x == c.x and c.y == c.y and c.u0 == c.u0, "strip cell finite")
	if c.y < uMinY then uMinY = c.y end
	if c.y + c.h > uMaxY then uMaxY = c.y + c.h end
end
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local tallOff = Bg.CollectQuads(bgTall, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(tall, tallOff, "strip-cell cull parity")
H.check(uMaxY - uMinY > 10, "strip union covers projected height")

-- Out-of-plane rotated quad via pitched camera: grid-vertex path.
local bgGrid = Bg.New(makeStd(
	{ { script = 2, pos = { 192, -476, 0 }, size = { 96, 96 } } },
	{ { id = 0, pos = { 0, 0, 0 } } },
	{ { frame = 0, op = 2, args = { 0, 700, 0.7 } } }))
Bg.Step(bgGrid)
local grid = Bg.CollectQuads(bgGrid, {})
H.check(#grid >= 2, "out-of-plane quad emits grid cells, got " .. #grid)
for _, c in ipairs(grid) do
	H.check(c.w > 0 and c.h > 0, "grid cell positive size")
	H.check(c.x == c.x and c.y == c.y, "grid cell finite")
end
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local gridOff = Bg.CollectQuads(bgGrid, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(grid, gridOff, "grid-cell cull parity")

-- ------------------------------------------------ real pack steady render
if hasPack then
	Play.SetExtraUnlocked(true)
	local expectDraws = { [1] = 252, [2] = 84, [3] = 219, [4] = 208, [5] = 232, [6] = 158, [7] = 232 }
	for sid = 1, 7 do
		H.check(Play.Open(), "open stage " .. sid)
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local st = Play._GetRenderStats()
		H.eq(st.bgCells, expectDraws[sid], "stage " .. sid .. " background cell count")
		H.eq(st.bgVisible, st.bgCells, "stage " .. sid .. " visible equals emitted cells")
		H.check((st.bgInstCulled or 0) > 0, "stage " .. sid .. " instance culling still active")
		H.check((st.bgCulled or 0) > 0, "stage " .. sid .. " quad culling still active")
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady no point churn")
		H.eq(st2.apiSize, 0, "stage " .. sid .. " steady no size churn")
		H.eq(st2.apiTexCoord, 0, "stage " .. sid .. " steady no texcoord churn")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady no color churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady no blend churn")
		H.eq(st2.apiRotate, 0, "stage " .. sid .. " steady no rotation churn")
		H.eq(st2.apiShow, 0, "stage " .. sid .. " steady no show churn")
	end
	-- Culling on/off emits byte-identical cells after the division-free cull.
	H.check(Play.Open(), "reopen for cull parity")
	H.check(Play.SetStage(7), "select stage 7 for cull parity")
	Play._GetButtons().resume:Click()
	local sim7 = Play._GetSim()
	sim7.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	Play.Render()
	local v = Play._GetVisual()
	local on = Bg.CollectQuads(v.bg, {})
	local onStats = { Bg.lastStats.cells, Bg.lastStats.culled, Bg.lastStats.instancesCulled }
	Bg.INSTANCE_CULL = false
	Bg.QUAD_CULL = false
	local off = Bg.CollectQuads(v.bg, {})
	Bg.INSTANCE_CULL = true
	Bg.QUAD_CULL = true
	assertSameCells(on, off, "stage 7 cull parity after optimization")
	Bg.INSTANCE_CULL = true
	Bg.QUAD_CULL = true
	local again = Bg.CollectQuads(v.bg, {})
	H.eq(#again, onStats[1], "stage 7 cell stat matches")
	H.eq(Bg.lastStats.culled, onStats[2], "stage 7 cull stat stable")
	H.eq(Bg.lastStats.instancesCulled, onStats[3], "stage 7 instance cull stat stable")
end

H.finish("render_slice6")
