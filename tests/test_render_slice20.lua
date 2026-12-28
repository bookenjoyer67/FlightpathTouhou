-- 0.87.0 render performance slice 21: extend the visible-bullet metadata
-- watcher to `angle` (watched only for rotating bullets so non-rotating angle
-- writes keep the snapshot hit) and drop the per-bullet angle comparisons
-- from both steady and continuous-motion validation loops. Verifies proxy
-- wrapping, same-value/direct invalidation semantics, non-rotating hits,
-- offscreen unwatch/re-entry, checkpoint plain-data capture and all-stage
-- dense snapshot parity.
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
	H.finish("render_slice20")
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

-- ------------------------------------------------ angle watcher wrapping
local caches = Play._GetRenderCaches()
local bf = caches.bulletFrame
H.check(bf ~= nil and bf.frame ~= nil and bf.frame.valid == true, "bullet snapshot valid after warmup")
local fc = bf.frame
H.eq(fc.snapN, 400, "bullet snapshot holds 400 active bullets")
H.eq(fc.watchedN, 400, "watcher tracks all 400 visible bullets")
H.check(fc.v1 > 0 and fc.v2 > 0 and fc.v3 > 0, "snapshot has non-rotating, rotating and sprite-7 categories")
local bNonRot = fc.r1[1]
local bRot = fc.r2[1]
local bAge = fc.r3[1]
H.check(bNonRot ~= nil and bRot ~= nil and bAge ~= nil, "category bullets present")
for _, pair in ipairs({ { bNonRot, "non-rotating" }, { bRot, "rotating" }, { bAge, "sprite-7" } }) do
	local b = pair[1]
	H.eq(rawget(b, "sprite"), nil, pair[2] .. " bullet sprite behind proxy")
	H.eq(rawget(b, "spriteOffset"), nil, pair[2] .. " bullet spriteOffset behind proxy")
	H.eq(rawget(b, "angle"), nil, pair[2] .. " bullet angle behind proxy")
	H.eq(type(b.angle), "number", pair[2] .. " bullet proxied angle reads through")
end
local hits0 = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hits0, "steady frame hits bullet snapshot")
local meta0 = fc.metaRev

-- Same-value angle write keeps the snapshot hit and does not bump revision.
local hSame = bf.hits or 0
bRot.angle = bRot.angle
bNonRot.angle = bNonRot.angle
Play.Render()
H.check((bf.hits or 0) > hSame, "same-value angle writes keep snapshot hit")
H.eq(Play._GetRenderCaches().bulletFrame.frame.metaRev, meta0, "same-value angle write keeps metaRev")

-- Non-rotating bullet angle change keeps the hit (no rotation draw impact)
-- and does not bump the shared metadata revision.
local nonAng = bNonRot.angle
local stHit0 = Play._GetRenderStats()
local hNon = bf.hits or 0
local metaNon = fc.metaRev
bNonRot.angle = nonAng + 0.77
Play.Render()
local stNon = Play._GetRenderStats()
H.check((bf.hits or 0) > hNon, "non-rotating bullet angle change keeps snapshot hit")
H.eq(Play._GetRenderCaches().bulletFrame.frame.metaRev, metaNon,
	"non-rotating angle write does not bump metadata revision")
H.eq(stNon.apiRotate or 0, 0, "non-rotating angle change keeps zero rotation churn")
H.eq(stNon.drawCalls, stHit0.drawCalls, "non-rotating angle change keeps draw calls")
bNonRot.angle = nonAng
Play.Render()

-- Rotating bullet angle change bumps the revision, misses the snapshot and
-- updates the pooled texture rotation.
local rotAng = bRot.angle
local hRot = bf.hits or 0
bRot.angle = rotAng + 0.25
Play.Render()
local stRot = Play._GetRenderStats()
H.check((bf.hits or 0) == hRot, "rotating bullet angle change invalidates snapshot")
H.check((stRot.apiRotate or 0) >= 1, "rotating bullet angle change refreshes rotation")
H.eq(stRot.enemyBullets, 400, "rotating bullet angle change keeps bullet count")
H.check(Play._GetRenderCaches().bulletFrame.frame.metaRev > meta0,
	"rotating angle write bumps metadata revision")
bRot.angle = rotAng
warm(5)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame
H.check(fc.valid == true, "snapshot recaptures after rotating angle restore")
hRot = bf.hits or 0
Play.Render()
H.check((bf.hits or 0) > hRot, "snapshot hits again after rotating angle restore")

