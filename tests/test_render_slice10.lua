-- 0.60.0 render performance slice 11: unchanged-frame bullet snapshot cache
-- (adaptive probe so moving scenes skip capture) and unchanged-laser snapshot
-- cache in module helpers, plus lighter item cell bounds/counters and
-- SetPoint local accumulation; Render's constant table stays under Lua 5.1's
-- 8-bit RK limit so hot rc[2..14] table reads remain direct GETTABLE ops.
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
	H.finish("render_slice10")
	return
end

local function allZero(st, keys)
	for i = 1, #keys do
		if (st[keys[i]] or 0) ~= 0 then return false, keys[i], st[keys[i]] end
	end
	return true
end
local CHURN = {
	"apiPoint", "apiSize", "apiTexCoord", "apiColor", "apiBlend",
	"apiRotate", "apiShow", "apiHide",
}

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
	for _ = 1, n or 5 do Play.Render() end
end

-- ------------------------------------------ dense steady snapshot cache hits
startStage(1)
local sim, combat, visual, pool = buildDenseScene()
warmCaches(6)
local caches = Play._GetRenderCaches()
H.check(caches.bulletFrame ~= nil and caches.bulletFrame.frame ~= nil, "bullet snapshot cache exists")
H.check(caches.bulletFrame.frame.valid == true, "bullet snapshot valid after steady warm-up")
H.check(caches.laserDrawCache ~= nil and caches.laserDrawCache.valid == true, "laser snapshot cache valid after warm-up")
local bf = caches.bulletFrame
local lc = caches.laserDrawCache
local hits0, laserHits0 = bf.hits or 0, lc.hits or 0
local st0 = Play._GetRenderStats()
local draws0, bullets0, lasers0, items0 = st0.drawCalls, st0.enemyBullets, st0.lasers, st0.items
local bulletPool = Play._GetTexturePools()["bullet:bullets"]
H.check(bulletPool ~= nil, "bullet pool present")
local texSample = bulletPool.items[200]
local samplePx, samplePy, sampleInfo = texSample._px, texSample._py, texSample._fastInfo
Play.Render()
local st1 = Play._GetRenderStats()
H.check((bf.hits or 0) > hits0, "steady frame hits bullet snapshot cache")
H.check((lc.hits or 0) > laserHits0, "steady frame hits laser snapshot cache")
H.eq(st1.drawCalls, draws0, "steady cached drawCalls unchanged")
H.eq(st1.enemyBullets, bullets0, "steady cached enemyBullets count restored")
H.eq(st1.lasers, lasers0, "steady cached lasers count restored")
H.eq(st1.items, items0, "steady cached items count")
local ok, key, val = allZero(st1, CHURN)
H.check(ok, "steady cached frame zero API churn" .. (ok and "" or (" (" .. tostring(key) .. "=" .. tostring(val) .. ")")))
H.eq(texSample._px, samplePx, "cached pool texture position unchanged")
H.eq(texSample._fastInfo, sampleInfo, "cached pool texture info unchanged")

-- ------------------------------------------------- bullet field invalidations
local function assertMissAndRestore(label, mutate, restore, expectKey, minUpdates)
	local hitsA = bf.hits or 0
	mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	H.check((bf.hits or 0) == hitsA, label .. ": bullet snapshot miss on change")
	H.eq(st.enemyBullets, 400, label .. ": bullet count kept")
	if expectKey then
		H.check((st[expectKey] or 0) >= (minUpdates or 1), label .. ": " .. expectKey .. " updated")
	end
	restore()
	Play.Render()
	-- Two unchanged renders after a change rebuild + hit the snapshot again.
	Play.Render()
	local hitsB = bf.hits or 0
	Play.Render()
	H.check((bf.hits or 0) > hitsB, label .. ": snapshot hit resumes after restore")
end

local b1 = pool[1]
local bRot = pool[2] -- sprite 1? find an auto-rotating template below
for i = 1, 400 do
	if pool[i].sprite == 2 then bRot = pool[i]; break end
end
local b7 = pool[7] -- sprite 6; find sprite 7 below
for i = 1, 400 do
	if pool[i].sprite == 7 then b7 = pool[i]; break end
end
assertMissAndRestore("bullet x", function() b1.x = b1.x + 11 end,
	function() b1.x = b1.x - 11 end, "apiPoint", 1)
assertMissAndRestore("bullet y", function() b1.y = b1.y + 7 end,
	function() b1.y = b1.y - 7 end, "apiPoint", 1)
assertMissAndRestore("bullet sprite", function() b1.sprite = (b1.sprite + 1) % 10 end,
	function() b1.sprite = (b1.sprite + 9) % 10 end, "apiTexCoord", 1)
assertMissAndRestore("bullet color", function() b1.spriteOffset = 9 end,
	function() b1.spriteOffset = 1 % 4 end, "apiTexCoord", 1)
assertMissAndRestore("bullet angle", function() bRot.angle = bRot.angle + 0.3 end,
	function() bRot.angle = bRot.angle - 0.3 end, "apiRotate", 1)
assertMissAndRestore("bullet age sprite7", function() b7.age = 18 end,
	function() b7.age = 10 end, "apiTexCoord", 1)

-- offscreen move keeps the visible count correct via snapshot miss
local oldX = b1.x
b1.x = -500
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen bullet removed from count")
b1.x = oldX
Play.Render(); Play.Render(); Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 400, "restored bullet count")
local hitsC = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hitsC, "bullet snapshot re-engaged after offscreen restore")

