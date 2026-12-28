-- 0.76.0 render performance slice 14: parallel bullet/item snapshots, batched
-- effect-list default drawVM hits, spell-cloud tile cache, HUD visibility
-- guard, compact-log guard, and background instance placement cache validation
-- by immutable pos-table reference.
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
	H.finish("render_slice13")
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

-- ------------------------------------------------ dense Stage 1 snapshot paths
local sim, combat = startStage(1)
local denseSim, denseCombat, denseVisual, densePool = buildDenseScene()
for _ = 1, 8 do Play.Render() end
local caches = Play._GetRenderCaches()
local bf, ifr = caches.bulletFrame, caches.itemFrame
local tc = caches.tileCache
H.check(bf ~= nil and bf.frame.valid == true, "bullet snapshot valid")
H.eq(bf.frame.snapN, 400, "bullet snapshot holds 400 active bullets")
H.eq(bf.frame.n1, 200, "non-rotating list count")
H.eq(bf.frame.n2, 160, "rotating list count")
H.eq(bf.frame.n3, 40, "sprite-7 age list count")
H.check(type(bf.frame.r1) == "table" and type(bf.frame.x1) == "table"
	and type(bf.frame.te1) == "table", "bullet snapshot uses parallel arrays")
H.check(ifr ~= nil and ifr.frame.valid == true, "item snapshot valid")
H.check(type(ifr.frame.r) == "table" and type(ifr.frame.xs) == "table",
	"item snapshot uses parallel arrays")
H.check(tc ~= nil and (tc.hits or 0) > 0, "spell-cloud tile cache hit after warm-up")
-- Sim bullets stay plain (no renderer cache fields written onto them).
H.eq(densePool[1]._px, nil, "bullet snapshot does not pollute sim bullets")
H.eq(densePool[1]._bToken, nil, "bullet snapshot leaves no texture token on bullets")

local st0 = Play._GetRenderStats()
local draws0, items0, bullets0, lasers0 = st0.drawCalls, st0.items, st0.enemyBullets, st0.lasers
local h0, mh0, ih0, th0 = bf.hits or 0, bf.moveHits or 0, ifr.hits or 0, tc.hits or 0
Play.Render()
local st1 = Play._GetRenderStats()
H.check((bf.hits or 0) > h0, "steady bullet snapshot hit")
H.check((ifr.hits or 0) > ih0, "steady item snapshot hit")
H.check((tc.hits or 0) > th0, "steady spell-cloud tile cache hit")
H.eq(st1.drawCalls, draws0, "steady drawCalls stable")
local ok1, key1, val1 = allZero(st1, CHURN)
H.check(ok1, "steady zero non-point churn" .. (ok1 and "" or (" " .. tostring(key1) .. "=" .. tostring(val1))))

-- Moving fast path parity through the parallel snapshot arrays.
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + ((i % 3) - 1) * 0.3
	b.y = b.y + 0.17
end
Play.Render()
local stM = Play._GetRenderStats()
H.check((bf.moveHits or 0) > mh0, "moving frame uses bullet position fast path")
H.eq(stM.apiPoint or 0, 400, "moving frame updates all moved bullet positions")
H.eq(stM.enemyBullets, 400, "moving bullet count")
H.eq(stM.items, items0, "moving items preserved")
H.eq(stM.lasers, lasers0, "moving lasers preserved")
local okM, keyM, valM = allZero(stM, CHURN)
H.check(okM, "moving frame zero non-point churn" .. (okM and "" or (" " .. tostring(keyM) .. "=" .. tostring(valM))))

local pools = Play._GetTexturePools()
local mainPool = pools["bullet:bullets"]
local fxPool = pools["bullet:bullet_fx"]
local fastMain, fastFx = snapshotPool(mainPool), snapshotPool(fxPool)
local fastDraws = stM.drawCalls
caches.bulletFrame.frame.valid = false
Play.Render()
local stFull = Play._GetRenderStats()
H.eq(stFull.drawCalls, fastDraws, "forced full redraw drawCalls match")
samePoolSnapshot(fastMain, snapshotPool(mainPool), "moving fast path main pool parity")
samePoolSnapshot(fastFx, snapshotPool(fxPool), "moving fast path fx pool parity")
for _ = 1, 4 do Play.Render() end

-- Moving an already-offscreen bullet (no pooled texture) still counts as a
-- moved fast-path hit without any point update (0.76.0 moved-flag derivation).
local offBullet = densePool[2]
local xKeep = offBullet.x
offBullet.x = -200
for _ = 1, 5 do Play.Render() end
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen bullet dropped from count")
local mhOff, hOff = bf.moveHits or 0, bf.hits or 0
offBullet.x = -190
Play.Render()
local stOff = Play._GetRenderStats()
H.check((bf.moveHits or 0) == mhOff + 1, "offscreen bullet movement counts as moved hit")
H.eq(bf.hits or 0, hOff, "offscreen bullet movement is not a steady hit")
H.eq(stOff.enemyBullets, 399, "offscreen moved bullet stays uncounted")
H.eq(stOff.apiPoint or 0, 0, "offscreen bullet movement needs no point update")
offBullet.x = xKeep
for _ = 1, 5 do Play.Render() end
H.eq(Play._GetRenderStats().enemyBullets, 400, "restored bullet count after offscreen")

