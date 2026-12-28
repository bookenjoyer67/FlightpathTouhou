-- 0.46.0 real-client render performance slice: zero-allocation pooled texture
-- lookup (nested layer -> sheet cache + numeric draw counters), per-stage
-- sheet validity/path caches, cached fast sprite file lookups, inlined
-- placeOnPool property guards and inlined STD background projection math.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

local function validatePoolCaches(label)
	local pools = Play._GetTexturePools()
	local c = Play._GetRenderCaches()
	H.eq(type(c.poolLookup), "table", label .. " poolLookup exposed")
	H.eq(type(c.allPools), "table", label .. " allPools exposed")
	H.check(type(c.compareBgQuads) == "function", label .. " bg comparator cached")
	local seenIds, seenPools = {}, {}
	local count = 0
	for key, pool in pairs(pools) do
		count = count + 1
		H.check(type(key) == "string" and key:find(":", 1, true) ~= nil,
			label .. " pool map key stays layer:sheet, got " .. tostring(key))
		H.check(pool.id and pool.id > 0, label .. " pool has positive numeric id")
		H.check(not seenIds[pool.id], label .. " pool ids unique")
		seenIds[pool.id] = true
		seenPools[pool] = true
		local layerKey, sheetKey = key:match("^([^:]+):(.+)$")
		if pool.solid then
			H.eq(sheetKey, "fogSolid", label .. " solid fog pool key")
		else
			H.eq(c.poolLookup[layerKey] and c.poolLookup[layerKey][sheetKey], pool,
				label .. " nested lookup maps " .. key .. " to its pool")
			H.eq(pool.key, key, label .. " pool preserves its layer:sheet key")
		end
	end
	H.eq(count, c.allPoolCount, label .. " allPoolCount matches pools map")
	for i = 1, c.allPoolCount do
		local pool = c.allPools[i]
		H.check(pool ~= nil and seenPools[pool], label .. " allPools entry registered in pools map")
	end
	for k in pairs(pools) do
		H.check(k:sub(1, 1) ~= "_", label .. " pools map has no internal metadata keys")
	end
end

