-- 0.78.0 render performance slice 16: unchanged effect-list snapshot,
-- background instance/object revision proxies, off-screen bullet metadata
-- skip, early spell-cloud/background cell cache hits, bulk pool draw counts
-- and reduced per-frame Render setup.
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
	H.finish("render_slice15")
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

-- ------------------------------------------------ effect-list snapshot
local snap = Play._GetRenderCaches().fxSnap
H.check(snap ~= nil and snap.valid == true, "effect snapshot valid after warmup")
H.eq(snap.n, 40, "effect snapshot length")
H.eq(snap.poolN, 1, "effect snapshot single pool")
H.eq(snap.tails, 5, "effect snapshot tail count")
H.eq(snap.pools[1].start, 0, "effect snapshot pool start")
H.eq(snap.pools[1].count, 40, "effect snapshot pool count")
local st0 = Play._GetRenderStats()
local draws0 = st0.drawCalls
Play.Render()
local st1 = Play._GetRenderStats()
H.eq(st1.effects, 40, "snapshot hit effect count")
H.eq(st1.tailParticles, 5, "snapshot hit tail count")
H.eq(st1.drawCalls, draws0, "snapshot hit drawCalls stable")
H.eq(st1.apiPoint or 0, 0, "snapshot hit no point churn")

local function effectMiss(label, mutate, restore, statKey)
	local old = mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	H.check((st[statKey] or 0) >= 1, label .. " updates " .. statKey)
	H.eq(Play._GetRenderCaches().fxSnap.valid, false, label .. " invalidates snapshot")
	restore(old)
	warm(4)
	H.eq(Play._GetRenderCaches().fxSnap.valid, true, label .. " snapshot recaptures")
end
local e1 = visual.fx[1]
local vm1 = e1.vm
effectMiss("effect position",
	function() local old = e1.pos1x; e1.pos1x = old + 7; return old end,
	function(old) e1.pos1x = old end, "apiPoint")
effectMiss("effect alpha",
	function() local old = vm1.a; vm1.a = math.max(1, old - 60); return old end,
	function(old) vm1.a = old end, "apiColor")
effectMiss("effect scale",
	function() local old = vm1.scaleX; vm1.scaleX = old * 1.4; return old end,
	function(old) vm1.scaleX = old end, "apiSize")
effectMiss("effect rotation",
	function() local old = vm1.rotationZ; vm1.rotationZ = old + 0.35; return old end,
	function(old) vm1.rotationZ = old end, "apiRotate")

local visible0 = vm1.visible
vm1.visible = false
Play.Render()
H.check(Play._GetRenderStats().effects >= 40, "invisible effect still counted")
H.eq(Play._GetRenderCaches().fxSnap.valid, false, "invisible effect disables snapshot")
vm1.visible = visible0
warm(4)
H.eq(Play._GetRenderCaches().fxSnap.valid, true, "snapshot recaptures after visibility restore")

local cache0 = vm1._defCache
vm1._defCache = nil
Play.Render()
H.check(vm1._defCache ~= nil, "effect cache rebuilt on miss")
vm1._defCache = cache0
warm(4)
H.eq(Play._GetRenderCaches().fxSnap.valid, true, "snapshot valid after cache restore")

snap = Play._GetRenderCaches().fxSnap
local fxTex = snap.tex[1]
fxTex._bToken = nil
Play.Render()
H.check(fxTex._bToken ~= nil, "effect token restored through fallback")
warm(4)
H.eq(Play._GetRenderCaches().fxSnap.valid, true, "snapshot recaptures after token repair")

-- Appending/removing an effect entry changes the snapshot length.
visual.fx[41] = {
	kind = 4, vm = Anm.NewVM("bullet_fx", 3), timer = 0, initialized = true,
	pos1x = 100, pos1y = 120,
}
Anm.Step(visual.fx[41].vm)
visual.fx[41].vm.visible = true
Play.Render()
H.eq(Play._GetRenderStats().effects, 41, "appended effect counted")
H.eq(Play._GetRenderCaches().fxSnap.valid, false, "effect length change invalidates snapshot")
visual.fx[41] = nil
warm(4)
H.eq(Play._GetRenderCaches().fxSnap.valid, true, "snapshot recaptures after removal")

-- A shifted per-pool start count invalidates the bulk count restore.
snap = Play._GetRenderCaches().fxSnap
snap.pools[1].start = -1
Play.Render()
H.eq(Play._GetRenderStats().effects, 40, "pool start mismatch redraws effects")
warm(4)
H.eq(Play._GetRenderCaches().fxSnap.valid, true, "snapshot recaptures after pool start fix")

-- ------------------------------------------------ laser inactive-list flag
local lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot valid")
local slotL = lc.inactiveIdx[1]
local savedL = combat.lasers[slotL]
combat.lasers[slotL] = nil
Play.Render()
lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot valid with nil inactive slot")
H.eq(Play._GetRenderStats().lasers, 8, "laser count preserved with nil inactive slot")
combat.lasers[slotL] = savedL
warm(4)
lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot valid after restore")

