-- 0.62.0 render performance slice 12: bullet snapshot position-only fast path
-- (moving scenes engage the snapshot and update only moved pooled textures)
-- plus unchanged-frame item snapshot (restores stats.items and bullet-pool
-- draw count when item type/x/y/active/order inputs are unchanged).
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
	H.finish("render_slice11")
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

local function warmCaches(n)
	for _ = 1, n or 6 do Play.Render() end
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

-- ---------------------------------------- moving position-only fast path
local sim, combat = startStage(1)
local visual, pool = Play._GetVisual(), combat.enemyBullets
local denseSim, denseCombat, denseVisual, densePool = buildDenseScene()
pool, combat = densePool, denseCombat
warmCaches(6)
local caches = Play._GetRenderCaches()
H.check(caches.bulletFrame ~= nil and caches.bulletFrame.frame ~= nil, "bullet frame cache exists")
H.check(caches.bulletFrame.frame.valid == true, "bullet snapshot valid after warm-up")
H.check(caches.itemFrame ~= nil and caches.itemFrame.frame ~= nil, "item frame cache exists")
H.check(caches.itemFrame.frame.valid == true, "item snapshot valid after warm-up")
local bf, ifr = caches.bulletFrame, caches.itemFrame
H.eq(bf.frame.snapN, 400, "bullet snapshot holds all active bullets")
H.eq(ifr.frame.snapN, 80, "item snapshot holds all active items")

local pools = Play._GetTexturePools()
local mainPool = pools["bullet:bullets"]
local fxPool = pools["bullet:bullet_fx"]
H.check(mainPool ~= nil and fxPool ~= nil, "bullet pools present")

local hits0, moveHits0, itemHits0 = bf.hits or 0, bf.moveHits or 0, ifr.hits or 0
local st0 = Play._GetRenderStats()
local draws0, bullets0, items0, lasers0 = st0.drawCalls, st0.enemyBullets, st0.items, st0.lasers
Play.Render()
H.check((bf.hits or 0) > hits0, "steady frame hits bullet snapshot")
H.check((ifr.hits or 0) > itemHits0, "steady frame hits item snapshot")
local stSteady = Play._GetRenderStats()
H.eq(stSteady.drawCalls, draws0, "steady drawCalls unchanged")
H.eq(stSteady.enemyBullets, bullets0, "steady enemyBullets restored")
H.eq(stSteady.items, items0, "steady items restored")
H.eq(stSteady.lasers, lasers0, "steady lasers preserved")
local okS, keyS, valS = allZero(stSteady, CHURN)
H.check(okS, "steady cached frame zero non-point churn" .. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
H.eq(stSteady.apiPoint or 0, 0, "steady cached frame zero point churn")

local oldPx = mainPool.items[200]._px
local beforeMove = snapshotPool(mainPool)
local hits1, moveHits1 = bf.hits or 0, bf.moveHits or 0
for i = 1, 400 do
	local b = densePool[i]
	b.x = b.x + ((i % 3) - 1) * 0.3
	b.y = b.y + 0.17
end
Play.Render()
local stMove = Play._GetRenderStats()
H.check((bf.moveHits or 0) > moveHits1, "moving frame uses bullet position fast path")
H.eq(bf.hits or 0, hits1, "moving frame is not counted as a steady hit")
H.eq(stMove.enemyBullets, 400, "moving frame bullet count kept")
H.eq(stMove.drawCalls, draws0, "moving frame drawCalls unchanged")
H.eq(stMove.items, items0, "moving frame items restored")
H.eq(stMove.lasers, lasers0, "moving frame lasers preserved")
H.eq(stMove.apiPoint or 0, 400, "moving frame updates every moved bullet position")
local okM, keyM, valM = allZero(stMove, CHURN)
H.check(okM, "moving fast path zero non-point churn" .. (okM and "" or (" " .. tostring(keyM) .. "=" .. tostring(valM))))
H.check(mainPool.items[200]._px ~= oldPx or mainPool.items[200]._py ~= oldPx, "pooled texture position moved")

-- Compare fast-path pooled state with a forced full redraw of the same frame.
local fastMain, fastFx = snapshotPool(mainPool), snapshotPool(fxPool)
local fastItemsN, fastDraws = stMove.items, stMove.drawCalls
caches.bulletFrame.frame.valid = false
Play.Render()
local stFull = Play._GetRenderStats()
H.eq(stFull.enemyBullets, 400, "full redraw bullet count")
H.eq(stFull.apiPoint or 0, 0, "full redraw of moved scene needs no extra point changes")
H.eq(stFull.items, fastItemsN, "full redraw item count matches")
H.eq(stFull.drawCalls, fastDraws, "full redraw drawCalls match")
samePoolSnapshot(fastMain, snapshotPool(mainPool), "moving fast path main pool parity")
samePoolSnapshot(fastFx, snapshotPool(fxPool), "moving fast path fx pool parity")

-- Continuous motion engages the snapshot and stays on the position fast path.
warmCaches(4)
local mv0 = bf.moveHits or 0
local h0 = bf.hits or 0
for f = 1, 12 do
	for i = 1, 400 do
		local b = densePool[i]
		b.x = b.x + ((i % 3) - 1) * 0.2
		b.y = b.y + 0.11
	end
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.enemyBullets, 400, "continuous motion bullet count " .. f)
	H.eq(st.apiPoint or 0, 400, "continuous motion point updates " .. f)
	local okC, keyC, valC = allZero(st, CHURN)
	H.check(okC, "continuous motion zero non-point churn " .. f
		.. (okC and "" or (" " .. tostring(keyC) .. "=" .. tostring(valC))))
