-- 0.85.0 render performance slice 19: extended effect-VM/entry watcher
-- (finished/visible/_geoRev/_defCache + entry pos1x/pos1y behind the shared
-- revision proxy), active-laser render-metadata watcher (static draw fields
-- behind a revision proxy with slot identity validation), and leaner fixed
-- render bookkeeping (tile-cache raw UV key, compact-log cursor guard,
-- finishDraws pool loop, background stats/total updates). Verifies exact
-- direct-mutation invalidation, same-value hits, object replacement,
-- checkpoint plain-data capture and all-stage dense counters.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
if jit then jit.off() end

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm = T.Play, T.Anm
H.eq(T.VERSION, "0.85.0", "addon version")

if not hasPack then
	H.finish("render_slice18")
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

-- ------------------------------------------------ extended effect watcher
local caches = Play._GetRenderCaches()
local snap = caches.fxSnap
H.check(snap ~= nil and snap.valid == true, "fx snapshot valid after warmup")
H.eq(snap.n, 40, "fx snapshot holds 40 effects")
H.check(type(snap.fxRev) == "number", "fx snapshot stores shared VM revision")
local fx1 = visual.fx[1]
local vm1 = fx1.vm
local mtFx = getmetatable(vm1)
H.check(mtFx ~= nil and mtFx.__index ~= nil and mtFx.__newindex ~= nil,
	"effect VM has watcher proxy metatable")
for _, field in ipairs({ "a", "rotationZ", "scaleX", "scaleY", "finished", "visible", "_geoRev", "_defCache" }) do
	H.eq(rawget(vm1, field), nil, "effect VM " .. field .. " stored behind proxy")
end
local mtFxEntry = getmetatable(fx1)
H.check(mtFxEntry ~= nil and mtFxEntry.__index ~= nil and mtFxEntry.__newindex ~= nil,
	"effect entry has position watcher metatable")
H.eq(rawget(fx1, "pos1x"), nil, "effect entry pos1x stored behind proxy")
H.eq(rawget(fx1, "pos1y"), nil, "effect entry pos1y stored behind proxy")
H.check(rawget(fx1, "kind") ~= nil and rawget(fx1, "vm") == vm1,
	"non-watched effect entry fields stay raw")
H.check(rawget(vm1, "spriteId") ~= nil, "non-watched VM fields stay raw")
H.eq(type(vm1.visible), "boolean", "proxied visible reads through")
H.eq(vm1.finished, false, "proxied finished reads through")
H.check(type(fx1.pos1x) == "number" and type(fx1.pos1y) == "number",
	"proxied entry position reads through")

-- Same-value writes keep the snapshot hit.
local visKeep, finKeep, revKeep, defKeep = vm1.visible, vm1.finished, vm1._geoRev, vm1._defCache
local pxKeep, pyKeep = fx1.pos1x, fx1.pos1y
vm1.visible = visKeep
vm1.finished = finKeep
vm1._geoRev = revKeep
vm1._defCache = defKeep
fx1.pos1x = pxKeep
fx1.pos1y = pyKeep
Play.Render()
H.eq(caches.fxSnap.valid, true, "same-value extended effect writes keep snapshot hit")
local okSame = allZero(Play._GetRenderStats(), CHURN)
H.check(okSame, "same-value extended effect writes cause no churn")

-- Direct mutations invalidate and refresh.
local function fxMutation(label, mutate, restore, expectKey, expectEffects)
	local fx0 = Play._GetRenderCaches().fxSnap
	H.check(fx0 ~= nil and fx0.valid == true, label .. ": snapshot valid before")
	mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	local fx1s = Play._GetRenderCaches().fxSnap
	H.eq(fx1s.valid, false, label .. ": invalidates effect snapshot")
	if expectEffects then
		H.eq(st.effects, expectEffects, label .. ": effect count")
	end
	if expectKey then
		H.check((st[expectKey] or 0) >= 1, label .. ": refreshes " .. expectKey)
	end
	restore()
	warm(5)
	fx1s = Play._GetRenderCaches().fxSnap
	H.check(fx1s ~= nil and fx1s.valid == true, label .. ": snapshot recaptures")