-- Item snapshot invalidation and restoration.
local item = combat.items[1]
local itemX = item.x
local ih1 = ifr.hits or 0
item.x = itemX + 7
Play.Render()
H.check((Play._GetRenderStats().apiPoint or 0) >= 1, "item move updates position")
H.check((ifr.hits or 0) == ih1, "item move misses snapshot")
item.x = itemX
for _ = 1, 4 do Play.Render() end
local ih2 = ifr.hits or 0
Play.Render()
H.check((ifr.hits or 0) > ih2, "item snapshot re-engages after restore")

-- ------------------------------------------------ spell-cloud tile cache
local spvm = denseVisual.spellVM
H.check(spvm ~= nil, "spell-cloud VM present")
local tilePool = pools["bg:fx_cloud"]
H.check(tilePool ~= nil, "spell-cloud texture pool present")
for _ = 1, 3 do Play.Render() end
tc = Play._GetRenderCaches().tileCache
local tileFast = snapshotPool(tilePool)
local tileDraws = Play._GetRenderStats().drawCalls
-- Force one full tile redraw and compare descriptor parity with the cached hit.
tc.start = -1
Play.Render()
local stTileFull = Play._GetRenderStats()
H.eq(stTileFull.drawCalls, tileDraws, "tile cache miss drawCalls match")
samePoolSnapshot(tileFast, snapshotPool(tilePool), "tile cache hit/miss pool parity")
for _ = 1, 3 do Play.Render() end
tc = Play._GetRenderCaches().tileCache
local th1 = tc.hits or 0
local uvx0, a0, add0 = spvm.uvx, spvm.a, spvm.blendAdd
spvm.uvx = uvx0 + 0.07
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th1, "tile cache invalidates on UV scroll")
for _ = 1, 3 do Play.Render() end
th1 = Play._GetRenderCaches().tileCache.hits or 0
spvm.a = a0 - 40
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th1, "tile cache invalidates on alpha")
spvm.a = a0
for _ = 1, 3 do Play.Render() end
th1 = Play._GetRenderCaches().tileCache.hits or 0
spvm.blendAdd = not add0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == th1, "tile cache invalidates on blend")
spvm.blendAdd = add0
spvm.uvx = uvx0
for _ = 1, 4 do Play.Render() end
th1 = Play._GetRenderCaches().tileCache.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) > th1, "tile cache re-engages after restore")

-- ------------------------------------------------ batched effect list draws
H.eq(Play._GetRenderStats().effects, 40, "all 40 effects counted")
local fxEntry1, fxEntry2 = denseVisual.fx[1], denseVisual.fx[2]
local vm1 = fxEntry1.vm
-- Duplicate VM at a different position exercises fast-path position/token
-- fallback in SU.drawFxList with full-redraw descriptor parity.
local fx2Keep = fxEntry2
denseVisual.fx[2] = {
	kind = fxEntry1.kind, vm = vm1, timer = 0, initialized = true,
	pos1x = fxEntry1.pos1x + 41, pos1y = fxEntry1.pos1y + 17,
}
for _ = 1, 4 do Play.Render() end
local sharedFx = snapshotPool(fxPool)
local sharedDraws = Play._GetRenderStats().drawCalls
vm1._defCache = nil
Play.Render()
H.eq(Play._GetRenderStats().drawCalls, sharedDraws, "duplicate VM forced redraw drawCalls match")
samePoolSnapshot(sharedFx, snapshotPool(fxPool), "duplicate VM effect draw parity")
denseVisual.fx[2] = fx2Keep
vm1._defCache = nil
for _ = 1, 4 do Play.Render() end
H.eq(Play._GetRenderStats().effects, 40, "effect count restored")

-- Corrupting one effect texture token falls back to drawVMDef and restores it.
local fxInfos = denseVisual.fx[1].vm._defCache
H.check(fxInfos ~= nil, "effect default cache populated")
local d = denseVisual.fx[1].vm._defCache
local tex = d.items[1]
tex._bToken = nil
Play.Render()
H.check(tex._bToken ~= nil, "effect token restored through fallback")

