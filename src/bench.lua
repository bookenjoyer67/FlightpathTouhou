-- Flightpath Touhou benchmark: measures WoW's UI texture throughput with the
-- sprite counts and blend modes an EoSD port needs. It is deliberately
-- standalone: no imported game data is required to run it.
local T = FlightpathTouhou
local Bench = {}
T.Bench = Bench

Bench.SCHEMA = 1
Bench.MAX_SPRITES = 640
Bench.ATLAS_GRID = 8
Bench.ATLAS_CELLS = 64
Bench.BG_QUADS = 6
Bench.SLOW_20_MS = 20
Bench.SLOW_33_MS = 33.4
Bench.DELAY = 0.5
Bench.QUICK_DELAY = 0.25

local TEX_BACKDROP = T.ADDON_PATH .. "tex\\backdrop.tga"
local TEX_ATLAS = T.ADDON_PATH .. "tex\\atlas.tga"
local TEX_PATTERN = T.ADDON_PATH .. "tex\\pattern.tga"

local DEFAULTS = {
	warmup = 1.25,
	measure = 4.0,
	blend = "ADD",
	churn = 0.125,
	spriteSize = 32,
	viewW = T.NATIVE_WIDTH,
	viewH = T.NATIVE_HEIGHT,
}
Bench.DEFAULTS = DEFAULTS

local function copyTable(source)
	local out = {}
	for k, v in pairs(source) do out[k] = v end
	return out
end

-- WoW Forever's Texture:SetBlendMode uses "ADD", "BLEND" and "MOD"; normal
-- alpha blending is "BLEND" (not "ALPHA", which the client rejects). "ALPHA"
-- remains accepted as a user-facing alias for the benchmark's alpha scenario.
local function normalizeBlend(value, fallback)
	local blend = tostring(value or ""):upper()
	if blend == "ALPHA" then blend = "BLEND" end
	if blend == "ADD" or blend == "BLEND" or blend == "MOD" then return blend end
	return fallback or "ADD"
end

function Bench.NormalizeConfig(overrides)
	local config = copyTable(DEFAULTS)
	overrides = overrides or {}
	if tonumber(overrides.warmup) then config.warmup = T.Clamp(tonumber(overrides.warmup), 0.25, 5) end
	if tonumber(overrides.measure) then config.measure = T.Clamp(tonumber(overrides.measure), 0.5, 20) end
	if overrides.blend then config.blend = normalizeBlend(overrides.blend, DEFAULTS.blend) end
	if tonumber(overrides.churn) then config.churn = T.Clamp(tonumber(overrides.churn), 0, 1) end
	if config.churn <= 0 then
		config.churnEvery = 1
	else
		config.churnEvery = math.floor(1 / config.churn + 0.5)
		if config.churnEvery < 1 then config.churnEvery = 1 end
	end
	return config
end

local function scenario(label, count, blend, opts)
	opts = opts or {}
	local normalized = "NONE"
	if blend then normalized = normalizeBlend(blend) end
	return {
		label = label,
		count = count,
		blend = normalized,
		bare = opts.bare and true or false,
	}
end

local function addScenario(count)
	return scenario("add-" .. tostring(count), count, "ADD")
end

-- Full suite. "bare-0" hides the benchmark view entirely (raw client frame rate
-- with the driver still running). "base-0" keeps the backdrop, moving pattern
-- quads and live HUD with zero sprites; every loaded scenario's cost is reported
-- relative to it. "base-0-end" repeats the baseline to expose drift.
function Bench.FullScenarios()
	return {
		scenario("bare-0", 0, nil, { bare = true }),
		scenario("base-0", 0, nil),
		addScenario(100),
		addScenario(250),
		addScenario(400),
		addScenario(640),
		scenario("alpha-640", 640, "BLEND"),
		scenario("base-0-end", 0, nil),
	}
end

function Bench.QuickScenarios()
	return {
		scenario("bare-0", 0, nil, { bare = true }),
		scenario("base-0", 0, nil),
		addScenario(250),
		addScenario(640),
		scenario("alpha-640", 640, "BLEND"),
	}
end

