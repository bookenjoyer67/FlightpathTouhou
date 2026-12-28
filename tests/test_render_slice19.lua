-- 0.86.0 render performance slice 20: full laser render-state watcher
-- (dynamic scalar fields, inUse and the position x/y table behind one shared
-- revision + single slot-identity pass), cached background stats reference
-- handoff (CollectQuads points Bg.lastStats at the per-background cache table
-- instead of copying nine fields), lazy Play._GetRenderStats perf deltas,
-- dialogue/hitbox/boss visibility guards and background cell cache micro
-- trims. Verifies exact invalidation, same-value hits, slot replacement,
-- checkpoint plain-data laser capture and all-stage dense counters.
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

if not hasPack then
	H.finish("render_slice19")
	return
end

local CHURN = {
	"apiSize", "apiTexCoord", "apiColor", "apiBlend", "apiRotate",
	"apiShow", "apiHide",
}
local function allZero(st, keys)
	for i = 1, #keys do
		if (st[keys[i]] or 0) ~= 0 then return false, keys[i], st[keys[i]] end
	end
	return true
end

Play.SetExtraUnlocked(true)

local function startStage(sid)
	H.check(Play.Open(), "open stage " .. sid)
	H.check(Play.SetStage(sid), "select stage " .. sid)
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	return sim, Play._GetCombat()
end

