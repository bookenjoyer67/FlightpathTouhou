-- 0.56.0 render performance slice 8: specialized flat-yaw background path
-- (paired-z projection, constant-x strip jobs, precomputed quad/instance/object
-- cull bases, single-reciprocal strip rows, all-front grid fast path, inlined
-- opaque bullet placement, lighter fog-overlay cell draw path).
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

-- ------------------------------------------------ synthetic flat/pitched paths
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
local function makeStd(quads, instances, script)
	local objQuads = {}
	for i, q in ipairs(quads) do
		objQuads[i] = {
			type = 0, anmScript = q.script or 1,
			pos = q.pos or { 0, 0, 0 }, size = q.size or { 16, 16 },
		}
	end
	return {
		objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = objQuads } },
		instances = instances,
		script = script or {},
	}
end

-- Flat camera: axis-aligned quad emits one exact screen rect with paired-z
-- projection and flat object/quad cull bases; culling on/off is identical.
local flat = Bg.New(makeStd(
	{ { script = 1, pos = { 0, 0, 0 }, size = { 32, 48 } } },
	{ { id = 0, pos = { 192, 224, 0 } } }, {}))
local fc = Bg.CollectQuads(flat, {})
H.eq(#fc, 1, "flat camera emits one cell")
H.check(fc[1].w > 0 and fc[1].h > 0, "flat cell positive size")
H.near(fc[1].x + fc[1].w / 2, 192, 1e-6, "flat cell centred on quads x")
H.near(fc[1].y + fc[1].h / 2, 224, 1e-6, "flat cell centred on quads y")
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local fcOff = Bg.CollectQuads(flat, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(fc, fcOff, "flat-path cull parity")
local fcAgain = Bg.CollectQuads(flat, {})
assertSameCells(fc, fcAgain, "flat-path repeat determinism")

-- Pitched camera + tall quad: specialized kind-4 strip job (constant camera x,
-- shared row y/z, one reciprocal per row); contiguous rows stay finite and
-- cover the projected height, and cull on/off matches exactly.
local pitch = { { frame = 0, op = 2, args = { 0, 500, 0.9 } } }
local bgTall = Bg.New(makeStd(
	{ { script = 1, pos = { 192, -276, 0 }, size = { 128, 512 } } },
	{ { id = 0, pos = { 0, 0, 0 } } }, pitch))
Bg.Step(bgTall); Bg.Step(bgTall)
local tall = Bg.CollectQuads(bgTall, {})
H.check(#tall >= 2, "tall flat quad splits into strip cells, got " .. #tall)
local yMin, yMax = 1e30, -1e30
for _, c in ipairs(tall) do
	H.check(c.w > 0 and c.h > 0, "strip cell positive size")
	H.check(c.x == c.x and c.y == c.y, "strip cell finite")
	if c.y < yMin then yMin = c.y end
	if c.y + c.h > yMax then yMax = c.y + c.h end
end
H.check(yMax - yMin > 20, "strip cells cover projected height")
Bg.INSTANCE_CULL = false; Bg.QUAD_CULL = false
local tallOff = Bg.CollectQuads(bgTall, {})
Bg.INSTANCE_CULL = true; Bg.QUAD_CULL = true
assertSameCells(tall, tallOff, "strip path cull parity")

-- Out-of-plane rotated quad: all-front grid fast path (j.single) and a
-- near-straddling grid still emit finite cells without errors.
local bgGrid = Bg.New(makeStd(
	{ { script = 2, pos = { 192, -476, 0 }, size = { 96, 96 } } },
	{ { id = 0, pos = { 0, 0, 0 } } }, { { frame = 0, op = 2, args = { 0, 700, 0.7 } } }))
Bg.Step(bgGrid); Bg.Step(bgGrid)
local grid = Bg.CollectQuads(bgGrid, {})
H.check(#grid >= 2, "out-of-plane quad emits grid cells, got " .. #grid)
for _, c in ipairs(grid) do
	H.check(c.w > 0 and c.h > 0, "grid cell positive size")
	H.check(c.x == c.x and c.y == c.y, "grid cell finite")
end
Bg.INSTANCE_CULL = false; Bg.QUAD_CULL = false
local gridOff = Bg.CollectQuads(bgGrid, {})
Bg.INSTANCE_CULL = true; Bg.QUAD_CULL = true
assertSameCells(grid, gridOff, "grid path cull parity")

local bgNear = Bg.New(makeStd(
	{ { script = 2, pos = { 192, -276, 0 }, size = { 400, 900 } } },
	{ { id = 0, pos = { 0, 0, 0 } } }, { { frame = 0, op = 2, args = { 0, 700, 0.7 } } }))
Bg.Step(bgNear); Bg.Step(bgNear)
local nearCells = Bg.CollectQuads(bgNear, {})
for _, c in ipairs(nearCells) do
	H.check(c.x == c.x and c.y == c.y and c.w > 0 and c.h > 0, "near-clipped grid cell finite")
end

-- ------------------------------------------------ real pack render parity
if hasPack then
	Play.SetExtraUnlocked(true)
	local expectCells = { [1] = 252, [2] = 84, [3] = 219, [4] = 208, [5] = 232, [6] = 158, [7] = 232 }
	local expectFogAdd = { [1] = 252, [2] = 68, [3] = 173, [4] = 0, [5] = 0, [6] = 132, [7] = 0 }
	for sid = 1, 7 do
		H.check(Play.Open(), "open stage " .. sid)
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local st = Play._GetRenderStats()
		H.eq(st.bgCells, expectCells[sid], "stage " .. sid .. " background cell count")
		H.eq(st.bgFogAdd, expectFogAdd[sid], "stage " .. sid .. " fog overlay count")
		H.check((st.bgCulled or 0) > 0, "stage " .. sid .. " quad culling active")
		H.check((st.bgInstCulled or 0) > 0, "stage " .. sid .. " instance culling active")
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady no point churn")
		H.eq(st2.apiSize, 0, "stage " .. sid .. " steady no size churn")
		H.eq(st2.apiTexCoord, 0, "stage " .. sid .. " steady no texcoord churn")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady no color churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady no blend churn")
		H.eq(st2.apiRotate, 0, "stage " .. sid .. " steady no rotation churn")
		H.eq(st2.apiShow, 0, "stage " .. sid .. " steady no show churn")
		H.eq(st2.apiHide, 0, "stage " .. sid .. " steady no hide churn")
		-- Repeated CollectQuads on the live visual keeps identical cells.
		local v = Play._GetVisual()
		local c1 = Bg.CollectQuads(v.bg, {})
		local c2 = Bg.CollectQuads(v.bg, {})
		assertSameCells(c1, c2, "stage " .. sid .. " repeat collect")
		Play.Close()
	end

	-- Dense bullet frame: inlined opaque placement matches counts and keeps the
	-- second frame churn-free; fog overlay draws keep fixed UV/blend/rotation.
	H.check(Play.Open(), "open dense bullet stage")
	H.check(Play.SetStage(2), "select stage 2 dense")
	Play._GetButtons().resume:Click()
	local sim2 = Play._GetSim()
	sim2.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	local combat2 = Play._GetCombat()
	Play.Render()
	local pool = combat2.enemyBullets
	for i = 1, 400 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true; b.state = 1; b.sprite = (i - 1) % 10
		b.x = 8 + ((i - 1) % 25) * 15.2
		b.y = 8 + (math.floor((i - 1) / 25) % 25) * 17.4
		b.angle = i * 0.11; b.age = 10; b.spriteOffset = i % 4; b.color = 0
	end
	Play.Render()
	local d1 = Play._GetRenderStats()
	H.eq(d1.enemyBullets, 400, "dense frame draws all 400 bullets")
	H.eq(d1.poolCapped or 0, 0, "dense frame draws without pool capping")
	Play.Render()
	local d2 = Play._GetRenderStats()
	H.eq(d2.enemyBullets, 400, "dense second frame draws all bullets")
	H.eq(d2.apiPoint, 0, "dense steady no point churn")
	H.eq(d2.apiSize, 0, "dense steady no size churn")
	H.eq(d2.apiTexCoord, 0, "dense steady no texcoord churn")
	H.eq(d2.apiColor, 0, "dense steady no color churn")
	H.eq(d2.apiBlend, 0, "dense steady no blend churn")
	H.eq(d2.apiRotate, 0, "dense steady no rotate churn")
	Play.Close()
end

H.finish("render_slice7")
