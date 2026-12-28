-- 0.54.0 real-client bug regression: full-power ReimuA player bullets share
-- the entity:player pool with the player and options. The old 16-texture pool
-- cap silently dropped every draw past slot 16; because bullets are drawn
-- oldest-first, only distant old bullets were visible while the newest shots
-- near the character vanished ("bullets are much farther from my character").
-- Also covers exact render-quad position/size/UV/rotation parity for enemy
-- bullets, items, player shots, lasers and effects in dense Stage 1 / Stage 7
-- Extra frames, pool reuse and the auto-scaled window transform.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: render_bullet_positions (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00002 })
local M, T, Play, Anm = env.M, env.T, env.T.Play, env.T.Anm
H.eq(T.VERSION, "0.100.0", "addon version")

local PF_X, PF_Y = 32, 16
local EPS = 1e-4

local function near(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or EPS)
end

local function spriteUV(f, sp)
	local texW = f.width or 256
	local texH = f.height or 256
	local rx, ry = sp.x % texW, sp.y % texH
	local u0, u1 = rx / texW, (rx + sp.w) / texW
	local v0, v1 = ry / texH, (ry + sp.h) / texH
	if u1 > 1 and sp.w <= texW then u1 = 1 end
	if v1 > 1 and sp.h <= texH then v1 = 1 end
	return u0, v0, u1, v1
end

-- Expected quad descriptor for drawVM(): wx/wy are playfield logical coords.
local function vmDesc(vm, wx, wy, opts)
	if not vm or not vm.visible or not vm.sprite or not vm.spriteFile then return nil end
	opts = opts or {}
	local sp = vm.sprite
	local f = vm.file or Anm.GetFile(vm.spriteFile)
	if not f then return nil end
	local sx = vm.scaleX * (opts.scaleX or 1)
	local sy = vm.scaleY * (opts.scaleY or 1)
	local aw, ah = math.abs(sp.w * sx), math.abs(sp.h * sy)
	if aw <= 0.01 or ah <= 0.01 then return nil end
	local px = wx + (opts.offsetX or 0)
	local py = wy + (opts.offsetY or 0)
	local left, top
	if vm.anchorLeft then left = px + math.min(0, sp.w * sx) else left = px - aw / 2 end
	if vm.anchorTop then top = py + math.min(0, sp.h * sy) else top = py - ah / 2 end
	local u0, v0, u1, v1 = spriteUV(f, sp)
	if sx < 0 then u0, u1 = u1, u0 end
	if sy < 0 then v0, v1 = v1, v0 end
	local r, g, b = vm.r / 255, vm.g / 255, vm.b / 255
	local a = (vm.a / 255) * (opts.alpha or 1)
	if opts.flash then
		r, g, b = 1, 1, 1
		if a < 0.85 then a = 0.85 end
	end
	if a <= 0.001 then return nil end
	local rot = vm.rotationZ
	if opts.rot ~= nil then rot = opts.rot end
	local add = opts.add
	if add == nil then add = vm.blendAdd end
	return {
		px = PF_X + left, py = PF_Y + top, w = aw, h = ah,
		u0 = u0, v0 = v0, u1 = u1, v1 = v1,
		r = r, g = g, b = b, a = a, rot = rot,
		blend = add and "ADD" or "BLEND",
	}
end

local function fastDesc(info, cx, cy, rot, add, alpha)
	alpha = alpha or 1
	if alpha <= 0 then return nil end
	rot = rot or 0
	return {
		px = PF_X + (cx - info.hw), py = PF_Y + (cy - info.hh),
		w = info.w, h = info.h,
		u0 = info.u0, v0 = info.v0, u1 = info.u1, v1 = info.v1,
		r = 1, g = 1, b = 1, a = alpha, rot = -rot,
		blend = add and "ADD" or "BLEND",
	}
end