local function buildDenseScene()
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	local visual = Play._GetVisual()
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
	combat.items = {}
	for i = 1, 80 do
		combat:spawnItem(12 + (i % 20) * 18, 12 + (math.floor(i / 20) % 4) * 40, i % 7, 0)
	end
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
	local fxScripts = { 3, 4, 5, 9, 10, 15, 18, 19 }
	visual.fx = {}
	for i = 1, 40 do
		local vm = Anm.NewVM("bullet_fx", fxScripts[(i - 1) % #fxScripts + 1])
		Anm.Step(vm)
		vm.visible = true
		visual.fx[i] = {
			kind = (fxScripts[(i - 1) % #fxScripts + 1] == 19) and 19 or 4,
			vm = vm, timer = 0, initialized = true,
			pos1x = 16 + (i * 37) % 340,
			pos1y = 16 + (i * 53) % 400,
		}
	end
	sim.spellcardActive = true
	sim.spellcardCount = (sim.spellcardCount or 0) + 1
	local spvm = Anm.NewVM(visual.effectsKey or "effects", 0)
	Anm.Step(spvm)
	spvm.visible = true
	spvm.a = 220
	visual.spellVM = spvm
	return sim, combat, visual, pool
end

local function warm(n)
	for _ = 1, n or 5 do Play.Render() end
end

local sim, combat, visual, densePool = startStage(1)
sim, combat, visual, densePool = buildDenseScene()
warm(6)

-- ------------------------------------------------ full laser state watcher
local caches = Play._GetRenderCaches()
local lc = caches.laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot valid after warmup")
H.check(lc.activeN == 8 and lc.inactiveN == 56, "laser slot lists captured")
local l1 = combat.lasers[1]
for _, field in ipairs({ "sprite", "color", "width", "startTime", "endTime", "flags",
	"angle", "startOffset", "endOffset", "timer", "state", "inUse", "pos" }) do
	H.eq(rawget(l1, field), nil, "laser " .. field .. " stored behind proxy")
end
H.check(l1.pos ~= nil and rawget(l1.pos, "x") == nil and rawget(l1.pos, "y") == nil,
	"laser position x/y stored behind proxy")
local inactiveSlot = lc.inactiveIdx[1]
local inactiveLaser = combat.lasers[inactiveSlot]
H.check(inactiveLaser ~= nil and getmetatable(inactiveLaser) ~= nil,
	"inactive laser slot wrapped on capture")
H.eq(rawget(inactiveLaser, "angle"), nil, "inactive laser angle stored behind proxy")
H.eq(type(l1.angle), "number", "proxied laser angle reads through")
H.eq(l1.inUse, true, "proxied laser inUse reads through")

-- Same-value writes keep the snapshot hit.
local angK, soK, eoK = l1.angle, l1.startOffset, l1.endOffset
local tmK, stK, iuK = l1.timer, l1.state, l1.inUse
local pxK, pyK = l1.pos.x, l1.pos.y
local hits0 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > hits0, "steady laser snapshot hits")
l1.angle, l1.startOffset, l1.endOffset = angK, soK, eoK
l1.timer, l1.state, l1.inUse = tmK, stK, iuK
l1.pos.x, l1.pos.y = pxK, pyK
local hits1 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > hits1, "same-value dynamic laser writes keep snapshot hit")

local function laserMiss(label, mutate, restore, expectKey)
	local hitsA = lc.hits or 0
	mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.lasers, 8, label .. ": beam count kept")
	H.check((lc.hits or 0) == hitsA, label .. ": snapshot miss on change")
	if expectKey then
		H.check((st[expectKey] or 0) >= 1, label .. ": refreshes " .. expectKey)
	end
	restore()
	Play.Render(); Play.Render()
	local hitsB = lc.hits or 0
	Play.Render()
	H.check((lc.hits or 0) > hitsB, label .. ": snapshot hit resumes")
end
laserMiss("laser angle", function() l1.angle = angK + 0.2 end,
	function() l1.angle = angK end, "apiPoint")
laserMiss("laser startOffset", function() l1.startOffset = soK + 9 end,
	function() l1.startOffset = soK end, "apiSize")
laserMiss("laser endOffset", function() l1.endOffset = eoK + 13 end,
	function() l1.endOffset = eoK end, "apiSize")
laserMiss("laser timer", function() l1.timer = tmK + 4 end,
	function() l1.timer = tmK end, "apiSize")
laserMiss("laser state", function() l1.state = 0 end,
	function() l1.state = stK end, "apiSize")
laserMiss("laser pos.x", function() l1.pos.x = pxK + 7 end,
	function() l1.pos.x = pxK end, "apiPoint")
laserMiss("laser pos.y", function() l1.pos.y = pyK + 5 end,
	function() l1.pos.y = pyK end, "apiPoint")

-- Replacing the position table invalidates via the proxied pos field.
do
	local hitsA = lc.hits or 0
	local oldPos = l1.pos
	l1.pos = { x = pxK, y = pyK }
	Play.Render()
	H.check((lc.hits or 0) == hitsA, "replaced laser pos table misses snapshot")
	H.check(getmetatable(l1.pos) ~= nil, "replacement laser pos table wrapped")
	Play.Render(); Play.Render()
	local hitsB = lc.hits or 0
	Play.Render()
	H.check((lc.hits or 0) > hitsB, "replacement laser pos snapshot hits")
	l1.pos = oldPos
	Play.Render(); Play.Render()
end

-- Direct inUse toggles on active and inactive slots invalidate.
do
	local hitsA = lc.hits or 0
	l1.inUse = false
	Play.Render()
	H.eq(Play._GetRenderStats().lasers, 7, "disabled laser beam count")
	H.check((lc.hits or 0) == hitsA, "active inUse change misses snapshot")
	l1.inUse = true
	Play.Render(); Play.Render(); Play.Render()
	H.eq(Play._GetRenderStats().lasers, 8, "re-enabled laser beam count")

	lc = Play._GetRenderCaches().laserDrawCache
	inactiveLaser = combat.lasers[inactiveSlot]
	inactiveLaser.pos = { x = 50, y = 60 }
	inactiveLaser.angle = 0
	inactiveLaser.speed = 0
	inactiveLaser.startOffset = 0
	inactiveLaser.endOffset = 100
	inactiveLaser.startLength = 100
	inactiveLaser.width = 12
	inactiveLaser.startTime = 30
	inactiveLaser.endTime = 30
	inactiveLaser.timer = 5
	inactiveLaser.state = 0
	inactiveLaser.flags = 0
	inactiveLaser.color = 0
	inactiveLaser.sprite = 0
	Play.Render(); Play.Render()
	lc = Play._GetRenderCaches().laserDrawCache
	hitsA = lc.hits or 0
	inactiveLaser.inUse = true
	Play.Render()
	H.eq(Play._GetRenderStats().lasers, 9, "activated inactive laser counted")
	H.check((lc.hits or 0) == hitsA, "inactive slot inUse change misses snapshot")
	inactiveLaser.inUse = false
	Play.Render(); Play.Render(); Play.Render()
	H.eq(Play._GetRenderStats().lasers, 8, "deactivated laser beam count restored")
end

-- Replacing an inactive slot with a new active object is caught by the
-- direct slot-identity pass without touching the revision.
do
	lc = Play._GetRenderCaches().laserDrawCache
	local saved = combat.lasers[inactiveSlot]
	local replacement = {
		active = true, inUse = true,
		pos = { x = 80, y = 90 },
		angle = 0.4, speed = 0, startOffset = 0, endOffset = 100,
		startLength = 100, width = 20, startTime = 30, duration = 200,
		endTime = 30, timer = 5, state = 0, flags = 0, color = 1, sprite = 0,
	}
	local hitsA = lc.hits or 0
	combat.lasers[inactiveSlot] = replacement
	Play.Render()
	H.eq(Play._GetRenderStats().lasers, 9, "replaced inactive slot becomes active")
	H.check((lc.hits or 0) == hitsA, "inactive slot object replacement misses snapshot")
	H.check(getmetatable(replacement) ~= nil, "replacement inactive slot wrapped on recapture")
	combat.lasers[inactiveSlot] = saved
	Play.Render(); Play.Render(); Play.Render()
	H.eq(Play._GetRenderStats().lasers, 8, "laser count restored after slot restore")
end

-- Checkpoint capture copies every proxied laser field and the position
-- table into plain data without metatables.
do
	lc = Play._GetRenderCaches().laserDrawCache
	local cp = T.Checkpoint.Capture(sim)
	H.check(cp ~= nil and cp.lasers ~= nil and #cp.lasers >= 8, "checkpoint captures lasers")
	local found = nil
	for i = 1, #cp.lasers do
		local cl = cp.lasers[i]
		if cl.sprite == l1.sprite and cl.width == l1.width and cl.angle == l1.angle
			and cl.timer == l1.timer then
			found = cl
			break
		end
	end
	H.check(found ~= nil, "checkpoint holds active laser plain data")
	if found then
		H.eq(getmetatable(found), nil, "checkpoint laser is plain data")
		H.eq(found.startOffset, l1.startOffset, "checkpoint copies proxied startOffset")
		H.eq(found.endOffset, l1.endOffset, "checkpoint copies proxied endOffset")
		H.eq(found.timer, l1.timer, "checkpoint copies proxied timer")
		H.eq(found.state, l1.state, "checkpoint copies proxied state")
		H.eq(found.inUse, l1.inUse, "checkpoint copies proxied inUse")
		H.eq(found.angle, l1.angle, "checkpoint copies proxied angle")
		H.check(type(found.pos) == "table" and getmetatable(found.pos) == nil,
			"checkpoint laser pos is a plain table")
		H.eq(found.pos.x, l1.pos.x, "checkpoint laser pos.x")
		H.eq(found.pos.y, l1.pos.y, "checkpoint laser pos.y")
	end
end

-- ------------------------------------------------ background stats handoff
do
	local vbg = visual.bg
	warm(2)
	H.check(Bg.lastStats == vbg._cacheStats, "CollectQuads cache hit points lastStats at cache table")
	local beforeCells = Bg.lastStats.cells
	H.eq(beforeCells, #visual.bgQuads, "cache stats cells matches output")
	vbg.posX = vbg.posX + 4
	local quads = Bg.CollectQuads(vbg, visual.bgQuads)
	H.check(Bg.lastStats == vbg._cacheStats, "miss also writes into the per-bg cache table")
	H.eq(Bg.lastStats.cells, #quads, "miss stats cells matches output")
	vbg.posX = vbg.posX - 4
	Bg.CollectQuads(vbg, visual.bgQuads)
	H.check(Bg.lastStats == vbg._cacheStats, "cache re-engaged after miss")
end

-- ------------------------------------------------ lazy render stats deltas
do
	Play.ResetPerf()
	warm(4)
	local stA = Play._GetRenderStats()
	H.eq(stA.apiPoint or 0, 0, "steady frame lazy apiPoint zero")
	H.eq(stA.apiSize or 0, 0, "steady frame lazy apiSize zero")
	H.eq(stA.apiTexCoord or 0, 0, "steady frame lazy apiTexCoord zero")
	H.eq(stA.textUpdates or 0, 0, "steady frame lazy textUpdates zero")
	local stB = Play._GetRenderStats()
	H.eq(stB.apiPoint, stA.apiPoint, "repeated stats access stable apiPoint")
	H.eq(stB.drawCalls, stA.drawCalls, "repeated stats access stable drawCalls")
	local oldScore = sim.score
	sim.score = oldScore + 12345
	Play.Render()
	local stC = Play._GetRenderStats()
	H.check((stC.textUpdates or 0) >= 1, "score HUD change updates lazy textUpdates")
	H.check((stC.hudFormats or 0) >= 1, "score HUD change updates lazy hudFormats")
	H.check((stC.hudUpdates or 0) >= 1, "score HUD change updates hudUpdates")
	local stC2 = Play._GetRenderStats()
	H.eq(stC2.textUpdates, stC.textUpdates, "lazy delta unchanged on re-read")
	H.eq(stC2.hudFormats, stC.hudFormats, "lazy hudFormats unchanged on re-read")
	sim.score = oldScore
	Play.Render(); Play.Render()
	H.eq(Play._GetRenderStats().textUpdates or 0, 0, "steady lazy textUpdates zero again")
	-- Moving one bullet records one point update through the lazy delta.
	densePool[1].x = densePool[1].x + 3
	Play.Render()
	H.eq(Play._GetRenderStats().apiPoint or 0, 1, "moving bullet updates lazy apiPoint")
	densePool[1].x = densePool[1].x - 3
	Play.Render(); Play.Render(); Play.Render()
end

-- ------------------------------------------------ all-stage dense counters
for sid = 1, 7 do
	Play.Close()
	startStage(sid)
	buildDenseScene()
	warm(6)
	local cs = Play._GetRenderCaches()
	local fxS, ifS, bfS, lcS = cs.fxSnap, cs.itemFrame, cs.bulletFrame, cs.laserDrawCache
	H.check(fxS ~= nil and fxS.valid == true, "stage " .. sid .. " fx snapshot valid")
	H.check(ifS ~= nil and ifS.frame ~= nil and ifS.frame.valid == true,
		"stage " .. sid .. " item snapshot valid")
	H.check(bfS ~= nil and bfS.frame ~= nil and bfS.frame.valid == true,
		"stage " .. sid .. " bullet snapshot valid")
	H.check(lcS ~= nil and lcS.valid == true, "stage " .. sid .. " laser snapshot valid")
	local stA = Play._GetRenderStats()
	local ihA, bhA, lhA = ifS.hits or 0, bfS.hits or 0, lcS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((ifS.hits or 0) > ihA, "stage " .. sid .. " steady item hit")
	H.check((bfS.hits or 0) > bhA, "stage " .. sid .. " steady bullet hit")
	H.check((lcS.hits or 0) > lhA, "stage " .. sid .. " steady laser hit")
	H.check(Play._GetRenderCaches().fxSnap.valid == true, "stage " .. sid .. " steady fx hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " steady bullet count")
	H.eq(stB.items, 80, "stage " .. sid .. " steady item count")
	H.eq(stB.effects, 40, "stage " .. sid .. " steady effect count")
	H.eq(stB.lasers, 8, "stage " .. sid .. " steady laser count")
	local okS, keyS, valS = allZero(stB, CHURN)
	H.check(okS, "stage " .. sid .. " steady zero non-point churn"
		.. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
end

Play.Close()
H.finish("render_slice19")
