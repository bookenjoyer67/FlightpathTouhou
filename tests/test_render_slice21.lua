-- 0.88.0 render performance slice 22: background camera/config/fog/content
-- revision watchers + leaner whole-bg/item/overlay cache validation, the
-- default drawVM _defCache nil-fallback fix, spell-cloud VM watcher fast path,
-- Render tail split/lazy stats/totals, and the visible sprite-7 age watcher.
-- Verifies exact invalidation semantics, plain checkpoint capture and all-stage
-- dense steady/moving counters/churn parity.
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
	H.finish("render_slice21")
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
	combat.items = {}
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

-- ------------------------------------------------ sprite-7 age watcher
local caches = Play._GetRenderCaches()
local bf = caches.bulletFrame
H.check(bf ~= nil and bf.frame ~= nil and bf.frame.valid == true, "bullet snapshot valid after warmup")
local fc = bf.frame
H.eq(fc.snapN, 400, "bullet snapshot holds 400 active bullets")
local bNonRot = fc.r1[1]
local bAge = fc.r3[1]
H.check(bNonRot ~= nil and bAge ~= nil, "non-rotating and sprite-7 bullets present")
H.eq(rawget(bAge, "age"), nil, "sprite-7 age stored behind proxy")
H.check(rawget(bNonRot, "age") ~= nil, "non-sprite-7 age stays a raw field")

local hAge = bf.hits or 0
local ageRev = fc.metaRev
bAge.age = bAge.age
Play.Render()
H.check((bf.hits or 0) > hAge, "same-value age write keeps snapshot hit")
H.eq(bf.frame.metaRev, ageRev, "same-value age write keeps metadata revision")

-- Non-sprite-7 age changes are not snapshot-keyed and keep the hit.
hAge = bf.hits or 0
bNonRot.age = bNonRot.age + 5
Play.Render()
H.check((bf.hits or 0) > hAge, "non-sprite-7 age change keeps snapshot hit")

-- Direct visible sprite-7 age mutation bumps the revision, misses and
-- refreshes the sprite cell (10 -> 2, 18 -> 3).
local keepAge = bAge.age
hAge = bf.hits or 0
bAge.age = 18
Play.Render()
H.check((bf.hits or 0) == hAge, "sprite-7 age change misses snapshot")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "sprite-7 age change refreshes texture cell")
bAge.age = keepAge
warm(5)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame
H.check(fc.valid == true, "snapshot recaptures after age restore")

-- Offscreen sprite-7 bullet is unwatched (age unhooked), so age mutation keeps
-- the snapshot hit; re-entering recaptures with the mutated age.
local bOff = fc.r3[2]
H.check(bOff ~= nil, "second sprite-7 bullet present")
local keepX, keepY, offAge = bOff.x, bOff.y, bOff.age
local keepCell = math.floor((offAge % 20) / 5)
bOff.x = -300
warm(6)
bf = Play._GetRenderCaches().bulletFrame
H.check(bf.frame.valid == true, "snapshot valid with offscreen sprite-7 bullet")
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen sprite-7 bullet excluded")
H.check(rawget(bOff, "age") ~= nil, "offscreen sprite-7 age unhooked to raw field")
local hOff = bf.hits or 0
bOff.age = bOff.age + 5
Play.Render()
H.check((bf.hits or 0) > hOff, "offscreen sprite-7 age mutation keeps snapshot hit")
bOff.x, bOff.y = keepX, keepY
Play.Render()
H.check((Play._GetRenderStats().enemyBullets) == 400, "re-entering bullet restores visible count")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "re-entering bullet uses mutated age cell")
warm(5)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame
bOff.age = offAge
warm(5)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame
H.check(fc.valid == true, "snapshot valid after offscreen age restore")

-- Checkpoint copies the proxied age value into plain data.
local cp = T.Checkpoint.Capture(sim)
H.check(cp ~= nil and cp.enemyBullets ~= nil, "checkpoint captures dense bullets")
local cpFound = nil
for i = 1, #cp.enemyBullets do
	local c = cp.enemyBullets[i]
	if type(c) == "table" and c.sprite == 7 and c.x == bAge.x and c.y == bAge.y then
		cpFound = c
		break
	end
end
H.check(cpFound ~= nil, "checkpoint holds visible sprite-7 bullet")
if cpFound then
	H.eq(getmetatable(cpFound), nil, "checkpoint bullet is plain data")
	H.eq(cpFound.age, bAge.age, "checkpoint copies proxied age")
