-- 0.58.0 render performance slice 10: dense draw-loop state tokens and
-- per-VM draw caches (bullet resolved cache + per-texture token, item token,
-- drawVM geometry/tint/token cache, cached laser sprite infos, inlined spell
-- cloud tiling, background cache hit skipping buildCamera / facing validation).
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
	H.finish("render_slice9")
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

-- ------------------------------------------- background cache facing hit/miss
do
	startStage(1)
	Play.Render(); Play.Render()
	local v = Play._GetVisual()
	local rev = v.bgQuads._bgRev
	local oldFx, oldFy, oldFz = v.bg.facingX, v.bg.facingY, v.bg.facingZ
	v.bg.facingX = 0.25
	v.bg.facingY = 0.1
	v.bg.facingZ = 0.95
	Play.Render()
	H.eq(v.bgQuads._bgRev, rev + 1, "facing change invalidates background cache")
	local fresh = {}
	Bg.CollectQuads(v.bg, fresh)
	H.eq(#fresh, #v.bgQuads, "facing-changed cache miss cell count matches fresh")
	H.eq(fresh._bgRev, 1, "fresh output has its own revision")
	H.eq(v.bgQuads._bgRev, rev + 1, "fresh collect leaves cached output revision")
	-- Restoring facing returns to cache hits with the original cells.
	v.bg.facingX, v.bg.facingY, v.bg.facingZ = oldFx, oldFy, oldFz
	Play.Render()
	H.eq(v.bgQuads._bgRev, rev + 2, "restored facing invalidates cache again")
	local rev2 = v.bgQuads._bgRev
	Play.Render()
	H.eq(v.bgQuads._bgRev, rev2, "unchanged facing camera hits cache")
	Play.Close()
end

-- ------------------------------------- dense bullets/items/lasers/effects/cloud
startStage(1)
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

Play.Render()
local st1 = Play._GetRenderStats()
H.eq(st1.enemyBullets, 400, "dense bullet count")
H.eq(st1.items, 80, "dense item count")
H.eq(st1.lasers, 8, "dense laser count")
H.eq(st1.effects, 40, "dense effect count")
Play.Render()
local st2 = Play._GetRenderStats()
local okChurn, churnKey, churnVal = allZero(st2, CHURN)
H.check(okChurn, "dense steady frame zero API churn" .. (okChurn and "" or (" (" .. tostring(churnKey) .. "=" .. tostring(churnVal) .. ")")))

-- Tokens populated on pooled bullet/item/effect textures and visual-only caches.
local pools = Play._GetTexturePools()
local bulletPool = pools["bullet:bullets"]
local fxPool = pools["fx:bullet_fx"]
H.check(bulletPool ~= nil and fxPool ~= nil, "dense pools present")
local tokenCount = 0
for i = 1, bulletPool.shown do
	local tex = bulletPool.items[i]
	if tex and tex._bToken ~= nil then tokenCount = tokenCount + 1 end
end
H.check(tokenCount > 0, "pooled bullet/item textures carry state tokens")
local fxTokens = 0
for i = 1, fxPool.shown do
	local tex = fxPool.items[i]
	if tex and tex._bToken ~= nil then fxTokens = fxTokens + 1 end
end
H.check(fxTokens > 0, "pooled effect textures carry VM state tokens")
H.check(pool[1]._rInfo == nil and pool[1]._bToken == nil, "sim bullets stay plain (no render token fields)")

-- Bullet position/angle/spriteOffset invalidation on the token path.
local b1 = pool[1]
local oldBx = b1.x
b1.x = oldBx + 12
Play.Render()
local stMv = Play._GetRenderStats()
H.eq(stMv.apiPoint, 1, "moved bullet updates one point")
b1.x = oldBx
Play.Render()
local stOld = Play._GetRenderStats()
H.eq(stOld.apiPoint, 1, "restoring bullet position updates point")
local oldOff = b1.spriteOffset
b1.spriteOffset = (oldOff + 1) % 4
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "bullet spriteOffset change refreshes UV")
b1.spriteOffset = oldOff
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "bullet spriteOffset restore refreshes UV")
-- Pick an auto-rotating template if present and verify angle changes refresh.
local rotIdx
for i = 1, 400 do
	local tpl = visual.templates[pool[i].sprite]
	if tpl and tpl.autoRotate ~= 0 then rotIdx = i; break end
end
if rotIdx then
	local rb = pool[rotIdx]
	local oa = rb.angle
	rb.angle = oa + 0.5
	Play.Render()
	H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "auto-rotate bullet angle change updates rotation")
	rb.angle = oa
	Play.Render()
	H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "auto-rotate bullet angle restore updates rotation")
