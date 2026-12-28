-- 0.38.0 F4 bright-fog blending: exact source linear-fog split into a
-- c*(1-fog) base cell plus an additive fogColor*fog*alpha solid overlay,
-- replacing the multiplicative-only tint that could not brighten toward
-- bright fog colours (Stage 3 sky, Stage 6 pink fog).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00001 })
local T = env.T
local Play, Bg = T.Play, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

-- ------------------------------------------------------------ pure math
-- No fog: base unchanged, no additive term.
do
	local br, bgc, bb, ar, ag, ab = Bg.FogBlend(0.8, 0.6, 0.4, 1, 0, 0.5, 0.5, 0.5)
	H.near(br, 0.8, 1e-9, "no fog keeps base r")
	H.near(bgc, 0.6, 1e-9, "no fog keeps base g")
	H.near(bb, 0.4, 1e-9, "no fog keeps base b")
	H.eq(ar, 0, "no fog add r zero")
	H.eq(ag, 0, "no fog add g zero")
	H.eq(ab, 0, "no fog add b zero")
end

-- Black fog: base c*(1-f), zero additive term (single multiplicative draw).
do
	local br, bgc, bb, ar, ag, ab = Bg.FogBlend(1, 0.8, 0.4, 1, 0.5, 0, 0, 0)
	H.near(br, 0.5, 1e-9, "black fog halves base r")
	H.near(bgc, 0.4, 1e-9, "black fog halves base g")
	H.near(bb, 0.2, 1e-9, "black fog halves base b")
	H.eq(ar + ag + ab, 0, "black fog has no additive term")
end

-- Bright/white fog at full factor: opaque fog colour wins (base 0).
do
	local br, bgc, bb, ar, ag, ab = Bg.FogBlend(0.2, 0.3, 0.4, 1, 1, 1, 1, 1)
	H.eq(br + bgc + bb, 0, "full white fog removes base texture colour")
	H.near(ar, 1, 1e-9, "full white fog adds r")
	H.near(ag, 1, 1e-9, "full white fog adds g")
	H.near(ab, 1, 1e-9, "full white fog adds b")
end

-- Partial bright fog: matches source `c*(1-f) + fogColor*f` and can brighten.
do
	local c = 0.1
	local fog = 0.9
	local fr, fg, fb = 0.8, 0.4, 0.2
	local br, bgc, bb, ar, ag, ab = Bg.FogBlend(c, c, c, 1, fog, fr, fg, fb)
	H.near(br, c * (1 - fog), 1e-9, "partial fog base = c*(1-f)")
	H.near(ar, fr * fog, 1e-9, "partial fog add r = fogColor*f")
	H.near(ag, fg * fog, 1e-9, "partial fog add g = fogColor*f")
	H.near(ab, fb * fog, 1e-9, "partial fog add b = fogColor*f")
	local outR = br + ar
	local oldApprox = c * (1 - fog + fog * fr)
	H.near(outR, c * (1 - fog) + fr * fog, 1e-9, "base+add equals exact linear fog")
	H.check(outR > oldApprox + 0.5, "bright fog raises output above the old multiplicative tint")
end

-- Quad alpha scales the additive term (matches fog on an alpha-blended quad);
-- fog factor is clamped to 0..1.
do
	local br, bgc, bb, ar, ag, ab = Bg.FogBlend(0.6, 0.6, 0.6, 0.5, 0.25, 0.8, 0.4, 0.2)
	H.near(ar, 0.8 * 0.25 * 0.5, 1e-9, "alpha scales additive r")
	H.near(ag, 0.4 * 0.25 * 0.5, 1e-9, "alpha scales additive g")
	H.near(ab, 0.2 * 0.25 * 0.5, 1e-9, "alpha scales additive b")
	H.near(br, 0.6 * 0.75, 1e-9, "alpha leaves base tint on (1-fog)")
	local nr, ng, nb, nar, nag, nab = Bg.FogBlend(0.5, 0.5, 0.5, 1, -2, 1, 1, 1)
	H.near(nr, 0.5, 1e-9, "negative fog clamps to 0 base")
	H.eq(nar, 0, "negative fog has no additive term")
	local hr, hg, hb, har, hag, hab = Bg.FogBlend(0.5, 0.5, 0.5, 1, 2, 1, 0.5, 0)
	H.eq(hr + hg + hb, 0, "fog > 1 clamps to 1 base")
	H.near(har, 1, 1e-9, "fog > 1 clamps additive r")
	H.near(hag, 0.5, 1e-9, "fog > 1 clamps additive g")
	H.eq(hab, 0, "fog > 1 clamps additive b")
