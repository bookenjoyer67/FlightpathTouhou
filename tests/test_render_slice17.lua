-- 0.84.0 render performance slice 18: effect-VM render-property watcher
-- (alpha/rotationZ/scaleX/scaleY behind a revision-bump proxy) and item
-- metadata watcher (active/type behind a revision-bump proxy) remove those
-- per-object validation reads from the steady/moving snapshots while
-- preserving direct-mutation invalidation, same-value hit semantics and
-- checkpoint capture.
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
	H.finish("render_slice17")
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

-- ------------------------------------------------ effects VM watcher
local caches = Play._GetRenderCaches()
local snap = caches.fxSnap
H.check(snap ~= nil and snap.valid == true, "fx snapshot valid after warmup")
H.check(type(snap.fxRev) == "number", "fx snapshot stores the shared VM revision")
H.eq(snap.n, 40, "fx snapshot holds 40 effects")
local fx1 = visual.fx[1]
local vm1 = fx1.vm
local mtFx = getmetatable(vm1)
H.check(mtFx ~= nil and mtFx.__index ~= nil and mtFx.__newindex ~= nil,
	"effect VM has render-property proxy metatable")
H.eq(rawget(vm1, "a"), nil, "effect alpha stored behind proxy")
H.eq(rawget(vm1, "rotationZ"), nil, "effect rotationZ stored behind proxy")
H.eq(rawget(vm1, "scaleX"), nil, "effect scaleX stored behind proxy")
H.eq(rawget(vm1, "scaleY"), nil, "effect scaleY stored behind proxy")
H.check(type(vm1.a) == "number" and vm1.a > 0, "proxied alpha reads through")
H.check(type(vm1.scaleX) == "number" and vm1.scaleX ~= 0, "proxied scaleX reads through")
H.check(rawget(vm1, "spriteId") ~= nil, "non-watched VM fields stay raw")
local st0 = Play._GetRenderStats()
Play.Render()
local st1 = Play._GetRenderStats()
H.eq(caches.fxSnap.valid, true, "steady fx snapshot still valid")
H.eq(st1.drawCalls, st0.drawCalls, "steady fx drawCalls stable")
local okFx, keyFx, valFx = allZero(st1, CHURN)
H.check(okFx, "steady fx zero non-point churn" .. (okFx and "" or (" " .. tostring(keyFx) .. "=" .. tostring(valFx))))

-- Same-value writes keep the snapshot hit.
local aKeep, rKeep, sxKeep, syKeep = vm1.a, vm1.rotationZ, vm1.scaleX, vm1.scaleY
vm1.a = aKeep
vm1.rotationZ = rKeep
vm1.scaleX = sxKeep
vm1.scaleY = syKeep
Play.Render()
H.eq(caches.fxSnap.valid, true, "same-value effect property writes keep snapshot hit")
local okSame = allZero(Play._GetRenderStats(), CHURN)
H.check(okSame, "same-value effect property writes cause no churn")
-- Non-watched VM fields do not invalidate the fx snapshot.
vm1.posX = (vm1.posX or 0) + 1
Play.Render()
H.eq(caches.fxSnap.valid, true, "non-watched effect VM field keeps snapshot hit")
vm1.posX = vm1.posX - 1

-- Direct mutations of each watched property invalidate and refresh.
local function fxMutate(label, set, restore, prop, expectKey)
	local fx0 = Play._GetRenderCaches().fxSnap
	H.check(fx0 ~= nil and fx0.valid == true, label .. ": snapshot valid before")
	local keep = vm1[prop]
	set()
	Play.Render()
	fx0 = Play._GetRenderCaches().fxSnap
	H.eq(fx0.valid, false, label .. ": invalidates effect snapshot")
	H.check((Play._GetRenderStats()[expectKey] or 0) >= 1, label .. ": refreshes " .. expectKey)
	vm1[prop] = keep
	restore()
	warm(5)
	fx0 = Play._GetRenderCaches().fxSnap
	H.check(fx0 ~= nil and fx0.valid == true, label .. ": snapshot recaptures")
end
fxMutate("effect alpha", function() vm1.a = math.max(1, aKeep - 60) end,
	function() end, "a", "apiColor")
fxMutate("effect scaleX", function() vm1.scaleX = sxKeep * 1.4 end,
	function() end, "scaleX", "apiSize")
fxMutate("effect rotationZ", function() vm1.rotationZ = rKeep + 0.35 end,
	function() end, "rotationZ", "apiRotate")
fxMutate("effect scaleY", function() vm1.scaleY = syKeep * 1.4 end,
	function() end, "scaleY", "apiSize")

-- Geometry revision changes through Anm.SetStaticSprite still invalidate.
local origFileKey, origSpriteId = vm1.fileKey, vm1.spriteId
local otherId = (origSpriteId % 5) + 1
if otherId == origSpriteId then otherId = origSpriteId + 1 end
if Anm.SetStaticSprite(vm1, origFileKey, otherId) then
	Play.Render()
	H.eq(Play._GetRenderCaches().fxSnap.valid, false, "effect sprite change invalidates snapshot")
	H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "effect sprite change refreshes texture")
	Anm.SetStaticSprite(vm1, origFileKey, origSpriteId)
	warm(5)
	H.check(Play._GetRenderCaches().fxSnap.valid == true, "effect snapshot recaptures after sprite restore")
end