end

-- ------------------------------------------------ background watchers/cache
local bg = visual.bg
local quads = visual.bgQuads
H.check(getmetatable(bg) ~= nil, "background fields wrapped")
H.eq(rawget(bg, "posX"), nil, "camera posX behind proxy")
H.eq(rawget(bg, "fogR"), nil, "fogR behind proxy")
H.eq(rawget(bg, "fogNear"), nil, "fogNear behind proxy")
H.eq(type(bg.posX), "number", "proxied posX reads through")
H.eq(type(bg.fogR), "number", "proxied fogR reads through")

-- Camera change invalidates cell collection; fog colour only invalidates the
-- draw cache (cell revision stays stable), matching the exact split.
local rev0 = quads._bgRev
bg.posX = bg.posX + 3
Play.Render()
H.eq(quads._bgRev, rev0 + 1, "camera change bumps cell revision")
bg.posX = bg.posX - 3
Play.Render()
H.eq(quads._bgRev, rev0 + 2, "camera restore bumps cell revision")
warm(4)
local revFog = quads._bgRev
local oldFogR = bg.fogR
bg.fogR = (oldFogR + 73) % 256
Play.Render()
H.eq(quads._bgRev, revFog, "fog colour change keeps cell revision")
H.check((Play._GetRenderStats().apiColor or 0) >= 1, "fog colour change redraws fog overlay colours")
H.check(quads._bgCache ~= nil, "whole-bg draw cache exists")
bg.fogR = oldFogR
Play.Render()
H.eq(quads._bgRev, revFog, "fog restore keeps cell revision")
warm(4)

-- Content revision (object dirty) invalidates cell collection.
local revC = quads._bgRev
bg.objects[1]._geomDirty = true
Play.Render()
H.eq(quads._bgRev, revC + 1, "object dirty content change bumps cell revision")
warm(4)

-- Background config metatable reads/writes and invalidates cache.
local oldBudget = Bg.CELL_BUDGET
H.eq(Bg.CELL_BUDGET, oldBudget, "config reads through metatable")
local revB = quads._bgRev
Bg.CELL_BUDGET = 48
H.eq(Bg.CELL_BUDGET, 48, "config write reads back")
Play.Render()
H.eq(quads._bgRev, revB + 1, "config change bumps cell revision")
H.eq(Play._GetRenderStats().bgBudget, 48, "lazy bgBudget reports changed config")
Bg.CELL_BUDGET = oldBudget
Play.Render()
H.eq(Play._GetRenderStats().bgBudget, oldBudget, "lazy bgBudget restored")
warm(4)

-- Lazy background stats + numeric perf totals sync parity.
Play.ResetPerf()
Play.Render()
local st1 = Play._GetRenderStats()
local cells1, drawn1, fogAdd1 = st1.bgCells, st1.bgDrawn, st1.bgFogAdd
H.eq(st1.bgCoarsened, Bg.lastStats.coarsened, "lazy bgCoarsened matches lastStats")
H.eq(st1.bgDropped, Bg.lastStats.dropped, "lazy bgDropped matches lastStats")
H.eq(st1.bgRefined, Bg.lastStats.refined, "lazy bgRefined matches lastStats")
H.eq(st1.bgCulled, Bg.lastStats.culled, "lazy bgCulled matches lastStats")
H.eq(st1.bgInstCulled, Bg.lastStats.instancesCulled, "lazy bgInstCulled matches lastStats")
H.eq(st1.bgTolerance, Bg.CELL_TOLERANCE, "lazy bgTolerance matches config")
H.eq(st1.bgSubstepTolerance, Bg.SUBSTEP_TOLERANCE, "lazy bgSubstepTolerance matches config")
local p1 = Play._GetPerfMetrics()
H.eq(p1.bgCellsTotal, cells1, "perf bgCellsTotal synced")
H.eq(p1.bgDrawnTotal, drawn1, "perf bgDrawnTotal synced")
H.eq(p1.bgFogAddTotal, fogAdd1, "perf bgFogAddTotal synced")
H.check(cells1 > 0 and drawn1 > 0, "dense background stats nonzero")
Play.Render()
local p2 = Play._GetPerfMetrics()
H.eq(p2.bgCellsTotal, cells1 * 2, "perf bgCellsTotal accumulates across frames")
H.eq(p2.bgDrawnTotal, drawn1 * 2, "perf bgDrawnTotal accumulates across frames")
Play.ResetPerf()
Play.Render()
H.check(Play._GetPerfMetrics().bgCellsTotal == cells1, "ResetPerf resets background totals")