-- active toggle and non-fast state disable snapshot hits while present
local oldActive = b1.active
b1.active = false
Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 399, "inactive bullet count")
b1.active = oldActive
Play.Render(); Play.Render(); Play.Render()
H.eq(Play._GetRenderStats().enemyBullets, 400, "reactivated bullet count")
local mb = pool[3]
local mvm = Anm.NewVM("bullet_fx", 3)
Anm.Step(mvm)
mvm.visible = true
visual.bulletVMs[mb] = { vm = mvm }
local oldState = mb.state
mb.state = 2
Play.Render(); Play.Render()
H.check(bf.frame.valid ~= true, "non-fast bullet VM keeps snapshot disabled")
mb.state = oldState
visual.bulletVMs[mb] = nil
Play.Render(); Play.Render(); Play.Render()
local hitsD = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hitsD, "bullet snapshot resumes after non-fast bullet leaves")

-- --------------------------------------------------- laser field invalidations
local l1 = combat.lasers[1]
local function assertLaserMiss(label, mutate, restore, expectKey, minUpdates)
	local hitsA = lc.hits or 0
	mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	H.check((lc.hits or 0) == hitsA, label .. ": laser snapshot miss on change")
	H.eq(st.lasers, 8, label .. ": laser beam count kept")
	if expectKey then
		H.check((st[expectKey] or 0) >= (minUpdates or 1), label .. ": " .. expectKey .. " updated")
	end
	restore()
	Play.Render()
	Play.Render()
	local hitsB = lc.hits or 0
	Play.Render()
	H.check((lc.hits or 0) > hitsB, label .. ": laser snapshot hit resumes")
end

assertLaserMiss("laser width", function() l1.width = l1.width + 10 end,
	function() l1.width = l1.width - 10 end, "apiSize", 1)
assertLaserMiss("laser color", function() l1.color = 5 end,
	function() l1.color = 0 end, "apiTexCoord", 1)
assertLaserMiss("laser angle", function() l1.angle = l1.angle + 0.2 end,
	function() l1.angle = l1.angle - 0.2 end, "apiPoint", 1)
assertLaserMiss("laser pos", function() l1.pos.x = l1.pos.x + 9 end,
	function() l1.pos.x = l1.pos.x - 9 end, "apiPoint", 1)
assertLaserMiss("laser timer fade", function() l1.timer = l1.timer + 5 end,
	function() l1.timer = l1.timer - 5 end, "apiSize", 1)
assertLaserMiss("laser state", function() l1.state = 0 end,
	function() l1.state = 2 end, "apiSize", 1)
assertLaserMiss("laser flags", function() l1.flags = 1 end,
	function() l1.flags = 0 end, "apiColor", 1)
assertLaserMiss("laser startOffset", function() l1.startOffset = 30 end,
	function() l1.startOffset = 12 end, "apiSize", 1)

-- Turning a laser off reduces the beam count and invalidates both snapshots.
local hitsL = lc.hits or 0
local inUse0 = l1.inUse
l1.inUse = false
Play.Render()
H.eq(Play._GetRenderStats().lasers, 7, "disabled laser beam count")
H.check((lc.hits or 0) == hitsL, "disabled laser misses cache")
l1.inUse = inUse0
Play.Render(); Play.Render(); Play.Render()
H.eq(Play._GetRenderStats().lasers, 8, "re-enabled laser beam count")

-- Item count changes shift the shared bullet-pool start counts, so both
-- bullet and laser snapshots must redraw against the shifted slots.
local itemsBefore = #combat.items
local extraItem = combat.items[1]
extraItem.active = true
combat.items[itemsBefore + 1] = extraItem
warmCaches(4)
H.eq(Play._GetRenderStats().items, 81, "extra item drawn")
local hitsE, lhitsE = bf.hits or 0, lc.hits or 0
Play.Render()
H.eq(Play._GetRenderStats().drawCalls, draws0 + 1, "extra item adds one draw call")
H.check((bf.hits or 0) > hitsE, "bullet snapshot hits with shifted start count once stable")
H.check((lc.hits or 0) > lhitsE, "laser snapshot hits with shifted start count once stable")
combat.items[itemsBefore + 1] = nil
warmCaches(4)
H.eq(Play._GetRenderStats().items, itemsBefore, "item count restored")

-- ---------------------------------------------------- close/reopen and stages
Play.Close()
caches = Play._GetRenderCaches()
H.eq(caches.bulletFrame, nil, "close releases bullet snapshot cache")
H.eq(caches.laserDrawCache, nil, "close releases laser snapshot cache")
H.check(Play.Open(), "reopen after cached close")
H.check(Play.SetStage(7), "select stage 7 after reopen")
Play._GetButtons().resume:Click()
env.step(1 / 60)
warmCaches(6)
caches = Play._GetRenderCaches()
H.check(caches.bulletFrame ~= nil and caches.laserDrawCache ~= nil, "fresh caches created after reopen")
for sid = 1, 7 do
	startStage(sid)
	buildDenseScene()
	warmCaches(6)
	local stA = Play._GetRenderStats()
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.drawCalls, stA.drawCalls, "stage " .. sid .. " cached drawCalls stable")
	H.eq(st.enemyBullets, 400, "stage " .. sid .. " cached bullet count")
	H.eq(st.lasers, 8, "stage " .. sid .. " cached laser count")
	local okS, keyS, valS = allZero(st, CHURN)
	H.check(okS, "stage " .. sid .. " cached steady zero API churn"
		.. (okS and "" or (" (" .. tostring(keyS) .. "=" .. tostring(valS) .. ")")))
	Play.Close()
end

H.finish("render_slice10")