-- ------------------------------------------------ tile / background early caches
local tile = Play._GetRenderCaches().tileCache
H.check(tile ~= nil, "tile cache present")
H.eq(tile.layerKey, "bg", "tile cache stores layer key")
H.check(tile.pid ~= nil, "tile cache stores pool id")
local tileHits = tile.hits or 0
local tileDraws = Play._GetRenderStats().drawCalls
Play.Render()
H.check((tile.hits or 0) > tileHits, "tile cache hit resumes")
H.eq(Play._GetRenderStats().drawCalls, tileDraws, "tile cache hit drawCalls stable")

-- ------------------------------------------------ off-screen bullet metadata skip
local bOff = densePool[2]
local keepX, keepY = bOff.x, bOff.y
local keepSprite, keepOffset = bOff.sprite, bOff.spriteOffset
bOff.x = -200
warm(6)
local bf = Play._GetRenderCaches().bulletFrame
H.check(bf ~= nil and bf.frame.valid == true, "bullet snapshot valid with offscreen bullet")
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen bullet excluded from visible count")
local offHits0 = bf.hits or 0
bOff.sprite = (keepSprite + 1) % 10
bOff.spriteOffset = (keepOffset + 1) % 4
Play.Render()
local stOff = Play._GetRenderStats()
H.check((bf.hits or 0) > offHits0, "offscreen metadata change does not miss steady snapshot")
H.eq(stOff.enemyBullets, 399, "offscreen bullet still excluded")
H.eq(stOff.apiTexCoord or 0, 0, "offscreen metadata change needs no texture API")
-- Returning into bounds must miss and rebuild with the new metadata.
bOff.x, bOff.y = keepX, keepY
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 400, "bullet re-entering bounds misses and rebuilds")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1,
	"re-entering bullet refreshes texture for changed metadata")
bOff.sprite, bOff.spriteOffset = keepSprite, keepOffset
warm(5)
bf = Play._GetRenderCaches().bulletFrame
H.check(bf ~= nil and bf.frame.valid == true, "bullet snapshot valid after restore")
H.eq(Play._GetRenderStats().enemyBullets, 400, "restored bullet count")

-- ------------------------------------------------ background revision proxies
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = { [1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) } },
} } } })
local rstd = {
	objectList = { { id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 },
		quads = { { type = 0, anmScript = 1, pos = { 0, 0, 0 }, size = { 32, 48 } } } } },
	instances = { { id = 0, pos = { 192, 224, 0 } } },
	script = {},
}
local tbg = Bg.New(rstd)
local tbuf = {}
local cells1 = Bg.CollectQuads(tbg, tbuf)
local rev1 = tbuf._bgRev
H.eq(rev1, 1, "proxy background first revision")
H.check(getmetatable(rstd.instances[1]) ~= nil, "instance proxy installed")
H.check(rstd.instances[1].pos ~= nil, "instance proxy pos reads through")
H.eq(Bg.CollectQuads(tbg, tbuf), tbuf, "background cache hit output")
H.eq(tbuf._bgRev, rev1, "background cache hit does not rewrite output")
local obj = tbg.objects[1]
H.eq(obj._staticsDirty, false, "object proxy dirty flag reads false after collect")
obj._staticsDirty = true
H.eq(obj._staticsDirty, true, "object proxy dirty flag writes through")
local cells2 = Bg.CollectQuads(tbg, tbuf)
H.eq(tbuf._bgRev, rev1 + 1, "object dirty flag invalidates background cache")
H.eq(obj._staticsDirty, false, "object dirty flag clears after rebuild")
local fresh2 = Bg.CollectQuads(tbg, {})
H.eq(#cells2, #fresh2, "object-dirty rebuild cell count matches fresh")
rstd.instances[1].pos = { 210, 224, 0 }
local cells3 = Bg.CollectQuads(tbg, tbuf)
H.eq(tbuf._bgRev, rev1 + 2, "instance pos replacement invalidates proxy cache")
local fresh3 = Bg.CollectQuads(tbg, {})
H.eq(#cells3, #fresh3, "instance-dirty rebuild cell count matches fresh")
H.near(cells3[1].x, fresh3[1].x, 1e-4, "instance-dirty geometry matches fresh")

-- ------------------------------------------------ all-stage dense counters
for sid = 1, 7 do
	Play.Close()
	startStage(sid)
	buildDenseScene()
	warm(6)
	local caches = Play._GetRenderCaches()
	local bfS, ifS, lcS, fxS, tcS = caches.bulletFrame, caches.itemFrame,
		caches.laserDrawCache, caches.fxSnap, caches.tileCache
	H.check(bfS ~= nil and bfS.frame.valid == true, "stage " .. sid .. " bullet snapshot valid")
	H.check(ifS ~= nil and ifS.frame.valid == true, "stage " .. sid .. " item snapshot valid")
	H.check(lcS ~= nil and lcS.valid == true, "stage " .. sid .. " laser snapshot valid")
	H.check(fxS ~= nil and fxS.valid == true, "stage " .. sid .. " effect snapshot valid")
	H.check(tcS ~= nil and tcS.pid ~= nil, "stage " .. sid .. " tile cache active")
	local stA = Play._GetRenderStats()
	local hitsS = bfS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hitsS, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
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
end
Play.Close()
H.eq(Play._GetRenderCaches().fxSnap, nil, "close releases effect snapshot")
H.eq(Play._GetRenderCaches().tileCache, nil, "close releases tile cache")

H.finish("render_slice15")
