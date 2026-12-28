-- 0.77.0 render performance slice 15: packed visible-first bullet snapshot
-- lists with a continuous-motion fast path, ANM draw-revision validation,
-- active/inactive laser snapshot lists, and raw-config background cache hits.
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
	H.finish("render_slice14")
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

local function snapshotPool(pool)
	local out = {}
	if not pool then return out end
	for i = 1, #pool.items do
		local t = pool.items[i]
		if t then
			out[i] = {
				px = t._px, py = t._py, w = t._w, h = t._h,
				u0 = t._u0, v0 = t._v0, u1 = t._u1, v1 = t._v1,
				cr = t._cr, cg = t._cg, cb = t._cb, ca = t._ca,
				rot = t._rot, blend = t._wantBlend, shown = t._shown,
			}
		end
	end
	return out
end

local function samePoolSnapshot(a, b, label)
	for i = 1, math.max(#a, #b) do
		local x, y = a[i], b[i]
		if (x == nil) ~= (y == nil) then
			error("FAIL: " .. label .. ": texture slot " .. i .. " presence differs", 2)
		end
		if x then
			for _, k in ipairs({ "px", "py", "w", "h", "u0", "v0", "u1", "v1", "cr", "cg", "cb", "ca", "rot", "blend", "shown" }) do
				if x[k] ~= y[k] then
					error("FAIL: " .. label .. ": texture slot " .. i .. " field " .. k
						.. " differs (" .. tostring(x[k]) .. " vs " .. tostring(y[k]) .. ")", 2)
				end
			end
		end
	end
end

-- ------------------------------------- visible-first bullet snapshot / continuous path
local sim, combat = startStage(1)
local denseSim, denseCombat, denseVisual, densePool = buildDenseScene()
for _ = 1, 8 do Play.Render() end
local caches = Play._GetRenderCaches()
local bf = caches.bulletFrame
H.check(bf ~= nil and bf.frame.valid == true, "bullet snapshot valid")
H.eq(bf.frame.snapN, 400, "snapshot holds 400 active bullets")
H.eq(bf.frame.v1, bf.frame.n1, "all non-rotating bullets packed visible")
H.eq(bf.frame.v2, bf.frame.n2, "all rotating bullets packed visible")
H.eq(bf.frame.v3, bf.frame.n3, "all sprite-7 bullets packed visible")
H.eq(bf.frame.cont, false, "steady snapshot not in continuous mode")

local st0 = Play._GetRenderStats()
local draws0 = st0.drawCalls
local h0 = bf.hits or 0
Play.Render()
local stS = Play._GetRenderStats()
H.check((bf.hits or 0) > h0, "steady snapshot hit")
H.eq(stS.drawCalls, draws0, "steady drawCalls stable")

-- Move all bullets: first moving frame arms continuous mode, then the
-- continuous loop takes over on the following moved frames.
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + ((i % 3) - 1) * 0.3
	b.y = b.y + 0.17
end
local mh0 = bf.moveHits or 0
Play.Render()
H.check((bf.moveHits or 0) > mh0, "moving frame fast-path hit")
H.eq(bf.frame.cont, true, "moving frame arms continuous mode")
H.eq(Play._GetRenderStats().apiPoint or 0, 400, "moving frame updates 400 points")
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + ((i % 3) - 1) * 0.3
	b.y = b.y + 0.17
end
Play.Render()
H.eq(bf.frame.cont, true, "continuous mode stays armed while moving")
H.eq(Play._GetRenderStats().apiPoint or 0, 400, "continuous frame updates 400 points")

-- Continuous fast path descriptor parity against a forced full redraw.
local pools = Play._GetTexturePools()
local mainPool, fxPool = pools["bullet:bullets"], pools["bullet:bullet_fx"]
local contMain, contFx = snapshotPool(mainPool), snapshotPool(fxPool)
local contDraws = Play._GetRenderStats().drawCalls
bf.frame.valid = false
Play.Render()
H.eq(Play._GetRenderStats().drawCalls, contDraws, "forced redraw drawCalls match continuous path")
samePoolSnapshot(contMain, snapshotPool(mainPool), "continuous path main pool parity")
samePoolSnapshot(contFx, snapshotPool(fxPool), "continuous path fx pool parity")
for _ = 1, 5 do Play.Render() end

-- A frame with no movement leaves continuous mode and resumes steady hits.
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + 0.2
end
Play.Render()
H.eq(bf.frame.cont, true, "single move frame arms continuous mode")
local h1 = bf.hits or 0
Play.Render()
H.eq(bf.frame.cont, false, "unchanged continuous frame returns to steady snapshot")
H.check((bf.hits or 0) > h1, "unchanged continuous frame counts steady hit")
Play.Render()
H.check((bf.hits or 0) > h1 + 1, "steady snapshot hit resumes")

-- Metadata changes still invalidate the continuous list.
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + 0.1
end
Play.Render()
H.eq(bf.frame.cont, true, "continuous mode armed before metadata mutation")
local bMeta = densePool[1]
local metaSprite = bMeta.sprite
bMeta.sprite = (metaSprite + 1) % 10
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "metadata change in continuous mode refreshes texture")
bMeta.sprite = metaSprite
for _ = 1, 5 do Play.Render() end

