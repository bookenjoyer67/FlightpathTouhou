-- 0.47.0 render performance slice regression: sheet-epoch pool cache +
-- inlined fast sprite path (bullets/items), 1x1 background cell reuse,
-- per-object quad statics and camera-space bilinear coefficients.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

if hasPack then
	local pack = T.Stage1.LoadPack()
	Play.SetExtraUnlocked(true)

	-- Sheet epoch: increments whenever the per-stage sheet cache refreshes.
	H.check(Play.Open(), "open play window")
	H.check(Play.SetStage(1), "select stage 1")
	local c0 = Play._GetRenderCaches()
	H.eq(type(c0.sheetEpoch), "number", "sheet epoch exposed")
	local epoch0 = c0.sheetEpoch
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 20 do env.step(1 / 60) end
	local combat = Play._GetCombat()
	local visual = Play._GetVisual()
	Play.Render()
	local c1 = Play._GetRenderCaches()
	H.check(c1.sheetEpoch >= epoch0, "sheet epoch monotonic")

	-- Single bullet + single item check the inlined fast path's exact pool
	-- texture properties (item draws first, bullet second in the pool).
	local pool = combat.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b then b.active = false end
	end
	local b1 = pool[1]
	if not b1 then b1 = {}; pool[1] = b1 end
	b1.active = true
	b1.state = 1
	b1.sprite = 0
	b1.x = 10
	b1.y = 14
	b1.angle = 0.2
	b1.age = 10
	b1.spriteOffset = 0
	b1.color = 0
	for i = 1, #combat.itemSlots do
		local it = combat.itemSlots[i]
		if it then it.active = false end
	end
	combat.items = {}
	combat:spawnItem(100, 120, 0, 0)
	Play.Render()
	local pools = Play._GetTexturePools()
	local bulletPool = pools["bullet:bullets"]
	H.check(bulletPool ~= nil, "bullet pool exists")
	H.eq(bulletPool.epoch, Play._GetRenderCaches().sheetEpoch, "pool epoch tracks sheet epoch")
	local itemTex = bulletPool.items[1]
	local bulletTex = bulletPool.items[2]
	H.check(itemTex and itemTex._shown, "item texture shown")
	H.check(bulletTex and bulletTex._shown, "bullet texture shown")
	local bulletFile = Anm.GetFile("bullets")
	local itemSp = bulletFile.sprites[0]
	local pfX = itemTex._px - 100 + itemSp.w / 2
	local pfY = itemTex._py - 120 + itemSp.h / 2
	local tpl = visual.templates[0]
	local sp = bulletFile.sprites[tpl.baseSprite]
	H.check(sp ~= nil, "bullet sprite exists")
	H.eq(bulletTex._px, pfX + 10 - sp.w / 2, "fast bullet absolute x")
	H.eq(bulletTex._py, pfY + 14 - sp.h / 2, "fast bullet absolute y")
	H.eq(bulletTex._w, sp.w, "fast bullet width")
	H.eq(bulletTex._h, sp.h, "fast bullet height")
	H.eq(bulletTex._cr, 1, "fast bullet color r")
	H.eq(bulletTex._cg, 1, "fast bullet color g")
	H.eq(bulletTex._cb, 1, "fast bullet color b")
	H.eq(bulletTex._ca, 1, "fast bullet alpha")
	local expectedRot = -(tpl.autoRotate ~= 0 and (math.pi / 2 - 0.2) or 0)
	H.eq(bulletTex._rot, expectedRot, "fast bullet rotation")
	local texW, texH = bulletFile.width or 256, bulletFile.height or 256
	local u0 = (sp.x % texW) / texW
	local v0 = (sp.y % texH) / texH
	local u1 = ((sp.x % texW) + sp.w) / texW
	local v1 = ((sp.y % texH) + sp.h) / texH
	if u1 > 1 and sp.w <= texW then u1 = 1 end
	if v1 > 1 and sp.h <= texH then v1 = 1 end
	H.eq(bulletTex._u0, u0, "fast bullet u0")
	H.eq(bulletTex._v0, v0, "fast bullet v0")
	H.eq(bulletTex._u1, u1, "fast bullet u1")
	H.eq(bulletTex._v1, v1, "fast bullet v1")
	H.eq(bulletTex._shown, true, "fast bullet shown")
	local spriteLookup = Play._GetRenderCaches().spriteLookup
	H.check(type(spriteLookup) == "function", "sprite lookup exposed")
	local cacheEntry = spriteLookup(bulletFile, tpl.baseSprite)
	H.eq(cacheEntry.hw, sp.w / 2, "sprite cache half width")
	H.eq(cacheEntry.hh, sp.h / 2, "sprite cache half height")

	-- Dense bullets + items steady frame stays churn-free.
	for i = 1, 40 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 10 + (i % 10) * 30
		b.y = 14 + math.floor(i / 10) * 40
		b.angle = i * 0.17
		b.age = 10
		b.spriteOffset = i % 4
		b.color = 0
	end
	for i = 1, 12 do
		combat:spawnItem(20 + (i % 6) * 36, 30 + math.floor(i / 6) * 50, i % 7, 0)
	end
	Play.Render()
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.apiPoint, 0, "fast steady frame no point churn")
	H.eq(st.apiSize, 0, "fast steady frame no size churn")
	H.eq(st.apiTexCoord, 0, "fast steady frame no texcoord churn")
	H.eq(st.apiColor, 0, "fast steady frame no color churn")
	H.eq(st.apiBlend, 0, "fast steady frame no blend churn")
	H.eq(st.apiRotate, 0, "fast steady frame no rotation churn")
	H.eq(st.poolCreated, 0, "fast steady frame no pool creation")
	H.check(st.enemyBullets >= 40, "all bullets drawn")

	-- Stage switch increments the epoch and rebinds pools through getPool
	-- (switching without closing keeps the same pool objects).
	local epochBefore = Play._GetRenderCaches().sheetEpoch
	H.check(Play.SetStage(7), "select stage 7")
	H.eq(Play._GetPhase(), "menu", "stage switch returns to menu")
	H.check(Play.Open(), "reopen menu")
	H.check(Play.SetStage(7), "stage 7 selected")
	Play._GetButtons().resume:Click()
	for _ = 1, 3 do env.step(1 / 60) end
	local combat7 = Play._GetCombat()
	local pool7 = combat7.enemyBullets
	local b7 = pool7[1]
	if not b7 then b7 = {}; pool7[1] = b7 end
	b7.active = true
	b7.state = 1
	b7.sprite = 0
	b7.x = 20
	b7.y = 30
	b7.angle = 0
	b7.age = 10
	b7.spriteOffset = 0
	b7.color = 0
	Play.Render()
	local c7 = Play._GetRenderCaches()
	H.check(c7.sheetEpoch > epochBefore, "stage switch refreshes sheet epoch")
	H.eq(pools["bullet:bullets"].epoch, c7.sheetEpoch, "pool rebound epoch follows stage")
	H.eq(pools["bullet:bullets"].path, pack.stages[7].sheets.bullets.path,
		"bullet pool rebound to stage 7 sheet path")
	Play.Close()

	-- Background quad statics + projection parity across all stages.
	Play.Open()
	for sid = 1, 7 do
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local s = Play._GetSim()
		s.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		local v = Play._GetVisual()
		H.check(v ~= nil and v.bg ~= nil, "visual bg exists for stage " .. sid)
		local firstObj = nil
		for i = 1, #v.bg.objects do
			if #v.bg.objects[i].quads > 0 then firstObj = v.bg.objects[i] break end
		end
		H.check(firstObj ~= nil, "stage " .. sid .. " has bg quads")
		Bg.CollectQuads(v.bg, v.bgQuads)
		local statics1 = firstObj._statics
		local first1 = statics1 and statics1[1]
		H.check(first1 ~= nil, "stage " .. sid .. " prepared quad statics")
		Bg.CollectQuads(v.bg, v.bgQuads)
		H.eq(firstObj._statics, statics1, "stage " .. sid .. " statics array reused")
		H.eq(firstObj._statics[1], first1, "stage " .. sid .. " static entry reused")
		Bg.INSTANCE_CULL, Bg.QUAD_CULL = true, true
		local on = Bg.CollectQuads(v.bg, {})
		local onCount = #on
		Bg.INSTANCE_CULL, Bg.QUAD_CULL = false, false
		local off = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL, Bg.QUAD_CULL = true, true
		H.eq(onCount, #off, "stage " .. sid .. " bg cell count cull parity")
		for i = 1, onCount do
			H.eq(on[i].x, off[i].x, "stage " .. sid .. " cell x parity " .. i)
			H.eq(on[i].y, off[i].y, "stage " .. sid .. " cell y parity " .. i)
			H.eq(on[i].w, off[i].w, "stage " .. sid .. " cell w parity " .. i)
			H.eq(on[i].h, off[i].h, "stage " .. sid .. " cell h parity " .. i)
			H.eq(on[i].fog, off[i].fog, "stage " .. sid .. " cell fog parity " .. i)
		end
		Play.Close()
		Play.Open()
	end
	Play.Close()
else
	H.check(type(Bg.CollectQuads) == "function", "CollectQuads exists")
end

print("ALL OK: render_slice2")
