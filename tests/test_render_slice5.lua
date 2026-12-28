-- 0.53.0 render performance slice: cached camera-space background quad
-- statics + one-transform quad centres, conservative camera-space AABB quad
-- culling, pow-free adaptive taper metrics, targeted refinement job list,
-- direct single-cell corner UVs, lighter fast sprite placement/background
-- cell counters and bullet draw loop hoists.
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

-- ------------------------------------------------------ synthetic statics/AABB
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
local function makeStd(quads, instances, script)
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
		script = script or {},
	}
end
local instances = { { id = 0, pos = { 192, 224, 0 } } }
for i = 1, 24 do
	local p
	if i % 3 == 1 then p = { 9000 + i * 31, 224, 0 }
	elseif i % 3 == 2 then p = { -9000 - i * 37, 224, 0 }
	else p = { 192, 9000 + i * 41, 0 } end
	instances[#instances + 1] = { id = 0, pos = p }
end
local bg = Bg.New(makeStd({ { script = 1 } }, instances))
local on = Bg.CollectQuads(bg, {})
local onStats = { cells = Bg.lastStats.cells, refined = Bg.lastStats.refined }
local obj = bg.objects[1]
local s = obj._statics[1]
H.check(s.valid, "synthetic quad static valid")
H.eq(obj._camValid, true, "camera statics cached after collect")
H.eq(s.l00z, 0, "zero-rotation local corner z")
H.near(s.l00x, -s.hw, 1e-9, "local corner x matches half width")
H.near(s.l00y, s.hh, 1e-9, "local corner y matches half height")
H.near(s.c00u, s.uL, 1e-9, "corner UV cached")
H.near(s.c11v, s.vB, 1e-9, "opposite corner UV cached")
-- Camera-space local box contains all four corner offsets.
for _, tag in ipairs({ "00", "10", "01", "11" }) do
	local x, y, z = s["cv" .. tag .. "x"], s["cv" .. tag .. "y"], s["cv" .. tag .. "z"]
	H.check(x >= s.cvCx - s.cvEx - 1e-9 and x <= s.cvCx + s.cvEx + 1e-9, "camera corner x inside local AABB")
	H.check(y >= s.cvCy - s.cvEy - 1e-9 and y <= s.cvCy + s.cvEy + 1e-9, "camera corner y inside local AABB")
	H.check(z >= s.cvCz - s.cvEz - 1e-9 and z <= s.cvCz + s.cvEz + 1e-9, "camera corner z inside local AABB")
end
H.check(s.cvEx > 0 and s.cvEy > 0, "nonzero local camera extents")
H.eq(#on, 1, "synthetic visible instance emits one cell")
-- Single-cell emit uses the cached corner UVs directly.
H.near(on[1].u0, s.c00u, 1e-12, "single-cell u0 is cached corner UV")
H.near(on[1].v0, s.c00v, 1e-12, "single-cell v0 is cached corner UV")
H.near(on[1].u1, s.c11u, 1e-12, "single-cell u1 is cached opposite corner UV")
H.near(on[1].v1, s.c11v, 1e-12, "single-cell v1 is cached opposite corner UV")
-- AABB culling rejects the synthetic off-screen instances exactly.
H.check(Bg.lastStats.instancesCulled >= 24, "off-screen instances culled")
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local off = Bg.CollectQuads(bg, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(on, off, "synthetic cull parity")
H.eq(onStats.cells, Bg.lastStats.cells, "synthetic cull stats cell parity")
-- Two quads in one object, one far off-screen: the AABB quad cull rejects it
-- before projection while the on-screen quad still emits exactly one cell.
local qbg = Bg.New(makeStd({
	{ script = 1, pos = { 192, 224, 0 } },
	{ script = 1, pos = { 20000, 224, 0 } },
}, { { id = 0, pos = { 0, 0, 0 } } }))
local qon = Bg.CollectQuads(qbg, {})
H.eq(#qon, 1, "visible quad emits one cell")
H.eq(Bg.lastStats.culled, 1, "off-screen quad rejected by camera-space AABB cull")
Bg.INSTANCE_CULL = false
Bg.QUAD_CULL = false
local qoff = Bg.CollectQuads(qbg, {})
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
assertSameCells(qon, qoff, "synthetic quad AABB cull parity")

-- Camera basis change refreshes cached camera-space statics and restores
-- bit-identical cells when the camera returns.
local savedCam = {
	cv00x = s.cv00x, cv00y = s.cv00y, cv00z = s.cv00z,
	ax = obj._camAx, ez = obj._camEz,
}
local beforeCells = Bg.CollectQuads(bg, {})
local beforeSample = string.format("%.17g,%.17g,%.17g,%.17g", beforeCells[1].x, beforeCells[1].y,
	beforeCells[1].w, beforeCells[1].h)
bg.facingX, bg.facingY, bg.facingZ = 0.01, 0.2, 1
Bg.CollectQuads(bg, {})
H.check(obj._camAx ~= savedCam.ax or obj._camEz ~= savedCam.ez, "camera statics refreshed on camera change")
H.check(obj._camValid, "camera statics valid after refresh")
bg.facingX, bg.facingY, bg.facingZ = 0, 0, 1
local restored = Bg.CollectQuads(bg, {})
H.eq(string.format("%.17g,%.17g,%.17g,%.17g", restored[1].x, restored[1].y,
	restored[1].w, restored[1].h), beforeSample, "restored camera emits identical cell")
H.near(s.cv00x, savedCam.cv00x, 1e-12, "restored camera local static matches")

-- ---------------------------------------------------------- real-pack checks
if hasPack then
	Play.SetExtraUnlocked(true)
	H.check(Play.Open(), "play window opens")
	H.check(Play.SetStage(7), "select stage 7")

	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	Play.Render()
	local v = Play._GetVisual()
	local st = Play._GetRenderStats()
	H.check((st.bgCells or 0) > 0, "stage 7 background cells emitted")
	H.check((st.bgCulled or 0) > 0, "stage 7 background quads culled")
	H.check((st.bgInstCulled or 0) > 0, "stage 7 background instances culled")
	local bgOn = Bg.CollectQuads(v.bg, {})
	local onCount = #bgOn
	local onRefined = Bg.lastStats.refined
	local onCulled = Bg.lastStats.culled
	local onInst = Bg.lastStats.instancesCulled
	-- Repeated collection reuses the cached camera-space statics and is exact.
	local staticsObj = v.bg.objects[1]._statics
	H.eq(v.bg.objects[1]._camValid, true, "stage 7 object camera statics cached")
	H.check(staticsObj[1].cvEx ~= nil and staticsObj[1].cvEx >= 0, "stage 7 local camera extents cached")
	local bgAgain = Bg.CollectQuads(v.bg, {})
	assertSameCells(bgOn, bgAgain, "stage 7 repeated collect")
	H.eq(Bg.lastStats.culled, onCulled, "stage 7 cull stat stable")
	H.eq(Bg.lastStats.instancesCulled, onInst, "stage 7 instance cull stat stable")
	H.eq(Bg.lastStats.refined, onRefined, "stage 7 refined stat stable")
	-- Culling on/off emits byte-identical cells/stats.
	Bg.INSTANCE_CULL = false
	Bg.QUAD_CULL = false
	local bgOff = Bg.CollectQuads(v.bg, {})
	Bg.INSTANCE_CULL = true
	Bg.QUAD_CULL = true
	assertSameCells(bgOn, bgOff, "stage 7 AABB cull parity")
	H.eq(#bgOff, onCount, "stage 7 cull parity cell count")
	H.eq(Bg.lastStats.refined, onRefined, "stage 7 cull parity refined count")
	-- Yawed camera change refreshes statics and stays parity-exact.
	local fx, fy, fz = v.bg.facingX, v.bg.facingY, v.bg.facingZ
	v.bg.facingX, v.bg.facingY, v.bg.facingZ = 50, 700, 0.65
	local yawOn = Bg.CollectQuads(v.bg, {})
	H.eq(v.bg.objects[1]._camValid, true, "yawed camera statics refreshed")
	Bg.INSTANCE_CULL = false
	Bg.QUAD_CULL = false
	local yawOff = Bg.CollectQuads(v.bg, {})
	Bg.INSTANCE_CULL = true
	Bg.QUAD_CULL = true
	assertSameCells(yawOn, yawOff, "stage 7 yawed AABB cull parity")
	v.bg.facingX, v.bg.facingY, v.bg.facingZ = fx, fy, fz
	Play.Render()
	H.eq(Play._GetRenderStats().bgVisible, onCount, "restored stage 7 background cell count")

	-- Local background draw counters keep pooled-cell reuse and stale hiding
	-- exact while extra background objects are hidden/shown.
	local pool = Play._GetTexturePools()["bg:bg_objects"]
	H.check(pool ~= nil, "background pool present")
	local initialShown = pool.shown
	local firstObj = v.bg.objects[1]
	local visibleQuads = {}
	for qi, vm in ipairs(firstObj.quads) do
		visibleQuads[qi] = vm.visible
		vm.visible = false
	end
	firstObj._staticsDirty = true
	firstObj._geomDirty = true
	Play.Render()
	local fewer = Play._GetRenderStats()
	H.check((fewer.bgDrawn or 0) < onCount, "hiding object reduces drawn background cells")
	H.check(pool.shown <= fewer.bgDrawn, "bg pool shown does not exceed drawn cells after shrink")
	for qi, vm in ipairs(firstObj.quads) do vm.visible = visibleQuads[qi] end
	firstObj._staticsDirty = true
	firstObj._geomDirty = true
	Play.Render()
	local again = Play._GetRenderStats()
	H.eq(again.bgDrawn, onCount, "restoring object restores drawn background cells")
	H.eq(pool.shown, initialShown, "bg pool shown restored after object returns")
	H.check((again.bgFogAdd or 0) <= (again.bgDrawn or 0) * 2, "fog add bounded by cell count")

	-- Dense bullet/item scene: fast sprite placement keeps exact counters and
	-- zero steady churn; local bullet loop hoists keep behaviour identical.
	Play.Render()
	local combat = Play._GetCombat()
	local bulletPool = combat.enemyBullets
	for i = 1, 200 do
		local b = bulletPool[i]
		if not b then b = {}; bulletPool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 10 + ((i - 1) % 20) * 17
		b.y = 12 + (math.floor((i - 1) / 20) % 10) * 38
		b.angle = i * 0.17
		b.age = 10
		b.spriteOffset = i % 4
		b.color = 0
	end
	for i = 1, 40 do
		combat:spawnItem(12 + (i % 10) * 34, 16 + (math.floor(i / 10) % 4) * 60, i % 7, 0)
	end
	Play.Render()
	local dense = Play._GetRenderStats()
	H.check((dense.enemyBullets or 0) >= 200, "dense frame draws enemy bullets")
	H.check((dense.items or 0) >= 40, "dense frame draws items")
	Play.ResetPerf()
	Play.Render()
	local steadyPerf = Play._GetPerfMetrics()
	local steady = Play._GetRenderStats()
	H.eq(steady.apiPoint, 0, "dense steady frame has no point churn")
	H.eq(steady.apiSize, 0, "dense steady frame has no size churn")
	H.eq(steady.apiTexCoord, 0, "dense steady frame has no texcoord churn")
	H.eq(steady.apiColor, 0, "dense steady frame has no color churn")
	H.eq(steady.apiBlend, 0, "dense steady frame has no blend churn")
	H.eq(steady.apiRotate, 0, "dense steady frame has no rotation churn")
	H.eq(steady.apiShow, 0, "dense steady frame has no show churn")
	H.eq(steadyPerf.drawCalls, steady.drawCalls, "batched draw calls match frame stats")

	-- Sprite change on the fast path still updates size/UV and tint transitions.
	local sample = bulletPool[1]
	sample.spriteOffset = 3
	Play.Render()
	local changed = Play._GetRenderStats()
	H.check((changed.apiSize or 0) + (changed.apiTexCoord or 0) + (changed.apiColor or 0) >= 1,
		"bullet sprite change updates fast pooled sprite properties")
	sample.spriteOffset = 0
	Play.Render()
	Play.Close()
end

print("ALL OK: render_slice5")