end
fxMutation("effect entry pos1x", function() fx1.pos1x = pxKeep + 9 end,
	function() fx1.pos1x = pxKeep end, "apiPoint")
fxMutation("effect entry pos1y", function() fx1.pos1y = pyKeep + 7 end,
	function() fx1.pos1y = pyKeep end, "apiPoint")
fxMutation("effect visible", function() vm1.visible = false end,
	function() vm1.visible = visKeep end, nil, 40)
fxMutation("effect finished", function() vm1.finished = true end,
	function() vm1.finished = finKeep end, nil, 39)
fxMutation("effect geoRev", function() vm1._geoRev = revKeep + 1 end,
	function() vm1._geoRev = revKeep end, nil, 40)
do
	local fx0 = Play._GetRenderCaches().fxSnap
	H.check(fx0 ~= nil and fx0.valid == true, "effect _defCache: snapshot valid before")
	vm1._defCache = nil
	Play.Render()
	H.eq(Play._GetRenderCaches().fxSnap.valid, false, "effect _defCache nil invalidates snapshot")
	H.check(vm1._defCache ~= nil, "effect _defCache rebuilt")
	vm1._defCache = defKeep
	warm(5)
	H.check(Play._GetRenderCaches().fxSnap.valid == true, "effect _defCache recaptures")
end

-- ------------------------------------------------ active laser watcher
local lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "laser snapshot valid after warmup")
H.check(type(lc.rev) == "number", "laser snapshot stores shared metadata revision")
H.eq(lc.activeN, 8, "laser snapshot active count")
H.eq(lc.inactiveN, 56, "laser snapshot inactive count")
local l1 = combat.lasers[1]
local mtL = getmetatable(l1)
H.check(mtL ~= nil and mtL.__index ~= nil and mtL.__newindex ~= nil,
	"active laser has metadata proxy metatable")
for _, field in ipairs({ "sprite", "color", "width", "startTime", "endTime", "flags" }) do
	H.eq(rawget(l1, field), nil, "laser " .. field .. " stored behind proxy")
end
H.check(rawget(l1, "pos") ~= nil and rawget(l1, "angle") ~= nil
	and rawget(l1, "startOffset") ~= nil and rawget(l1, "endOffset") ~= nil
	and rawget(l1, "timer") ~= nil and rawget(l1, "state") ~= nil,
	"dynamic laser fields stay raw")
H.eq(type(l1.sprite), "number", "proxied laser sprite reads through")
H.eq(type(l1.width), "number", "proxied laser width reads through")

-- Same-value writes keep the laser snapshot hit.
local spKeep, coKeep, wKeep = l1.sprite, l1.color, l1.width
local stKeep, etKeep, flKeep = l1.startTime, l1.endTime, l1.flags
local lHits0 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > lHits0, "steady laser snapshot hits")
l1.sprite, l1.color, l1.width = spKeep, coKeep, wKeep
l1.startTime, l1.endTime, l1.flags = stKeep, etKeep, flKeep
local lHits1 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > lHits1, "same-value laser metadata writes keep snapshot hit")

local function laserMutation(label, mutate, restore, expectKey)
	local hitsA = lc.hits or 0
	mutate()
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.lasers, 8, label .. ": beam count kept")
	H.check((lc.hits or 0) == hitsA, label .. ": laser snapshot miss on change")
	if expectKey then
		H.check((st[expectKey] or 0) >= 1, label .. ": refreshes " .. expectKey)
	end
	restore()
	Play.Render(); Play.Render()
	local hitsB = lc.hits or 0
	Play.Render()
	H.check((lc.hits or 0) > hitsB, label .. ": laser snapshot hit resumes")
end
laserMutation("laser sprite", function() l1.sprite = (spKeep + 1) % 4 end,
	function() l1.sprite = spKeep end, "apiTexCoord")
laserMutation("laser color", function() l1.color = (coKeep + 2) % 6 end,
	function() l1.color = coKeep end, "apiTexCoord")
laserMutation("laser width", function() l1.width = wKeep + 7 end,
	function() l1.width = wKeep end, "apiSize")
