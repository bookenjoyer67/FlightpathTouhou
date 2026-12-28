-- 0.63.0 render performance slice 13: drawVM default-opts lean cache
-- (vm._defCache hit path skipping file/sheet lookup + scale math and sharing
-- the exact pooled-state token), bullet snapshot category lists (plain /
-- rotating / sprite-7 age validation), direct snapshot refs (no pool/list
-- lookup) and item snapshot direct refs, with unchanged visuals/counters.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
if jit then jit.off() end

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm = T.Play, T.Anm
H.eq(T.VERSION, "0.100.0", "addon version")

if not hasPack then
	H.finish("render_slice12")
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
	return Play._GetSim(), Play._GetCombat()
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

-- ------------------------------------------------ bullet snapshot categories
local sim, combat = startStage(1)
local visual, pool = Play._GetVisual(), combat.enemyBullets
local denseSim, denseCombat, denseVisual, densePool = buildDenseScene()
pool, combat = densePool, denseCombat
for _ = 1, 8 do Play.Render() end
local caches = Play._GetRenderCaches()
local bf = caches.bulletFrame
H.check(bf ~= nil and bf.frame.valid == true, "bullet snapshot valid after warm-up")
H.eq(bf.frame.snapN, 400, "bullet snapshot holds 400 active bullets")
-- Templates 0,1,3,6,9 are non-rotating (5*40 = 200); 2,4,5,7,8 rotating
-- (4 templates non-age = 160, plus 40 sprite-7 age bullets).
H.eq(bf.frame.n1, 200, "non-rotating list count")
H.eq(bf.frame.n2, 160, "rotating list count")
H.eq(bf.frame.n3, 40, "sprite-7 age list count")
H.check(bf.frame.n1 + bf.frame.n2 + bf.frame.n3 == bf.frame.snapN, "category lists cover snapshot")

local hits0 = bf.hits or 0
local st0 = Play._GetRenderStats()
local draws0, bullets0, items0 = st0.drawCalls, st0.enemyBullets, st0.items
Play.Render()
H.check((bf.hits or 0) > hits0, "steady frame hits bullet snapshot")
local stSteady = Play._GetRenderStats()
H.eq(stSteady.drawCalls, draws0, "steady drawCalls unchanged")
H.eq(stSteady.enemyBullets, bullets0, "steady enemyBullets restored")
H.eq(stSteady.items, items0, "steady items restored")
local okS, keyS, valS = allZero(stSteady, CHURN)
H.check(okS, "steady cached frame zero non-point churn" .. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
H.eq(stSteady.apiPoint or 0, 0, "steady cached frame zero point churn")

-- Non-rotating bullet angle changes do not affect the draw (autoRotate off),
-- so the snapshot list ignores it and stays flat with zero churn.
local bNonRot = densePool[1] -- sprite 0, non-rotating template
local angleKeep = bNonRot.angle
local hitsNR = bf.hits or 0
bNonRot.angle = angleKeep + 0.77
Play.Render()
H.check((bf.hits or 0) == hitsNR + 1, "non-rotating angle change still hits snapshot")
H.eq(Play._GetRenderStats().apiRotate or 0, 0, "non-rotating angle change keeps zero rotation churn")
bNonRot.angle = angleKeep
Play.Render()

-- Rotating bullet angle change invalidates the snapshot and updates rotation.
local bRot = densePool[3] -- sprite 2, auto-rotate template
local rotKeep = bRot.angle
local hitsR = bf.hits or 0
bRot.angle = rotKeep + 0.5
Play.Render()
H.check((bf.hits or 0) == hitsR, "rotating angle change invalidates snapshot")
H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "rotating angle change updates rotation")
bRot.angle = rotKeep
for _ = 1, 4 do Play.Render() end

-- Sprite-7 age list invalidates on age change (animated sprite cell).
local bAge
for i = 1, 400 do
	if densePool[i].sprite == 7 then bAge = densePool[i]; break end
end
H.check(bAge ~= nil, "sprite-7 bullet present")
bAge.age = 4
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "sprite-7 age change refreshes cell")
bAge.age = 10
for _ = 1, 6 do Play.Render() end

-- Moving fast path: all 400 moved bullets update position through the
-- category lists with exact pooled parity against a forced full redraw.
local mainPool = Play._GetTexturePools()["bullet:bullets"]
local fxPool = Play._GetTexturePools()["bullet:bullet_fx"]
H.check(mainPool ~= nil and fxPool ~= nil, "bullet pools present")
local moveHits0 = bf.moveHits or 0
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + ((i % 3) - 1) * 0.3
	b.y = b.y + 0.17
