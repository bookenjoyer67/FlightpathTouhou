-- 0.52.0 render performance slice: reused render-stats table + batched draw
-- call counter, pre-resolved bullet/item template sprite-info & pool cache,
-- fast texture property guards (_fastInfo/_fastTint), cached in-plane rotated
-- background quad statics, flat-yaw camera transform, inline min/max emit,
-- and guarded steady hitbox SetPoint.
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

if hasPack then
	Play.SetExtraUnlocked(true)
	H.check(Play.Open(), "play window opens")
	H.check(Play.SetStage(1), "select stage 1")
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	Play.Render()
	local combat = Play._GetCombat()
	local st1 = Play._GetRenderStats()
	H.check(st1 ~= nil, "render stats after a gameplay frame")
	Play.Render()
	local st2 = Play._GetRenderStats()
	H.eq(st2, st1, "render stats table reused across frames")
	H.eq(st2.enemyBullets, 0, "reused stats table reports zero bullets")
	st2.bombSprites = 123
	Play.Render()
	H.eq(Play._GetRenderStats().bombSprites, nil, "optional render stat cleared when absent")

	-- Batched draw-call counter: one reset perf window = one frame's drawCalls.
	Play.ResetPerf()
	Play.Render()
	local perf = Play._GetPerfMetrics()
	local stDraw = Play._GetRenderStats()
	H.check((stDraw.drawCalls or 0) > 0, "frame draws with batched counter")
	H.eq(perf.drawCalls, stDraw.drawCalls, "perf.drawCalls matches batched frame drawCalls")

	-- Dense bullet/item scene: template pool + sprite-info caches, fast
	-- property guards, info update on sprite change, item alpha transitions.
	combat.items = {}
	local pool = combat.enemyBullets
	for i = 1, 160 do
		local b = pool[i]
		if not b then b = {}; pool[i] = b end
		b.active = true
		b.state = 1
		b.sprite = (i - 1) % 10
		b.x = 10 + (i % 20) * 18
		b.y = 12 + (math.floor((i - 1) / 20) % 8) * 40
		b.angle = i * 0.13
		b.age = 10
		b.spriteOffset = i % 4
		b.color = 0
	end
	for i = 1, 30 do
		combat:spawnItem(12 + (i % 10) * 34, 16 + (math.floor(i / 10) % 4) * 70, i % 7, 0)
	end
	Play.Render()
	local stDense = Play._GetRenderStats()
	H.check((stDense.enemyBullets or 0) >= 160, "dense frame counts enemy bullets")
	H.check((stDense.items or 0) >= 30, "dense frame counts items")
	local v = Play._GetVisual()
	local tpl = v.templates[0]
	local pools = Play._GetTexturePools()
	H.check(tpl.pool ~= nil, "template caches its resolved sheet pool")
	H.eq(tpl.pool, pools["bullet:" .. tpl.fileKey], "template pool is the sheet pool")
	H.eq(tpl.pool.epoch, Play._GetRenderCaches().sheetEpoch, "template pool epoch current")
	H.check(tpl.infos ~= nil and next(tpl.infos) ~= nil, "template sprite-info cache populated")
	local bulletPool = pools["bullet:bullets"]
	local fastCount = 0
	for i = 1, bulletPool.shown do
		local tex = bulletPool.items[i]
		if tex and tex._fastInfo then
			fastCount = fastCount + 1
			H.eq(tex._w, tex._fastInfo.w, "fast info proves width")
			H.eq(tex._h, tex._fastInfo.h, "fast info proves height")
			H.eq(tex._u0, tex._fastInfo.u0, "fast info proves u0")
			H.eq(tex._u1, tex._fastInfo.u1, "fast info proves u1")
			H.eq(tex._v0, tex._fastInfo.v0, "fast info proves v0")
			H.eq(tex._v1, tex._fastInfo.v1, "fast info proves v1")
		end
	end
	H.check(fastCount > 0, "fast bullet/item textures carry _fastInfo")
	Play.Render()
	local stSteady = Play._GetRenderStats()
	H.eq(stSteady.apiPoint, 0, "dense steady frame no point churn")
	H.eq(stSteady.apiSize, 0, "dense steady frame no size churn")
	H.eq(stSteady.apiTexCoord, 0, "dense steady frame no texcoord churn")
	H.eq(stSteady.apiColor, 0, "dense steady frame no color churn")
	H.eq(stSteady.apiBlend, 0, "dense steady frame no blend churn")
	H.eq(stSteady.apiRotate, 0, "dense steady frame no rotation churn")
	H.eq(stSteady.apiShow, 0, "dense steady frame no show churn")
	H.eq(stSteady.apiHide, 0, "dense steady frame no hide churn")

	-- Single item at pool slot 1: sprite change updates _fastInfo + UV/size,
	-- and the off-screen indicator alpha transitions update _fastTint/color.
	for i = 1, #pool do
		if pool[i] then pool[i].active = false end
	end
	for i = 1, #combat.items do combat.items[i].active = false end
	combat.items = {}
	local item = combat:spawnItem(50, 100, 0, 0)
	Play.Render()
	local tex1 = bulletPool.items[1]
	H.check(tex1 ~= nil and tex1._fastInfo ~= nil, "item uses fast info path at slot 1")
	local oldInfo = tex1._fastInfo
	H.eq(tex1._w, oldInfo.w, "item width matches info")
	H.eq(tex1._cr, 1, "item color guard white")
	H.eq(tex1._ca, 1, "item alpha one on screen")
	item.type = 5
	Play.Render()
	H.check(tex1._fastInfo ~= nil and tex1._fastInfo ~= oldInfo,
		"fast info pointer updates when sprite changes")
	H.eq(tex1._w, tex1._fastInfo.w, "changed sprite width applied")
	H.eq(tex1._u0, tex1._fastInfo.u0, "changed sprite UV applied")
	item.y = -40
	Play.Render()
	local stInd = Play._GetRenderStats()
	H.check(tex1._fastTint ~= nil and tex1._fastTint < 1, "indicator alpha cached in _fastTint")
	H.eq(tex1._ca, tex1._fastTint, "indicator vertex alpha matches cache")
	H.check((stInd.apiColor or 0) >= 1, "indicator alpha change counted as color update")
	item.y = 100
	Play.Render()
	H.eq(tex1._fastTint, 1, "on-screen item alpha restores _fastTint")
	H.eq(tex1._ca, 1, "on-screen item vertex alpha restored")

	-- Steady dense frame now allocates no Lua tables/strings (alloc churn was
	-- 3,008 B/frame before the reused stats table + batched counters/guard).
	for i = 1, 160 do
		local b = pool[i]
		if b then b.active = true end
	end
	for _ = 1, 3 do Play.Render() end
	collectgarbage("collect")
	collectgarbage("stop")
	local m0 = collectgarbage("count")
	for _ = 1, 20 do Play.Render() end
	local m1 = collectgarbage("count")
	collectgarbage("restart")
	collectgarbage("collect")
	local perFrame = (m1 - m0) * 1024 / 20
	H.check(perFrame < 1024, "steady dense frame allocates < 1 KB/frame, got " .. string.format("%.0f B", perFrame))

	-- Stage 5/7 background: in-plane rotated quads carry precomputed axis
	-- bounds/UV corner statics and repeated collects stay deterministic.
	Play.Close()
	H.check(Play.Open() and Play.SetStage(5), "reopen for stage 5 background statics")
	Play._GetButtons().resume:Click()
	local s5 = Play._GetSim()
	s5.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	Play.Render()
	local bg = Play._GetVisual().bg
	local sawRotAxis = false
	for _, obj in ipairs(bg.objects) do
		local statics = obj._statics
		if statics then
			for _, s in ipairs(statics) do
				if s.rotAxis then
					sawRotAxis = true
					H.check(s.rotMinX <= s.rotMaxX and s.rotMinY <= s.rotMaxY,
						"cached rotated quad bounds ordered")
					H.check(s.rotU00 ~= nil and s.rotV00 ~= nil and s.rotU10 ~= nil and s.rotV11 ~= nil,
						"cached rotated quad UV corners present")
				end
			end
		end
	end
	H.check(sawRotAxis, "stage 5 pillar quads use cached rotated axis-aligned statics")
	local cellsA = Bg.CollectQuads(bg, {})
	local countA = #cellsA
	local sample = {}
	for i = 1, math.min(12, countA) do
		local q = cellsA[i]
		sample[i] = string.format("%.9g,%.9g,%.9g,%.9g,%.9g,%.9g|%s", q.x, q.y, q.w, q.h, q.u0, q.v0, tostring(q.blendAdd))
	end
	local statsA = { Bg.lastStats.cells, Bg.lastStats.culled, Bg.lastStats.instancesCulled }
	local cellsB = Bg.CollectQuads(bg, {})
	H.eq(#cellsB, countA, "stage 5 repeated collect cell count stable")
	for i = 1, #sample do
		local q = cellsB[i]
		H.eq(string.format("%.9g,%.9g,%.9g,%.9g,%.9g,%.9g|%s", q.x, q.y, q.w, q.h, q.u0, q.v0, tostring(q.blendAdd)),
			sample[i], "stage 5 repeated collect cell " .. i .. " identical")
	end
	H.eq(Bg.lastStats.cells, statsA[1], "bg cell stat stable")
	H.eq(Bg.lastStats.culled, statsA[2], "bg culled stat stable")
	H.eq(Bg.lastStats.instancesCulled, statsA[3], "bg instance-cull stat stable")
	Play.Close()
end

print("ALL OK: render_slice4")
