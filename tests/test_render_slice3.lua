-- 0.51.0 render performance slice: background cell run sort + inlined bg cell
-- draw/fog path, cached per-object background quad statics/bounds, single-
-- column strip streaming and grid-vertex projection reuse, zero per-cell
-- clip/closure table allocations.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

-- ------------------------------------------------------------ run-based bg sort
local function cells(spec)
	local out = {}
	for i, s in ipairs(spec) do
		out[i] = { id = i, z = s[1], zLevel = s[2] or 0 }
	end
	return out
end
local function sortedByComparator(list)
	for i = 2, #list do
		local a, b = list[i - 1], list[i]
		if b.z < a.z or (b.z == a.z and (b.zLevel or 0) < (a.zLevel or 0)) then
			return false
		end
	end
	return true
end
local function ids(list)
	local t = {}
	for i = 1, #list do t[i] = tostring(list[i].id) end
	return table.concat(t, ",")
end

-- Unsorted equal-z runs (like layered bg objects): runs are reordered while
-- preserving every cell and within-run order.
local q = cells({ { -110, 0 }, { -110, 0 }, { -110, 0 }, { -120, 1 }, { -120, 1 },
	{ -160, 2 }, { -160, 2 }, { -110, 0 }, { -110, 0 }, { -230, 2 } })
local same = Play._GetRenderCaches().sortBackgroundCells(q)
H.check(same == q, "sortBackgroundCells returns the same array")
H.check(sortedByComparator(q), "background cells sorted by z then zLevel")
H.eq(#q, 10, "sort keeps every cell")
H.eq(q[1].z, -230, "lowest z first")
H.eq(q[2].z, -160, "equal-z run kept contiguous")
H.eq(q[3].z, -160, "equal-z run kept contiguous end")
H.eq(q[4].z, -120, "next zLevel/z group")
H.eq(q[5].z, -120, "next zLevel/z group end")
H.eq(q[6].z, -110, "higher z group after")
-- Stable within equal-key runs: original ids of the first -110 run stay ordered.
local idx110 = {}
for i = 1, #q do if q[i].z == -110 then idx110[#idx110 + 1] = q[i].id end end
H.eq(table.concat(idx110, ","), "1,2,3,8,9", "equal-key run order preserved")
-- Already sorted input is left untouched (same object order).
local before = ids(q)
Play._GetRenderCaches().sortBackgroundCells(q)
H.eq(ids(q), before, "already-sorted cell order unchanged")
-- Empty/single arrays are harmless.
H.eq(#Play._GetRenderCaches().sortBackgroundCells({}), 0, "empty cell list")
local one = cells({ { 5, 0 } })
Play._GetRenderCaches().sortBackgroundCells(one)
H.eq(one[1].id, 1, "single cell unchanged")

-- ------------------------------------------------------------ synthetic bg cache
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 } },
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(3, OP.SET_SCALE, 2, 2), ins(6, OP.EXIT_HIDE) },
	},
} } } })
local function makeStd(script, scriptId)
	return {
		objectList = { {
			id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 },
			quads = { { type = 0, anmScript = scriptId or 1, pos = { 192, 224, 0 }, size = { 0, 0 } } },
		} },
		instances = { { id = 0, pos = { 0, 0, 0 } } },
		script = script or {},
	}
