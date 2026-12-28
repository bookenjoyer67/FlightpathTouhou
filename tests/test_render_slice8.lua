-- 0.57.0 render performance slice 9: unchanged-frame background cache (job
-- sort to sorted output, whole CollectQuads cache + cell-list revision),
-- whole-background draw cache, per-texture background cell fast path,
-- per-bullet resolved draw cache and lighter item/bullet counters.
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

-- ------------------------------------------------ synthetic cache/invalidation
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(3, OP.SET_SCALE, 2, 2), ins(6, OP.EXIT_HIDE) },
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

local std = makeStd(
	{ { script = 1, pos = { 0, 0, 0 }, size = { 32, 48 } } },
	{ { id = 0, pos = { 192, 224, 0 } } }, {})
local bg = Bg.New(std)
local buf = {}
local c1 = Bg.CollectQuads(bg, buf)
local c1x = c1[1].x
H.eq(#c1, 1, "synthetic quad emits one cell")
H.eq(buf._bgOwner, bg, "output buffer records cache owner")
H.eq(buf._bgSorted, false, "fresh emission is unsorted until drawn")
H.eq(buf._bgRev, 1, "first collect bumps cell-list revision")
H.eq(buf._bgRev, 1, "revision stable after warm collect")
local c2 = Bg.CollectQuads(bg, buf)
H.eq(buf._bgRev, 1, "unchanged-frame cache hit keeps revision")
H.eq(#c2, 1, "cached frame keeps cell count")
H.check(rawequal(c1[1], c2[1]), "cached frame keeps cell tables")
H.eq(Bg.lastStats.cells, 1, "cached frame restores lastStats.cells")
H.eq(Bg.lastStats.culled, 0, "cached frame restores cull stat")
local fresh = Bg.CollectQuads(bg, {})
assertSameCells(c1, fresh, "cache hit matches fresh collect")
H.eq(fresh._bgRev, 1, "fresh output has its own revision")
H.check(fresh._bgOwner == bg, "fresh output records owner")

-- Camera position change invalidates the cached frame and matches fresh output.
bg.posX = 25
local moved = Bg.CollectQuads(bg, buf)
H.eq(buf._bgRev, 2, "camera change bumps revision")
local movedFresh = Bg.CollectQuads(bg, {})
assertSameCells(moved, movedFresh, "camera-changed cache miss matches fresh collect")
H.near(moved[1].x, c1x - 25, 1e-4, "camera change updates emitted geometry")

-- Instance position change invalidates (pos tables are checked each frame).
std.instances[1].pos = { 200, 224, 0 }
local instMoved = Bg.CollectQuads(bg, buf)
H.eq(buf._bgRev, 3, "instance position change bumps revision")
local instFresh = Bg.CollectQuads(bg, {})
assertSameCells(instMoved, instFresh, "instance-moved cache miss matches fresh collect")

-- Cull/config toggle invalidates and restores exact culled stats.
Bg.QUAD_CULL = false
Bg.INSTANCE_CULL = false
local unc = Bg.CollectQuads(bg, buf)
local uncStats = { Bg.lastStats.culled, Bg.lastStats.instancesCulled }
H.eq(buf._bgRev, 4, "cull toggle bumps revision")
Bg.QUAD_CULL = true
Bg.INSTANCE_CULL = true
H.eq(uncStats[1], 0, "uncull cache miss reports zero quad culls")
H.eq(uncStats[2], 0, "uncull cache miss reports zero instance culls")
local onAgain = Bg.CollectQuads(bg, buf)
H.eq(buf._bgRev, 5, "restoring cull flags bumps revision")
assertSameCells(unc, onAgain, "cull on/off cache results match")

-- Object statics/geometry dirty flags invalidate the cache.
for _, vm in ipairs(bg.objects[1].quads) do vm.visible = false end
bg.objects[1]._staticsDirty = true
bg.objects[1]._geomDirty = true
local hidden = Bg.CollectQuads(bg, buf)
H.eq(#hidden, 0, "hidden object invalidates cache and emits no cells")
for _, vm in ipairs(bg.objects[1].quads) do vm.visible = true end
bg.objects[1]._staticsDirty = true
bg.objects[1]._geomDirty = true
local restored = Bg.CollectQuads(bg, buf)
assertSameCells(restored, onAgain, "restored object invalidates and matches")

-- Bg.Step object animation increments the scene revision and invalidates.
local animStd = makeStd({ { script = 2, pos = { 0, 0, 0 }, size = { 0, 0 } } },
	{ { id = 0, pos = { 192, 224, 0 } } }, { { frame = 0, op = 2, args = { 0, 0, 1 } } })
local abg = Bg.New(animStd)
local abuf = {}
local a1 = Bg.CollectQuads(abg, abuf)
local a1w = a1[1].w
local aRev = abuf._bgRev
local scene0 = abg._sceneRev
for _ = 1, 3 do Bg.Step(abg) end
H.check(abg._sceneRev > scene0, "Bg.Step advances scene revision when a VM steps")
local a2 = Bg.CollectQuads(abg, abuf)
H.eq(abuf._bgRev, aRev + 1, "stepped background invalidates cache")
H.check(a2[1].w > a1w, "stepped quad reflects updated scale")

-- ------------------------------------------------------------ real pack renders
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
		local v = Play._GetVisual()
		local st = Play._GetRenderStats()
		H.eq(st.bgCells, expectCells[sid], "stage " .. sid .. " background cell count")
		H.eq(st.bgFogAdd, expectFogAdd[sid], "stage " .. sid .. " fog overlay count")
		local rev1 = v.bgQuads._bgRev
		H.check(rev1 ~= nil and rev1 > 0, "stage " .. sid .. " cell revision set")
		H.eq(v.bgQuads._bgOwner, v.bg, "stage " .. sid .. " cache owner set")
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(v.bgQuads._bgRev, rev1, "stage " .. sid .. " steady frame keeps cell revision")
		H.eq(st2.bgCells, expectCells[sid], "stage " .. sid .. " steady cell count")
		H.eq(st2.bgDrawn, expectCells[sid], "stage " .. sid .. " steady bgDrawn restored")
		H.eq(st2.bgFogAdd, expectFogAdd[sid], "stage " .. sid .. " steady bgFogAdd restored")
		H.check(v.bgQuads._bgCache ~= nil, "stage " .. sid .. " whole-bg draw cache set")
		H.eq(v.bgQuads._bgCache.rev, rev1, "stage " .. sid .. " draw cache matches revision")
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady no point churn")
		H.eq(st2.apiSize, 0, "stage " .. sid .. " steady no size churn")
		H.eq(st2.apiTexCoord, 0, "stage " .. sid .. " steady no texcoord churn")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady no color churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady no blend churn")
		H.eq(st2.apiRotate, 0, "stage " .. sid .. " steady no rotation churn")
		H.eq(st2.apiShow, 0, "stage " .. sid .. " steady no show churn")
		H.eq(st2.apiHide, 0, "stage " .. sid .. " steady no hide churn")
		Play.Close()
	end

	-- Fog colour change invalidates the whole-bg draw cache without needing a
	-- cell re-projection, then returns to zero-churn steady rendering.
	H.check(Play.Open(), "open stage 1 fog cache")
	H.check(Play.SetStage(1), "select stage 1 fog cache")
	Play._GetButtons().resume:Click()
	local simF = Play._GetSim()
	simF.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	Play.Render(); Play.Render()
	local vF = Play._GetVisual()
	local revF = vF.bgQuads._bgRev
	local oldR, oldG, oldB = vF.bg.fogR, vF.bg.fogG, vF.bg.fogB
	vF.bg.fogR, vF.bg.fogG, vF.bg.fogB = 171, 93, 57
	Play.Render()
	local stF = Play._GetRenderStats()
	H.eq(vF.bgQuads._bgRev, revF, "fog colour change keeps cell revision")
	H.check((stF.apiColor or 0) > 0, "fog colour change redraws fog overlay colours")
	H.eq(stF.bgDrawn, expectCells[1], "fog colour change keeps drawn cell count")
	H.eq(stF.bgFogAdd, expectFogAdd[1], "fog colour change keeps fog add count")
	vF.bg.fogR, vF.bg.fogG, vF.bg.fogB = oldR, oldG, oldB
	Play.Render()
	H.check((Play._GetRenderStats().apiColor or 0) > 0, "restoring fog colour redraws overlay")
	Play.Render()
	local stF2 = Play._GetRenderStats()
	H.eq(stF2.apiColor, 0, "restored fog colour returns to steady zero churn")
	H.eq(stF2.bgDrawn, expectCells[1], "restored fog keeps drawn count")
	Play.Close()

	-- Dense bullet frame: per-bullet resolved draw cache stays churn-free and
	-- refreshes when spriteOffset/color/sprite7 age change.
	H.check(Play.Open(), "open stage 2 bullet cache")
	H.check(Play.SetStage(2), "select stage 2 bullet cache")
	Play._GetButtons().resume:Click()
	local simB = Play._GetSim()
	simB.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	local combatB = Play._GetCombat()
	for i = 1, 80 do
		combatB:spawnItem(12 + (i % 20) * 18, 12 + (math.floor(i / 20) % 4) * 40, i % 7, 0)
	end
	Play.Render()
	local vB = Play._GetVisual()
	local pool = combatB.enemyBullets
	for i = 1, 400 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true; b.state = 1; b.sprite = (i - 1) % 10
		b.x = 8 + ((i - 1) % 25) * 15.2
		b.y = 8 + (math.floor((i - 1) / 25) % 25) * 17.4
		b.angle = i * 0.11; b.age = 10; b.spriteOffset = i % 4; b.color = 0
	end
	Play.Render(); Play.Render()
	local stB = Play._GetRenderStats()
	H.eq(stB.enemyBullets, 400, "dense bullet count")
	H.eq(stB.items, 80, "dense item count")
	H.eq(stB.apiPoint, 0, "dense steady no point churn")
	H.eq(stB.apiTexCoord, 0, "dense steady no texcoord churn")
	H.eq(stB.apiColor, 0, "dense steady no color churn")
	H.eq(stB.apiRotate, 0, "dense steady no rotation churn")
	H.check(vB.bulletDrawCache ~= nil, "visual bullet resolved cache present")
	local b1 = pool[1]
	H.eq(b1._rInfo, nil, "renderer cache does not pollute sim bullets")
	local oldOff = b1.spriteOffset
	b1.spriteOffset = (oldOff + 1) % 4
	Play.Render()
	H.check((Play._GetRenderStats().apiTexCoord or 0) > 0, "spriteOffset change updates bullet UV")
	b1.spriteOffset = oldOff
	Play.Render()
	H.check((Play._GetRenderStats().apiTexCoord or 0) > 0, "restoring spriteOffset updates bullet UV")
	-- sprite 7 animates its sprite cell by age; cache must refresh per age.
	local b7
	for i = 2, 400 do
		local b = pool[i]
		if b.sprite == 7 then b7 = b; break end
	end
	H.check(b7 ~= nil, "sprite 7 bullet present")
	b7.age = 0; Play.Render(); Play.Render()
	b7.age = 10; Play.Render()
	H.check((Play._GetRenderStats().apiTexCoord or 0) > 0, "sprite 7 age change refreshes resolved sprite")
	-- spriteOffset=nil falls back to b.color and reacts to color changes.
	local b2 = pool[2]
	local oldSO, oldC = b2.spriteOffset, b2.color
	b2.spriteOffset = nil; b2.color = 1
	Play.Render(); Play.Render()
	b2.color = 2
	Play.Render()
	H.check((Play._GetRenderStats().apiTexCoord or 0) > 0, "fallback color change refreshes resolved sprite")
	b2.spriteOffset = oldSO; b2.color = oldC
	Play.Render()
	-- Moving a bullet only updates its point; steady frame returns to zero churn.
	b1.x = b1.x + 1
	Play.Render()
	local stMove = Play._GetRenderStats()
	H.eq(stMove.apiPoint, 1, "moving one bullet updates one point")
	H.eq(stMove.apiSize, 0, "moving bullet keeps size churn zero")
	Play.Render()
	H.eq(Play._GetRenderStats().apiPoint, 0, "bullet frame steady after movement")
	Play.Close()
end

H.finish("render_slice8")