laserMutation("laser startTime", function() l1.startTime = stKeep + 5 end,
	function() l1.startTime = stKeep end, nil)
laserMutation("laser endTime", function() l1.endTime = etKeep - 3 end,
	function() l1.endTime = etKeep end, "apiSize")
laserMutation("laser flags", function() l1.flags = 1 end,
	function() l1.flags = flKeep end, "apiColor")

-- Active-slot object replacement invalidates via the slot reference check.
local savedLaser = l1
local replacement = {
	active = true, inUse = true,
	pos = { x = l1.pos.x, y = l1.pos.y },
	angle = l1.angle, speed = l1.speed,
	startOffset = l1.startOffset, endOffset = l1.endOffset,
	startLength = l1.startLength, width = l1.width,
	startTime = l1.startTime, duration = l1.duration, endTime = l1.endTime,
	timer = l1.timer, state = l1.state,
	flags = l1.flags, color = l1.color, sprite = l1.sprite,
}
local hitsR = lc.hits or 0
combat.lasers[1] = replacement
Play.Render()
H.check((lc.hits or 0) == hitsR, "replaced laser object misses snapshot")
H.eq(Play._GetRenderStats().lasers, 8, "replacement keeps beam count")
H.check(getmetatable(replacement) ~= nil, "replacement laser wrapped on recapture")
Play.Render(); Play.Render()
local hitsR2 = lc.hits or 0
Play.Render()
H.check((lc.hits or 0) > hitsR2, "replacement laser snapshot hits after recapture")
combat.lasers[1] = savedLaser
warm(5)
lc = Play._GetRenderCaches().laserDrawCache
H.check(lc ~= nil and lc.valid == true, "original laser restored and cache valid")

-- Checkpoint capture copies proxied laser metadata into plain data.
local cp = T.Checkpoint.Capture(sim)
H.check(cp ~= nil and cp.lasers ~= nil and #cp.lasers >= 1, "checkpoint captures lasers")
local cpLaser = cp.lasers[1]
H.check(cpLaser ~= nil and getmetatable(cpLaser) == nil, "checkpoint laser is plain data")
H.eq(cpLaser.sprite, savedLaser.sprite, "checkpoint copies proxied laser sprite")
H.eq(cpLaser.color, savedLaser.color, "checkpoint copies proxied laser color")
H.eq(cpLaser.width, savedLaser.width, "checkpoint copies proxied laser width")
H.eq(cpLaser.startTime, savedLaser.startTime, "checkpoint copies proxied laser startTime")
H.eq(cpLaser.endTime, savedLaser.endTime, "checkpoint copies proxied laser endTime")
H.eq(cpLaser.flags, savedLaser.flags, "checkpoint copies proxied laser flags")

-- ------------------------------------------------ spell-cloud raw-UV tile cache
local tile = Play._GetRenderCaches().tileCache
H.check(tile ~= nil, "tile cache present")
H.eq(tile.uvx, visual.spellVM.uvx, "tile cache stores raw UV x")
H.eq(tile.uvy, visual.spellVM.uvy, "tile cache stores raw UV y")
local tileHits0 = tile.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) > tileHits0, "tile cache hits on steady spell cloud")
local spvm = visual.spellVM
local uv0 = spvm.uvx
spvm.uvx = uv0 + 0.05
local tileHits1 = Play._GetRenderCaches().tileCache.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) == tileHits1, "tile cache invalidates on raw UV change")
spvm.uvx = uv0
warm(4)
local tileHits2 = Play._GetRenderCaches().tileCache.hits or 0
Play.Render()
H.check((Play._GetRenderCaches().tileCache.hits or 0) > tileHits2, "tile cache hits after UV restore")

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

-- Close releases the snapshots (existing lifecycle).
Play.Close()
local closedCaches = Play._GetRenderCaches()
H.eq(closedCaches.fxSnap, nil, "close releases fx snapshot")
H.eq(closedCaches.laserDrawCache, nil, "close releases laser snapshot")
H.eq(closedCaches.tileCache, nil, "close releases tile cache")

H.finish("render_slice18")