end
H.check((bf.moveHits or 0) >= mv0 + 12, "continuous motion uses position fast path every frame")
H.eq(bf.hits or 0, h0, "continuous motion does not count steady hits")

-- Moving a bullet offscreen misses the fast path and updates the visible count.
local bOff = densePool[1]
local xKeep, yKeep = bOff.x, bOff.y
local visHit0 = bf.hits or 0
bOff.x = -500
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen move drops visible bullet count")
H.check((bf.hits or 0) == visHit0, "offscreen move misses steady cache")
bOff.x, bOff.y = xKeep, yKeep
warmCaches(4)
H.eq(Play._GetRenderStats().enemyBullets, 400, "restored bullet count after offscreen")
local visHit1 = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > visHit1, "bullet snapshot re-engages after offscreen restore")

-- Inactive/active and non-position changes still invalidate the snapshot.
local bIn = densePool[2]
local actKeep = bIn.active
bIn.active = false
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 399, "inactive moving bullet count")
bIn.active = actKeep
warmCaches(4)
H.eq(Play._GetRenderStats().enemyBullets, 400, "reactivated moving bullet count")

local bSpr = densePool[3]
local sprKeep = bSpr.sprite
local hitsSpr = bf.hits or 0
bSpr.sprite = (sprKeep + 1) % 10
Play.Render()
H.check((bf.hits or 0) == hitsSpr, "sprite change invalidates bullet snapshot")
local stSpr = Play._GetRenderStats()
H.check((stSpr.apiTexCoord or 0) >= 1, "sprite change updates texcoord")
bSpr.sprite = sprKeep
warmCaches(4)

-- Replacing a previously inactive pool slot invalidates via the inactive list.
local extraSlot = #densePool + 1
local extraBullet = {
	active = true, state = 1, sprite = 0, spriteOffset = 0, color = 0,
	x = 100, y = 100, angle = 0, age = 0,
}
densePool[extraSlot] = extraBullet
warmCaches(4)
H.eq(Play._GetRenderStats().enemyBullets, 401, "added pool slot bullet count")
local addHit0 = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > addHit0, "added pool slot snapshot hit")
extraBullet.active = false
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 400, "deactivated added slot count")
densePool[extraSlot] = nil
warmCaches(4)

-- ------------------------------------------------ item snapshot invalidation
H.eq(ifr.frame.valid, true, "item snapshot valid before invalidation")
local itemHitsA = ifr.hits or 0
local item1 = combat.items[1]
item1.x = item1.x + 13
Play.Render()
H.check((ifr.hits or 0) == itemHitsA, "item x change misses snapshot")
H.eq(Play._GetRenderStats().items, 80, "item count kept after move")
warmCaches(3)
local itemHitsB = ifr.hits or 0
Play.Render()
H.check((ifr.hits or 0) > itemHitsB, "item snapshot hit resumes after move")

-- Item snapshot hit state matches a forced full redraw of the same frame.
local itemFastMain, itemFastFx = snapshotPool(mainPool), snapshotPool(fxPool)
local itemFastStats = Play._GetRenderStats()
local itemFastDraws, itemFastItems = itemFastStats.drawCalls, itemFastStats.items
ifr.frame.valid = false
bf.frame.valid = false
Play.Render()
local itemFullStats = Play._GetRenderStats()
H.eq(itemFullStats.items, itemFastItems, "item full redraw item count matches")
H.eq(itemFullStats.drawCalls, itemFastDraws, "item full redraw drawCalls match")
samePoolSnapshot(itemFastMain, snapshotPool(mainPool), "item snapshot main pool parity")
samePoolSnapshot(itemFastFx, snapshotPool(fxPool), "item snapshot fx pool parity")
warmCaches(3)

