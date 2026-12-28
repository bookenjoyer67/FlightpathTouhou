-- 0.46.0 real-client render performance slice: conservative STD background
-- frustum culling (whole-instance AABB + per-quad bounding sphere) with exact
-- emitted-cell parity and measured render counters.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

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

-- ------------------------------------------------------------ real pack parity
if hasPack then
	Play.SetExtraUnlocked(true)
	for sid = 1, 7 do
		H.check(Play.Open(), "open for stage " .. sid .. " culling")
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local v = Play._GetVisual()
		local st = Play._GetRenderStats()
		H.check((st.bgInstCulled or 0) > 0, "stage " .. sid .. " culls off-screen instances")
		H.check((st.bgCulled or 0) > 0, "stage " .. sid .. " culls off-screen quads")
		H.eq(st.bgCulled, Bg.lastStats.culled, "stage " .. sid .. " bgCulled matches lastStats")
		H.eq(st.bgInstCulled, Bg.lastStats.instancesCulled,
			"stage " .. sid .. " bgInstCulled matches lastStats")

		local on = Bg.CollectQuads(v.bg, {})
		local onCells = #on
		local onStats = {
			cells = Bg.lastStats.cells, coarsened = Bg.lastStats.coarsened,
			dropped = Bg.lastStats.dropped, refined = Bg.lastStats.refined,
		}
		Bg.INSTANCE_CULL = false
		Bg.QUAD_CULL = false
		local off = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = true
		Bg.QUAD_CULL = true
		H.eq(Bg.lastStats.culled, 0, "stage " .. sid .. " uncull path reports no quad culls")
		H.eq(Bg.lastStats.instancesCulled, 0, "stage " .. sid .. " uncull path reports no instance culls")
		assertSameCells(on, off, "stage " .. sid .. " tick 30")
		H.eq(onCells, onStats.cells, "stage " .. sid .. " cell count matches lastStats")
		H.eq(onStats.cells, Bg.lastStats.cells, "stage " .. sid .. " cull stats cells match")
		H.eq(onStats.coarsened, Bg.lastStats.coarsened, "stage " .. sid .. " cull stats coarsened match")
		H.eq(onStats.dropped, Bg.lastStats.dropped, "stage " .. sid .. " cull stats dropped match")
		H.eq(onStats.refined, Bg.lastStats.refined, "stage " .. sid .. " cull stats refined match")
		H.check(onCells > 0 and onCells <= Bg.CELL_BUDGET, "stage " .. sid .. " cells within budget")

		-- Steady render remains churn-free with culling enabled.
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(st2.poolCreated, 0, "stage " .. sid .. " steady frame creates no textures")
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady frame has no point churn")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady frame has no color churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady frame has no blend churn")

		-- Pitch + yaw + camera offset parity on the real stage background.
		local fx, fy, fz = v.bg.facingX, v.bg.facingY, v.bg.facingZ
		local px, py, pz = v.bg.posX, v.bg.posY, v.bg.posZ
		v.bg.facingX, v.bg.facingY, v.bg.facingZ = 50, 700, 0.65
		v.bg.posX, v.bg.posY, v.bg.posZ = 13.5, 27.25, 3
		local onYaw = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = false
		Bg.QUAD_CULL = false
		local offYaw = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = true
		Bg.QUAD_CULL = true
		assertSameCells(onYaw, offYaw, "stage " .. sid .. " yawed")
		v.bg.facingX, v.bg.facingY, v.bg.facingZ = fx, fy, fz
		v.bg.posX, v.bg.posY, v.bg.posZ = px, py, pz
		Play.Close()
	end
	local perf = Play._GetPerfMetrics()
	H.check((perf.bgCulledTotal or 0) > 0, "cumulative bgCulledTotal counted")
	H.check((perf.bgInstCulledTotal or 0) > 0, "cumulative bgInstCulledTotal counted")
	H.contains(Play.GetPerfSummary(), "bgCulled=", "perf summary includes bgCulled")
	H.contains(Play.GetPerfSummary(), "bgInstCulled=", "perf summary includes bgInstCulled")
end

-- ------------------------------------------------------------ synthetic exactness
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_AUTO_ROTATE, 2), ins(0, OP.EXIT_HIDE) },
	},
} } } })
local function makeStd(quads, instances)
	local objQuads = {}
	for i, q in ipairs(quads) do
		objQuads[i] = {
			type = 0, anmScript = q.script or 1,
			pos = q.pos or { 0, 0, 0 }, size = q.size or { 0, 0 },
		}
	end
	return {
		objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = objQuads } },
		instances = instances,
		script = {},
	}
end

-- Many repeated instances of one object: off-screen instances are rejected
-- wholesale while the visible instance emits the exact same cell list.
local instances = { { id = 0, pos = { 192, 224, 0 } } }
for i = 1, 40 do
	local p
	if i % 4 == 1 then p = { 10000 + i * 37, 224, 0 }
	elseif i % 4 == 2 then p = { -10000 - i * 37, 224, 0 }
	elseif i % 4 == 3 then p = { 192, 10000 + i * 53, 0 }
	else p = { 192, 224, -10000 - i * 29 } end
	instances[#instances + 1] = { id = 0, pos = p }
end
local bg = Bg.New(makeStd({ { script = 1 } }, instances))
local on = Bg.CollectQuads(bg, {})
local onCulled = Bg.lastStats.culled
local onInstCulled = Bg.lastStats.instancesCulled
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local off = Bg.CollectQuads(bg, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
H.eq(#on, 1, "synthetic visible instance emits one cell")
assertSameCells(on, off, "synthetic repeated instances")
H.check(onInstCulled >= 40, "synthetic off-screen instances culled, got " .. onInstCulled)
H.check(onCulled >= 0, "synthetic quad cull count present")

-- Billboard objects fall back to per-quad culling and keep exact output.
local bbInstances = {
	{ id = 0, pos = { 192, 224, 0 } },
	{ id = 0, pos = { 10000, 224, 0 } },
}
bg = Bg.New(makeStd({ { script = 2 } }, bbInstances))
local bbOn = Bg.CollectQuads(bg, {})
local bbOnCount = #bbOn
H.eq(Bg.lastStats.instancesCulled, 0, "billboard objects use per-quad fallback")
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local bbOff = Bg.CollectQuads(bg, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(bbOn, bbOff, "synthetic billboard fallback")
H.eq(#bbOn, 1, "synthetic billboard visible instance emits one cell")
H.eq(bbOnCount, #bbOff, "synthetic billboard counts match")

-- Object with no visible sized quads skips all instances without emitting.
bg = Bg.New(makeStd({ { script = 1 } }, { { id = 0, pos = { 192, 224, 0 } } }))
for _, vm in ipairs(bg.objects[1].quads) do vm.visible = false end
local empty = Bg.CollectQuads(bg, {})
H.eq(#empty, 0, "hidden-object instances emit no cells")
H.eq(Bg.lastStats.instancesCulled, 1, "hidden-object instance skipped")

H.finish("bg_culling")