end
Play.Render()
local stMove = Play._GetRenderStats()
H.check((bf.moveHits or 0) > moveHits0, "moving frame uses position fast path")
H.eq(stMove.apiPoint or 0, 400, "moving frame updates every moved bullet position")
local okM, keyM, valM = allZero(stMove, CHURN)
H.check(okM, "moving fast path zero non-point churn" .. (okM and "" or (" " .. tostring(keyM) .. "=" .. tostring(valM))))
local fastMain, fastFx = snapshotPool(mainPool), snapshotPool(fxPool)
local fastDraws, fastBullets, fastItems = stMove.drawCalls, stMove.enemyBullets, stMove.items
bf.frame.valid = false
Play.Render()
local stFull = Play._GetRenderStats()
H.eq(stFull.enemyBullets, fastBullets, "full redraw bullet count matches")
H.eq(stFull.items, fastItems, "full redraw item count matches")
H.eq(stFull.drawCalls, fastDraws, "full redraw drawCalls match")
H.eq(stFull.apiPoint or 0, 0, "full redraw of moved scene needs no extra point changes")
samePoolSnapshot(fastMain, snapshotPool(mainPool), "moving fast path main pool parity")
samePoolSnapshot(fastFx, snapshotPool(fxPool), "moving fast path fx pool parity")
for _ = 1, 4 do Play.Render() end

-- Inactive slot activation still invalidates (inactive list check).
local extraSlot = #densePool + 1
local extraBullet = {
	active = true, state = 1, sprite = 0, spriteOffset = 0, color = 0,
	x = 100, y = 100, angle = 0, age = 0,
}
densePool[extraSlot] = extraBullet
for _ = 1, 4 do Play.Render() end
H.eq(Play._GetRenderStats().enemyBullets, 401, "added pool slot bullet count")
extraBullet.active = false
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 400, "deactivated added slot count")
densePool[extraSlot] = nil
for _ = 1, 4 do Play.Render() end

-- spriteOffset=nil falls back to b.color; snapshot misses and refreshes.
local bNil = densePool[2]
local oldSO, oldC = bNil.spriteOffset, bNil.color
bNil.spriteOffset = nil
bNil.color = 1
Play.Render(); Play.Render()
bNil.color = 2
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "nil spriteOffset color fallback refreshes")
bNil.spriteOffset, bNil.color = oldSO, oldC
for _ = 1, 6 do Play.Render() end

-- ------------------------------------------- item snapshot direct refs
local ifr = caches.itemFrame
H.check(ifr ~= nil and ifr.frame.valid == true, "item snapshot valid")
Play.Render()
local itemHits0 = ifr.hits or 0
Play.Render()
H.check((ifr.hits or 0) > itemHits0, "steady item snapshot hit")
local item1 = combat.items[1]
local itemHitsX = ifr.hits or 0
item1.x = item1.x + 9
Play.Render()
H.check((ifr.hits or 0) == itemHitsX, "item x change misses snapshot")
H.eq(Play._GetRenderStats().items, 80, "item count after move")
for _ = 1, 3 do Play.Render() end
local itemFastMain = snapshotPool(mainPool)
ifr.frame.valid = false
bf.frame.valid = false
Play.Render()
samePoolSnapshot(itemFastMain, snapshotPool(mainPool), "item snapshot redraw parity")
for _ = 1, 3 do Play.Render() end

-- ------------------------------------------- drawVM default-opts fast cache
local evm = denseVisual.fx[1].vm
local defCache = evm._defCache
H.check(defCache ~= nil, "default drawVM cache populated")
H.check(evm._drawCache == nil, "default draw does not populate generic cache")
local stVM = Play._GetRenderStats()
H.eq(stVM.effects, 40, "all 40 effects drawn")
local function assertVMMiss(label, mutate, restore, statKey)
	mutate()
	Play.Render()
	H.check((Play._GetRenderStats()[statKey] or 0) >= 1, label .. " updates " .. statKey)
	restore()
	for _ = 1, 3 do Play.Render() end
end
local ex = denseVisual.fx[1].pos1x
assertVMMiss("effect position", function() denseVisual.fx[1].pos1x = ex + 7 end,
	function() denseVisual.fx[1].pos1x = ex end, "apiPoint")
local evmA = evm.a
assertVMMiss("effect alpha", function() evm.a = math.max(1, evmA - 60) end,
	function() evm.a = evmA end, "apiColor")