-- Sprite-7 rotating bullet angle is proxied too.
local ageAng = bAge.angle
local hAge = bf.hits or 0
bAge.angle = ageAng + 0.15
Play.Render()
H.check((Play._GetRenderCaches().bulletFrame.hits or 0) == hAge,
	"sprite-7 rotating angle change invalidates snapshot")
H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "sprite-7 angle change refreshes rotation")
bAge.angle = ageAng
warm(5)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame

-- ------------------------------------------------ offscreen watcher disabled
local offX, offY = bRot.x, bRot.y
local offAng = bRot.angle
bRot.x = -200
warm(6)
H.check(bf.frame.valid == true, "bullet snapshot valid with offscreen rotating bullet")
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen rotating bullet excluded")
local hOff = bf.hits or 0
local metaOff = bf.frame.metaRev
Play.Render()
H.check((bf.hits or 0) > hOff, "offscreen steady frame hits snapshot")
hOff = bf.hits or 0
bRot.angle = offAng + 0.4
Play.Render()
H.check((bf.hits or 0) > hOff, "offscreen rotating angle mutation keeps snapshot hit")
H.eq(Play._GetRenderStats().enemyBullets, 399, "offscreen bullet remains excluded")
H.eq(Play._GetRenderStats().apiRotate or 0, 0, "offscreen angle mutation draws no rotation update")
-- Re-entering bounds recaptures with the mutated angle behind the proxy.
bRot.x, bRot.y = offX, offY
Play.Render()
H.check((Play._GetRenderStats().enemyBullets) == 400, "bullet re-entering bounds rebuilds snapshot")
H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "re-entering bullet uses updated angle")
H.eq(bRot.angle, offAng + 0.4, "re-entering bullet keeps offscreen-mutated proxied angle")
H.eq(Play._GetRenderCaches().bulletFrame.frame.metaRev, metaOff,
	"offscreen angle mutation did not bump revision")
bRot.angle = offAng
warm(6)
bf = Play._GetRenderCaches().bulletFrame
fc = bf.frame
H.check(fc.valid == true, "snapshot valid after offscreen restore")

-- ------------------------------------------------ checkpoint plain capture
do
	local cp = T.Checkpoint.Capture(sim)
	H.check(cp ~= nil and cp.enemyBullets ~= nil, "checkpoint captures bullets")
	local found = nil
	for i = 1, #cp.enemyBullets do
		local c = cp.enemyBullets[i]
		if type(c) == "table" and c.x == bRot.x and c.y == bRot.y and c.sprite == bRot.sprite then
			found = c
			break
		end
	end
	H.check(found ~= nil, "checkpoint holds proxied rotating bullet")
	if found then
		H.eq(getmetatable(found), nil, "checkpoint bullet is plain data")
		H.eq(found.angle, bRot.angle, "checkpoint copies proxied bullet angle")
		H.eq(found.sprite, bRot.sprite, "checkpoint copies proxied bullet sprite")
		H.eq(found.spriteOffset, bRot.spriteOffset, "checkpoint copies proxied bullet spriteOffset")
	end
end

-- ------------------------------------------------ all-stage dense counters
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
	local bhA = bfS.hits or 0
	Play.Render()
	local stB = Play._GetRenderStats()
	H.check((bfS.hits or 0) > bhA, "stage " .. sid .. " steady bullet hit")
	H.eq(stB.drawCalls, stA.drawCalls, "stage " .. sid .. " steady drawCalls stable")
	H.eq(stB.enemyBullets, 400, "stage " .. sid .. " steady bullet count")
	H.eq(stB.items, 80, "stage " .. sid .. " steady item count")
	H.eq(stB.effects, 40, "stage " .. sid .. " steady effect count")
	H.eq(stB.lasers, 8, "stage " .. sid .. " steady laser count")
	local okS, keyS, valS = allZero(stB, CHURN)
	H.check(okS, "stage " .. sid .. " steady zero non-point churn"
		.. (okS and "" or (" " .. tostring(keyS) .. "=" .. tostring(valS))))
	-- Rotating bullet angle invalidation still works after stage switch.
	local fcs = bfS.frame
	local rb = fcs.r2[1]
	local keep = rb.angle
	local h0 = bfS.hits or 0
	rb.angle = keep + 0.1
	Play.Render()
	H.check((bfS.hits or 0) == h0, "stage " .. sid .. " rotating angle invalidates")
	H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "stage " .. sid .. " rotating angle update")
	rb.angle = keep
	warm(5)
end

Play.Close()
H.finish("render_slice20")