end

-- ------------------------------------------------------------ real pack mock render
if hasPack then
	Play.SetExtraUnlocked(true)
	local function fogPoolVisible()
		local pool = Play._GetTexturePools()["bg:fogSolid"]
		if not pool then return 0, 0 end
		local visible, add = 0, 0
		for _, t in ipairs(pool.items) do
			if t.visible then
				visible = visible + 1
				if t.blend == "ADD" then add = add + 1 end
			end
		end
		return visible, add
	end

	-- Non-black fog stages: Stage 1 dark red, Stage 2 purple, Stage 3 bright
	-- blue-grey sky, Stage 6 pink. Each fogged cell gets an additive overlay.
	local brightStages = { 1, 2, 3, 6 }
	for _, sid in ipairs(brightStages) do
		H.check(Play.Open(), "open for stage " .. sid .. " fog render")
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		local sim = Play._GetSim()
		sim.autoAdvanceDialogue = true
		for _ = 1, 20 do env.step(1 / 60) end
		Play.Render()
		local st = Play._GetRenderStats()
		local v = Play._GetVisual()
		H.check((st.bgFogged or 0) > 0, "stage " .. sid .. " has fogged cells")
		H.eq(st.bgFogAdd, st.bgFogged, "stage " .. sid .. " additive overlay drawn for every fogged visible cell")
		H.check((st.bgFogAdd or 0) > 0, "stage " .. sid .. " reports additive fog draws")
		H.check((st.drawCalls or 0) >= (st.bgDrawn or 0) + (st.bgFogAdd or 0),
			"stage " .. sid .. " drawCalls includes base cells and additive fog overlays")
		local pool = Play._GetTexturePools()["bg:fogSolid"]
		H.check(pool ~= nil, "stage " .. sid .. " fog overlay pool exists")
		H.check(pool.solid == true and pool.path == nil, "stage " .. sid .. " fog pool is a solid-colour pool")
		H.check(#pool.items >= st.bgFogAdd, "stage " .. sid .. " fog overlay pool grows lazily to drawn overlays")
		H.check(#pool.items <= 256, "stage " .. sid .. " fog overlay pool respects its 256 cap")
		H.eq(pool.shown, st.bgFogAdd, "stage " .. sid .. " fog pool shown count matches bgFogAdd")
		local visible, add = fogPoolVisible()
		H.eq(visible, st.bgFogAdd, "stage " .. sid .. " visible fog overlay textures match bgFogAdd")
		H.eq(add, st.bgFogAdd, "stage " .. sid .. " fog overlays use ADD blend")
		local maxAdd = 0
		for _, t in ipairs(pool.items) do
			if t.visible then
				H.check(t.color ~= nil and t.color[1] == 1 and t.color[2] == 1 and t.color[3] == 1,
					"stage " .. sid .. " fog overlay uses white solid colour texture")
				H.check(t.vc ~= nil and t.vc[4] == 1, "stage " .. sid .. " fog overlay vertex alpha is 1")
				H.check(t.vc[1] >= 0 and t.vc[2] >= 0 and t.vc[3] >= 0, "stage " .. sid .. " non-negative overlay colour")
				H.check(t.vc[1] <= v.bg.fogR / 255 + 1e-6 and t.vc[2] <= v.bg.fogG / 255 + 1e-6
					and t.vc[3] <= v.bg.fogB / 255 + 1e-6,
					"stage " .. sid .. " overlay colour bounded by fog colour")
				local m = math.max(t.vc[1], t.vc[2], t.vc[3])
				if m > maxAdd then maxAdd = m end
			end
		end
		H.check(maxAdd > 0, "stage " .. sid .. " additive fog contributes positive colour")
		if sid == 3 then
			-- Stage 3's fog colour is bright sky blue-grey (200/255 blue): the
			-- additive term must be able to brighten well beyond dark textures.
			H.check(maxAdd > 0.35, "bright Stage 3 fog overlay reaches bright colour, got " .. tostring(maxAdd))
		end
		-- The base cells are darkened by (1-fog), no longer carrying fog colour.
		local bgPool = Play._GetTexturePools()["bg:bg_objects"]
		local dimmed = false
		for _, t in ipairs(bgPool.items) do
			if t.visible and t.blend ~= "ADD" and (t.vc[1] < 0.5 or t.vc[2] < 0.5 or t.vc[3] < 0.5) then
				dimmed = true
				break
			end
		end
		H.check(dimmed, "stage " .. sid .. " base background cells darken by (1-fog)")

		-- Steady frame: no pool growth, API churn or blend updates.
		local beforeItems = #pool.items
		Play.Render()
		local st2 = Play._GetRenderStats()
		H.eq(st2.poolCreated, 0, "stage " .. sid .. " steady fog frame creates no textures")
		H.eq(st2.apiColor, 0, "stage " .. sid .. " steady fog frame has no colour churn")
		H.eq(st2.apiPoint, 0, "stage " .. sid .. " steady fog frame has no point churn")
		H.eq(st2.apiTexCoord, 0, "stage " .. sid .. " steady fog frame has no texcoord churn")
		H.eq(st2.apiBlend, 0, "stage " .. sid .. " steady fog frame has no blend churn")
		H.eq(#pool.items, beforeItems, "stage " .. sid .. " fog pool size stable")
		Play.Close()
	end

	-- Black fog stages (4/5/7): base cell darkening is exact; no additive
	-- overlay draw or visible fog-pool texture is needed.
	for _, sid in ipairs({ 4, 5, 7 }) do
		H.check(Play.Open(), "open for stage " .. sid .. " black fog render")
		H.check(Play.SetStage(sid), "select stage " .. sid)
		Play._GetButtons().resume:Click()
		Play._GetSim().autoAdvanceDialogue = true
		for _ = 1, 20 do env.step(1 / 60) end
		Play.Render()
		local st = Play._GetRenderStats()
		H.check((st.bgFogged or 0) > 0, "stage " .. sid .. " has fogged cells")
		H.eq(st.bgFogAdd, 0, "black fog stage " .. sid .. " draws no additive overlay")
		local pool = Play._GetTexturePools()["bg:fogSolid"]
		if pool then
			H.eq(pool.shown, 0, "stage " .. sid .. " fog pool hides all overlays for black fog")
		else
			H.check(true, "stage " .. sid .. " no lazy fog pool created for black fog")
		end
		local visible = fogPoolVisible()
		H.eq(visible, 0, "stage " .. sid .. " no visible additive overlay for black fog")
		Play.Close()
	end

	-- Switching from a bright-fog stage to a black-fog stage hides the fog
	-- overlays without rebinding the solid pool.
	Play.Open()
	Play.SetStage(3)
	Play._GetButtons().resume:Click()
	Play._GetSim().autoAdvanceDialogue = true
	for _ = 1, 15 do env.step(1 / 60) end
	Play.Render()
	H.check(Play._GetRenderStats().bgFogAdd > 0, "Stage 3 draws fog overlays before switch")
	Play.SetStage(4)
	Play._GetButtons().resume:Click()
	Play._GetSim().autoAdvanceDialogue = true
	for _ = 1, 15 do env.step(1 / 60) end
	Play.Render()
	local stSwitch = Play._GetRenderStats()
	H.eq(stSwitch.bgFogAdd, 0, "Stage 4 black fog draws no overlays after stage switch")
	H.eq(fogPoolVisible(), 0, "Stage 3 fog overlays hidden after switching to black-fog Stage 4")
	H.check(Play._GetTexturePools()["bg:fogSolid"].path == nil,
		"solid fog pool is not rebound to stage TGAs on stage switch")
	Play.Close()

	-- Perf summary includes the additive fog draw average.
	H.contains(Play.GetPerfSummary(), "bgFogAdd=", "perf summary reports bgFogAdd")
	H.check(Play._GetPerfMetrics().bgFogAddTotal ~= nil, "perf metrics track bgFogAddTotal")
end

H.finish("fog_blending")