end
local bg = Bg.New(makeStd({}, 1))
local out = Bg.CollectQuads(bg, {})
H.eq(#out, 1, "static synthetic quad emits one cell")
H.near(out[1].w, 16, 1e-4, "static quad width")
local obj = bg.objects[1]
H.eq(obj._staticsDirty, false, "static quad statics clean after collect")
H.eq(obj._geomDirty, false, "static quad bounds clean after collect")
local statics1 = obj._statics
H.check(statics1 and statics1[1] ~= nil, "quad statics prepared")
-- Sentinel proves the steady collect reuses cached statics without re-running
-- prepareObjectQuads; marking dirty forces a rebuild.
statics1[1].r = 0.123
out = Bg.CollectQuads(bg, {})
H.near(out[1].r, 0.123, 1e-9, "steady collect reuses cached quad statics")
H.eq(obj._statics, statics1, "statics table identity stable")
obj._staticsDirty = true
out = Bg.CollectQuads(bg, {})
H.near(out[1].r, 1, 1e-9, "dirty statics recomputed from vm colour")
H.eq(obj._statics[1], statics1[1], "static entry table still reused on rebuild")

-- Animated VM: Bg.Step marks object dirty and updated scale changes emitted size.
local animStd = makeStd({ { frame = 0, op = 2, args = { 0, 0, 1 } } }, 2)
local abg = Bg.New(animStd)
local aout = Bg.CollectQuads(abg, {})
local aobj = abg.objects[1]
H.near(aout[1].w, 16, 1e-4, "animated quad starts at scale 1")
H.eq(aobj._staticsDirty, false, "animated quad statics clean after collect")
H.check(aobj._statics[1] ~= nil, "animated statics prepared")
Bg.Step(abg)
H.eq(aobj._staticsDirty, true, "Bg.Step marks stepped quad statics dirty")
H.eq(aobj._geomDirty, true, "Bg.Step marks stepped quad bounds dirty")
Bg.CollectQuads(abg, {})
Bg.Step(abg)
Bg.Step(abg)
aout = Bg.CollectQuads(abg, {})
H.near(aout[1].w, 32, 1e-4, "step-applied scale updates emitted cell after dirty rebuild")
H.near(aout[1].h, 32, 1e-4, "step-applied scale updates emitted height")

-- Near-plane clipping path reuses scratch arrays and returns finite clipped bbox.
local nbg = Bg.New(makeStd({ { frame = 0, op = 2, args = { 0, 700, 0.65 } } }, 1))
-- Big quad positioned straddling the near plane via camera z offset.
nbg.objects[1].quads[1].quad = { type = 0, anmScript = 1, pos = { 192, -4000, 0 }, size = { 400, 400 } }
nbg.objects[1]._staticsDirty = true
nbg.objects[1]._geomDirty = true
Bg.Step(nbg)
local nq = Bg.CollectQuads(nbg, {})
for i = 1, #nq do
	H.check(nq[i].x == nq[i].x and nq[i].y == nq[i].y, "clipped/grid cell finite")
	H.check(nq[i].w > 0 and nq[i].h > 0, "clipped/grid cell positive size")
end

-- ------------------------------------------------------------ real pack render
if hasPack then
	Play.SetExtraUnlocked(true)
	for sid = 1, 7 do
		H.check(Play.Open(), "open for stage " .. sid)
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 30 do env.step(1 / 60) end
		Play.Render()
		local c1 = Play._GetRenderCaches()
		local scratch1 = c1.bgSortScratch
		H.check(scratch1 ~= nil, "stage " .. sid .. " bg sort scratch created by render")
		local v = Play._GetVisual()
		H.check(#v.bgQuads > 0, "stage " .. sid .. " has emitted bg cells")
		H.check(sortedByComparator(v.bgQuads), "stage " .. sid .. " rendered bg cells sorted by z/zLevel")
		local objs = v.bg.objects
		local dirtyBefore, cleanCount = {}, 0
		for oi = 1, #objs do
			if #objs[oi].quads > 0 then
				H.eq(objs[oi]._geomDirty, false,
					"stage " .. sid .. " obj " .. oi .. " bounds clean after steady render")
				dirtyBefore[oi] = objs[oi]._staticsDirty
				if not objs[oi]._staticsDirty then cleanCount = cleanCount + 1 end
			end
		end
		H.check(cleanCount > 0, "stage " .. sid .. " at least one object statics clean after render")
		-- Steady frame reuses the same scratch tables and reports zero API churn.
		Play.Render()
		for oi = 1, #objs do
			if dirtyBefore[oi] ~= nil then
				H.eq(objs[oi]._staticsDirty, dirtyBefore[oi],
					"stage " .. sid .. " obj " .. oi .. " dirty state stable across steady render")
			end
		end
		local c2 = Play._GetRenderCaches()
		H.eq(c2.bgSortScratch, scratch1, "stage " .. sid .. " sort scratch table reused steadily")
		local st = Play._GetRenderStats()
		H.eq(st.apiPoint, 0, "stage " .. sid .. " steady no point churn")
		H.eq(st.apiSize, 0, "stage " .. sid .. " steady no size churn")
		H.eq(st.apiTexCoord, 0, "stage " .. sid .. " steady no texcoord churn")
		H.eq(st.apiColor, 0, "stage " .. sid .. " steady no color churn")
		H.eq(st.apiBlend, 0, "stage " .. sid .. " steady no blend churn")
		H.eq(st.apiRotate, 0, "stage " .. sid .. " steady no rotation churn")
		H.eq(st.poolCreated, 0, "stage " .. sid .. " steady no pool creation")
		H.check((st.bgDrawn or 0) > 0, "stage " .. sid .. " draws bg cells")
		H.eq(st.bgDrawn, #v.bgQuads, "stage " .. sid .. " bgDrawn matches emitted cells")
		Play.Close()
		local cc = Play._GetRenderCaches()
		H.eq(cc.bgSortScratch, nil, "stage " .. sid .. " close releases sort scratch")
	end
else
	H.check(type(Play._GetRenderCaches().sortBackgroundCells) == "function", "sortBackgroundCells exposed")
end

print("ALL OK: render_slice3")