end
Play.Render()

-- Non-fast bullet VM draws share bullet template pools with the fast loop;
-- local per-pool counters must not overlap texture slots or churn positions.
do
	local mb = pool[1]
	mb.state = 2
	local mvm = Anm.NewVM("bullet_fx", 3)
	Anm.Step(mvm)
	mvm.visible = true
	visual.bulletVMs[mb] = { vm = mvm }
	Play.Render()
	Play.Render()
	local stMix = Play._GetRenderStats()
	H.eq(stMix.enemyBullets, 400, "mixed bullet VM frame bullet count")
	local okMix, keyMix, valMix = allZero(stMix, CHURN)
	H.check(okMix, "mixed bullet VM + fast bullet pools steady zero churn"
		.. (okMix and "" or (" (" .. tostring(keyMix) .. "=" .. tostring(valMix) .. ")")))
	visual.bulletVMs[mb] = nil
	mb.state = 1
	Play.Render(); Play.Render()
end

-- Item token invalidation: type, off-screen indicator alpha, position.
local item = combat.items[1]
local itemTex = bulletPool.items[1]
local oldType = item.type
item.type = (oldType + 1) % 7
Play.Render()
H.check((Play._GetRenderStats().apiTexCoord or 0) >= 1, "item type change refreshes UV")
item.type = oldType
Play.Render()
local oldIy = item.y
item.y = -40
Play.Render()
H.check((Play._GetRenderStats().apiColor or 0) >= 1, "off-screen item indicator refreshes alpha")
item.y = oldIy
Play.Render()
H.check((Play._GetRenderStats().apiColor or 0) >= 1, "restored item alpha refreshes color")
local oldIx = item.x
item.x = oldIx + 7
Play.Render()
H.check((Play._GetRenderStats().apiPoint or 0) >= 1, "moved item updates position")
item.x = oldIx
Play.Render()

-- Laser sprite cache invalidation (color changes sprite id, timer width).
local l1 = combat.lasers[1]
local oldColor = l1.color
l1.color = 5
Play.Render()
local stL = Play._GetRenderStats()
H.check((stL.apiTexCoord or 0) >= 1, "laser color change refreshes sprite UV")
l1.color = oldColor
Play.Render()
local oldW = l1.width
l1.width = oldW + 16
Play.Render()
H.check((Play._GetRenderStats().apiSize or 0) >= 1, "laser width change updates size")
l1.width = oldW
Play.Render()

-- Effect VM draw cache invalidation for position/tint/scale/rotation/visible.
local e1 = visual.fx[1]
local evm = e1.vm
local oldEx = e1.pos1x
e1.pos1x = oldEx + 9
Play.Render()
H.check((Play._GetRenderStats().apiPoint or 0) >= 1, "effect position change updates point")
e1.pos1x = oldEx
Play.Render()
local oldA = evm.a
evm.a = math.max(1, oldA - 80)
Play.Render()
H.check((Play._GetRenderStats().apiColor or 0) >= 1, "effect tint change updates color")
evm.a = oldA
Play.Render()
local oldScale = evm.scaleX
evm.scaleX = oldScale * 1.5
Play.Render()
H.check((Play._GetRenderStats().apiSize or 0) >= 1, "effect scale change updates size")
evm.scaleX = oldScale
Play.Render()
local oldRot = evm.rotationZ
evm.rotationZ = oldRot + 0.4
Play.Render()
H.check((Play._GetRenderStats().apiRotate or 0) >= 1, "effect rotation change updates rotation")
evm.rotationZ = oldRot
Play.Render()

-- Non-default VM opts (invulnerability flash) transition updates and restores.
local pl = sim.player
local oldState, oldTimer = pl.state, pl.stateTimer
pl.state = T.Combat.PLAYER_STATE_INVULNERABLE
pl.stateTimer = 1
Play.Render()
local stFlash = Play._GetRenderStats()
H.check((stFlash.apiBlend or 0) + (stFlash.apiColor or 0) >= 1, "player flash opts update blend/color")
pl.state = oldState
pl.stateTimer = oldTimer
Play.Render()
local stUnflash = Play._GetRenderStats()
H.check((stUnflash.apiBlend or 0) + (stUnflash.apiColor or 0) >= 1, "player unflash opts restore blend/color")