------------------------------------------------------------------------ state
local view, bgLayer, spriteLayer, hudLayer
local backdrop, bgQuads = {}, {}
local sprites = {}
local hudBars, hudTexts = {}, {}
local dimensions = { viewW = T.NATIVE_WIDTH, viewH = T.NATIVE_HEIGHT }

local phase = "idle" -- idle | delay | warmup | measure | done
local config
local scenarios = {}
local scenarioIndex = 0
local phaseTime = 0
local delayDuration = Bench.DELAY
local warmupDuration, measureDuration = DEFAULTS.warmup, DEFAULTS.measure
local activeCount = 0
local churnEvery, churnSlot = 8, 0
local frameCounter = 0
local samples, cpuSamples = {}, {}
local measureElapsed, measureFrames, texcoordUpdates = 0, 0, 0
local hudTimer, hudScore = 0, 0
local blendSupported = true
local report, results = nil, {}
local lcgSeed = 1

Bench.OnFinished = nil -- main.lua sets this to persist and print results

local halfSize = DEFAULTS.spriteSize / 2

local function nextRandom()
	-- Park-Miller LCG: small enough to stay exact in Lua 5.1 doubles.
	lcgSeed = (lcgSeed * 16807) % 2147483647
	return lcgSeed / 2147483647
end

local function cellCoords(cell)
	local index = cell - 1
	local col = index % Bench.ATLAS_GRID
	local row = math.floor(index / Bench.ATLAS_GRID)
	local n = 1 / Bench.ATLAS_GRID
	local u0, v0 = col * n, row * n
	return u0, v0, u0 + n, v0 + n
end

local function setSpriteCell(sprite, cell)
	sprite.cell = cell
	local u0, v0, u1, v1 = cellCoords(cell)
	sprite.tex:SetTexCoord(u0, v0, u1, v0, u0, v1, u1, v1)
end

local function applyBlend(texture, mode)
	if not texture.SetBlendMode then return false end
	local ok = pcall(texture.SetBlendMode, texture, mode)
	if not ok then return false end
	-- Verify when the client exposes GetBlendMode so a rejected mode can never
	-- masquerade as another blend (the 0.1.0 alpha test's failure mode).
	if texture.GetBlendMode then
		local got, actual = pcall(texture.GetBlendMode, texture)
		if got and actual ~= nil then return actual == mode end
	end
	return true
end

local function setHudVisible(shown)
	for i = 1, #hudBars do
		if shown then hudBars[i]:Show() else hudBars[i]:Hide() end
	end
	for i = 1, #hudTexts do
		if shown then hudTexts[i]:Show() else hudTexts[i]:Hide() end
	end
end

local function resetHud()
	hudTimer, hudScore = 0, 0
	if hudTexts[3] then hudTexts[3]:SetText("Score 0") end
	if hudTexts[4] then hudTexts[4]:SetText("Graze 0") end
end

local function updateHud(dt)
	hudTimer = hudTimer + dt
	if hudTimer < 0.2 then return end
	hudTimer = hudTimer - 0.2
	hudScore = hudScore + 12345
	if hudTexts[3] then hudTexts[3]:SetText("Score " .. tostring(hudScore)) end
	if hudTexts[4] then hudTexts[4]:SetText("Graze " .. tostring(math.floor(hudScore / 37))) end
end

------------------------------------------------------------------------ view construction
local function createBackground()
	backdrop = bgLayer:CreateTexture(nil, "BACKGROUND")
	backdrop:SetTexture(TEX_BACKDROP)
	backdrop:SetAllPoints(view)
	backdrop:SetTexCoord(0, 1, 0, 1)

	local layout = {
		{ x = 0, y = 46, w = 420, h = 150, speed = 26, alpha = 0.78 },
		{ x = 310, y = 120, w = 360, h = 140, speed = -18, alpha = 0.64 },
		{ x = 90, y = 226, w = 460, h = 160, speed = 34, alpha = 0.58 },
		{ x = 420, y = 300, w = 340, h = 120, speed = -24, alpha = 0.66 },
		{ x = 180, y = 370, w = 500, h = 130, speed = 17, alpha = 0.52 },
		{ x = 520, y = 16, w = 300, h = 110, speed = -30, alpha = 0.46 },
	}
	for i = 1, Bench.BG_QUADS do
		local spec = layout[i]
		local tex = bgLayer:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEX_PATTERN)
		tex:SetSize(spec.w, spec.h)
		tex:SetTexCoord(0, 1, 0, 1)
		tex:SetVertexColor(1, 1, 1, spec.alpha)
		local q = {
			tex = tex,
			x = spec.x,
			y = spec.y,
			w = spec.w,
			h = spec.h,
			speed = spec.speed,
			span = dimensions.viewW + spec.w,
		}
		bgQuads[i] = q
		local p = spec.x
		if p > dimensions.viewW + spec.w then p = p - (dimensions.viewW + spec.w) end
		tex:SetPoint("TOPLEFT", bgLayer, "TOPLEFT", p, -q.y)
	end