-- ------------------------------------------------ spell-cloud VM watcher/cache
local spvm = visual.spellVM
H.check(spvm ~= nil, "spell-cloud VM present")
warm(4)
local tc = Play._GetRenderCaches().tileCache
H.check(tc ~= nil, "tile cache exists after spell-cloud warmup")
H.check(getmetatable(spvm) ~= nil, "spell VM fields wrapped after draw")
H.eq(rawget(spvm, "uvx"), nil, "spell uvx behind proxy")
H.eq(rawget(spvm, "a"), nil, "spell alpha behind proxy")
local th0 = tc.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) > th0, "spell-cloud cache hits steadily")
H.check(Play._GetRenderStats().spellBackground == true, "spell-cloud drawn on hit")
th0 = Play._GetRenderCaches().tileCache.hits or 0
local uvx0, a0, add0 = spvm.uvx, spvm.a, spvm.blendAdd
spvm.uvx = uvx0 + 0.07
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th0, "spell-cloud misses on UV scroll")
spvm.uvx = uvx0
warm(3)
th0 = Play._GetRenderCaches().tileCache.hits or 0
spvm.a = a0 - 40
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th0, "spell-cloud misses on alpha")
spvm.a = a0
warm(3)
th0 = Play._GetRenderCaches().tileCache.hits or 0
spvm.blendAdd = not add0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th0, "spell-cloud misses on blend")
spvm.blendAdd = add0
warm(4)
th0 = Play._GetRenderCaches().tileCache.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) > th0, "spell-cloud re-engages after restore")

-- ------------------------------------------------ default drawVM _defCache fix
local pl = sim.player
local origState, origTimer = pl.state, pl.stateTimer
local pvm = visual.playerVM
pvm._defCache = nil
pvm._drawCache = {}
pl.state = T.Combat.PLAYER_STATE_INVULNERABLE
pl.stateTimer = 2 -- t % 8 >= 2: default (opts-free) drawVMDef path
Play.Render()
H.check(pvm._defCache ~= nil, "opts-free drawVMDef populates _defCache even with stale _drawCache")
pl.state, pl.stateTimer = origState, origTimer
warm(4)

-- ------------------------------------------------ all-stage dense parity
for sid = 1, 7 do
	Play.Close()
	startStage(sid)
	buildDenseScene()
	warm(6)
	local cs = Play._GetRenderCaches()
	local bfS = cs.bulletFrame
	H.check(bfS ~= nil and bfS.frame ~= nil and bfS.frame.valid == true,
		"stage " .. sid .. " bullet snapshot valid")
	local stA = Play._GetRenderStats()
	local hA = bfS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hA, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " steady bullet count")
	H.eq(stB.items, 80, "stage " .. sid .. " steady item count")
	H.eq(stB.effects, 40, "stage " .. sid .. " steady effect count")
	H.eq(stB.lasers, 8, "stage " .. sid .. " steady laser count")
	local okS, keyS, valS = allZero(stB, CHURN)
	H.check(okS, "stage " .. sid .. " steady zero non-point churn"
		.. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
	local poolS = Play._GetCombat().enemyBullets
	for i = 1, 400 do
		local b = poolS[i]
		b.x = b.x + 0.25
		b.y = b.y - 0.15
	end
	local m0 = bfS.moveHits or 0
	Play.Render()
	local stM = Play._GetRenderStats()
	H.check((bfS.moveHits or 0) > m0, "stage " .. sid .. " moving fast path hit")
	H.eq(stM.apiPoint or 0, 400, "stage " .. sid .. " moving point updates")
	H.eq(stM.drawCalls, stA.drawCalls, "stage " .. sid .. " moving drawCalls stable")
	local okM, keyM, valM = allZero(stM, CHURN)
	H.check(okM, "stage " .. sid .. " moving zero non-point churn"
		.. (okM and "" or (" " .. tostring(keyM) .. "=" .. tostring(valM))))
end

Play.Close()
local closed = Play._GetRenderCaches()
H.eq(closed.bulletFrame, nil, "close releases bullet snapshot")
H.eq(closed.itemFrame, nil, "close releases item snapshot")
H.eq(closed.fxSnap, nil, "close releases effect snapshot")
H.eq(closed.laserDrawCache, nil, "close releases laser snapshot")
H.eq(closed.tileCache, nil, "close releases tile cache")
H.finish("render_slice21")