local item2 = combat.items[2]
local tKeep = item2.type
local itemHitsC = ifr.hits or 0
item2.type = (tKeep + 1) % 7
Play.Render()
H.check((ifr.hits or 0) == itemHitsC, "item type change misses snapshot")
H.check((Play._GetRenderStats().items or 0) == 80, "item count kept after type change")
item2.type = tKeep
warmCaches(3)

-- Off-screen indicator y (< -8) changes alpha/sprite; snapshot must miss.
local item3 = combat.items[3]
local yKeepItem = item3.y
itemHitsC = ifr.hits or 0
item3.y = -60
Play.Render()
H.check((ifr.hits or 0) == itemHitsC, "item indicator y change misses snapshot")
H.eq(Play._GetRenderStats().items, 80, "indicator item still counted")
local foundAlpha = false
for i = 1, #mainPool.items do
	local t = mainPool.items[i]
	if t and t._ca and t._ca < 0.999 and t._ca > 0.2 then foundAlpha = true; break end
end
H.check(foundAlpha, "off-screen indicator alpha applied")
item3.y = yKeepItem
warmCaches(3)

-- Active toggle changes item count.
local itemHitsD = ifr.hits or 0
item1.active = false
Play.Render()
H.check((ifr.hits or 0) == itemHitsD, "inactive item misses snapshot")
H.eq(Play._GetRenderStats().items, 79, "inactive item count")
item1.active = true
warmCaches(3)
H.eq(Play._GetRenderStats().items, 80, "reactivated item count")

-- List length and previously inactive slot activation invalidate.
local lenKeep = #combat.items
local ghost = { active = false, type = 0, x = 100, y = 100 }
combat.items[lenKeep + 1] = ghost
warmCaches(4)
H.eq(Play._GetRenderStats().items, 80, "inactive appended item not drawn")
local ghostHits = ifr.hits or 0
Play.Render()
H.check((ifr.hits or 0) > ghostHits, "appended inactive item snapshot hit")
ghost.active = true
Play.Render()
H.eq(Play._GetRenderStats().items, 81, "activated appended item drawn")
warmCaches(3)
H.check((Play._GetRenderStats().items or 0) == 81, "appended active item count stable")
combat.items[lenKeep + 1] = nil
warmCaches(4)
H.eq(Play._GetRenderStats().items, 80, "removed appended item count")

-- Moving items miss the exact item snapshot while staying visually correct.
local itemHitsM = ifr.hits or 0
for i = 1, #combat.items do
	local it = combat.items[i]
	if it and it.active and it.type and it.type >= 0 then
		it.x = it.x + 0.5
	end
end
Play.Render()
H.check((ifr.hits or 0) == itemHitsM, "moving items miss exact item snapshot")
local stItems = Play._GetRenderStats()
H.eq(stItems.items, 80, "moving items count")
H.eq(stItems.enemyBullets, 400, "moving items leave bullet count")
warmCaches(4)

-- ------------------------------------------------- close/reopen and stages
Play.Close()
caches = Play._GetRenderCaches()
H.eq(caches.bulletFrame, nil, "close releases bullet snapshot cache")
H.eq(caches.itemFrame, nil, "close releases item snapshot cache")
H.check(Play.Open(), "reopen after close")
for sid = 1, 7 do
	startStage(sid)
	buildDenseScene()
	warmCaches(6)
	caches = Play._GetRenderCaches()
	local bfS, ifS = caches.bulletFrame, caches.itemFrame
	H.check(bfS ~= nil and bfS.frame.valid == true, "stage " .. sid .. " bullet snapshot valid")
	H.check(ifS ~= nil and ifS.frame.valid == true, "stage " .. sid .. " item snapshot valid")
	local stA = Play._GetRenderStats()
	local hitsS, movesS, itemHitsS = bfS.hits or 0, bfS.moveHits or 0, ifS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > hitsS, "stage " .. sid .. " steady bullet snapshot hit")
	H.check((ifS.hits or 0) > itemHitsS, "stage " .. sid .. " steady item snapshot hit")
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

H.finish("render_slice11")