-- Off-screen bullets pack after the visible entries while totals stay exact.
local bOff = densePool[2]
local keepX, keepY = bOff.x, bOff.y
bOff.x = -200
for _ = 1, 5 do Play.Render() end
bf = Play._GetRenderCaches().bulletFrame
H.eq(bf.frame.snapN, 400, "off-screen bullet remains in snapshot count")
H.eq(bf.frame.n1 + bf.frame.n2 + bf.frame.n3, bf.frame.snapN, "packed category totals cover snapshot")
H.check(bf.frame.v1 + bf.frame.v2 + bf.frame.v3
	< bf.frame.n1 + bf.frame.n2 + bf.frame.n3, "off-screen bullet packed after visible entries")
for i = 1, 400 do
	local b = densePool[i]
	if b ~= bOff then b.x = b.x + 0.15 end
end
Play.Render()
local offMove0 = bf.moveHits or 0
local offHits0 = bf.hits or 0
bOff.x = -190
Play.Render()
H.check((bf.moveHits or 0) > offMove0, "off-screen move counts as moved hit")
H.eq(bf.hits or 0, offHits0, "off-screen move not a steady hit")
H.eq(Play._GetRenderStats().apiPoint or 0, 0, "off-screen move needs no point update")
for _ = 1, 4 do Play.Render() end
bOff.x, bOff.y = keepX, keepY
for _ = 1, 6 do Play.Render() end
H.eq(Play._GetRenderStats().enemyBullets, 400, "restored bullet count")

-- ------------------------------------- ANM draw revision validation
local testVm = Anm.NewVM("bullet_fx", 3)
Anm.Step(testVm)
testVm.visible = true
denseVisual.fx[41] = {
	kind = 4, vm = testVm, timer = 0, initialized = true,
	pos1x = 96, pos1y = 128,
}
for _ = 1, 4 do Play.Render() end
local def = testVm._defCache
H.check(def ~= nil and def.geoRev == testVm._geoRev, "effect default cache tracks draw revision")
local rev0 = testVm._geoRev
local fxFile = Anm.GetFile("bullet_fx")
local otherSprite
for sid in pairs(fxFile.sprites) do
	if sid ~= testVm.spriteId then otherSprite = sid; break end
end
H.check(otherSprite ~= nil, "bullet_fx has a second sprite")
H.check(Anm.SetStaticSprite(testVm, "bullet_fx", otherSprite), "SetStaticSprite succeeds")
H.check(testVm._geoRev > rev0, "SetStaticSprite bumps draw revision")
Play.Render()
H.check(testVm._defCache ~= nil and testVm._defCache.geoRev == testVm._geoRev,
	"SetStaticSprite invalidates draw cache")
local rev1 = testVm._geoRev
Anm.SetScript(testVm, "bullet_fx", 3)
H.check(testVm._geoRev > rev1, "SetScript bumps draw revision")
Anm.Step(testVm)
testVm.visible = true
for _ = 1, 4 do Play.Render() end

-- Script SET_COLOR bumps the revision (RGB is validated by the revision).
local revC = testVm._geoRev
testVm.pc = 1
testVm.time = 0
testVm.finished = false
testVm.visible = true
testVm.instrs = {
	{ t = 0, o = Anm.OP.SET_COLOR, a = { 0x0000ff } },
	{ t = 99, o = Anm.OP.EXIT, a = {} },
}
Anm.Step(testVm)
H.check(testVm._geoRev > revC, "SET_COLOR bumps draw revision")
Play.Render()
H.check(testVm._defCache ~= nil and testVm._defCache.geoRev == testVm._geoRev,
	"script color change invalidates draw cache")

-- Script SET_BLEND_ADD bumps the revision.
local revB = testVm._geoRev
testVm.pc = 1
testVm.time = 0
testVm.finished = false
testVm.visible = true
testVm.instrs = {
	{ t = 0, o = Anm.OP.SET_BLEND_ADD, a = {} },
	{ t = 99, o = Anm.OP.EXIT, a = {} },
}
Anm.Step(testVm)
H.check(testVm._geoRev > revB, "SET_BLEND_ADD bumps draw revision")
Play.Render()
H.check(testVm._defCache ~= nil and testVm._defCache.geoRev == testVm._geoRev,
	"script blend change invalidates draw cache")