-- ------------------------------------------------ item metadata watcher
local ifr = Play._GetRenderCaches().itemFrame
H.check(ifr ~= nil and ifr.frame ~= nil and ifr.frame.valid == true, "item snapshot valid after warmup")
H.eq(ifr.frame.snapN, 80, "item snapshot holds 80 active items")
local it1 = combat.items[1]
local mtIt = getmetatable(it1)
H.check(mtIt ~= nil and mtIt.__index ~= nil and mtIt.__newindex ~= nil,
	"visible item has metadata proxy metatable")
H.eq(rawget(it1, "active"), nil, "item active stored behind metadata proxy")
H.eq(rawget(it1, "type"), nil, "item type stored behind metadata proxy")
H.eq(it1.active, true, "proxied item active reads through")
H.eq(type(it1.type), "number", "proxied item type reads through")
H.check(rawget(it1, "x") ~= nil, "item position stays raw")
H.check(type(ifr.frame.itemRev) == "number", "item snapshot stores shared item revision")
local itemHits0 = ifr.hits or 0
Play.Render()
H.check((ifr.hits or 0) > itemHits0, "steady frame hits item snapshot")
local okIt = allZero(Play._GetRenderStats(), CHURN)
H.check(okIt, "steady item frame zero non-point churn")

-- Same-value writes keep the item snapshot hit.
local itemHits1 = ifr.hits or 0
it1.active = it1.active
it1.type = it1.type
Play.Render()
H.check((ifr.hits or 0) > itemHits1, "same-value item metadata write keeps snapshot hit")
local okItSame = allZero(Play._GetRenderStats(), CHURN)
H.check(okItSame, "same-value item metadata writes cause no churn")

-- Position mutation invalidates.
local ixKeep, iyKeep = it1.x, it1.y
it1.x = ixKeep + 5
Play.Render()
H.check((Play._GetRenderStats().apiPoint or 0) >= 1, "item x change refreshes point")
it1.x = ixKeep
warm(5)
H.check(Play._GetRenderCaches().itemFrame.frame.valid == true, "item snapshot recaptures after x restore")
it1.y = iyKeep + 5
Play.Render()
H.check((Play._GetRenderStats().apiPoint or 0) >= 1, "item y change refreshes point")
it1.y = iyKeep
warm(5)
H.check(Play._GetRenderCaches().itemFrame.frame.valid == true, "item snapshot recaptures after y restore")

-- Type mutation invalidates and refreshes the item cell.
local typeKeep = it1.type
it1.type = (typeKeep + 1) % 7
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "item type change refreshes texture cell")
it1.type = typeKeep
warm(5)
H.check(Play._GetRenderCaches().itemFrame.frame.valid == true, "item snapshot recaptures after type restore")

-- Active mutation invalidates (despawn/collect path) and excludes the item.
it1.active = false
Play.Render()
H.eq(Play._GetRenderStats().items, 79, "deactivated item excluded from draw")
it1.active = true
warm(6)
H.eq(Play._GetRenderStats().items, 80, "reactivated item drawn again")
H.check(Play._GetRenderCaches().itemFrame.frame.valid == true, "item snapshot recaptures after active restore")
local itemHits2 = Play._GetRenderCaches().itemFrame.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().itemFrame.hits or 0) > itemHits2, "item snapshot hits after active restore")

-- Checkpoint capture copies proxied item fields into plain data.
local cp = T.Checkpoint.Capture(sim)
H.check(cp ~= nil and cp.itemSlots ~= nil, "checkpoint captures dense items")
local cpItem
for i = 1, #cp.itemSlots do
	local e = cp.itemSlots[i]
	if e and e.active then cpItem = e; break end
end
H.check(cpItem ~= nil, "checkpoint captured an active item")
H.check(getmetatable(cpItem) == nil, "checkpoint item is plain data")
H.eq(cpItem.active, true, "checkpoint copies proxied item active")
H.eq(cpItem.type, it1.type, "checkpoint copies proxied item type")

-- ------------------------------------------------ all-stage dense counters
for sid = 1, 7 do
	Play.Close()
	local s, c = startStage(sid)
	buildDenseScene()
	warm(6)
	local cs = Play._GetRenderCaches()
	local fxS, ifS, bfS = cs.fxSnap, cs.itemFrame, cs.bulletFrame
	H.check(fxS ~= nil and fxS.valid == true, "stage " .. sid .. " fx snapshot valid")
	H.check(ifS ~= nil and ifS.frame ~= nil and ifS.frame.valid == true,
		"stage " .. sid .. " item snapshot valid")
	H.check(bfS ~= nil and bfS.frame ~= nil and bfS.frame.valid == true,
		"stage " .. sid .. " bullet snapshot valid")
	local stA = Play._GetRenderStats()
	local hA, ihA = ifS.hits or 0, bfS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((ifS.hits or 0) > hA, "stage " .. sid .. " steady item hit")
	H.check((bfS.hits or 0) > ihA, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " steady bullet count")
	H.eq(stB.items, 80, "stage " .. sid .. " steady item count")
	H.eq(stB.effects, 40, "stage " .. sid .. " steady effect count")
	H.eq(stB.lasers, 8, "stage " .. sid .. " steady laser count")
	local okS, keyS, valS = allZero(stB, CHURN)
	H.check(okS, "stage " .. sid .. " steady zero non-point churn"
		.. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
end

-- Close releases the snapshots (existing lifecycle).
Play.Close()
local closedCaches = Play._GetRenderCaches()
H.eq(closedCaches.fxSnap, nil, "close releases fx snapshot")
H.eq(closedCaches.itemFrame, nil, "close releases item snapshot")

H.finish("render_slice17")