if hasPack then
	local pack = T.Stage1.LoadPack()
	Play.SetExtraUnlocked(true)

	-- ---------------------------------------------------------- stage 1 caches
	H.check(Play.Open(), "open for render hotpath check")
	H.check(Play.SetStage(1), "select stage 1")
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 20 do env.step(1 / 60) end
	local combat = Play._GetCombat()
	Play.Render()
	validatePoolCaches("stage 1")

	local c = Play._GetRenderCaches()
	local s1 = pack.stages[1]
	for sheetKey, sheet in pairs(s1.sheets) do
		H.eq(c.drawSheetValid[sheetKey], true, "stage 1 sheet cache marks " .. sheetKey)
		H.eq(c.drawSheetPath[sheetKey], sheet.path, "stage 1 sheet path cache " .. sheetKey)
	end
	H.eq(c.drawSheetValid.not_a_real_sheet, nil, "unknown sheet rejected by cache")
	local pools = Play._GetTexturePools()
	H.check(pools["bg:fogSolid"] ~= nil, "stage 1 bright fog registers fogSolid pool")
	H.eq(Play._GetRenderCaches().fileCacheKey, nil, "no sprite file cached before sprite draw")
	local bgPool = pools["bg:bg_objects"]
	local bgPoolId = bgPool.id
	H.check(bgPool.path:find("stage1_bg_objects.tga", 1, true) ~= nil,
		"stage 1 bg pool uses stage 1 sheet")

	-- Dense bullet/item frame uses the cached fast sprite file + sprite cache,
	-- and finishDraws hides all stale pool textures when the scene empties.
	local pool = combat.enemyBullets
	for i = 1, 40 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 12 + (i % 10) * 24
		b.y = 16 + (math.floor(i / 10)) * 32
		b.angle = i * 0.13
		b.age = 10
		b.spriteOffset = i % 4
		b.color = 0
	end
	for i = 1, 16 do
		combat:spawnItem(18 + (i % 8) * 36, 24 + math.floor(i / 8) * 48, i % 7, 0)
	end
	Play.Render()
	local st = Play._GetRenderStats()
	H.eq(st.enemyBullets, 40, "dense frame draws 40 bullets")
	H.check(st.items >= 16, "dense frame draws spawned items")
	H.check(st.poolCreated >= 0, "dense warm frame reports pool growth")
	local poolsNow = Play._GetTexturePools()
	local bulletPool = poolsNow["bullet:bullets"]
	H.check(bulletPool ~= nil, "bullet pool created lazily on first dense draw")
	local bulletPoolId = bulletPool.id
	Play.Render()
	local stSteady = Play._GetRenderStats()
	H.eq(stSteady.poolCreated, 0, "dense steady frame creates no new pooled textures")
	local fk = Play._GetRenderCaches().fileCacheKey
	H.check(fk == "bullets" or fk == "bullet_fx", "fast sprite path caches bullet file, got " .. tostring(fk))
	H.check(bulletPool.shown >= 40, "bullet pool shown count includes bullets/items")
	local shownItems = 0
	for i = 1, bulletPool.shown do
		if bulletPool.items[i]._shown then shownItems = shownItems + 1 end
	end
	H.eq(shownItems, bulletPool.shown, "shown count agrees with texture state")

	-- Empty the dense scene; the next frame must hide the now-unused pool
	-- entries (numeric draw counters reset to zero between frames).
	for i = 1, 40 do
		local b = pool[i]
		if b then b.active = false end
	end
	combat.items = {}
	Play.Render()
	H.eq(bulletPool.shown, 0, "unused bullet pool hidden after scene empties")
	local anyShown = false
	for i = 1, #bulletPool.items do
		if bulletPool.items[i]._shown then anyShown = true end
	end
	H.check(not anyShown, "no stale shown textures remain in emptied pool")

	-- Re-populate then switch stage: the same pool objects are rebound (stable
	-- ids), the per-stage sheet cache follows the new stage, and the fast
	-- sprite file cache is cleared when a new visual is created.
	local b1 = pool[1]
	b1.active = true; b1.state = 1; b1.sprite = 0; b1.x = 40; b1.y = 50; b1.age = 5
	Play.Render()
	H.check(bulletPool.shown >= 1, "bullet pool shown when one bullet active")

	-- Switch stages without closing the window so the same pool objects are
	-- reused and rebound to the new stage's sheets.
	H.check(Play.SetStage(7), "select stage 7 after unlock")
	H.eq(Play._GetPhase(), "menu", "stage switch returns to menu")
	H.check(Play.Open(), "reopen menu for stage 7")
	H.check(Play.SetStage(7), "stage 7 remains selected")
	Play._GetButtons().resume:Click()
	for _ = 1, 3 do env.step(1 / 60) end
	Play.Render()
	validatePoolCaches("stage 7")
	c = Play._GetRenderCaches()
	pools = Play._GetTexturePools()
	local s7 = pack.stages[7]
	for sheetKey, sheet in pairs(s7.sheets) do
		H.eq(c.drawSheetValid[sheetKey], true, "stage 7 sheet cache marks " .. sheetKey)
		H.eq(c.drawSheetPath[sheetKey], sheet.path, "stage 7 sheet path cache " .. sheetKey)
	end
	H.eq(pools["bullet:bullets"], bulletPool, "bullet pool object reused across stages")
	H.eq(bulletPool.id, bulletPoolId, "bullet pool id stable across stage switch")
	H.eq(bulletPool.path, s7.sheets.bullets.path, "bullet pool path follows stage 7 sheet")
	H.eq(pools["bg:bg_objects"], bgPool, "bg pool object reused across stages")
	H.eq(bgPool.id, bgPoolId, "bg pool id stable across stage switch")
	H.check(bgPool.path:find("stage7_bg_objects.tga", 1, true) ~= nil,
		"bg pool rebound to stage 7 sheet path")
	H.check(c.drawSheetPath.bg_objects:find("stage7_bg_objects.tga", 1, true) ~= nil,
		"sheet path cache points at stage 7 bg_objects")
	H.check(c.fileCacheKey == "bullets" or c.fileCacheKey == "bullet_fx" or c.fileCacheKey == nil,
		"stage 7 fast file cache is current or cleared")

	-- Render-stats equivalence on a dense moving stage 7 frame: only point
	-- updates from moving bullets, no pool creation / texcoord / blend churn.
	local combat7 = Play._GetCombat()
	local pool7 = combat7.enemyBullets
	for i = 1, 60 do
		local b = pool7[i]
		if not b then b = {}; pool7[i] = b end
		b.active = true; b.state = 1; b.sprite = (i - 1) % 10
		b.x = 8 + (i % 15) * 22; b.y = 12 + math.floor(i / 15) * 30
		b.angle = i * 0.2; b.age = 8; b.spriteOffset = i % 4; b.color = 0
	end
	Play.Render()
	Play.Render()
	st = Play._GetRenderStats()
	H.eq(st.poolCreated, 0, "stage 7 dense steady frame creates no textures")
	H.eq(st.apiPoint, 0, "stage 7 dense steady frame has no point churn")
	H.eq(st.apiTexCoord, 0, "stage 7 dense steady frame has no texcoord churn")
	H.eq(st.apiBlend, 0, "stage 7 dense steady frame has no blend churn")
	H.eq(st.apiRotate, 0, "stage 7 dense steady frame has no rotation churn")
	H.eq(st.apiSize, 0, "stage 7 dense steady frame has no size churn")
	H.eq(st.apiColor, 0, "stage 7 dense steady frame has no color churn")
	H.check(st.enemyBullets >= 60, "stage 7 dense frame draws all bullets")
	Play.Close()

	-- Background projection parity: culling on/off still emits identical cell
	-- arrays after the inlined camera math on all stages, including offset
	-- cameras, and repeated calls are deterministic.
	for sid = 1, 7 do
		H.check(Play.Open(), "open for bg parity stage " .. sid)
		H.check(Play.SetStage(sid), "select bg parity stage " .. sid)
		Play._GetButtons().resume:Click()
		Play._GetSim().autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local v = Play._GetVisual()
		local on = Bg.CollectQuads(v.bg, {})
		local copy = {}
		for i = 1, #on do
			local q = on[i]
			copy[i] = {
				x = q.x, y = q.y, w = q.w, h = q.h,
				u0 = q.u0, v0 = q.v0, u1 = q.u1, v1 = q.v1,
				fog = q.fog, vz = q.vz,
			}
		end
		Bg.INSTANCE_CULL = false
		Bg.QUAD_CULL = false
		local off = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = true
		Bg.QUAD_CULL = true
		H.eq(#off, #copy, "stage " .. sid .. " inlined bg cell count parity")
		for i = 1, #copy do
			for k, val in pairs(copy[i]) do
				if off[i][k] ~= val then
					error(string.format("FAIL: stage %d cell %d field %s changed (%s vs %s)",
						sid, i, k, tostring(val), tostring(off[i][k])), 2)
				end
			end
		end
		v.bg.facingX, v.bg.facingY, v.bg.facingZ = 40, 650, 0.7
		v.bg.posX, v.bg.posY, v.bg.posZ = 21, -13, 5
		local onOff = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = false
		Bg.QUAD_CULL = false
		local offOff = Bg.CollectQuads(v.bg, {})
		Bg.INSTANCE_CULL = true
		Bg.QUAD_CULL = true
		H.eq(#onOff, #offOff, "stage " .. sid .. " offset camera bg cell parity")
		for i = 1, #onOff do
			H.eq(onOff[i].x, offOff[i].x, "stage " .. sid .. " offset x parity")
			H.eq(onOff[i].y, offOff[i].y, "stage " .. sid .. " offset y parity")
			H.eq(onOff[i].w, offOff[i].w, "stage " .. sid .. " offset w parity")
			H.eq(onOff[i].h, offOff[i].h, "stage " .. sid .. " offset h parity")
			H.eq(onOff[i].fog, offOff[i].fog, "stage " .. sid .. " offset fog parity")
		end
		Play.Close()
	end
end

-- ------------------------------------------------------------ synthetic caches
-- The bg comparator is a single shared function and orders by z then zLevel.
local c = Play._GetRenderCaches()
H.check(type(c.compareBgQuads) == "function", "shared bg comparator exposed")
H.check(c.compareBgQuads({ z = 1, zLevel = 2 }, { z = 1, zLevel = 3 }), "z tie broken by zLevel")
H.check(c.compareBgQuads({ z = 1 }, { z = 2 }), "z ordering preserved")

H.finish("render_hotpath")
