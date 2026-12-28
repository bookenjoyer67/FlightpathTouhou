-- 0.82.0 render performance slice 17: visible bullet metadata watcher
-- (sprite/spriteOffset behind a revision-bump proxy) removes those per-bullet
-- validation reads from the steady/moving hot loops while preserving direct
-- mutation detection, off-screen skip semantics and checkpoint capture.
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
	H.finish("render_slice16")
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

-- ------------------------------------------------ metadata watcher capture
local caches = Play._GetRenderCaches()
local bf = caches.bulletFrame
H.check(bf ~= nil and bf.frame ~= nil and bf.frame.valid == true, "bullet snapshot valid after warmup")
H.eq(bf.frame.snapN, 400, "bullet snapshot holds 400 active bullets")
H.eq(bf.frame.watchedN, 400, "watcher tracks all 400 visible bullets")
H.check(type(bf.frame.metaRev) == "number", "snapshot stores shared metadata revision")
local b1 = densePool[1]
local mt1 = getmetatable(b1)
H.check(mt1 ~= nil and mt1.__index ~= nil and mt1.__newindex ~= nil,
	"visible bullet has metadata proxy metatable")
H.eq(rawget(b1, "sprite"), nil, "sprite stored behind metadata proxy")
H.eq(rawget(b1, "spriteOffset"), nil, "spriteOffset stored behind metadata proxy")
H.eq(b1.sprite, 0, "proxied sprite reads through")
H.eq(b1.spriteOffset, 1, "proxied spriteOffset reads through")
H.eq(rawget(b1, "_px"), nil, "bullet snapshot leaves no texture field on bullet")
H.eq(rawget(b1, "_bToken"), nil, "bullet snapshot leaves no token on bullet")

local st0 = Play._GetRenderStats()
local hits0 = bf.hits or 0
Play.Render()
local st1 = Play._GetRenderStats()
H.check((bf.hits or 0) > hits0, "steady frame hits bullet snapshot")
H.eq(st1.drawCalls, st0.drawCalls, "steady drawCalls stable")
H.eq(st1.enemyBullets, 400, "steady enemyBullets restored")
local okSt, keySt, valSt = allZero(st1, CHURN)
H.check(okSt, "steady zero non-point churn" .. (okSt and "" or (" " .. tostring(keySt) .. "=" .. tostring(valSt))))

-- Same-value metadata writes do not invalidate (old direct comparison hit too).
local hSame = bf.hits or 0
b1.sprite = b1.sprite
b1.spriteOffset = b1.spriteOffset
Play.Render()
H.check((bf.hits or 0) > hSame, "same-value metadata write keeps snapshot hit")

-- Direct sprite mutation bumps the revision and misses the snapshot.
local sprKeep = b1.sprite
local hSpr = bf.hits or 0
b1.sprite = (sprKeep + 1) % 10
Play.Render()
H.check((bf.hits or 0) == hSpr, "sprite change invalidates bullet snapshot")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "sprite change refreshes texture")
H.eq(Play._GetRenderStats().enemyBullets, 400, "sprite change keeps bullet count")
b1.sprite = sprKeep
warm(5)
H.check(bf.frame.valid == true, "snapshot recaptures after sprite restore")
local hSpr2 = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hSpr2, "snapshot hits again after sprite restore")

-- Direct spriteOffset mutation bumps the revision and misses the snapshot.
local b2 = densePool[3]
local offKeep = b2.spriteOffset
local hOff = bf.hits or 0
b2.spriteOffset = (offKeep + 1) % 4
Play.Render()
H.check((bf.hits or 0) == hOff, "spriteOffset change invalidates bullet snapshot")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "spriteOffset change refreshes texture cell")
b2.spriteOffset = offKeep
warm(5)
H.check(bf.frame.valid == true, "snapshot recaptures after spriteOffset restore")