-- Spell cloud tiling uses the inlined drawTiled path; descriptors match the
-- clipped tile formula after a UV-scroll change.
visual.spellVM.uvx = 0.173
visual.spellVM.uvy = 0.291
Play.Render()
local cloudPool = pools["bg:" .. (visual.fxCloudSheet or "fx_cloud")]
if cloudPool then
	local cf = Anm.GetFile(visual.effectsKey or "effects")
	local tw, th = cf.width or 256, cf.height or 256
	local sx = (visual.spellVM.uvx * tw) % tw
	local sy = (visual.spellVM.uvy * th) % th
	if sx < 0 then sx = sx + tw end
	if sy < 0 then sy = sy + th end
	local n0 = math.floor(sx / tw)
	local n1 = math.floor((384 + sx) / tw) + 1
	local m0 = math.floor(sy / th)
	local m1 = math.floor((448 + sy) / th) + 1
	local expected = {}
	for ny = m0, m1 do
		local ty = ny * th - sy
		local y0 = math.max(ty, 0)
		local y1 = math.min(ty + th, 448)
		if y1 > y0 then
			for nx = n0, n1 do
				local tx = nx * tw - sx
				local x0 = math.max(tx, 0)
				local x1 = math.min(tx + tw, 384)
				if x1 > x0 then
					expected[#expected + 1] = {
						px = 32 + x0, py = 16 + y0, w = x1 - x0, h = y1 - y0,
						u0 = (x0 - tx) / tw, v0 = (y0 - ty) / th,
						u1 = (x1 - tx) / tw, v1 = (y1 - ty) / th,
					}
				end
			end
		end
	end
	H.eq(cloudPool.shown, #expected, "spell cloud tile count matches formula")
	for i = 1, #expected do
		local tex = cloudPool.items[i]
		local e = expected[i]
		H.near(tex._px, e.px, 1e-4, "cloud tile " .. i .. " px")
		H.near(tex._py, e.py, 1e-4, "cloud tile " .. i .. " py")
		H.near(tex._w, e.w, 1e-4, "cloud tile " .. i .. " w")
		H.near(tex._h, e.h, 1e-4, "cloud tile " .. i .. " h")
		H.near(tex._u0, e.u0, 1e-4, "cloud tile " .. i .. " u0")
		H.near(tex._u1, e.u1, 1e-4, "cloud tile " .. i .. " u1")
		H.near(tex._v0, e.v0, 1e-4, "cloud tile " .. i .. " v0")
		H.near(tex._v1, e.v1, 1e-4, "cloud tile " .. i .. " v1")
	end
else
	H.check(false, "spell cloud pool present")
end

-- Emptying the dense scene hides every pooled texture and clears tokens so a
-- later repopulated frame cannot reuse stale property proofs.
for i = 1, #pool do
	local b = pool[i]
	if b then b.active = false end
end
for i = 1, #combat.lasers do
	local l = combat.lasers[i]
	if l then l.inUse = false; l.active = false end
end
for i = 1, #combat.items do combat.items[i].active = false end
combat.items = {}
visual.fx = {}
visual.spellVM = nil
sim.spellcardActive = false
Play.Render()
H.eq(bulletPool.shown, 0, "emptied bullet pool hidden")
H.eq(fxPool.shown, 0, "emptied effect pool hidden")
for i = 1, #bulletPool.items do
	local tex = bulletPool.items[i]
	H.check(tex == nil or tex._bToken == nil, "hidden bullet texture token cleared")
end
-- Repopulate with a changed scene; every changed property must refresh.
local b2 = pool[1]
if not b2 then b2 = {}; pool[1] = b2 end
b2.active = true; b2.state = 1; b2.sprite = 3; b2.spriteOffset = 2
b2.x = 150; b2.y = 180; b2.angle = 0.7; b2.age = 10; b2.color = 0
combat:spawnItem(90, 120, 4, 0)
Play.Render()
local stRe = Play._GetRenderStats()
H.eq(stRe.enemyBullets, 1, "repopulated bullet drawn")
H.eq(stRe.items, 1, "repopulated item drawn")
H.eq(stRe.poolCapped or 0, 0, "repopulated frame no capped draws")
local rt = bulletPool.items[1]
H.check(rt ~= nil and rt._shown, "repopulated texture shown")
H.check(rt._fastInfo ~= nil and rt._fastInfo.hw > 0, "repopulated bullet properties applied")
Play.Close()

-- ------------------------------------------------------- all stages parity
local expectCells = { [1] = 252, [2] = 84, [3] = 219, [4] = 208, [5] = 232, [6] = 158, [7] = 232 }
for sid = 1, 7 do
	startStage(sid)
	Play.Render(); Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.bgCells, expectCells[sid], "stage " .. sid .. " background cells unchanged")
	local ok, key, val = allZero(st, CHURN)
	H.check(ok, "stage " .. sid .. " steady zero API churn" .. (ok and "" or (" (" .. tostring(key) .. "=" .. tostring(val) .. ")")))
	Play.Close()
end

H.finish("render_slice9")