end

local function createSprites()
	local cell = Bench.DEFAULTS.spriteSize
	for i = 1, Bench.MAX_SPRITES do
		local tex = spriteLayer:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEX_ATLAS)
		tex:SetSize(cell, cell)
		tex:SetVertexColor(1, 1, 1, 1)
		tex:SetBlendMode("ADD")
		tex:Hide()
		sprites[i] = { tex = tex, x = 0, y = 0, vx = 0, vy = 0, cell = 1 }
	end
end

local function createHud()
	local bar = hudLayer:CreateTexture(nil, "BACKGROUND")
	bar:SetColorTexture(0.02, 0.02, 0.06, 0.62)
	bar:SetPoint("TOPLEFT", hudLayer, "TOPLEFT", 0, 0)
	bar:SetSize(dimensions.viewW, 30)
	hudBars[#hudBars + 1] = bar

	local bottom = hudLayer:CreateTexture(nil, "BACKGROUND")
	bottom:SetColorTexture(0.02, 0.02, 0.06, 0.55)
	bottom:SetPoint("BOTTOMLEFT", hudLayer, "BOTTOMLEFT", 0, 0)
	bottom:SetSize(dimensions.viewW, 26)
	hudBars[#hudBars + 1] = bottom

	local power = hudLayer:CreateTexture(nil, "ARTWORK")
	power:SetColorTexture(0.95, 0.26, 0.28, 0.9)
	power:SetPoint("BOTTOMRIGHT", hudLayer, "BOTTOMRIGHT", -14, 8)
	power:SetSize(150, 6)
	hudBars[#hudBars + 1] = power

	local function text(point, x, y, value)
		local fs = hudLayer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		fs:SetPoint(point, hudLayer, point, x, y)
		fs:SetText(value)
		fs:SetTextColor(1, 0.94, 0.84)
		hudTexts[#hudTexts + 1] = fs
		return fs
	end
	text("TOPLEFT", 14, -7, "HiScore 123,456,780")
	text("TOPRIGHT", -14, -7, "Player x3   Bomb x3   Power 128")
	hudTexts[3] = text("TOPLEFT", 230, -7, "Score 0")
	hudTexts[4] = text("TOPRIGHT", -180, -7, "Graze 0")
	text("BOTTOMLEFT", 14, 6, "Touhou-like load: 640 bullets / 640 sprites")
	text("BOTTOMRIGHT", -172, 6, "FULL POWER")
end

-- Called once with the game-view frame owned by main.lua.
function Bench.Create(parent)
	if view then return end
	view = parent
	dimensions.viewW = Bench.DEFAULTS.viewW
	dimensions.viewH = Bench.DEFAULTS.viewH
	if view.SetClipsChildren then view:SetClipsChildren(true) end
	local base = view.GetFrameLevel and view:GetFrameLevel() or 0

	bgLayer = CreateFrame("Frame", nil, view)
	bgLayer:SetAllPoints(view)
	bgLayer:SetFrameLevel(base + 1)
	spriteLayer = CreateFrame("Frame", nil, view)
	spriteLayer:SetAllPoints(view)
	spriteLayer:SetFrameLevel(base + 2)
	hudLayer = CreateFrame("Frame", nil, view)
	hudLayer:SetAllPoints(view)
	hudLayer:SetFrameLevel(base + 3)

	createBackground()
	createSprites()
	createHud()
	setHudVisible(true)
end

------------------------------------------------------------------------ simulation
local function hideAllSprites()
	for i = 1, #sprites do
		if sprites[i].shown then
			sprites[i].shown = false
			sprites[i].tex:Hide()
		end
	end
	activeCount = 0
end

local function resetSprites(count, seedOffset)
	local offset = math.floor(nextRandom() * Bench.ATLAS_CELLS + 0.5)
	local size = config.spriteSize
	halfSize = size / 2
	for i = 1, Bench.MAX_SPRITES do
		local s = sprites[i]
		if i <= count then
			local angle = nextRandom() * math.pi * 2
			local speed = 38 + nextRandom() * 122
			s.x = nextRandom() * dimensions.viewW
			s.y = nextRandom() * dimensions.viewH
			s.vx = math.cos(angle) * speed
			s.vy = math.sin(angle) * speed
			s.shown = true
			applyBlend(s.tex, config.currentBlend or "ADD")
			setSpriteCell(s, ((i - 1 + offset) % Bench.ATLAS_CELLS) + 1)
			s.tex:SetPoint("TOPLEFT", spriteLayer, "TOPLEFT", s.x - halfSize, -(s.y - halfSize))
			s.tex:Show()
		elseif s.shown then
			s.shown = false
			s.tex:Hide()
		end
	end
	activeCount = count
	frameCounter = 0
	churnEvery = config.churnEvery or 8
end

local function prepareScenario(sc)
	config.currentBlend = sc.blend
	config.currentBare = sc.bare and true or false
	if config.currentBare then
		view:Hide()
	else
		view:Show()
		setHudVisible(true)
	end
	-- Probe once whether this client accepts the requested blend mode. A client
	-- without a working blend mode still gets timing numbers, flagged blendOk=false.
	if sc.count > 0 then
		blendSupported = applyBlend(sprites[1].tex, sc.blend)
	else
		blendSupported = true
	end
	-- Fixed per-scenario seed keeps layouts reproducible between runs.
	lcgSeed = 7919 + scenarioIndex * 104729
	lcgSeed = (lcgSeed * 48271) % 2147483647
	resetSprites(sc.count, scenarioIndex)
	if not blendSupported then config.blendUnsupported = true end
	resetHud()
end

local function updateBackground(dt)
	for i = 1, #bgQuads do
		local q = bgQuads[i]
		q.x = q.x + q.speed * dt
		if q.x >= dimensions.viewW + q.w then
			q.x = q.x - q.span
		elseif q.x <= -q.w then
			q.x = q.x + q.span
		end
		q.tex:SetPoint("TOPLEFT", bgLayer, "TOPLEFT", q.x, -q.y)
	end
end

local function scenarioActive()
	return phase == "delay" or phase == "warmup" or phase == "measure"
end

local function advance(dt)
	-- "bare-0" hides the whole benchmark view and does no sprite/background/HUD
	-- work; only the driver stays alive so the client's raw frame rate is measured.
	if config and config.currentBare then return end
	updateBackground(dt)
	if activeCount == 0 then
		-- The zero-sprite baseline still updates the live HUD like a real stage.
		if config and scenarioActive() then updateHud(dt) end
		return
	end

	churnSlot = frameCounter % churnEvery
	frameCounter = frameCounter + 1
	local vw, vh = dimensions.viewW, dimensions.viewH
	for i = 1, activeCount do
		local s = sprites[i]
		local x, y = s.x + s.vx * dt, s.y + s.vy * dt
		if x < 0 then x = x + vw elseif x >= vw then x = x - vw end
		if y < 0 then y = y + vh elseif y >= vh then y = y - vh end
		s.x, s.y = x, y
		s.tex:SetPoint("TOPLEFT", spriteLayer, "TOPLEFT", x - halfSize, -(y - halfSize))
		if config.churn > 0 and (i % churnEvery) == churnSlot then
			setSpriteCell(s, (s.cell % Bench.ATLAS_CELLS) + 1)
			texcoordUpdates = texcoordUpdates + 1
		end
	end
	updateHud(dt)
end

------------------------------------------------------------------------ results
local function sortedCopy(list)
	local out = {}
	for i = 1, #list do out[i] = list[i] end
	table.sort(out)
	return out
end

local function buildScenarioResult(sc)
	local ms = sortedCopy(samples)
	local cpu = sortedCopy(cpuSamples)
	local n = #ms
	local fps, avg, p50, p95, p99, maxMs = 0, 0, 0, 0, 0, 0
	if n > 0 then
		local total = 0
		for i = 1, n do total = total + ms[i] end
		fps = 1000 * n / total
		avg = total / n
		p50 = T.Percentile(ms, 0.50)
		p95 = T.Percentile(ms, 0.95)
		p99 = T.Percentile(ms, 0.99)
		maxMs = ms[n]
	end
	local over20, over33, cpuTotal = 0, 0, 0
	for i = 1, n do
		if ms[i] > Bench.SLOW_20_MS then over20 = over20 + 1 end
		if ms[i] > Bench.SLOW_33_MS then over33 = over33 + 1 end
	end
	for i = 1, #cpu do cpuTotal = cpuTotal + cpu[i] end
	local cpuAvg = #cpu > 0 and cpuTotal / #cpu or 0
	return {
		id = sc.label,
		count = sc.count,
		blend = sc.blend,
		frames = n,
		seconds = T.Round(measureElapsed, 3),
		fps = T.Round(fps, 2),
		avgMs = T.Round(avg, 3),
		p50Ms = T.Round(p50, 3),
		p95Ms = T.Round(p95, 3),
		p99Ms = T.Round(p99, 3),
		maxMs = T.Round(maxMs, 3),
		over20 = over20,
		over33 = over33,
		cpuAvgMs = T.Round(cpuAvg, 3),
		cpuP95Ms = T.Round(T.Percentile(cpu, 0.95), 3),
		cpuMaxMs = T.Round(cpu[#cpu] or 0, 3),
		texcoordUpdates = texcoordUpdates,
		blendOk = blendSupported,
	}
end

local function clientInfo()
	local info = { uiW = 0, uiH = 0 }
	if UIParent and UIParent.GetWidth then info.uiW = T.Round(UIParent:GetWidth() or 0, 1) end
	if UIParent and UIParent.GetHeight then info.uiH = T.Round(UIParent:GetHeight() or 0, 1) end
	if type(GetScreenWidth) == "function" then
		local ok, w = pcall(GetScreenWidth)
		if ok then info.screenW = w end
	end
	if type(GetScreenHeight) == "function" then
		local ok, h = pcall(GetScreenHeight)
		if ok then info.screenH = h end
	end
	if view and view.GetEffectiveScale then
		local ok, scale = pcall(view.GetEffectiveScale, view)
		if ok then info.uiScale = T.Round(scale, 3) end
	end
	if type(GetCVar) == "function" then
		for _, name in ipairs({ "maxFPS", "maxFPSForeground", "vsync" }) do
			local ok, value = pcall(GetCVar, name)
			if ok and value ~= nil then info[name] = value end
		end
	end
	return info
end

-- Compare every completed scenario with the first "base-0" measurement. This is
-- where the fixed window/background/HUD cost and per-sprite cost become visible.
local function applyBaselineDeltas()
	local base
	for i = 1, #results do
		if results[i].id == "base-0" then
			base = results[i]
			break
		end
	end
	if not base or base.blendOk == false then return end
	for i = 1, #results do
		local r = results[i]
		if r ~= base then
			r.vsBaseP50Ms = T.Round(r.p50Ms - base.p50Ms, 2)
			r.vsBaseFps = T.Round(r.fps - base.fps, 2)
		end
	end
end

local function buildReport(interrupted, reason)
	applyBaselineDeltas()
	local cfg = copyTable(config)
	cfg.currentBlend = nil
	cfg.currentBare = nil
	cfg.blendUnsupported = nil
	cfg.atlas = 512
	cfg.grid = Bench.ATLAS_GRID
	cfg.maxSprites = Bench.MAX_SPRITES
	cfg.backgroundQuads = Bench.BG_QUADS
	cfg.hudElements = #hudBars + #hudTexts
	return {
		schema = Bench.SCHEMA,
		addonVersion = T.VERSION,
		startedAt = Bench.startedAt or T.Timestamp(),
		finishedAt = T.Timestamp(),
		interrupted = interrupted and true or false,
		reason = reason,
		client = clientInfo(),
		config = cfg,
		scenarios = results,
	}
end

local function callFinished(rep, reason)
	Bench.report = rep
	if type(Bench.OnFinished) == "function" then
		local ok, err = pcall(Bench.OnFinished, rep, reason)
		if not ok then T.Print("could not record benchmark result: " .. tostring(err)) end
	end
end

local function finish(interrupted, reason, silent)
	hideAllSprites()
	setHudVisible(true)
	if view then view:Show() end
	config.currentBare = false
	phase = "done"
	report = buildReport(interrupted, reason)
	if not silent then callFinished(report, reason) end
	return report
end

local function abort(reason)
	if phase ~= "delay" and phase ~= "warmup" and phase ~= "measure" then return end
	finish(true, reason or "stopped")
end

local function completeScenario()
	results[#results + 1] = buildScenarioResult(scenarios[scenarioIndex])
	scenarioIndex = scenarioIndex + 1
	if scenarioIndex <= #scenarios then
		prepareScenario(scenarios[scenarioIndex])
		phase = "delay"
		phaseTime = 0
		delayDuration = Bench.QUICK_DELAY
	else
		finish(false, nil)
	end
end

------------------------------------------------------------------------ public control
function Bench.StartSuite(kind, opts)
	if not view then return false, "benchmark view is not ready" end
	if phase == "delay" or phase == "warmup" or phase == "measure" then
		return false, "a benchmark is already running"
	end
	opts = opts or {}
	kind = kind or "full"

	local cfgOverrides = {}
	if kind == "quick" then
		cfgOverrides.warmup, cfgOverrides.measure = 0.6, 2.0
		scenarios = Bench.QuickScenarios()
	elseif kind == "full" then
		cfgOverrides.warmup, cfgOverrides.measure = 1.25, 4.0
		scenarios = Bench.FullScenarios()
	elseif kind == "custom" then
		local count = math.floor(tonumber(opts.count) or 0)
		if count < 0 or count > Bench.MAX_SPRITES then
			return false, "count must be between 0 and " .. Bench.MAX_SPRITES
		end
		local seconds = T.Clamp(tonumber(opts.seconds) or 4.0, 0.5, 20)
		local blend = normalizeBlend(opts.blend, "ADD")
		cfgOverrides.warmup, cfgOverrides.measure = 1.0, seconds
		cfgOverrides.blend = blend
		scenarios = { scenario("custom", count, blend) }
	else
		return false, "unknown benchmark kind: " .. tostring(kind)
	end

	config = Bench.NormalizeConfig(cfgOverrides)
	config.currentBlend = config.blend
	results = {}
	report = nil
	scenarioIndex = 1
	phaseTime = 0
	delayDuration = Bench.DELAY
	warmupDuration, measureDuration = config.warmup, config.measure
	Bench.startedAt = T.Timestamp()
	blendSupported = true
	config.blendUnsupported = nil
	prepareScenario(scenarios[1])
	phase = "delay"
	return true
end

function Bench.Stop(reason)
	if phase == "delay" or phase == "warmup" or phase == "measure" then
		abort(reason or "stopped")
		return true
	end
	return false
end

function Bench.IsRunning()
	return phase == "delay" or phase == "warmup" or phase == "measure"
end

function Bench.IsCreated()
	return view ~= nil
end

-- Drives sprites, background and the state machine. main.lua calls this once
-- per UI frame from its OnUpdate handler. Returns true while a suite is active.
function Bench.Update(elapsed)
	if not view then return false end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end

	if not Bench.IsRunning() then
		if elapsed > 0.1 then elapsed = 0.1 end
		advance(elapsed)
		return false
	end

	-- An alt-tab, loading screen or very long hitch makes timing meaningless.
	if elapsed > 0.5 then
		abort(string.format("frame gap of %.2fs", elapsed))
		return false
	end

	if phase == "delay" then
		advance(elapsed)
		phaseTime = phaseTime + elapsed
		if phaseTime >= delayDuration then
			phase = "warmup"
			phaseTime = 0
		end
		return true
	end

	if phase == "warmup" then
		advance(elapsed)
		phaseTime = phaseTime + elapsed
		if phaseTime >= warmupDuration then
			phase = "measure"
			phaseTime = 0
			samples, cpuSamples = {}, {}
			measureElapsed, measureFrames, texcoordUpdates = 0, 0, 0
			hudTimer, hudScore = 0, 0
		end
		return true
	end

	if phase == "measure" then
		local t0 = T.ProfileMS()
		advance(elapsed)
		local t1 = T.ProfileMS()
		local cpuMs = t1 - t0
		if cpuMs < 0 then cpuMs = 0 end
		samples[#samples + 1] = elapsed * 1000
		cpuSamples[#cpuSamples + 1] = cpuMs
		measureElapsed = measureElapsed + elapsed
		measureFrames = measureFrames + 1
		phaseTime = phaseTime + elapsed
		if phaseTime >= measureDuration then
			completeScenario()
			if phase == "measure" then phase = "warmup" end -- defensive; not reached
		end
		return Bench.IsRunning()
	end

	return false
end

-- Called when the benchmark window is closed or the player logs out.
function Bench.Shutdown(reason)
	if Bench.IsRunning() then abort(reason or "window closed") end
end

-- A snapshot for the UI. Values are safe to format even when idle.
function Bench.GetProgress()
	local sc = scenarios[scenarioIndex]
	local total = #scenarios
	local ratio = 0
	if total > 0 and Bench.IsRunning() then
		local part = 0
		if phase == "warmup" and warmupDuration > 0 then
			part = phaseTime / warmupDuration
		elseif phase == "measure" and measureDuration > 0 then
			part = T.Clamp(phaseTime / measureDuration, 0, 1)
		end
		ratio = ((scenarioIndex - 1) + part) / total
	end
	return {
		phase = phase,
		running = Bench.IsRunning(),
		label = sc and sc.label or "",
		blend = sc and sc.blend or nil,
		count = sc and sc.count or 0,
		index = scenarioIndex,
		total = total,
		phaseTime = phaseTime,
		phaseDuration = phase == "warmup" and warmupDuration or measureDuration,
		ratio = T.Clamp(ratio, 0, 1),
		completed = #results,
	}
end

function Bench.GetReport()
	return report
end

function Bench.GetResults()
	return results
end

function Bench.GetState()
	return phase
end

-- Number of live texture objects, used by tests and /fptbench status.
function Bench.TextureCounts()
	local total = 1 + #bgQuads
	for _ in pairs(hudBars) do total = total + 1 end
	for _ in pairs(sprites) do total = total + 1 end
	return total, #sprites, #bgQuads
end

------------------------------------------------------------------------ reporting
local function formatResultLine(r)
	local versus = ""
	if r.vsBaseP50Ms then
		versus = string.format(" | vs base-0: p50 %+.2f ms, %+.1f fps", r.vsBaseP50Ms, r.vsBaseFps or 0)
	end
	local flag = r.blendOk and "" or " (blend rejected - INVALID)"
	return string.format(
		"%s: %.1f fps | p50/p95/p99/max %.2f/%.2f/%.2f/%.2f ms | >20ms %d, >33ms %d%s | cpu avg/p95/max %.2f/%.2f/%.2f ms | %d frames, %d texcoord%s",
		r.id, r.fps, r.p50Ms, r.p95Ms, r.p99Ms, r.maxMs, r.over20, r.over33, versus,
		r.cpuAvgMs, r.cpuP95Ms, r.cpuMaxMs, r.frames, r.texcoordUpdates, flag
	)
end

function Bench.PrintReport(rep)
	rep = rep or report
	if not rep then
		T.Print("No benchmark result yet. Run /fptbench run first.")
		return
	end
	local c = rep.client or {}
	local cfg = rep.config or {}
	T.Print(string.format("result from %s (addon %s, schema %d): %s",
		T.FormatTimestamp(rep.finishedAt), tostring(rep.addonVersion), rep.schema or 0,
		rep.interrupted and ("INTERRUPTED: " .. tostring(rep.reason)) or "complete"))
	T.Print(string.format("client: screen=%sx%s, UI=%.0fx%.0f, scale=%s, maxFPS=%s, maxFPSForeground=%s, vsync=%s",
		tostring(c.screenW or "?"), tostring(c.screenH or "?"), c.uiW or 0, c.uiH or 0,
		tostring(c.uiScale or "?"), tostring(c.maxFPS or "?"), tostring(c.maxFPSForeground or "?"), tostring(c.vsync or "?")))
	T.Print(string.format("setup: view=%dx%d, sprites=%d, atlas=%s, background=%d quads, warmup=%.2fs, measure=%.2fs, churn=%.3f",
		cfg.viewW or 0, cfg.viewH or 0, cfg.maxSprites or Bench.MAX_SPRITES, tostring(cfg.atlas or "?"),
		cfg.backgroundQuads or 0, cfg.warmup or 0, cfg.measure or 0, cfg.churn or 0))
	for i = 1, #(rep.scenarios or {}) do
		T.Print(formatResultLine(rep.scenarios[i]))
	end
end

-- Compact, line-oriented text for pasting into chat or an issue. SavedVariables
-- remains the full-fidelity copy.
function Bench.ExportReport(rep)
	rep = rep or report
	if not rep then return {} end
	local c, cfg = rep.client or {}, rep.config or {}
	local lines = {}
	lines[#lines + 1] = string.format("FPTBENCH|schema=%d|addon=%s|interrupted=%s|reason=%s|finished=%s",
		rep.schema or 0, tostring(rep.addonVersion), tostring(rep.interrupted == true),
		tostring(rep.reason or ""), T.FormatTimestamp(rep.finishedAt))
	lines[#lines + 1] = string.format("FPTBENCH|client|screen=%sx%s|ui=%.0fx%.0f|scale=%s|maxFPS=%s|maxFPSForeground=%s|vsync=%s",
		tostring(c.screenW or "?"), tostring(c.screenH or "?"), c.uiW or 0, c.uiH or 0,
		tostring(c.uiScale or "?"), tostring(c.maxFPS or "?"), tostring(c.maxFPSForeground or "?"), tostring(c.vsync or "?"))
	lines[#lines + 1] = string.format("FPTBENCH|config|view=%dx%d|sprites=%d|atlas=%s|bg=%d|warmup=%.2f|measure=%.2f|churn=%.3f",
		cfg.viewW or 0, cfg.viewH or 0, cfg.maxSprites or Bench.MAX_SPRITES, tostring(cfg.atlas or "?"),
		cfg.backgroundQuads or 0, cfg.warmup or 0, cfg.measure or 0, cfg.churn or 0)
	for i = 1, #(rep.scenarios or {}) do
		local r = rep.scenarios[i]
		local line = string.format(
			"FPTBENCH|%s|count=%d|blend=%s|frames=%d|sec=%.3f|fps=%.2f|p50=%.3f|p95=%.3f|p99=%.3f|max=%.3f|over20=%d|over33=%d|cpu_avg=%.3f|cpu_p95=%.3f|cpu_max=%.3f|texcoord=%d|blend_ok=%s",
			r.id, r.count, r.blend, r.frames, r.seconds, r.fps, r.p50Ms, r.p95Ms, r.p99Ms, r.maxMs,
			r.over20, r.over33, r.cpuAvgMs, r.cpuP95Ms, r.cpuMaxMs, r.texcoordUpdates, tostring(r.blendOk == true))
		if r.vsBaseP50Ms then
			line = line .. string.format("|vsbase_p50=%+.2f|vsbase_fps=%+.2f", r.vsBaseP50Ms, r.vsBaseFps or 0)
		end
		lines[#lines + 1] = line
	end
	return lines
end