-- Direct alpha/scale/rotation mutations remain individually validated.
local alpha0 = testVm.a
testVm.a = math.max(1, alpha0 - 100)
Play.Render()
H.check((Play._GetRenderStats().apiColor or 0) >= 1, "effect direct alpha still updates color")
testVm.a = alpha0
for _ = 1, 4 do Play.Render() end
denseVisual.fx[41] = nil
for _ = 1, 4 do Play.Render() end
H.eq(Play._GetRenderStats().effects, 40, "effect count restored")

-- ------------------------------------- laser active/inactive index lists
local lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot cache valid")
H.eq(lc.activeN, 8, "laser snapshot active list count")
H.eq(lc.inactiveN, 56, "laser snapshot inactive list count")
local lcHits0 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > lcHits0, "laser snapshot cache hit")
local slotLaser = lc.inactiveIdx[1]
local newLaser = combat.lasers[slotLaser]
local srcLaser = combat.lasers[1]
for k, v in pairs(srcLaser) do newLaser[k] = v end
newLaser.pos = { x = 120, y = 90 }
newLaser.active = true
newLaser.inUse = true
Play.Render()
lc = Play._GetRenderCaches().laserDrawCache
H.eq(lc.activeN, 9, "activating inactive slot rebuilds active list")
H.eq(lc.inactiveN, 55, "activating inactive slot shrinks inactive list")
local lcHits1 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > lcHits1, "laser cache hits after activation")
newLaser.inUse = false
newLaser.active = false
Play.Render()
lc = Play._GetRenderCaches().laserDrawCache
H.eq(lc.activeN, 8, "deactivating laser rebuilds active list")
H.eq(lc.inactiveN, 56, "deactivating laser restores inactive list")
for _ = 1, 4 do Play.Render() end

-- ------------------------------------- background raw config cache invalidation
local vbg = Play._GetVisual().bg
local oldBudget = Bg.CELL_BUDGET
Bg.CELL_BUDGET = 48
Play.Render()
local stBg = Play._GetRenderStats()
H.eq(stBg.bgBudget, 48, "raw budget change invalidates background cache")
H.check((stBg.bgCells or 0) <= 48, "rebuilt background respects new budget")
Bg.CELL_BUDGET = oldBudget
Play.Render()
H.eq(Play._GetRenderStats().bgBudget, oldBudget, "restored budget invalidates background cache")

-- ------------------------------------- all-stage dense steady/moving checks
for sid = 1, 7 do
	Play.Close()
	startStage(sid)
	buildDenseScene()
	for _ = 1, 6 do Play.Render() end
	caches = Play._GetRenderCaches()
	local bfS, lcS = caches.bulletFrame, caches.laserDrawCache
	H.check(bfS ~= nil and bfS.frame.valid == true, "stage " .. sid .. " bullet snapshot valid")
	H.eq(bfS.frame.n1 + bfS.frame.n2 + bfS.frame.n3, bfS.frame.snapN, "stage " .. sid .. " category totals")
	H.eq(bfS.frame.v1 + bfS.frame.v2 + bfS.frame.v3, bfS.frame.snapN, "stage " .. sid .. " all bullets visible-packed")
	H.eq(lcS.activeN, 8, "stage " .. sid .. " active lasers")
	H.eq(lcS.inactiveN, 56, "stage " .. sid .. " inactive lasers")
	local stA = Play._GetRenderStats()
	local hitsS = bfS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hitsS, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " bullet count")
	local okSt, keySt, valSt = allZero(stB, CHURN)
	H.check(okSt, "stage " .. sid .. " steady zero non-point churn"
		.. (okSt and "" or (" " .. tostring(keySt) .. "=" .. tostring(valSt))))
	H.eq(stB.apiPoint or 0, 0, "stage " .. sid .. " steady zero point churn")
	local poolS = Play._GetCombat().enemyBullets
	for i = 1, 400 do
		local b = poolS[i]
		b.x = b.x + 0.25
		b.y = b.y - 0.15
	end
	local movesS = bfS.moveHits or 0
	Play.Render()
	local stM = Play._GetRenderStats()
	H.check((bfS.moveHits or 0) > movesS, "stage " .. sid .. " moving fast path hit")
	H.eq(stM.apiPoint or 0, 400, "stage " .. sid .. " moving point updates")
	H.eq(stM.drawCalls, stA.drawCalls, "stage " .. sid .. " moving drawCalls stable")
	local okMv, keyMv, valMv = allZero(stM, CHURN)
	H.check(okMv, "stage " .. sid .. " moving zero non-point churn"
		.. (okMv and "" or (" " .. tostring(keyMv) .. "=" .. tostring(valMv))))
	-- Continuous mode target and steady return.
	local b2 = poolS[3]
	b2.x = b2.x + 0.2
	Play.Render()
	H.eq(bfS.frame.cont, true, "stage " .. sid .. " continuous mode armed")
	Play.Render()
	H.eq(bfS.frame.cont, false, "stage " .. sid .. " continuous returns to steady")
end
Play.Close()

H.finish("render_slice14")