-- ------------------------------------------------ off-screen watcher disabled
local bOff = densePool[2]
local keepX, keepY = bOff.x, bOff.y
local keepS, keepO = bOff.sprite, bOff.spriteOffset
bOff.x = -200
warm(6)
H.check(bf.frame.valid == true, "bullet snapshot valid with offscreen bullet")
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen bullet excluded")
local hOffscreen = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hOffscreen, "offscreen steady frame hits snapshot")
hOffscreen = bf.hits or 0
bOff.sprite = (keepS + 1) % 10
bOff.spriteOffset = (keepO + 1) % 4
Play.Render()
local stOff = Play._GetRenderStats()
H.check((bf.hits or 0) > hOffscreen, "offscreen metadata mutation still hits snapshot")
H.eq(stOff.enemyBullets, 399, "offscreen bullet remains excluded")
H.eq(stOff.apiTexCoord or 0, 0, "offscreen metadata mutation draws no texture update")
-- Re-entering bounds rebuilds and uses the mutated metadata.
bOff.x, bOff.y = keepX, keepY
Play.Render()
H.check((Play._GetRenderStats().enemyBullets) == 400, "bullet re-entering bounds rebuilds snapshot")
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "re-entering bullet uses updated metadata")
bOff.sprite, bOff.spriteOffset = keepS, keepO
warm(6)
H.check(bf.frame.valid == true, "snapshot valid after offscreen restore")

-- ------------------------------------------------ nil spriteOffset force-miss
local bNil = densePool[4]
local nilSO, nilC = bNil.spriteOffset, bNil.color
bNil.spriteOffset = nil
bNil.color = 1
Play.Render()
Play.Render()
bNil.color = 2
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1,
	"nil spriteOffset color fallback refreshes texture")bNil.spriteOffset, bNil.color = nilSO, nilC
warm(6)
H.check(bf.frame.valid == true, "snapshot valid after nil spriteOffset restore")
local hNilC, nilC0 = bf.hits or 0, bNil.color
-- With a numeric spriteOffset, color changes are ignored by the snapshot.
bNil.color = nilC0 + 1
Play.Render()
H.check((bf.hits or 0) > hNilC, "numeric spriteOffset ignores color-only change")
bNil.color = nilC0
warm(4)

-- ------------------------------------------------ checkpoint capture parity
local cp = T.Checkpoint.Capture(sim)
H.check(cp ~= nil and cp.enemyBullets ~= nil, "checkpoint captures dense bullets")
local cp1 = cp.enemyBullets[1]
H.check(cp1 ~= nil, "checkpoint captured active proxied bullet")
H.check(getmetatable(cp1) == nil, "checkpoint bullet is plain data")
H.eq(cp1.sprite, b1.sprite, "checkpoint copies proxied sprite")
H.eq(cp1.spriteOffset, b1.spriteOffset, "checkpoint copies proxied spriteOffset")
H.eq(cp1.active, b1.active, "checkpoint copies active")

-- ------------------------------------------------ all-stage dense counters
for sid = 1, 7 do
	Play.Close()
	startStage(sid)
	buildDenseScene()
	warm(6)
	caches = Play._GetRenderCaches()
	bf = caches.bulletFrame
	H.check(bf ~= nil and bf.frame ~= nil and bf.frame.valid == true,
		"stage " .. sid .. " bullet snapshot valid")
	H.eq(bf.frame.watchedN, 400, "stage " .. sid .. " watcher covers visible bullets")
	local stA = Play._GetRenderStats()
	local hA = bf.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bf.hits or 0) > hA, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " steady bullet count")
	local okS, keyS, valS = allZero(stB, CHURN)
	H.check(okS, "stage " .. sid .. " steady zero non-point churn"
		.. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
	local poolS = Play._GetCombat().enemyBullets
	for i = 1, 400 do
		local b = poolS[i]
		b.x = b.x + 0.25
		b.y = b.y - 0.15
	end
	local m0 = bf.moveHits or 0
	Play.Render()
	local stM = Play._GetRenderStats()
	H.check((bf.moveHits or 0) > m0, "stage " .. sid .. " moving fast path hit")
	H.eq(stM.apiPoint or 0, 400, "stage " .. sid .. " moving point updates")
	H.eq(stM.drawCalls, stA.drawCalls, "stage " .. sid .. " moving drawCalls stable")
	local okM, keyM, valM = allZero(stM, CHURN)
	H.check(okM, "stage " .. sid .. " moving zero non-point churn"
		.. (okM and "" or (" " .. tostring(keyM) .. "=" .. tostring(valM))))
	-- Visible metadata mutation still invalidates after all that motion.
	local bV = poolS[1]
	local hV = bf.hits or 0
	bV.spriteOffset = (bV.spriteOffset + 1) % 4
	Play.Render()
	H.check((bf.hits or 0) == hV, "stage " .. sid .. " visible metadata change misses snapshot")
end
Play.Close()
H.eq(Play._GetRenderCaches().bulletFrame, nil, "close releases bullet snapshot")
H.finish("render_slice16")