-- ------------------------------------------------ guards for logs/HUD
-- compactVisualLogs fast guard still compacts a consumed log once past 129.
local visualS = Play._GetVisual()
sim.sfx = {}
for i = 1, 150 do sim.sfx[i] = { tick = 0, gameTick = 0, id = 0 } end
visualS.sfxCursor = 140
Play.Render()
H.eq(#sim.sfx, 11, "long consumed sfx log compacted")
H.eq(visualS.sfxCursor, 1, "sfx cursor reset after compaction")
sim.sfx = {}
visualS.sfxCursor = 1
for _ = 1, 4 do Play.Render() end

-- HUD visibility guard keeps steady playing HUD shown and menu hidden.
local hud = Play._GetHud()
H.check(hud.score:IsShown(), "playing HUD shown")
Play.Render()
H.check(hud.score:IsShown(), "playing HUD stays shown on steady frame")
Play.Close()
Play.Render()
H.check(not hud.score:IsShown(), "menu HUD hidden after close")

-- ------------------------------------------- docs/BG synthetic validation
-- Background instance placement change by replacing the pos table invalidates
-- the unchanged-frame CollectQuads cache (same contract as 0.57.0 test).
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = { [1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) } },
} } } })
local std = {
	objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 },
		quads = { { type = 0, anmScript = 1, pos = { 0, 0, 0 }, size = { 32, 48 } } } } },
	instances = { { id = 0, pos = { 192, 224, 0 } } },
	script = {},
}
local tbg = Bg.New(std)
local tbuf = {}
local cells1 = Bg.CollectQuads(tbg, tbuf)
local rev1 = tbuf._bgRev
H.eq(rev1, 1, "synthetic background first revision")
local cells2 = Bg.CollectQuads(tbg, tbuf)
H.eq(tbuf._bgRev, rev1, "synthetic background unchanged cache hit")
std.instances[1].pos = { 210, 224, 0 }
local cells3 = Bg.CollectQuads(tbg, tbuf)
H.eq(tbuf._bgRev, rev1 + 1, "synthetic background instance replacement invalidates")
H.check(cells3[1] ~= nil, "synthetic background instance still emits cell")
local fresh = Bg.CollectQuads(tbg, {})
H.eq(#cells3, #fresh, "synthetic background fresh cell count")
H.near(cells3[1].x, fresh[1].x, 1e-4, "synthetic background fresh geometry matches")

-- ------------------------------------------- all stages dense steady/moving
for sid = 1, 7 do
	Play.Close()
	H.eq(Play._GetRenderCaches().tileCache, nil, "stage " .. sid .. " close releases tile cache")
	startStage(sid)
	buildDenseScene()
	for _ = 1, 6 do Play.Render() end
	caches = Play._GetRenderCaches()
	local bfS, ifS, tcS = caches.bulletFrame, caches.itemFrame, caches.tileCache
	H.check(bfS ~= nil and bfS.frame.valid == true, "stage " .. sid .. " bullet snapshot valid")
	H.eq(bfS.frame.n1 + bfS.frame.n2 + bfS.frame.n3, bfS.frame.snapN, "stage " .. sid .. " category totals")
	H.check(type(bfS.frame.r1) == "table" and type(bfS.frame.te3) == "table",
		"stage " .. sid .. " parallel bullet arrays present")
	H.check(ifS ~= nil and ifS.frame.valid == true, "stage " .. sid .. " item snapshot valid")
	H.check(tcS ~= nil, "stage " .. sid .. " tile cache created")
	local stA = Play._GetRenderStats()
	local hitsS, movesS, itemHitsS, tileHitsS = bfS.hits or 0, bfS.moveHits or 0, ifS.hits or 0, tcS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hitsS, "stage " .. sid .. " steady bullet hit")
	H.check((ifS.hits or 0) > itemHitsS, "stage " .. sid .. " steady item hit")
	H.check((tcS.hits or 0) > tileHitsS, "stage " .. sid .. " steady tile hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " bullet count")
	H.eq(stB.items, 80, "stage " .. sid .. " item count")
	H.eq(stB.lasers, 8, "stage " .. sid .. " laser count")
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
	local tileHitsM = tcS.hits or 0
	Play.Render()
	local stM2 = Play._GetRenderStats()
	H.check((bfS.moveHits or 0) > movesS, "stage " .. sid .. " moving fast path hit")
	H.eq(stM2.apiPoint or 0, 400, "stage " .. sid .. " moving point updates")
	H.eq(stM2.drawCalls, stA.drawCalls, "stage " .. sid .. " moving drawCalls stable")
	H.check((tcS.hits or 0) > tileHitsM, "stage " .. sid .. " moving tile hit")
	local okMv, keyMv, valMv = allZero(stM2, CHURN)
	H.check(okMv, "stage " .. sid .. " moving zero non-point churn"
		.. (okMv and "" or (" " .. tostring(keyMv) .. "=" .. tostring(valMv))))
end
Play.Close()
H.eq(Play._GetRenderCaches().tileCache, nil, "close releases tile cache")

H.finish("render_slice13")