local function poolShown(pool)
	local out = {}
	if not pool then return out end
	for i = 1, #pool.items do
		local t = pool.items[i]
		if t and t._shown then out[#out + 1] = t end
	end
	return out
end

local function texMatches(t, e)
	return near(t._px or 0, e.px) and near(t._py or 0, e.py)
		and near(t._w or 0, e.w) and near(t._h or 0, e.h)
		and near(t._u0 or 0, e.u0, 1e-6) and near(t._v0 or 0, e.v0, 1e-6)
		and near(t._u1 or 0, e.u1, 1e-6) and near(t._v1 or 0, e.v1, 1e-6)
		and near(t._cr or 1, e.r) and near(t._cg or 1, e.g)
		and near(t._cb or 1, e.b) and near(t._ca or 1, e.a)
		and near(t._rot or 0, e.rot)
		and (t._wantBlend or "BLEND") == e.blend
end

local function matchExpected(pool, expected, label, exactPoolCount)
	local shown = poolShown(pool)
	if exactPoolCount then
		H.eq(#shown, #expected, label .. ": shown texture count")
	end
	local matched = {}
	local count = 0
	for i = 1, #expected do
		local e = expected[i]
		local found = false
		for j = 1, #shown do
			if not matched[j] and texMatches(shown[j], e) then
				matched[j] = true
				found = true
				count = count + 1
				break
			end
		end
		if not found then
			error(string.format("FAIL: %s: missing rendered quad #%d at logical center (%.3f, %.3f) size %.2fx%.2f rot %.4f blend %s",
				label, i, e.px + e.w / 2 - PF_X, e.py + e.h / 2 - PF_Y, e.w, e.h, e.rot, e.blend), 2)
		end
	end
	return count, shown
end

local function laserBase(v, spriteIdx)
	local got = v.laserSprites[spriteIdx]
	if got == nil then
		local vm = Anm.NewVM("bullets", 9 + math.floor(spriteIdx or 0))
		got = vm.spriteId or 146
		v.laserSprites[spriteIdx] = got
	end
	return got
end

local BULLET_OFF16 = { 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 0 }

local function startStage(stageId, shotName, difficulty)
	Play.SetExtraUnlocked(true)
	if shotName then Play.SetShotName(shotName) end
	if difficulty then Play.SetDifficulty(difficulty) end
	H.check(Play.Open(), "open play window")
	H.check(Play.SetStage(stageId), "select stage " .. stageId)
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	return sim, Play._GetCombat(), Play._GetFrame()
end

-- ---------------------------------------------------------------- ReimuA shot cap
do
	local sim, combat, frame = startStage(7, "ReimuA", "Normal")
	for _ = 1, 12 do env.step(1 / 60) end
	H.near(sim.player.x, 192, 1e-3, "Stage 7 player start x")
	H.near(sim.player.y, 384, 1e-3, "Stage 7 player start y")
	env.keyDown(frame, "Z")
	for _ = 1, 34 do env.step(1 / 60) end
	Play.Render()
	local visual = Play._GetVisual()
	local st = Play._GetRenderStats()
	local active = {}
	for i = 1, #combat.playerBullets do
		local b = combat.playerBullets[i]
		if b.active and b.state ~= "collided" then active[#active + 1] = b end
	end
	H.check(#active > 16, "ReimuA full-power held fire has >16 active player bullets (got " .. #active .. ")")
	H.eq(st.playerBullets, #active, "render stats count all active player bullets")
	H.eq(st.poolCapped or 0, 0, "ReimuA shots render without pool capping")
	local expected = {}
	for _, b in ipairs(active) do
		local entry = visual.playerBulletVMs[b]
		H.check(entry and entry.vm, "player bullet VM exists")
		local d = vmDesc(entry.vm, b.x, b.y, nil)
		H.check(d ~= nil, "player bullet quad expected")
		-- Quad center must be the simulation bullet position in the playfield.
		H.near(d.px + d.w / 2 - PF_X, b.x, 1e-6, "bullet quad center x matches sim x")
		H.near(d.py + d.h / 2 - PF_Y, b.y, 1e-6, "bullet quad center y matches sim y")
		expected[#expected + 1] = d
	end
	-- The newest bullet (nearest the character) must be drawn too.
	local newest = active[#active]
	local newestEntry = visual.playerBulletVMs[newest]
	local newestDesc = vmDesc(newestEntry.vm, newest.x, newest.y, nil)
	local entityPool = Play._GetTexturePools()["entity:player"]
	H.check(entityPool ~= nil, "entity:player pool exists")
	local matched, shown = matchExpected(entityPool, expected, "ReimuA player bullets", false)
	H.eq(matched, #expected, "every ReimuA player bullet has a rendered quad")
	-- Player + two options + every bullet share the same pool.
	local extra = 0
	if not sim.player.gameOver then extra = extra + 1 end
	local pl = sim.player
	if pl.optionState ~= combat.OPTION_HIDDEN
		and (pl.state == combat.PLAYER_STATE_ALIVE or pl.state == combat.PLAYER_STATE_INVULNERABLE) then
		extra = extra + 2
	end
	H.eq(#shown, extra + #active, "shown entity:player textures = player + options + all bullets")
	local foundNewest = false
	for j = 1, #shown do
		if texMatches(shown[j], newestDesc) then foundNewest = true end
	end
	H.check(foundNewest, "newest bullet near the character is rendered, not culled")
	env.keyUp(frame, "Z")
	Play.Close()
end

-- -------------------------------------------------- all shot types, both stages
do
	local shots = { "ReimuA", "ReimuB", "MarisaA", "MarisaB" }
	for si = 1, #shots do
		for _, stageId in ipairs({ 1, 7 }) do
			local sim, combat, frame = startStage(stageId, shots[si], stageId == 7 and "Normal" or "Normal")
			sim.power = 128
			sim.playerPower = 128
			env.keyDown(frame, "Z")
			for _ = 1, 30 do env.step(1 / 60) end
			Play.Render()
			local visual = Play._GetVisual()
			local st = Play._GetRenderStats()
			local active = {}
			for i = 1, #combat.playerBullets do
				local b = combat.playerBullets[i]
				if b.active and b.state ~= "collided" then active[#active + 1] = b end
			end
			H.eq(st.playerBullets, #active, shots[si] .. " stage " .. stageId .. " stats bullets")
			H.eq(st.poolCapped or 0, 0, shots[si] .. " stage " .. stageId .. " no pool cap")
			local sheet = sim.character == 1 and "player_marisa" or "player"
			local pool = Play._GetTexturePools()["entity:" .. sheet]
			local expected = {}
			for _, b in ipairs(active) do
				local entry = visual.playerBulletVMs[b]
				H.check(entry and entry.vm, shots[si] .. " VM exists")
				local d = vmDesc(entry.vm, b.x, b.y, nil)
				if d then expected[#expected + 1] = d end
			end
			matchExpected(pool, expected, shots[si] .. " stage " .. stageId .. " shots", false)
			env.keyUp(frame, "Z")
			Play.Close()
		end
	end
end

-- --------------------------------------------------- dense Stage 1 / 7 Extra frames
local function configureDenseScene(sim, combat, visual)
	local EB = combat.enemyBullets
	for i = 1, #EB do if EB[i] then EB[i].active = false end end
	for i = 1, 400 do
		local b = EB[i]
		if not b then b = {}; EB[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 8 + ((i - 1) % 25) * 15.2
		b.y = 8 + (math.floor((i - 1) / 25) % 25) * 17.4
		b.angle = i * 0.11
		b.age = 10
		b.spriteOffset = 0
		b.color = 0
	end
	for i = 1, #combat.itemSlots do
		local it = combat.itemSlots[i]
		if it then it.active = false end
	end
	combat.items = {}
	for i = 1, 80 do
		combat:spawnItem(12 + (i % 20) * 18, 12 + (math.floor(i / 20) % 4) * 40, i % 7, 0)
	end
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l then l.inUse = false end
	end
	for i = 1, 8 do
		local l = combat.lasers[i]
		l.props = nil
		l.pos = { x = 30 + (i - 1) * 44, y = 24 }
		l.angle = (i - 1) * 0.37
		l.speed = 10
		l.startOffset = (i % 2 == 0) and 24 or 0
		l.endOffset = 360
		l.startLength = 360
		l.width = 18 + i
		l.startTime = 30
		l.duration = 300
		l.endTime = 30
		l.timer = 10 + i
		l.state = 1
		l.flags = 0
		l.color = (i - 1) % 4
		l.sprite = i % 4
		l.active = true
		l.inUse = true
	end
	local fxScripts = { 3, 4, 5, 9, 10, 15, 18, 19 }
	visual.fx = {}
	visual.orbits = {}
	for i = 1, 40 do
		local vm = Anm.NewVM("bullet_fx", fxScripts[(i - 1) % #fxScripts + 1])
		vm.visible = true
		visual.fx[i] = {
			kind = (fxScripts[(i - 1) % #fxScripts + 1] == 19) and 19 or 4,
			vm = vm, timer = 0, initialized = true,
			pos1x = 20 + (i % 10) * 34, pos1y = 24 + math.floor(i / 10) * 60,
		}
	end
end

local function denseExpected(sim, combat, visual)
	local caches = Play._GetRenderCaches()
	local lookup = caches.spriteLookup
	local expected = {
		["bullet:bullets"] = {},
		["bullet:bullet_fx"] = {},
		["fx:bullet_fx"] = {},
	}
	local bulletFile = Anm.GetFile("bullets")
	-- Enemy bullets state 1 (fast path).
	for i = 1, #combat.enemyBullets do
		local b = combat.enemyBullets[i]
		if b and b.active and b.state == 1
			and b.x > -64 and b.x < 384 + 64 and b.y > -64 and b.y < 448 + 64 then
			local tpl = visual.templates[b.sprite] or visual.templates[0]
			local f = tpl.file or Anm.GetFile(tpl.fileKey)
			local sprites = tpl.sprites or f.sprites
			local color = b.spriteOffset
			if color == nil then color = b.color or 0 end
			if color % 1 ~= 0 then color = math.floor(color) end
			local spriteId
			if b.sprite == 7 then
				if (b.age or 0) < 5 and color > 0 and sprites[tpl.baseSprite + color] then
					spriteId = tpl.baseSprite + color
				else
					spriteId = tpl.baseSprite + math.floor(((b.age or 0) % 20) / 5)
				end
			else
				spriteId = tpl.baseSprite + color
				if not sprites[spriteId] then spriteId = tpl.baseSprite end
			end
			local info = lookup(f, spriteId)
			local rot = 0
			if tpl.autoRotate ~= 0 then rot = math.pi / 2 - (b.angle or 0) end
			local d = fastDesc(info, b.x, b.y, rot, false, 1)
			expected["bullet:" .. tpl.fileKey][#expected["bullet:" .. tpl.fileKey] + 1] = d
		end
	end
	-- Items (same bullets pool, fast path).
	for i = 1, #combat.items do
		local it = combat.items[i]
		if it.active and it.type and it.type >= 0 then
			local y = it.y
			local spriteId = it.type
			if y < -8 then
				y = 8
				spriteId = 7 + it.type
			end
			if it.x > -32 and it.x < 384 + 32 and y > -32 and y < 448 + 32 then
				local info = lookup(bulletFile, spriteId)
				if info then
					expected["bullet:bullets"][#expected["bullet:bullets"] + 1] =
						fastDesc(info, it.x, y, 0, false, 1)
				end
			end
		end
	end
	-- Lasers (slow drawSprite path).
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l and l.inUse then
			local base = laserBase(visual, l.sprite)
			local color = math.floor(tonumber(l.color) or 0)
			local spriteId = base + color
			if not bulletFile.sprites[spriteId] then spriteId = base end
			local sp = bulletFile.sprites[spriteId]
			local info = lookup(bulletFile, spriteId)
			local length = (l.endOffset or 0) - (l.startOffset or 0)
			if sp and length > 0 and l.width and l.width > 0 then
				local visWidth = l.width
				local ca, sa = math.cos(l.angle or 0), math.sin(l.angle or 0)
				local midOff = ((l.startOffset or 0) + (l.endOffset or 0)) / 2
				local cx, cy = l.pos.x + ca * midOff, l.pos.y + sa * midOff
				local sx, sy = visWidth / info.w, length / info.h
				local aw, ah = math.abs(info.w * sx), math.abs(info.h * sy)
				expected["bullet:bullets"][#expected["bullet:bullets"] + 1] = {
					px = PF_X + cx - aw / 2, py = PF_Y + cy - ah / 2, w = aw, h = ah,
					u0 = info.u0, v0 = info.v0, u1 = info.u1, v1 = info.v1,
					r = 1, g = 1, b = 1, a = 1, rot = math.pi / 2 - (l.angle or 0),
					blend = "ADD",
				}
				if (l.startOffset or 0) < 16 or (l.speed or 0) == 0 then
					local off = BULLET_OFF16[(color % 16) + 1] or 0
					local orbId = 140 + off
					local orbInfo = lookup(bulletFile, orbId)
					local sc = ((l.width or 0) / 10) * ((16 - (l.startOffset or 0)) / 16)
					if sc < 0 then sc = (l.width or 0) / 10 end
					if sc > 0 and orbInfo then
						local ow, oh = math.abs(orbInfo.w * sc), math.abs(orbInfo.h * sc)
						local ox, oy = l.pos.x + ca * (l.startOffset or 0), l.pos.y + sa * (l.startOffset or 0)
						expected["bullet:bullets"][#expected["bullet:bullets"] + 1] = {
							px = PF_X + ox - ow / 2, py = PF_Y + oy - oh / 2, w = ow, h = oh,
							u0 = orbInfo.u0, v0 = orbInfo.v0, u1 = orbInfo.u1, v1 = orbInfo.v1,
							r = 1, g = 1, b = 1, a = 1, rot = 0, blend = "ADD",
						}
					end
				end
			end
		end
	end
	-- Effects (drawVM slow path on fx:bullet_fx).
	for i = 1, #visual.fx do
		local e = visual.fx[i]
		if not e.vm.finished then
			local d = vmDesc(e.vm, e.pos1x, e.pos1y, nil)
			if d then expected["fx:bullet_fx"][#expected["fx:bullet_fx"] + 1] = d end
		end
	end
	return expected
end

local function verifyDenseScene(label)
	Play.Render()
	local sim, combat, visual = Play._GetSim(), Play._GetCombat(), Play._GetVisual()
	local st = Play._GetRenderStats()
	H.eq(st.poolCapped or 0, 0, label .. " dense frame has no capped draws")
	local expected = denseExpected(sim, combat, visual)
	local pools = Play._GetTexturePools()
	matchExpected(pools["bullet:bullets"], expected["bullet:bullets"], label .. " bullet:bullets", true)
	matchExpected(pools["bullet:bullet_fx"], expected["bullet:bullet_fx"], label .. " bullet:bullet_fx", true)
	-- fx:bullet_fx also carries any live orbit/particle effects; compare the
	-- injected effect quads as a subset plus verify the count matches v.fx.
	matchExpected(pools["fx:bullet_fx"], expected["fx:bullet_fx"], label .. " fx:bullet_fx", false)
	local shownFx = #poolShown(pools["fx:bullet_fx"])
	H.check(shownFx >= #expected["fx:bullet_fx"], label .. " all effect sprites rendered")
	H.eq(st.enemyBullets, 400, label .. " render stats enemy bullets")
	H.eq(st.effects, 40, label .. " render stats effects")
	return sim, combat, visual
end

for _, stageId in ipairs({ 1, 7 }) do
	local sim, combat, frame = startStage(stageId, "ReimuA", "Normal")
	for _ = 1, 30 do env.step(1 / 60) end
	local visual = Play._GetVisual()
	H.check(Play._GetSim() == sim and Play._GetCombat() == combat, "dense stage " .. stageId .. " context")
	configureDenseScene(sim, combat, visual)
	verifyDenseScene("stage " .. stageId .. " dense")

	-- Pool reuse: empty the scene (hides all pooled textures), then build a
	-- different dense scene at different positions/sizes/sprites. No pooled
	-- texture may retain a stale point/size/UV/rotation/tint.
	for i = 1, #combat.enemyBullets do
		local b = combat.enemyBullets[i]
		if b then b.active = false end
	end
	for i = 1, #combat.itemSlots do
		local it = combat.itemSlots[i]
		if it then it.active = false end
	end
	combat.items = {}
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l then l.inUse = false end
	end
	visual.fx = {}
	Play.Render()
	local pools = Play._GetTexturePools()
	H.eq(#poolShown(pools["bullet:bullets"]), 0, "stage " .. stageId .. " empty frame hides bullet pool")
	H.eq(#poolShown(pools["bullet:bullet_fx"]), 0, "stage " .. stageId .. " empty frame hides bullet_fx pool")
	H.eq(#poolShown(pools["fx:bullet_fx"]), 0, "stage " .. stageId .. " empty frame hides fx pool")
	-- Rebuild with swapped sprite types/positions (different sizes and UVs).
	for i = 1, 12 do
		local b = combat.enemyBullets[i]
		if not b then b = {}; combat.enemyBullets[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i % 6) + 1
		b.x = 30 + i * 25
		b.y = 40 + i * 13
		b.angle = 0.4 + i * 0.2
		b.age = 10
		b.spriteOffset = 0
		b.color = 0
	end
	combat.items = {}
	for i = 1, 5 do
		combat:spawnItem(60 + i * 37, 70 + i * 29, (i + 2) % 7, 0)
	end
	for i = 1, 3 do
		local l = combat.lasers[i]
		l.pos = { x = 60 + i * 70, y = 110 }
		l.angle = 0.3 + i * 0.5
		l.speed = 10
		l.startOffset = 24
		l.endOffset = 180
		l.width = 14 + i
		l.state = 1
		l.flags = 0
		l.color = i
		l.sprite = i
		l.active = true
		l.inUse = true
	end
	for i = 1, 4 do
		local vm = Anm.NewVM("bullet_fx", ({ 5, 10, 15, 19 })[i])
		vm.visible = true
		visual.fx[i] = {
			kind = 4, vm = vm, timer = 0, initialized = true,
			pos1x = 50 + i * 70, pos1y = 150 + i * 45,
		}
	end
	Play.Render()
	local st2 = Play._GetRenderStats()
	H.eq(st2.poolCapped or 0, 0, "stage " .. stageId .. " reused dense frame has no capped draws")
	local expected2 = denseExpected(sim, combat, visual)
	matchExpected(pools["bullet:bullets"], expected2["bullet:bullets"], "stage " .. stageId .. " reused bullet:bullets", true)
	matchExpected(pools["bullet:bullet_fx"], expected2["bullet:bullet_fx"], "stage " .. stageId .. " reused bullet:bullet_fx", true)
	matchExpected(pools["fx:bullet_fx"], expected2["fx:bullet_fx"], "stage " .. stageId .. " reused fx:bullet_fx", true)
	H.eq(st2.enemyBullets, 12, "stage " .. stageId .. " reused stats bullets")
	H.eq(st2.effects, 4, "stage " .. stageId .. " reused stats effects")

	-- Auto-scale: resizing UIParent scales the frame uniformly; texture
	-- coordinates stay in the 640x480 logical view and still match sim coords.
	UIParent:SetSize(1920, 1080)
	Play.RefreshLayoutScale()
	H.near(Play._GetLayoutScale(), 1.8, 0.001, "stage " .. stageId .. " layout scale 1.8")
	H.near(frame.scale, 1.8, 0.001, "stage " .. stageId .. " frame scaled uniformly")
	Play.Render()
	matchExpected(pools["bullet:bullets"], expected2["bullet:bullets"], "stage " .. stageId .. " scaled bullet quads", true)
	UIParent:SetSize(1600, 900)
	Play.RefreshLayoutScale()
	H.near(Play._GetLayoutScale(), 1.5, 0.001, "stage " .. stageId .. " layout scale restored")
	Play.Close()
end

H.finish("render_bullet_positions")