local evmSX = evm.scaleX
assertVMMiss("effect scale", function() evm.scaleX = evmSX * 1.4 end,
	function() evm.scaleX = evmSX end, "apiSize")
local evmRot = evm.rotationZ
assertVMMiss("effect rotation", function() evm.rotationZ = evmRot + 0.35 end,
	function() evm.rotationZ = evmRot end, "apiRotate")

-- Visibility toggle hides the draw (slot hidden by poolFinish) and restores.
local evmVis = evm.visible
evm.visible = false
Play.Render()
H.check(Play._GetRenderStats().effects >= 40, "effect entry still counted when invisible")
evm.visible = evmVis
Play.Render()

-- Non-default opts (player invulnerability flash) use the separate generic
-- cache without disturbing the default-opts cache on the next default frame.
local pl = sim.player
local oldState, oldTimer = pl.state, pl.stateTimer
local defBefore = visual.playerVM._defCache
pl.state = T.Combat.PLAYER_STATE_INVULNERABLE
pl.stateTimer = 1
Play.Render()
local stFlash = Play._GetRenderStats()
H.check((stFlash.apiBlend or 0) + (stFlash.apiColor or 0) >= 1, "player flash opts update")
H.check(visual.playerVM._drawCache ~= nil, "non-default drawVM uses generic cache")
pl.state = oldState
pl.stateTimer = oldTimer
Play.Render()
local stUnflash = Play._GetRenderStats()
H.check((stUnflash.apiBlend or 0) + (stUnflash.apiColor or 0) >= 1, "player unflash restores")
H.eq(visual.playerVM._defCache, defBefore, "default player cache preserved across non-default opts")

-- Default-opts cached frame matches a forced full redraw descriptor pool.
for _ = 1, 3 do Play.Render() end
local vmFastMain, vmFastFx = snapshotPool(mainPool), snapshotPool(fxPool)
local vmFastStats = Play._GetRenderStats()
local vmFastDraws = vmFastStats.drawCalls
for i = 1, 40 do denseVisual.fx[i].vm._defCache = nil end
Play.Render()
local vmFullStats = Play._GetRenderStats()
H.eq(vmFullStats.drawCalls, vmFastDraws, "drawVM cache miss drawCalls match")
samePoolSnapshot(vmFastMain, snapshotPool(mainPool), "drawVM cache main pool parity")
samePoolSnapshot(vmFastFx, snapshotPool(fxPool), "drawVM cache fx pool parity")
H.eq(Play._GetRenderStats().apiPoint or 0, 0, "forced drawVM redraw needs no point changes")
for _ = 1, 3 do Play.Render() end

-- ------------------------------------------- all stages dense steady/moving
Play.Close()
caches = Play._GetRenderCaches()
H.eq(caches.bulletFrame, nil, "close releases bullet snapshot")
H.eq(caches.itemFrame, nil, "close releases item snapshot")
for sid = 1, 7 do
	startStage(sid)
	buildDenseScene()
	for _ = 1, 6 do Play.Render() end
	caches = Play._GetRenderCaches()
	local bfS, ifS = caches.bulletFrame, caches.itemFrame
	H.check(bfS ~= nil and bfS.frame.valid == true, "stage " .. sid .. " bullet snapshot valid")
	H.eq(bfS.frame.n1 + bfS.frame.n2 + bfS.frame.n3, bfS.frame.snapN, "stage " .. sid .. " category totals")
	H.check(ifS ~= nil and ifS.frame.valid == true, "stage " .. sid .. " item snapshot valid")
	local stA = Play._GetRenderStats()
	local hitsS, movesS, itemHitsS = bfS.hits or 0, bfS.moveHits or 0, ifS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hitsS, "stage " .. sid .. " steady bullet hit")
	H.check((ifS.hits or 0) > itemHitsS, "stage " .. sid .. " steady item hit")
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
	Play.Render()
	local stM = Play._GetRenderStats()
	H.check((bfS.moveHits or 0) > movesS, "stage " .. sid .. " moving fast path hit")
	H.eq(stM.apiPoint or 0, 400, "stage " .. sid .. " moving point updates")
	H.eq(stM.drawCalls, stA.drawCalls, "stage " .. sid .. " moving drawCalls stable")
	local okMv, keyMv, valMv = allZero(stM, CHURN)
	H.check(okMv, "stage " .. sid .. " moving zero non-point churn"
		.. (okMv and "" or (" " .. tostring(keyMv) .. "=" .. tostring(valMv))))
	Play.Close()
end

H.finish("render_slice12")
