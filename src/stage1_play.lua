-- Flightpath Touhou: playable Stage 1 window.
--
-- Draws the headless Stage 1 simulation with pooled WoW textures running the
-- decoded TH06 ANM scripts (bullets, items, enemies, player, particles,
-- lasers) and the decoded STD background camera/quad layout. Presentation
-- deviations are documented in README.md (WoW has affine 2D textures, so
-- STD quads are axis-aligned screen rectangles and 3D rotation/fog are
-- approximated; music uses WoW's Music channel and SFX use PlaySoundFile).
local T = FlightpathTouhou
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl
local Anm, Bg = T.Anm, T.StageBg

local Play = {}
T.Play = Play

local VIEW_W, VIEW_H = 640, 480
local FRAME_W, FRAME_H = 656, 576
local LAYOUT_MARGIN = 0.96
local layoutScale = 1
local PF_X, PF_Y, PF_W, PF_H = 32, 16, 384, 448
local HUD_X = 432
local STEP = 1 / 60
local SPRITE_SHEET = 256
local PI = math.pi
local floor, abs, sin, cos, min, max = math.floor, math.abs, math.sin, math.cos, math.min, math.max

local BULLET_OFF16 = { 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 0 }
local BULLET_OFF32 = { 0, 1, 1, 2, 2, 3, 4, 0 }
local EFFECT_COLORS = {
	0xfff0f0f0, 0xfff0f0f0, 0xffffffff, 0xffffe0e0, 0xffffe0e0, 0xffffe0e0, 0xffffe0ff,
	0xffffe0ff, 0xffffe0ff, 0xffe0e0ff, 0xffe0e0ff, 0xffe0e0ff, 0xffe0ffff, 0xffe0ffff,
	0xffe0ffff, 0xffe0ffe0, 0xffe0ffe0, 0xffe0ffe0, 0xffe0ffe0, 0xffe0ffe0, 0xffe0ffe0,
	0xffffffe0, 0xffffffe0, 0xffffffe0, 0xffffe0e0, 0xffffe0e0, 0xffffe0e0, 0xffffffff,
}
local PARTICLE_SCRIPTS = {
	[0] = 3, [1] = 4, [2] = 5, [3] = 6, [4] = 9, [5] = 10, [6] = 11, [7] = 12,
	[8] = 13, [9] = 14, [10] = 15, [11] = 16, [12] = 17, [13] = 18, [14] = 18,
	[15] = 18, [16] = 0, [17] = 7, [18] = 8, [19] = 19,
}

local COLORS = {
	text = { 0.96, 0.93, 0.88 },
	dim = { 0.65, 0.66, 0.72 },
	accent = { 0.78, 0.22, 0.27, 1 },
	gold = { 1.00, 0.86, 0.50 },
	primary = { normal = { 0.54, 0.15, 0.19, 0.96 }, hover = { 0.71, 0.23, 0.28, 1 }, pressed = { 0.40, 0.10, 0.13, 1 } },
	secondary = { normal = { 0.12, 0.14, 0.19, 0.96 }, hover = { 0.20, 0.23, 0.31, 1 }, pressed = { 0.08, 0.09, 0.13, 1 } },
}

local frame, view, bgLayer, entityLayer, bulletLayer, fxLayer, maskLayer, uiLayer, overlay
local bgFill, bombDark
local layers = {}
local headerTitle, headerBadge, statusText
local hud = {}
local bossTrack, bossFill, hitboxDot, dialogueBox, dialogueText
local overlayTitle, overlayDesc, cardResume, cardRestart, cardContinue, cardClose
local stagePrevBtn, stageNextBtn, stageSelectLabel
local shotPrevBtn, shotNextBtn, shotSelectLabel
local diffPrevBtn, diffNextBtn, diffSelectLabel
local pauseBtn, restartBtn, closeBtn
local stageRestored = false
local pools = {}
local warmFrame, warmTextures = nil, {}
local preloadStats = { stage = nil, sheets = 0, added = 0, rebound = 0, removed = 0 }

-- Settings panel widgets, mid-stage save helpers and periodic save state
-- (kept in tables so the module stays within Lua 5.1's 200-local limit).
local settingsUI = { buttons = {}, keyRows = {} }
local saveState = { checkpointTimer = 0, interval = 300, seed = nil, campaign = false, campaignTick = 0, campaignTransition = nil, campaignStageIndex = 1 }
local SU = {}
-- Play-window layout state (windowed fit vs fullscreen UIParent fit). The
-- logical 656x576 content frame is uniformly scaled in both modes, so every
-- gameplay/UI coordinate stays in the fixed 640x480/384x448 logical space.
SU.layout = {
	fullscreen = false,
	window = nil,
	frameBg = nil,
	windowScale = 1,
	contentScale = 1,
}
-- Deterministic render performance counters (0.36.0): cumulative API update
-- counts plus per-frame snapshots exposed through lastRenderStats. Kept in SU
-- so the module stays within Lua 5.1's 200-local limit.
SU.perf = {
	pointUpdates = 0, sizeUpdates = 0, texcoordUpdates = 0, colorUpdates = 0,
	blendUpdates = 0, rotationUpdates = 0, showUpdates = 0, hideUpdates = 0,
	textUpdates = 0, poolCreated = 0, poolCapped = 0, drawCalls = 0, frames = 0,
	bgCellsTotal = 0, bgDrawnTotal = 0, bgCoarsenedTotal = 0, bgDroppedTotal = 0,
	bgRefinedTotal = 0, bgFogAddTotal = 0,
	bgCulledTotal = 0, bgInstCulledTotal = 0,
	hudFormats = 0, footerFormats = 0, footerSkips = 0,
}
-- Compact numeric accumulator for per-frame background totals (0.88.0):
-- updated in Render with numeric-index bytecode, synced to the named
-- SU.perf fields on perf reads/reset.
SU.bgTotals = { 0, 0, 0, 0, 0, 0, 0, 0 }
-- Solid-colour additive fog overlay pool (0.37.0): one tiny white
-- SetColorTexture quad per fogged bg cell adds fogColor*fog on top of the
-- base cell's c*(1-fog) tint. Kept in SU so no top-level locals are added.
SU.FOG_POOL_KEY = "bg:fogSolid"
SU.FOG_POOL_PREWARM = 0
-- Pools grow lazily on demand (no menu prewarm): only textures actually
-- drawn in a frame are created, and each layer:sheet pool is capped at a
-- sensible maximum so a pathological frame cannot allocate unbounded WoW
-- texture regions. Caps exceed the maximum simultaneously visible objects
-- for their sheet (640 enemy bullets, 256 bg cells/fog overlays, etc.).
SU.POOL_CAP_DEFAULT = 128
SU.POOL_CAPS = {
	[SU.FOG_POOL_KEY] = 256,
	["bg:bg_objects"] = 256,
	["bg:fx_cloud"] = 32,
	["bg:effects"] = 32,
	["bg:fx_cloud_alt"] = 16,
	["bg:effects_alt"] = 16,
	-- Caps are safety guards for unbounded growth, not draw limits: they must
	-- cover the worst-case simultaneous draws of each layer/sheet so a busy
	-- frame never silently drops later draws. Pools still allocate lazily, so
	-- raising a cap costs no client memory unless those draws really exist.
	-- Player bullets share entity:player/player_marisa with the player and
	-- both options (at full power ReimuA can have 80 player bullets + 3).
	["entity:enemies"] = 2304,
	["entity:enemies2"] = 2304,
	["entity:player"] = 192,
	["entity:player_marisa"] = 192,
	-- Items (513 slots) + lasers (64x2) + enemy bullets (640) share the
	-- bullets sheet; bubble bullets use bullet_fx (up to 640).
	["bullet:bullets"] = 1536,
	["bullet:bullet_fx"] = 640,
	["fx:player"] = 512,
	["fx:player_marisa"] = 512,
	["fx:bullet_fx"] = 1024,
	["fx:effects"] = 1024,
	["fx:fx_cloud"] = 64,
	["ui:text"] = 32,
	["ui:text2"] = 16,
	["ui:text3"] = 8,
	["ui:front"] = 8,
}
SU.hudCache = {}
SU.footerCache = {}
SU.spriteCache = {}
SU.emptyOpts = {}
SU.enemyOpts = {}
SU.laserOpts = {}
-- Stage switch/start work instrumentation (0.73.0): records the work done by
-- the synchronous stage-select/restart path (mock API work via
-- debugprofilestop when available, pool/texture creation, warm sheet
-- add/rebind/remove, graphics CVar writes, GC runs) so regression tests and
-- /fpttouhou perf can guard against single-switch stalls.
SU.stageSwitch = { count = 0, last = nil, byKind = {} }
SU.stageClockMs = function()
	local fn = rawget(_G, "debugprofilestop")
	if type(fn) == "function" then
		local ok, v = pcall(fn)
		if ok and type(v) == "number" and v == v then return v end
	end
	local clk = rawget(_G, "os") and os.clock
	if type(clk) == "function" then return clk() * 1000 end
	return 0
end
SU.stageSwitchBegin = function()
	local P = SU.perf
	local sg = T.Settings and T.Settings.GetLowGraphicsStats and T.Settings.GetLowGraphicsStats() or nil
	return {
		t = SU.stageClockMs(),
		poolCreated = P.poolCreated or 0,
		point = P.pointUpdates or 0,
		text = P.textUpdates or 0,
		lowWrites = sg and sg.writeCalls or 0,
		lowApplies = sg and sg.applyCount or 0,
		lowRestores = sg and sg.restoreCount or 0,
	}
end
SU.stageSwitchEnd = function(kind, sid, b)
	local P = SU.perf
	local sg = T.Settings and T.Settings.GetLowGraphicsStats and T.Settings.GetLowGraphicsStats() or nil
	local e = {
		kind = kind, stage = sid,
		durationMs = SU.stageClockMs() - (b and b.t or 0),
		poolCreated = (P.poolCreated or 0) - (b and b.poolCreated or 0),
		pointUpdates = (P.pointUpdates or 0) - (b and b.point or 0),
		textUpdates = (P.textUpdates or 0) - (b and b.text or 0),
		cvarWrites = (sg and sg.writeCalls or 0) - (b and b.lowWrites or 0),
		lowGfxApplies = (sg and sg.applyCount or 0) - (b and b.lowApplies or 0),
		lowGfxRestores = (sg and sg.restoreCount or 0) - (b and b.lowRestores or 0),
		warmAdded = preloadStats.added or 0,
		warmRebound = preloadStats.rebound or 0,
		warmRemoved = preloadStats.removed or 0,
		gcRuns = SU.gc.runs or 0,
	}
	local st = SU.stageSwitch
	st.count = (st.count or 0) + 1
	st.last = e
	st.byKind[kind] = e
	return e
end
-- Incremental stage-switch resource loading (0.73.0): when a switch happens
-- while pools from a previous run exist, rebinding every pooled texture to
-- the new stage's sheets (hundreds of SetTexture calls) is spread over update
-- ticks with a visible footer Loading progress instead of blocking one frame.
-- Starting/opening/replaying flushes any remainder first so gameplay never
-- draws a stale sheet; tiny menu switches (no pools) complete immediately.
SU.STAGE_LOAD_BUDGET = 32
SU.stageLoad = {
	active = false, stage = nil, jobs = nil, jobIndex = 1,
	poolTotal = 0, poolDone = 0, jobsTotal = 0, jobsDone = 0,
	frames = 0, totalOps = 0, lastFrameOps = 0, maxFrameOps = 0,
	flushOps = 0, lastStage = nil, lastResult = nil,
}
SU.cancelStageLoad = function()
	local sl = SU.stageLoad
	sl.active = false
	sl.stage = nil
	sl.jobs = nil
	sl.jobIndex = 1
end
SU.beginStageLoad = function(stageId, jobs)
	local sl = SU.stageLoad
	sl.active = false
	sl.stage = nil
	sl.jobs = nil
	sl.jobIndex = 1
	if type(jobs) ~= "table" or #jobs == 0 then
		sl.lastStage = stageId
		sl.lastResult = nil
		return false
	end
	local total = 0
	for i = 1, #jobs do
		local job = jobs[i]
		local n = job.pool and type(job.pool.items) == "table" and #job.pool.items or 0
		job.index = 1
		job.count = n
		total = total + n
	end
	sl.active = true
	sl.stage = stageId
	sl.jobs = jobs
	sl.jobIndex = 1
	sl.poolTotal = total
	sl.poolDone = 0
	sl.jobsTotal = #jobs
	sl.jobsDone = 0
	sl.frames = 0
	sl.totalOps = 0
	sl.lastFrameOps = 0
	sl.maxFrameOps = 0
	sl.flushOps = 0
	sl.lastStage = stageId
	sl.lastResult = nil
	return true
end
SU.processStageLoad = function(budget, isFlush)
	local sl = SU.stageLoad
	if not sl.active or not sl.jobs then return 0 end
	budget = tonumber(budget) or SU.STAGE_LOAD_BUDGET
	local jobs = sl.jobs
	local idx = sl.jobIndex or 1
	local used = 0
	while idx <= #jobs do
		local job = jobs[idx]
		local pool = job.pool
		local path = job.path
		local items = pool and pool.items
		local n = job.count or (type(items) == "table" and #items or 0)
		local i = job.index or 1
		while i <= n do
			local t = items and items[i]
			if t then
				if t.SetTexture then t:SetTexture(path) end
				if t._shown then t:Hide(); t._shown = false end
				t._bToken = nil
			end
			i = i + 1
			used = used + 1
			sl.poolDone = sl.poolDone + 1
			if not isFlush and used >= budget then break end
		end
		job.index = i
		if i > n then
			if pool then
				pool.path = path
				pool.shown = 0
				pool.epoch = SU.sheetEpoch
			end
			sl.jobsDone = sl.jobsDone + 1
			idx = idx + 1
		end
		if not isFlush and used >= budget then break end
	end
	sl.jobIndex = idx
	sl.totalOps = sl.totalOps + used
	if isFlush then
		sl.flushOps = sl.flushOps + used
	else
		sl.frames = sl.frames + 1
		sl.lastFrameOps = used
		if used > sl.maxFrameOps then sl.maxFrameOps = used end
	end
	if idx > #jobs then
		sl.active = false
		sl.stage = nil
		sl.jobs = nil
		sl.jobIndex = 1
		sl.lastResult = {
			stage = sl.lastStage, poolTotal = sl.poolTotal, poolDone = sl.poolDone,
			jobsTotal = sl.jobsTotal, jobsDone = sl.jobsDone,
			frames = sl.frames, totalOps = sl.totalOps,
			maxFrameOps = sl.maxFrameOps, flushOps = sl.flushOps,
		}
		if SU.refreshFooterSafe then SU.refreshFooterSafe() end
	end
	return used
end
SU.flushStageLoad = function()
	local sl = SU.stageLoad
	if not sl.active then return 0 end
	local used = SU.processStageLoad(math.huge, true)
	if SU.refreshFooterSafe then SU.refreshFooterSafe() end
	return used
end
-- Closed-window memory release state/counters (0.50.0): closing the play
-- window releases every pooled texture/region, warm sheet texture, cache,
-- stage/ANM/background reference immediately and forces a Lua GC pass;
-- play.gcDelay (default 0) is only an optional follow-up idle collect grace.
Play.DEFAULT_GC_DELAY = 0
SU.gc = {
	delay = 0, pending = false, elapsed = 0, runs = 0,
	freedPools = 0, freedTextures = 0, freedWarm = 0,
	freedSpriteFiles = 0, freedBgJobs = 0,
	freedSheetEntries = 0, freedHudKeys = 0, freedFooterKeys = 0,
	last = nil,
}
SU.gcFrame = nil
SU.mem = { luaKB = 0, baselineKB = 0, addonKB = 0, lastClosedKB = 0 }
-- Optional in-game FPS readout (0.59.0, play-window render rate 0.65.0):
-- persistent play.showFps (default off), 0.5 s throttled measurement of the
-- addon's own Play.Render frames over elapsed play-window time on a tiny
-- hidden-until-enabled root ticker, no per-frame churn/allocations/string
-- builds and nothing shown while off.
SU.fps = {
	label = nil, ticker = nil, timer = 0, interval = 0.5,
	raw = 0, lastText = "", lastRounded = nil, shown = false,
	tickerShown = false, frames = 0, windowStart = 0, phaseKey = nil,
}
-- Music room and ending panel widgets/state (tables keep the module within
-- Lua 5.1's 200-local limit).
SU.musicUI = { panel = nil, buttons = {}, tracks = {}, index = 1, playing = false, currentPath = nil }
SU.endingUI = { panel = nil, buttons = {}, kind = nil, page = 1, data = nil, availableKind = nil }
-- Replay state/UI (kept in one table so the module stays within Lua 5.1's
-- 200-local limit): mode "record" while a live run records inputs, "play"
-- during replay playback, nil otherwise.
local replayUI = {
	buttons = {}, mode = nil, recorder = nil, player = nil,
	record = nil, committed = false, lastResult = nil, index = 1,
	verify = nil, lastVerification = nil,
}
-- Manual save-slot panel state (kept in one table for the 200-local limit).
SU.slotUI = {
	panel = nil, buttons = {}, index = 1,
	title = nil, desc = nil, countLabel = nil, nameLabel = nil, nameInput = nil,
}
-- In-game leaderboard panel state (cached peer scores exchanged over WoW
-- addon messages; no backend). Kept in a table for the 200-local limit.
SU.boardUI = {
	panel = nil, buttons = {}, rows = {}, highlights = {}, selectHighlight = nil,
	rowButtons = {}, watch = nil,
	board = "guild", stage = 1, diff = 1, page = 1, flash = nil,
	selected = 1, verifyResults = {},
	lastQuery = nil, title = nil, stageLabel = nil, diffLabel = nil,
	status = nil, pageLabel = nil, note = nil, lastStage = 1, campaignBtn = nil,
}

local data, stageData, sim, combat, visual
local activeStageId = 1
local activeCharacter, activeShotType = 0, 0 -- 0 Reimu/1 Marisa, 0 A/1 B
local activeDifficulty = 1 -- 0 Easy, 1 Normal, 2 Hard, 3 Lunatic
local DIFFICULTY_NAMES = { [0] = "Easy", [1] = "Normal", [2] = "Hard", [3] = "Lunatic", [4] = "Extra" }
local lastRenderStats = {}
local phase = "hidden" -- hidden | menu | playing | paused | gameover | clear
local capturing = false
local held = {}
local accumulator, clearTicks = 0, 0
local uiTimer = 0
local currentMusic, musicWarned = nil, false

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function persistSelection(key, value)
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) == "table" and type(db.play) == "table" then
		db.play[key] = value
	end
end

-- Extra unlock / practice toggle / campaign helpers (plain booleans in FlightpathTouhouDB.play).
function SU.extraUnlocked()
	return T.Settings and T.Settings.GetExtraUnlocked and T.Settings.GetExtraUnlocked() or false
end

function SU.stageAllowed(id)
	id = tonumber(id) or activeStageId or 1
	if id >= 7 then return SU.extraUnlocked() end
	return true
end

function SU.practiceSetting()
	return T.Settings and T.Settings.GetPractice and T.Settings.GetPractice() or false
end

function SU.practiceAllowedFor(sid)
	return ((tonumber(sid) or activeStageId) or 1) < 7
end

function SU.practiceMenuActive()
	return SU.practiceSetting() and SU.practiceAllowedFor(activeStageId)
end

function SU.campaignSetting()
	return T.Settings and T.Settings.GetCampaign and T.Settings.GetCampaign() or false
end

function SU.campaignAllowedFor(sid)
	return ((tonumber(sid) or activeStageId) or 1) <= 6
end

function SU.campaignMenuActive()
	return SU.campaignSetting() and SU.campaignAllowedFor(activeStageId)
end

-- Only two run modes: Arcade and Campaign. Practice is an independent toggle
-- (shown as a Practice tag on HUD/cards/menu when enabled).
function SU.modeName()
	if SU.campaignMenuActive() then return "Campaign" end
	return "Arcade"
end

function SU.modeKey()
	if SU.campaignMenuActive() then return "campaign" end
	return "arcade"
end

function SU.practiceRunActive()
	if sim and (phase == "playing" or phase == "paused" or phase == "gameover" or phase == "clear") then
		return saveState.practice == true
	end
	return SU.practiceMenuActive()
end

function SU.isReplayActive()
	return saveState.replay == true or replayUI.mode == "play"
end

function SU.runContinued()
	if sim and (tonumber(sim.continues) or 0) > 0 then return true end
	return saveState.continued == true
end

SU.CAMPAIGN_TRANSITION_SECONDS = 2.0

function SU.nextCampaignSeed(seed)
	seed = floor(tonumber(seed) or 0) % 65536
	if seed < 0 then seed = seed + 65536 end
	return floor((seed * 1103515245 + 12345) % 65536)
end

-- Simulation tick for replay recording/playback: single-stage/arcade uses
-- sim.tick; campaign uses a global tick that continues across staged clears.
function SU.runTick()
	if saveState.campaign then
		return floor(tonumber(saveState.campaignTick) or 0)
	end
	return floor(tonumber(sim and sim.tick) or 0)
end

-- Finish an in-progress peer-replay verification as unverified when the
-- playback is abandoned (restart/stage switch/close) rather than reaching the
-- end/clear/game-over result.
function SU.abandonVerification(status)
	local verify = replayUI.verify
	if not verify then return end
	status = status or "unverified"
	local ver = {
		status = status, reportedScore = verify.reportedScore or 0,
		replayScore = verify.replayScore or 0, actualScore = nil,
		checksum = verify.checksum, board = verify.board, key = verify.key,
		name = verify.name, realm = verify.realm, stage = verify.stage,
		diff = verify.diff, reason = status, metaOnly = false,
	}
	replayUI.verify = nil
	replayUI.lastVerification = ver
	if verify.cacheKey then SU.boardUI.verifyResults[verify.cacheKey] = ver end
	SU.boardUI.flash = "Unverified: replay playback did not finish"
end

function SU.advanceDialogue()
	if not sim or not sim.msgActive then return end
	if replayUI.mode == "record" and replayUI.recorder and T.Replay then
		T.Replay.RecordAdvance(replayUI.recorder, SU.runTick())
	end
	sim.msgActive = false
	sim.msgAdvances = (sim.msgAdvances or 0) + 1
end

function SU.selectableStages()
	local all = Play.ListStages and Play.ListStages() or {}
	if SU.extraUnlocked() then return all end
	local out = {}
	for i = 1, #all do
		if SU.stageAllowed(all[i]) then out[#out + 1] = all[i] end
	end
	return out
end

function SU.startLabel(sid)
	sid = sid or activeStageId or 1
	local practice = SU.practiceMenuActive() and " (Practice)" or ""
	if SU.campaignMenuActive() then return "Start Campaign" .. practice end
	return "Start Stage " .. sid .. practice
end



local function shotName(character, shotType)
	character = tonumber(character or activeCharacter) or 0
	shotType = tonumber(shotType or activeShotType) or 0
	if character == 1 then return shotType == 1 and "MarisaB" or "MarisaA" end
	return shotType == 1 and "ReimuB" or "ReimuA"
end

local difficultyName
local function setupTag()
	local sid = (stageData and stageData.id) or activeStageId
	return difficultyName(sid) .. "  -  " .. shotName()
end

local function resolveStage(d, id)
	if type(d) ~= "table" then return nil end
	id = tonumber(id) or activeStageId or 1
	if type(d.stages) == "table" and d.stages[id] then return d.stages[id] end
	if id == 1 and d.stage1 then return d.stage1 end
	return nil
end

local function ensureData()
	if data and stageData then return data end
	if not T.Stage1 or type(T.Stage1.LoadPack) ~= "function" then return nil end
	local d = T.Stage1.LoadPack()
	if d then
		if not stageRestored then
			stageRestored = true
			local db = rawget(_G, "FlightpathTouhouDB")
			local saved = type(db) == "table" and type(db.play) == "table" and tonumber(db.play.stage) or nil
			if saved and resolveStage(d, saved) and SU.stageAllowed(saved) then activeStageId = saved end
			local savedDiff = type(db) == "table" and type(db.play) == "table" and tonumber(db.play.difficulty) or nil
			if savedDiff and savedDiff >= 0 and savedDiff <= 3 then activeDifficulty = floor(savedDiff) end
			local savedChar = type(db) == "table" and type(db.play) == "table" and tonumber(db.play.character) or nil
			if savedChar == 0 or savedChar == 1 then activeCharacter = floor(savedChar) end
			local savedShot = type(db) == "table" and type(db.play) == "table" and tonumber(db.play.shot) or nil
			if savedShot == 0 or savedShot == 1 then activeShotType = floor(savedShot) end
		end
		local s = resolveStage(d, activeStageId)
		if not s then
			activeStageId = 1
			s = resolveStage(d, 1)
		end
		if s then data = d; stageData = s end
		SU.sheetCacheByStage = SU.sheetCacheByStage or {}
		SU.refreshDrawSheetCache()
	end
	return data
end

local function refreshStageData(deferPoolJobs)
	if not data then ensureData() end
	if not data then return nil end
	local prev = stageData
	local s = resolveStage(data, activeStageId)
	stageData = s
	-- Only rebuild/rebind the sheet caches when the selected stage data
	-- actually changes; Restart/Open on the same stage reuse the cached
	-- tables and keep the current sheet epoch. When deferPoolJobs is true
	-- refreshDrawSheetCache returns pooled-texture rebind jobs instead of
	-- applying them synchronously (spread across ticks by the stage loader).
	if s ~= prev or SU.sheetStageData ~= s then
		SU.pendingPoolJobs = SU.refreshDrawSheetCache(deferPoolJobs == true)
	else
		SU.pendingPoolJobs = nil
	end
	return stageData
end

local function formatScore(n)
	n = math.floor(tonumber(n) or 0)
	local sign = n < 0 and "-" or ""
	local s = tostring(math.abs(n))
	local out = ""
	while #s > 3 do
		out = "," .. s:sub(-3) .. out
		s = s:sub(1, -4)
	end
	return sign .. s .. out
end

function SU.saveStageExists(id)
	local d = ensureData()
	return d ~= nil and resolveStage(d, id) ~= nil
end

function SU.currentSave()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.Read) then return nil end
	return T.Save.Read(db, SU.saveStageExists)
end

local function saveDifficultyName(save)
	if (tonumber(save.stage) or 1) >= 7 then return "Extra" end
	return DIFFICULTY_NAMES[tonumber(save.difficulty) or 1] or "Normal"
end

local function saveShotName(save)
	return shotName(save.character, save.shot)
end

function SU.saveSummaryLine(save)
	local extra = ""
	if save.state then extra = string.format("  -  Tick %d (mid-stage checkpoint)", floor(save.tick or 0)) end
	local cont = floor(tonumber(save.continues) or 0)
	if cont > 0 then
		extra = extra .. "  -  Continued  -  Continues used: " .. cont
	end
	local campaign = save.campaign == true and "Campaign  -  " or ""
	return string.format("%sStage %d  -  %s  -  %s  -  Score %s  Lives %d  Bombs %d  Power %d%s",
		campaign, save.stage, saveDifficultyName(save), saveShotName(save), formatScore(save.score),
		save.lives, save.bombs, save.power, extra)
end

function SU.saveSummary(save)
	local extra = ""
	if save.state then extra = string.format("   Tick %d", floor(save.tick or 0)) end
	local cont = floor(tonumber(save.continues) or 0)
	if cont > 0 then extra = extra .. "   Continues used: " .. cont end
	return string.format("Saved run: %s\nScore %s   Lives %d   Bombs %d   Power %d%s",
		string.format("Stage %d  -  %s  -  %s", save.stage, saveDifficultyName(save), saveShotName(save)),
		formatScore(save.score), save.lives, save.bombs, save.power, extra)
end

function SU.currentKeys()
	if T.Settings and T.Settings.Keys then return T.Settings.Keys() end
	return { up = "UP", down = "DOWN", left = "LEFT", right = "RIGHT",
		shoot = "Z", bomb = "X", focus = "LSHIFT", pause = "P" }
end

function SU.keyLabel(key)
	if T.Settings and T.Settings.KeyLabel then return T.Settings.KeyLabel(key) end
	return tostring(key or "?")
end

function SU.keyHelpParts()
	local keys = SU.currentKeys()
	local isDefaultMove = keys.up == "UP" and keys.down == "DOWN"
		and keys.left == "LEFT" and keys.right == "RIGHT"
	local move = isDefaultMove and "Arrows/WASD"
		or (SU.keyLabel(keys.up) .. "/" .. SU.keyLabel(keys.left) .. "/" .. SU.keyLabel(keys.down) .. "/" .. SU.keyLabel(keys.right))
	return move, SU.keyLabel(keys.shoot), SU.keyLabel(keys.bomb), SU.keyLabel(keys.focus), SU.keyLabel(keys.pause), keys
end

local function stageInfo()
	local sd = stageData or (data and resolveStage(data, activeStageId))
	local sid = sd and sd.id or activeStageId
	local std = sd and sd.std or {}
	local raw = tostring(std.stageName or ("Stage " .. tostring(sid)))
	local display = T.StageDisplayName and T.StageDisplayName(sid, raw) or raw
	local short = display:match("～%s*(.+)$") or display
	return sid, short, display
end

difficultyName = function(sid)
	if sid == nil then sid = stageInfo() end
	if (tonumber(sid) or 1) >= 7 then return "Extra" end
	return DIFFICULTY_NAMES[activeDifficulty] or "Normal"
end

function SU.hudTag(sid)
	local base = difficultyName(sid) .. "  -  " .. shotName()
	local activeRun = sim ~= nil and (phase == "playing" or phase == "paused" or phase == "gameover" or phase == "clear")
	local campaign = activeRun and saveState.campaign == true or ((not activeRun) and SU.campaignMenuActive())
	local practice = SU.practiceRunActive()
	if campaign then base = "Stage " .. tostring(sid) .. "  -  " .. base end
	if SU.isReplayActive() then
		local prefix = "Replay"
		if campaign then prefix = prefix .. "  -  Campaign" end
		if practice then prefix = prefix .. "  -  Practice" end
		if SU.runContinued() then prefix = prefix .. "  -  Continued" end
		return prefix .. "  -  " .. base
	end
	if practice then
		if campaign then
			local out = "Campaign  -  " .. base .. "  -  Practice"
			if SU.runContinued() then out = out .. "  -  Continued" end
			return out
		end
		if SU.runContinued() then return "Practice  -  Continued  -  " .. base end
		return "Practice  -  " .. base
	end
	if campaign then
		if SU.runContinued() then return "Campaign  -  Continued  -  " .. base end
		return "Campaign  -  " .. base
	end
	if SU.runContinued() then return "Continued  -  " .. base end
	return base
end

local function selectedDifficultyFor(sid)
	if (tonumber(sid) or 1) >= 7 then return 4 end
	return activeDifficulty
end

local function playerAnmKey()
	return activeCharacter == 1 and "player_marisa" or "player"
end

local function characterFaceKeys(character)
	character = tonumber(character or activeCharacter) or 0
	if character == 1 then
		return { "face_chara_m_a", "face_chara_m_b", "face_chara_m_c" }
	end
	return { "face_chara_a", "face_chara_b", "face_chara_c" }
end

local function stageSheets()
	if stageData and stageData.sheets then return stageData.sheets end
	return data and data.sheets
end

-- Text cells may live on paginated atlases (text, text2, ...). Return the
-- sheet table and pool key for a cell's page.
local function textSheetForCell(sheets, cell)
	local page = (cell and tonumber(cell.page)) or 1
	local key = (page == 1) and "text" or ("text" .. tostring(page))
	return sheets and (sheets[key] or sheets.text), key
end

local function stageAudio()
	if stageData and stageData.audio then return stageData.audio end
	return data and data.audio
end

local function setText(fs, text)
	if fs._text ~= text then
		fs._text = text
		fs:SetText(text)
		SU.perf.textUpdates = SU.perf.textUpdates + 1
	end
end

-- Score records (0.28.0): high scores per shot x difficulty and the stage
-- practice best table (pscr), persisted by T.Scores in SavedVariables.
function SU.diffKeyFor(sid)
	sid = tonumber(sid) or (stageData and stageData.id) or activeStageId or 1
	return DIFFICULTY_NAMES[selectedDifficultyFor(sid)] or "Normal"
end

function SU.highScoreForSelection(sid, shot, diff)
	local Scores = T.Scores
	if not Scores then return 0 end
	sid = tonumber(sid) or (stageData and stageData.id) or activeStageId or 1
	shot = shot or shotName()
	diff = diff or SU.diffKeyFor(sid)
	local practice = SU.practiceMenuActive and SU.practiceMenuActive() or false
	local campaign = SU.campaignMenuActive and SU.campaignMenuActive() or false
	return Scores.HighScoreForRun(shot, diff, sid, practice, campaign) or 0
end

function SU.updateHudHigh()
	if not hud or not hud.high then return end
	local value
	if sim then
		value = sim.highScore or 0
	else
		value = SU.highScoreForSelection()
	end
	setText(hud.high, "High " .. formatScore(value))
end

-- Continues counter (practice-only Continue feature). Blank when 0 or on
-- the menu; updated immediately on Continue/campaign carry/resume/replay.
function SU.updateHudContinues()
	if not hud or not hud.continues then return false end
	local hc = SU.hudCache
	local n = sim and floor(tonumber(sim.continues) or 0) or 0
	if n < 0 then n = 0 end
	local text = n > 0 and ("Continues " .. n) or ""
	if hc.continues == n and hc.continuesText == text then return false end
	hc.continues = n
	hc.continuesText = text
	setText(hud.continues, text)
	return true
end

function SU.scoreSummaryLines(sid, shot, diff)
	local Scores = T.Scores
	if not Scores then return "" end
	sid = tonumber(sid) or (stageData and stageData.id) or activeStageId or 1
	shot = shot or shotName()
	diff = diff or SU.diffKeyFor(sid)
	if SU.campaignMenuActive and SU.campaignMenuActive() then
		local campHigh = Scores.GetCampaignHighScore(shot, diff) or 0
		local text = "\nCampaign high score (" .. diff .. " - " .. shot .. "): " .. formatScore(campHigh)
		if SU.practiceMenuActive and SU.practiceMenuActive() and sid >= 1 and sid <= 6 and diff ~= "Extra" then
			local best = Scores.GetPscr(shot, sid, diff)
			text = text .. "\nPractice best Stage " .. sid .. " (" .. diff .. " - " .. shot .. "): " ..
				(best > 0 and formatScore(best) or "none")
		end
		return text
	end
	local high = Scores.GetHighScore(shot, diff)
	local text = "\nHigh score (" .. diff .. " - " .. shot .. "): " .. formatScore(high)
	if sid >= 1 and sid <= 6 and diff ~= "Extra" then
		local best = Scores.GetPscr(shot, sid, diff)
		text = text .. "\nPractice best Stage " .. sid .. " (" .. diff .. " - " .. shot .. "): " ..
			(best > 0 and formatScore(best) or "none")
	end
	return text
end

function SU.disqualifiedScoreResult()
	local sid = (stageData and stageData.id) or activeStageId or 1
	local practice = saveState.practice == true
	local shot = shotName(activeCharacter, activeShotType)
	local diff = SU.diffKeyFor(sid)
	local campaign = saveState.campaign == true
	local result = {
		shot = shot, difficulty = diff, stage = sid,
		score = floor(tonumber(sim and sim.score) or 0),
		practice = practice, campaign = campaign, continued = true, disqualified = true,
		pscrUpdated = false, pscrScore = 0,
		highScore = 0, highRank = nil, highEntry = nil,
	}
	if T.Scores then
		if not campaign then
			result.pscrScore = (sid >= 1 and sid <= 6 and diff ~= "Extra")
				and (T.Scores.GetPscr(shot, sid, diff) or 0) or 0
			if not practice then result.highScore = T.Scores.GetHighScore(shot, diff) or 0 end
		else
			result.highScore = T.Scores.GetCampaignHighScore(shot, diff) or 0
		end
	end
	return result
end

function SU.recordRun(opts)
	if not sim or not T.Scores then return nil end
	if saveState.replay then return nil end
	if saveState.recorded then return saveState.lastScoreResult end
	saveState.recorded = true
	local sid = (stageData and stageData.id) or activeStageId or 1
	local practice = saveState.practice == true
	local continued = (tonumber(sim.continues) or 0) > 0
	saveState.continued = continued or saveState.continued == true
	if continued then
		-- Continued runs are disqualified: no high score, no pscr update, no
		-- leaderboard record or broadcast.
		local result = SU.disqualifiedScoreResult()
		saveState.lastScoreResult = result
		return result
	end
	local campaign = saveState.campaign == true
	local result = T.Scores.RecordRun({
		shot = shotName(activeCharacter, activeShotType),
		difficulty = SU.diffKeyFor(sid),
		stage = sid,
		score = sim.score or 0,
		practice = practice,
		campaign = campaign,
		name = T.Scores.GetPlayerName(),
	})
	if result and not practice and result.highScore and (sim.highScore or 0) < result.highScore then
		sim.highScore = result.highScore
	end
	if result and T.Leaderboard and T.Leaderboard.OnScoreRecorded then
		if opts and opts.deferBroadcast then
			saveState.pendingBroadcast = result
		else
			T.Leaderboard.OnScoreRecorded(result)
		end
	end
	saveState.lastScoreResult = result
	return result
end

function SU.flushPendingBroadcast()
	local result = saveState.pendingBroadcast
	saveState.pendingBroadcast = nil
	if result and T.Leaderboard and T.Leaderboard.OnScoreRecorded then
		T.Leaderboard.OnScoreRecorded(result)
	end
end

function SU.scoreResultLines(result)
	if not result or not T.Scores then return "" end
	if result.continued or result.disqualified then
		return "\n\nContinued - score does not count."
	end
	local shot = result.shot or shotName(activeCharacter, activeShotType)
	local diff = result.difficulty or SU.diffKeyFor(activeStageId)
	local text = ""
	if result.practice then
		if result.stage >= 1 and result.stage <= 6 and diff ~= "Extra" then
			text = "\n\nPractice best Stage " .. tostring(result.stage) .. " (" .. diff .. " - " .. shot .. "): " ..
				formatScore(result.pscrScore or 0)
			if result.pscrUpdated then text = text .. "  (new practice best!)" end
		end
		return text
	end
	if result.campaign then
		text = "\n\nCampaign high score (" .. diff .. " - " .. shot .. "): " .. formatScore(result.highScore or 0)
		if result.highRank and result.highEntry then
			text = text .. "\nNew campaign high score!  Rank #" .. tostring(result.highRank) .. " - " ..
				formatScore(result.highEntry.score) .. " (" .. tostring(result.highEntry.name) .. ")"
		end
		return text
	end
	do
		text = text .. "\n\nHigh score (" .. diff .. " - " .. shot .. "): " .. formatScore(result.highScore or 0)
		if result.highRank and result.highEntry then
			text = text .. "\nNew high score!  Rank #" .. tostring(result.highRank) .. " - " ..
				formatScore(result.highEntry.score) .. " (" .. tostring(result.highEntry.name) .. ")"
		end
		if result.pscrScore ~= nil and result.pscrScore > 0 and result.stage >= 1 and result.stage <= 6 and diff ~= "Extra" then
			text = text .. "\nStage best Stage " .. tostring(result.stage) .. " (" .. diff .. " - " .. shot .. "): " .. formatScore(result.pscrScore)
		end
	end
	return text
end

local function stageChoiceText()
	local sid, shortName = stageInfo()
	local list = SU.selectableStages()
	if #list == 0 then list = { sid } end
	local idx = 1
	for i = 1, #list do
		if list[i] == sid then idx = i; break end
	end
	return string.format("Stage %d of %d  -  %s", sid, #list, shortName), idx, list
end

local function cycleStage(dir)
	local list = SU.selectableStages()
	if #list <= 1 then return end
	local cur = Play.GetStage and Play.GetStage() or activeStageId
	local idx = 1
	for i = 1, #list do
		if list[i] == cur then idx = i; break end
	end
	local nxt = ((idx - 1 + dir) % #list) + 1
	Play.SetStage(list[nxt])
end

-- Deterministic approximate text metrics for fitting the card/selector labels
-- to their available space without relying on WoW's async font measurement
-- (and so mock tests can assert non-overlapping layout).
function SU.measureText(text, template)
	local size = 11
	if template == "GameFontNormalLarge" then size = 15
	elseif template == "GameFontNormalSmall" then size = 10 end
	text = tostring(text or "")
	local total = 0
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local b = string.byte(ch, 1) or 0
		if b < 128 then
			if ch == " " then total = total + size * 0.30
			elseif ch == "i" or ch == "l" or ch == "I" or ch == "." or ch == ","
				or ch == ":" or ch == "'" or ch == "!" or ch == ";" or ch == "|" then
				total = total + size * 0.28
			elseif ch == "m" or ch == "w" or ch == "M" or ch == "W" then
				total = total + size * 0.86
			elseif ch:match("%u") then
				total = total + size * 0.68
			else
				total = total + size * 0.54
			end
		else
			total = total + size * 1.0
		end
	end
	return total
end

function SU.fitText(text, maxWidth, template)
	text = tostring(text or "")
	if SU.measureText(text, template) <= maxWidth then return text end
	local ellipsis = "..."
	local maxBody = maxWidth - SU.measureText(ellipsis, template)
	if maxBody <= 0 then return ellipsis end
	local out = ""
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		if SU.measureText(out .. ch, template) > maxBody then break end
		out = out .. ch
	end
	out = out:gsub("%s+$", "")
	if out == "" then return ellipsis end
	return out .. ellipsis
end

function SU.wrapLineCount(text, maxWidth, template)
	text = tostring(text or "")
	local total = 0
	for rawLine in (text .. "\n"):gmatch("(.-)\n") do
		if rawLine == "" then
			total = total + 1
		else
			local lines = 1
			local cur = ""
			for word in rawLine:gmatch("%S+") do
				local candidate = (cur == "") and word or (cur .. " " .. word)
				if SU.measureText(candidate, template) <= maxWidth then
					cur = candidate
				else
					if cur ~= "" then lines = lines + 1 end
					local piece = ""
					for ch in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
						if SU.measureText(piece .. ch, template) > maxWidth and piece ~= "" then
							lines = lines + 1
							piece = ch
						else
							piece = piece .. ch
						end
					end
					cur = piece
				end
			end
			total = total + lines
		end
	end
	return total
end

local function menuDescription(sid, shortName)
	local move, shoot, bomb, focus, pause = SU.keyHelpParts()
	local mode = SU.modeName()
	local text = mode .. "  -  " .. difficultyName(sid) .. " difficulty  -  " .. shotName() ..
		"  -  Stage " .. sid .. " (" .. tostring(shortName or "") .. ")"
	local modeMarker
	if SU.campaignMenuActive() then
		modeMarker = "[Campaign mode: Stages 1-6 in sequence; state carries across stages]"
	else
		modeMarker = "[Arcade mode: single ranked stage run]"
	end
	if SU.practiceMenuActive() then
		modeMarker = modeMarker .. "  [Practice ON: unranked]"
	end
	text = text .. "\n" .. modeMarker
	text = text .. "\n" .. move .. " move  -  " .. shoot .. " shoot (LMB)  -  " ..
		bomb .. " bomb (RMB)  -  " .. focus .. " focus  -  Esc/" .. pause .. " pause"
	text = text .. "\n< Prev / Next > stage  -  < Shot >  -  < Diff >  -  Mode / Practice toggle  -  /fpttouhou practice on|off"
	if (tonumber(sid) or 1) >= 7 then
		if SU.extraUnlocked() then
			text = text .. "\nExtra unlocked: Stage 7 always runs Extra difficulty."
		else
			text = text .. "\nExtra: locked - clear Stage 6 in Arcade on Normal, Hard or Lunatic (or Campaign) or /fpttouhou extra unlock."
		end
	elseif not SU.extraUnlocked() then
		text = text .. "\nExtra: locked (clear Stage 6 in Arcade on Normal, Hard or Lunatic (or Campaign), or /fpttouhou extra unlock)."
	else
		text = text .. "\nExtra: unlocked (Stage 7 available; always Extra difficulty)."
	end
	local s6 = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("stage6")
	local ex = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("extra")
	if T.Settings and T.Settings.GetEndingUnlocked then
		text = text .. "\nEndings: Stage 6 " .. (s6 and "unlocked" or "locked") ..
			", Extra " .. (ex and "unlocked" or "locked") ..
			"  -  Music room (14 tracks)  -  /fpttouhou ending / musicroom"
	end
	text = text .. SU.scoreSummaryLines(sid)
	local save = SU.currentSave()
	local slotInfo = T.Save and T.Save.SlotSummary and T.Save.SlotSummary(rawget(_G, "FlightpathTouhouDB")) or nil
	if save then
		local slotNote = slotInfo and (" (slot: " .. slotInfo.name .. ")") or ""
		text = text .. "\n" .. SU.saveSummary(save) ..
			"\nClick Resume Run to continue" .. slotNote .. ", or Start Stage " .. sid .. " for a new run."
	elseif slotInfo and slotInfo.count > 1 then
		text = text .. "\nActive save slot: " .. slotInfo.name .. " (" ..
			tostring(slotInfo.activeIndex or slotInfo.active or 1) .. " of " .. tostring(slotInfo.count) ..
			") - /fpttouhou slots"
	end
	return text
end

local function refreshSetupChoice()
	if not shotSelectLabel then return end
	setText(shotSelectLabel, shotName())
	local diffLabel = difficultyName()
	setText(diffSelectLabel, diffLabel)
	local sid = (stageData and stageData.id) or activeStageId
	local extra = sid >= 7
	if diffPrevBtn then diffPrevBtn:SetEnabled(not extra) end
	if diffNextBtn then diffNextBtn:SetEnabled(not extra) end
	if shotPrevBtn then shotPrevBtn:SetEnabled(true) end
	if shotNextBtn then shotNextBtn:SetEnabled(true) end
	if SU.practiceBtn then
		local allowed = SU.practiceAllowedFor(sid)
		if allowed then
			SU.practiceBtn:SetLabel("Practice: " .. (SU.practiceMenuActive() and "On" or "Off"))
		else
			SU.practiceBtn:SetLabel("Practice: N/A")
		end
		SU.practiceBtn:SetEnabled(allowed and phase == "menu")
	end
	if SU.modeBtn then
		if SU.campaignAllowedFor(sid) then
			SU.modeBtn:SetLabel("Mode: " .. SU.modeName())
			SU.modeBtn:SetEnabled(phase == "menu")
		else
			SU.modeBtn:SetLabel("Mode: N/A")
			SU.modeBtn:SetEnabled(false)
		end
	end
end

local function refreshStageChoice()
	if not stageSelectLabel then return end
	local text, _, list = stageChoiceText()
	local L = SU.OVERLAY_LAYOUT
	setText(stageSelectLabel, SU.fitText(text, L and L.stageLabelWidth or 420, "GameFontNormal"))
	local enabled = #list > 1
	if stagePrevBtn then stagePrevBtn:SetEnabled(enabled) end
	if stageNextBtn then stageNextBtn:SetEnabled(enabled) end
	refreshSetupChoice()
end

local function refreshSetupLabels()
	if not frame then return end
	local sid = stageInfo()
	if hud and hud.sub then setText(hud.sub, SU.hudTag(sid)) end
	refreshSetupChoice()
	if overlay and overlay:IsShown() and phase == "menu" and overlayDesc then
		overlayDesc:SetText(menuDescription(sid, select(2, stageInfo())))
	end
	if overlay and overlay:IsShown() and (phase == "paused" or phase == "gameover" or phase == "clear") then
		local old = overlayDesc:GetText() or ""
		local tag = setupTag()
		-- Keep the card description's setup tag in sync with the selector.
		local updated = old:gsub("Easy  %-  %w+", tag, 1)
			:gsub("Normal  %-  %w+", tag, 1)
			:gsub("Hard  %-  %w+", tag, 1)
			:gsub("Lunatic  %-  %w+", tag, 1)
			:gsub("Extra  %-  %w+", tag, 1)
		if updated == old then
			updated = old:gsub("Easy difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Normal difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Hard difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Lunatic difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Extra difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
		end
		if updated ~= old then overlayDesc:SetText(updated) end
	end
	SU.updateHudHigh()
	if SU.refreshCharPanel then SU.refreshCharPanel() end
end

local function cycleShot(dir)
	local idx = activeCharacter * 2 + activeShotType
	idx = ((idx + dir) % 4 + 4) % 4
	activeCharacter, activeShotType = floor(idx / 2), idx % 2
	persistSelection("character", activeCharacter)
	persistSelection("shot", activeShotType)
	refreshSetupLabels()
end

local function cycleDifficulty(dir)
	if ((stageData and stageData.id) or activeStageId) >= 7 then return end
	activeDifficulty = ((activeDifficulty + dir) % 4 + 4) % 4
	persistSelection("difficulty", activeDifficulty)
	refreshSetupLabels()
end

local function sheetPath(id)
	local sheets = stageSheets()
	if sheets and sheets[id] then return sheets[id].path end
	return T.ADDON_PATH .. "tex\\backdrop.tga"
end

-- Fast per-stage sheet validity/path caches used by the per-sprite draw path
-- (0.46.0): avoids calling stageSheets()/sheetPath() for every sprite, item,
-- bullet and background cell.
SU.drawSheetValid = {}
SU.drawSheetPath = {}
SU.sheetEpoch = 1
-- Per-stage sheet validity/path tables cache (same stageData table -> reuse
-- already-built tables instead of re-scanning every stage switch). Cleared on
-- closed-window release; per-stage tables are invalidated with the data pack.
SU.sheetCacheByStage = {}
SU.sheetStageData = nil
SU.refreshDrawSheetCache = function(deferPoolJobs)
	local sheets = stageSheets()
	local owner = stageData
	local cached = owner and SU.sheetCacheByStage[owner] or nil
	local valid, paths
	if cached then
		valid, paths = cached.valid, cached.paths
	else
		valid, paths = {}, {}
		if sheets then
			for k, v in pairs(sheets) do
				valid[k] = true
				paths[k] = v.path
			end
		end
		if owner then SU.sheetCacheByStage[owner] = { valid = valid, paths = paths } end
	end
	SU.sheetEpoch = (SU.sheetEpoch or 0) + 1
	SU.drawSheetValid = valid
	SU.drawSheetPath = paths
	SU.sheetStageData = owner
	local jobs = deferPoolJobs and {} or nil
	-- Rebind existing (hidden) pools on a stage switch so they do not keep the
	-- previous stage's TGA file referenced until their next draw. Pools whose
	-- sheet path is unchanged (shared sheets) are skipped; when deferred, the
	-- per-item SetTexture calls are returned as jobs for the bounded loader.
	for _, pool in pairs(pools) do
		if type(pool) == "table" and pool.sheet and not pool.solid then
			local path = paths[pool.sheet]
			if path and pool.path ~= path then
				if jobs then
					local items = pool.items
					if type(items) == "table" and #items > 0 then
						jobs[#jobs + 1] = { pool = pool, path = path }
					else
						pool.path = path
						pool.shown = 0
						pool.epoch = SU.sheetEpoch
					end
				else
					pool.path = path
					local items = pool.items
					if type(items) == "table" then
						for i = 1, #items do
							local t = items[i]
							if t then
								if t.SetTexture then t:SetTexture(path) end
								if t._shown then t:Hide(); t._shown = false end
								t._bToken = nil
							end
						end
					end
					pool.shown = 0
					pool.epoch = SU.sheetEpoch
				end
			elseif path then
				pool.epoch = SU.sheetEpoch
			end
		end
	end
	if jobs then return jobs end
end

-- Both enemy ANM files are loaded at the same source offset (ANM_OFFSET_ENEMY),
-- so a script id can live in either file (e.g. Stage 6 has 128..138 in
-- stg6enm.anm and 160..165 in stg6enm2.anm). Resolve by actual script table
-- membership rather than by numeric range.
local function enemyAnmFileKey(script)
	script = tonumber(script) or 0
	local e2 = Anm.GetFile("enemies2")
	if e2 and e2.scripts and e2.scripts[script] then return "enemies2" end
	local e1 = Anm.GetFile("enemies")
	if e1 and e1.scripts and e1.scripts[script] then return "enemies" end
	return (script >= 100) and "enemies2" or "enemies"
end

-- WoW loads TGA textures asynchronously on first request. Request every sheet
-- needed by the active stage while the menu/open frame is shown so gameplay
-- never draws an unloaded white sprite or hitches on the first wave/boss.
SU.detachTexture = function(t)
	if not t then return end
	if t._shown ~= nil then t._shown = false end
	t._bToken = nil
	if t.SetTexture then pcall(t.SetTexture, t, nil) end
	if t.Hide then pcall(t.Hide, t) end
	if t.ClearAllPoints then pcall(t.ClearAllPoints, t) end
	-- Detach the region from its parent layer so WoW can free the region
	-- itself (not just the texture file binding) once no Lua reference remains.
	if t.SetParent then pcall(t.SetParent, t, nil) end
end

local function preloadStageTextures()
	if not view then return 0 end
	if not warmFrame then
		warmFrame = CreateFrame("Frame", nil, view)
		warmFrame:SetAllPoints(view)
		warmFrame:SetFrameLevel(view:GetFrameLevel())
		warmFrame:EnableMouse(false)
	end
	if warmFrame.Show then warmFrame:Show() end
	local sheets = stageSheets()
	if not sheets then return 0 end
	local keys = {}
	local wanted = {}
	for k, sh in pairs(sheets) do
		keys[#keys + 1] = k
		if sh and sh.path then wanted[sh.path] = true end
	end
	table.sort(keys)
	-- Drop warm textures from previously selected stages so switching stages
	-- does not accumulate one small texture region per sheet across all 7
	-- stages. Stale regions are reused one-for-one for the new stage's sheet
	-- paths instead of detaching and creating fresh regions, keeping the
	-- region count stable and avoiding a per-switch allocation burst.
	local stale = {}
	for path in pairs(warmTextures) do
		if not wanted[path] then stale[#stale + 1] = path end
	end
	table.sort(stale)
	local spare = {}
	for i = 1, #stale do
		local path = stale[i]
		local t = warmTextures[path]
		warmTextures[path] = nil
		if t then spare[#spare + 1] = t end
	end
	local added, rebound = 0, 0
	local seenPath = {}
	for i = 1, #keys do
		local sh = sheets[keys[i]]
		local path = sh and sh.path
		if path and not seenPath[path] then
			seenPath[path] = true
			if not warmTextures[path] then
				local t = spare[#spare]
				if t then
					spare[#spare] = nil
					t:SetTexture(path)
					if t._shown then t:Hide(); t._shown = false end
					t._bToken = nil
					t:Show()
					t._shown = true
					warmTextures[path] = t
					rebound = rebound + 1
				else
					t = warmFrame:CreateTexture(nil, "ARTWORK")
					t:SetPoint("TOPLEFT", warmFrame, "TOPLEFT", 0, 0)
					t:SetSize(2, 2)
					t:SetTexture(path)
					t:SetTexCoord(0, 0, 1, 0, 0, 1, 1, 1)
					t:SetVertexColor(1, 1, 1, 1)
					t:SetAlpha(0.01)
					t:Show()
					t._shown = true
					warmTextures[path] = t
					added = added + 1
				end
			end
		end
	end
	local removed = 0
	for i = 1, #spare do
		SU.detachTexture(spare[i])
		removed = removed + 1
	end
	preloadStats.stage = activeStageId
	preloadStats.sheets = #keys
	preloadStats.added = added
	preloadStats.rebound = rebound
	preloadStats.removed = removed
	return added + rebound
end

------------------------------------------------------------------------ widgets
local function makeButton(parent, text, width, height, styleName, onClick)
	local style = COLORS[styleName] or COLORS.secondary
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	b:EnableMouse(true)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	local label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("CENTER", b, "CENTER", 0, 0)
	label:SetText(text)
	label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
	b.label, b.bg, b.style = label, bg, style
	b.enabled = true
	local function paint(c) bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
	function b:SetLabel(t)
		if self._label ~= t then self._label = t; label:SetText(t) end
	end
	function b:SetEnabled(enabled)
		enabled = enabled and true or false
		if self.enabled == enabled then return end
		self.enabled = enabled
		self:SetAlpha(enabled and 1 or 0.42)
		paint(enabled and self.style.normal or self.style.pressed)
	end
	b:SetScript("OnEnter", function(self) if self.enabled then paint(self.style.hover) end end)
	b:SetScript("OnLeave", function(self) if self.enabled then paint(self.style.normal) end end)
	b:SetScript("OnMouseDown", function(self) if self.enabled then paint(self.style.pressed) end end)
	b:SetScript("OnMouseUp", function(self) if self.enabled then paint(self.style.hover) end end)
	b:SetScript("OnClick", function(self) if self.enabled and onClick then onClick(self) end end)
	paint(style.normal)
	return b
end

local function label(parent, template, point, x, y, text, color, width)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormal")
	fs:SetPoint(point, parent, point, x, y)
	if width then fs:SetWidth(width) end
	fs:SetText(text or "")
	fs._text = text or ""
	fs:SetTextColor(color[1], color[2], color[3])
	return fs
end

local function newPool(layer, path)
	return { layer = layer, path = path, items = {}, shown = 0 }
end

local function poolCap(pool)
	return (pool and SU.POOL_CAPS[pool.key]) or SU.POOL_CAP_DEFAULT
end

local function poolTake(pool, index)
	local t = pool.items[index]
	if not t then
		if index > poolCap(pool) then
			SU.perf.poolCapped = (SU.perf.poolCapped or 0) + 1
			return nil
		end
		t = pool.layer:CreateTexture(nil, "ARTWORK")
		if pool.solid then
			t:SetColorTexture(1, 1, 1, 1)
			t:SetTexCoord(0, 0, 1, 0, 0, 1, 1, 1)
			t._u0, t._v0, t._u1, t._v1 = 0, 0, 1, 1
			t._blend = "ADD"
			t._wantBlend = "ADD"
			if t.SetBlendMode then
				local ok = pcall(t.SetBlendMode, t, "ADD")
				if not ok then
					pcall(t.SetBlendMode, t, "BLEND")
					t._wantBlend = "BLEND"
				end
			end
		else
			t:SetTexture(pool.path)
			t:SetTexCoord(0, 0, 1, 0, 0, 1, 1, 1)
			t._blend = "BLEND"
			t._wantBlend = "BLEND"
		end
		t:SetSize(16, 16)
		t:SetVertexColor(1, 1, 1, 1)
		t._rot = 0
		t:Hide()
		t._shown = false
		pool.items[index] = t
		SU.perf.poolCreated = SU.perf.poolCreated + 1
	end
	return t
end

local function poolFinish(pool, used)
	if used > #pool.items then used = #pool.items end
	for i = used + 1, pool.shown do
		local t = pool.items[i]
		if t and t._shown then
			t:Hide()
			t._shown = false
			t._bToken = nil
			SU.perf.hideUpdates = SU.perf.hideUpdates + 1
		end
	end
	pool.shown = used
end

local function hideTex(tex)
	if tex and tex._shown then
		tex._shown = false
		tex._bToken = nil
		tex:Hide()
		SU.perf.hideUpdates = SU.perf.hideUpdates + 1
	end
end

local rotationSupported = true
local function setTextureBlend(tex, add)
	local want = add and "ADD" or "BLEND"
	if tex._wantBlend == want then return end
	tex._wantBlend = want
	SU.perf.blendUpdates = SU.perf.blendUpdates + 1
	if tex.SetBlendMode then
		local ok = pcall(tex.SetBlendMode, tex, want)
		if not ok and add then
			pcall(tex.SetBlendMode, tex, "BLEND")
			tex._wantBlend = "BLEND"
		end
	end
end

local function setTextureRotation(tex, angle)
	angle = -angle
	if tex._rot == angle then return end
	tex._rot = angle
	SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
	if rotationSupported and tex.SetRotation then
		local ok = pcall(tex.SetRotation, tex, angle)
		if not ok then rotationSupported = false end
	end
end

-- Nested layer -> sheet pool lookup avoids building a fresh "layer:sheet"
-- concatenated key string on every rendered sprite (0.46.0). The public
-- pools map keeps the historical "layer:sheet" keys for diagnostics/tests.
SU.poolLookup = SU.poolLookup or {}
SU.allPools = SU.allPools or {}
SU.allPoolCount = SU.allPoolCount or 0
SU.nextPoolId = SU.nextPoolId or 0
local drawCounts = {}

SU.registerPool = function(pool, layerKey, sheetKey, key)
	SU.nextPoolId = SU.nextPoolId + 1
	pool.id = SU.nextPoolId
	pool.key = key
	drawCounts[pool.id] = 0
	if layerKey and sheetKey then
		local byLayer = SU.poolLookup[layerKey]
		if not byLayer then
			byLayer = {}
			SU.poolLookup[layerKey] = byLayer
		end
		byLayer[sheetKey] = pool
	end
	SU.allPoolCount = SU.allPoolCount + 1
	SU.allPools[SU.allPoolCount] = pool
end

local function getPool(layerKey, sheetKey)
	local byLayer = SU.poolLookup[layerKey]
	local pool = byLayer and byLayer[sheetKey]
	local epoch = SU.sheetEpoch
	if pool and pool.epoch == epoch then return pool end
	local path = SU.drawSheetPath[sheetKey] or sheetPath(sheetKey)
	if not pool then
		local key = layerKey .. ":" .. sheetKey
		pool = newPool(layers[layerKey] or entityLayer, path)
		pool.sheet = sheetKey
		pools[key] = pool
		SU.registerPool(pool, layerKey, sheetKey, key)
	elseif pool.path ~= path then
		-- The layer:sheet key is shared across stages (enemies, enemies2,
		-- face_stage_a, fx_cloud, bg_objects...). Rebind every existing pooled
		-- texture to the new stage's sheet instead of drawing stale sprites
		-- from the previously played stage.
		pool.path = path
		for i = 1, #pool.items do
			local t = pool.items[i]
			t:SetTexture(path)
			if t._shown then t:Hide(); t._shown = false end
			t._bToken = nil
		end
		pool.shown = 0
	end
	pool.epoch = epoch
	return pool
end

-- Pooled textures are created lazily by the draw path (no menu prewarm):
-- opening the menu allocates only the tiny warm sheet textures used to load
-- the active stage's TGAs asynchronously, and gameplay creates only the
-- textures its visible sprites/background cells actually draw (bounded by
-- SU.POOL_CAPS). This cuts the old 1,105-region menu prewarm to 0 pooled
-- regions and keeps the closed-window footprint small.
local function prewarmPools()
	return 0
end

------------------------------------------------------------------------ closed-window delayed GC
-- Runs only while the play window is hidden (phase == "hidden"); the ticker
-- frame itself is hidden whenever no GC is pending so idle closed windows do
-- no per-frame simulation, rendering or timer work.
function Play.GetGCDelay()
	if T.Settings and T.Settings.GetGCDelay then return T.Settings.GetGCDelay() end
	return Play.DEFAULT_GC_DELAY
end

function Play.SetGCDelay(seconds)
	seconds = tonumber(seconds)
	if not seconds or seconds ~= seconds
		or seconds == math.huge or seconds == -math.huge
		or seconds < 0 or seconds > 86400 then
		return nil, "GC delay must be a number between 0 and 86400 seconds."
	end
	if T.Settings and T.Settings.SetGCDelay then
		seconds = T.Settings.SetGCDelay(seconds)
	elseif type(rawget(_G, "FlightpathTouhouDB")) == "table" then
		local db = rawget(_G, "FlightpathTouhouDB")
		if type(db.play) ~= "table" then db.play = {} end
		db.play.gcDelay = seconds
	end
	seconds = tonumber(seconds) or seconds
	SU.gc.delay = seconds
	if SU.gc.pending and phase == "hidden" then
		if seconds <= 0 or (SU.gc.elapsed or 0) >= seconds then
			SU.runGC("delay")
		end
	end
	return seconds
end

SU.frameTreeCounts = function()
	local frames, regions = 0, 0
	local seen = {}
	local stack = {}
	if frame then stack[#stack + 1] = frame end
	if SU.gcFrame and SU.gcFrame ~= frame then stack[#stack + 1] = SU.gcFrame end
	while #stack > 0 do
		local f = table.remove(stack)
		if f and not seen[f] then
			seen[f] = true
			frames = frames + 1
			if f.GetRegions then
				local ok, regs = pcall(f.GetRegions, f)
				if ok and type(regs) == "table" then
					regions = regions + #regs
				end
			end
			if f.GetChildren then
				local ok, kids = pcall(f.GetChildren, f)
				if ok and type(kids) == "table" then
					for i = 1, #kids do stack[#stack + 1] = kids[i] end
				end
			end
		end
	end
	return frames, regions
end

SU.luaKB = function()
	if type(collectgarbage) ~= "function" then return 0 end
	local ok, kb = pcall(collectgarbage, "count")
	kb = ok and tonumber(kb) or 0
	return kb or 0
end

SU.addonKB = function()
	if type(GetAddOnMemoryUsage) == "function" and T.ADDON_NAME then
		local ok, kb = pcall(GetAddOnMemoryUsage, T.ADDON_NAME)
		if ok then return tonumber(kb) or 0 end
	end
	return 0
end

SU.collectNow = function()
	if type(collectgarbage) == "function" then pcall(collectgarbage, "collect") end
end

SU.refreshMem = function(closed)
	local m = SU.mem
	m.luaKB = SU.luaKB()
	m.addonKB = SU.addonKB()
	if closed then
		m.lastClosedKB = m.luaKB
		m.baselineKB = m.luaKB
	end
	return m
end

SU.countLiveResources = function()
	local livePools, liveTextures = 0, 0
	for _, pool in pairs(pools) do
		livePools = livePools + 1
		if type(pool.items) == "table" then liveTextures = liveTextures + #pool.items end
	end
	local warm = 0
	for _ in pairs(warmTextures) do warm = warm + 1 end
	local spriteFiles = 0
	for _ in pairs(SU.spriteCache) do spriteFiles = spriteFiles + 1 end
	local sheetEntries = 0
	for _ in pairs(SU.drawSheetValid) do sheetEntries = sheetEntries + 1 end
	local hudKeys, footerKeys = 0, 0
	for _ in pairs(SU.hudCache) do hudKeys = hudKeys + 1 end
	for _ in pairs(SU.footerCache) do footerKeys = footerKeys + 1 end
	local liveFrames, liveRegions = SU.frameTreeCounts()
	return {
		livePools = livePools, liveTextures = liveTextures,
		warmTextures = warm, spriteFiles = spriteFiles,
		sheetEntries = sheetEntries, hudKeys = hudKeys, footerKeys = footerKeys,
		liveFrames = liveFrames, liveRegions = liveRegions,
		bgJobs = Bg and Bg.PooledCount and Bg.PooledCount() or 0,
		anmLoaded = Anm and Anm.IsLoaded and Anm.IsLoaded() or false,
	}
end

SU.releasePoolResources = function()
	local freedPools, freedTextures = 0, 0
	local seen = {}
	local function releasePool(pool)
		if type(pool) ~= "table" or seen[pool] then return end
		seen[pool] = true
		freedPools = freedPools + 1
		local items = pool.items
		if type(items) == "table" then
			for i = 1, #items do
				local t = items[i]
				if t then
					freedTextures = freedTextures + 1
					SU.detachTexture(t)
				end
			end
			pool.items = {}
		end
		pool.shown = 0
		pool.epoch = nil
	end
	for _, pool in pairs(pools) do releasePool(pool) end
	for i = 1, (SU.allPoolCount or 0) do
		local pool = SU.allPools and SU.allPools[i]
		if pool then releasePool(pool) end
	end
	pools = {}
	SU.fogPoolRef = nil
	SU.poolLookup = {}
	SU.allPools = {}
	SU.allPoolCount = 0
	SU.nextPoolId = 0
	drawCounts = {}
	return freedPools, freedTextures
end

SU.releaseWarmTextures = function()
	local freed = 0
	for _, tex in pairs(warmTextures) do
		if tex then
			freed = freed + 1
			SU.detachTexture(tex)
		end
	end
	warmTextures = {}
	if warmFrame then
		if warmFrame.Hide then pcall(warmFrame.Hide, warmFrame) end
		if warmFrame.SetParent then pcall(warmFrame.SetParent, warmFrame, nil) end
		warmFrame = nil
	end
	return freed
end

-- Release every play-window resource immediately, then force a Lua GC pass
-- so the reclaim happens right away instead of waiting for WoW's automatic
-- GC threshold or an idle delay. Also called by Play.Close.
SU.releaseAll = function(reason)
	SU.cancelStageLoad()
	local elapsed = SU.gc.elapsed or 0
	if SU.gc.pending and phase ~= "hidden" then SU.cancelGC() end
	SU.gc.pending = false
	SU.gc.elapsed = 0
	if SU.gcFrame then SU.gcFrame:Hide() end
	local freedPools, freedTextures = SU.releasePoolResources()
	local freedWarm = SU.releaseWarmTextures()
	local freedSpriteFiles = 0
	for _ in pairs(SU.spriteCache) do freedSpriteFiles = freedSpriteFiles + 1 end
	SU.spriteCache = {}
	SU.fileCacheKey, SU.fileCacheFile = nil, nil
	local freedSheetEntries = 0
	for _ in pairs(SU.drawSheetValid) do freedSheetEntries = freedSheetEntries + 1 end
	local freedStageSheets = 0
	for _ in pairs(SU.sheetCacheByStage or {}) do freedStageSheets = freedStageSheets + 1 end
	SU.sheetCacheByStage = {}
	SU.sheetStageData = nil
	SU.drawSheetValid = {}
	SU.drawSheetPath = {}
	SU.sheetEpoch = (SU.sheetEpoch or 0) + 1
	SU.bgSortScratch = nil
	local freedHudKeys = 0
	for _ in pairs(SU.hudCache) do freedHudKeys = freedHudKeys + 1 end
	SU.hudCache = {}
	local freedFooterKeys = 0
	for _ in pairs(SU.footerCache) do freedFooterKeys = freedFooterKeys + 1 end
	SU.footerCache = {}
	local freedBgJobs = 0
	if Bg and Bg.Release then freedBgJobs = Bg.Release() or 0 end
	if Anm and Anm.Release then Anm.Release() end
	SU.musicUI.tracks = {}
	SU.musicUI.currentPath = nil
	SU.musicUI.playing = false
	SU.endingUI.data = nil
	SU.endingUI.availableKind = nil
	currentMusic = nil
	musicWarned = false
	-- Release per-stage pack/cached data references; reopened via Stage1.LoadPack
	-- global when the window/run is restored (SavedVariables are untouched).
	data = nil
	stageData = nil
	visual = nil
	SU.bulletFrame = nil
	SU.itemFrame = nil
	SU.laserDrawCache = nil
	SU.tileCache = nil
	SU.fxSnap = nil
	SU.hudVisibleApplied = nil
	SU.charVisibleApplied = nil
	lastRenderStats = {}
	saveState.lastScoreResult = nil
	preloadStats.stage = nil
	preloadStats.sheets = 0
	preloadStats.added = 0
	preloadStats.rebound = 0
	preloadStats.removed = 0
	local g = SU.gc
	g.runs = g.runs + 1
	g.freedPools = g.freedPools + freedPools
	g.freedTextures = g.freedTextures + freedTextures
	g.freedWarm = g.freedWarm + freedWarm
	g.freedSpriteFiles = g.freedSpriteFiles + freedSpriteFiles
	g.freedBgJobs = g.freedBgJobs + freedBgJobs
	g.freedSheetEntries = g.freedSheetEntries + freedSheetEntries
	g.freedHudKeys = g.freedHudKeys + freedHudKeys
	g.freedFooterKeys = g.freedFooterKeys + freedFooterKeys
	local last = {
		reason = reason or "idle", elapsed = elapsed,
		pools = freedPools, textures = freedTextures, warm = freedWarm,
		spriteFiles = freedSpriteFiles, bgJobs = freedBgJobs,
		sheetEntries = freedSheetEntries, hudKeys = freedHudKeys,
		footerKeys = freedFooterKeys,
	}
	-- Force Lua GC right after dropping the references so the memory drop
	-- is immediate rather than waiting on automatic GC thresholds.
	SU.collectNow()
	local m = SU.refreshMem(true)
	last.luaKB = m.luaKB
	last.baselineKB = m.baselineKB
	g.last = last
	g.delay = Play.GetGCDelay()
	return true, last
end

SU.runGC = function(reason)
	if frame and frame:IsShown() then
		return false, "Close the play window before running GC."
	end
	return SU.releaseAll(reason or "command")
end

SU.cancelGC = function()
	SU.gc.pending = false
	SU.gc.elapsed = 0
	if SU.gcFrame then SU.gcFrame:Hide() end
end

-- Optional follow-up idle collect grace (play.gcDelay, default 0): core
-- release already happened immediately on close; this only schedules one
-- extra forced collect pass when a non-zero delay is configured.
SU.scheduleGC = function()
	SU.gc.delay = Play.GetGCDelay()
	SU.gc.elapsed = 0
	if SU.gc.delay <= 0 then
		SU.gc.pending = false
		if SU.gcFrame then SU.gcFrame:Hide() end
		return
	end
	SU.gc.pending = true
	if SU.gcFrame then
		SU.gcFrame:Show()
	elseif frame then
		SU.gcTick(0)
	end
end

SU.gcTick = function(elapsed)
	if not SU.gc.pending then
		if SU.gcFrame then SU.gcFrame:Hide() end
		return
	end
	if phase ~= "hidden" then
		SU.cancelGC()
		return
	end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	SU.gc.elapsed = (SU.gc.elapsed or 0) + elapsed
	local delay = Play.GetGCDelay()
	SU.gc.delay = delay
	if SU.gc.elapsed >= delay then
		SU.gc.pending = false
		SU.gc.elapsed = 0
		if SU.gcFrame then SU.gcFrame:Hide() end
		SU.collectNow()
		local m = SU.refreshMem(true)
		local g = SU.gc
		g.runs = g.runs + 1
		g.last = {
			reason = "idle", elapsed = delay,
			pools = 0, textures = 0, warm = 0,
			spriteFiles = 0, bgJobs = 0,
			sheetEntries = 0, hudKeys = 0, footerKeys = 0,
			luaKB = m.luaKB, baselineKB = m.baselineKB,
		}
	end
end

function Play.GetGCState()
	local live = SU.countLiveResources()
	local g = SU.gc
	local m = SU.refreshMem(false)
	local last = nil
	if g.last then
		last = {
			reason = g.last.reason, elapsed = g.last.elapsed,
			pools = g.last.pools, textures = g.last.textures, warm = g.last.warm,
			spriteFiles = g.last.spriteFiles, bgJobs = g.last.bgJobs,
			sheetEntries = g.last.sheetEntries, hudKeys = g.last.hudKeys,
			footerKeys = g.last.footerKeys,
			luaKB = g.last.luaKB, baselineKB = g.last.baselineKB,
		}
	end
	return {
		delay = Play.GetGCDelay(), pending = g.pending, elapsed = g.elapsed,
		runs = g.runs, freedPools = g.freedPools, freedTextures = g.freedTextures,
		freedWarm = g.freedWarm, freedSpriteFiles = g.freedSpriteFiles,
		freedBgJobs = g.freedBgJobs, freedSheetEntries = g.freedSheetEntries,
		freedHudKeys = g.freedHudKeys, freedFooterKeys = g.freedFooterKeys,
		luaKB = m.luaKB, baselineKB = m.baselineKB, addonKB = m.addonKB,
		lastClosedKB = m.lastClosedKB,
		last = last,
		livePools = live.livePools, liveTextures = live.liveTextures,
		liveFrames = live.liveFrames, liveRegions = live.liveRegions,
		warmTextures = live.warmTextures, spriteFiles = live.spriteFiles,
		sheetEntries = live.sheetEntries, hudKeys = live.hudKeys,
		footerKeys = live.footerKeys, bgJobs = live.bgJobs,
		anmLoaded = live.anmLoaded,
	}
end

function Play.RunGC(reason)
	return SU.runGC(reason or "command")
end

function Play.IsGCPending()
	return SU.gc.pending == true
end

function Play.GetGCSummary()
	local s = Play.GetGCState()
	return string.format(
		"GC: delay=%gs pending=%s elapsed=%.2fs runs=%d freedPools=%d freedTextures=%d freedWarm=%d freedSpriteFiles=%d freedBgJobs=%d freedSheetEntries=%d freedHudKeys=%d freedFooterKeys=%d livePools=%d liveTextures=%d liveFrames=%d liveRegions=%d warmTextures=%d bgJobs=%d luaKB=%.0f baselineKB=%.0f",
		s.delay, tostring(s.pending), s.elapsed or 0, s.runs,
		s.freedPools, s.freedTextures, s.freedWarm, s.freedSpriteFiles,
		s.freedBgJobs, s.freedSheetEntries, s.freedHudKeys, s.freedFooterKeys,
		s.livePools, s.liveTextures, s.liveFrames, s.liveRegions,
		s.warmTextures, s.bgJobs, s.luaKB, s.baselineKB)
end

function Play.GetMemSummary(forceCollect)
	if forceCollect and not (frame and frame:IsShown()) then
		SU.collectNow()
		SU.refreshMem(true)
	end
	local s = Play.GetGCState()
	return string.format(
		"Mem: luaKB=%.0f baselineKB=%.0f addonKB=%.0f liveFrames=%d liveRegions=%d livePools=%d liveTextures=%d warmTextures=%d bgJobs=%d spriteFiles=%d sheetEntries=%d hudKeys=%d footerKeys=%d anmLoaded=%s sim=%s stage=%s",
		s.luaKB or 0, s.baselineKB or 0, s.addonKB or 0,
		s.liveFrames or 0, s.liveRegions or 0, s.livePools or 0, s.liveTextures or 0,
		s.warmTextures or 0, s.bgJobs or 0, s.spriteFiles or 0,
		s.sheetEntries or 0, s.hudKeys or 0, s.footerKeys or 0,
		tostring(s.anmLoaded), tostring(sim ~= nil), tostring(stageData ~= nil))
end

local function placeOnPool(pool, index, x, y, w, h, u0, v0, u1, v1, r, g, b, a, rot, add)
	local tex = pool.items[index]
	if not tex then tex = poolTake(pool, index) end
	if not tex then return end
	tex._bToken = nil
	if tex._px ~= x or tex._py ~= y then
		tex._py = y
		tex._px = x
		tex:SetPoint("TOPLEFT", pool.layer, "TOPLEFT", x, -y)
		SU.perf.pointUpdates = SU.perf.pointUpdates + 1
	end
	if tex._w ~= w or tex._h ~= h then
		tex._w, tex._h = w, h
		tex._fastInfo = nil
		tex:SetSize(w, h)
		SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
	end
	if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
		tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
		tex._fastInfo = nil
		tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
		SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
	end
	if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
		tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
		tex._fastTint = nil
		tex:SetVertexColor(r, g, b, a)
		SU.perf.colorUpdates = SU.perf.colorUpdates + 1
	end
	local wantBlend = add and "ADD" or "BLEND"
	if tex._wantBlend ~= wantBlend then
		tex._wantBlend = wantBlend
		SU.perf.blendUpdates = SU.perf.blendUpdates + 1
		if tex.SetBlendMode then
			local ok = pcall(tex.SetBlendMode, tex, wantBlend)
			if not ok and add then
				pcall(tex.SetBlendMode, tex, "BLEND")
				tex._wantBlend = "BLEND"
			end
		end
	end
	local angle = -(rot or 0)
	if tex._rot ~= angle then
		tex._rot = angle
		SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
		if rotationSupported and tex.SetRotation then
			local ok = pcall(tex.SetRotation, tex, angle)
			if not ok then rotationSupported = false end
		end
	end
	if not tex._shown then
		tex._shown = true
		tex:Show()
		SU.perf.showUpdates = SU.perf.showUpdates + 1
	end
end

-- Solid-colour additive fog overlay (0.37.0): exact D3D linear-fog term
-- `fogColor * fog * alpha` drawn on top of the c*(1-fog) base cell. Uses a
-- dedicated pool of SetColorTexture quads so the regular sheet pools and their
-- stage path rebinding stay untouched. Returns true when a quad was drawn.
SU.getFogPool = function()
	local key = SU.FOG_POOL_KEY
	local pool = pools[key]
	if not pool then
		pool = {
			layer = layers.bg or bgLayer, path = nil, solid = true,
			items = {}, shown = 0,
		}
		pools[key] = pool
		SU.registerPool(pool, nil, nil, key)
	end
	SU.fogPoolRef = pool
	return pool
end

SU.drawFogRect = function(x, y, w, h, r, g, b)
	if w <= 0 or h <= 0 then return false end
	if r <= 0 and g <= 0 and b <= 0 then return false end
	local ix0, iy0 = max(x, 0), max(y, 0)
	local ix1, iy1 = min(x + w, PF_W), min(y + h, PF_H)
	if ix1 <= ix0 or iy1 <= iy0 then return false end
	local pool = SU.getFogPool()
	local n = drawCounts[pool.id] + 1
	drawCounts[pool.id] = n
	placeOnPool(pool, n, PF_X + ix0, PF_Y + iy0, ix1 - ix0, iy1 - iy0,
		0, 0, 1, 1, r, g, b, 1, 0, true)
	return true
end

-- All draw coordinates are playfield-relative (0..384, 0..448); the playfield
-- is placed at PF_X/PF_Y inside the 640x480 view.
local function drawRect(layerKey, sheetKey, x, y, w, h, u0, v0, u1, v1, r, g, b, a, rot, add)
	if not SU.drawSheetValid[sheetKey] then return end
	if w <= 0 or h <= 0 or a <= 0 then return end
	local pool = getPool(layerKey, sheetKey)
	local n = drawCounts[pool.id] + 1
	drawCounts[pool.id] = n
	placeOnPool(pool, n, PF_X + x, PF_Y + y, w, h, u0, v0, u1, v1,
		r or 1, g or 1, b or 1, a or 1, rot, add)
end

local function spriteRegion(file, sp)
	local texW = file.width or SPRITE_SHEET
	local texH = file.height or SPRITE_SHEET
	local rx = sp.x % texW
	local ry = sp.y % texH
	local u0, u1 = rx / texW, (rx + sp.w) / texW
	local v0, v1 = ry / texH, (ry + sp.h) / texH
	if u1 > 1 and sp.w <= texW then u1 = 1 end
	if v1 > 1 and sp.h <= texH then v1 = 1 end
	return u0, v0, u1, v1
end

-- Cached sprite region lookup keyed by the ANM file table identity so a fresh
-- Anm.Init (new stage pack/tests) never reuses stale dimensions. Avoids the
-- per-bullet GetFile + sprite + modulo math on every rendered frame.
SU.spriteLookup = function(f, spriteId)
	local cache = SU.spriteCache[f]
	if not cache then
		cache = {}
		SU.spriteCache[f] = cache
	end
	local info = cache[spriteId]
	if info == nil then
		local sp = f.sprites[spriteId]
		if not sp then
			info = false
		else
			local u0, v0, u1, v1 = spriteRegion(f, sp)
			info = {
				w = sp.w, h = sp.h, hw = sp.w / 2, hh = sp.h / 2,
				u0 = u0, v0 = v0, u1 = u1, v1 = v1,
			}
		end
		cache[spriteId] = info
	end
	return info or nil
end

local function drawSprite(layerKey, sheetKey, spriteId, cx, cy, opts, info)
	opts = opts or SU.emptyOpts
	if not info then
		local f = Anm.GetFile(sheetKey)
		info = f and SU.spriteLookup(f, spriteId)
		if not info then return end
	end
	local sx = opts.scaleX or opts.scale or 1
	local sy = opts.scaleY or opts.scale or 1
	local aw, ah = abs(info.w * sx), abs(info.h * sy)
	if aw <= 0.001 or ah <= 0.001 then return end
	local left, top
	if opts.anchorLeft then left = cx + min(0, info.w * sx) else left = cx - aw / 2 end
	if opts.anchorTop then top = cy + min(0, info.h * sy) else top = cy - ah / 2 end
	local u0, v0, u1, v1 = info.u0, info.v0, info.u1, info.v1
	if sx < 0 then u0, u1 = u1, u0 end
	if sy < 0 then v0, v1 = v1, v0 end
	local r, g, b, a = opts.r or 1, opts.g or 1, opts.b or 1, opts.a or 1
	local rot = opts.rot or 0
	local add = opts.add
	-- Inlined drawRect/placeOnPool (0.58.0) for the laser/orb sprite path.
	if not SU.drawSheetValid[sheetKey] then return end
	if aw <= 0 or ah <= 0 or a <= 0 then return end
	local byLayer = SU.poolLookup[layerKey]
	local pool = byLayer and byLayer[sheetKey]
	local epoch = SU.sheetEpoch
	if not pool or pool.epoch ~= epoch then pool = getPool(layerKey, sheetKey) end
	local n = drawCounts[pool.id] + 1
	drawCounts[pool.id] = n
	local tex = pool.items[n]
	if not tex then tex = poolTake(pool, n) end
	if not tex then return end
	tex._bToken = nil
	local x = PF_X + left
	local y = PF_Y + top
	if tex._px ~= x or tex._py ~= y then
		tex._py = y
		tex._px = x
		tex:SetPoint("TOPLEFT", pool.layer, "TOPLEFT", x, -y)
		SU.perf.pointUpdates = SU.perf.pointUpdates + 1
	end
	if tex._w ~= aw or tex._h ~= ah then
		tex._w, tex._h = aw, ah
		tex._fastInfo = nil
		tex:SetSize(aw, ah)
		SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
	end
	if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
		tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
		tex._fastInfo = nil
		tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
		SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
	end
	if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
		tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
		tex._fastTint = nil
		tex:SetVertexColor(r, g, b, a)
		SU.perf.colorUpdates = SU.perf.colorUpdates + 1
	end
	local wantBlend = add and "ADD" or "BLEND"
	if tex._wantBlend ~= wantBlend then
		tex._wantBlend = wantBlend
		SU.perf.blendUpdates = SU.perf.blendUpdates + 1
		if tex.SetBlendMode then
			local ok = pcall(tex.SetBlendMode, tex, wantBlend)
			if not ok and add then
				pcall(tex.SetBlendMode, tex, "BLEND")
				tex._wantBlend = "BLEND"
			end
		end
	end
	-- drawSprite passed -(opts.rot or 0) to drawRect; the net angle is rot.
	if tex._rot ~= rot then
		tex._rot = rot
		SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
		if rotationSupported and tex.SetRotation then
			local ok = pcall(tex.SetRotation, tex, rot)
			if not ok then rotationSupported = false end
		end
	end
	if not tex._shown then
		tex._shown = true
		tex:Show()
		SU.perf.showUpdates = SU.perf.showUpdates + 1
	end
end

-- Allocation-free placement path with a pre-resolved pool + sprite info
-- (0.52.0): unit scale, centred, optional rotation/alpha, no opts table.
-- Bullets/items cache their template sprite info and sheet pool instead of
-- repeating the file/sprite-cache/pool-lookup chain per sprite.
-- Callers validate pool/info/alpha before calling this hot path (0.53.0);
-- the steady-state branch avoids redundant guards and table reads, and only
-- fetches SU.perf in branches that actually update a pooled texture.
SU.drawSpriteInfoFast = function(pool, info, cx, cy, rot, add, alpha)
	if alpha == nil then alpha = 1 elseif alpha <= 0 then return end
	local x, y = cx - info.hw, cy - info.hh
	local pid = pool.id
	local n = drawCounts[pid] + 1
	drawCounts[pid] = n
	local tex = pool.items[n]
	if not tex then tex = poolTake(pool, n) end
	if not tex then return end
	tex._bToken = nil
	local px, py = PF_X + x, PF_Y + y
	if tex._px ~= px or tex._py ~= py then
		tex._py = py
		tex._px = px
		tex:SetPoint("TOPLEFT", pool.layer, "TOPLEFT", px, -py)
		SU.perf.pointUpdates = SU.perf.pointUpdates + 1
	end
	-- Fast property guards (0.52.0): a cached info pointer proves size+UV
	-- already match this sprite, and _fastTint proves the vertex colour is
	-- white with that alpha. Other pool writers clear these flags when they
	-- change the corresponding property, so behaviour/counters are unchanged.
	if tex._fastInfo ~= info then
		local w, h = info.w, info.h
		if tex._w ~= w or tex._h ~= h then
			tex._w, tex._h = w, h
			tex:SetSize(w, h)
			SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
		end
		local u0, v0, u1, v1 = info.u0, info.v0, info.u1, info.v1
		if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
			tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
			tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
			SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
		end
		tex._fastInfo = info
	end
	if tex._fastTint ~= alpha then
		if tex._cr ~= 1 or tex._cg ~= 1 or tex._cb ~= 1 or tex._ca ~= alpha then
			tex._cr, tex._cg, tex._cb, tex._ca = 1, 1, 1, alpha
			tex:SetVertexColor(1, 1, 1, alpha)
			SU.perf.colorUpdates = SU.perf.colorUpdates + 1
		end
		tex._fastTint = alpha
	end
	local wantBlend = add and "ADD" or "BLEND"
	if tex._wantBlend ~= wantBlend then
		tex._wantBlend = wantBlend
		SU.perf.blendUpdates = SU.perf.blendUpdates + 1
		if tex.SetBlendMode then
			local ok = pcall(tex.SetBlendMode, tex, wantBlend)
			if not ok and add then
				pcall(tex.SetBlendMode, tex, "BLEND")
				tex._wantBlend = "BLEND"
			end
		end
	end
	local angle = -(rot or 0)
	if tex._rot ~= angle then
		tex._rot = angle
		SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
		if rotationSupported and tex.SetRotation then
			local ok = pcall(tex.SetRotation, tex, angle)
			if not ok then rotationSupported = false end
		end
	end
	if not tex._shown then
		tex._shown = true
		tex:Show()
		SU.perf.showUpdates = SU.perf.showUpdates + 1
	end
end

-- Specialized opaque bullet placement (0.55.0): bullets are always alpha 1,
-- BLEND, and centred; skips the general alpha/add/rot-default guards on the
-- 400-bullet per-frame hot loop. `angle` is the final texture rotation.
SU.drawBulletFast = function(pool, info, cx, cy, angle)
	local x, y = cx - info.hw, cy - info.hh
	local pid = pool.id
	local n = drawCounts[pid] + 1
	drawCounts[pid] = n
	local tex = pool.items[n]
	if not tex then tex = poolTake(pool, n) end
	if not tex then return end
	tex._bToken = nil
	local px, py = PF_X + x, PF_Y + y
	if tex._px ~= px or tex._py ~= py then
		tex._py = py
		tex._px = px
		tex:SetPoint("TOPLEFT", pool.layer, "TOPLEFT", px, -py)
		SU.perf.pointUpdates = SU.perf.pointUpdates + 1
	end
	if tex._fastInfo ~= info then
		local w, h = info.w, info.h
		if tex._w ~= w or tex._h ~= h then
			tex._w, tex._h = w, h
			tex:SetSize(w, h)
			SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
		end
		local u0, v0, u1, v1 = info.u0, info.v0, info.u1, info.v1
		if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
			tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
			tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
			SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
		end
		tex._fastInfo = info
	end
	if tex._fastTint ~= 1 then
		if tex._cr ~= 1 or tex._cg ~= 1 or tex._cb ~= 1 or tex._ca ~= 1 then
			tex._cr, tex._cg, tex._cb, tex._ca = 1, 1, 1, 1
			tex:SetVertexColor(1, 1, 1, 1)
			SU.perf.colorUpdates = SU.perf.colorUpdates + 1
		end
		tex._fastTint = 1
	end
	if tex._wantBlend ~= "BLEND" then
		tex._wantBlend = "BLEND"
		SU.perf.blendUpdates = SU.perf.blendUpdates + 1
		if tex.SetBlendMode then
			local ok = pcall(tex.SetBlendMode, tex, "BLEND")
			if not ok then
				pcall(tex.SetBlendMode, tex, "BLEND")
				tex._wantBlend = "BLEND"
			end
		end
	end
	if tex._rot ~= angle then
		tex._rot = angle
		SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
		if rotationSupported and tex.SetRotation then
			local ok = pcall(tex.SetRotation, tex, angle)
			if not ok then rotationSupported = false end
		end
	end
	if not tex._shown then
		tex._shown = true
		tex:Show()
		SU.perf.showUpdates = SU.perf.showUpdates + 1
	end
end

-- Allocation-free lookup path for per-sprite callers: resolves file, sprite
-- info and the epoch-cached pool, then places through drawSpriteInfoFast.
SU.drawSpriteFast = function(layerKey, sheetKey, spriteId, cx, cy, rot, add, alpha)
	if not SU.drawSheetValid[sheetKey] then return end
	local f
	if SU.fileCacheKey == sheetKey then
		f = SU.fileCacheFile
	else
		f = Anm.GetFile(sheetKey)
		SU.fileCacheKey = sheetKey
		SU.fileCacheFile = f
	end
	local cache = f and SU.spriteCache[f]
	local info = cache and cache[spriteId]
	if info == nil and f then info = SU.spriteLookup(f, spriteId) end
	if not info or info.w <= 0 or info.h <= 0 then return end
	if alpha and alpha <= 0 then return end
	local byLayer = SU.poolLookup[layerKey]
	local pool = byLayer and byLayer[sheetKey]
	if not pool or pool.epoch ~= SU.sheetEpoch then
		pool = getPool(layerKey, sheetKey)
	end
	SU.drawSpriteInfoFast(pool, info, cx, cy, rot, add, alpha)
end

local function tintVM(vm, packed)
	packed = tonumber(packed) or 0xffffffff
	local a = floor(packed / 16777216) % 256
	local r = floor(packed / 65536) % 256
	local g = floor(packed / 256) % 256
	local b = packed % 256
	if a == 0 and r == 0 and g == 0 and b == 0 then a, r, g, b = 255, 255, 255, 255 end
	vm.r, vm.g, vm.b, vm.a = r, g, b, a
	vm._geoRev = (vm._geoRev or 0) + 1
	vm.fadeInitR, vm.fadeInitG, vm.fadeInitB, vm.fadeInitA = r, g, b, a
	if (vm.alphaEnd or 0) > 0 then
		vm.fadeFinalR, vm.fadeFinalG, vm.fadeFinalB = r, g, b
	end
end

local function drawVM(layerKey, vm, wx, wy, opts)
	if not vm or not vm.visible then return end
	local SU = SU
	local drawCounts = drawCounts
	opts = opts or SU.emptyOpts
	local isDef = opts == SU.emptyOpts
	local epoch = SU.sheetEpoch
	-- Per-VM draw-state cache (0.58.0, lean raw-input hit path 0.63.0): effect/
	-- player/enemy VMs usually keep the same sprite/scale/tint/UV/pool inputs
	-- across frames, so cache the computed geometry/tint and a texture state
	-- token proving all pooled texture properties; on hit validate the raw
	-- VM inputs directly (skipping file/sheet lookup, sprite bounds and scale
	-- math) and only run the position guard + token compare.
	local d
	if isDef then d = vm._defCache else d = vm._drawCache end
	local sx, sy, px, py, rot, add
	local hit = false
	if d and d.geoRev == vm._geoRev
		and d.rIn == vm.r and d.gIn == vm.g and d.bIn == vm.b and d.aIn == vm.a
		and d.rotIn == vm.rotationZ and d.addIn == vm.blendAdd
		and d.layerKey == layerKey and d.epoch == epoch then
		if isDef then
			if d.sx == vm.scaleX and d.sy == vm.scaleY then
				hit = true
				px, py = wx, wy
			end
		else
			sx = vm.scaleX * (opts.scaleX or 1)
			sy = vm.scaleY * (opts.scaleY or 1)
			px = wx + (opts.offsetX or 0)
			py = wy + (opts.offsetY or 0)
			rot = vm.rotationZ
			if opts.rot ~= nil then rot = opts.rot end
			add = opts.add or vm.blendAdd
			if d.sx == sx and d.sy == sy and d.alphaIn == opts.alpha
				and d.flash == opts.flash and d.addIn == add and d.rotIn == rot then
				hit = true
			end
		end
	end
	if hit then
		-- d.epoch == SU.sheetEpoch implies the sheet-validity table is the
		-- one the valid cache was built against (epoch bumps on every refresh).
		local pool = d.pool
		local pid = d.pid
		local n = drawCounts[pid] + 1
		drawCounts[pid] = n
		local tex = d.items[n]
		if not tex then tex = poolTake(pool, n) end
		if not tex then return end
		local x = px + d.xOff
		local y = py + d.yOff
		if tex._px ~= x or tex._py ~= y then
			tex._py = y
			tex._px = x
			tex:SetPoint("TOPLEFT", d.layer, "TOPLEFT", x, -y)
			SU.perf.pointUpdates = SU.perf.pointUpdates + 1
		end
		local token = d.token
		if tex._bToken ~= token then
			local aw, ah = d.aw, d.ah
			if tex._w ~= aw or tex._h ~= ah then
				tex._w, tex._h = aw, ah
				tex._fastInfo = nil
				tex:SetSize(aw, ah)
				SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
			end
			local u0, v0, u1, v1 = d.u0, d.v0, d.u1, d.v1
			if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
				tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
				tex._fastInfo = nil
				tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
				SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
			end
			local r, g, b, a = d.r, d.g, d.b, d.a
			if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
				tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
				tex._fastTint = nil
				tex:SetVertexColor(r, g, b, a)
				SU.perf.colorUpdates = SU.perf.colorUpdates + 1
			end
			local wantBlend = d.wantBlend
			if tex._wantBlend ~= wantBlend then
				tex._wantBlend = wantBlend
				SU.perf.blendUpdates = SU.perf.blendUpdates + 1
				if tex.SetBlendMode then
					local ok = pcall(tex.SetBlendMode, tex, wantBlend)
					if not ok and d.addIn then
						pcall(tex.SetBlendMode, tex, "BLEND")
						tex._wantBlend = "BLEND"
					end
				end
			end
			local angle = d.angle
			if tex._rot ~= angle then
				tex._rot = angle
				SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
				if rotationSupported and tex.SetRotation then
					local ok = pcall(tex.SetRotation, tex, angle)
					if not ok then rotationSupported = false end
				end
			end
			if not tex._shown then
				tex._shown = true
				tex:Show()
				SU.perf.showUpdates = SU.perf.showUpdates + 1
			end
			tex._bToken = token
		end
		return
	end
	-- Cache miss: compute the full draw inputs.
	local sp = vm.sprite
	local sf = vm.spriteFile
	if not sp or not sf then return end
	local sheetKey = vm.spriteSheet or sf
	local f = vm.file or Anm.GetFile(sf)
	if not f or not sheetKey then return end
	local texW, texH = f.width or SPRITE_SHEET, f.height or SPRITE_SHEET
	if sp.w > texW or sp.h > texH then return end
	if isDef then
		sx, sy = vm.scaleX, vm.scaleY
		px, py = wx, wy
		rot = vm.rotationZ
		add = vm.blendAdd
	elseif sx == nil then
		sx = vm.scaleX * (opts.scaleX or 1)
		sy = vm.scaleY * (opts.scaleY or 1)
		px = wx + (opts.offsetX or 0)
		py = wy + (opts.offsetY or 0)
		rot = vm.rotationZ
		if opts.rot ~= nil then rot = opts.rot end
		add = opts.add or vm.blendAdd
	end
	local aw, ah = abs(sp.w * sx), abs(sp.h * sy)
	if aw <= 0.01 or ah <= 0.01 then
		if d then if isDef then vm._defCache = nil else vm._drawCache = nil end end
		return
	end
	local leftOff, topOff
	if vm.anchorLeft then leftOff = min(0, sp.w * sx) else leftOff = -aw / 2 end
	if vm.anchorTop then topOff = min(0, sp.h * sy) else topOff = -ah / 2 end
	-- Cache the sprite UV region on the visual VM (0.58.0): spriteRegion's
	-- modulo/divisions ran on every VM draw; sprites are immutable per file.
	local u0, v0, u1, v1
	if vm._srSp == sp and vm._srFile == f and vm._srTw == texW and vm._srTh == texH then
		u0, v0, u1, v1 = vm._srU0, vm._srV0, vm._srU1, vm._srV1
	else
		u0, v0, u1, v1 = spriteRegion(f, sp)
		vm._srSp, vm._srFile, vm._srTw, vm._srTh = sp, f, texW, texH
		vm._srU0, vm._srV0, vm._srU1, vm._srV1 = u0, v0, u1, v1
	end
	if sx < 0 then u0, u1 = u1, u0 end
	if sy < 0 then v0, v1 = v1, v0 end
	local r, g, b = vm.r / 255, vm.g / 255, vm.b / 255
	local a = (vm.a / 255) * (opts.alpha or 1)
	if opts.flash then
		r, g, b = 1, 1, 1
		if a < 0.85 then a = 0.85 end
	end
	if a <= 0.001 then
		if d then if isDef then vm._defCache = nil else vm._drawCache = nil end end
		return
	end
	-- Inlined drawRect/placeOnPool (0.58.0): drawVM is the hot non-bullet
	-- entity/fx path (~40 effect VMs + player/enemies/lasers per frame), so
	-- avoid the extra getPool/placeOnPool call chain while keeping the exact
	-- property guard order, _fastInfo/_fastTint invalidation and counters.
	if not SU.drawSheetValid[sheetKey] then
		if d then if isDef then vm._defCache = nil else vm._drawCache = nil end end
		return
	end
	if aw <= 0 or ah <= 0 or a <= 0 then
		if d then if isDef then vm._defCache = nil else vm._drawCache = nil end end
		return
	end
	local byLayer = SU.poolLookup[layerKey]
	local pool = byLayer and byLayer[sheetKey]
	if not pool or pool.epoch ~= epoch then pool = getPool(layerKey, sheetKey) end
	local n = drawCounts[pool.id] + 1
	drawCounts[pool.id] = n
	local tex = pool.items[n]
	if not tex then tex = poolTake(pool, n) end
	if not tex then return end
	local xOff, yOff = PF_X + leftOff, PF_Y + topOff
	local x = px + xOff
	local y = py + yOff
	if tex._px ~= x or tex._py ~= y then
		tex._py = y
		tex._px = x
		tex:SetPoint("TOPLEFT", pool.layer, "TOPLEFT", x, -y)
		SU.perf.pointUpdates = SU.perf.pointUpdates + 1
	end
	if tex._w ~= aw or tex._h ~= ah then
		tex._w, tex._h = aw, ah
		tex._fastInfo = nil
		tex:SetSize(aw, ah)
		SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
	end
	if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
		tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
		tex._fastInfo = nil
		tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
		SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
	end
	if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
		tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
		tex._fastTint = nil
		tex:SetVertexColor(r, g, b, a)
		SU.perf.colorUpdates = SU.perf.colorUpdates + 1
	end
	local wantBlend = add and "ADD" or "BLEND"
	if tex._wantBlend ~= wantBlend then
		tex._wantBlend = wantBlend
		SU.perf.blendUpdates = SU.perf.blendUpdates + 1
		if tex.SetBlendMode then
			local ok = pcall(tex.SetBlendMode, tex, wantBlend)
			if not ok and add then
				pcall(tex.SetBlendMode, tex, "BLEND")
				tex._wantBlend = "BLEND"
			end
		end
	end
	-- drawVM passed -rot to drawRect, which placeOnPool negated once more;
	-- the net D3D texture rotation is vm rotation `rot` itself.
	local angle = rot or 0
	if tex._rot ~= angle then
		tex._rot = angle
		SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
		if rotationSupported and tex.SetRotation then
			local ok = pcall(tex.SetRotation, tex, angle)
			if not ok then rotationSupported = false end
		end
	end
	if not tex._shown then
		tex._shown = true
		tex:Show()
		SU.perf.showUpdates = SU.perf.showUpdates + 1
	end
	SU.bulletTokenSeq = (SU.bulletTokenSeq or 0) + 1
	local token = SU.bulletTokenSeq
	tex._bToken = token
	if not d then
		d = {}
		if isDef then vm._defCache = d else vm._drawCache = d end
	end
	d.sp, d.f, d.tw, d.th = sp, f, texW, texH
	d.geoRev = vm._geoRev
	d.sf, d.ss, d.vf = sf, vm.spriteSheet, vm.file
	d.pid = pool.id
	d.items = pool.items
	d.sx, d.sy = sx, sy
	d.al, d.at = vm.anchorLeft, vm.anchorTop
	d.rIn, d.gIn, d.bIn, d.aIn = vm.r, vm.g, vm.b, vm.a
	d.alphaIn, d.flash = opts.alpha, opts.flash
	d.rotIn, d.addIn = rot, add
	d.layerKey, d.sheetKey, d.epoch = layerKey, sheetKey, epoch
	d.pool, d.layer = pool, pool.layer
	d.aw, d.ah = aw, ah
	d.xOff, d.yOff = xOff, yOff
	d.leftOff, d.topOff = leftOff, topOff
	d.u0, d.v0, d.u1, d.v1 = u0, v0, u1, v1
	d.r, d.g, d.b, d.a = r, g, b, a
	d.wantBlend = wantBlend
	d.angle = angle
	d.token = token
end
-- Default-opts drawVM fast path (0.63.0): hot entity/effect/player calls use
-- the default-opts cache table directly, skipping the opts/isDef prologue and
-- generic cache-selection branches; a miss falls back to drawVM which fills
-- vm._defCache for the next hit.
local function drawVMDef(layerKey, vm, wx, wy)
	if not vm or not vm.visible then return end
	local SU = SU
	local drawCounts = drawCounts
	local epoch = SU.sheetEpoch
	local d = vm._defCache
	if d and d.geoRev == vm._geoRev
		and d.aIn == vm.a
		and d.rotIn == vm.rotationZ
		and d.layerKey == layerKey and d.epoch == epoch
		and d.sx == vm.scaleX and d.sy == vm.scaleY then
		local pool = d.pool
		local pid = d.pid
		local n = drawCounts[pid] + 1
		drawCounts[pid] = n
		local tex = d.items[n]
		if not tex then tex = poolTake(pool, n) end
		if not tex then return end
		local x = wx + d.xOff
		local y = wy + d.yOff
		if tex._px ~= x or tex._py ~= y then
			tex._py = y
			tex._px = x
			tex:SetPoint("TOPLEFT", d.layer, "TOPLEFT", x, -y)
			SU.perf.pointUpdates = SU.perf.pointUpdates + 1
		end
		local token = d.token
		if tex._bToken ~= token then
			local aw, ah = d.aw, d.ah
			if tex._w ~= aw or tex._h ~= ah then
				tex._w, tex._h = aw, ah
				tex._fastInfo = nil
				tex:SetSize(aw, ah)
				SU.perf.sizeUpdates = SU.perf.sizeUpdates + 1
			end
			local u0, v0, u1, v1 = d.u0, d.v0, d.u1, d.v1
			if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
				tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
				tex._fastInfo = nil
				tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
				SU.perf.texcoordUpdates = SU.perf.texcoordUpdates + 1
			end
			local r, g, b, a = d.r, d.g, d.b, d.a
			if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
				tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
				tex._fastTint = nil
				tex:SetVertexColor(r, g, b, a)
				SU.perf.colorUpdates = SU.perf.colorUpdates + 1
			end
			local wantBlend = d.wantBlend
			if tex._wantBlend ~= wantBlend then
				tex._wantBlend = wantBlend
				SU.perf.blendUpdates = SU.perf.blendUpdates + 1
				if tex.SetBlendMode then
					local ok = pcall(tex.SetBlendMode, tex, wantBlend)
					if not ok and d.addIn then
						pcall(tex.SetBlendMode, tex, "BLEND")
						tex._wantBlend = "BLEND"
					end
				end
			end
			local angle = d.angle
			if tex._rot ~= angle then
				tex._rot = angle
				SU.perf.rotationUpdates = SU.perf.rotationUpdates + 1
				if rotationSupported and tex.SetRotation then
					local ok = pcall(tex.SetRotation, tex, angle)
					if not ok then rotationSupported = false end
				end
			end
			if not tex._shown then
				tex._shown = true
				tex:Show()
				SU.perf.showUpdates = SU.perf.showUpdates + 1
			end
			tex._bToken = token
		end
		return
	end
	drawVM(layerKey, vm, wx, wy, nil)
end

-- Batched default-opts effect draw (0.76.0): the dense effect list is the
-- hottest drawVMDef caller (~40 effects/frame). Validating and placing the
-- steady cache hit inline avoids 40 per-frame function calls/prologues; any
-- cache miss/property/position change falls back to drawVMDef so behaviour,
-- property guards and counters are identical.
SU.fxSnap = nil

-- Effect VM render-property watcher (0.84.0): alpha, rotationZ, scaleX and
-- scaleY, finished/visible, the draw revision and the default draw-cache slot
-- are moved behind a tiny revision-bump proxy for effects-list VMs (0.85.0)
-- so the unchanged-frame snapshot validates one revision instead of reading
-- those fields per effect; effect entry positions (pos1x/pos1y) use the same
-- watcher mechanism. Writes (including direct test/presentation mutation)
-- bump the shared revision and invalidate exactly like the old comparisons;
-- same-value writes keep the snapshot hit. Other VM fields stay raw fast keys.
SU.vmFxRev = { n = 0 }
SU.vmFxWrap = setmetatable({}, { __mode = "k" })
SU.fxEntryWrap = setmetatable({}, { __mode = "k" })
SU.VM_FX_FIELDS = {
	a = true, rotationZ = true, scaleX = true, scaleY = true,
	finished = true, visible = true, _geoRev = true, _defCache = true,
}
SU.FX_ENTRY_FIELDS = { pos1x = true, pos1y = true }

function SU.makeFxProxy(target, state, fields, rev, h)
	for k in pairs(state) do rawset(target, k, nil) end
	setmetatable(target, {
		__index = state,
		__newindex = function(t, k, v)
			if fields[k] then
				local old = state[k]
				if old ~= v then
					state[k] = v
					if h.watch then rev.n = rev.n + 1 end
				end
			else
				rawset(t, k, v)
			end
		end,
	})
end

function SU.wrapVmFx(vm, rev)
	local h = SU.vmFxWrap[vm]
	if h then
		h.watch = true
		return
	end
	local state = {
		a = vm.a, rotationZ = vm.rotationZ, scaleX = vm.scaleX, scaleY = vm.scaleY,
		finished = vm.finished, visible = vm.visible,
		_geoRev = vm._geoRev, _defCache = vm._defCache,
	}
	h = { watch = true, state = state }
	SU.makeFxProxy(vm, state, SU.VM_FX_FIELDS, rev, h)
	SU.vmFxWrap[vm] = h
end

function SU.wrapFxEntry(e, rev)
	local h = SU.fxEntryWrap[e]
	if h then
		h.watch = true
		return
	end
	local state = { pos1x = e.pos1x, pos1y = e.pos1y }
	h = { watch = true, state = state }
	SU.makeFxProxy(e, state, SU.FX_ENTRY_FIELDS, rev, h)
	SU.fxEntryWrap[e] = h
end

SU.newFxSnap = function()
	return {
		valid = false, n = 0, epoch = nil, poolN = 0, tails = 0,
		pools = {}, d = {}, tex = {}, tok = {},
	}
end

SU.drawFxList = function(fx)
	local SU = SU
	local n = #fx
	local dc = drawCounts
	local epoch = SU.sheetEpoch
	local snap = SU.fxSnap
	-- Unchanged effect-list snapshot (0.78.0, watcher-based 0.85.0): validate
	-- the pooled texture tokens, per-pool start counts and one shared watcher
	-- revision covering each effect VM's render properties/visibility/cache/
	-- geometry revision and entry positions; the shared revision is bumped by
	-- every relevant write (direct or internal), and any token/pool change
	-- falls through to the exact per-effect path below (drawVMDef fallback)
	-- and recaptures next frame.
	if snap and snap.valid and snap.n == n and snap.epoch == epoch then
		local ok = true
		local pools = snap.pools
		local poolN = snap.poolN
		if poolN == 1 then
			local pe = pools[1]
			if dc[pe.pid] ~= pe.start then ok = false end
		elseif poolN > 1 then
			for p = 1, poolN do
				local pe = pools[p]
				if dc[pe.pid] ~= pe.start then ok = false; break end
			end
		end
		if ok then
			local tx, tok = snap.tex, snap.tok
			if snap.fxRev ~= SU.vmFxRev.n then ok = false end
			if ok then
				for i = 1, n do
					if tx[i]._bToken ~= tok[i] then
						ok = false
						break
					end
				end
			end
			if ok then
				if poolN == 1 then
					local pe = pools[1]
					dc[pe.pid] = pe.start + pe.count
				else
					for p = 1, poolN do
						local pe = pools[p]
						dc[pe.pid] = pe.start + pe.count
					end
				end
				return n, snap.tails
			end
		end
		snap.valid = false
	end
	if not snap then
		snap = SU.newFxSnap()
		SU.fxSnap = snap
	end
	local sD, sTex, sTok = snap.d, snap.tex, snap.tok
	local sPools = snap.pools
	local rev = SU.vmFxRev
	local cap = n > 0
	local poolN = 0
	local fxCount = 0
	local tails = 0
	for i = 1, n do
		local e = fx[i]
		local vm = e.vm
		SU.wrapVmFx(vm, rev)
		SU.wrapFxEntry(e, rev)
		if not vm.finished then
			fxCount = fxCount + 1
			if e.kind == 19 then tails = tails + 1 end
			if vm.visible then
				local d = vm._defCache
				if d and d.geoRev == vm._geoRev
					and d.aIn == vm.a
					and d.rotIn == vm.rotationZ
					and d.sx == vm.scaleX and d.sy == vm.scaleY then
					local pid = d.pid
					local idx = dc[pid] + 1
					local tex = d.items[idx]
					local px = e.pos1x + d.xOff
					local py = e.pos1y + d.yOff
					if tex and tex._bToken == d.token
						and tex._px == px and tex._py == py then
						dc[pid] = idx
						if cap then
							sD[i] = d
							sTex[i], sTok[i] = tex, d.token
							local pe
							for p = 1, poolN do
								local cand = sPools[p]
								if cand.pid == pid then pe = cand; break end
							end
							if pe then
								pe.count = pe.count + 1
							else
								poolN = poolN + 1
								pe = sPools[poolN]
								if not pe then pe = {}; sPools[poolN] = pe end
								pe.pid, pe.start, pe.count = pid, idx - 1, 1
							end
						end
					else
						cap = false
						drawVMDef("fx", vm, e.pos1x, e.pos1y)
					end
				else
					cap = false
					drawVMDef("fx", vm, e.pos1x, e.pos1y)
				end
			else
				cap = false
			end
		else
			cap = false
		end
	end
	if cap then
		snap.valid = true
		snap.n = n
		snap.tails = tails
		snap.poolN = poolN
		snap.epoch = epoch
		snap.fxRev = rev.n
	else
		snap.valid = false
	end
	return fxCount, tails
end

local function finishDraws()
	-- Batch the per-frame draw-call counter here (0.52.0): every draw path
	-- increments drawCounts[pool.id], so the sum over pools equals the old
	-- per-draw perf.drawCalls increments without a table update per sprite.
	local total = 0
	local allPools, allN, dc = SU.allPools, SU.allPoolCount, drawCounts
	for i = 1, allN do
		local pool = allPools[i]
		local id = pool.id
		local n = dc[id]
		if n > 0 then
			total = total + n
			dc[id] = 0
			if pool.shown ~= n then poolFinish(pool, n) end
		elseif pool.shown > 0 then
			poolFinish(pool, 0)
		end
	end
	if total > 0 then
		SU.perf.drawCalls = SU.perf.drawCalls + total
	end
end

------------------------------------------------------------------------ dialogue / spellcard VM
-- Gui loads stage-face sheets at ANM sprite offsets A=+0, B=+2, C=+3.
-- Stage 6's face09b has two sprites (A0/A1), face10a one (B0) and face10b
-- one (C0); requests beyond loaded sprites fail like SetActiveSprite and
-- leave the portrait VM's current sprite unchanged. Stage 7 reloads the A
-- offset with face12c (one sprite) for msg 0 / 10 (GuiImpl::MsgRead), so
-- faceAKey switches to face_stage_alt_a for the rest of the stage.
local function stageFaceSprite(spriteArg, faceAKey)
	spriteArg = floor(tonumber(spriteArg) or 0)
	if spriteArg < 0 then return nil end
	if spriteArg < 2 then return faceAKey or "face_stage_a", spriteArg end
	if spriteArg == 2 then return "face_stage_b", 0 end
	local fb = Anm.GetFile("face_stage_b")
	if spriteArg == 3 and fb and fb.sprites[1] then return "face_stage_b", 1 end
	local fc = Anm.GetFile("face_stage_c")
	if fc and fc.sprites[spriteArg - 3] then return "face_stage_c", spriteArg - 3 end
	return nil
end

local function resolveFaceSprite(fileKey, localId)
	if not fileKey or localId == nil then return nil end
	local f = Anm.GetFile(fileKey)
	if not (f and f.sprites[localId]) then return nil end
	return fileKey, localId
end

local function lookupSpellcardEntry(name, id)
	local list = stageData and stageData.spellcardNames
	if not list then return nil end
	local len = name and #name or 0
	for i = 1, #list do
		local e = list[i]
		local bytes = e.bytes
		if bytes and #bytes == len then
			local same = true
			for b = 1, len do
				if string.byte(name, b) ~= bytes[b] then same = false; break end
			end
			if same then return e end
		end
	end
	for i = 1, #list do
		if list[i].id == id then return list[i] end
	end
	return list[1]
end

local function startSpellcardVisuals(v)
	local entry = sim and sim.spellcards and sim.spellcards[#sim.spellcards]
	local sprite = entry and entry.sprite or 0
	local name = entry and entry.name or ""
	local id = entry and entry.id or 0
	local sc = lookupSpellcardEntry(name, id)
	local dlg = stageData and stageData.dialogue
	v.spellNameCell = sc and dlg and dlg.textCells and dlg.textCells[sc.cell] or nil
	v.spellNameCellId = sc and sc.cell or nil
	v.spellNameBarLength = (sc and #(sc.bytes or {}) * 15 / 2 + 16) or 0
	v.spellNameVM = Anm.NewVM("text", 7)
	v.spellEnded = false
	local fileKey, localId = stageFaceSprite(sprite, v.faceAKey)
	local faceKeys = v.faceCharKeys or characterFaceKeys()
	v.spellPortraitVM = Anm.NewVM(faceKeys[1], 3)
	fileKey, localId = resolveFaceSprite(fileKey, localId)
	if fileKey then Anm.SetStaticSprite(v.spellPortraitVM, fileKey, localId) end
end

-- Player bomb declaration (Gui::ShowBombNamePortrait / EndPlayerSpellcard):
-- face00a/face01a script 1 (FACE_BOMB_PORTRAIT) enters from the left with the
-- source sprite chosen by BombData.cpp (ReimuA/MarisaB = face A sprite 1,
-- ReimuB/MarisaA = face B sprite 1), while the bomb name uses text.anm
-- script 6 (ANM_SCRIPT_TEXT_BOMB_NAME, left banner). The bomb name cell and
-- metadata come from the imported local pack (shared.bombNames, 0.8.2).
local function bombNameEntry(shotKey)
	local list = data and data.bombNames
	if not list then return nil end
	return list[(floor(tonumber(shotKey) or 0)) + 1] or list[1]
end

local function startBombVisuals(v)
	local entry = bombNameEntry(combat and combat.shotKey)
	local faceKeys = v.faceCharKeys or characterFaceKeys()
	v.bombNameCell = nil
	v.bombNameCellId = nil
	v.bombNameBytes = nil
	v.bombNameBarLength = 0
	v.bombNameVM = nil
	v.bombPortraitVM = nil
	if entry then
		local dlg = stageData and stageData.dialogue
		local cells = dlg and dlg.textCells or (data and data.textCells)
		v.bombNameCell = cells and entry.cell and cells[entry.cell] or nil
		v.bombNameCellId = entry.cell or nil
		v.bombNameBytes = entry.bytes
		v.bombNameBarLength = (#(entry.bytes or {}) * 15 / 2) + 16
		v.bombNameVM = Anm.NewVM("text", 6)
	end
	-- Script 1 lives in the character face A sheet; the source then overrides
	-- the active sprite with face A/B sprite 1 before the first draw.
	local portrait = Anm.NewVM(faceKeys[1], 1)
	if entry then
		local sheetKey = (entry.face == "b") and faceKeys[2] or faceKeys[1]
		local spriteId = floor(tonumber(entry.sprite) or 1)
		if not Anm.SetStaticSprite(portrait, sheetKey, spriteId) then
			Anm.SetStaticSprite(portrait, faceKeys[1], 1)
		end
	end
	v.bombPortraitVM = portrait
end

local function setDialoguePortraitScript(d, idx, scriptArg)
	if idx < 0 or idx > 1 then return end
	local sid = (idx == 0) and scriptArg or (2 + scriptArg)
	local faceKeys = d.faceKeys or characterFaceKeys()
	d.portraits[idx + 1] = Anm.NewVM(faceKeys[1], sid)
end

local function setDialoguePortraitSprite(d, idx, spriteArg)
	if idx < 0 or idx > 1 then return end
	local faceKeys = d.faceKeys or characterFaceKeys()
	local fileKey, localId
	if idx == 0 then
		if spriteArg < 2 then fileKey, localId = faceKeys[1], spriteArg
		elseif spriteArg < 4 then fileKey, localId = faceKeys[2], spriteArg - 2
		else fileKey, localId = faceKeys[3], spriteArg - 4 end
	else
		fileKey, localId = stageFaceSprite(spriteArg, d.faceAKey)
	end
	fileKey, localId = resolveFaceSprite(fileKey, localId)
	local vm = d.portraits[idx + 1]
	if not vm then
		vm = Anm.NewVM(faceKeys[1], idx == 0 and 0 or 2)
		d.portraits[idx + 1] = vm
	end
	if fileKey then Anm.SetStaticSprite(vm, fileKey, localId) end
end

local function startDialogueState(v, scriptId)
	-- GuiImpl::MsgRead on Stage 7 reloads face12c into FACE_STAGE_A and eff07
	-- into ANM_OFFSET_EFFECTS for msg 0 / 10; both persist for the stage.
	if sim and (sim.stageId or 0) >= 7 and (scriptId == 0 or scriptId == 10) then
		v.faceAKey = "face_stage_alt_a"
		v.effectsKey = "effects_alt"
		v.fxCloudSheet = "fx_cloud_alt"
	end
	local d = {
		active = true, script = scriptId, sim = sim, timer = 0, pause = 0,
		ignoreWait = 0, skippable = true, cursor = 1,
		faceAKey = v.faceAKey or "face_stage_a",
		faceKeys = v.faceCharKeys or characterFaceKeys(),
		lines = {}, portraits = {}, instrs = nil, fallback = true,
	}
	local dlg = stageData and stageData.dialogue
	if scriptId ~= nil and dlg and dlg.scripts and dlg.scripts[scriptId] then
		d.instrs = dlg.scripts[scriptId]
		d.fallback = false
	end
	v.dialogue = d
	return d
end

local function syncDialogueState(v)
	if not sim then return end
	local d = v.dialogue
	if sim.msgActive then
		-- Sim stores the raw timeline MSG_READ arg in msgScript and the
		-- character-adjusted msgN.dat script index in msgScriptId (Marisa is
		-- offset by 10 scripts; Stage 5 Easy arg 1 quirk script 3).
		local scriptId = sim.msgScriptId
		if scriptId == nil then scriptId = sim.msgScript end
		if not d or not d.active or d.script ~= scriptId or d.sim ~= sim then
			d = startDialogueState(v, scriptId)
		end
	elseif d and d.active then
		d.active = false
	end
end

local function stepDialogueState(v)
	local d = v.dialogue
	if not d or not d.active then return end
	for i = 1, 2 do
		local ln = d.lines[i]
		if ln then
			ln.age = (ln.age or 0) + 1
			ln.alpha = min(255, floor(ln.age * 255 / 12))
		end
		local vm = d.portraits[i]
		if vm and not vm.finished then Anm.Step(vm) end
	end
	local instrs = d.instrs
	if not instrs then return end
	local guard = 0
	while d.cursor <= #instrs do
		guard = guard + 1
		if guard > 2000 then break end
		local ins = instrs[d.cursor]
		if d.timer < (ins.t or 0) then break end
		local op = ins.o
		local a = ins.a or {}
		if op == 0 then -- MSGDELETE
			d.active = false
			d.finished = true
			if sim.msgActive then
				SU.advanceDialogue()
			end
			return
		elseif op == 1 then -- PORTRAITANMSCRIPT
			setDialoguePortraitScript(d, floor(a[1] or 0), floor(a[2] or 0))
			d.cursor = d.cursor + 1
		elseif op == 2 then -- PORTRAITANMSPRITE
			setDialoguePortraitSprite(d, floor(a[1] or 0), floor(a[2] or 0))
			d.cursor = d.cursor + 1
		elseif op == 3 or op == 8 then -- TEXTDIALOGUE / TEXTINTRO
			local lineIdx = floor(a[2] or 0)
			if lineIdx < 0 or lineIdx > 1 then lineIdx = 0 end
			-- Two msg instructions at the same frame both carry textLine 0 in
			-- msg1.dat (e.g. script 0 at t=60). The original sprite overwrite
			-- would lose the first line; show the second line on row 1.
			if op == 3 and lineIdx == 0 and d.lastLineT == ins.t and d.lastLineIdx == 0
				and not d.lines[2] then
				lineIdx = 1
			end
			if op == 3 and lineIdx == 0 then d.lines[2] = nil end
			d.lines[lineIdx + 1] = { cell = ins.cell, text = ins.text, age = 0, alpha = 0, color = a[1] }
			d.lastLineT, d.lastLineIdx = ins.t, lineIdx
			d.cursor = d.cursor + 1
		elseif op == 4 then -- WAIT
			local wait = floor(a[1] or 0)
			if d.pause < wait then
				d.pause = d.pause + 1
				return
			end
			d.pause = 0
			d.cursor = d.cursor + 1
		elseif op == 5 then -- ANMINTERRUPT
			local idx = floor(a[1] or 0)
			local id = floor(a[2] or 0)
			if idx < 2 then
				local vm = d.portraits[idx + 1]
				if vm then Anm.Interrupt(vm, id) end
			end
			d.cursor = d.cursor + 1
		elseif op == 6 then -- ECLRESUME
			d.ignoreWait = d.ignoreWait + 1
			d.cursor = d.cursor + 1
		elseif op == 7 then -- MUSIC (stage BGM is driven by sim.bossPresent)
			d.cursor = d.cursor + 1
		elseif op == 9 then -- STAGERESULTS (stage-clear score bonus)
			if sim then sim.stageResultsFinished = 1 end
			d.cursor = d.cursor + 1
		elseif op == 11 or op == 12 then -- STAGEEND / MUSICFADEOUT
			d.cursor = d.cursor + 1
		elseif op == 10 then -- MSGHALT
			return
		elseif op == 13 then -- WAITSKIPPABLE
			d.skippable = (floor(a[1] or 0) ~= 0)
			d.cursor = d.cursor + 1
		else
			d.cursor = d.cursor + 1
		end
	end
	d.timer = d.timer + 1
end

local function drawDialogueState(v)
	local d = v.dialogue
	local show = sim and sim.msgActive and d and d.active and not d.finished
	if not show then
		if SU.dialogueUiShown then
			if SU.dialogueBoxShown then
				SU.dialogueBoxShown = false
				if dialogueBox then dialogueBox:Hide() end
			end
			if SU.dialogueTextShown then
				SU.dialogueTextShown = false
				if dialogueText then dialogueText:Hide() end
			end
			SU.dialogueUiShown = false
		end
		return
	end
	-- Box height slides in over the first 60 ticks (source DrawDialogue).
	local h = 48
	if d.instrs and d.timer < 60 then h = max(1, floor(d.timer * 48 / 60)) end
	if dialogueBox then
		if SU.dialogueBoxH ~= h then
			SU.dialogueBoxH = h
			dialogueBox:SetSize(288, h)
		end
		if not SU.dialogueBoxShown then
			SU.dialogueBoxShown = true
			SU.dialogueUiShown = true
			dialogueBox:Show()
		end
	end
	if d.fallback then
		if dialogueText then
			if not SU.dialogueTextShown then
				SU.dialogueTextShown = true
				SU.dialogueUiShown = true
				dialogueText:Show()
			end
			setText(dialogueText, "DIALOGUE  -  press Z or Enter to continue")
		end
		return
	end
	if SU.dialogueTextShown then
		SU.dialogueTextShown = false
		if dialogueText then dialogueText:Hide() end
		if not SU.dialogueBoxShown then SU.dialogueUiShown = false end
	end
	-- Portraits (face ANM scripts/positions are in 640x480 view coordinates).
	for i = 1, 2 do
		local vm = d.portraits[i]
		if vm and vm.visible then
			drawVM("ui", vm, vm.posX - PF_X, vm.posY - PF_Y, nil)
		end
	end
	-- Two dialogue lines at the text.anm script positions (view 96,388/412).
	local dlg = stageData and stageData.dialogue
	local cells = dlg and dlg.textCells
	local sheets = stageSheets()
	for i = 1, 2 do
		local ln = d.lines[i]
		local cell = ln and ln.cell and cells and cells[ln.cell]
		if cell then
			local a = (ln.alpha or 0) / 255
			if a > 0.004 then
				local textSheet, sheetKey = textSheetForCell(sheets, cell)
				local texW = textSheet and textSheet.width or SPRITE_SHEET
				local texH = textSheet and textSheet.height or SPRITE_SHEET
				local x = 96 - PF_X
				local y = (i == 1 and 388 or 412) - PF_Y
				drawRect("ui", sheetKey, x, y, cell.w, cell.h,
					cell.x / texW, cell.y / texH, (cell.x + cell.w) / texW, (cell.y + cell.h) / texH,
					1, 1, 1, a)
			end
		end
	end
end

local function modPositive(v, m)
	v = v % m
	if v < 0 then v = v + m end
	return v
end

-- Repeats the full sheet texture over a playfield-clipped rectangle (used by
-- the spellcard background which tiles the 256x256 eff01 cloud texture over
-- the 384x448 playfield and scrolls it vertically).
local function drawTiled(layerKey, sheetKey, fileKey, rectX, rectY, rectW, rectH, uvx, uvy,
		r, g, b, a, add)
	local dc = drawCounts
	local epoch = SU.sheetEpoch
	local cache = SU.tileCache
	-- Unchanged spell-cloud draw cache (0.58.0, early-validated 0.78.0):
	-- validates raw UV offsets so a hit skips GetFile/texW lookup/work as well
	-- as pool lookup, modPositive/floor tiling setup and re-clipping cells.
	if cache and a > 0 and cache.layerKey == layerKey and cache.sheetKey == sheetKey
		and cache.fileKey == fileKey and cache.epoch == epoch
		and SU.drawSheetValid[sheetKey] and cache.rectX == rectX
		and cache.rectY == rectY and cache.rectW == rectW and cache.rectH == rectH
		and cache.uvx == uvx and cache.uvy == uvy
		and cache.r == r and cache.g == g and cache.b == b and cache.a == a
		and cache.add == add then
		local cpid = cache.pid
		if dc[cpid] == cache.start then
			cache.hits = (cache.hits or 0) + 1
			dc[cpid] = cache.start + cache.draws
			return
		end
	end
	local f = Anm.GetFile(fileKey)
	if not f then return end
	if not SU.drawSheetValid[sheetKey] then return end
	if a <= 0 then return end
	local byLayer = SU.poolLookup[layerKey]
	local pool = byLayer and byLayer[sheetKey]
	if not pool or pool.epoch ~= epoch then pool = getPool(layerKey, sheetKey) end
	local pid = pool.id
	local items = pool.items
	local startCount = dc[pid]
	local texW, texH = f.width or SPRITE_SHEET, f.height or SPRITE_SHEET
	local scrollX, scrollY = uvx * texW, uvy * texH
	local sx = modPositive(scrollX, texW)
	local sy = modPositive(scrollY, texH)
	local n0 = floor((rectX + sx) / texW)
	local n1 = floor((rectX + rectW + sx) / texW) + 1
	local m0 = floor((rectY + sy) / texH)
	local m1 = floor((rectY + rectH + sy) / texH) + 1
	local layer = pool.layer
	local perf = SU.perf
	local wantBlend = add and "ADD" or "BLEND"
	local rx0, ry0 = rectX, rectY
	local rx1, ry1 = rectX + rectW, rectY + rectH
	for ny = m0, m1 do
		local ty = ny * texH - sy
		local y0, y1 = max(ty, ry0), min(ty + texH, ry1)
		if y1 > y0 then
			local v0 = (y0 - ty) / texH
			local v1 = (y1 - ty) / texH
			for nx = n0, n1 do
				local tx = nx * texW - sx
				local x0, x1 = max(tx, rx0), min(tx + texW, rx1)
				if x1 > x0 then
					local u0 = (x0 - tx) / texW
					local u1 = (x1 - tx) / texW
					local w, h = x1 - x0, y1 - y0
					if w > 0 and h > 0 and a > 0 then
						local n = dc[pid] + 1
						dc[pid] = n
						local tex = items[n]
						if not tex then tex = poolTake(pool, n) end
						if tex then
							tex._bToken = nil
							local px, py = PF_X + x0, PF_Y + y0
							if tex._px ~= px or tex._py ~= py then
								tex._py = py
								tex._px = px
								tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
								perf.pointUpdates = perf.pointUpdates + 1
							end
							if tex._w ~= w or tex._h ~= h then
								tex._w, tex._h = w, h
								tex._fastInfo = nil
								tex:SetSize(w, h)
								perf.sizeUpdates = perf.sizeUpdates + 1
							end
							if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
								tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
								tex._fastInfo = nil
								tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
								perf.texcoordUpdates = perf.texcoordUpdates + 1
							end
							if tex._cr ~= r or tex._cg ~= g or tex._cb ~= b or tex._ca ~= a then
								tex._cr, tex._cg, tex._cb, tex._ca = r, g, b, a
								tex._fastTint = nil
								tex:SetVertexColor(r, g, b, a)
								perf.colorUpdates = perf.colorUpdates + 1
							end
							if tex._wantBlend ~= wantBlend then
								tex._wantBlend = wantBlend
								perf.blendUpdates = perf.blendUpdates + 1
								if tex.SetBlendMode then
									local ok = pcall(tex.SetBlendMode, tex, wantBlend)
									if not ok and add then
										pcall(tex.SetBlendMode, tex, "BLEND")
										tex._wantBlend = "BLEND"
									end
								end
							end
							if tex._rot ~= 0 then
								tex._rot = 0
								perf.rotationUpdates = perf.rotationUpdates + 1
								if rotationSupported and tex.SetRotation then
									local ok = pcall(tex.SetRotation, tex, 0)
									if not ok then rotationSupported = false end
								end
							end
							if not tex._shown then
								tex._shown = true
								tex:Show()
								perf.showUpdates = perf.showUpdates + 1
							end
						end
					end
				end
			end
		end
	end
	if not cache then cache = { hits = 0 }; SU.tileCache = cache end
	cache.pool, cache.pid, cache.epoch, cache.start = pool, pid, epoch, startCount
	cache.layerKey, cache.sheetKey, cache.fileKey = layerKey, sheetKey, fileKey
	cache.rectX, cache.rectY, cache.rectW, cache.rectH = rectX, rectY, rectW, rectH
	cache.uvx, cache.uvy = uvx, uvy
	cache.sx, cache.sy = sx, sy
	cache.scrollX, cache.scrollY = scrollX, scrollY
	cache.r, cache.g, cache.b, cache.a, cache.add = r, g, b, a, add
	cache.items = items
	cache.draws = dc[pid] - startCount
end

-- Spell-cloud background fast path (0.88.0): the spellcard eff-cloud draw is
-- the only drawTiled caller. Its VM render inputs (uv scroll, tint, alpha,
-- blend) sit behind a revision-bump proxy and the unchanged-frame cache
-- validates one shared revision plus the VM identity/sheet/epoch/pool start
-- instead of recomputing the 14 drawTiled arguments and comparing them every
-- frame; any raw VM write or argument change bumps the revision / changes the
-- key and falls through to the exact drawTiled miss path.
SU.spellVmRev = { n = 0 }
SU.spellVmWrap = setmetatable({}, { __mode = "k" })
SU.SPELL_VM_FIELDS = {
	uvx = true, uvy = true, r = true, g = true, b = true, a = true, blendAdd = true,
}

function SU.wrapSpellVm(vm)
	local h = SU.spellVmWrap[vm]
	if h then
		h.watch = true
		return
	end
	local state = {
		uvx = vm.uvx, uvy = vm.uvy, r = vm.r, g = vm.g, b = vm.b,
		a = vm.a, blendAdd = vm.blendAdd,
	}
	h = { watch = true, state = state }
	SU.makeFxProxy(vm, state, SU.SPELL_VM_FIELDS, SU.spellVmRev, h)
	SU.spellVmWrap[vm] = h
end

function SU.drawSpellCloud(v, vm, stats)
	local alpha = vm.a / 255
	if alpha <= 0.001 then return end
	local dc = drawCounts
	local epoch = SU.sheetEpoch
	local cache = SU.tileCache
	local rev = SU.spellVmRev
	if cache and cache.vmRef == vm and cache.rev == rev.n
		and cache.epoch == epoch
		and cache.fxCloudSheet == v.fxCloudSheet and cache.effectsKey == v.effectsKey
		and dc[cache.pid] == cache.start then
		local cpid = cache.pid
		cache.hits = (cache.hits or 0) + 1
		dc[cpid] = cache.start + cache.draws
		stats.spellBackground = true
		return
	end
	SU.wrapSpellVm(vm)
	local revN = rev.n
	local sheetKey = v.fxCloudSheet or "fx_cloud"
	local fileKey = v.effectsKey or "effects"
	drawTiled("bg", sheetKey, fileKey, 0, 0, PF_W, PF_H, vm.uvx, vm.uvy,
		vm.r / 255, vm.g / 255, vm.b / 255, alpha, vm.blendAdd)
	cache = SU.tileCache
	if cache then
		cache.vmRef = vm
		cache.rev = revN
		cache.fxCloudSheet = v.fxCloudSheet
		cache.effectsKey = v.effectsKey
	end
	stats.spellBackground = true
end
------------------------------------------------------------------------ UI construction
-- The play window keeps its original 640x480 logical layout (and 656x576
-- frame) and scales the whole frame to fill most of UIParent at the default
-- UI scale. WoW scales child frames, textures, hitboxes and fonts together.
function SU.uiSize()
	local pw, ph
	if UIParent and UIParent.GetWidth and UIParent.GetHeight then
		local okW, w = pcall(UIParent.GetWidth, UIParent)
		local okH, h = pcall(UIParent.GetHeight, UIParent)
		if okW and type(w) == "number" and w > 0 then pw = w end
		if okH and type(h) == "number" and h > 0 then ph = h end
	end
	if (not pw or not ph) and type(GetScreenWidth) == "function" and type(GetScreenHeight) == "function" then
		local okW, w = pcall(GetScreenWidth)
		local okH, h = pcall(GetScreenHeight)
		if (not pw) and okW and type(w) == "number" and w > 0 then pw = w end
		if (not ph) and okH and type(h) == "number" and h > 0 then ph = h end
	end
	if not pw or not ph or pw <= 0 or ph <= 0 then return nil, nil end
	return pw, ph
end

local function computeLayoutScale()
	local pw, ph = SU.uiSize()
	if not pw or not ph then return 1 end
	local s = min(pw * LAYOUT_MARGIN / FRAME_W, ph * LAYOUT_MARGIN / FRAME_H)
	if s < 0.25 then s = 0.25 end
	if s > 8 then s = 8 end
	return floor(s * 1000 + 0.5) / 1000
end

-- Compute the current frame/playfield/HUD/overlay/chrome rectangles in
-- UIParent coordinates (origin bottom-left, y up). Windowed mode fits the
-- 656x576 logical frame at 96% of UIParent unchanged. Fullscreen mode makes
-- the 4:3 main game area (the 384x448 playfield) dominate the display: its
-- uniform scale fills the height/width available between slim header/footer
-- bars, the HUD column is laid out beside it in the remaining horizontal
-- area (or overlaid as a translucent compact panel when the screen is too
-- narrow), and the menu/panel overlay is independently contain-scaled and
-- centered between the bars. All transforms preserve aspect (no stretching).
function SU.layoutMetrics()
	local pw, ph = SU.uiSize()
	local fs = T.Settings and T.Settings.GetPlayFullscreen and T.Settings.GetPlayFullscreen() and true or false
	if not pw or not ph then pw, ph = FRAME_W, FRAME_H end
	local winScale = min(pw * LAYOUT_MARGIN / FRAME_W, ph * LAYOUT_MARGIN / FRAME_H)
	if winScale < 0.25 then winScale = 0.25 end
	if winScale > 8 then winScale = 8 end
	winScale = floor(winScale * 1000 + 0.5) / 1000
	local function makeRect(left, topFromTop, width, height, scale, logicalW, logicalH)
		return {
			left = left, bottom = ph - (topFromTop + height),
			width = width, height = height,
			right = left + width, top = ph - topFromTop,
			scale = scale or 1,
			logicalW = logicalW, logicalH = logicalH,
		}
	end
	if not fs then
		local fw, fh = FRAME_W * winScale, FRAME_H * winScale
		local fl, fb = (pw - fw) / 2, (ph - fh) / 2
		local ftop = ph - (fb + fh)
		local frameRect = {
			left = fl, bottom = fb, width = fw, height = fh,
			right = fl + fw, top = fb + fh, scale = winScale,
			logicalW = FRAME_W, logicalH = FRAME_H,
		}
		local contentRect = {
			left = fl, bottom = fb, width = fw, height = fh,
			right = fl + fw, top = fb + fh, scale = winScale,
			logicalW = FRAME_W, logicalH = FRAME_H,
		}
		local viewRect = makeRect(fl + 8 * winScale, ftop + 34 * winScale,
			VIEW_W * winScale, VIEW_H * winScale, winScale, VIEW_W, VIEW_H)
		local playfieldRect = makeRect(fl + (8 + PF_X) * winScale, ftop + (34 + PF_Y) * winScale,
			PF_W * winScale, PF_H * winScale, winScale, PF_W, PF_H)
		local hudRect = makeRect(fl + (8 + HUD_X) * winScale, ftop + 34 * winScale,
			208 * winScale, 480 * winScale, winScale, 208, 480)
		local charRect = makeRect(fl + (8 + HUD_X) * winScale, ftop + 34 * winScale,
			208 * winScale, 480 * winScale, winScale, 208, 480)
		local overlayRect = makeRect(fl + 8 * winScale, ftop + 34 * winScale,
			VIEW_W * winScale, VIEW_H * winScale, winScale, VIEW_W, VIEW_H)
		local headerRect = makeRect(fl, ftop, FRAME_W * winScale, 34 * winScale, winScale, FRAME_W, 34)
		local footerRect = makeRect(fl, ftop + 514 * winScale, FRAME_W * winScale, 62 * winScale, winScale, FRAME_W, 62)
		return {
			fullscreen = false,
			uiW = pw, uiH = ph,
			windowScale = winScale,
			contentScale = winScale,
			chromeScale = winScale,
			playfieldScale = winScale,
			overlayScale = winScale,
			hudScale = winScale,
			charScale = winScale,
			hudOverlay = false,
			charOverlay = false,
			sideColumns = false,
			hudTwoColumn = false,
			frame = frameRect, content = contentRect, view = viewRect,
			playfield = playfieldRect, hud = hudRect, char = charRect,
			overlay = overlayRect, header = headerRect, footer = footerRect,
			bars = { left = 0, right = 0, bottom = 0, top = 0 },
		}
	end
	-- Fullscreen: NO full-width header/footer bars. The 384x448 playfield
	-- fills the full screen height (width-limited screens center it both
	-- ways) and is centered horizontally. The leftover left/right regions
	-- are full-height side panels: left character identity card and right
	-- stats/controls/chrome panel. On narrow/portrait/square screens compact
	-- translucent character, HUD and chrome cards sit inside the playfield.
	local chromeScale = ph / 1080 * 0.78
	if chromeScale < 0.62 then chromeScale = 0.62 end
	if chromeScale > 1.25 then chromeScale = 1.25 end
	chromeScale = floor(chromeScale * 1000 + 0.5) / 1000
	local availH = ph
	if availH < 1 then availH = 1 end
	local pfScale = min(availH / PF_H, pw / PF_W)
	if pfScale <= 0 then pfScale = 0.0001 end
	local pfW, pfH = PF_W * pfScale, PF_H * pfScale
	local pfLeft = (pw - pfW) / 2
	local pfTop = (availH - pfH) / 2
	local pfRight = pfLeft + pfW
	local sideW = pfLeft
	local sideThreshold = max(120, 0.70 * 208 * pfScale)
	local side = sideW >= sideThreshold
	local margin = max(2, floor(6 * chromeScale))
	local hudLeft, hudTop, hudW, hudH, hudScale, hudOverlay, hudLogicalW, hudLogicalH
	local charLeft, charTop, charW, charH, charScale, charOverlay, charLogicalW, charLogicalH
	local chromeLeft, chromeTop, chromeW, chromeH, chromeScaleVal, chromeOverlay, chromeLogicalW, chromeLogicalH
	local hudTwoColumn = false
	if side then
		hudOverlay = false
		charOverlay = false
		if sideW < 1 then sideW = 1 end
		local colScale = min(pfScale, sideW / 208)
		if colScale <= 0 then colScale = 0.01 end
		hudScale = colScale
		charScale = colScale
		-- Side panels span the full screen height with no chrome bars.
		hudLeft = pw - sideW
		hudTop = 0
		hudW = sideW
		hudH = availH
		hudLogicalW = sideW / colScale
		hudLogicalH = availH / colScale
		charLeft = 0
		charTop = 0
		charW = sideW
		charH = availH
		charLogicalW = sideW / colScale
		charLogicalH = availH / colScale
		-- Chrome widgets live directly inside the right side panel area.
		chromeOverlay = false
		chromeScaleVal = colScale
		chromeLeft, chromeTop, chromeW, chromeH = hudLeft, hudTop, hudW, hudH
		chromeLogicalW, chromeLogicalH = hudLogicalW, hudLogicalH
	else
		hudOverlay = true
		charOverlay = true
		hudScale = min(pfScale * 0.72, (pfW * 0.55) / 208, (pfH * 0.62) / 448)
		if hudScale < 0.2 then hudScale = 0.2 end
		hudLogicalW = 208
		hudLogicalH = 448
		hudW = 208 * hudScale
		hudH = 448 * hudScale
		hudLeft = pfLeft + pfW - margin - hudW
		local cardTop = pfTop + margin
		hudTop = cardTop
		charScale = hudScale
		charLogicalW = 208
		charLogicalH = 272
		charW = 208 * charScale
		charH = 272 * charScale
		charLeft = pfLeft + margin
		charTop = cardTop
		-- Compact chrome card docked below the HUD card in the top-right
		-- column (never a full-width strip, clear of the bottom player area).
		chromeOverlay = true
		chromeLogicalW, chromeLogicalH = 208, 168
		chromeScaleVal = hudScale
		local availBelow = (pfTop + pfH - margin) - (hudTop + hudH + margin)
		if availBelow > 0 then
			local fitH = availBelow / chromeLogicalH
			if fitH < chromeScaleVal then chromeScaleVal = fitH end
		end
		if chromeScaleVal < 0.15 then chromeScaleVal = 0.15 end
		chromeW = chromeLogicalW * chromeScaleVal
		chromeH = chromeLogicalH * chromeScaleVal
		chromeLeft = hudLeft + hudW - chromeW
		chromeTop = hudTop + hudH + margin
	end
	-- Card/panel overlay is keep within the centered playfield footprint so
	-- menus/panels never cover the full-height side panels or chrome.
	local overlayScale = min(pfW / VIEW_W, availH / VIEW_H)
	if overlayScale <= 0 then overlayScale = 0.0001 end
	local ovW, ovH = VIEW_W * overlayScale, VIEW_H * overlayScale
	local ovLeft = pfLeft + (pfW - ovW) / 2
	local ovTop = pfTop + (pfH - ovH) / 2
	local viewX = pfLeft - PF_X * pfScale
	local viewY = pfTop - PF_Y * pfScale
	local frameRect = {
		left = 0, bottom = 0, width = pw, height = ph,
		right = pw, top = ph, scale = 1, logicalW = pw, logicalH = ph,
	}
	local contentRect = {
		left = 0, bottom = 0, width = pw, height = ph,
		right = pw, top = ph, scale = 1, logicalW = pw, logicalH = ph,
	}
	local function zeroRect()
		return {
			left = 0, bottom = 0, width = 0, height = 0,
			right = 0, top = 0, scale = 1, logicalW = 0, logicalH = 0,
			hidden = true,
		}
	end
	return {
		fullscreen = true,
		uiW = pw, uiH = ph,
		windowScale = winScale,
		contentScale = pfScale,
		playfieldScale = pfScale,
		overlayScale = overlayScale,
		hudScale = hudScale,
		charScale = charScale,
		chromeScale = chromeScaleVal,
		chromeOverlay = chromeOverlay,
		chromeLogicalW = chromeLogicalW,
		chromeLogicalH = chromeLogicalH,
		hudOverlay = hudOverlay,
		charOverlay = charOverlay,
		sideColumns = side,
		hudTwoColumn = hudTwoColumn,
		frame = frameRect, content = contentRect,
		view = makeRect(viewX, viewY, VIEW_W * pfScale, VIEW_H * pfScale, pfScale, VIEW_W, VIEW_H),
		playfield = makeRect(pfLeft, pfTop, pfW, pfH, pfScale, PF_W, PF_H),
		hud = makeRect(hudLeft, hudTop, hudW, hudH, hudScale, hudLogicalW, hudLogicalH),
		char = makeRect(charLeft, charTop, charW, charH, charScale, charLogicalW, charLogicalH),
		chrome = makeRect(chromeLeft, chromeTop, chromeW, chromeH, chromeScaleVal, chromeLogicalW, chromeLogicalH),
		overlay = makeRect(ovLeft, ovTop, ovW, ovH, overlayScale, VIEW_W, VIEW_H),
		header = zeroRect(),
		footer = zeroRect(),
		bars = { left = 0, right = 0, bottom = 0, top = 0 },
	}
end

-- HUD column label layout. Windowed positions are the original 0.22/0.70
-- logical coordinates and never change. Fullscreen side mode lays out the
-- right stats/help panel as a single column spread across the full panel
-- height (the left side is the character card), and the compact overlay HUD
-- uses a padded single column inside its 208x448 logical box on narrow
-- screens.
SU.HUD_WINDOWED_POS = {
	title = { 0, -24 }, sub = { 0, -50 }, scoreCaption = { 0, -86 },
	score = { 0, -102 }, high = { 0, -124 }, lives = { 0, -142 },
	power = { 0, -164 }, graze = { 0, -186 }, continues = { 0, -204 },
	boss = { 0, -224 }, spell = { 0, -246 }, hint1 = { 0, -330 },
	hint2 = { 0, -348 }, hint3 = { 0, -366 }, hint4 = { 0, -384 },
	hintMouse = { 0, -402 },
}
SU.HUD_EXTRA_WIDGETS = { "controlsCaption", "statusCaption", "hint5", "hint6" }
SU.hudVisibleWanted = false

-- Fullscreen right side panel layout (single shared coordinate system for
-- the HUD stats/controls labels and the chrome widgets that moved out of the
-- removed header/footer bars: title, badge, 3x3 footer buttons, status and
-- FPS). Minimum logical height is 448; taller 16:10 panels absorb spare
-- height in the gap above the bottom-anchored button/status/FPS block.
SU.sidePanelMetrics = function(m)
	local logicalW = (m and m.hud and m.hud.logicalW) or 208
	local logicalH = (m and m.hud and m.hud.logicalH) or 448
	local safeTop = 8
	local safeBottom = logicalH - 8
	if safeBottom < safeTop + 200 then safeBottom = safeTop + 200 end
	local pad = logicalW >= 300 and 30 or 14
	local contentW = logicalW - pad * 2
	local top = safeTop
	local y = {
		headerTitle = top,
		headerBadge = top + 18,
		title = top + 31,
		sub = top + 49,
		rule = top + 64,
		scoreCaption = top + 67,
		score = top + 79,
		high = top + 100,
		lives = top + 112,
		power = top + 126,
		graze = top + 140,
		sep = top + 153.5,
		statusCaption = top + 157,
		boss = top + 169,
		spell = top + 183,
		controlsCaption = top + 199,
		hint1 = top + 212,
	}
	local hintStep = 12
	local fpsTop = safeBottom - 11
	local statusH = 44
	local statusTop = fpsTop - 4 - statusH
	local btnGap = 3
	local btnH = 22
	local btnRows = 3
	local btnTop = statusTop - 5 - (btnH * btnRows + btnGap * (btnRows - 1))
	return {
		logicalW = logicalW, logicalH = logicalH,
		safeTop = safeTop, safeBottom = safeBottom,
		pad = pad, contentW = contentW, y = y, hintStep = hintStep,
		fpsTop = fpsTop, statusTop = statusTop, statusH = statusH,
		btnTop = btnTop, btnH = btnH, btnGap = btnGap, btnRows = btnRows,
	}
end

SU.applyHudLayout = function(m)
	local H = SU.layout.hud
	if not H or not hud or not hud.title then return end
	local pos = {}
	local pad, ruleY, sepY
	if not m.fullscreen then
		for name, p in pairs(SU.HUD_WINDOWED_POS) do pos[name] = { p[1], p[2] } end
		SU.layout.hudTwoColumn = false
	elseif m.hudOverlay then
		pad = 8
		pos = {
			title = { pad, -28 }, sub = { pad, -54 }, scoreCaption = { pad, -90 },
			score = { pad, -106 }, high = { pad, -128 }, lives = { pad, -146 },
			power = { pad, -168 }, graze = { pad, -190 }, continues = { pad, -208 },
			boss = { pad, -226 }, spell = { pad, -248 }, hint1 = { pad, -326 },
			hint2 = { pad, -344 }, hint3 = { pad, -362 }, hint4 = { pad, -380 },
			hintMouse = { pad, -398 },
		}
		SU.layout.hudTwoColumn = false
	else
		-- Fullscreen side stats/controls column sharing the panel with the
		-- moved chrome widgets (title/badge/buttons/status/FPS).
		local sp = SU.sidePanelMetrics(m)
		local y = sp.y
		pad = sp.pad
		ruleY = y.rule
		sepY = y.sep
		local hintStep = sp.hintStep
		pos = {
			title = { pad, -y.title }, sub = { pad, -y.sub },
			scoreCaption = { pad, -y.scoreCaption }, score = { pad, -y.score },
			high = { pad, -y.high }, lives = { pad, -y.lives },
			power = { pad, -y.power }, graze = { pad, -y.graze },
			statusCaption = { pad, -y.statusCaption },
			boss = { pad, -y.boss }, spell = { pad, -y.spell },
			controlsCaption = { pad, -y.controlsCaption },
			hint1 = { pad, -y.hint1 },
			hint2 = { pad, -(y.hint1 + hintStep) },
			hint3 = { pad, -(y.hint1 + hintStep * 2) },
			hint4 = { pad, -(y.hint1 + hintStep * 3) },
			hint5 = { pad, -(y.hint1 + hintStep * 4) },
			hint6 = { pad, -(y.hint1 + hintStep * 5) },
			hintMouse = { pad, -(y.hint1 + hintStep * 6) },
		}
		SU.layout.hudTwoColumn = false
	end
	for name, p in pairs(pos) do
		local fs = hud[name]
		if fs then
			fs:ClearAllPoints()
			fs:SetPoint("TOPLEFT", H, "TOPLEFT", p[1], p[2])
		end
	end
	-- Fullscreen side panel is vertically packed; place the continues counter
	-- right-aligned on the STATUS caption row so it never overlaps any HUD or
	-- chrome widget. Windowed/overlay use the dedicated row between graze and
	-- boss (already anchored above).
	if hud.continues and m.fullscreen and not m.hudOverlay then
		local sp = SU.sidePanelMetrics(m)
		hud.continues:ClearAllPoints()
		hud.continues:SetPoint("TOPRIGHT", H, "TOPRIGHT", -sp.pad, -sp.y.statusCaption)
	end
	local decor = SU.hudDecor
	if decor and m.fullscreen and not m.hudOverlay then
		local contentW = max(40, (m.hud.logicalW or 208) - pad * 2)
		if decor.rule then
			decor.rule:ClearAllPoints()
			decor.rule:SetPoint("TOPLEFT", H, "TOPLEFT", pad, -(ruleY or 0))
			decor.rule:SetSize(contentW, 1.5)
		end
		if decor.divider then
			decor.divider:ClearAllPoints()
			decor.divider:SetPoint("TOPLEFT", H, "TOPLEFT", pad, -(sepY or 0))
			decor.divider:SetSize(contentW, 1.5)
		end
	end
end

-- Chrome widgets moved from the removed fullscreen header/footer bars into
-- the right side panel (or a compact card below the HUD card on narrow
-- screens). Kept in SU.chrome so no new top-level locals are added.
SU.chrome = {
	mode = "windowed",
	title = nil, badge = nil, status = nil, fps = nil,
	buttons = {}, layout = nil, contentW = nil,
}
SU.CHROME_BUTTON_KEYS = {
	"pause", "restart", "close", "slots", "settings",
	"replays", "music", "ending", "board",
}
SU.CHROME_BUTTON_WINDOWED = {
	pause = { x = 8, top = 26, w = 70, h = 28 },
	restart = { x = 80, top = 26, w = 76, h = 28 },
	close = { x = 158, top = 26, w = 62, h = 28 },
	slots = { x = 222, top = 26, w = 62, h = 28 },
	settings = { x = 286, top = 26, w = 76, h = 28 },
	replays = { x = 364, top = 26, w = 72, h = 28 },
	music = { x = 438, top = 26, w = 64, h = 28 },
	ending = { x = 504, top = 26, w = 64, h = 28 },
	board = { x = 572, top = 26, w = 56, h = 28 },
}

SU.updateHeaderTitle = function()
	if not headerTitle then return end
	local full = SU.headerTitleFull or headerTitle:GetText() or ""
	local C = SU.chrome
	if C and C.mode and C.mode ~= "windowed" and C.contentW then
		setText(headerTitle, SU.fitText(full, C.contentW, "GameFontNormalLarge"))
	else
		setText(headerTitle, full)
	end
end

SU.applyChromeLayout = function(m)
	local C = SU.chrome
	local chromeFrame = SU.layout.chrome
	local headerBar, footerBar = SU.layout.header, SU.layout.footer
	local title, badge, status, fps = C.title, C.badge, C.status, C.fps
	local buttons = C.buttons or {}
	if not chromeFrame or not title then return end
	local function attach(w, parent)
		if not w or not parent then return end
		local shown = true
		if fps and w == fps then shown = SU.fps.shown == true end
		w:ClearAllPoints()
		if w.SetParent then w:SetParent(parent) end
		if w.SetFrameLevel then w:SetFrameLevel(parent:GetFrameLevel() + 1) end
		if shown then w:Show() else w:Hide() end
	end
	if not m.fullscreen then
		C.mode = "windowed"
		C.contentW = nil
		C.layout = { mode = "windowed" }
		chromeFrame:Hide()
		if SU.layout.chromeBg then SU.layout.chromeBg:Hide() end
		attach(title, headerBar)
		attach(badge, headerBar)
		attach(status, footerBar)
		attach(fps, footerBar)
		if title and headerBar then
			title:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 12, -10)
			title:SetWidth(0)
			title:SetHeight(0)
		end
		if badge and headerBar then
			badge:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", -12, -11)
			badge:SetWidth(0)
			badge:SetHeight(0)
		end
		if status and footerBar then
			status:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 9, -5)
			status:SetWidth(0)
			status:SetHeight(0)
			if status.SetWordWrap then pcall(status.SetWordWrap, status, false) end
		end
		if fps and footerBar then
			fps:SetPoint("TOPRIGHT", footerBar, "TOPRIGHT", -12, 8)
			fps:SetWidth(0)
			fps:SetHeight(0)
		end
		for i = 1, #SU.CHROME_BUTTON_KEYS do
			local key = SU.CHROME_BUTTON_KEYS[i]
			local b = buttons[key]
			local spec = SU.CHROME_BUTTON_WINDOWED[key]
			attach(b, footerBar)
			if b and spec and footerBar then
				b:SetSize(spec.w, spec.h)
				b:SetPoint("TOPLEFT", footerBar, "TOPLEFT", spec.x, -spec.top)
			end
		end
		SU.updateHeaderTitle()
		return
	end
	local overlayMode = m.chromeOverlay == true
	local logicalW, logicalH, pad, contentW
	local yTitle, yBadge, yStatus, yFps, statusH
	local btnTop, btnH, btnGap, btnRows
	if overlayMode then
		C.mode = "overlay"
		logicalW = m.chromeLogicalW or 208
		logicalH = m.chromeLogicalH or 164
		pad = 12
		contentW = logicalW - pad * 2
		yTitle, yBadge = 5, 23
		btnTop, btnH, btnGap, btnRows = 37, 20, 2, 3
		yStatus, statusH = 103, 44
		yFps = 150
	else
		C.mode = "side"
		local sp = SU.sidePanelMetrics(m)
		logicalW, logicalH = sp.logicalW, sp.logicalH
		pad, contentW = sp.pad, sp.contentW
		yTitle = sp.y.headerTitle
		yBadge = sp.y.headerBadge
		btnTop, btnH, btnGap, btnRows = sp.btnTop, sp.btnH, sp.btnGap, sp.btnRows
		yStatus, statusH = sp.statusTop, sp.statusH
		yFps = sp.fpsTop
	end
	C.contentW = contentW
	chromeFrame:Show()
	if SU.layout.chromeBg then
		if overlayMode then
			SU.layout.chromeBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			SU.layout.chromeBg:Show()
		else
			SU.layout.chromeBg:Hide()
		end
	end
	attach(title, chromeFrame)
	attach(badge, chromeFrame)
	attach(status, chromeFrame)
	attach(fps, chromeFrame)
	if title then
		title:SetWidth(contentW)
		title:SetHeight(0)
		title:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yTitle)
	end
	if badge then
		badge:SetWidth(contentW)
		badge:SetHeight(0)
		badge:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yBadge)
	end
	if status then
		status:SetWidth(contentW)
		status:SetHeight(statusH)
		if status.SetWordWrap then pcall(status.SetWordWrap, status, true) end
		status:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yStatus)
	end
	if fps then
		fps:SetWidth(contentW)
		fps:SetHeight(0)
		fps:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yFps)
	end
	local layout = {
		mode = C.mode, logicalW = logicalW, logicalH = logicalH,
		pad = pad, contentW = contentW, buttons = {},
		title = { x = pad, y = yTitle, w = contentW, h = 17 },
		badge = { x = pad, y = yBadge, w = contentW, h = 11 },
		status = { x = pad, y = yStatus, w = contentW, h = statusH },
		fps = { x = pad, y = yFps, w = contentW, h = 11 },
	}
	local colW = (contentW - btnGap * 2) / 3
	for i = 1, #SU.CHROME_BUTTON_KEYS do
		local key = SU.CHROME_BUTTON_KEYS[i]
		local b = buttons[key]
		local col = (i - 1) % 3
		local row = floor((i - 1) / 3)
		local x = pad + col * (colW + btnGap)
		local y = btnTop + row * (btnH + btnGap)
		attach(b, chromeFrame)
		if b then
			b:SetSize(colW, btnH)
			b:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", x, -y)
		end
		layout.buttons[key] = { x = x, y = y, w = colW, h = btnH }
	end
	C.layout = layout
	SU.updateHeaderTitle()
end

-- Left character card layout. Side mode centers a group (caption, face
-- portrait from the shared Reimu/Marisa face sheet, big character name,
-- shot type/description, difficulty and bomb) vertically inside the full
-- left panel; narrow overlay mode uses a compact 208x272 card at the top
-- left of the centered playfield.
SU.applyCharLayout = function(m)
	local C = SU.layout.char
	local ui = SU.charUI
	if not C or not ui or not ui.name then return end
	if not m.fullscreen then return end
	local scale = m.char.scale > 0 and m.char.scale or 1
	local logicalW = m.char.logicalW or 208
	local logicalH = m.char.logicalH or 448
	local safeTop, safeBottom
	if m.charOverlay then
		safeTop, safeBottom = 8, logicalH - 8
	else
		-- Side panel already spans the safe area between the chrome bars.
		safeTop = 8
		safeBottom = logicalH - 8
	end
	if safeBottom < safeTop + 160 then safeBottom = safeTop + 160 end
	local usable = safeBottom - safeTop
	local pad = logicalW >= 300 and 30 or 12
	local contentW = logicalW - pad * 2
	local portraitH
	if m.charOverlay then
		portraitH = 128
	else
		portraitH = min(usable * 0.58, contentW * 1.6)
	end
	if portraitH < 96 then portraitH = 96 end
	local portraitW = portraitH / 2
	if portraitW > contentW * 0.82 then
		portraitW = contentW * 0.82
		portraitH = portraitW * 2
	end
	local gap1 = m.charOverlay and 5 or 8
	local gap2 = m.charOverlay and 6 or 10
	local captionH = 11
	local textH = 103
	local totalH = captionH + gap1 + portraitH + gap2 + textH
	local top = safeTop + (usable - totalH) / 2
	local captionY = top
	local portraitTop = captionY + captionH + gap1
	local nameY = portraitTop + portraitH + gap2
	local fullY = nameY + 22
	local shotY = fullY + 21
	local descY = shotY + 15
	local diffY = descY + 19
	local bombY = diffY + 15
	local function place(fs, y)
		if not fs then return end
		fs:ClearAllPoints()
		fs:SetPoint("TOP", C, "TOP", 0, -y)
	end
	place(ui.caption, captionY)
	place(ui.name, nameY)
	place(ui.fullName, fullY)
	place(ui.shot, shotY)
	place(ui.shotDesc, descY)
	place(ui.diff, diffY)
	place(ui.bomb, bombY)
	if ui.portraitBg then
		ui.portraitBg:ClearAllPoints()
		ui.portraitBg:SetPoint("TOP", C, "TOP", 0, -(portraitTop - 4))
		ui.portraitBg:SetSize(portraitW + 8, portraitH + 8)
	end
	if ui.portrait then
		ui.portrait:ClearAllPoints()
		ui.portrait:SetPoint("TOP", C, "TOP", 0, -portraitTop)
		ui.portrait:SetSize(portraitW, portraitH)
	end
	SU.layout.charPortrait = {
		top = portraitTop, width = portraitW, height = portraitH,
	}
end

SU.syncHudDecor = function()
	local fs = SU.layout.fullscreen == true
	local side = fs and SU.layout.sideColumns == true
	local wanted = SU.hudVisibleWanted == true
	local decor = SU.hudDecor
	if decor then
		if decor.rule then
			if fs and side and wanted then decor.rule:Show() else decor.rule:Hide() end
		end
		if decor.divider then
			if fs and side and wanted then decor.divider:Show() else decor.divider:Hide() end
		end
	end
	if hud then
		for i = 1, #SU.HUD_EXTRA_WIDGETS do
			local w = hud[SU.HUD_EXTRA_WIDGETS[i]]
			if w then
				if side and wanted then w:Show() else w:Hide() end
			end
		end
	end
	if SU.syncCharVisibility then SU.syncCharVisibility() end
end

SU.applyLayout = function()
	if not frame then return layoutScale end
	local m = SU.layoutMetrics()
	local L = SU.layout
	L.fullscreen = m.fullscreen
	L.windowScale = m.windowScale
	L.contentScale = m.contentScale
	L.chromeScale = m.chromeScale
	L.playfieldScale = m.playfieldScale
	L.overlayScale = m.overlayScale
	L.hudScale = m.hudScale
	L.charScale = m.charScale
	L.hudOverlay = m.hudOverlay
	L.charOverlay = m.charOverlay
	L.sideColumns = m.sideColumns == true
	L.hudTwoColumn = m.hudTwoColumn == true
	local win = L.window
	local headerBar, footerBar, hudCol, charCol, chromeFrame = L.header, L.footer, L.hud, L.char, L.chrome
	if m.fullscreen then
		layoutScale = m.playfieldScale
		if frame.SetClampedToScreen then frame:SetClampedToScreen(false) end
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
		frame:SetSize(m.uiW, m.uiH)
		frame:SetScale(1)
		if win then
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
			win:SetSize(m.uiW, m.uiH)
			win:SetScale(1)
		end
		if view and win then
			local v = m.view
			-- WoW multiplies SetPoint offsets by the frame's own effective
			-- scale, so divide the physical UIParent offset by that scale to
			-- land the scaled container at the exact layout rect.
			local vs = v.scale > 0 and v.scale or 1
			view:ClearAllPoints()
			view:SetPoint("TOPLEFT", win, "TOPLEFT", v.left / vs, -(m.uiH - v.top) / vs)
			view:SetSize(VIEW_W, VIEW_H)
			view:SetScale(vs)
		end
		if hudCol and win then
			local h = m.hud
			local hs = h.scale > 0 and h.scale or 1
			hudCol:ClearAllPoints()
			hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", h.left / hs, -(m.uiH - h.top) / hs)
			hudCol:SetSize(h.logicalW, h.logicalH)
			hudCol:SetScale(hs)
		end
		if charCol and win then
			local ch = m.char
			local cs = ch.scale > 0 and ch.scale or 1
			charCol:ClearAllPoints()
			charCol:SetPoint("TOPLEFT", win, "TOPLEFT", ch.left / cs, -(m.uiH - ch.top) / cs)
			charCol:SetSize(ch.logicalW, ch.logicalH)
			charCol:SetScale(cs)
			charCol:Show()
		end
		if L.hudBg then
			if m.hudOverlay then
				L.hudBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			else
				L.hudBg:SetColorTexture(0.023, 0.026, 0.039, 0.96)
			end
		end
		if L.charBg then
			if m.charOverlay then
				L.charBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			else
				L.charBg:SetColorTexture(0.023, 0.026, 0.039, 0.96)
			end
		end
		if overlay and win then
			local o = m.overlay
			local os = o.scale > 0 and o.scale or 1
			overlay:ClearAllPoints()
			overlay:SetPoint("TOPLEFT", win, "TOPLEFT", o.left / os, -(m.uiH - o.top) / os)
			overlay:SetSize(VIEW_W, VIEW_H)
			overlay:SetScale(os)
		end
		if chromeFrame and win then
			local ch = m.chrome
			local cs = ch.scale > 0 and ch.scale or 1
			chromeFrame:ClearAllPoints()
			chromeFrame:SetPoint("TOPLEFT", win, "TOPLEFT", ch.left / cs, -(m.uiH - ch.top) / cs)
			chromeFrame:SetSize(ch.logicalW, ch.logicalH)
			chromeFrame:SetScale(cs)
			chromeFrame:Show()
		end
		-- No full-width header/footer bars in fullscreen: hide the frames
		-- and their backgrounds, remove their anchors/sizes, and move every
		-- child widget into the right side panel or compact overlay card.
		if headerBar then
			headerBar:ClearAllPoints()
			headerBar:SetSize(0, 0)
			headerBar:Hide()
		end
		if footerBar then
			footerBar:ClearAllPoints()
			footerBar:SetSize(0, 0)
			footerBar:Hide()
		end
		if L.headerBg then L.headerBg:Hide() end
		if L.headerAccent then L.headerAccent:Hide() end
		if L.footerBg then L.footerBg:Hide() end
		if SU.overlayBackdrop then
			SU.overlayBackdrop:ClearAllPoints()
			SU.overlayBackdrop:SetAllPoints(overlay)
		end
		SU.applyHudLayout(m)
		SU.applyCharLayout(m)
		SU.applyChromeLayout(m)
		SU.syncHudDecor()
		if L.frameBg then L.frameBg:Show() end
	else
		layoutScale = m.windowScale
		if frame.SetClampedToScreen then frame:SetClampedToScreen(true) end
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		frame:SetSize(FRAME_W, FRAME_H)
		frame:SetScale(m.windowScale)
		if win then
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
			win:SetSize(FRAME_W, FRAME_H)
			win:SetScale(1)
		end
		if view and win then
			view:ClearAllPoints()
			view:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
			view:SetSize(VIEW_W, VIEW_H)
			view:SetScale(1)
		end
		if hudCol and win then
			hudCol:ClearAllPoints()
			hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
			hudCol:SetSize(208, 480)
			hudCol:SetScale(1)
		end
		if charCol and win then
			charCol:ClearAllPoints()
			charCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
			charCol:SetSize(208, 480)
			charCol:SetScale(1)
			charCol:Hide()
		end
		if L.hudBg then L.hudBg:SetColorTexture(0.015, 0.016, 0.025, 1) end
		if L.charBg then L.charBg:SetColorTexture(0.015, 0.016, 0.025, 1) end
		if overlay and win then
			overlay:ClearAllPoints()
			overlay:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
			overlay:SetSize(VIEW_W, VIEW_H)
			overlay:SetScale(1)
		end
		if chromeFrame then
			chromeFrame:ClearAllPoints()
			chromeFrame:Hide()
		end
		if headerBar then
			headerBar:ClearAllPoints()
			headerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
			headerBar:SetSize(FRAME_W, 34)
			headerBar:SetScale(1)
			headerBar:Show()
		end
		if footerBar then
			footerBar:ClearAllPoints()
			footerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -514)
			footerBar:SetSize(FRAME_W, 62)
			footerBar:SetScale(1)
			footerBar:Show()
		end
		if L.headerBg then
			L.headerBg:SetColorTexture(0.085, 0.075, 0.095, 0.99)
			L.headerBg:Show()
		end
		if L.headerAccent then L.headerAccent:Show() end
		if L.footerBg then L.footerBg:Hide() end
		if SU.overlayBackdrop and overlay then
			SU.overlayBackdrop:ClearAllPoints()
			SU.overlayBackdrop:SetAllPoints(overlay)
		end
		SU.applyHudLayout(m)
		SU.applyCharLayout(m)
		SU.applyChromeLayout(m)
		SU.syncHudDecor()
		if L.frameBg then L.frameBg:Hide() end
	end
	return layoutScale
end

-- Character card content (selected character/shot identity) and visibility.
SU.CHAR_PROFILES = {
	[0] = { name = "REIMU", full = "Reimu Hakurei", shotDesc = "Homing Amulets", bomb = "Fantasy Seal" },
	[1] = { name = "REIMU", full = "Reimu Hakurei", shotDesc = "Persuasion Needles", bomb = "Dream Seal" },
	[2] = { name = "MARISA", full = "Marisa Kirisame", shotDesc = "Magic Missiles", bomb = "Stardust Reverie" },
	[3] = { name = "MARISA", full = "Marisa Kirisame", shotDesc = "Orb Lasers", bomb = "Master Spark" },
}

SU.refreshCharPanel = function()
	local ui = SU.charUI
	if not ui then return end
	local char = tonumber(activeCharacter) or 0
	local st = tonumber(activeShotType) or 0
	local key = char * 2 + st
	local prof = SU.CHAR_PROFILES[key] or SU.CHAR_PROFILES[0]
	local sid = (stageData and stageData.id) or activeStageId or 1
	local modes = {}
	if SU.isReplayActive() then modes[#modes + 1] = "Replay" end
	if saveState.campaign == true or (sim == nil and SU.campaignMenuActive()) then modes[#modes + 1] = "Campaign" end
	if SU.practiceRunActive() then modes[#modes + 1] = "Practice" end
	local mode = #modes > 0 and ("  -  " .. table.concat(modes, "  -  ")) or ""
	setText(ui.caption, "CHARACTER")
	setText(ui.name, prof.name)
	setText(ui.fullName, prof.full)
	setText(ui.shot, shotName(char, st))
	setText(ui.shotDesc, prof.shotDesc)
	setText(ui.diff, difficultyName(sid) .. " difficulty" .. mode)
	setText(ui.bomb, "BOMB  -  " .. prof.bomb)
	-- Shared face sheet portrait (Reimu face00a / Marisa face01a, sprite 1,
	-- 128x256): loaded from the private data pack at runtime, never bundled.
	local faceKey = characterFaceKeys(char)[1]
	local path, u0, v0, u1, v1
	local sheets = stageSheets()
	local sheet = sheets and sheets[faceKey]
	local anmFiles = stageData and stageData.anmFiles
	local file = anmFiles and anmFiles[faceKey]
	if not file and data and data.shared and data.shared.anmFiles then
		file = data.shared.anmFiles[faceKey]
	end
	if sheet and file then
		local sp = file.sprites and (file.sprites[1] or file.sprites[0])
		if sp then
			local tw = file.width or SPRITE_SHEET
			local th = file.height or SPRITE_SHEET
			local rx = sp.x % tw
			local ry = sp.y % th
			u0, u1 = rx / tw, (rx + sp.w) / tw
			v0, v1 = ry / th, (ry + sp.h) / th
			if u1 > 1 and sp.w <= tw then u1 = 1 end
			if v1 > 1 and sp.h <= th then v1 = 1 end
			path = sheet.path
		end
	end
	if path then
		if ui.portraitPath ~= path then
			ui.portraitPath = path
			ui.portrait:SetTexture(path)
		end
		local tcKey = string.format("%.6f,%.6f,%.6f,%.6f", u0, v0, u1, v1)
		if ui.portraitTcKey ~= tcKey then
			ui.portraitTcKey = tcKey
			ui.portrait:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
		end
	else
		ui.portraitPath = nil
	end
	SU.charVisibleApplied = nil
	SU.syncCharVisibility()
end

SU.charVisibleApplied = nil
SU.syncCharVisibility = function()
	local ui = SU.charUI
	if not ui then return end
	local show = SU.layout.fullscreen == true and SU.hudVisibleWanted == true
	if SU.charVisibleApplied == show then return end
	SU.charVisibleApplied = show
	local widgets = { ui.caption, ui.name, ui.fullName, ui.shot, ui.shotDesc, ui.diff, ui.bomb }
	for i = 1, #widgets do
		local w = widgets[i]
		if w then
			if show then w:Show() else w:Hide() end
		end
	end
	if ui.portrait then
		if show and ui.portraitPath then ui.portrait:Show() else ui.portrait:Hide() end
	end
	if ui.portraitBg then
		if show and ui.portraitPath then ui.portraitBg:Show() else ui.portraitBg:Hide() end
	end
end

function Play.RefreshLayoutScale()
	if not frame then return layoutScale end
	return SU.applyLayout()
end

function Play.IsFullscreen()
	return SU.layout.fullscreen == true
end

function Play.SetFullscreen(value)
	if not T.Settings then return false end
	local v = T.Settings.SetPlayFullscreen(value)
	Play.RefreshLayoutScale()
	SU.refreshSettingsLabels()
	SU.refreshFooterSafe()
	return v
end

function Play.ToggleFullscreen()
	if not T.Settings then return false end
	return Play.SetFullscreen(not T.Settings.GetPlayFullscreen())
end

-- UIParent-coordinate <-> logical coordinate mappings. Mouse buttons use
-- native WoW frame hitboxes inside the corresponding scaled containers; these
-- helpers expose the exact same transforms for gameplay/playfield, HUD,
-- card/panel overlay and chrome bars for tests. Screen x/y use UIParent units
-- (bottom-left origin, y up); logical x/y use top-left coordinates (y down).
function Play.ViewToScreen(vx, vy)
	local v = SU.layoutMetrics().view
	return v.left + (vx or 0) * v.scale, v.top - (vy or 0) * v.scale
end

function Play.ScreenToView(sx, sy)
	local v = SU.layoutMetrics().view
	local vx = (sx - v.left) / v.scale
	local vy = (v.top - sy) / v.scale
	local e = 1e-6
	local inside = vx >= -e and vx <= VIEW_W + e and vy >= -e and vy <= VIEW_H + e
	return vx, vy, inside
end

function Play.ScreenToPlayfield(sx, sy)
	local vx, vy, inside = Play.ScreenToView(sx, sy)
	local px, py = vx - PF_X, vy - PF_Y
	local e = 1e-6
	local inPf = inside and vx >= PF_X - e and vx <= PF_X + PF_W + e
		and vy >= PF_Y - e and vy <= PF_Y + PF_H + e
	return px, py, inPf
end

function Play.OverlayToScreen(vx, vy)
	local o = SU.layoutMetrics().overlay
	return o.left + (vx or 0) * o.scale, o.top - (vy or 0) * o.scale
end

function Play.ScreenToOverlay(sx, sy)
	local o = SU.layoutMetrics().overlay
	local vx = (sx - o.left) / o.scale
	local vy = (o.top - sy) / o.scale
	local e = 1e-6
	local inside = vx >= -e and vx <= VIEW_W + e and vy >= -e and vy <= VIEW_H + e
	return vx, vy, inside
end

function Play.HudToScreen(hx, hy)
	local h = SU.layoutMetrics().hud
	return h.left + (hx or 0) * h.scale, h.top - (hy or 0) * h.scale
end

function Play.ScreenToHud(sx, sy)
	local m = SU.layoutMetrics()
	local h = m.hud
	local hx = (sx - h.left) / h.scale
	local hy = (h.top - sy) / h.scale
	local e = 1e-6
	local inside = hx >= -e and hx <= (h.logicalW or 208) + e
		and hy >= -e and hy <= (h.logicalH or 448) + e
	return hx, hy, inside
end

function Play.CharToScreen(cx, cy)
	local c = SU.layoutMetrics().char
	return c.left + (cx or 0) * c.scale, c.top - (cy or 0) * c.scale
end

function Play.ScreenToChar(sx, sy)
	local m = SU.layoutMetrics()
	local c = m.char
	local cx = (sx - c.left) / c.scale
	local cy = (c.top - sy) / c.scale
	local e = 1e-6
	local inside = cx >= -e and cx <= (c.logicalW or 208) + e
		and cy >= -e and cy <= (c.logicalH or 448) + e
	return cx, cy, inside
end

-- Fullscreen legacy helper names map to the relocated chrome panel (header
-- and footer content share the right side panel / compact card there);
-- windowed mode keeps the original header/footer bar mappings.
function Play.ChromeToScreen(cx, cy)
	local m = SU.layoutMetrics()
	local c = m.chrome or m.footer
	return c.left + (cx or 0) * c.scale, c.top - (cy or 0) * c.scale
end

function Play.ScreenToChrome(sx, sy)
	local m = SU.layoutMetrics()
	local c = m.chrome or m.footer
	local cx = (sx - c.left) / c.scale
	local cy = (c.top - sy) / c.scale
	local e = 1e-6
	local inside = cx >= -e and cx <= (c.logicalW or 0) + e
		and cy >= -e and cy <= (c.logicalH or 0) + e
	return cx, cy, inside
end

function Play.FooterToScreen(fx, fy)
	local m = SU.layoutMetrics()
	local f = m.fullscreen and (m.chrome or m.footer) or m.footer
	return f.left + (fx or 0) * f.scale, f.top - (fy or 0) * f.scale
end

function Play.HeaderToScreen(hx, hy)
	local m = SU.layoutMetrics()
	local h = m.fullscreen and (m.chrome or m.header) or m.header
	return h.left + (hx or 0) * h.scale, h.top - (hy or 0) * h.scale
end

SU.copyLayoutRect = function(r)
	return {
		left = r.left, bottom = r.bottom, width = r.width, height = r.height,
		right = r.right, top = r.top, scale = r.scale,
		logicalW = r.logicalW, logicalH = r.logicalH,
	}
end

function Play._GetLayoutState()
	local m = SU.layoutMetrics()
	local f, c = m.frame, m.content
	return {
		fullscreen = m.fullscreen,
		uiW = m.uiW, uiH = m.uiH,
		layoutScale = layoutScale,
		windowScale = m.windowScale,
		contentScale = m.contentScale,
		chromeScale = m.chrome and m.chrome.scale or m.chromeScale,
		chromeOverlay = m.chromeOverlay == true,
		chromeLogicalW = m.chromeLogicalW,
		chromeLogicalH = m.chromeLogicalH,
		playfieldScale = m.playfieldScale,
		overlayScale = m.overlayScale,
		hudScale = m.hudScale,
		charScale = m.charScale,
		hudOverlay = m.hudOverlay,
		charOverlay = m.charOverlay,
		sideColumns = m.sideColumns == true,
		hudTwoColumn = m.hudTwoColumn == true,
		headerHidden = m.fullscreen == true,
		footerHidden = m.fullscreen == true,
		frame = SU.copyLayoutRect(f),
		content = SU.copyLayoutRect(c),
		playfield = SU.copyLayoutRect(m.playfield),
		view = SU.copyLayoutRect(m.view),
		hud = SU.copyLayoutRect(m.hud),
		char = SU.copyLayoutRect(m.char),
		chrome = m.chrome and SU.copyLayoutRect(m.chrome) or nil,
		charPortrait = SU.layout.charPortrait and {
			top = SU.layout.charPortrait.top,
			width = SU.layout.charPortrait.width,
			height = SU.layout.charPortrait.height,
		} or nil,
		overlay = SU.copyLayoutRect(m.overlay),
		header = SU.copyLayoutRect(m.header),
		footer = SU.copyLayoutRect(m.footer),
		bars = {
			left = c.left - f.left, right = f.right - c.right,
			bottom = c.bottom - f.bottom, top = f.top - c.top,
		},
		logical = {
			frameW = FRAME_W, frameH = FRAME_H, viewW = VIEW_W, viewH = VIEW_H,
			viewX = 8, viewY = 34, pfX = PF_X, pfY = PF_Y, pfW = PF_W, pfH = PF_H,
			hudW = 208, hudH = 448, headerW = FRAME_W, headerH = 34,
			footerW = FRAME_W, footerH = 62,
		},
		aspect = FRAME_W / FRAME_H,
		playfieldAspect = PF_W / PF_H,
	}
end

-- Shared card geometry (center-relative logical view coordinates, y up). The
-- help/description block sits strictly above the Start button; buttons and
-- selectors never overlap, and Prev/Next sit far enough apart that a fitted
-- stage label between them cannot collide.
SU.OVERLAY_LAYOUT = {
	headerY = 224,
	badgeY = 206,
	titleY = 182,
	titleWidth = 600,
	descTopOffset = 80,
	descWidth = 600,
	descHeight = 138,
	descMaxLines = 11,
	startY = -8, startH = 32, startW = 230,
	secondY = -48, secondH = 30, secondW = 230,
	closeY = -80, closeH = 28, closeW = 230,
	stageY = -109, stageRowH = 26,
	stageBtnX = 250, stageBtnW = 74,
	stageLabelWidth = 420,
	shotY = -137, shotRowH = 24, selectorBtnX = 250, selectorBtnW = 74,
	diffY = -163, diffRowH = 24,
	practiceY = -188, practiceH = 22, practiceW = 150,
	practiceX = -88, modeX = 88, modeW = 150,
	overlayBgAlpha = 1.0,
}

SU.HUD_WIDGETS = {
	"title", "sub", "scoreCaption", "score", "high", "lives", "power",
	"graze", "continues", "boss", "spell", "hint1", "hint2", "hint3",
	"hint4", "hintMouse",
}

function SU.setHudVisible(visible)
	local wanted = visible and true or false
	SU.hudVisibleWanted = wanted
	if SU.hudVisibleApplied == wanted then
		if SU.syncCharVisibility then SU.syncCharVisibility() end
		return
	end
	SU.hudVisibleApplied = wanted
	for i = 1, #SU.HUD_WIDGETS do
		local w = hud[SU.HUD_WIDGETS[i]]
		if w then
			if visible then w:Show() else w:Hide() end
		end
	end
	if SU.charVisibleApplied ~= nil then SU.charVisibleApplied = nil end
	SU.syncHudDecor()
	if not visible then
		if SU.bossTrackShown then SU.bossTrackShown = false; if bossTrack then bossTrack:Hide() end end
		if SU.bossFillShown then SU.bossFillShown = false; if bossFill then bossFill:Hide() end end
		if SU.hitboxShown then SU.hitboxShown = false; if hitboxDot then hitboxDot:Hide() end end
	end
	if SU.syncFps then SU.syncFps() end
end

-- Submenu panels (Settings, Replays, Music, Ending) are opaque panels sized to
-- their content and raised above the main card. While any submenu is open the
-- main card widgets are hidden so the menu title/help/buttons/selectors can
-- never bleed through or collide with the submenu; Back/Close (or a footer
-- toggle) restores the main card in its previous state.
SU.SUBMENU_LAYOUT = {
	settings = { w = 520, h = 480 },
	replays = { w = 620, h = 478 },
	slots = { w = 620, h = 478 },
	music = { w = 620, h = 456 },
	ending = { w = 620, h = 468 },
	board = { w = 620, h = 478 },
}

function SU.mainCardWidgets()
	return {
		menuHeader = SU.menuHeader,
		menuBadge = SU.menuBadge,
		title = overlayTitle,
		desc = overlayDesc,
		resume = cardResume,
		restart = cardRestart,
		continue = cardContinue,
		continueRun = SU.continueRunBtn,
		endingCard = SU.endingUI.cardBtn,
		close = cardClose,
		stageLabel = stageSelectLabel,
		stagePrev = stagePrevBtn,
		stageNext = stageNextBtn,
		shotLabel = shotSelectLabel,
		shotPrev = shotPrevBtn,
		shotNext = shotNextBtn,
		diffLabel = diffSelectLabel,
		diffPrev = diffPrevBtn,
		diffNext = diffNextBtn,
		practice = SU.practiceBtn,
		mode = SU.modeBtn,
	}
end

function SU.anySubmenuOpen()
	return (settingsUI.panel ~= nil and settingsUI.panel:IsShown())
		or (replayUI.panel ~= nil and replayUI.panel:IsShown())
		or (SU.slotUI.panel ~= nil and SU.slotUI.panel:IsShown())
		or (SU.musicUI.panel ~= nil and SU.musicUI.panel:IsShown())
		or (SU.endingUI.panel ~= nil and SU.endingUI.panel:IsShown())
		or (SU.boardUI.panel ~= nil and SU.boardUI.panel:IsShown())
end

function SU.setMainCardState(key, widget, shown)
	SU.mainCardWanted = SU.mainCardWanted or {}
	SU.mainCardWanted[key] = shown and true or false
	if widget then
		if shown and not SU.anySubmenuOpen() then widget:Show() else widget:Hide() end
	end
end

function SU.syncMainCardVisibility()
	local sub = SU.anySubmenuOpen()
	local widgets = SU.mainCardWidgets()
	SU.mainCardWanted = SU.mainCardWanted or {}
	for key, widget in pairs(widgets) do
		if widget then
			local wanted = SU.mainCardWanted[key]
			if wanted == nil then wanted = true end
			if sub then
				widget:Hide()
			elseif wanted then
				widget:Show()
			else
				widget:Hide()
			end
		end
	end
	if SU.syncFps then SU.syncFps() end
end

function SU.configureSubmenuPanel(panel, bg, w, h, parent)
	panel:EnableMouse(true)
	panel:SetSize(w, h)
	panel:ClearAllPoints()
	panel:SetPoint("CENTER", parent, "CENTER", 0, 0)
	if panel.SetFrameLevel then
		-- Raised above the card overlay AND above the fullscreen chrome
		-- panel so narrow-screen panels never sit under the compact chrome
		-- card when their rects overlap.
		panel:SetFrameLevel(parent:GetFrameLevel() + 3)
	end
	bg:SetAllPoints(panel)
	bg:SetColorTexture(0.015, 0.018, 0.030, 1.0)
	panel.bg = bg
	panel.submenuW = w
	panel.submenuH = h
end

local function buildOverlayWidgets(ov)
	local overlay = ov
	local sid = stageInfo()
	local L = SU.OVERLAY_LAYOUT
	-- Title/extra-start menu styling: a series header and mode badge above the
	-- stage card; hidden on pause/game-over/clear cards (showCard toggles them).
	SU.menuHeader = label(overlay, "GameFontNormalLarge", "CENTER", 0, L.headerY,
		"TOUHOU 6  -  THE EMBODIMENT OF SCARLET DEVIL", COLORS.gold, L.titleWidth)
	SU.menuBadge = label(overlay, "GameFontNormalSmall", "CENTER", 0, L.badgeY, "STAGE SELECT", COLORS.dim, L.titleWidth)
	overlayTitle = label(overlay, "GameFontNormalLarge", "CENTER", 0, L.titleY, "", COLORS.gold, L.titleWidth)
	overlayDesc = label(overlay, "GameFontNormalSmall", "TOP", 0, -L.descTopOffset, "", COLORS.text, L.descWidth)
	overlayDesc:SetHeight(L.descHeight)
	overlayDesc:SetJustifyH("CENTER")
	if overlayDesc.SetJustifyV then overlayDesc:SetJustifyV("TOP") end
	if overlayDesc.SetWordWrap then pcall(overlayDesc.SetWordWrap, overlayDesc, true) end
	if overlayDesc.SetMaxLines then pcall(overlayDesc.SetMaxLines, overlayDesc, L.descMaxLines) end
	cardResume = makeButton(overlay, "Start Stage " .. sid, L.startW, L.startH, "primary", function()
		if saveState.campaignTransition then
			SU.advanceCampaignStage()
		elseif phase == "menu" or phase == "paused" then
			Play.Resume()
		else
			Play.Restart()
		end
	end)
	cardResume:SetPoint("CENTER", overlay, "CENTER", 0, L.startY)
	cardRestart = makeButton(overlay, "Restart Stage " .. sid, L.secondW, L.secondH, "secondary", function()
		Play.Restart()
	end)
	cardRestart:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	cardContinue = makeButton(overlay, "Resume Run", L.secondW, L.secondH, "primary", function()
		Play.ResumeSavedRun()
	end)
	cardContinue:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	cardContinue:Hide()
	-- Game Over card Continue button (revives in place with 3 lives; the
	-- continued run is disqualified from ranking).
	SU.continueRunBtn = makeButton(overlay, "Continue (3 lives)", L.secondW, L.secondH, "primary", function()
		Play.Continue()
	end)
	SU.continueRunBtn:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	SU.continueRunBtn:Hide()
	SU.endingUI.cardBtn = makeButton(overlay, "View Ending", L.secondW, L.secondH, "primary", function()
		local kind = SU.endingUI.availableKind or "stage6"
		Play.OpenEnding(kind)
	end)
	SU.endingUI.cardBtn:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	SU.endingUI.cardBtn:Hide()
	cardClose = makeButton(overlay, "Close", L.closeW, L.closeH, "secondary", function()
		Play.Close()
	end)
	cardClose:SetPoint("CENTER", overlay, "CENTER", 0, L.closeY)
	-- Stage selector row (mouse): cycle through the imported stages.
	stageSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.stageY, "", COLORS.dim, L.stageLabelWidth)
	stageSelectLabel:SetHeight(L.stageRowH - 2)
	stagePrevBtn = makeButton(overlay, "< Prev", L.stageBtnW, L.stageRowH, "secondary", function() cycleStage(-1) end)
	stagePrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.stageBtnX, L.stageY)
	stageNextBtn = makeButton(overlay, "Next >", L.stageBtnW, L.stageRowH, "secondary", function() cycleStage(1) end)
	stageNextBtn:SetPoint("CENTER", overlay, "CENTER", L.stageBtnX, L.stageY)
	-- Character/shot selector (ReimuA/ReimuB/MarisaA/MarisaB) and difficulty selector.
	shotSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.shotY, "", COLORS.text, 260)
	shotSelectLabel:SetHeight(L.shotRowH - 2)
	shotPrevBtn = makeButton(overlay, "< Shot", L.selectorBtnW, L.shotRowH, "secondary", function() cycleShot(-1) end)
	shotPrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.selectorBtnX, L.shotY)
	shotNextBtn = makeButton(overlay, "Shot >", L.selectorBtnW, L.shotRowH, "secondary", function() cycleShot(1) end)
	shotNextBtn:SetPoint("CENTER", overlay, "CENTER", L.selectorBtnX, L.shotY)
	diffSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.diffY, "", COLORS.text, 260)
	diffSelectLabel:SetHeight(L.diffRowH - 2)
	diffPrevBtn = makeButton(overlay, "< Diff", L.selectorBtnW, L.diffRowH, "secondary", function() cycleDifficulty(-1) end)
	diffPrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.selectorBtnX, L.diffY)
	diffNextBtn = makeButton(overlay, "Diff >", L.selectorBtnW, L.diffRowH, "secondary", function() cycleDifficulty(1) end)
	diffNextBtn:SetPoint("CENTER", overlay, "CENTER", L.selectorBtnX, L.diffY)
	-- Independent practice toggle (Stages 1-6; disabled on Stage 7/Extra).
	SU.practiceBtn = makeButton(overlay, "Practice: Off", L.practiceW, L.practiceH, "secondary", function()
		local sid = (stageData and stageData.id) or activeStageId
		if not SU.practiceAllowedFor(sid) then return end
		if T.Settings and T.Settings.SetPractice then
			T.Settings.SetPractice(not SU.practiceMenuActive())
		end
		if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
	end)
	SU.practiceBtn:SetPoint("CENTER", overlay, "CENTER", L.practiceX or -88, L.practiceY)
	SU.modeBtn = makeButton(overlay, "Mode: Arcade", L.modeW or L.practiceW, L.practiceH, "secondary", function()
		if phase ~= "menu" then return end
		local order = { "arcade", "campaign" }
		local cur = SU.modeKey()
		local idx = 1
		for i = 1, #order do if order[i] == cur then idx = i; break end end
		for _ = 1, #order do
			idx = (idx % #order) + 1
			local target = order[idx]
			if target == "campaign" and not SU.campaignAllowedFor((stageData and stageData.id) or activeStageId) then
				-- skip campaign on Stage 7
			else
				Play.SetMode(target)
				break
			end
		end
	end)
	SU.modeBtn:SetPoint("CENTER", overlay, "CENTER", L.modeX or 88, L.practiceY)
	overlay:Hide()
end

-- Settings panel: persisted music/SFX/auto-open/auto-close toggles and key
-- remapping. Opened from the menu/pause card (going through Pause if playing,
-- so keyboard capture is always released before it appears).
SU.SETTING_TOGGLES = {
	{ key = "music", label = "Music" },
	{ key = "sfx", label = "SFX" },
	{ key = "autoOpen", label = "Auto-open" },
	{ key = "autoClose", label = "Auto-close" },
	{ key = "openOnLogin", label = "Open on login" },
	{ key = "showFps", label = "FPS counter", flag = true },
	{ key = "autoLowGfx", label = "Auto-low graphics", flag = true },
	{ key = "playFullscreen", label = "Fullscreen", flag = true },
	{ key = "shareLeaderboard", label = "Share leaderboard" },
}

function SU.settingToggleValue(def)
	if not T.Settings then return false end
	if def.flag then return T.Settings.GetFlag(def.key) end
	return T.Settings.GetBool(def.key)
end

function SU.fpsClock()
	local fn = rawget(_G, "GetTime")
	if type(fn) == "function" then
		local t = fn()
		if type(t) == "number" and t == t then return t end
	end
	fn = rawget(_G, "debugprofilestop")
	if type(fn) == "function" then
		local t = fn()
		if type(t) == "number" and t == t then return t * 0.001 end
	end
	return nil
end

function SU.setFpsText(text)
	local label = SU.fps.label
	if label and SU.fps.lastText ~= text then
		SU.fps.lastText = text
		setText(label, text)
	end
end

function SU.resetFpsWindow()
	local now = SU.fpsClock()
	SU.fps.frames = 0
	SU.fps.timer = 0
	SU.fps.windowStart = now or 0
	SU.fps.raw = 0
	SU.fps.lastRounded = nil
end

function SU.syncFps()
	local enabled = T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps() or false
	local want = enabled and frame ~= nil and phase ~= "hidden"
		and (phase == "playing" or phase == "menu") and not SU.anySubmenuOpen()
	local phaseKey = want and phase or nil
	if want == SU.fps.shown and want == SU.fps.tickerShown and phaseKey == SU.fps.phaseKey then return end
	local label, ticker = SU.fps.label, SU.fps.ticker
	if want then
		if label and not label:IsShown() then label:Show() end
		if ticker and not ticker:IsShown() then ticker:Show() end
		SU.fps.shown, SU.fps.tickerShown = true, true
		SU.fps.phaseKey = phaseKey
		SU.resetFpsWindow()
		SU.setFpsText("FPS --")
	else
		if label and label:IsShown() then label:Hide() end
		if ticker and ticker:IsShown() then ticker:Hide() end
		SU.fps.shown, SU.fps.tickerShown = false, false
		SU.fps.phaseKey = nil
		SU.resetFpsWindow()
		SU.setFpsText("FPS --")
	end
end

function SU.fpsTick(elapsed)
	if not SU.fps.ticker or not SU.fps.ticker:IsShown() then return end
	if not (T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps()) then
		SU.syncFps()
		return
	end
	local now = SU.fpsClock()
	if now then
		local e = now - (SU.fps.windowStart or now)
		if e < 0 then e = 0 end
		SU.fps.timer = e
	else
		elapsed = tonumber(elapsed) or 0
		if elapsed < 0 then elapsed = 0 end
		SU.fps.timer = SU.fps.timer + elapsed
	end
	if SU.fps.timer >= SU.fps.interval then
		local windowTime = SU.fps.timer
		local frames = SU.fps.frames
		SU.fps.frames = 0
		SU.fps.windowStart = now or 0
		SU.fps.timer = 0
		if phase == "playing" then
			local fps = windowTime > 0 and (frames / windowTime) or 0
			SU.fps.raw = fps
			local rounded = floor(fps + 0.5)
			if SU.fps.lastRounded ~= rounded then
				SU.fps.lastRounded = rounded
				SU.setFpsText("FPS " .. rounded)
			end
		else
			SU.fps.raw = 0
			SU.fps.lastRounded = nil
			SU.setFpsText("FPS --")
		end
	end
end

function SU.refreshKeyHints()
	if not hud or not hud.hint1 then return end
	local move, shoot, bomb, focus, pause, keys = SU.keyHelpParts()
	local isDefaultMove = keys.up == "UP" and keys.down == "DOWN"
		and keys.left == "LEFT" and keys.right == "RIGHT"
	setText(hud.hint1, isDefaultMove and "Arrows / WASD  move"
		or (SU.keyLabel(keys.up) .. "/" .. SU.keyLabel(keys.left) .. "/" .. SU.keyLabel(keys.down) .. "/" .. SU.keyLabel(keys.right) .. "  move"))
	setText(hud.hint2, shoot .. "  shoot    " .. bomb .. "  bomb")
	setText(hud.hint3, focus .. "  focus")
	setText(hud.hint4, "Esc / " .. pause .. "  pause")
	if hud.hintMouse then setText(hud.hintMouse, "LMB  shoot    RMB  bomb") end
	if hud.hint5 then setText(hud.hint5, "Z / Enter  dialogue") end
	if hud.hint6 then setText(hud.hint6, "Footer  panels") end
end

function SU.applyToggleSetting(name)
	if not T.Settings then return end
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		if def.key == name then
			if def.flag then
				T.Settings.SetFlag(def.key, not T.Settings.GetFlag(def.key))
			else
				T.Settings.ToggleBool(def.key)
			end
			break
		end
	end
	if name == "playFullscreen" and Play.RefreshLayoutScale then
		Play.RefreshLayoutScale()
	end
	if name == "shareLeaderboard" and T.Leaderboard and T.Leaderboard.OnShareChanged then
		T.Leaderboard.OnShareChanged()
	end
	SU.refreshSettingsLabels()
	SU.refreshFooterSafe()
	SU.syncFps()
	if T.Settings and T.Settings.SyncLowGraphics then
		T.Settings.SyncLowGraphics(frame ~= nil and frame:IsShown() and phase ~= "hidden")
	end
end

function SU.refreshSettingsLabels()
	if not T.Settings then return end
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		local btn = settingsUI.buttons[def.key]
		if btn then
			btn:SetLabel(def.label .. ": " .. (SU.settingToggleValue(def) and "On" or "Off"))
		end
	end
	for action, row in pairs(settingsUI.keyRows) do
		if row.value then
			setText(row.value, T.Settings.KeyLabel(T.Settings.GetKey(action)))
		end
	end
	SU.refreshKeyHints()
	if phase == "menu" and overlay and overlay:IsShown() and overlayDesc then
		overlayDesc:SetText(menuDescription(select(1, stageInfo()), select(2, stageInfo())))
	end
	if SU.musicUI and SU.musicUI.panel and SU.musicUI.panel:IsShown() then
		SU.refreshMusicRoom()
	end
end

function SU.buildSettingsWidgets(parent)
	settingsUI.panel = CreateFrame("Frame", nil, parent)
	local sbg = settingsUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(settingsUI.panel, sbg, SU.SUBMENU_LAYOUT.settings.w, SU.SUBMENU_LAYOUT.settings.h, parent)
	settingsUI.title = label(settingsUI.panel, "GameFontNormalLarge", "CENTER", 0, 208, "SETTINGS", COLORS.gold)

	-- Nine setting toggles (24 px high, 24 px pitch) and eight key rows
	-- (20 px high, 21 px pitch) plus Reset Keys/Back fit the 520x480 panel
	-- without overlaps or clipping (top title 197..219, toggles 188..-28,
	-- keys -28..-195, buttons -201..-227 inside +/-240).
	local y = 176
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		local initLabel = def.label .. ": " .. (SU.settingToggleValue(def) and "On" or "Off")
		local btn = makeButton(settingsUI.panel, initLabel, 260, 24, "secondary", function()
			SU.applyToggleSetting(def.key)
		end)
		btn:SetPoint("CENTER", settingsUI.panel, "CENTER", 0, y)
		settingsUI.buttons[def.key] = btn
		y = y - 24
	end

	local keyOrder = { "up", "down", "left", "right", "shoot", "bomb", "focus", "pause" }
	y = -38
	for i = 1, #keyOrder do
		local action = keyOrder[i]
		local title = (T.Settings and T.Settings.KEY_TITLES and T.Settings.KEY_TITLES[action]) or action
		local fs = label(settingsUI.panel, "GameFontNormal", "CENTER", -116, y, title, COLORS.text, 140)
		fs:SetJustifyH("RIGHT")
		local prev = makeButton(settingsUI.panel, "<", 26, 20, "secondary", function()
			if T.Settings then T.Settings.CycleKey(action, -1) end
			SU.refreshSettingsLabels()
			SU.refreshFooterSafe()
		end)
		prev:SetPoint("CENTER", settingsUI.panel, "CENTER", -14, y)
		local value = label(settingsUI.panel, "GameFontNormal", "CENTER", 34, y,
			T.Settings and T.Settings.KeyLabel(T.Settings.GetKey(action)) or action, COLORS.gold, 86)
		local nextBtn = makeButton(settingsUI.panel, ">", 26, 20, "secondary", function()
			if T.Settings then T.Settings.CycleKey(action, 1) end
			SU.refreshSettingsLabels()
			SU.refreshFooterSafe()
		end)
		nextBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", 82, y)
		settingsUI.keyRows[action] = { prev = prev, next = nextBtn, value = value, title = title }
		y = y - 21
	end

	settingsUI.resetBtn = makeButton(settingsUI.panel, "Reset Keys", 140, 26, "secondary", function()
		if T.Settings then T.Settings.ResetKeys() end
		SU.refreshSettingsLabels()
		SU.refreshFooterSafe()
	end)
	settingsUI.resetBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", 82, -214)
	settingsUI.backBtn = makeButton(settingsUI.panel, "Back", 130, 26, "primary", function()
		Play.CloseSettings()
	end)
	settingsUI.backBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", -82, -214)
	settingsUI.panel:Hide()
end

-- Replay panel: browse recent recorded runs, rename/delete slots and start
-- deterministic playback.
function SU.refreshReplayPanel()
	if not replayUI.panel then return end
	if T.Replay and T.Replay.Ensure then T.Replay.Ensure(rawget(_G, "FlightpathTouhouDB")) end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = (T.Replay and T.Replay.List and T.Replay.List(db)) or {}
	local count = #list
	if count == 0 then replayUI.index = 0 else
		replayUI.index = floor(tonumber(replayUI.index) or 1)
		if replayUI.index < 1 then replayUI.index = 1 end
		if replayUI.index > count then replayUI.index = count end
	end
	local rec = count > 0 and T.Replay.Get(db, replayUI.index) or nil
	setText(replayUI.title, "REPLAYS")
	local slotName = rec and T.Replay.NormalizeName(rec.name) or ""
	if rec then
		local contLine = ""
		local cont = floor(tonumber(rec.continues) or 0)
		if cont > 0 then contLine = "\nContinues used: " .. cont end
		setText(replayUI.desc, "Replay " .. replayUI.index .. " of " .. count ..
			"  -  " .. (slotName ~= "" and slotName or "(unnamed)") .. "\n" ..
			T.Replay.Describe(rec) .. contLine ..
			"\nInput runs: " .. #rec.runs .. "   Dialogue advances: " .. #rec.advances ..
			"\nSeed " .. tostring(rec.seed) .. "   Saved " .. T.FormatTimestamp(rec.savedAt) ..
			"\nRename above or /fpttouhou replay rename N <name>")
		setText(replayUI.countLabel, "Replay " .. replayUI.index .. " of " .. count)
	else
		setText(replayUI.desc, "No replays recorded yet.\nFinish or close a stage run to record one.")
		setText(replayUI.countLabel, "0 replays")
	end
	if replayUI.nameInput and replayUI.nameInput.SetText then
		replayUI.nameInput:SetText(rec and slotName or "")
	end
	local b = replayUI.buttons
	if b.play then b.play:SetEnabled(count > 0) end
	if b.clear then b.clear:SetEnabled(count > 0) end
	if b.delete then b.delete:SetEnabled(count > 0) end
	if b.rename then b.rename:SetEnabled(count > 0) end
	if b.prev then b.prev:SetEnabled(count > 1) end
	if b.next then b.next:SetEnabled(count > 1) end
end

function SU.buildReplayWidgets(parent)
	local function renameReplaySlot()
		if not (T.Replay and replayUI.nameInput) then return end
		local db = rawget(_G, "FlightpathTouhouDB")
		local rec = T.Replay.Get(db, replayUI.index)
		if not rec then return end
		local text = replayUI.nameInput.GetText and replayUI.nameInput:GetText() or ""
		local renamed = T.Replay.Rename(db, replayUI.index, text)
		SU.refreshReplayPanel()
		if renamed then
			local clean = T.Replay.NormalizeName(renamed.name)
			if clean == "" then
				T.Print("Replay " .. replayUI.index .. " slot name cleared.")
			else
				T.Print("Replay " .. replayUI.index .. " renamed to [" .. clean .. "].")
			end
		end
	end
	local function deleteReplaySlot()
		if not T.Replay then return end
		local db = rawget(_G, "FlightpathTouhouDB")
		local idx = replayUI.index
		local removed = T.Replay.Remove(db, idx)
		if not removed then return end
		if replayUI.index > 1 then replayUI.index = replayUI.index - 1 end
		SU.refreshReplayPanel()
		T.Print("Replay " .. idx .. " deleted.")
	end
	replayUI.panel = CreateFrame("Frame", nil, parent)
	local bg = replayUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(replayUI.panel, bg, SU.SUBMENU_LAYOUT.replays.w, SU.SUBMENU_LAYOUT.replays.h, parent)
	replayUI.title = label(replayUI.panel, "GameFontNormalLarge", "CENTER", 0, 212, "REPLAYS", COLORS.gold)
	replayUI.nameLabel = label(replayUI.panel, "GameFontNormal", "CENTER", -210, 168, "Slot name", COLORS.dim, 70)
	local input = CreateFrame("EditBox", nil, replayUI.panel)
	input:SetSize(200, 26)
	input:SetPoint("CENTER", replayUI.panel, "CENTER", -35, 168)
	if input.SetAutoFocus then input:SetAutoFocus(false) end
	if input.SetMaxLetters and T.Replay then input:SetMaxLetters(T.Replay.MAX_NAME or 24) end
	if input.SetFont then pcall(input.SetFont, input, "GameFontNormal") end
	if input.SetTextInsets then pcall(input.SetTextInsets, input, 6, 4, 6, 4) end
	if input.EnableMouse then input:EnableMouse(true) end
	if input.SetText then input:SetText("") end
	replayUI.nameInput = input
	replayUI.desc = label(replayUI.panel, "GameFontNormal", "CENTER", 0, 86, "", COLORS.text, 540)
	replayUI.desc:SetJustifyH("CENTER")
	replayUI.countLabel = label(replayUI.panel, "GameFontNormal", "CENTER", 0, -82, "0 replays", COLORS.gold)

	local prev = makeButton(replayUI.panel, "<", 40, 24, "secondary", function()
		local count = T.Replay and #T.Replay.List(rawget(_G, "FlightpathTouhouDB")) or 0
		if count <= 0 then return end
		replayUI.index = ((replayUI.index - 2) % count) + 1
		SU.refreshReplayPanel()
	end)
	prev:SetPoint("CENTER", replayUI.panel, "CENTER", -150, -82)
	local nextBtn = makeButton(replayUI.panel, ">", 40, 24, "secondary", function()
		local count = T.Replay and #T.Replay.List(rawget(_G, "FlightpathTouhouDB")) or 0
		if count <= 0 then return end
		replayUI.index = (replayUI.index % count) + 1
		SU.refreshReplayPanel()
	end)
	nextBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 150, -82)

	local renameBtn = makeButton(replayUI.panel, "Rename", 100, 26, "secondary", renameReplaySlot)
	renameBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 125, 168)
	if input.SetScript then
		input:SetScript("OnEnterPressed", function() renameReplaySlot() end)
		input:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	end

	local playBtn = makeButton(replayUI.panel, "Play Replay", 170, 30, "primary", function()
		local db = rawget(_G, "FlightpathTouhouDB")
		local rec = T.Replay and T.Replay.Get(db, replayUI.index)
		if not rec then return end
		if not Play.StartReplay(rec) then
			T.Print("Could not start replay.")
		end
	end)
	playBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 0, -120)
	local clearBtn = makeButton(replayUI.panel, "Clear All", 130, 24, "secondary", function()
		T.Replay.Clear(rawget(_G, "FlightpathTouhouDB"))
		replayUI.index = 0
		SU.refreshReplayPanel()
		SU.refreshFooterSafe()
	end)
	clearBtn:SetPoint("CENTER", replayUI.panel, "CENTER", -110, -164)
	local deleteBtn = makeButton(replayUI.panel, "Delete Slot", 130, 24, "secondary", deleteReplaySlot)
	deleteBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 110, -164)
	local backBtn = makeButton(replayUI.panel, "Back", 130, 26, "primary", function()
		Play.CloseReplays()
	end)
	backBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 0, -208)
	replayUI.buttons = {
		play = playBtn, clear = clearBtn, delete = deleteBtn, rename = renameBtn,
		prev = prev, next = nextBtn, back = backBtn,
	}
	replayUI.panel:Hide()
end

-- Save-slot panel: list/select/create/rename/delete manual save slots and
-- their named run snapshots (the active slot's save stays at play.save).
function SU.refreshSlotPanel()
	if not SU.slotUI.panel then return end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = {}
	if T.Save and T.Save.ListSlots then
		list = T.Save.ListSlots(db, SU.saveStageExists)
	elseif T.Save and T.Save.EnsureSlots then
		T.Save.EnsureSlots(db, SU.saveStageExists)
	end
	local count = #list
	if count == 0 then
		SU.slotUI.index = 0
	else
		SU.slotUI.index = floor(tonumber(SU.slotUI.index) or 1)
		if SU.slotUI.index < 1 then SU.slotUI.index = 1 end
		if SU.slotUI.index > count then SU.slotUI.index = count end
	end
	local sel = count > 0 and list[SU.slotUI.index] or nil
	setText(SU.slotUI.title, "SAVE SLOTS")
	if sel then
		local status = sel.active and "active" or "inactive"
		local saveLine
		if sel.save then
			saveLine = SU.saveSummaryLine(sel.save)
		else
			saveLine = "Empty slot - no saved run."
		end
		setText(SU.slotUI.desc, "Slot " .. SU.slotUI.index .. " of " .. count ..
			"  -  " .. sel.name .. "  (" .. status .. ")\n" ..
			saveLine .. "\n" ..
			"Switch selects the slot used by run saves; New creates and selects one.\n" ..
			"Rename above or /fpttouhou slots new|select|rename|delete|clear")
		setText(SU.slotUI.countLabel, "Slot " .. SU.slotUI.index .. " of " .. count)
		if SU.slotUI.nameInput and SU.slotUI.nameInput.SetText then
			SU.slotUI.nameInput:SetText(sel.name)
		end
	else
		setText(SU.slotUI.desc, "No save slots.")
		setText(SU.slotUI.countLabel, "0 slots")
		if SU.slotUI.nameInput and SU.slotUI.nameInput.SetText then
			SU.slotUI.nameInput:SetText("")
		end
	end
	local b = SU.slotUI.buttons
	if b.rename then b.rename:SetEnabled(sel ~= nil) end
	if b.switch then b.switch:SetEnabled(sel ~= nil and not sel.active) end
	if b.new then b.new:SetEnabled(count < (T.Save and T.Save.MAX_SLOTS or 8)) end
	if b.clear then b.clear:SetEnabled(sel ~= nil and sel.hasSave) end
	if b.delete then b.delete:SetEnabled(count > 1) end
	if b.prev then b.prev:SetEnabled(count > 1) end
	if b.next then b.next:SetEnabled(count > 1) end
end

function SU.buildSlotWidgets(parent)
	local function renameSlot()
		if not (T.Save and SU.slotUI.nameInput) then return end
		local text = SU.slotUI.nameInput.GetText and SU.slotUI.nameInput:GetText() or ""
		local info = Play.RenameSaveSlot(SU.slotUI.index, text)
		if info then
			T.Print("Save slot " .. info.index .. " renamed to [" .. info.name .. "].")
		end
	end
	local function switchSlot()
		local info = Play.SelectSaveSlot(SU.slotUI.index)
		if info then
			T.Print("Active save slot: " .. info.index .. " [" .. info.name .. "]" ..
				(info.hasSave and " - Resume Run available." or " - empty."))
		end
	end
	local function newSlot()
		local info, err = Play.CreateSaveSlot("")
		if info then
			T.Print("Created save slot " .. info.index .. " (" .. info.name .. ") and made it active.")
		elseif err then
			T.Print("Could not create a save slot: " .. tostring(err) .. ".")
		end
	end
	local function clearSlot()
		local info = Play.ClearSaveSlot(SU.slotUI.index)
		if info then
			T.Print("Save slot " .. info.index .. " (" .. info.name .. ") cleared.")
		end
	end
	local function deleteSlot()
		local removed, err = Play.DeleteSaveSlot(SU.slotUI.index)
		if removed then
			T.Print("Save slot " .. removed.index .. " (" .. removed.name .. ") deleted.")
		elseif err then
			T.Print("Could not delete save slot: " .. tostring(err) .. ".")
		end
	end
	SU.slotUI.panel = CreateFrame("Frame", nil, parent)
	local bg = SU.slotUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(SU.slotUI.panel, bg, SU.SUBMENU_LAYOUT.slots.w, SU.SUBMENU_LAYOUT.slots.h, parent)
	SU.slotUI.title = label(SU.slotUI.panel, "GameFontNormalLarge", "CENTER", 0, 212, "SAVE SLOTS", COLORS.gold)
	SU.slotUI.nameLabel = label(SU.slotUI.panel, "GameFontNormal", "CENTER", -210, 168, "Slot name", COLORS.dim, 70)
	local input = CreateFrame("EditBox", nil, SU.slotUI.panel)
	input:SetSize(200, 26)
	input:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -35, 168)
	if input.SetAutoFocus then input:SetAutoFocus(false) end
	if input.SetMaxLetters then input:SetMaxLetters((T.Save and T.Save.MAX_NAME) or 24) end
	if input.SetFont then pcall(input.SetFont, input, "GameFontNormal") end
	if input.SetTextInsets then pcall(input.SetTextInsets, input, 6, 4, 6, 4) end
	if input.EnableMouse then input:EnableMouse(true) end
	if input.SetText then input:SetText("") end
	SU.slotUI.nameInput = input
	SU.slotUI.desc = label(SU.slotUI.panel, "GameFontNormal", "CENTER", 0, 86, "", COLORS.text, 540)
	SU.slotUI.desc:SetJustifyH("CENTER")
	SU.slotUI.countLabel = label(SU.slotUI.panel, "GameFontNormal", "CENTER", 0, -82, "Slot 1 of 1", COLORS.gold)

	local prev = makeButton(SU.slotUI.panel, "<", 40, 24, "secondary", function()
		local count = T.Save and #T.Save.ListSlots(rawget(_G, "FlightpathTouhouDB"), SU.saveStageExists) or 0
		if count <= 0 then return end
		SU.slotUI.index = ((SU.slotUI.index - 2) % count) + 1
		SU.refreshSlotPanel()
	end)
	prev:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -150, -82)
	local nextBtn = makeButton(SU.slotUI.panel, ">", 40, 24, "secondary", function()
		local count = T.Save and #T.Save.ListSlots(rawget(_G, "FlightpathTouhouDB"), SU.saveStageExists) or 0
		if count <= 0 then return end
		SU.slotUI.index = (SU.slotUI.index % count) + 1
		SU.refreshSlotPanel()
	end)
	nextBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 150, -82)

	local renameBtn = makeButton(SU.slotUI.panel, "Rename", 100, 26, "secondary", renameSlot)
	renameBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 125, 168)
	if input.SetScript then
		input:SetScript("OnEnterPressed", function() renameSlot() end)
		input:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	end

	local switchBtn = makeButton(SU.slotUI.panel, "Switch Slot", 160, 30, "primary", switchSlot)
	switchBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -85, -120)
	local newBtn = makeButton(SU.slotUI.panel, "New Slot", 130, 30, "secondary", newSlot)
	newBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 90, -120)
	local clearBtn = makeButton(SU.slotUI.panel, "Clear Save", 130, 24, "secondary", clearSlot)
	clearBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -110, -164)
	local deleteBtn = makeButton(SU.slotUI.panel, "Delete Slot", 130, 24, "secondary", deleteSlot)
	deleteBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 110, -164)
	local backBtn = makeButton(SU.slotUI.panel, "Back", 130, 26, "primary", function()
		Play.CloseSaveSlots()
	end)
	backBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 0, -208)
	SU.slotUI.buttons = {
		switch = switchBtn, new = newBtn, clear = clearBtn, delete = deleteBtn,
		rename = renameBtn, prev = prev, next = nextBtn, back = backBtn,
	}
	SU.slotUI.panel:Hide()
end

-- Music room: browse and play the 14 stage/boss themes derived from the
-- data pack. Labels are marked approximated in the panel.
function SU.musicTracks()
	local MR = T.MusicRoom
	if not MR or not MR.BuildTracks then return {} end
	local d = ensureData()
	local tracks = MR.BuildTracks(d)
	SU.musicUI.tracks = tracks
	return tracks
end

function SU.musicTrackIndex(count)
	local ui = SU.musicUI
	local idx = ui.index
	if T.Settings and T.Settings.GetMusicRoomIndex then idx = T.Settings.GetMusicRoomIndex() end
	idx = floor(tonumber(idx) or 1)
	if count and count > 0 then
		if idx < 1 then idx = 1 end
		if idx > count then idx = count end
	end
	ui.index = idx
	return idx
end

function SU.refreshMusicRoom()
	local ui = SU.musicUI
	if not ui.panel then return end
	local MR = T.MusicRoom
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local count = #tracks
	local index = SU.musicTrackIndex(count)
	local track = tracks[index]
	setText(ui.title, "MUSIC ROOM")
	if track then
		local status
		if not SU.musicEnabled() then
			status = "Music is Off (enable it in Settings)"
		elseif ui.playing then
			status = "Playing"
		else
			status = "Stopped"
		end
		local text = MR and MR.DescribeTrack and MR.DescribeTrack(track, count) or (track.label or track.title or "")
		setText(ui.desc, text .. "\nStatus: " .. status)
		setText(ui.countLabel, "Track " .. index .. " of " .. count .. "  -  " .. tostring(track.title or ""))
		if ui.buttons.play then
			ui.buttons.play:SetLabel(ui.playing and "Stop" or "Play Track")
			ui.buttons.play:SetEnabled(SU.musicEnabled())
		end
	else
		setText(ui.desc, "No stage/boss music was found in the data pack.")
		setText(ui.countLabel, "0 tracks")
		if ui.buttons.play then ui.buttons.play:SetEnabled(false) end
	end
	if ui.buttons.prev then ui.buttons.prev:SetEnabled(count > 1) end
	if ui.buttons.next then ui.buttons.next:SetEnabled(count > 1) end
end

function SU.selectMusicTrack(delta)
	local ui = SU.musicUI
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local count = #tracks
	if count <= 0 then return end
	local idx = SU.musicTrackIndex(count)
	delta = tonumber(delta) or 1
	idx = ((idx - 1 + delta) % count) + 1
	ui.index = idx
	if T.Settings and T.Settings.SetMusicRoomIndex then T.Settings.SetMusicRoomIndex(idx) else persistSelection("musicRoom", idx) end
	if ui.playing then
		if Play.StartMusicRoomTrack then Play.StartMusicRoomTrack() end
	else
		SU.refreshMusicRoom()
	end
end

function SU.buildMusicWidgets(parent)
	local ui = SU.musicUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.music.w, SU.SUBMENU_LAYOUT.music.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 195, "MUSIC ROOM", COLORS.gold)
	ui.desc = label(ui.panel, "GameFontNormal", "CENTER", 0, 48, "", COLORS.text, 570)
	ui.desc:SetJustifyH("CENTER")
	ui.countLabel = label(ui.panel, "GameFontNormal", "CENTER", 0, -98, "Track 1 of 14", COLORS.gold)

	local prev = makeButton(ui.panel, "<", 44, 24, "secondary", function()
		SU.selectMusicTrack(-1)
	end)
	prev:SetPoint("CENTER", ui.panel, "CENTER", -150, -98)
	local nextBtn = makeButton(ui.panel, ">", 44, 24, "secondary", function()
		SU.selectMusicTrack(1)
	end)
	nextBtn:SetPoint("CENTER", ui.panel, "CENTER", 150, -98)

	local playBtn = makeButton(ui.panel, "Play Track", 170, 30, "primary", function()
		Play.ToggleMusicRoomPlayback()
	end)
	playBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -140)
	local backBtn = makeButton(ui.panel, "Back", 130, 26, "primary", function()
		Play.CloseMusicRoom()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -184)
	ui.buttons = { prev = prev, next = nextBtn, play = playBtn, back = backBtn }
	ui.panel:Hide()
end

-- Endings: original approximated pages shown after Stage 6 / Extra clears (and
-- available from the footer Ending button or /fpttouhou ending).
function SU.refreshEndingPanel()
	local ui = SU.endingUI
	if not ui.panel then return end
	local data = ui.data
	if type(data) ~= "table" or type(data.pages) ~= "table" or #data.pages == 0 then
		setText(ui.title, "ENDING")
		setText(ui.pageTitle, "No ending available")
		setText(ui.body, "")
		setText(ui.counter, "Page 0 of 0")
		setText(ui.note, "")
		return
	end
	local count = #data.pages
	if ui.page < 1 then ui.page = 1 end
	if ui.page > count then ui.page = count end
	local page = data.pages[ui.page]
	setText(ui.title, data.title or "ENDING")
	setText(ui.pageTitle, tostring(page.heading or ""))
	local lines = page.lines or {}
	setText(ui.body, table.concat(lines, "\n"))
	setText(ui.counter, "Page " .. ui.page .. " of " .. count .. "  -  " .. tostring(data.subtitle or ""))
	local unlocked = true
	if T.Settings and T.Settings.GetEndingUnlocked then
		unlocked = T.Settings.GetEndingUnlocked(data.kind)
	end
	setText(ui.note, (unlocked and "" or "Preview (not yet unlocked).  ") .. tostring(data.note or ""))
	if ui.buttons.prev then ui.buttons.prev:SetEnabled(ui.page > 1) end
	if ui.buttons.next then ui.buttons.next:SetEnabled(ui.page < count) end
end

function SU.buildEndingWidgets(parent)
	local ui = SU.endingUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.ending.w, SU.SUBMENU_LAYOUT.ending.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 198, "ENDING", COLORS.gold)
	ui.pageTitle = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 146, "", COLORS.gold)
	ui.body = label(ui.panel, "GameFontNormal", "CENTER", 0, 28, "", COLORS.text, 580)
	ui.body:SetJustifyH("CENTER")
	ui.counter = label(ui.panel, "GameFontNormal", "CENTER", 0, -108, "Page 1 of 1", COLORS.dim)
	local prev = makeButton(ui.panel, "< Prev", 92, 26, "secondary", function()
		Play.PrevEndingPage()
	end)
	prev:SetPoint("CENTER", ui.panel, "CENTER", -72, -144)
	local nextBtn = makeButton(ui.panel, "Next >", 92, 26, "secondary", function()
		Play.NextEndingPage()
	end)
	nextBtn:SetPoint("CENTER", ui.panel, "CENTER", 72, -144)
	local backBtn = makeButton(ui.panel, "Back", 130, 26, "primary", function()
		Play.CloseEnding()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -182)
	ui.note = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -212, "", COLORS.dim, 580)
	ui.buttons = { prev = prev, next = nextBtn, back = backBtn }
	ui.panel:Hide()
end

-- In-game leaderboard panel: Guild/Server tabs over cached peer bests from
-- WoW addon messages (no external backend). Own best rows are derived from
-- the local score files and highlighted; stage/difficulty selectors and
-- paging browse the top 10 rows.
function SU.boardQuery()
	local ui = SU.boardUI
	if not (T.Leaderboard and T.Leaderboard.Query) then return nil end
	local q = T.Leaderboard.Query({
		board = ui.board, stage = ui.stage, difficulty = ui.diff,
		page = ui.page, perPage = 10,
	})
	ui.lastQuery = q
	if q then
		ui.page = q.page
		ui.stage = q.stage
		ui.diff = q.difficulty
	end
	return q
end

function SU.boardVerifyKey(board, key, stage, diff)
	return tostring(board) .. "|" .. tostring(key) .. "|" .. tostring(stage) .. ":" .. tostring(diff)
end

function SU.boardReplayMarker(state, vr)
	if vr and vr.status then
		if vr.status == "verified" then return "[verified]"
		elseif vr.status == "score mismatch" then return "[score mismatch]"
		elseif vr.status == "checksum failed" then return "[checksum failed]"
		elseif vr.status == "replay invalid" then return "[replay invalid]"
		elseif vr.status == "unavailable" then return "[replay too large]"
		elseif vr.status == "unverified" then return "[unverified]"
		end
	end
	if state == "checksum failed" then return "[checksum failed]"
	elseif state == "replay invalid" then return "[replay invalid]"
	end
	if state == "available" then return "[replay unverified]"
	elseif state == "remote" then return "[replay remote]"
	elseif state == "unavailable" then return "[replay too large]"
	end
	return "[no replay]"
end

function SU.boardFetchState()
	if T.Leaderboard and T.Leaderboard.GetReplayFetchState then
		return T.Leaderboard.GetReplayFetchState() or { active = false }
	end
	return { active = false }
end

function SU.boardFetchFailure(board, key, stage, diff)
	if T.Leaderboard and T.Leaderboard.GetReplayFailure then
		return T.Leaderboard.GetReplayFailure(board, key, stage, diff)
	end
	return nil
end

function SU.boardWatchStatus(q)
	local ui = SU.boardUI
	if not q then return "No Replay", false, nil, nil, nil end
	local idx = floor(tonumber(ui.selected) or 1)
	local row = q.rows and q.rows[idx] or nil
	if not row then return "No Replay", false, nil, nil, nil end
	local state = row.replayState or "none"
	local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
	local vr = ui.verifyResults[key]
	if vr and vr.status then
		if vr.status == "checksum failed" then return "Checksum Failed", false, row, key, state end
		if vr.status == "replay invalid" then return "Replay Invalid", false, row, key, state end
		if vr.status == "unavailable" then return "Replay Too Large", false, row, key, state end
	end
	if state == "checksum failed" then return "Checksum Failed", false, row, key, state end
	if state == "replay invalid" then return "Replay Invalid", false, row, key, state end
	if state == "available" then return "Watch Replay", true, row, key, state end
	if state == "remote" then
		local fetch = SU.boardFetchState()
		if fetch.active then
			if fetch.board == ui.board and fetch.stage == q.stage and fetch.diff == q.difficulty
				and fetch.key == row.key then
				return "Fetching...", false, row, key, state
			end
			return "Fetch Busy", false, row, key, state
		end
		if SU.boardFetchFailure(ui.board, row.key, q.stage, q.difficulty) then
			return "Retry Replay", true, row, key, state
		end
		return "Fetch Replay", true, row, key, state
	end
	if state == "unavailable" then return "Replay Too Large", false, row, key, state end
	return "No Replay", false, row, key, state
end

function SU.refreshBoardPanel()
	local ui = SU.boardUI
	if not ui.panel then return end
	local q = SU.boardQuery()
	if not q then return end
	local rowCount = #q.rows
	if rowCount <= 0 then
		ui.selected = 1
	else
		ui.selected = floor(tonumber(ui.selected) or 1)
		if ui.selected < 1 then ui.selected = 1 end
		if ui.selected > rowCount then ui.selected = rowCount end
	end
	setText(ui.title, "LEADERBOARD")
	setText(ui.tabsGuild, ui.board == "guild" and "Guild [on]" or "Guild")
	setText(ui.tabsServer, ui.board == "server" and "Server [on]" or "Server")
	if ui.stage == 0 then
		setText(ui.stageLabel, "Campaign")
	else
		setText(ui.stageLabel, "Stage " .. tostring(ui.stage))
	end
	setText(ui.diffLabel, q.difficultyName or "Normal")
	if ui.diffPrev then ui.diffPrev:SetEnabled(ui.stage < 7) end
	if ui.diffNext then ui.diffNext:SetEnabled(ui.stage < 7) end
	if ui.campaignBtn then ui.campaignBtn:SetLabel(ui.stage == 0 and "Campaign [on]" or "Campaign") end
	for i = 1, #ui.rows do
		local line = ui.rows[i]
		local hl = ui.highlights[i]
		local row = q.rows[i]
		if row then
			local name = tostring(row.displayName or row.name or "?")
			if #name > 20 then name = name:sub(1, 20) end
			local scoreText = (T.Scores and T.Scores.FormatScore) and T.Scores.FormatScore(row.score) or tostring(row.score)
			local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
			local vr = ui.verifyResults[key]
			local marker = SU.boardReplayMarker(row.replayState, vr)
			local suffix = (row.isOwn and "  [you]" or "") .. "  " .. marker
			setText(line, string.format("%2d. %-20s %-7s %12s%s", row.rank or i, name,
				tostring(row.shotName or "?"), scoreText, suffix))
			local bad = vr and (vr.status == "score mismatch" or vr.status == "checksum failed"
				or vr.status == "replay invalid")
			if row.isOwn then
				line:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
			elseif bad then
				line:SetTextColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
			else
				line:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
			end
			if hl then
				if row.isOwn then hl:Show() else hl:Hide() end
			end
		else
			if i == 1 and (q.total or 0) == 0 then
				setText(line, "No entries cached for this stage and difficulty yet.")
				line:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
			else
				setText(line, "")
			end
			if hl then hl:Hide() end
		end
	end
	if ui.selectHighlight then
		local row = q.rows[ui.selected]
		if row then
			ui.selectHighlight:ClearAllPoints()
			ui.selectHighlight:SetPoint("CENTER", ui.panel, "CENTER", 0, 116 - (ui.selected - 1) * 20)
			ui.selectHighlight:Show()
		else
			ui.selectHighlight:Hide()
		end
	end
	local last = q.lastSync or 0
	local lastText = last > 0 and T.FormatTimestamp(last) or "never"
	local status = string.format("%d players cached, %d records  -  last sync: %s  -  Share: %s",
		q.entryCount or 0, q.recordCount or 0, lastText, q.share and "On" or "Off")
	if not q.share then status = status .. " (cached only)" end
	local fetch = SU.boardFetchState()
	if fetch.active then
		if fetch.count and fetch.count > 0 then
			status = status .. string.format("  -  Fetching %d/%d from %s",
				fetch.got or 0, fetch.count, tostring(fetch.name or "?"))
		else
			status = status .. "  -  Waiting for replay from " .. tostring(fetch.name or "?") .. "..."
		end
	end
	local selRow = q.rows and q.rows[ui.selected] or nil
	local selFailure = selRow and SU.boardFetchFailure(ui.board, selRow.key, q.stage, q.difficulty) or nil
	if selFailure and not fetch.active then
		status = status .. "  -  Fetch failed: " .. tostring(selFailure) .. " (Retry available)"
	end
	if ui.flash and ui.flash ~= "" then status = status .. "  -  " .. ui.flash end
	setText(ui.status, status)
	setText(ui.pageLabel, "Page " .. tostring(q.page) .. " of " .. tostring(q.pageCount) ..
		" (" .. tostring(q.total or 0) .. ")")
	if ui.pagePrev then ui.pagePrev:SetEnabled((q.pageCount or 1) > 1) end
	if ui.pageNext then ui.pageNext:SetEnabled((q.pageCount or 1) > 1) end
	if ui.shareBtn then ui.shareBtn:SetLabel("Share: " .. (q.share and "On" or "Off")) end
	local label, enabled = SU.boardWatchStatus(q)
	if ui.watch then
		ui.watch:SetLabel(label)
		ui.watch:SetEnabled(enabled)
	end
	if ui.cancel then ui.cancel:SetEnabled(fetch.active == true) end
	if ui.retry then ui.retry:SetEnabled((selFailure ~= nil) and not fetch.active) end
end

function SU.boardSelectRow(index)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or not q.rows then return false end
	index = floor(tonumber(index) or 0)
	if index < 1 or index > #q.rows then return false end
	ui.selected = index
	local row = q.rows[index]
	local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
	ui.flash = "Selected #" .. tostring(row.rank or index) .. " " ..
		tostring(row.displayName or row.name or "?") .. "  " ..
		SU.boardReplayMarker(row.replayState, ui.verifyResults[key])
	SU.refreshBoardPanel()
	return true
end

function SU.boardWatchSelected(forceRetry)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q then
		ui.flash = "No leaderboard query"
		SU.refreshBoardPanel()
		return false, "no query"
	end
	local label, enabled, row, cacheKey, state = SU.boardWatchStatus(q)
	if not row then
		ui.flash = "No row selected"
		SU.refreshBoardPanel()
		return false, "no row"
	end
	local stage, diff = q.stage, q.difficulty
	if state == "remote" then
		local fetch = SU.boardFetchState()
		if fetch.active then
			ui.flash = "Replay fetch already in progress - cancel it first"
			SU.refreshBoardPanel()
			return false, "fetch busy"
		end
		local failure = SU.boardFetchFailure(ui.board, row.key, stage, diff)
		local force = forceRetry == true or failure ~= nil
		local ok, err = T.Leaderboard.RequestReplay(ui.board, row.name, row.realm, stage, diff, force)
		if ok then
			ui.flash = (force and "Retrying replay from " or "Replay requested from ")
				.. tostring(row.name) .. "...  (Cancel available)"
		elseif err == "sharing off" then
			ui.flash = "Sharing is off - cannot request replay"
		elseif err == "already pending" then
			ui.flash = "Replay request already pending"
		elseif err == "fetch busy" then
			ui.flash = "Replay fetch already in progress - cancel it first"
		else
			ui.flash = "Replay request throttled - try again shortly"
		end
		SU.refreshBoardPanel()
		return ok, err or "request"
	end
	-- Non-remote rows never start a fetch; cancel any stale fetch state is separate.
	local rec, rstate, checksum
	if row.isOwn then
		rec, rstate, checksum = T.Leaderboard.GetOwnReplayFor(stage, diff)
	else
		rec, rstate, checksum = T.Leaderboard.GetPeerReplayFor(ui.board, row.key, stage, diff)
	end
	if not rec then
		rstate = rstate or state
		if rstate == "unavailable" then
			ui.verifyResults[cacheKey] = {
				status = "unavailable", reportedScore = row.score,
				replayScore = nil, checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay is too large/unsupported and marked unavailable"
		elseif rstate == "checksum failed" then
			ui.verifyResults[cacheKey] = {
				status = "checksum failed", reportedScore = row.score,
				checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay checksum/integrity failure - replay rejected"
		elseif rstate == "replay invalid" then
			ui.verifyResults[cacheKey] = {
				status = "replay invalid", reportedScore = row.score,
				checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay integrity failure - replay invalid"
		else
			ui.flash = "No replay available for this entry"
		end
		SU.refreshBoardPanel()
		return false, rstate
	end
	local metaMatch = rec.score == row.score
	local metaStatus = metaMatch and "verified" or "score mismatch"
	local vr = {
		status = metaStatus, reportedScore = row.score, replayScore = rec.score,
		actualScore = nil, checksum = checksum, metaOnly = true,
		board = ui.board, key = row.key, name = row.name, realm = row.realm,
		stage = stage, diff = diff,
	}
	ui.verifyResults[cacheKey] = vr
	if metaMatch then
		ui.flash = "Replay ready - meta score matches reported " .. formatScore(row.score)
	else
		ui.flash = "Score mismatch: reported " .. formatScore(row.score) ..
			", replay meta " .. formatScore(rec.score)
	end
	local verify = {
		board = ui.board, key = row.key, name = row.name, realm = row.realm,
		stage = stage, diff = diff, shot = row.shot,
		reportedScore = row.score, replayScore = rec.score,
		checksum = checksum, cacheKey = cacheKey, metaMatch = metaMatch,
		isOwn = row.isOwn == true,
	}
	if not Play.StartReplay(rec, { verify = verify }) then
		ui.flash = "Could not start replay playback"
		SU.refreshBoardPanel()
		return false, "start failed"
	end
	return true, metaStatus
end

function SU.boardRetrySelected()
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or not q.rows then return false, "no query" end
	local row = q.rows[ui.selected]
	if not row then return false, "no row" end
	if (row.replayState or "none") ~= "remote" then return false, "no retry" end
	return SU.boardWatchSelected(true)
end

function SU.boardCancelFetch()
	if not (T.Leaderboard and T.Leaderboard.CancelReplayFetch) then return false end
	local ok = T.Leaderboard.CancelReplayFetch()
	if ok then
		SU.boardUI.flash = "Replay fetch cancelled"
	else
		SU.boardUI.flash = "No replay fetch active"
	end
	SU.refreshBoardPanel()
	return ok
end

function SU.boardSetTab(board)
	local ui = SU.boardUI
	if board ~= "guild" and board ~= "server" then return end
	ui.board = board
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	if board == "server" and T.Leaderboard and T.Leaderboard.ShareEnabled and T.Leaderboard.ShareEnabled()
		and T.Leaderboard.JoinServerChannel then
		T.Leaderboard.JoinServerChannel()
	end
	SU.refreshBoardPanel()
end

function SU.boardCycleStage(delta)
	local ui = SU.boardUI
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	local stage
	if (ui.stage or 1) == 0 then
		stage = delta > 0 and 1 or 7
	else
		stage = ((ui.stage or 1) - 1 + delta) % 7 + 1
	end
	ui.stage = stage
	if stage == 7 then ui.diff = 4 elseif ui.diff == 4 then ui.diff = 1 end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardToggleCampaign()
	local ui = SU.boardUI
	if (ui.stage or 1) == 0 then
		local st = ui.lastStage or 1
		if st < 1 or st > 7 then st = 1 end
		ui.stage = st
		ui.diff = st == 7 and 4 or (ui.diff == 4 and 1 or ui.diff or 1)
	else
		ui.lastStage = ui.stage or 1
		ui.stage = 0
		if ui.diff == 4 or ui.diff == nil then ui.diff = 1 end
	end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardCycleDiff(delta)
	local ui = SU.boardUI
	if (ui.stage or 1) >= 7 then return end
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	ui.diff = ((ui.diff or 1) + delta) % 4
	if ui.diff < 0 then ui.diff = 0 end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardSetPage(delta)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or (q.pageCount or 1) <= 1 then return end
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	local page = ((q.page or 1) - 1 + delta) % q.pageCount + 1
	ui.page = page
	ui.selected = 1
	SU.refreshBoardPanel()
end

function SU.boardToggleShare()
	if not T.Settings then return end
	if T.Settings.ToggleShareLeaderboard then T.Settings.ToggleShareLeaderboard() end
	if T.Leaderboard and T.Leaderboard.OnShareChanged then T.Leaderboard.OnShareChanged() end
	SU.boardUI.flash = T.Settings.GetShareLeaderboard() and "Sharing on" or "Sharing off"
	Play.RefreshSettings()
	SU.refreshBoardPanel()
end

function SU.buildBoardWidgets(parent)
	local ui = SU.boardUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.board.w, SU.SUBMENU_LAYOUT.board.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 212, "LEADERBOARD", COLORS.gold)

	local tabsGuild = makeButton(ui.panel, "Guild [on]", 120, 24, "secondary", function()
		SU.boardSetTab("guild")
	end)
	tabsGuild:SetPoint("CENTER", ui.panel, "CENTER", -150, 176)
	local tabsServer = makeButton(ui.panel, "Server", 120, 24, "secondary", function()
		SU.boardSetTab("server")
	end)
	tabsServer:SetPoint("CENTER", ui.panel, "CENTER", -20, 176)
	ui.tabsGuild, ui.tabsServer = tabsGuild, tabsServer
	local campaignBtn = makeButton(ui.panel, "Campaign", 110, 24, "secondary", function()
		SU.boardToggleCampaign()
	end)
	campaignBtn:SetPoint("CENTER", ui.panel, "CENTER", 110, 176)
	ui.campaignBtn = campaignBtn

	local stagePrev = makeButton(ui.panel, "<", 36, 24, "secondary", function() SU.boardCycleStage(-1) end)
	stagePrev:SetPoint("CENTER", ui.panel, "CENTER", -250, 144)
	ui.stageLabel = label(ui.panel, "GameFontNormal", "CENTER", -150, 144, "Stage 1", COLORS.text, 160)
	local stageNext = makeButton(ui.panel, ">", 36, 24, "secondary", function() SU.boardCycleStage(1) end)
	stageNext:SetPoint("CENTER", ui.panel, "CENTER", -50, 144)
	local diffPrev = makeButton(ui.panel, "<", 36, 24, "secondary", function() SU.boardCycleDiff(-1) end)
	diffPrev:SetPoint("CENTER", ui.panel, "CENTER", 30, 144)
	ui.diffLabel = label(ui.panel, "GameFontNormal", "CENTER", 130, 144, "Normal", COLORS.text, 140)
	local diffNext = makeButton(ui.panel, ">", 36, 24, "secondary", function() SU.boardCycleDiff(1) end)
	diffNext:SetPoint("CENTER", ui.panel, "CENTER", 230, 144)
	ui.stagePrev, ui.stageNext = stagePrev, stageNext
	ui.diffPrev, ui.diffNext = diffPrev, diffNext

	ui.selectHighlight = ui.panel:CreateTexture(nil, "BACKGROUND")
	ui.selectHighlight:SetColorTexture(0.20, 0.34, 0.52, 0.40)
	ui.selectHighlight:SetSize(578, 19)
	ui.selectHighlight:SetPoint("CENTER", ui.panel, "CENTER", 0, 116)
	ui.selectHighlight:Hide()
	for i = 1, 10 do
		local y = 116 - (i - 1) * 20
		local hl = ui.panel:CreateTexture(nil, "BACKGROUND")
		hl:SetColorTexture(0.42, 0.34, 0.12, 0.55)
		hl:SetSize(574, 18)
		hl:SetPoint("CENTER", ui.panel, "CENTER", 0, y)
		hl:Hide()
		ui.highlights[i] = hl
		local line = label(ui.panel, "GameFontNormal", "CENTER", 0, y, "", COLORS.text, 574)
		line:SetJustifyH("LEFT")
		ui.rows[i] = line
		local rowBtn = CreateFrame("Button", nil, ui.panel)
		rowBtn:SetSize(574, 18)
		rowBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, y)
		rowBtn:EnableMouse(true)
		rowBtn:SetScript("OnClick", function()
			SU.boardSelectRow(i)
		end)
		ui.rowButtons[i] = rowBtn
	end

	ui.status = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -92, "", COLORS.dim, 590)
	ui.pageLabel = label(ui.panel, "GameFontNormal", "CENTER", -196, -120, "Page 1 of 1", COLORS.gold, 112)
	local pagePrev = makeButton(ui.panel, "<", 32, 24, "secondary", function() SU.boardSetPage(-1) end)
	pagePrev:SetPoint("CENTER", ui.panel, "CENTER", -272, -120)
	local pageNext = makeButton(ui.panel, ">", 32, 24, "secondary", function() SU.boardSetPage(1) end)
	pageNext:SetPoint("CENTER", ui.panel, "CENTER", -124, -120)
	local watchBtn = makeButton(ui.panel, "Watch Replay", 132, 24, "secondary", function()
		SU.boardWatchSelected()
	end)
	watchBtn:SetPoint("CENTER", ui.panel, "CENTER", -32, -120)
	watchBtn:SetEnabled(false)
	ui.watch = watchBtn
	local cancelBtn = makeButton(ui.panel, "Cancel", 76, 24, "secondary", function()
		SU.boardCancelFetch()
	end)
	cancelBtn:SetPoint("CENTER", ui.panel, "CENTER", 74, -120)
	cancelBtn:SetEnabled(false)
	ui.cancel = cancelBtn
	local retryBtn = makeButton(ui.panel, "Retry Replay", 112, 24, "secondary", function()
		SU.boardRetrySelected()
	end)
	retryBtn:SetPoint("CENTER", ui.panel, "CENTER", 172, -120)
	retryBtn:SetEnabled(false)
	ui.retry = retryBtn

	local refreshBtn = makeButton(ui.panel, "Refresh", 120, 26, "primary", function()
		Play.RequestLeaderboardRefresh()
	end)
	refreshBtn:SetPoint("CENTER", ui.panel, "CENTER", -145, -164)
	local shareBtn = makeButton(ui.panel, "Share: On", 130, 26, "secondary", function()
		SU.boardToggleShare()
	end)
	shareBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -164)
	local backBtn = makeButton(ui.panel, "Back", 110, 26, "primary", function()
		Play.CloseLeaderboard()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 145, -164)
	ui.note = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -204,
		"No backend: only players using the addon in this guild/custom channel appear; scores are client-reported and unverifiable.",
		COLORS.dim, 590)
	ui.buttons = {
		tabGuild = tabsGuild, tabServer = tabsServer, campaign = campaignBtn,
		stagePrev = stagePrev, stageNext = stageNext,
		diffPrev = diffPrev, diffNext = diffNext,
		pagePrev = pagePrev, pageNext = pageNext,
		watch = watchBtn, cancel = cancelBtn, retry = retryBtn,
		refresh = refreshBtn, share = shareBtn, back = backBtn,
	}
	ui.panel:SetScript("OnKeyDown", function(_, key)
		if key == "ESCAPE" then
			Play.CloseLeaderboard()
		elseif key == "UP" then
			local q = ui.lastQuery
			local n = q and q.rows and #q.rows or 0
			if n > 0 then SU.boardSelectRow(((ui.selected or 1) - 2) % n + 1) end
		elseif key == "DOWN" then
			local q = ui.lastQuery
			local n = q and q.rows and #q.rows or 0
			if n > 0 then SU.boardSelectRow(((ui.selected or 1) % n) + 1) end
		elseif key == "ENTER" or key == "SPACE" then
			if ui.watch and ui.watch.enabled then SU.boardWatchSelected() end
		end
	end)
	ui.panel:SetScript("OnHide", function(self)
		if self.EnableKeyboard then self:EnableKeyboard(false) end
	end)
	ui.panel:Hide()
end

local function stopMusicNow()
	if currentMusic then
		currentMusic = nil
		if type(StopMusic) == "function" then pcall(StopMusic) end
	end
end

local function buildUI()
	if frame then return true end
	data = ensureData()
	if not data then return false end
	local d = data

	frame = CreateFrame("Frame", "FlightpathTouhouPlayFrame", UIParent)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame:EnableMouse(true)
	local frameLevel = frame:GetFrameLevel()
	-- Fullscreen backdrop (hidden in windowed mode): the outer frame fills
	-- UIParent and this dark texture sits behind the screen-filling content
	-- root in fullscreen.
	SU.layout.frameBg = frame:CreateTexture(nil, "BACKGROUND")
	SU.layout.frameBg:SetAllPoints(frame)
	SU.layout.frameBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	SU.layout.frameBg:Hide()
	-- Logical content root. Windowed mode is the original fixed 656x576 frame
	-- (scale 1 inside the scaled outer frame). Fullscreen mode fills UIParent
	-- at scale 1 and independently lays out the playfield view, side HUD,
	-- header/footer chrome and card/panel overlay in screen space.
	local win = CreateFrame("Frame", nil, frame)
	SU.layout.window = win
	win:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	win:SetSize(FRAME_W, FRAME_H)
	Play.RefreshLayoutScale()

	local bg = win:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(win)
	bg:SetColorTexture(0.052, 0.055, 0.074, 0.975)
	-- Header chrome frame (top bar across the window/fullscreen width).
	local headerBar = CreateFrame("Frame", nil, win)
	SU.layout.header = headerBar
	headerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
	headerBar:SetSize(FRAME_W, 34)
	headerBar:SetFrameLevel(frameLevel + 22)
	local header = headerBar:CreateTexture(nil, "BORDER")
	SU.layout.headerBg = header
	header:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	header:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 0, 0)
	header:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", 0, 0)
	header:SetHeight(34)
	local accent = headerBar:CreateTexture(nil, "BORDER")
	SU.layout.headerAccent = accent
	accent:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
	accent:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 0, 0)
	accent:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", 0, 0)
	accent:SetHeight(3)
	local sid, shortName = stageInfo()
	SU.headerTitleFull = "STAGE " .. sid .. "  -  " .. string.upper(shortName)
	headerTitle = label(headerBar, "GameFontNormalLarge", "TOPLEFT", 12, -10,
		SU.headerTitleFull, COLORS.text)
	headerBadge = label(headerBar, "GameFontNormal", "TOPRIGHT", -12, -11, "PLAYABLE PREVIEW  -  v" .. T.VERSION, COLORS.dim)

	view = CreateFrame("Frame", nil, win)
	view:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
	view:SetSize(VIEW_W, VIEW_H)
	view:SetFrameLevel(frameLevel + 2)
	local viewBg = view:CreateTexture(nil, "BACKGROUND")
	viewBg:SetAllPoints(view)
	viewBg:SetColorTexture(0.015, 0.016, 0.025, 1)

	local base = view:GetFrameLevel()
	local function layer(level)
		local f = CreateFrame("Frame", nil, view)
		f:SetAllPoints(view)
		f:SetFrameLevel(base + level)
		return f
	end
	bgLayer = layer(1)
	entityLayer = layer(2)
	fxLayer = layer(3)
	bulletLayer = layer(4)
	maskLayer = layer(5)
	uiLayer = layer(6)
	-- HUD/info column frame (separate from the playfield view so fullscreen
	-- can place it beside or over the playfield at a responsive scale).
	local hudCol = CreateFrame("Frame", nil, win)
	SU.layout.hud = hudCol
	hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
	hudCol:SetSize(208, 480)
	hudCol:SetFrameLevel(base + 7)
	hudCol:EnableMouse(true)
	SU.layout.hudBg = hudCol:CreateTexture(nil, "BACKGROUND")
	SU.layout.hudBg:SetAllPoints(hudCol)
	SU.layout.hudBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	-- Left character panel frame (fullscreen centered-playfield layout): shows
	-- the selected character portrait/name/shot/difficulty/bomb in the left
	-- side region (or a compact overlay card on narrow screens). Hidden in
	-- windowed mode, where the original layout is unchanged.
	local charCol = CreateFrame("Frame", nil, win)
	SU.layout.char = charCol
	charCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
	charCol:SetSize(208, 480)
	charCol:SetFrameLevel(base + 7)
	charCol:EnableMouse(true)
	SU.layout.charBg = charCol:CreateTexture(nil, "BACKGROUND")
	SU.layout.charBg:SetAllPoints(charCol)
	SU.layout.charBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	-- Card/panel overlay frame: independent of the playfield scale so menu
	-- cards and submenu panels always fit the screen in fullscreen, while
	-- windowed mode keeps the exact original 640x480 placement in the view.
	overlay = CreateFrame("Frame", nil, win)
	overlay:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
	overlay:SetSize(VIEW_W, VIEW_H)
	overlay:SetFrameLevel(base + 12)
	overlay:EnableMouse(true)
	layers.bg, layers.entity, layers.bullet = bgLayer, entityLayer, bulletLayer
	layers.fx, layers.mask, layers.ui = fxLayer, maskLayer, uiLayer
	-- Playfield mouse surface: exactly the 384x448 playfield rect inside the
	-- scaled view. Below HUD/char/overlay/chrome and submenu panels (which
	-- swallow their own clicks) but above the playfield texture layers.
	SU.mouseZone = CreateFrame("Frame", nil, view)
	SU.mouseZone:SetPoint("TOPLEFT", view, "TOPLEFT", PF_X, -PF_Y)
	SU.mouseZone:SetSize(PF_W, PF_H)
	SU.mouseZone:SetFrameLevel(base + 6)
	SU.mouseZone:EnableMouse(true)
	SU.mouseZone:SetScript("OnMouseDown", function(_, button) SU.playfieldMouseDown(button) end)
	SU.mouseZone:SetScript("OnMouseUp", function(_, button) SU.playfieldMouseUp(button) end)
	SU.mouseZone:SetScript("OnLeave", function() SU.releaseMouseInput() end)
	SU.mouseZone:SetScript("OnHide", function() SU.releaseMouseInput() end)

	-- Playfield background: dark view fill on BACKGROUND plus a fallback tile
	-- when the pack has no decoded ANM/STD data.
	bgFill = bgLayer:CreateTexture(nil, "BACKGROUND")
	bgFill:SetColorTexture(0.015, 0.016, 0.025, 1)
	bgFill:SetSize(VIEW_W, VIEW_H)
	bgFill:SetPoint("TOPLEFT", bgLayer, "TOPLEFT", 0, 0)
	bgFill._fog = -1
	bombDark = fxLayer:CreateTexture(nil, "BACKGROUND")
	bombDark:SetColorTexture(0, 0, 0, 1)
	bombDark:SetPoint("TOPLEFT", fxLayer, "TOPLEFT", PF_X, -PF_Y)
	bombDark:SetSize(PF_W, PF_H)
	bombDark:Hide()
	local stageBg = bgLayer:CreateTexture(nil, "ARTWORK")
	stageBg:SetTexture(T.ADDON_PATH .. "tex\\backdrop.tga")
	stageBg:SetTexCoord(0, 1, 0, 1)
	stageBg:SetSize(PF_W, PF_H)
	stageBg:SetPoint("TOPLEFT", bgLayer, "TOPLEFT", PF_X, -PF_Y)
	stageBg:SetVertexColor(0.72, 0.78, 0.98, 1)
	if stageData and stageData.anmFiles then stageBg:Hide() else stageBg:Show() end

	-- Mask around the playfield so sprites crossing the edge do not bleed onto
	-- the header or HUD panel (WoW frames do not clip child textures).
	local function maskTex(x, y, w, h)
		local t = maskLayer:CreateTexture(nil, "BACKGROUND")
		t:SetColorTexture(0.015, 0.016, 0.025, 1)
		t:SetPoint("TOPLEFT", maskLayer, "TOPLEFT", x, -y)
		t:SetSize(w, h)
		return t
	end
	maskTex(0, 0, VIEW_W, PF_Y)
	maskTex(0, PF_Y + PF_H, VIEW_W, VIEW_H - PF_Y - PF_H)
	maskTex(0, PF_Y, PF_X, PF_H)
	maskTex(PF_X + PF_W, PF_Y, VIEW_W - PF_X - PF_W, PF_H)

	-- HUD text in the separate info/HUD column frame (logical x=0 maps to the
	-- same screen position as the old view x=HUD_X in windowed mode).
	hud.title = label(hudCol, "GameFontNormalLarge", "TOPLEFT", 0, -24, "STAGE " .. sid, COLORS.gold)
	hud.sub = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -50, difficultyName(sid) .. "  -  " .. shotName(), COLORS.dim)
	hud.scoreCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -86, "SCORE", COLORS.dim)
	hud.score = label(hudCol, "GameFontHighlightLarge", "TOPLEFT", 0, -102, "0", COLORS.text)
	hud.high = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -124, "High 1,000,000", COLORS.dim)
	hud.lives = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -142, "Lives 3   Bombs 3", COLORS.text)
	hud.power = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -164, "Power 0 / 128", COLORS.text)
	hud.graze = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -186, "Graze 0   Items 0", COLORS.text)
	hud.continues = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -204, "", COLORS.gold)
	hud.boss = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -224, "", COLORS.gold)
	hud.spell = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -246, "", COLORS.text)
	hud.hint1 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -330, "Arrows / WASD  move", COLORS.dim)
	hud.hint2 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -348, "Z  shoot    X  bomb", COLORS.dim)
	hud.hint3 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -366, "Shift  focus", COLORS.dim)
	hud.hint4 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -384, "Esc / P  pause", COLORS.dim)
	hud.hintMouse = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -402, "LMB  shoot    RMB  bomb", COLORS.dim)
	-- Fullscreen side-panel extras (hidden in windowed/overlay layouts).
	hud.controlsCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -136, "CONTROLS", COLORS.gold)
	hud.statusCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -210, "STATUS", COLORS.gold)
	hud.hint5 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -278, "Z / Enter  dialogue", COLORS.dim)
	hud.hint6 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -306, "Footer  panels", COLORS.dim)
	hud.controlsCaption:Hide(); hud.statusCaption:Hide(); hud.hint5:Hide(); hud.hint6:Hide()
	SU.hudDecor = {
		rule = hudCol:CreateTexture(nil, "BORDER"),
		divider = hudCol:CreateTexture(nil, "BORDER"),
	}
	SU.hudDecor.rule:SetColorTexture(0.24, 0.27, 0.36, 0.85)
	SU.hudDecor.divider:SetColorTexture(0.24, 0.27, 0.36, 0.85)
	SU.hudDecor.rule:Hide(); SU.hudDecor.divider:Hide()

	-- Left character card widgets (portrait from the shared character face
	-- sheet + identity labels). Positioned by SU.applyCharLayout and made
	-- visible only while the fullscreen playfield HUD is shown.
	local charUI = {
		caption = label(charCol, "GameFontNormalSmall", "TOP", 0, -12, "CHARACTER", COLORS.gold),
		name = label(charCol, "GameFontHighlightLarge", "TOP", 0, -40, "REIMU", COLORS.gold),
		fullName = label(charCol, "GameFontNormalSmall", "TOP", 0, -66, "Reimu Hakurei", COLORS.dim),
		shot = label(charCol, "GameFontNormal", "TOP", 0, -88, "ReimuA", COLORS.text),
		shotDesc = label(charCol, "GameFontNormalSmall", "TOP", 0, -106, "Homing Amulets", COLORS.text),
		diff = label(charCol, "GameFontNormalSmall", "TOP", 0, -124, "Normal difficulty", COLORS.dim),
		bomb = label(charCol, "GameFontNormalSmall", "TOP", 0, -140, "BOMB  -  Fantasy Seal", COLORS.dim),
		portraitBg = charCol:CreateTexture(nil, "BACKGROUND"),
		portrait = charCol:CreateTexture(nil, "ARTWORK"),
	}
	charUI.portraitBg:SetColorTexture(0.055, 0.062, 0.088, 0.95)
	charUI.portrait:SetTexCoord(0, 0, 0, 1, 1, 0, 1, 1)
	charUI.portrait:SetVertexColor(1, 1, 1, 1)
	SU.charUI = charUI

	-- Boss health bar across the top of the playfield.
	bossTrack = uiLayer:CreateTexture(nil, "ARTWORK")
	bossTrack:SetColorTexture(0.06, 0.06, 0.09, 0.85)
	bossTrack:SetPoint("TOPLEFT", uiLayer, "TOPLEFT", PF_X + 36, -(PF_Y + 8))
	bossTrack:SetSize(PF_W - 72, 6)
	bossTrack:Hide()
	bossFill = uiLayer:CreateTexture(nil, "OVERLAY")
	bossFill:SetColorTexture(0.95, 0.35, 0.40, 1)
	bossFill:SetPoint("TOPLEFT", uiLayer, "TOPLEFT", PF_X + 36, -(PF_Y + 8))
	bossFill:SetSize(1, 6)
	bossFill:Hide()

	-- Red hitbox dot above the playfield art.
	hitboxDot = uiLayer:CreateTexture(nil, "OVERLAY")
	hitboxDot:SetColorTexture(1.0, 0.25, 0.28, 0.95)
	hitboxDot:SetSize(4, 4)
	hitboxDot:Hide()

	-- Dialogue box in the source 640x480 coordinates: x=80..368, y=384..432
	-- (GuiImpl::DrawDialogue; the height animates in over the first 60 ticks).
	-- Must stay on a lower sublevel than ARTWORK: pooled text/portraits are
	-- ARTWORK textures, and an OVERLAY box would darken the text on top of it.
	dialogueBox = uiLayer:CreateTexture(nil, "BACKGROUND")
	dialogueBox:SetColorTexture(0.02, 0.02, 0.04, 0.80)
	dialogueBox:SetPoint("TOPLEFT", uiLayer, "TOPLEFT", 80, -384)
	dialogueBox:SetSize(288, 48)
	dialogueBox:Hide()
	dialogueText = uiLayer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	dialogueText:SetPoint("CENTER", dialogueBox, "CENTER", 0, 0)
	dialogueText:SetText("DIALOGUE  -  press Z or Enter to continue")
	dialogueText:SetTextColor(1.0, 0.92, 0.70)
	dialogueText:Hide()

	-- Card overlay (menu, pause, game over, stage clear): opaque solid panel
	-- above the playfield/HUD so gameplay text never shows through the card.
	SU.overlayBackdrop = overlay:CreateTexture(nil, "BACKGROUND")
	SU.overlayBackdrop:SetAllPoints(overlay)
	SU.overlayBackdrop:SetColorTexture(0.015, 0.018, 0.030, SU.OVERLAY_LAYOUT.overlayBgAlpha)
	buildOverlayWidgets(overlay)
	SU.buildSettingsWidgets(overlay)
	SU.buildReplayWidgets(overlay)
	SU.buildSlotWidgets(overlay)
	SU.buildMusicWidgets(overlay)
	SU.buildEndingWidgets(overlay)
	SU.buildBoardWidgets(overlay)
	if T.Leaderboard then
		T.Leaderboard.OnChanged = function()
			if SU.boardUI.panel and SU.boardUI.panel:IsShown() then SU.refreshBoardPanel() end
		end
	end

	-- Footer chrome frame (bottom bar; logical 656x62 matches the original
	-- windowed footer region win y=514..576).
	local footerBar = CreateFrame("Frame", nil, win)
	SU.layout.footer = footerBar
	footerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -514)
	footerBar:SetSize(FRAME_W, 62)
	footerBar:SetFrameLevel(view:GetFrameLevel() + 20)
	SU.layout.footerBg = footerBar:CreateTexture(nil, "BACKGROUND")
	SU.layout.footerBg:SetAllPoints(footerBar)
	SU.layout.footerBg:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	SU.layout.footerBg:Hide()
	statusText = label(footerBar, "GameFontNormal", "TOPLEFT", 9, -5, "Ready.", COLORS.text)
	pauseBtn = makeButton(footerBar, "Pause", 70, 28, "primary", function()
		if phase == "playing" then
			Play.Pause("paused")
		elseif phase == "paused" then
			Play.Resume()
		end
	end)
	pauseBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 8, -26)
	restartBtn = makeButton(footerBar, "Restart", 76, 28, "secondary", function()
		if phase ~= "menu" and phase ~= "hidden" then Play.Restart() end
	end)
	restartBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 80, -26)
	closeBtn = makeButton(footerBar, "Close", 62, 28, "secondary", function()
		Play.Close()
	end)
	closeBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 158, -26)
	SU.slotUI.footerBtn = makeButton(footerBar, "Slots", 62, 28, "secondary", function()
		if Play.IsSaveSlotsOpen() then Play.CloseSaveSlots() else Play.OpenSaveSlots() end
	end)
	SU.slotUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 222, -26)
	settingsUI.footerBtn = makeButton(footerBar, "Settings", 76, 28, "secondary", function()
		if Play.IsSettingsOpen() then Play.CloseSettings() else Play.OpenSettings() end
	end)
	settingsUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 286, -26)
	replayUI.footerBtn = makeButton(footerBar, "Replays", 72, 28, "secondary", function()
		if Play.IsReplaysOpen() then Play.CloseReplays() else Play.OpenReplays() end
	end)
	replayUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 364, -26)
	SU.musicUI.footerBtn = makeButton(footerBar, "Music", 64, 28, "secondary", function()
		if Play.IsMusicRoomOpen() then Play.CloseMusicRoom() else Play.OpenMusicRoom() end
	end)
	SU.musicUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 438, -26)
	SU.endingUI.footerBtn = makeButton(footerBar, "Ending", 64, 28, "secondary", function()
		if Play.IsEndingOpen() then Play.CloseEnding() else Play.OpenEnding() end
	end)
	SU.endingUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 504, -26)
	SU.boardUI.buttons.footer = makeButton(footerBar, "Board", 56, 28, "secondary", function()
		if Play.IsLeaderboardOpen() then Play.CloseLeaderboard() else Play.OpenLeaderboard() end
	end)
	SU.boardUI.buttons.footer:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 572, -26)
	-- Optional FPS readout (hidden until enabled). Windowed position matches
	-- the original above-footer right edge; fullscreen reparents it into the
	-- right side panel / compact chrome card in applyChromeLayout.
	SU.fps.label = label(footerBar, "GameFontNormalSmall", "TOPRIGHT", -12, 8, "", COLORS.dim)
	SU.fps.label:Hide()
	-- Fullscreen chrome container: hosts the header/footer content relocated
	-- into the right stats side panel (or the compact top-right card on narrow
	-- screens). Hidden in windowed mode, where headerBar/footerBar keep the
	-- original widgets.
	local chromeFrame = CreateFrame("Frame", nil, win)
	SU.layout.chrome = chromeFrame
	chromeFrame:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
	chromeFrame:SetSize(208, 164)
	chromeFrame:SetFrameLevel(frameLevel + 15)
	chromeFrame:EnableMouse(true)
	SU.layout.chromeBg = chromeFrame:CreateTexture(nil, "BACKGROUND")
	SU.layout.chromeBg:SetAllPoints(chromeFrame)
	SU.layout.chromeBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
	SU.layout.chromeBg:Hide()
	chromeFrame:Hide()
	SU.chrome.title = headerTitle
	SU.chrome.badge = headerBadge
	SU.chrome.status = statusText
	SU.chrome.fps = SU.fps.label
	SU.chrome.buttons = {
		pause = pauseBtn, restart = restartBtn, close = closeBtn,
		slots = SU.slotUI.footerBtn, settings = settingsUI.footerBtn,
		replays = replayUI.footerBtn, music = SU.musicUI.footerBtn,
		ending = SU.endingUI.footerBtn, board = SU.boardUI.buttons.footer,
	}
	SU.fps.ticker = CreateFrame("Frame")
	SU.fps.ticker:SetScript("OnUpdate", function(_, elapsed) SU.fpsTick(elapsed) end)
	SU.fps.ticker:Hide()

	-- Texture pools are created lazily per layer/sheet by getPool().
	pools = {}
	Play.RefreshLayoutScale()

	frame:SetScript("OnUpdate", function(_, elapsed) Play.OnUpdate(elapsed) end)
	frame:SetScript("OnKeyDown", function(_, key) Play.OnKeyDown(key) end)
	frame:SetScript("OnKeyUp", function(_, key) Play.OnKeyUp(key) end)
	frame:SetScript("OnEvent", function(_, event)
		if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
			Play.RefreshLayoutScale()
		end
	end)
	if frame.RegisterEvent then
		pcall(frame.RegisterEvent, frame, "UI_SCALE_CHANGED")
		pcall(frame.RegisterEvent, frame, "DISPLAY_SIZE_CHANGED")
	end
	frame:SetScript("OnShow", function()
		if T.Settings and T.Settings.LowGraphicsWindowShown then
			T.Settings.LowGraphicsWindowShown()
		elseif T.Settings and T.Settings.SyncLowGraphics then
			T.Settings.SyncLowGraphics(true)
		end
	end)
	frame:SetScript("OnHide", function()
		Play.StopCapture()
		stopMusicNow()
		if phase ~= "hidden" then phase = "hidden" end
		-- Debounce transient hide/show pairs (stage/menu/fullscreen
		-- transitions); only a sustained hide restores graphics CVars.
		if T.Settings and T.Settings.LowGraphicsWindowHidden then
			T.Settings.LowGraphicsWindowHidden()
		elseif T.Settings and T.Settings.SyncLowGraphics then
			T.Settings.SyncLowGraphics(false)
		end
	end)
	-- Closed-window GC ticker: a tiny root frame shown only while the play
	-- window is hidden with a pending delayed GC (hidden after GC runs or when
	-- the play window reopens).
	SU.gcFrame = CreateFrame("Frame")
	SU.gcFrame:SetScript("OnUpdate", function(_, elapsed) SU.gcTick(elapsed) end)
	SU.gcFrame:Hide()
	SU.refreshKeyHints()
	SU.refreshSettingsLabels()
	SU.refreshCharPanel()
	SU.syncFps()
	return true
end

local function refreshStageLabels()
	if not frame then return end
	local sid, shortName = stageInfo()
	if headerTitle then
		SU.headerTitleFull = "STAGE " .. sid .. "  -  " .. string.upper(shortName)
		if SU.updateHeaderTitle then SU.updateHeaderTitle() else setText(headerTitle, SU.headerTitleFull) end
	end
	if hud.title then setText(hud.title, "STAGE " .. sid) end
	if hud.sub then setText(hud.sub, SU.hudTag(sid)) end
	SU.updateHudContinues()
	refreshStageChoice()
	refreshSetupChoice()
	SU.updateHudHigh()
	if SU.refreshCharPanel then SU.refreshCharPanel() end
end

------------------------------------------------------------------------ capture / phases
function Play.StopCapture()
	if frame then frame:EnableKeyboard(false) end
	capturing = false
	if SU.releaseMouseInput then SU.releaseMouseInput() end
	held = {}
end

function Play.StartCapture()
	if not frame or not frame.SetPropagateKeyboardInput then return false end
	local ok = pcall(function() frame:SetPropagateKeyboardInput(false) end)
	if not ok then return false end
	held = {}
	frame:EnableKeyboard(true)
	capturing = true
	return true
end

local function summaryText()
	if not sim then return "" end
	local pl = sim.player
	local text = string.format("Score %s   -   Lives %d   Bombs %d   -   Graze %d", formatScore(sim.score), pl.lives, pl.bombs, sim.graze or 0)
	local cont = floor(tonumber(sim.continues) or 0)
	if cont > 0 then text = text .. "   -   Continues used: " .. cont end
	return text
end

------------------------------------------------------------------------ music
-- WoW's Music channel (PlayMusic) is the only looping, gapless playback path
-- available to addons. It cannot resume mid-track, so pausing stops the music
-- and resuming restarts the current stage/boss theme.
-- (stopMusicNow is declared above buildUI so the frame OnHide closure sees
-- the local instead of a nil global.)

function SU.musicEnabled()
	return not T.Settings or T.Settings.GetBool("music")
end

function SU.sfxEnabled()
	return not T.Settings or T.Settings.GetBool("sfx")
end

local function desiredMusic()
	if not SU.musicEnabled() then return nil end
	local mui = SU.musicUI
	if mui and mui.panel and mui.panel:IsShown() then
		if mui.playing and mui.currentPath then return mui.currentPath end
		return nil
	end
	local audio = stageAudio()
	if phase ~= "playing" or not sim or not audio then return nil end
	local track = sim.bossPresent and audio.boss or audio.stage
	return track and track.path or nil
end

local function updateMusic()
	local want = desiredMusic()
	if want == currentMusic then return end
	if currentMusic then stopMusicNow() end
	if not want then return end
	if type(PlayMusic) ~= "function" then return end
	local ok, res = pcall(PlayMusic, want)
	if ok and res ~= false then
		currentMusic = want
	elseif not musicWarned then
		musicWarned = true
		local sid = stageInfo()
		T.Print("could not start Stage " .. sid .. " music; check the local data pack's snd files and your in-game Music volume.")
	end
end

------------------------------------------------------------------------ music room API
function Play.StartMusicRoomTrack()
	local ui = SU.musicUI
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local index = SU.musicTrackIndex(#tracks)
	local track = tracks[index]
	if not track then
		ui.playing, ui.currentPath = false, nil
		updateMusic()
		SU.refreshMusicRoom()
		return false
	end
	if not SU.musicEnabled() then
		ui.playing, ui.currentPath = false, nil
		updateMusic()
		SU.refreshMusicRoom()
		return false
	end
	ui.currentPath = track.path
	ui.playing = true
	updateMusic()
	SU.refreshMusicRoom()
	SU.refreshFooterSafe()
	return true
end

function Play.StopMusicRoom()
	local ui = SU.musicUI
	ui.playing, ui.currentPath = false, nil
	updateMusic()
	if ui.panel and ui.panel:IsShown() then SU.refreshMusicRoom() end
	SU.refreshFooterSafe()
	return true
end

function Play.ToggleMusicRoomPlayback()
	if SU.musicUI.playing then return Play.StopMusicRoom() end
	return Play.StartMusicRoomTrack()
end

function Play.OpenMusicRoom(index)
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	local ui = SU.musicUI
	if not ui.panel then return false end
	local tracks = SU.musicTracks()
	local count = #tracks
	if count <= 0 then return false end
	if index ~= nil then
		index = tonumber(index)
		if not index or index ~= floor(index) or index < 1 or index > count then return false end
		ui.index = index
		if T.Settings and T.Settings.SetMusicRoomIndex then T.Settings.SetMusicRoomIndex(index) else persistSelection("musicRoom", index) end
	else
		ui.index = SU.musicTrackIndex(count)
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	ui.playing, ui.currentPath = false, nil
	ui.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshMusicRoom()
	if SU.musicEnabled() then
		Play.StartMusicRoomTrack()
	else
		updateMusic()
		SU.refreshMusicRoom()
	end
	SU.refreshFooterSafe()
	return true
end

function Play.CloseMusicRoom()
	local ui = SU.musicUI
	if ui.panel then ui.panel:Hide() end
	ui.playing, ui.currentPath = false, nil
	updateMusic()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsMusicRoomOpen()
	return SU.musicUI.panel ~= nil and SU.musicUI.panel:IsShown()
end

function Play.RefreshMusicRoom()
	if Play.IsMusicRoomOpen() then SU.refreshMusicRoom() end
end

function Play.GetMusicRoomTracks()
	return SU.musicTracks()
end

function Play.DescribeMusicTrack(index)
	local tracks = SU.musicTracks()
	local track = T.MusicRoom and T.MusicRoom.FindTrack and T.MusicRoom.FindTrack(tracks, index) or nil
	if not track then return nil end
	return track.label or track.title
end

------------------------------------------------------------------------ endings API
function Play.OpenEnding(kind)
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	if not (T.Ending and T.Ending.Pages) then return false end
	local normalized = nil
	if kind ~= nil then
		normalized = T.Ending.NormalizeKind(kind)
		if not normalized then return false end
	end
	local sid = (stageData and stageData.id) or activeStageId or 1
	if not normalized then
		if sid >= 7 then
			normalized = "extra"
		elseif sid == 6 then
			normalized = "stage6"
		elseif T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("extra") then
			normalized = "extra"
		else
			normalized = "stage6"
		end
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	if SU.musicUI.playing then
		SU.musicUI.playing, SU.musicUI.currentPath = false, nil
		updateMusic()
	end
	local d = data or ensureData()
	local function stageShortNameFor(id)
		if d and type(d.stages) == "table" and d.stages[id] and d.stages[id].std then
			local raw = tostring(d.stages[id].std.stageName or ("Stage " .. tostring(id)))
			return T.StageDisplayName and T.StageDisplayName(id, raw) or raw
		end
		return "Stage " .. tostring(id)
	end
	local opts = {
		characterName = activeCharacter == 1 and "Marisa" or "Reimu",
		shotName = shotName(),
		difficulty = normalized == "extra" and "Extra" or difficultyName(sid),
		score = formatScore(sim and sim.score or 0),
		stage6Name = stageShortNameFor(6),
		stage7Name = stageShortNameFor(7),
	}
	local endingData = T.Ending.Pages(normalized, opts)
	if not endingData then return false end
	local ui = SU.endingUI
	if not ui.panel then return false end
	ui.kind = normalized
	ui.data = endingData
	ui.page = 1
	ui.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshEndingPanel()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseEnding()
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsEndingOpen()
	return SU.endingUI.panel ~= nil and SU.endingUI.panel:IsShown()
end

function Play.RefreshEnding()
	if Play.IsEndingOpen() then SU.refreshEndingPanel() end
end

function Play.NextEndingPage()
	local ui = SU.endingUI
	local d = ui.data
	if type(d) ~= "table" or type(d.pages) ~= "table" then return false end
	if ui.page < #d.pages then
		ui.page = ui.page + 1
		SU.refreshEndingPanel()
		return true
	end
	return false
end

function Play.PrevEndingPage()
	local ui = SU.endingUI
	if ui.page > 1 then
		ui.page = ui.page - 1
		SU.refreshEndingPanel()
		return true
	end
	return false
end

local function showCard(title, desc, resumeLabel, showRestart, resumeEnabled, showContinue)
	local sid = stageInfo()
	local L = SU.OVERLAY_LAYOUT
	overlayTitle:SetText(SU.fitText(title, L.titleWidth, "GameFontNormalLarge"))
	overlayDesc:SetText(desc)
	SU.setHudVisible(false)
	cardResume:SetLabel(resumeLabel)
	cardRestart:SetLabel("Restart Stage " .. sid)
	cardResume:SetEnabled(resumeEnabled ~= false)
	cardRestart:SetEnabled(true)
	SU.setMainCardState("restart", cardRestart, showRestart and true or false)
	if showContinue then
		cardContinue:SetLabel("Resume Run")
	end
	SU.setMainCardState("continue", cardContinue, showContinue and true or false)
	SU.setMainCardState("continueRun", SU.continueRunBtn, false)
	SU.setMainCardState("endingCard", SU.endingUI.cardBtn, false)
	SU.endingUI.availableKind = nil
	if SU.menuBadge and phase == "menu" then
		if sid >= 7 then
			SU.menuBadge:SetText("EXTRA START  -  STAGE 7")
		elseif SU.campaignMenuActive() then
			SU.menuBadge:SetText("CAMPAIGN  -  STAGES 1-6")
		else
			SU.menuBadge:SetText("STAGE SELECT")
		end
	end
	SU.setMainCardState("menuHeader", SU.menuHeader, phase == "menu")
	SU.setMainCardState("menuBadge", SU.menuBadge, phase == "menu")
	SU.setMainCardState("title", overlayTitle, true)
	SU.setMainCardState("desc", overlayDesc, true)
	SU.setMainCardState("resume", cardResume, true)
	SU.setMainCardState("close", cardClose, true)
	SU.setMainCardState("stageLabel", stageSelectLabel, true)
	SU.setMainCardState("stagePrev", stagePrevBtn, true)
	SU.setMainCardState("stageNext", stageNextBtn, true)
	SU.setMainCardState("shotLabel", shotSelectLabel, true)
	SU.setMainCardState("shotPrev", shotPrevBtn, true)
	SU.setMainCardState("shotNext", shotNextBtn, true)
	SU.setMainCardState("diffLabel", diffSelectLabel, true)
	SU.setMainCardState("diffPrev", diffPrevBtn, true)
	SU.setMainCardState("diffNext", diffNextBtn, true)
	SU.setMainCardState("practice", SU.practiceBtn, true)
	SU.setMainCardState("mode", SU.modeBtn, true)
	refreshStageChoice()
	SU.updateHudHigh()
	overlay:Show()
	SU.syncMainCardVisibility()
end

local function refreshFooter()
	if not pauseBtn then return end
	local canPause = phase == "playing" or phase == "paused"
	pauseBtn:SetEnabled(canPause)
	pauseBtn:SetLabel(phase == "paused" and "Resume" or "Pause")
	restartBtn:SetEnabled(sim ~= nil and phase ~= "menu")
	closeBtn:SetEnabled(true)
	if settingsUI.footerBtn then
		settingsUI.footerBtn:SetLabel("Settings")
		settingsUI.footerBtn:SetEnabled(phase ~= "hidden")
	end
	if SU.slotUI.footerBtn then SU.slotUI.footerBtn:SetEnabled(phase ~= "hidden") end
	if SU.musicUI.footerBtn then SU.musicUI.footerBtn:SetEnabled(phase ~= "hidden") end
	if SU.endingUI.footerBtn then SU.endingUI.footerBtn:SetEnabled(phase ~= "hidden") end
	if SU.boardUI.buttons.footer then SU.boardUI.buttons.footer:SetEnabled(phase ~= "hidden") end
	-- Footer status cache (0.36.0): refreshFooter runs every rendered frame;
	-- rebuild the concatenated/format string only when its inputs change.
	local fc = SU.footerCache
	local msgActive = sim and sim.msgActive and true or false
	local replayMode = replayUI.mode
	local needText = fc.phase ~= phase or fc.replayMode ~= replayMode or fc.msgActive ~= msgActive
	local repTicks
	if phase == "playing" then
		if replayMode == "play" then
			repTicks = replayUI.record and (replayUI.record.ticks or 0) or 0
			if fc.repTicks ~= repTicks then needText = true; fc.repTicks = repTicks end
		elseif not msgActive then
			local keys = SU.currentKeys()
			if fc.keyShoot ~= keys.shoot or fc.keyBomb ~= keys.bomb or fc.keyFocus ~= keys.focus then
				needText = true
				fc.keyShoot, fc.keyBomb, fc.keyFocus = keys.shoot, keys.bomb, keys.focus
			end
		end
	elseif phase == "menu" then
		local sid = stageInfo()
		local practice = SU.practiceMenuActive() and true or false
		local campaign = SU.campaignMenuActive() and true or false
		local hasSave = SU.currentSave() ~= nil
		local sl = SU.stageLoad
		local loading = sl and sl.active == true
		local loadStage = loading and sl.stage or 0
		local loadDone = loading and sl.poolDone or 0
		local loadTotal = loading and sl.poolTotal or 0
		if fc.sid ~= sid or fc.practice ~= practice or fc.campaign ~= campaign or fc.hasSave ~= hasSave
			or fc.loading ~= loading or fc.loadStage ~= loadStage
			or fc.loadDone ~= loadDone or fc.loadTotal ~= loadTotal then
			needText = true
			fc.sid, fc.practice, fc.campaign, fc.hasSave = sid, practice, campaign, hasSave
			fc.loading, fc.loadStage, fc.loadDone, fc.loadTotal = loading, loadStage, loadDone, loadTotal
		end
	elseif phase == "gameover" or phase == "clear" then
		local sc = sim and (sim.score or 0) or 0
		local lives = sim and sim.player and (sim.player.lives or 0) or 0
		local bombs = sim and sim.player and (sim.player.bombs or 0) or 0
		local graze = sim and (sim.graze or 0) or 0
		if fc.score ~= sc or fc.lives ~= lives or fc.bombs ~= bombs or fc.graze ~= graze then
			needText = true
			fc.score, fc.lives, fc.bombs, fc.graze = sc, lives, bombs, graze
		end
	end
	if needText or fc.phase == nil then
		local text
		if phase == "playing" then
			if replayMode == "play" then
				text = "Replay playback  -  " .. tostring(repTicks or 0) ..
					" ticks  -  Esc pause"
			elseif msgActive then
				text = "Dialogue  -  press Z or Enter to continue"
			else
				local _, shoot, bomb, focus = SU.keyHelpParts()
				text = "Playing  -  " .. shoot .. " shoot   " .. bomb .. " bomb   " .. focus .. " focus   Esc pause"
			end
		elseif phase == "paused" then
			text = (replayMode == "play" and "Replay paused" or "Paused") .. "  -  keyboard released"
		elseif phase == "gameover" then
			text = "Game over  -  " .. summaryText()
		elseif phase == "clear" then
			if saveState.campaignTransition then
				text = "Campaign stage clear!  -  next stage starting...  -  " .. summaryText()
			else
				text = "Stage clear!  -  " .. summaryText()
			end
		elseif phase == "menu" then
			local sid = fc.sid or stageInfo()
			if fc.loading and fc.loadTotal and fc.loadTotal > 0 then
				local pct = floor(((fc.loadDone or 0) * 100) / fc.loadTotal)
				if pct > 100 then pct = 100 end
				text = "Loading Stage " .. tostring(fc.loadStage or sid) .. "...  " .. pct .. "%"
			elseif SU.campaignMenuActive() then
				text = "Stage " .. sid .. " menu (Campaign)" ..
					(SU.practiceMenuActive() and "  -  Practice" or "") .. "  -  click Start Campaign"
			elseif SU.practiceMenuActive() then
				text = "Stage " .. sid .. " menu (Arcade)  -  Practice  -  click Start Stage " .. sid
			else
				text = "Stage " .. sid .. " menu (Arcade)  -  click Start Stage " .. sid
			end
			if not fc.loading and SU.currentSave() then text = text .. " or Resume Run" end
		elseif phase == "hidden" then
			text = "Closed"
		end
		fc.phase = phase
		fc.replayMode = replayMode
		fc.msgActive = msgActive
		setText(statusText, text or "")
		SU.perf.footerFormats = SU.perf.footerFormats + 1
	else
		SU.perf.footerSkips = SU.perf.footerSkips + 1
	end
	SU.syncFps()
	updateMusic()
end

SU.refreshFooterSafe = function()
	if frame and phase ~= "hidden" then refreshFooter() end
end

local function hideDialogue()
	if SU.dialogueUiShown then
		if SU.dialogueBoxShown then
			SU.dialogueBoxShown = false
			if dialogueBox then dialogueBox:Hide() end
		end
		if SU.dialogueTextShown then
			SU.dialogueTextShown = false
			if dialogueText then dialogueText:Hide() end
		end
		SU.dialogueUiShown = false
	end
	SU.dialogueBoxH = nil
end

-- End replay playback and return to the stage menu with a result summary.
-- Playback never records scores, run saves, replay entries or Extra unlocks.
local function finishReplay(reason)
	if replayUI.mode ~= "play" then return false end
	local rec = replayUI.record
	local verify = replayUI.verify
	local result = { reason = reason or "End of replay", replay = true }
	if sim then
		result.stage = (stageData and stageData.id) or activeStageId
		result.score = sim.score or 0
		result.lives = sim.player and sim.player.lives or 0
		result.bombs = sim.player and sim.player.bombs or 0
		result.power = sim.power or 0
		result.ticks = SU.runTick()
		result.campaign = saveState.campaign == true
		result.timelineTime = sim.timelineTime or 0
		result.rngSeed = sim.rngSeed
		result.playerX = sim.player and sim.player.x
		result.playerY = sim.player and sim.player.y
		result.shotsFired = combat and combat.shotsFired or 0
		result.practice = saveState.practice == true
		result.continues = tonumber(sim.continues) or 0
	end
	local verification = nil
	if verify then
		local reported = tonumber(verify.reportedScore) or 0
		local metaScore = tonumber(verify.replayScore) or 0
		local actual = tonumber(result.score) or 0
		local status
		if reason == "Stopped" then
			status = "unverified"
		elseif actual == reported and metaScore == reported then
			status = "verified"
		else
			status = "score mismatch"
		end
		verification = {
			status = status, reportedScore = reported, replayScore = metaScore,
			actualScore = actual, checksum = verify.checksum,
			board = verify.board, key = verify.key, name = verify.name,
			realm = verify.realm, stage = verify.stage, diff = verify.diff,
			reason = reason, metaOnly = false,
		}
		result.verification = verification
		replayUI.lastVerification = verification
		local ui = SU.boardUI
		if ui then
			if verify.cacheKey then ui.verifyResults[verify.cacheKey] = verification end
			if status == "verified" then
				ui.flash = "Verified: replay score matches reported " .. formatScore(reported)
			elseif status == "score mismatch" then
				ui.flash = "Score mismatch: reported " .. formatScore(reported) ..
					", replay " .. formatScore(actual)
			else
				ui.flash = "Unverified: replay stopped before the end"
			end
		end
	end
	replayUI.lastResult = result
	replayUI.mode = nil
	replayUI.record = nil
	replayUI.player = nil
	replayUI.recorder = nil
	replayUI.committed = true
	replayUI.verify = nil
	saveState.replay = false
	Play.StopCapture()
	accumulator, clearTicks = 0, 0
	saveState.campaignTransition = nil
	hideDialogue()
	sim, combat, visual = nil, nil, nil
	held = {}
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	stopMusicNow()
	phase = "menu"
	local sid, shortName = stageInfo()
	local desc = "Stage " .. sid .. " - " .. shortName .. " replay finished (" .. tostring(reason or "End of replay") .. ").\n"
	if rec then
		desc = desc .. T.Replay.Describe(rec) .. "\n"
		if (tonumber(rec.continues) or 0) > 0 then
			desc = desc .. "\nContinued - score does not count."
		end
	end
	local replayContinues = floor(tonumber(result.continues) or 0)
	local recContinues = floor(tonumber(rec and rec.continues) or 0)
	if recContinues > replayContinues then replayContinues = recContinues end
	if result.score then
		desc = desc .. string.format("\nFinal state: Score %s   Lives %d   Bombs %d   Tick %d",
			formatScore(result.score), result.lives or 0, result.bombs or 0, result.ticks or 0)
	end
	if replayContinues > 0 then
		desc = desc .. "\nContinues used: " .. replayContinues
	end
	if verification then
		if verification.status == "verified" then
			desc = desc .. "\n\nVerification: VERIFIED - replay final score matches reported " ..
				formatScore(verification.reportedScore) .. "."
		elseif verification.status == "score mismatch" then
			desc = desc .. "\n\nVerification: SCORE MISMATCH - reported " ..
				formatScore(verification.reportedScore) .. ", replay final score " ..
				formatScore(verification.actualScore) .. "."
			if verification.replayScore ~= verification.actualScore then
				desc = desc .. " (replay meta " .. formatScore(verification.replayScore) .. ")"
			end
		else
			desc = desc .. "\n\nVerification: UNVERIFIED - playback stopped before the end."
		end
	end
	desc = desc .. "\n\n" .. menuDescription(sid, shortName)
	showCard("REPLAY FINISHED", desc, SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
	if SU.boardUI.panel then SU.refreshBoardPanel() end
	refreshStageLabels()
	refreshFooter()
	Play.Render()
	return true
end

function Play.Pause(reason, saveReason)
	if phase ~= "playing" then return end
	SU.captureProgress(type(saveReason) == "string" and saveReason or "pause")
	phase = "paused"
	Play.StopCapture()
	accumulator = 0
	local sid = stageInfo()
	local practice = saveState.practice == true
	local isReplay = saveState.replay == true
	local continued = SU.runContinued()
	local campaign = saveState.campaign == true
	showCard(isReplay and "REPLAY PAUSED" or "PAUSED",
		"Stage " .. sid .. (practice and " (Practice)" or "") .. (campaign and " (Campaign)" or "") ..
		(isReplay and " (Replay)" or "") .. (continued and " (Continued)" or "") ..
		"  -  " .. difficultyName(sid) .. "  -  " .. shotName() .. "\n\n" .. summaryText() .. "\n\n" ..
		(isReplay and "Replay playback is paused." or (reason == "interrupted" and "Paused automatically after a frame hitch." or "The keyboard is released while paused.")),
		"Resume", true, true)
	refreshFooter()
end

local function onGameOver()
	if saveState.replay then finishReplay("Game over") return end
	phase = "gameover"
	local practice = saveState.practice == true
	local campaign = saveState.campaign == true
	local continued = (tonumber(sim and sim.continues) or 0) > 0
	saveState.continued = continued
	-- Continue is only available on practice runs (including campaign+practice,
	-- which stays practice/unranked) and never during replay playback; all
	-- non-practice Arcade/Campaign game overs are final. The live practice
	-- toggle, the run's practice flag and the sim practice state must all agree.
	local canContinue = practice and SU.practiceSetting() == true
		and sim and sim.practice == true and not SU.isReplayActive()
	local db = rawget(_G, "FlightpathTouhouDB")
	-- Snapshot the score/replay/leaderboard tables so choosing Continue can
	-- roll back a provisional game-over finalize cleanly (no high score,
	-- pscr, replay or broadcast from a continued run remains).
	if canContinue and T.CopyPlain and type(db) == "table" and type(db.play) == "table" then
		saveState.gameOverRollback = {
			scores = db.play.scores and T.CopyPlain(db.play.scores) or nil,
			replays = db.play.replays and T.CopyPlain(db.play.replays) or nil,
			leaderboard = db.play.leaderboard and T.CopyPlain(db.play.leaderboard) or nil,
			highScore = sim and sim.highScore or nil,
		}
	else
		saveState.gameOverRollback = nil
	end
	if T.Save and not practice then T.Save.Clear(db) end
	Play.StopCapture()
	accumulator = 0
	hideDialogue()
	SU.commitReplay("gameover")
	local scoreResult
	if continued then
		saveState.recorded = true
		scoreResult = SU.disqualifiedScoreResult()
		saveState.lastScoreResult = scoreResult
	else
		scoreResult = SU.recordRun(canContinue and { deferBroadcast = true } or nil)
	end
	local sid = stageInfo()
	local desc = string.format("Stage %d%s%s%s  -  %s  -  %s\n\n%s\n\nThe boss wins this time. Try again?",
		sid, practice and " (Practice)" or "", campaign and " (Campaign)" or "",
		continued and " (Continued)" or "",
		difficultyName(sid), shotName(), summaryText())
	desc = desc .. SU.scoreResultLines(scoreResult)
	showCard("GAME OVER", desc, "Try Again", false, true)
	if SU.continueRunBtn then
		if canContinue then
			SU.continueRunBtn:SetLabel("Continue (3 lives)")
			SU.setMainCardState("continueRun", SU.continueRunBtn, true)
		else
			SU.setMainCardState("continueRun", SU.continueRunBtn, false)
		end
	end
	refreshFooter()
end

-- Continue from the Game Over card: revive in place with 3 lives, keep the
-- run's score/power/position/RNG, roll back provisional game-over score/replay
-- records, clear the run save and mark the run continued/disqualified.
function Play.Continue()
	if phase ~= "gameover" or not sim or not combat or replayUI.mode == "play" then return false end
	-- Continue is a practice-only feature: enforce the live run's practice
	-- flag, the recorded run flag, the sim practice state, the current practice
	-- toggle (in case it was turned off mid-gameover) and refuse replay
	-- playback. Any refusal leaves the finalized card and all state untouched.
	if saveState.replay == true or SU.isReplayActive() then return false end
	if saveState.practice ~= true then return false end
	if sim.practice ~= true then return false end
	if SU.practiceSetting() ~= true then return false end
	if not sim.player or not sim.player.gameOver then return false end
	if not (combat.continueRun) then return false end
	-- Re-check the practice toggle at the moment of revive before mutating
	-- any rollback/save state.
	if SU.practiceSetting() ~= true or sim.practice ~= true or saveState.practice ~= true then
		return false
	end
	local db = rawget(_G, "FlightpathTouhouDB")
	local rb = saveState.gameOverRollback
	saveState.gameOverRollback = nil
	saveState.pendingBroadcast = nil
	if rb then
		if rb.scores and type(db) == "table" and type(db.play) == "table" then
			db.play.scores = rb.scores
			if T.Scores and T.Scores.Ensure then T.Scores.Ensure(db) end
		end
		if rb.replays and type(db) == "table" and type(db.play) == "table" then
			db.play.replays = rb.replays
			if T.Replay and T.Replay.Ensure then T.Replay.Ensure(db) end
		end
		if rb.leaderboard and type(db) == "table" and type(db.play) == "table" then
			db.play.leaderboard = rb.leaderboard
			if T.Leaderboard and T.Leaderboard.Ensure then T.Leaderboard.Ensure(db) end
		end
		if rb.highScore ~= nil and sim then sim.highScore = rb.highScore end
	end
	if T.Save and saveState.practice ~= true then T.Save.Clear(db) end
	if not combat:continueRun({ practice = true }) then return false end
	if replayUI.mode == "record" and replayUI.recorder then
		replayUI.committed = false
		replayUI.lastResult = nil
		replayUI.recorder.continues = sim.continues or 0
	end
	saveState.recorded = false
	saveState.lastScoreResult = nil
	saveState.gameOverRollback = nil
	saveState.continued = true
	phase = "playing"
	accumulator, clearTicks = 0, 0
	overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		phase = "paused"
		showCard("PAUSED", "Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		refreshFooter()
		return true
	end
	SU.setHudVisible(true)
	refreshStageLabels()
	refreshFooter()
	Play.Render()
	return true
end

function Play.IsContinued()
	return SU.runContinued()
end

function Play.GetContinueCount()
	return floor(tonumber(sim and sim.continues) or 0)
end

local function onStageClear()
	if saveState.replay then finishReplay("Stage clear") return end
	phase = "clear"
	local practice = saveState.practice == true
	local campaign = saveState.campaign == true
	local continued = (tonumber(sim and sim.continues) or 0) > 0
	saveState.continued = continued or saveState.continued == true
	saveState.pendingBroadcast = nil
	Play.StopCapture()
	accumulator = 0
	clearTicks = 0
	hideDialogue()
	if sim and sim.stageResultsFinished == 1 then sim:applyStageResultsBonus() end
	local sid, shortName = stageInfo()
	-- Campaign intermediate stage clear: show a brief next-stage transition
	-- without returning to the menu and carry run state to the next stage.
	if campaign and sid < 6 then
		local carry = SU.captureCampaignCarry()
		local nextStage = sid + 1
		local nextSeed = SU.nextCampaignSeed(saveState.seed)
		local nextName = "Stage " .. tostring(nextStage)
		local d = data or ensureData()
		if d and type(d.stages) == "table" and d.stages[nextStage] and d.stages[nextStage].std then
			local raw = tostring(d.stages[nextStage].std.stageName or nextName)
			nextName = T.StageDisplayName and T.StageDisplayName(nextStage, raw) or raw
		end
		if T.Save and not practice and continued then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
		if continued then saveState.continued = true end
		local midResult = nil
		if practice and not continued and T.Scores and T.Scores.RecordRun then
			-- Campaign+practice updates the local stage practice best for
			-- every stage cleared, without inserting into either high-score
			-- table, unlocking anything or broadcasting.
			midResult = T.Scores.RecordRun({
				shot = shotName(activeCharacter, activeShotType),
				difficulty = SU.diffKeyFor(sid),
				stage = sid,
				score = sim.score or 0,
				practice = true,
				campaign = false,
				name = T.Scores.GetPlayerName(),
			})
		end
		saveState.campaignTransition = {
			nextStage = nextStage,
			timer = SU.CAMPAIGN_TRANSITION_SECONDS,
			carry = carry,
			seed = nextSeed,
		}
		local marks = (practice and " (Practice)" or "") .. (continued and " (Continued)" or "")
		local desc = string.format("Campaign Stage %d (%s) cleared on %s (%s)!%s\n\n%s\n\nNext: Stage %d - %s\nCampaign continues automatically in %.0f seconds (or click Next Stage).",
			sid, shortName, difficultyName(sid), shotName(), marks,
			summaryText(), nextStage, nextName, SU.CAMPAIGN_TRANSITION_SECONDS)
		if practice then
			desc = desc .. "\n\nPractice ON - unranked run; no saved run was changed and Extra is not unlocked."
		end
		if midResult then desc = desc .. SU.scoreResultLines(midResult) end
		if continued then desc = desc .. "\n\nContinued - score does not count." end
		local title = practice and ("CAMPAIGN STAGE " .. sid .. " PRACTICE CLEAR") or ("CAMPAIGN STAGE " .. sid .. " CLEAR")
		showCard(title, desc, "Next Stage", false, true)
		refreshFooter()
		return
	end
	if T.Save and not practice then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
	local justUnlocked = false
	if not practice and not continued and sid == 6 and not SU.extraUnlocked() then
		local diff = selectedDifficultyFor(sid)
		if diff == 1 or diff == 2 or diff == 3 then
			if T.Settings and T.Settings.SetExtraUnlocked then T.Settings.SetExtraUnlocked(true) end
			justUnlocked = true
		end
	end
	SU.commitReplay("clear")
	local scoreResult = SU.recordRun()
	-- Endings unlock after non-practice, non-continued clears of Stage 6 and Stage 7/Extra.
	local endingKind = nil
	if not practice and not continued and sid >= 6 then
		endingKind = (sid >= 7) and "extra" or "stage6"
		if T.Settings and T.Settings.UnlockEnding then T.Settings.UnlockEnding(endingKind) end
	end
	local title
	if campaign then
		if practice then
			title = sid >= 6 and "CAMPAIGN PRACTICE CLEAR" or ("CAMPAIGN STAGE " .. sid .. " PRACTICE CLEAR")
		else
			title = sid >= 6 and "CAMPAIGN CLEAR" or ("CAMPAIGN STAGE " .. sid .. " CLEAR")
		end
	else
		title = practice and ("STAGE " .. sid .. " PRACTICE CLEAR") or ("STAGE " .. sid .. " CLEAR")
	end
	local marks = (practice and " (Practice)" or "") .. (continued and " (Continued)" or "")
	local desc = string.format("%s%s cleared on %s (%s)!%s\n\n%s\n\nSpell cards seen: %d   Enemies defeated: %d",
		campaign and "Campaign complete - " or "",
		shortName, difficultyName(sid), shotName(), marks,
		summaryText(), sim.spellcardCount or 0, (combat and combat.enemiesKilled) or 0)
	if practice then
		desc = desc .. "\n\nPractice run - no saved run was changed and Extra is not unlocked."
	elseif justUnlocked then
		desc = desc .. "\n\nExtra stage unlocked! Stage 7 (Extra) is now available."
	end
	if endingKind then
		desc = desc .. "\n\nEnding unlocked: click View Ending (or /fpttouhou ending " .. endingKind .. ")."
	end
	desc = desc .. SU.scoreResultLines(scoreResult)
	showCard(title, desc, "Play Again", false, true)
	if endingKind and SU.endingUI.cardBtn then
		SU.endingUI.availableKind = endingKind
		SU.setMainCardState("endingCard", SU.endingUI.cardBtn, true)
	end
	refreshFooter()
end

SU.captureProgress = function(reason)
	if not sim or not combat then return nil end
	if saveState.practice or saveState.replay then return nil end
	if saveState.continued or (tonumber(sim.continues) or 0) > 0 then return nil end
	if not (T.Save and T.Save.Capture) then return nil end
	refreshStageData()
	local snapshot = T.Save.Capture(sim, {
		stage = (stageData and stageData.id) or activeStageId,
		difficulty = activeDifficulty,
		character = activeCharacter,
		shot = activeShotType,
		seed = saveState.seed,
		campaign = saveState.campaign == true,
		reason = reason or "checkpoint",
	})
	if snapshot then
		local db = rawget(_G, "FlightpathTouhouDB")
		if type(db) == "table" then
			if type(db.play) ~= "table" then db.play = {} end
			if T.Save and T.Save.Write then
				T.Save.Write(db, snapshot)
			else
				db.play.save = snapshot
			end
		end
	end
	return snapshot
end

function Play.CaptureProgress(reason)
	return SU.captureProgress(reason)
end

-- Finalize the live replay recorder into FlightpathTouhouDB.play.replays.
SU.commitReplay = function(reason)
	if not (T.Replay and replayUI.mode == "record" and replayUI.recorder and sim) then return nil end
	if replayUI.committed then return replayUI.lastResult end
	local ticks = saveState.campaign and SU.runTick() or (sim.tick or 0)
	if ticks <= 0 then return nil end
	local rec = T.Replay.Finish(replayUI.recorder, ticks, {
		score = sim.score or 0,
		continues = sim.continues or 0,
		reason = reason or "unknown",
		stageExists = SU.saveStageExists,
	})
	if not rec then return nil end
	local db = rawget(_G, "FlightpathTouhouDB")
	T.Replay.Add(db, rec, SU.saveStageExists)
	replayUI.committed = true
	replayUI.lastResult = rec
	return rec
end

local function newSimulation(opts)
	opts = opts or {}
	local now = type(time) == "function" and (time() or 0) or 0
	refreshStageData()
	local sid = stageData.id or activeStageId
	local isReplay = opts.replay == true
	local isCampaign
	if opts.campaign ~= nil then
		isCampaign = opts.campaign and true or false
	elseif isReplay and opts.replayRecord then
		isCampaign = opts.replayRecord.campaign == true
	elseif opts.restore ~= nil then
		isCampaign = opts.restore.campaign == true
	else
		isCampaign = SU.campaignMenuActive()
	end
	local isPractice
	if opts.practice ~= nil then
		isPractice = opts.practice and true or false
	elseif isReplay and opts.replayRecord then
		isPractice = opts.replayRecord.practice == true
	else
		isPractice = SU.practiceMenuActive()
	end
	saveState.practice = isPractice
	saveState.replay = isReplay
	saveState.campaign = isCampaign
	-- Source practice-start power quirk (GameManager::RegisterChain): stage 2
	-- starts at 64 power, stage 3+ at 128 (stage 1 at 0). Campaign carries
	-- power from clear to clear (fresh campaign Stage 1 starts at 0).
	local startPower = (sid == 2) and 64 or ((sid >= 3) and 128 or 0)
	local restored = opts.restore
	local carry = opts.carry
	local seed = opts.seed
	if seed == nil then seed = floor(now) % 65536 end
	seed = floor(seed) % 65536
	local power
	if carry then
		power = clamp(floor(carry.power or 0), 0, Combat.MAX_POWER)
	elseif restored then
		power = clamp(floor(restored.power or 0), 0, Combat.MAX_POWER)
	else
		power = startPower
	end
	local lives = 3
	local bombs = 3
	if carry then
		lives = floor(carry.lives or 3)
		bombs = floor(carry.bombs or 3)
	elseif restored then
		lives = floor(restored.lives or 3)
		bombs = floor(restored.bombs or 3)
	end
	if lives < 1 then lives = 1 end
	if bombs < 0 then bombs = 0 end
	local startScore = 0
	if carry then startScore = floor(tonumber(carry.score) or 0)
	elseif restored then startScore = floor(restored.score or 0) end
	sim = Sim.New(stageData.ecl, {
		difficulty = selectedDifficultyFor(sid), seed = seed, autoAdvanceDialogue = false,
		stageId = sid, dialogue = stageData.dialogue,
		playerX = Combat.PLAYER_START_X, playerY = Combat.PLAYER_START_Y,
		anmFiles = stageData.anmFiles,
		playerPower = power,
		character = activeCharacter, shotType = activeShotType,
		practice = isPractice, replay = isReplay,
	})
	if T.Scores then
		if isCampaign and not isPractice then
			local baseHigh = T.Scores.HighScoreForRun(shotName(activeCharacter, activeShotType), SU.diffKeyFor(sid), sid, false, true) or 0
			local carryHigh = carry and floor(tonumber(carry.highScore) or 0) or 0
			sim.highScore = math.max(baseHigh, carryHigh)
		else
			sim.highScore = T.Scores.HighScoreForRun(shotName(activeCharacter, activeShotType), SU.diffKeyFor(sid), sid, isPractice) or 0
		end
	end
	combat = Combat.Attach(sim, {
		lives = lives, bombs = bombs, character = activeCharacter, shotType = activeShotType,
		score = startScore, power = power,
	})
	if carry then
		sim.score = startScore
		sim.guiScore = floor(tonumber(carry.guiScore) or startScore)
		sim.graze = floor(tonumber(carry.graze) or 0)
		combat.grazes = sim.graze
		sim.itemsCollected = floor(tonumber(carry.itemsCollected) or 0)
		if carry.pointItems ~= nil then sim.pointItems = floor(tonumber(carry.pointItems) or 0) end
		if carry.livesEarned ~= nil then sim.livesEarned = floor(tonumber(carry.livesEarned) or 0) end
		if carry.nextScoreIncrement ~= nil then sim.nextScoreIncrement = floor(tonumber(carry.nextScoreIncrement) or 0) end
		sim.power = power
		sim.playerPower = power
		sim.continues = floor(tonumber(carry.continues) or 0)
		if not isPractice and carry.highScore and sim.highScore < floor(carry.highScore) then sim.highScore = floor(carry.highScore) end
	end
	if restored then
		if type(restored.state) ~= "table" or not (T.Checkpoint and T.Checkpoint.Restore) then
			sim, combat = nil, nil
			return false
		end
		local ok, applied = pcall(T.Checkpoint.Restore, sim, combat, restored.state)
		if not (ok and applied == true) then
			sim, combat = nil, nil
			return false
		end
		if restored.continues ~= nil and (tonumber(restored.continues) or 0) > (tonumber(sim.continues) or 0) then
			sim.continues = floor(tonumber(restored.continues) or 0)
		end
	end
	if isCampaign and not isPractice and (tonumber(sim.continues) or 0) > 0 then
		-- A continued ranked Campaign run/state is never accepted; practice
		-- campaign runs may continue (unranked).
		sim, combat = nil, nil
		return false
	end
	-- Keep the live run's practice/replay flags authoritative after restore.
	sim.practice = isPractice and true or false
	sim.replayPlayback = isReplay and true or false
	sim.input = {}
	saveState.seed = seed
	saveState.recorded = false
	saveState.lastScoreResult = nil
	saveState.gameOverRollback = nil
	saveState.pendingBroadcast = nil
	saveState.continued = (tonumber(sim.continues) or 0) > 0
	if isCampaign then
		if opts.keepReplay then
			-- Preserve the campaign's global tick across stage transitions.
			if saveState.campaignTick == nil then saveState.campaignTick = 0 end
		elseif restored then
			saveState.campaignTick = floor(tonumber(sim.tick) or 0)
		else
			saveState.campaignTick = 0
		end
	else
		saveState.campaignTick = 0
	end
	if not opts.keepReplay then
		saveState.campaignTransition = nil
		saveState.campaignStageIndex = 1
	end
	visual = nil
	lastRenderStats = {}
	accumulator, clearTicks = 0, 0
	saveState.checkpointTimer = 0
	if T.Replay then
		if isReplay and opts.replayRecord then
			local rec = opts.replayRecord
			if not opts.keepReplay then
				replayUI.mode = "play"
				replayUI.record = rec
				replayUI.player = T.Replay.NewPlayer(rec)
				replayUI.recorder = nil
				replayUI.committed = true
				replayUI.verify = opts.verify
				saveState.campaignStageIndex = 1
			end
		elseif opts.keepReplay then
			-- Keep the live recorder / playback cursor across campaign stages.
		else
			local restoreMeta = nil
			if restored then
				restoreMeta = {
					score = floor(restored.score or 0),
					lives = floor(restored.lives or 3),
					bombs = floor(restored.bombs or 3),
					power = floor(restored.power or 0),
				}
				if type(restored.state) == "table" then
					restoreMeta.state = T.CopyPlain(restored.state)
				end
			end
			replayUI.mode = "record"
			replayUI.record = nil
			replayUI.player = nil
			replayUI.committed = false
			replayUI.verify = nil
			replayUI.recorder = T.Replay.NewRecorder({
				stage = sid,
				difficulty = sim.difficulty or selectedDifficultyFor(sid),
				character = activeCharacter,
				shot = activeShotType,
				seed = seed,
				practice = isPractice,
				campaign = isCampaign,
				seeds = isCampaign and { seed } or nil,
				continues = sim.continues or 0,
				restore = restoreMeta,
			})
		end
	else
		replayUI.mode = nil
		replayUI.recorder = nil
		replayUI.player = nil
		replayUI.record = nil
		replayUI.verify = nil
	end
	return true
end

-- Snapshot the carried campaign state from the current stage.
SU.captureCampaignCarry = function()
	if not sim or not combat then return {} end
	local pl = sim.player or {}
	return {
		lives = floor(tonumber(pl.lives) or 3),
		bombs = floor(tonumber(pl.bombs) or 3),
		power = floor(tonumber(sim.power) or 0),
		score = floor(tonumber(sim.score) or 0),
		guiScore = floor(tonumber(sim.guiScore) or tonumber(sim.score) or 0),
		graze = floor(tonumber(sim.graze) or 0),
		itemsCollected = floor(tonumber(sim.itemsCollected) or 0),
		pointItems = floor(tonumber(sim.pointItems) or 0),
		livesEarned = floor(tonumber(sim.livesEarned) or 0),
		nextScoreIncrement = floor(tonumber(sim.nextScoreIncrement) or 0),
		highScore = floor(tonumber(sim.highScore) or 0),
		continues = floor(tonumber(sim.continues) or 0),
	}
end

-- Advance from the campaign stage-clear transition to the next stage (live).
SU.advanceCampaignStage = function()
	local tr = saveState.campaignTransition
	if type(tr) ~= "table" then return false end
	saveState.campaignTransition = nil
	local nextStage = tr.nextStage
	activeStageId = nextStage
	persistSelection("stage", nextStage)
	refreshStageData()
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	local ok = newSimulation({ campaign = true, carry = tr.carry, seed = tr.seed, keepReplay = true,
		practice = saveState.practice == true })
	if not ok then
		sim, combat = nil, nil
		return false
	end
	if replayUI.mode == "record" and replayUI.recorder and replayUI.recorder.campaign then
		local seeds = replayUI.recorder.seeds
		if type(seeds) ~= "table" then seeds = {}; replayUI.recorder.seeds = seeds end
		seeds[#seeds + 1] = tr.seed
	end
	SU.captureProgress("start")
	phase = "playing"
	overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		phase = "paused"
		showCard("PAUSED", "Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		refreshFooter()
		return true
	end
	SU.setHudVisible(true)
	refreshStageLabels()
	refreshFooter()
	Play.Render()
	return true
end

-- Campaign replay playback: advance to the next recorded stage with carried
-- state, keeping the replay input cursor and global tick.
SU.replayCampaignNextStage = function()
	local rec = replayUI.record
	if not rec or rec.campaign ~= true or type(rec.seeds) ~= "table" then return false end
	local nextIndex = (saveState.campaignStageIndex or 1) + 1
	if nextIndex > #rec.seeds then return false end
	local carry = SU.captureCampaignCarry()
	local nextStage = ((stageData and stageData.id) or activeStageId) + 1
	if nextStage > 6 then return false end
	local seed = rec.seeds[nextIndex]
	activeStageId = nextStage
	refreshStageData()
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	local ok = newSimulation({
		campaign = true, carry = carry, seed = seed,
		practice = rec.practice == true,
		replay = true, replayRecord = rec, keepReplay = true,
	})
	if not ok then return false end
	saveState.campaignStageIndex = nextIndex
	refreshStageLabels()
	Play.Render()
	return true
end

function Play.Restart()
	if not buildUI() then return end
	SU.flushPendingBroadcast()
	SU.abandonVerification("unverified")
	SU.flushStageLoad()
	local sw = SU.stageSwitchBegin()
	if SU.campaignSetting and SU.campaignSetting() and SU.campaignAllowedFor(1) and activeStageId ~= 1 then
		activeStageId = 1
		persistSelection("stage", 1)
	end
	saveState.campaignTransition = nil
	refreshStageData()
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	newSimulation()
	refreshStageLabels()
	SU.captureProgress("start")
	phase = "playing"
	overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		phase = "paused"
		showCard("PAUSED", "Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		refreshFooter()
		SU.stageSwitchEnd("start", activeStageId, sw)
		return
	end
	refreshFooter()
	Play.Render()
	SU.stageSwitchEnd("start", activeStageId, sw)
end

function Play.ResumeSavedRun()
	if not buildUI() then return false end
	SU.flushPendingBroadcast()
	SU.flushStageLoad()
	local save = SU.currentSave()
	if not save then return false end
	if not SU.stageAllowed(save.stage) then return false end
	if T.Settings and T.Settings.SetCampaign then T.Settings.SetCampaign(save.campaign == true) end
	-- Practice runs never write run saves, so resuming a save always turns
	-- the independent practice toggle off.
	if T.Settings and T.Settings.SetPractice then T.Settings.SetPractice(false) end
	activeStageId = save.stage
	activeDifficulty = save.difficulty
	activeCharacter = save.character
	activeShotType = save.shot
	persistSelection("stage", activeStageId)
	persistSelection("difficulty", activeDifficulty)
	persistSelection("character", activeCharacter)
	persistSelection("shot", activeShotType)
	refreshStageData()
	if not stageData then
		if T.Save then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
		return false
	end
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	if not newSimulation({ seed = save.seed, restore = save, practice = false, campaign = save.campaign == true }) then
		if T.Save then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
		return false
	end
	refreshStageLabels()
	SU.captureProgress("resume")
	phase = "playing"
	overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		phase = "paused"
		showCard("PAUSED", "Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		refreshFooter()
		return true
	end
	refreshFooter()
	Play.Render()
	return true
end

function Play.GetSavedRun()
	return SU.currentSave()
end

function Play.DescribeSave(save)
	local db = rawget(_G, "FlightpathTouhouDB")
	local summary = T.Save and T.Save.SlotSummary and T.Save.SlotSummary(db) or { name = "Slot 1" }
	if not save then save = SU.currentSave() end
	if not save then return "No saved run (slot: " .. tostring(summary.name) .. ")." end
	return "[" .. tostring(summary.name) .. "] " .. SU.saveSummaryLine(save)
end

function Play.SummarizeSave(save)
	if not save then return "empty" end
	return SU.saveSummaryLine(save)
end

function Play.DescribeSaveSlot(slot)
	if type(slot) ~= "table" then return "No save slot." end
	if not slot.save then return "Empty slot (no saved run)" end
	return SU.saveSummaryLine(slot.save)
end

function Play.ListSaveSlots()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.ListSlots) then return {} end
	return T.Save.ListSlots(db, SU.saveStageExists)
end

function Play.GetSaveSlot(index)
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.GetSlot) then return nil end
	return T.Save.GetSlot(db, index, SU.saveStageExists)
end

function Play.GetActiveSaveSlot()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.ActiveSlot) then return nil end
	return T.Save.ActiveSlot(db, SU.saveStageExists)
end

-- Drop an in-memory run/card when switching, creating or deleting slots.
-- saveFirst captures the current paused run into the old active slot before
-- abandoning it (unless the active slot itself is being deleted/cleared).
SU.abandonRunForSlotChange = function(saveFirst)
	if phase == "hidden" or phase == "menu" then return false end
	if sim and (phase == "playing" or phase == "paused") then
		if saveFirst then
			if phase == "playing" then
				Play.Pause("paused")
			else
				SU.captureProgress("pause")
			end
		end
		if replayUI.mode == "record" then SU.commitReplay("closed") end
	end
	Play.StopCapture()
	hideDialogue()
	SU.abandonVerification("unverified")
	SU.flushPendingBroadcast()
	sim, combat, visual = nil, nil, nil
	held = {}
	accumulator, clearTicks = 0, 0
	replayUI.mode = nil
	replayUI.recorder = nil
	replayUI.player = nil
	replayUI.record = nil
	replayUI.committed = false
	replayUI.verify = nil
	saveState.replay = false
	phase = "menu"
	return true
end

SU.refreshMenuAfterSlotChange = function()
	if frame and overlay and phase == "menu" then
		refreshStageData()
		local sid, shortName = stageInfo()
		overlay:Show()
		showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
			menuDescription(sid, shortName), SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
		refreshStageLabels()
	end
	if SU.slotUI.panel and SU.slotUI.panel:IsShown() then SU.refreshSlotPanel() end
	SU.refreshFooterSafe()
end

function Play.CreateSaveSlot(name)
	if not (T.Save and T.Save.CreateSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	SU.abandonRunForSlotChange(true)
	local info, err = T.Save.CreateSlot(db, name, SU.saveStageExists)
	if not info then return nil, err end
	SU.slotUI.index = info.index
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.SelectSaveSlot(index)
	if not (T.Save and T.Save.SelectSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if target.active then
		SU.slotUI.index = n
		SU.refreshSlotPanel()
		return target, false
	end
	SU.abandonRunForSlotChange(true)
	local info, changed = T.Save.SelectSlot(db, n, SU.saveStageExists)
	if not info then return nil, changed end
	SU.slotUI.index = n
	SU.refreshMenuAfterSlotChange()
	return info, true
end

function Play.DeleteSaveSlot(index)
	if not (T.Save and T.Save.DeleteSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if #list <= 1 then return nil, "cannot delete the last save slot" end
	if target.active then SU.abandonRunForSlotChange(false) end
	local removed, err = T.Save.DeleteSlot(db, n, SU.saveStageExists)
	if not removed then return nil, err end
	local newList = T.Save.ListSlots(db, SU.saveStageExists)
	local oldSel = SU.slotUI.index
	local newSel = oldSel
	if n < oldSel then newSel = oldSel - 1
	elseif n == oldSel then newSel = n end
	if newSel > #newList then newSel = #newList end
	if newSel < 1 then newSel = 1 end
	SU.slotUI.index = newSel
	SU.refreshMenuAfterSlotChange()
	return removed
end

function Play.ClearSaveSlot(index)
	if not (T.Save and T.Save.ClearSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if target.active then SU.abandonRunForSlotChange(false) end
	T.Save.ClearSlot(db, n, SU.saveStageExists)
	SU.slotUI.index = n
	local info = T.Save.GetSlot(db, n, SU.saveStageExists)
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.RenameSaveSlot(index, name)
	if not (T.Save and T.Save.RenameSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local info, err = T.Save.RenameSlot(db, index, name, SU.saveStageExists)
	if not info then return nil, err end
	SU.slotUI.index = info.index
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.OpenSaveSlots()
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	if not SU.slotUI.panel then return false end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = {}
	if T.Save and T.Save.ListSlots then
		list = T.Save.ListSlots(db, SU.saveStageExists)
	end
	for i = 1, #list do
		if list[i].active then SU.slotUI.index = i; break end
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	SU.refreshSlotPanel()
	SU.slotUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseSaveSlots()
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsSaveSlotsOpen()
	return SU.slotUI.panel ~= nil and SU.slotUI.panel:IsShown()
end

function Play.RefreshSaveSlots()
	if Play.IsSaveSlotsOpen() then SU.refreshSlotPanel() end
end

function Play.ToggleSaveSlots()
	if Play.IsSaveSlotsOpen() then return Play.CloseSaveSlots() end
	return Play.OpenSaveSlots()
end

-- Start deterministic replay playback from a validated plain-data record.
-- Playback does not write run saves, high scores, replay entries or Extra
-- unlocks; it only reproduces the recorded inputs and stage selection.
function Play.StartReplay(record, opts)
	opts = opts or {}
	if not buildUI() then return false end
	SU.flushPendingBroadcast()
	SU.flushStageLoad()
	if not (T.Replay and T.Replay.Validate) then return false end
	local rec = T.Replay.Validate(record, SU.saveStageExists)
	if not rec then return false end
	if not SU.stageAllowed(rec.stage) then return false end
	if T.Settings and T.Settings.SetCampaign then T.Settings.SetCampaign(rec.campaign == true) end
	-- Playback restores the replay's independent practice flag (a
	-- campaign+practice replay plays back marked practice/unranked).
	if T.Settings and T.Settings.SetPractice then T.Settings.SetPractice(rec.practice == true) end
	activeStageId = rec.stage
	activeDifficulty = (rec.stage >= 7) and 4 or rec.difficulty
	activeCharacter = rec.character
	activeShotType = rec.shot
	persistSelection("stage", activeStageId)
	persistSelection("difficulty", rec.difficulty)
	persistSelection("character", activeCharacter)
	persistSelection("shot", activeShotType)
	refreshStageData()
	if not stageData then return false end
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	if not newSimulation({ seed = rec.campaign and rec.seeds and rec.seeds[1] or rec.seed,
		restore = rec.restore, practice = rec.practice, campaign = rec.campaign == true,
		replay = true, replayRecord = rec, verify = opts.verify }) then
		return false
	end
	refreshStageLabels()
	phase = "playing"
	if frame then frame:Show() end
	if T.Settings and T.Settings.LowGraphicsWindowOpened then
		T.Settings.LowGraphicsWindowOpened()
	elseif T.Settings and T.Settings.SyncLowGraphics then T.Settings.SyncLowGraphics(true) end
	overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		phase = "paused"
		showCard("REPLAY PAUSED", "Could not capture the keyboard.\n\nClick Resume to start replay playback.", "Resume", true, true)
		refreshFooter()
		return true
	end
	refreshFooter()
	Play.Render()
	return true
end

function Play.StopReplay()
	if replayUI.mode == "play" then return finishReplay("Stopped") end
	return false
end

function Play.IsReplay()
	return replayUI.mode == "play"
end

function Play.IsRecordingReplay()
	return replayUI.mode == "record"
end

function Play.GetLastReplay()
	if not T.Replay then return nil end
	return T.Replay.GetLatest(rawget(_G, "FlightpathTouhouDB"))
end

function Play.DescribeReplay(record)
	if not T.Replay then return "No replay." end
	record = record or Play.GetLastReplay()
	if not record then return "No replay." end
	return T.Replay.Describe(record)
end

function Play.Resume()
	if phase == "clear" and saveState.campaignTransition then
		return SU.advanceCampaignStage()
	end
	if phase == "hidden" or phase == "menu" then
		Play.Restart()
		return
	end
	if phase == "paused" and sim then
		phase = "playing"
		overlay:Hide()
		if settingsUI.panel then settingsUI.panel:Hide() end
		if replayUI.panel then replayUI.panel:Hide() end
		if SU.slotUI.panel then SU.slotUI.panel:Hide() end
		if SU.musicUI.panel then SU.musicUI.panel:Hide() end
		if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
		if not Play.StartCapture() then
			phase = "paused"
			showCard(replayUI.mode == "play" and "REPLAY PAUSED" or "PAUSED",
				"Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		else
			SU.setHudVisible(true)
		end
		refreshFooter()
	end
end

function Play.Open()
	if not buildUI() then
		T.Print("Data pack is not loaded. Build/install FlightpathTouhou_Data first.")
		return false
	end
	-- Reopening before or after the delayed GC cancels any pending timer and
	-- rebuilds data/pools/warm textures/caches if they were released.
	SU.cancelGC()
	SU.flushStageLoad()
	SU.flushPendingBroadcast()
	Play.RefreshLayoutScale()
	refreshStageData()
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	if phase == "hidden" then
		phase = "menu"
		Play.StopCapture()
		if settingsUI.panel then settingsUI.panel:Hide() end
		if replayUI.panel then replayUI.panel:Hide() end
		if SU.slotUI.panel then SU.slotUI.panel:Hide() end
		if SU.musicUI.panel then SU.musicUI.panel:Hide() end
		if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
		SU.musicUI.playing = false
		SU.musicUI.currentPath = nil
		SU.endingUI.availableKind = nil
		hideDialogue()
		local sid, shortName = stageInfo()
		local save = SU.currentSave()
		showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
			menuDescription(sid, shortName),
			SU.startLabel(sid), false, true, save ~= nil)
		frame:Show()
		if T.Settings and T.Settings.LowGraphicsWindowOpened then
			T.Settings.LowGraphicsWindowOpened()
		elseif T.Settings and T.Settings.SyncLowGraphics then T.Settings.SyncLowGraphics(true) end
		if T.Leaderboard and T.Leaderboard.OnWindowOpened then T.Leaderboard.OnWindowOpened() end
		refreshFooter()
		Play.Render()
	end
	return true
end

-- Switch the active stage while the play window stays logically open. This
-- updates the stage data/labels/menu card in place instead of hiding and
-- reopening the window: no graphics-CVar restore/reapply, no leaderboard
-- channel churn, no pool teardown/recreation and no duplicate sheet refresh.
SU.switchStageVisible = function(id, pendingPoolJobs)
	SU.cancelGC()
	Play.StopCapture()
	hideDialogue()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.abandonVerification("unverified")
	sim, combat, visual = nil, nil, nil
	held = {}
	accumulator, clearTicks = 0, 0
	replayUI.mode = nil
	replayUI.recorder = nil
	replayUI.player = nil
	replayUI.record = nil
	replayUI.committed = false
	replayUI.verify = nil
	saveState.replay = false
	SU.musicUI.playing = false
	SU.musicUI.currentPath = nil
	SU.endingUI.availableKind = nil
	stopMusicNow()
	phase = "menu"
	refreshStageLabels()
	preloadStageTextures()
	-- Rebind pooled textures incrementally when pools from a previous run
	-- exist (menu switches with no pools already rebound synchronously).
	if pendingPoolJobs and #pendingPoolJobs > 0 then
		SU.beginStageLoad(id, pendingPoolJobs)
	else
		SU.cancelStageLoad()
	end
	local sid, shortName = stageInfo()
	showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
		menuDescription(sid, shortName), SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
	SU.syncFps()
	refreshFooter()
	Play.Render()
end

-- Switch the active stage (persists until changed; pack must contain it).
function Play.SetStage(id)
	id = tonumber(id)
	if not id then return false end
	local d = ensureData()
	if not d or not resolveStage(d, id) then return false end
	if not SU.stageAllowed(id) then return false end
	if activeStageId == id and stageData then
		refreshStageData()
		refreshStageLabels()
		return true
	end
	local sw = SU.stageSwitchBegin()
	SU.flushPendingBroadcast()
	if (phase == "hidden" or phase == "menu") and SU.campaignSetting and SU.campaignSetting() and id ~= 1 then
		if T.Settings and T.Settings.SetCampaign then T.Settings.SetCampaign(false) end
	end
	local hadRun = sim ~= nil and (phase == "playing" or phase == "paused")
	if frame and phase ~= "hidden" and hadRun then
		SU.captureProgress("close")
	end
	SU.cancelStageLoad()
	activeStageId = id
	local deferLoad = frame ~= nil and phase ~= "hidden"
	refreshStageData(deferLoad)
	local pendingPoolJobs = deferLoad and SU.pendingPoolJobs or nil
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) == "table" and type(db.play) == "table" then db.play.stage = id end
	if frame then
		if phase ~= "hidden" then
			SU.switchStageVisible(id, pendingPoolJobs)
		else
			refreshStageLabels()
			preloadStageTextures()
		end
	end
	SU.stageSwitchEnd("select", id, sw)
	return true
end

function Play.GetStage()
	return activeStageId
end

function Play.GetMode()
	return SU.modeKey()
end

function Play.IsCampaign()
	if sim and (phase == "playing" or phase == "paused" or phase == "gameover" or phase == "clear") then
		return saveState.campaign == true
	end
	return SU.campaignMenuActive()
end

function Play.SetMode(mode)
	if type(mode) ~= "string" then return false end
	mode = mode:lower()
	if mode ~= "arcade" and mode ~= "campaign" then return false end
	if not T.Settings or not T.Settings.SetRunMode then return false end
	local sid = (stageData and stageData.id) or activeStageId
	if mode == "campaign" and not SU.campaignAllowedFor(sid) then return false end
	if not T.Settings.SetRunMode(mode) then return false end
	if mode == "campaign" then
		activeStageId = 1
		persistSelection("stage", 1)
		refreshStageData()
	end
	if phase == "menu" and overlay and overlay:IsShown() then
		Play.RefreshMenu()
	else
		refreshStageLabels()
		SU.refreshFooterSafe()
	end
	return true
end

function Play.IsExtraUnlocked()
	return SU.extraUnlocked()
end

function Play.IsStageUnlocked(id)
	return SU.stageAllowed(id)
end

function Play.HasStage(id)
	local d = ensureData()
	return d ~= nil and resolveStage(d, id) ~= nil
end

function Play.IsPracticeAvailable()
	return SU.practiceAllowedFor(activeStageId)
end

function Play.IsPractice()
	if sim and (phase == "playing" or phase == "paused" or phase == "gameover" or phase == "clear") then
		return saveState.practice == true
	end
	return SU.practiceMenuActive()
end

function Play.SetExtraUnlocked(value)
	if not (T.Settings and T.Settings.SetExtraUnlocked) then return false end
	T.Settings.SetExtraUnlocked(value)
	if not value and activeStageId >= 7 and (phase == "hidden" or phase == "menu") then
		activeStageId = 6
		persistSelection("stage", activeStageId)
		refreshStageData()
	end
	if frame then
		refreshStageLabels()
		if phase == "menu" and overlay and overlay:IsShown() then
			local sid, shortName = stageInfo()
			showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
				menuDescription(sid, shortName), SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
			SU.refreshFooterSafe()
		end
	end
	return SU.extraUnlocked()
end

function Play.ListSelectableStages()
	return SU.selectableStages()
end

function Play.GetCharacter() return activeCharacter end
function Play.GetShotType() return activeShotType end
function Play.GetDifficulty() return activeDifficulty end
function Play.GetShotName() return shotName() end
function Play.GetDifficultyName() return difficultyName() end

function Play.SetCharacter(character)
	character = tonumber(character)
	if character ~= 0 and character ~= 1 then return false end
	activeCharacter = character
	persistSelection("character", activeCharacter)
	refreshSetupLabels()
	return true
end

function Play.SetShotType(shotType)
	shotType = tonumber(shotType)
	if shotType ~= 0 and shotType ~= 1 then return false end
	activeShotType = shotType
	persistSelection("shot", activeShotType)
	refreshSetupLabels()
	return true
end

function Play.SetShotName(name)
	name = tostring(name or ""):lower()
	local map = { reimua = { 0, 0 }, reimub = { 0, 1 }, marisaa = { 1, 0 }, marisab = { 1, 1 } }
	local m = map[name]
	if not m then return false end
	activeCharacter, activeShotType = m[1], m[2]
	persistSelection("character", activeCharacter)
	persistSelection("shot", activeShotType)
	refreshSetupLabels()
	return true
end

function Play.SetDifficulty(value)
	if type(value) == "string" then
		local map = { easy = 0, normal = 1, hard = 2, lunatic = 3 }
		value = map[tostring(value):lower()]
	else
		value = tonumber(value)
	end
	if value == nil or value < 0 or value > 3 then return false end
	activeDifficulty = floor(value)
	persistSelection("difficulty", activeDifficulty)
	refreshSetupLabels()
	return true
end

function Play.ListStages()
	local d = ensureData()
	local out = {}
	if d and type(d.stages) == "table" then
		for id in pairs(d.stages) do out[#out + 1] = id end
		table.sort(out)
	end
	return out
end

function Play.Close(saveReason)
	local persist = saveReason ~= false
	SU.flushPendingBroadcast()
	if persist then
		-- Same persistence a pause/close performs: mid-stage checkpoint/run
		-- save (practice/replay rules respected), recorded replay commit and
		-- settings/selection fields in SavedVariables.
		if sim and (phase == "playing" or phase == "paused") then
			SU.captureProgress(type(saveReason) == "string" and saveReason or "close")
		end
		if replayUI.mode == "record" and not replayUI.committed and sim then
			SU.commitReplay("closed")
		end
		if T.Settings and T.Settings.Ensure then T.Settings.Ensure() end
		persistSelection("stage", activeStageId)
		persistSelection("difficulty", activeDifficulty)
		persistSelection("character", activeCharacter)
		persistSelection("shot", activeShotType)
	end
	Play.StopCapture()
	hideDialogue()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.abandonVerification("unverified")
	SU.syncMainCardVisibility()
	SU.cancelStageLoad()
	if overlay then overlay:Hide() end
	if frame then frame:Hide() end
	phase = "hidden"
	if T.Settings and T.Settings.LowGraphicsWindowClosed then
		T.Settings.LowGraphicsWindowClosed()
	elseif T.Settings and T.Settings.SyncLowGraphics then T.Settings.SyncLowGraphics(false) end
	sim, combat, visual = nil, nil, nil
	held = {}
	accumulator, clearTicks = 0, 0
	replayUI.mode = nil
	replayUI.recorder = nil
	replayUI.player = nil
	replayUI.record = nil
	replayUI.committed = false
	replayUI.verify = nil
	saveState.replay = false
	SU.musicUI.playing = false
	SU.musicUI.currentPath = nil
	SU.endingUI.availableKind = nil
	SU.syncFps()
	stopMusicNow()
	if T.Leaderboard and T.Leaderboard.OnWindowClosed then T.Leaderboard.OnWindowClosed() end
	if persist then
		-- Release every pooled texture/region, warm texture, cache and stage
		-- reference immediately on close and force a Lua GC pass right away.
		SU.releaseAll("close")
		-- Optional follow-up idle collect grace (play.gcDelay, default 0).
		SU.scheduleGC()
	else
		SU.cancelGC()
	end
end

function Play.Toggle()
	if Play.IsShown() then Play.Close() else Play.Open() end
end

------------------------------------------------------------------------ input
function Play.OnKeyDown(key)
	if key == "ESCAPE" and not capturing then
		if Play.IsLeaderboardOpen and Play.IsLeaderboardOpen() then
			Play.CloseLeaderboard()
			return
		end
	end
	if not capturing or phase ~= "playing" then return end
	if held[key] then return end
	held[key] = true
	local pauseKey = key == "ESCAPE"
	if not pauseKey and T.Settings and T.Settings.KeyIs then
		pauseKey = T.Settings.KeyIs("pause", key)
	elseif not pauseKey then
		pauseKey = key == "P"
	end
	if pauseKey then
		Play.Pause("paused")
		return
	end
	if sim and sim.msgActive then
		if key == "Z" or key == "ENTER" or key == "SPACE" then
			if replayUI.mode ~= "play" then SU.advanceDialogue() end
			held[key] = nil
		end
	end
end

function Play.OnKeyUp(key)
	held[key] = nil
end

SU.MOUSE_SHOOT_KEY = "MOUSE_SHOOT"
SU.MOUSE_BOMB_KEY = "MOUSE_BOMB"

function SU.mouseInputAllowed()
	if not capturing or phase ~= "playing" then return false end
	if not frame or not frame:IsShown() then return false end
	if overlay and overlay:IsShown() then return false end
	if SU.anySubmenuOpen and SU.anySubmenuOpen() then return false end
	return true
end

function SU.releaseMouseInput()
	if held then
		held[SU.MOUSE_SHOOT_KEY] = nil
		held[SU.MOUSE_BOMB_KEY] = nil
	end
end

function SU.playfieldMouseDown(button)
	if not SU.mouseInputAllowed() then return false end
	if replayUI.mode == "play" then return false end
	if button == "LeftButton" then
		held[SU.MOUSE_SHOOT_KEY] = true
		return true
	elseif button == "RightButton" then
		held[SU.MOUSE_BOMB_KEY] = true
		return true
	end
	return false
end

function SU.playfieldMouseUp(button)
	if button == "LeftButton" then
		if held then held[SU.MOUSE_SHOOT_KEY] = nil end
		return true
	elseif button == "RightButton" then
		if held then held[SU.MOUSE_BOMB_KEY] = nil end
		return true
	end
	return false
end

function SU.keyHeld(action)
	local keys = SU.currentKeys()
	local primary = keys[action]
	if primary and held[primary] then return true end
	if T.Settings and primary == T.Settings.DEFAULTS[action] then
		local alts = T.Settings.ALT_KEYS[action] or {}
		for i = 1, #alts do
			if held[alts[i]] then return true end
		end
	end
	return false
end

local function buildInput()
	return {
		left = SU.keyHeld("left"),
		right = SU.keyHeld("right"),
		up = SU.keyHeld("up"),
		down = SU.keyHeld("down"),
		focus = SU.keyHeld("focus"),
		shoot = SU.keyHeld("shoot") or held[SU.MOUSE_SHOOT_KEY] == true,
		bomb = SU.keyHeld("bomb") or held[SU.MOUSE_BOMB_KEY] == true,
	}
end

------------------------------------------------------------------------ update loop
function Play.OnUpdate(elapsed)
	if held and (held[SU.MOUSE_SHOOT_KEY] or held[SU.MOUSE_BOMB_KEY]) and not SU.mouseInputAllowed() then
		SU.releaseMouseInput()
	end
	-- Spread stage-switch pool rebinding across update ticks with bounded
	-- per-frame work (visible Loading status) instead of one large frame spike.
	if SU.stageLoad and SU.stageLoad.active then
		SU.processStageLoad(SU.STAGE_LOAD_BUDGET)
		SU.refreshFooterSafe()
	end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	-- Campaign stage-clear transition card: after a brief delay start the
	-- next stage with the carried run state (no return to the menu).
	if phase == "clear" and saveState.campaignTransition then
		local tr = saveState.campaignTransition
		tr.timer = (tonumber(tr.timer) or 0) - elapsed
		if tr.timer <= 0 then SU.advanceCampaignStage() end
		return
	end
	if phase ~= "playing" or not sim then return end
	-- A long gap means a loading screen, alt-tab or heavy hitch; pause instead
	-- of letting the player get hit while the window was not being drawn/updated.
	if elapsed > 0.5 then
		Play.Pause("interrupted")
		return
	end
	if sim.msgActive and replayUI.mode == "play" then
		if T.Replay and replayUI.player and T.Replay.PopAdvance(replayUI.player, SU.runTick()) then
			sim.msgActive = false
			sim.msgAdvances = (sim.msgAdvances or 0) + 1
		else
			if SU.runTick() >= ((replayUI.record and replayUI.record.ticks) or 0) then
				finishReplay("End of replay")
				return
			end
			Play.Render()
			refreshFooter()
			return
		end
	end
	if sim.msgActive then
		Play.Render()
		refreshFooter()
		return
	end
	accumulator = accumulator + elapsed
	local steps = 0
	while accumulator >= STEP and steps < 4 do
		local runTick = SU.runTick()
		local input
		if replayUI.mode == "play" and T.Replay and replayUI.player then
			input = T.Replay.InputAt(replayUI.player, runTick)
		else
			input = buildInput()
			if replayUI.mode == "record" and T.Replay and replayUI.recorder then
				T.Replay.RecordInput(replayUI.recorder, runTick, T.Replay.EncodeInput(input))
			end
		end
		sim.input = input
		local ok, err = pcall(sim.Step, sim)
		if not ok then
			phase = "paused"
			Play.StopCapture()
			T.Print("Stage 1 runtime error: " .. tostring(err))
			showCard("PAUSED", "The stage hit a runtime error and was paused.\n\n" .. tostring(err), "Resume", true, true)
			refreshFooter()
			return
		end
		if saveState.campaign then
			saveState.campaignTick = (tonumber(saveState.campaignTick) or 0) + 1
		end
		accumulator = accumulator - STEP
		steps = steps + 1
		if sim.player.gameOver then
			if replayUI.mode == "play" then
				local target = tonumber(replayUI.record and replayUI.record.continues) or 0
				if (saveState.campaign ~= true or saveState.practice == true)
					and (tonumber(sim.continues) or 0) < target and combat and combat.continueRun then
					combat:continueRun({ replay = true })
					accumulator = 0
					break
				else
					finishReplay("Game over")
					return
				end
			else
				onGameOver()
				return
			end
		end
		if combat and combat.StageClearReady and combat:StageClearReady() then
			clearTicks = clearTicks + 1
		else
			clearTicks = 0
		end
		if clearTicks >= 30 then
			if replayUI.mode == "play" then
				if saveState.campaign and sim.stageResultsFinished == 1 then sim:applyStageResultsBonus() end
				if saveState.campaign and replayUI.record and replayUI.record.campaign then
					local nextIndex = (saveState.campaignStageIndex or 1) + 1
					if type(replayUI.record.seeds) == "table" and nextIndex <= #replayUI.record.seeds then
						if SU.replayCampaignNextStage() then
							accumulator = 0
							clearTicks = 0
							break
						end
					end
				end
				finishReplay("Stage clear")
			else
				onStageClear()
			end
			return
		end
		if replayUI.mode == "play" and replayUI.record and SU.runTick() >= (replayUI.record.ticks or 0) then
			finishReplay("End of replay")
			return
		end
		saveState.checkpointTimer = saveState.checkpointTimer + 1
		if saveState.checkpointTimer >= saveState.interval then
			saveState.checkpointTimer = 0
			if not (combat and combat.StageClearReady and combat:StageClearReady()) then
				SU.captureProgress("checkpoint")
			end
		end
		if sim.msgActive then
			accumulator = 0
			break
		end
	end
	if steps >= 4 then accumulator = 0 end
	if sim and sim.stageResultsFinished == 1 then sim:applyStageResultsBonus() end
	Play.Render()
	refreshFooter()
end

------------------------------------------------------------------------ presentation runtime (ANM/STD/effects/SFX)
local function hasFlag(flags, bit)
	if (tonumber(flags) or 0) < bit then return false end
	return floor((tonumber(flags) or 0) / bit) % 2 == 1
end

local function visualRand(v)
	v.rngState = (v.rngState * 1103515245 + 12345) % 2147483648
	return floor(v.rngState / 65536) % 32768 / 32768
end

local function eventTick(ev)
	local gt = ev and ev.gameTick
	if gt ~= nil then return gt end
	return ev and ev.tick or 0
end

local function buildBulletTemplates()
	local templates = {}
	for i = 0, 9 do
		local fileKey = (i == 9) and "bullet_fx" or "bullets"
		local bulletScript = (i == 9) and 0 or i
		local fast, normal, slow, donut
		if i == 0 then
			fast, normal, slow, donut = 14, 15, 16, 11
		elseif i <= 5 then
			fast, normal, slow, donut = 17, 18, 19, 12
		elseif i <= 8 then
			fast, normal, slow, donut = 20, 20, 20, 13
		else
			fast, normal, slow, donut = 2, 2, 2, 1
		end
		local vm = Anm.NewVM(fileKey, bulletScript)
		local sp = vm.sprite
		local file = Anm.GetFile(fileKey)
		templates[i] = {
			fileKey = fileKey,
			file = file,
			sprites = file and file.sprites,
			infos = {},
			bulletScript = bulletScript,
			fast = fast, normal = normal, slow = slow, donut = donut,
			baseSprite = vm.spriteId,
			autoRotate = vm.autoRotate or 0,
			bulletHeight = (sp and sp.h) or 16,
		}
	end
	return templates
end

local function ensureVisual()
	if not sim or not combat or not data or not stageData then return nil end
	if visual and visual.sim == sim then return visual end
	Anm.InitStage(stageData)
	SU.fileCacheKey, SU.fileCacheFile = nil, nil
	SU.hitDotX, SU.hitDotY = nil, nil
	SU.hitPlayerX, SU.hitPlayerY = nil, nil
	local v = {
		sim = sim,
		tick = 0,
		bg = Bg.New(stageData.std, stageData.anmFiles),
		bgQuads = {},
		anmCursor = 1,
		intCursor = 1,
		particleCursor = 1,
		soundCursor = 1,
		sfxCursor = 1,
		enemyVMs = {},
		bulletVMs = {},
		bombVMs = {},
		fx = {},
		orbits = {},
		orbitCursor = 1,
		orbitResetCursor = 1,
		templates = buildBulletTemplates(),
		playerKey = playerAnmKey(),
		faceCharKeys = characterFaceKeys(),
		playerVM = Anm.NewVM(playerAnmKey(), 0),
		orbs = { Anm.NewVM(playerAnmKey(), 128), Anm.NewVM(playerAnmKey(), 129) },
		playerBulletVMs = {},
		bombOther = nil,
		bombActive = false,
		bombNameVM = nil,
		bombNameCell = nil,
		bombNameCellId = nil,
		bombNameBytes = nil,
		bombNameBarLength = 0,
		bombPortraitVM = nil,
		playerDir = 0,
		prevPlayerX = sim.player.x,
		spellCount = 0,
		spellVM = nil,
		spellNameVM = nil,
		spellNameCell = nil,
		spellNameBarLength = 0,
		spellPortraitVM = nil,
		spellEnded = false,
		bombBgVM = nil,
		spellBgVM = nil,
		faceAKey = "face_stage_a",
		effectsKey = "effects",
		fxCloudSheet = "fx_cloud",
		collisionCursor = 1,
		collisions = {},
		dialogue = nil,
		laserSprites = {},
		rngState = 0x9e3779b9,
		sfxPlayed = 0,
	}
	-- GuiImpl::ActualAddedCallback loads front.anm at ANM_OFFSET_FRONT and
	-- starts the two static background scripts once: script 23 (bomb name
	-- bar, sprite 21) and script 24 (enemy spellcard bar, sprite 22).
	v.bombBgVM = Anm.NewVM("front", 23)
	v.spellBgVM = Anm.NewVM("front", 24)
	-- Mid-stage checkpoint resume: rebuild enemy ANM VMs from the restored
	-- enemy records (ANM_SET_MAIN / slots) and start the visual clock at the
	-- restored game tick instead of replaying an empty event log from tick 0.
	if sim._checkpointResumed then
		sim._checkpointResumed = nil
		for i = 1, #sim.enemies do
			local e = sim.enemies[i]
			if e.anmMain then
				local st = { slots = {}, poseFlags = 0xff }
				st.main = Anm.NewVM(enemyAnmFileKey(e.anmMain), e.anmMain)
				if type(e.anmSlots) == "table" then
					for key, script in pairs(e.anmSlots) do
						if type(script) == "number" then
							st.slots[key] = Anm.NewVM(enemyAnmFileKey(script), script)
						end
					end
				end
				v.enemyVMs[e] = st
			end
		end
		v.tick = sim.tick or 0
		v._restored = true
	end
	visual = v
	return v
end

local function applySpawnOffset(vm, tpl, color)
	color = floor(tonumber(color) or 0)
	local off
	if tpl.bulletHeight <= 16 then
		off = BULLET_OFF16[(color % 16) + 1]
	elseif tpl.bulletHeight <= 32 then
		if tpl.fileKey == "bullets" then
			off = BULLET_OFF32[(color % 8) + 1]
		else
			off = 1
		end
	else
		off = color
	end
	off = off or 0
	if off ~= 0 and vm.spriteId then
		local f = Anm.GetFile(vm.spriteFile)
		local id = vm.spriteId + off
		if f and f.sprites[id] then
			vm.spriteId = id
			vm.sprite = f.sprites[id]
			vm.spriteSheet = f.sheet or vm.spriteFile
			vm._geoRev = (vm._geoRev or 0) + 1
		end
	end
end

local function processSoundCue(v, id)
	if id == nil or id < 0 or v._soundSeen[id] or v._soundCount >= 3 then return end
	v._soundSeen[id] = true
	v._soundCount = v._soundCount + 1
	local audio = stageAudio()
	local slot = audio and audio.sfx and audio.sfx[id]
	if slot and slot.path and SU.sfxEnabled() and type(PlaySoundFile) == "function" then
		local ok = pcall(PlaySoundFile, slot.path, "SFX")
		if not ok then pcall(PlaySoundFile, slot.path) end
		v.sfxPlayed = (v.sfxPlayed or 0) + 1
	end
end

local function processSounds(v, t)
	v._soundSeen = {}
	v._soundCount = 0
	while v.sfxCursor <= #sim.sfx and eventTick(sim.sfx[v.sfxCursor]) <= t do
		processSoundCue(v, sim.sfx[v.sfxCursor].id)
		v.sfxCursor = v.sfxCursor + 1
	end
	while v.soundCursor <= #sim.sounds and eventTick(sim.sounds[v.soundCursor]) <= t do
		processSoundCue(v, sim.sounds[v.soundCursor].id)
		v.soundCursor = v.soundCursor + 1
	end
end

local function processAnmEvents(v, t)
	while v.anmCursor <= #sim.anms and eventTick(sim.anms[v.anmCursor]) <= t do
		local ev = sim.anms[v.anmCursor]
		v.anmCursor = v.anmCursor + 1
		local st = v.enemyVMs[ev.enemy]
		if not st then
			st = { slots = {}, poseFlags = 0xff }
			v.enemyVMs[ev.enemy] = st
		end
		local script = ev.script or 0
		local fileKey = enemyAnmFileKey(script)
		if ev.slot == "main" or ev.slot == nil then
			if st.main then
				Anm.SetScript(st.main, fileKey, script)
			else
				st.main = Anm.NewVM(fileKey, script)
			end
		else
			local key = ev.slot
			if st.slots[key] then
				Anm.SetScript(st.slots[key], fileKey, script)
			else
				st.slots[key] = Anm.NewVM(fileKey, script)
			end
		end
	end
	while v.intCursor <= #sim.anmInterrupts and eventTick(sim.anmInterrupts[v.intCursor]) <= t do
		local ev = sim.anmInterrupts[v.intCursor]
		v.intCursor = v.intCursor + 1
		local st = v.enemyVMs[ev.enemy]
		if st then
			local vm = (ev.slot == "main" or ev.slot == nil) and st.main or st.slots[ev.slot]
			if vm then Anm.Interrupt(vm, ev.interrupt) end
		end
	end
end

-- EclManager::RunEcl pose selection (ANM_SET_POSES): primaryVm switches
-- between default/far-left/far-right/left/right pose scripts based on the
-- sign of axisSpeed.x and the previous pose flag (0xff after ANM_SET_POSES).
local function applyEnemyPoseScripts(v)
	for enemy, st in pairs(v.enemyVMs) do
		if not enemy._dead and (enemy.anmPoseLeft or -1) >= 0 then
			local serial = enemy.anmPoseSerial or 0
			if st.poseSerial ~= serial then
				st.poseSerial = serial
				st.poseFlags = 0xff
			end
			local ax = enemy.axisSpeed and enemy.axisSpeed.x or 0
			local c0 = 0
			if ax < 0 then c0 = 1 elseif ax > 0 then c0 = 2 end
			if st.poseFlags ~= c0 then
				local prev = st.poseFlags or 0xff
				local script
				if c0 == 0 then
					if prev == 0xff then script = enemy.anmPoseDefault
					elseif prev == 1 then script = enemy.anmPoseNeutralFromLeft
					else script = enemy.anmPoseNeutralFromRight end
				elseif c0 == 1 then
					script = enemy.anmPoseLeft
				else
					script = enemy.anmPoseRight
				end
				st.poseFlags = c0
				if script and script >= 0 then
					local fileKey = enemyAnmFileKey(script)
					if st.main then
						Anm.SetScript(st.main, fileKey, script)
					else
						st.main = Anm.NewVM(fileKey, script)
					end
				end
			end
		end
	end
end

local function spawnParticleVisuals(v, t)
	while v.particleCursor <= #sim.particles and eventTick(sim.particles[v.particleCursor]) <= t do
		local ev = sim.particles[v.particleCursor]
		v.particleCursor = v.particleCursor + 1
		local kind = floor(ev.kind or 0)
		local count = floor(ev.count or 1)
		if count < 1 then count = 1 end
		local script = PARTICLE_SCRIPTS[kind]
		if script then
			local fileKey = (kind == 16) and (v.effectsKey or "effects") or "bullet_fx"
			local packed = ev.color
			if not packed or packed == 0 then packed = 0xffffffff end
			for _ = 1, count do
				local vm = Anm.NewVM(fileKey, script)
				tintVM(vm, packed)
				v.fx[#v.fx + 1] = {
					kind = kind,
					vm = vm,
					timer = 0,
					initialized = false,
					pos1x = ev.x or 0,
					pos1y = ev.y or 0,
					vx = ev.vx or 0, vy = ev.vy or 0,
					ax = ev.ax or 0, ay = ev.ay or 0,
					dirX = 0, dirY = 0,
					baseX = ev.x or 0, baseY = ev.y or 0,
				}
			end
		end
	end
end

local function updateParticleVisuals(v)
	local list = v.fx
	local kept = {}
	for i = 1, #list do
		local e = list[i]
		if not e.vm.finished then
			local kind = e.kind
			if kind == 3 or (kind >= 4 and kind <= 11) then
				if e.timer == 0 and not e.initialized then
					e.initialized = true
					local mag = (kind == 3) and (4.0 / 33.0) or (1.0 / 12.0)
					e.vx = (visualRand(v) * 256.0 - 128.0) * mag
					e.vy = (visualRand(v) * 256.0 - 128.0) * mag
					local div = (kind == 3) and 20.0 or 19.0
					e.ax = -e.vx / div
					e.ay = -e.vy / div
				end
				e.pos1x = e.pos1x + e.vx
				e.pos1y = e.pos1y + e.vy
				e.vx = e.vx + e.ax
				e.vy = e.vy + e.ay
			elseif kind == 17 or kind == 18 then
				if e.timer == 0 and not e.initialized then
					e.initialized = true
					e.baseX = e.pos1x
					e.baseY = e.pos1y
					local angle = visualRand(v) * (2 * PI) - PI
					e.dirX, e.dirY = cos(angle), sin(angle)
				end
				local angle
				if kind == 17 then
					angle = 256.0 - e.timer * 256.0 / 60.0
				else
					angle = 256.0 - e.timer * 256.0 / 240.0
				end
				e.pos1x = e.dirX * angle + e.baseX
				e.pos1y = e.dirY * angle + e.baseY
			elseif kind == 19 then
				-- Effect_Move (PARTICLE_DIM_SPARK bat-wing trail): position
				-- += velocity * gameSpeed; velocity += acceleration * gameSpeed
				-- where ExInsBatWingEffect set vx/vy and accel = -v/120.
				local gs = sim.speedScale or 1
				e.pos1x = e.pos1x + e.vx * gs
				e.pos1y = e.pos1y + e.vy * gs
				e.vx = e.vx + e.ax * gs
				e.vy = e.vy + e.ay * gs
			end
			Anm.Step(e.vm)
			e.timer = e.timer + 1
			if not e.vm.finished then kept[#kept + 1] = e end
		end
	end
	v.fx = kept
end

local function spawnOrbitVisuals(v, t)
	while v.orbitCursor <= #sim.orbitEffects and eventTick(sim.orbitEffects[v.orbitCursor]) <= t do
		local ev = sim.orbitEffects[v.orbitCursor]
		v.orbitCursor = v.orbitCursor + 1
		local cid = floor(tonumber(ev.colorId) or 0)
		local packed = EFFECT_COLORS[(cid % #EFFECT_COLORS) + 1] or 0xfff0f0f0
		local vm = Anm.NewVM("bullet_fx", 18)
		tintVM(vm, packed)
		local a = floor(packed / 16777216) % 256
		v.orbits[#v.orbits + 1] = {
			enemy = ev.enemy,
			pos2x = ev.direction.x or 0,
			pos2y = ev.direction.y or 0,
			pos2z = ev.direction.z or 0,
			radius = ev.radius or 48,
			curRadius = 0,
			angleRelated = 0,
			vm = vm,
			colorA = a,
			ex = ev.enemy.position.x,
			ey = ev.enemy.position.y,
			pos1x = ev.enemy.position.x,
			pos1y = ev.enemy.position.y,
			dying = false,
			fade = 0,
		}
	end
end

-- EnemyManager.cpp ResetOrbitEffects: ExInsBatWingEffect resets an invisible
-- enemy's orbit effects; the source marks them isFadingOut (16-tick fade).
local function processOrbitResets(v, t)
	while v.orbitResetCursor <= #sim.orbitResets
		and eventTick(sim.orbitResets[v.orbitResetCursor]) <= t do
		local ev = sim.orbitResets[v.orbitResetCursor]
		v.orbitResetCursor = v.orbitResetCursor + 1
		for i = 1, #v.orbits do
			local o = v.orbits[i]
			if o.enemy == ev.enemy and not o.dying then
				o.dying = true
				o.fade = 0
			end
		end
	end
end

local function updateOrbitVisuals(v)
	local kept = {}
	for i = 1, #v.orbits do
		local o = v.orbits[i]
		local enemy = o.enemy
		local dead = enemy._dead or enemy._terminalDeath
		if dead and not o.dying then o.dying = true; o.fade = 0 end
		local vm = o.vm
		if not o.dying and not dead then
			o.ex, o.ey = enemy.position.x, enemy.position.y
			if o.curRadius < o.radius then o.curRadius = o.curRadius + 0.3 end
			o.angleRelated = o.angleRelated + PI / 100
			if o.angleRelated > PI * 2 then o.angleRelated = o.angleRelated - PI * 2 end
		end
		-- EffectUpdateCallback4: quaternion orbit around the enemy position.
		local px, py, pz = o.pos2x, o.pos2y, o.pos2z
		local mag = math.sqrt(px * px + py * py + pz * pz)
		if mag > 0 then px, py, pz = px / mag, py / mag, pz / mag end
		local sinA, cosA = sin(o.angleRelated), cos(o.angleRelated)
		local qx, qy, qz, qw = px * sinA, py * sinA, pz * sinA, cosA
		local x2, y2, z2 = 2 * qx, 2 * qy, 2 * qz
		local m00, m01, m02 = 1 - y2 * qy - z2 * qz, y2 * qx + z2 * qw, z2 * qx - y2 * qw
		local m10, m11, m12 = y2 * qx - z2 * qw, 1 - x2 * qx - z2 * qz, z2 * qy + x2 * qw
		local m20, m21, m22 = z2 * qx + y2 * qw, z2 * qy - x2 * qw, 1 - x2 * qx - y2 * qy
		local ox, oy, oz = py, -px, 0
		local omag = math.sqrt(ox * ox + oy * oy)
		if omag > 0 then ox, oy, oz = ox / omag, oy / omag, 0 end
		ox, oy, oz = ox * o.curRadius, oy * o.curRadius, oz * o.curRadius
		local rx = m00 * ox + m10 * oy + m20 * oz
		local ry = m01 * ox + m11 * oy + m21 * oz
		local rz = m02 * ox + m12 * oy + m22 * oz
		rz = rz * 6
		o.pos1x = o.ex + rx
		o.pos1y = o.ey + ry
		if o.dying then
			o.fade = o.fade + 1
			if o.fade >= 16 then vm.finished = true end
			local fa = 1 - o.fade / 16
			if fa < 0 then fa = 0 end
			vm.a = floor(o.colorA * fa + 0.5)
			vm.scaleX = 2 - fa
			vm.scaleY = 2 - fa
		end
		if not vm.finished then
			Anm.Step(vm)
			if not vm.finished then kept[#kept + 1] = o end
		end
	end
	v.orbits = kept
end

local function stepVisualTick(v, t)
	Bg.Step(v.bg)
	processAnmEvents(v, t)
	applyEnemyPoseScripts(v)
	for enemy, st in pairs(v.enemyVMs) do
		if st.main then
			Anm.Step(st.main)
			if st.main.sprite then
				enemy.primaryW = st.main.sprite.w
				enemy.primaryH = st.main.sprite.h
			end
		end
		for _, vm in pairs(st.slots) do Anm.Step(vm) end
	end
	local pl = sim.player
	local dx = pl.x - (v.prevPlayerX or pl.x)
	local dir = dx > 0.0001 and 1 or (dx < -0.0001 and -1 or 0)
	if dir ~= v.playerDir then
		local script
		if dir > 0 then script = 3
		elseif dir < 0 then script = 1
		elseif v.playerDir > 0 then script = 4
		elseif v.playerDir < 0 then script = 2
		else script = 0 end
		Anm.SetScript(v.playerVM, v.playerKey or "player", script)
		v.playerDir = dir
	end
	v.prevPlayerX = pl.x
	Anm.Step(v.playerVM)
	Anm.Step(v.orbs[1])
	Anm.Step(v.orbs[2])

	-- ReimuA bomb projectile sprites (player00 scripts 133..136 per
	-- projectile; state 2 interrupts to the explosion loop).
	for i = 0, Combat.REIMU_A_PROJECTILES - 1 do
		local p = combat.bomb and combat.bomb.projectiles[i]
		local entry = v.bombVMs[i]
		if p and p.state ~= 0 and combat.shotKey == 0 then
			if not entry then
				entry = { state = 0, vms = {} }
				for b = 0, 3 do entry.vms[b + 1] = Anm.NewVM(v.playerKey or "player", 133 + b) end
				v.bombVMs[i] = entry
			end
			if p.state == 2 and entry.state ~= 2 then
				for b = 1, 4 do Anm.Interrupt(entry.vms[b], 1) end
			end
			entry.state = p.state
			for b = 1, 4 do Anm.Step(entry.vms[b]) end
		else
			v.bombVMs[i] = nil
		end
	end

	-- ReimuB (scripts 137..140), MarisaA (star scripts 5..7) and MarisaB
	-- (Master Spark scripts 8..11) bomb sprites.
	if combat.bomb and combat.bomb.active and combat.shotKey ~= 0 then
		local key = combat.shotKey
		local ob = v.bombOther
		if not ob or ob.key ~= key then
			ob = { key = key, vms = {} }
			if key == 1 then
				for b = 0, 3 do ob.vms[b + 1] = Anm.NewVM(v.playerKey or "player", 137 + b) end
			elseif key == 2 then
				for b = 0, 7 do ob.vms[b + 1] = Anm.NewVM(v.playerKey or "player", 5 + (b % 3)) end
			elseif key == 3 then
				for b = 0, 3 do ob.vms[b + 1] = Anm.NewVM(v.playerKey or "player", 8 + b) end
			end
			v.bombOther = ob
		end
		for i = 1, #ob.vms do Anm.Step(ob.vms[i]) end
	else
		v.bombOther = nil
	end

	-- Player shot ANM VMs (scripts 64..71 per character sheet; MarisaB orb
	-- lasers run the fading beam scripts and respond to the source
	-- pendingInterrupt at laserTimer 70/1).
	local seenBullets = {}
	for i = 1, #combat.playerBullets do
		local b = combat.playerBullets[i]
		if b.active then
			local entry = v.playerBulletVMs[b]
			if not entry then
				entry = { vm = Anm.NewVM(v.playerKey or "player", b.spriteScript or 64), interrupt = 0 }
				v.playerBulletVMs[b] = entry
			end
			seenBullets[b] = true
			local vm = entry.vm
			if b.bulletType == Combat.PLAYER_BULLET_LASER then
				vm.scaleY = b.scaleY or vm.scaleY
				if (b.spriteInterrupt or 0) ~= entry.interrupt then
					if (b.spriteInterrupt or 0) > 0 then Anm.Interrupt(vm, 1) end
					entry.interrupt = b.spriteInterrupt or 0
				end
			end
			Anm.Step(vm)
		end
	end
	for b, entry in pairs(v.playerBulletVMs) do
		if not seenBullets[b] then v.playerBulletVMs[b] = nil end
	end

	spawnOrbitVisuals(v, t)
	processOrbitResets(v, t)
	updateOrbitVisuals(v)
	spawnParticleVisuals(v, t)
	updateParticleVisuals(v)

	-- Enemy bullet spawn-effect / donut-fade VMs (one per active bullet while
	-- it is not in the plain active state).
	local pool = combat.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active and b.state ~= 1 then
			local entry = v.bulletVMs[b]
			if not entry or entry.state ~= b.state then
				local tpl = v.templates[b.sprite] or v.templates[0]
				local scriptId
				if b.state == 2 then scriptId = tpl.fast
				elseif b.state == 3 then scriptId = tpl.normal
				elseif b.state == 4 then scriptId = tpl.slow
				else scriptId = tpl.donut end
				local vm = Anm.NewVM(tpl.fileKey, scriptId)
				applySpawnOffset(vm, tpl, b.spriteOffset or b.color)
				entry = { state = b.state, vm = vm }
				v.bulletVMs[b] = entry
			end
			Anm.Step(entry.vm)
		elseif b and v.bulletVMs[b] then
			v.bulletVMs[b] = nil
		end
	end

	-- Player bomb declaration portrait + name banner (Gui::ShowBombNamePortrait
	-- at BombXCalc timer 0; Gui::EndPlayerSpellcard interrupts text.anm script 6
	-- when the bomb ends). The enemy spellcard banner below uses a separate VM.
	local bomb = combat.bomb
	local bombActive = bomb and bomb.active and bomb.started
	local startedBomb = false
	if bombActive and not v.bombActive then
		v.bombActive = true
		startedBomb = true
		startBombVisuals(v)
	elseif not bombActive and v.bombActive then
		v.bombActive = false
		if v.bombNameVM then Anm.Interrupt(v.bombNameVM, 1) end
	end
	if v.bombNameVM and not v.bombNameVM.finished then
		if not startedBomb then Anm.Step(v.bombNameVM) end
	end
	if v.bombPortraitVM and not v.bombPortraitVM.finished then
		if not startedBomb then Anm.Step(v.bombPortraitVM) end
	end
	if v.bombNameVM and v.bombNameVM.finished then v.bombNameVM = nil end
	if v.bombPortraitVM and v.bombPortraitVM.finished then v.bombPortraitVM = nil end

	-- Spellcard declaration background (eff01 cloud, UV scroll + 60-tick fade)
	-- plus the source spellcard portrait and name banner (text.anm script 7,
	-- face00a script 3 + stage face sprite; Gui::ShowSpellcard/EndEnemySpellcard).
	if (sim.spellcardCount or 0) ~= v.spellCount then
		v.spellCount = sim.spellcardCount or 0
		if v.spellCount > 0 then
			v.spellVM = Anm.NewVM(v.effectsKey or "effects", 0)
			startSpellcardVisuals(v)
		end
	end
	if sim.spellcardActive and v.spellVM then
		Anm.Step(v.spellVM)
		if v.spellNameVM and not v.spellNameVM.finished then Anm.Step(v.spellNameVM) end
		if v.spellPortraitVM and not v.spellPortraitVM.finished then Anm.Step(v.spellPortraitVM) end
	else
		if v.spellVM then v.spellVM = nil end
		if v.spellNameVM and not v.spellEnded then
			Anm.Interrupt(v.spellNameVM, 1)
			v.spellEnded = true
		end
		if v.spellNameVM and not v.spellNameVM.finished then Anm.Step(v.spellNameVM) end
		if v.spellPortraitVM and not v.spellPortraitVM.finished then Anm.Step(v.spellPortraitVM) end
		if v.spellNameVM and v.spellNameVM.finished then v.spellNameVM = nil end
		if v.spellPortraitVM and v.spellPortraitVM.finished then v.spellPortraitVM = nil end
	end

	-- Player bullet collision animations (player00 scripts 96/97).
	if combat.collisionCues then
		while v.collisionCursor <= #combat.collisionCues
			and eventTick(combat.collisionCues[v.collisionCursor]) <= t do
			local cue = combat.collisionCues[v.collisionCursor]
			v.collisionCursor = v.collisionCursor + 1
			v.collisions[#v.collisions + 1] = {
				vm = Anm.NewVM(v.playerKey or "player", cue.script),
				x = cue.x, y = cue.y, vx = cue.vx or 0, vy = cue.vy or 0,
			}
		end
	end
	local keptCollisions = {}
	for i = 1, #v.collisions do
		local c = v.collisions[i]
		if not c.vm.finished then
			Anm.Step(c.vm)
			c.x = c.x + c.vx
			c.y = c.y + c.vy
			if not c.vm.finished then keptCollisions[#keptCollisions + 1] = c end
		end
	end
	v.collisions = keptCollisions

	processSounds(v, t)
end

-- Drop already-consumed presentation log entries so long runs do not grow
-- sim.sfx/sounds/anms/particles/orbitEffects/collisionCues without bound in the
-- live play window. Returns the new cursor (1 when compacted).
SU.compactConsumedLog = function(list, cursor)
	if not list or not cursor or cursor <= 129 then return cursor or 1 end
	local n = #list
	local shift = cursor - 1
	local j = 1
	for i = cursor, n do
		list[j] = list[i]
		j = j + 1
	end
	for i = j, n do list[i] = nil end
	return 1
end

SU.compactVisualLogs = function(v)
	-- Fast guard: skip all per-log helper calls while every cursor is in the
	-- common small range (0.76.0).
	if v.sfxCursor <= 129 and v.soundCursor <= 129
		and v.anmCursor <= 129 and v.intCursor <= 129
		and v.particleCursor <= 129 and v.orbitCursor <= 129
		and v.orbitResetCursor <= 129 and v.collisionCursor <= 129 then
		return
	end
	v.sfxCursor = SU.compactConsumedLog(sim.sfx, v.sfxCursor)
	v.soundCursor = SU.compactConsumedLog(sim.sounds, v.soundCursor)
	v.anmCursor = SU.compactConsumedLog(sim.anms, v.anmCursor)
	v.intCursor = SU.compactConsumedLog(sim.anmInterrupts, v.intCursor)
	v.particleCursor = SU.compactConsumedLog(sim.particles, v.particleCursor)
	v.orbitCursor = SU.compactConsumedLog(sim.orbitEffects, v.orbitCursor)
	v.orbitResetCursor = SU.compactConsumedLog(sim.orbitResets, v.orbitResetCursor)
	if combat and combat.collisionCues then
		v.collisionCursor = SU.compactConsumedLog(combat.collisionCues, v.collisionCursor)
	end
end

local function advanceVisuals()
	local v = visual
	if not (v and v.sim == sim) then
		v = ensureVisual()
		if not v then return nil end
	end
	if v._restored then
		v._restored = false
		stepVisualTick(v, v.tick)
	end
	-- Visuals run on game ticks, not timelineTime: the source timeline clock
	-- freezes during BOSS_WAIT for the whole boss fight (and during dialogue),
	-- but ANM scripts, player animation, particles, SFX and bullet VMs must
	-- keep advancing every frame.
	local target = sim.tick or sim.timelineTime or 0
	local guard = 0
	while v.tick < target and guard < 2000 do
		stepVisualTick(v, v.tick)
		v.tick = v.tick + 1
		guard = guard + 1
	end
	if guard >= 2000 then v.tick = target end
	SU.compactVisualLogs(v)
	return v
end

-- Enemy slot draw helper (0.36.0): reuses one opts table instead of
-- allocating a fresh table/closure per enemy slot each frame.
SU.drawEnemySlot = function(vm, isMain, x, y, e, flash)
	if not vm then return end
	local o = SU.enemyOpts
	o.offsetX = vm.posOffsetX
	o.offsetY = vm.posOffsetY
	o.flash = flash
	o.add = flash
	o.rot = nil
	-- Source OnDraw: primaryVm rotates with flags.unk13 (ANM_FLAG_ROTATION);
	-- slots rotate with their own ANM SET_AUTO_ROTATE flag.
	if isMain then
		if e.flags.rotateAnm then o.rot = e.angle end
	elseif (vm.autoRotate or 0) ~= 0 then
		o.rot = e.angle
	end
	drawVM("entity", vm, x, y, o)
end

SU.compareBgQuads = function(a, b)
	if a.z == b.z then return (a.zLevel or 0) < (b.zLevel or 0) end
	return a.z < b.z
end

local function laserBaseSprite(v, spriteIdx)
	spriteIdx = floor(tonumber(spriteIdx) or 0)
	local got = v.laserSprites[spriteIdx]
	if got == nil then
		local script = 9 + spriteIdx
		local vm = Anm.NewVM("bullets", script)
		got = vm.spriteId or 146
		v.laserSprites[spriteIdx] = got
	end
	return got
end

-- Background cell ordering (0.51.0): cells are emitted as a small number of
-- contiguous equal-z runs (one per layered object/instance). Sort the runs
-- rather than the cells: a near-linear scan + tiny run insertion avoids both
-- table.sort's per-comparison Lua calls and O(n^2) insertion over equal-z
-- blocks. Reorders the shared quads array in place and returns it.
SU.bgSortScratch = nil
SU.sortBackgroundCells = function(quads)
	local n = #quads
	if n < 1 then return quads end
	local sc = SU.bgSortScratch
	if not sc then
		sc = { cells = {}, rs = {}, rn = {}, rz = {}, rl = {}, cap = 0 }
		SU.bgSortScratch = sc
	end
	if quads._bgSorted then return quads end
	-- Fast sorted check (0.55.0): background cells are usually already in
	-- layer/z order; one cheap scalar pass avoids building run tables and
	-- the run scan entirely on sorted frames.
	local q1 = quads[1]
	local pz = q1.z
	local pl = q1.zLevel or 0
	local unsorted = false
	for i = 2, n do
		local qi = quads[i]
		local z = qi.z
		local l = qi.zLevel or 0
		if z < pz or (z == pz and l < pl) then
			unsorted = true
			break
		end
		pz, pl = z, l
	end
	if not unsorted then
		quads._bgSorted = true
		return quads
	end
	-- Unsorted: sort the small number of contiguous equal-(z,zLevel) runs
	-- with a near-linear scan + tiny run insertion (0.51.0). Reorders the
	-- shared quads array in place and returns it.
	local rs, rn, rz, rl = sc.rs, sc.rn, sc.rz, sc.rl
	local r = 0
	local i = 1
	while i <= n do
		local qi = quads[i]
		local z = qi.z
		local zl = qi.zLevel or 0
		local j = i + 1
		while j <= n do
			local qj = quads[j]
			local qz = qj.z
			local ql = qj.zLevel or 0
			if qz ~= z or ql ~= zl then break end
			j = j + 1
		end
		r = r + 1
		if r > sc.cap then
			local nc = r * 2
			for k = sc.cap + 1, nc do
				rs[k], rn[k], rz[k], rl[k] = 0, 0, 0, 0
			end
			sc.cap = nc
		end
		rs[r], rn[r], rz[r], rl[r] = i, j - i, z, zl
		i = j
	end
	local cells = sc.cells
	if #cells < n then
		for k = #cells + 1, n do cells[k] = false end
	end
	for k = 1, n do cells[k] = quads[k] end
	for ri = 2, r do
		local s0, n0, z0, l0 = rs[ri], rn[ri], rz[ri], rl[ri]
		local j = ri - 1
		while j >= 1 do
			local zj, lj = rz[j], rl[j]
			if zj > z0 or (zj == z0 and lj > l0) then
				local sj, nj = rs[j], rn[j]
				rs[j + 1], rn[j + 1], rz[j + 1], rl[j + 1] = sj, nj, zj, lj
				j = j - 1
			else
				break
			end
		end
		rs[j + 1], rn[j + 1], rz[j + 1], rl[j + 1] = s0, n0, z0, l0
	end
	local outIdx = 1
	for ri = 1, r do
		local s0, n0 = rs[ri], rn[ri]
		for k = s0, s0 + n0 - 1 do
			quads[outIdx] = cells[k]
			outIdx = outIdx + 1
		end
	end
	quads._bgSorted = true
	return quads
end

-- Background cell fast draw path (0.51.0): draws every cell with the exact
-- fog split/clipping/pool placement inlined, avoiding drawClippedRect ->
-- drawRect -> getPool -> placeOnPool calls per cell and the per-cell
-- Bg.FogBlend call. Behaviour, draw order, counters and stale-region hiding
-- are identical to the general path.
SU.drawBackgroundCells = function(quads, stats, bg)
	local n = #quads
	if n < 1 then return end
	local SU = SU
	local sheetEpoch = SU.sheetEpoch
	-- Whole-background draw cache (0.57.0, early-validated 0.78.0): when
	-- CollectQuads did not rewrite the cell list and the pool/fog inputs are
	-- unchanged, every pooled quad already has the exact state from the
	-- previous frame, so only restore the counters and draw-count slots
	-- (textures stay shown/placed). Validated before pool lookup/setup locals.
	local cache = quads._bgCache
	local quadsRev = quads._bgRev or 0
	if cache and cache.rev == quadsRev and cache.epoch == sheetEpoch
		and cache.fogRev == bg._fogRev.n
		and SU.drawSheetValid["bg_objects"] then
		local pool = cache.pool
		if pool and cache.path == pool.path
			and (cache.fogN == 0 or cache.fogPool == SU.fogPoolRef) then
			local dc = drawCounts
			stats.bgDrawn = cache.addDrawn
			stats.bgFogged = cache.addFogged
			stats.bgFogAdd = cache.addFogAdd
			local pid = cache.poolId
			dc[pid] = cache.bgN
			if cache.fogN > 0 then
				local fpid = cache.fogPid
				dc[fpid] = cache.fogN
			end
			return
		end
	end
	local fogRawR, fogRawG, fogRawB = bg.fogR, bg.fogG, bg.fogB
	local fogRn, fogGn, fogBn = fogRawR / 255, fogRawG / 255, fogRawB / 255
	local perf = SU.perf
	local valid = SU.drawSheetValid["bg_objects"]
	local pool = valid and getPool("bg", "bg_objects") or nil
	if pool then
		pool = SU.poolLookup["bg"]["bg_objects"]
		if not pool or pool.epoch ~= sheetEpoch then pool = getPool("bg", "bg_objects") end
	end
	local ix0, iy0, ix1, iy1 = 0, 0, 0, 0
	local poolId = pool and pool.id
	local poolItems = pool and pool.items
	local poolLayer = pool and pool.layer
	local bgN = 0
	local bgDrawnN = stats.bgDrawn or 0
	local bgFoggedN = stats.bgFogged or 0
	local bgFogAddN = stats.bgFogAdd or 0
	local fogPool, fogN = nil, 0
	local PFW, PFH, PFX, PFY = PF_W, PF_H, PF_X, PF_Y
	local baseDrawn = stats.bgDrawn or 0
	local baseFogged = stats.bgFogged or 0
	local baseFogAdd = stats.bgFogAdd or 0
	SU.sortBackgroundCells(quads)
	for i = 1, n do
		local q = quads[i]
		local qx, qy, qw, qh = q.x, q.y, q.w, q.h
		local qxw, qyh = qx + qw, qy + qh
		if qx < PFW and qxw > 0 and qy < PFH and qyh > 0 then
			local qa = q.a
			local qr0, qg0, qb0 = q.r, q.g, q.b
			local fog = q.fog
			local blendAdd = q.blendAdd
			local u0r, v0r, u1r, v1r = q.u0, q.v0, q.u1, q.v1
			local done = false
			local tex
			local prefetched = false
			-- Unchanged-cell fast path (0.57.0): pooled textures cache the raw
			-- cell inputs and derived fog outputs, so a static background cell
			-- skips clipping/fog math and avoids repeat property checks. Any
			-- changed input, hidden texture or sheet epoch change misses and
			-- runs the full path below, refreshing the cache.
			if pool and qa > 0 and qw > 0 and qh > 0 then
				local ax0 = qx < 0 and 0 or qx
				local ay0 = qy < 0 and 0 or qy
				local ax1 = qxw > PFW and PFW or qxw
				local ay1 = qyh > PFH and PFH or qyh
				if ax1 > ax0 and ay1 > ay0 then
					bgN = bgN + 1
					prefetched = true
					tex = poolItems[bgN]
					if not tex then tex = poolTake(pool, bgN) end
					if tex and tex._shown and tex._bgEpoch == sheetEpoch
						and tex._bgQx == qx and tex._bgQy == qy
						and tex._bgQw == qw and tex._bgQh == qh
						and tex._bgU0 == u0r and tex._bgV0 == v0r
						and tex._bgU1 == u1r and tex._bgV1 == v1r
						and tex._bgQa == qa and tex._bgQr == qr0
						and tex._bgQg == qg0 and tex._bgQb == qb0
						and tex._bgFog == fog and tex._bgBlend == blendAdd
						and tex._bgFogR == fogRn and tex._bgFogG == fogGn
						and tex._bgFogB == fogBn then
						if tex._bgFogged then bgFoggedN = bgFoggedN + 1 end
						if tex._bgFogAdd then
							if not fogPool then
								fogPool = SU.getFogPool()
								fogN = drawCounts[fogPool.id]
							end
							fogN = fogN + 1
							local ftex = fogPool.items[fogN]
							if not ftex then ftex = poolTake(fogPool, fogN) end
							if ftex then
								local px, py = tex._px, tex._py
								if ftex._px ~= px or ftex._py ~= py then
									ftex._py = py
									ftex._px = px
									ftex:SetPoint("TOPLEFT", fogPool.layer, "TOPLEFT", px, -py)
									perf.pointUpdates = perf.pointUpdates + 1
								end
								local w, h = tex._w, tex._h
								if ftex._w ~= w or ftex._h ~= h then
									ftex._w, ftex._h = w, h
									ftex._fastInfo = nil
									ftex:SetSize(w, h)
									perf.sizeUpdates = perf.sizeUpdates + 1
								end
								local ar, ag, ab = tex._bgAr, tex._bgAg, tex._bgAb
								if ftex._cr ~= ar or ftex._cg ~= ag or ftex._cb ~= ab or ftex._ca ~= 1 then
									ftex._cr, ftex._cg, ftex._cb, ftex._ca = ar, ag, ab, 1
									ftex._fastTint = nil
									ftex:SetVertexColor(ar, ag, ab, 1)
									perf.colorUpdates = perf.colorUpdates + 1
								end
								if not ftex._shown then
									ftex._shown = true
									ftex:Show()
									perf.showUpdates = perf.showUpdates + 1
								end
							end
							bgFogAddN = bgFogAddN + 1
						end
						bgDrawnN = bgDrawnN + 1
						done = true
					end
				end
			end
			if not done then
				local qr, qg, qb, ar, ag, ab
				local fogged = false
				if fog > 0.001 then
					fogged = true
					if fog > 1 then fog = 1 end
					local keep = 1 - fog
					qr, qg, qb = qr0 * keep, qg0 * keep, qb0 * keep
					if fogRn == 0 and fogGn == 0 and fogBn == 0 then
						ar, ag, ab = 0, 0, 0
					else
						local alpha = qa
						if alpha < 0 then alpha = 0 elseif alpha > 1 then alpha = 1 end
						local scale = fog * alpha
						ar, ag, ab = fogRn * scale, fogGn * scale, fogBn * scale
					end
					bgFoggedN = bgFoggedN + 1
				else
					qr, qg, qb = qr0, qg0, qb0
					ar, ag, ab = 0, 0, 0
				end
				ix0, iy0 = qx, qy
				if ix0 < 0 then ix0 = 0 end
				if iy0 < 0 then iy0 = 0 end
				ix1, iy1 = qxw, qyh
				if ix1 > PFW then ix1 = PFW end
				if iy1 > PFH then iy1 = PFH end
				local validRect = qw > 0 and qh > 0 and ix1 > ix0 and iy1 > iy0
				if pool and qa > 0 and validRect then
					local w, h = ix1 - ix0, iy1 - iy0
					local u0, v0, u1, v1 = u0r, v0r, u1r, v1r
					if ix0 ~= qx or iy0 ~= qy or ix1 ~= qxw or iy1 ~= qyh then
						local fx0, fx1 = (ix0 - qx) / qw, (ix1 - qx) / qw
						local fy0, fy1 = (iy0 - qy) / qh, (iy1 - qy) / qh
						u0, u1 = u0 + (u1 - u0) * fx0, u0 + (u1 - u0) * fx1
						v0, v1 = v0 + (v1 - v0) * fy0, v0 + (v1 - v0) * fy1
					end
					if not prefetched then
						bgN = bgN + 1
						tex = poolItems[bgN]
						if not tex then tex = poolTake(pool, bgN) end
					end
					if tex then
						local px, py = PFX + ix0, PFY + iy0
						if tex._px ~= px or tex._py ~= py then
							tex._py = py
							tex._px = px
							tex:SetPoint("TOPLEFT", poolLayer, "TOPLEFT", px, -py)
							perf.pointUpdates = perf.pointUpdates + 1
						end
						if tex._w ~= w or tex._h ~= h then
							tex._w, tex._h = w, h
							tex._fastInfo = nil
							tex:SetSize(w, h)
							perf.sizeUpdates = perf.sizeUpdates + 1
						end
						if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
							tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
							tex._fastInfo = nil
							tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
							perf.texcoordUpdates = perf.texcoordUpdates + 1
						end
						if tex._cr ~= qr or tex._cg ~= qg or tex._cb ~= qb or tex._ca ~= qa then
							tex._cr, tex._cg, tex._cb, tex._ca = qr, qg, qb, qa
							tex._fastTint = nil
							tex:SetVertexColor(qr, qg, qb, qa)
							perf.colorUpdates = perf.colorUpdates + 1
						end
						local wantBlend = blendAdd and "ADD" or "BLEND"
						if tex._wantBlend ~= wantBlend then
							tex._wantBlend = wantBlend
							perf.blendUpdates = perf.blendUpdates + 1
							if tex.SetBlendMode then
								local ok = pcall(tex.SetBlendMode, tex, wantBlend)
								if not ok and blendAdd then
									pcall(tex.SetBlendMode, tex, "BLEND")
									tex._wantBlend = "BLEND"
								end
							end
						end
						if tex._rot ~= 0 then
							tex._rot = 0
							perf.rotationUpdates = perf.rotationUpdates + 1
							if rotationSupported and tex.SetRotation then
								local ok = pcall(tex.SetRotation, tex, 0)
								if not ok then rotationSupported = false end
							end
						end
						if not tex._shown then
							tex._shown = true
							tex:Show()
							perf.showUpdates = perf.showUpdates + 1
						end
						tex._bgEpoch = sheetEpoch
						tex._bgQx, tex._bgQy = qx, qy
						tex._bgQw, tex._bgQh = qw, qh
						tex._bgU0, tex._bgV0 = u0r, v0r
						tex._bgU1, tex._bgV1 = u1r, v1r
						tex._bgQa = qa
						tex._bgQr, tex._bgQg, tex._bgQb = qr0, qg0, qb0
						tex._bgFog = q.fog
						tex._bgBlend = blendAdd
						tex._bgFogR, tex._bgFogG, tex._bgFogB = fogRn, fogGn, fogBn
						tex._bgFogged = fogged
						tex._bgAr, tex._bgAg, tex._bgAb = ar, ag, ab
						tex._bgFogAdd = validRect and (ar + ag + ab) > 1e-5
					end
				end
				bgDrawnN = bgDrawnN + 1
				if validRect and (ar + ag + ab) > 1e-5 then
					if not fogPool then
						fogPool = SU.getFogPool()
						fogN = drawCounts[fogPool.id]
					end
					fogN = fogN + 1
					local ftex = fogPool.items[fogN]
					if not ftex then ftex = poolTake(fogPool, fogN) end
					if ftex then
						local px, py = PFX + ix0, PFY + iy0
						if ftex._px ~= px or ftex._py ~= py then
							ftex._py = py
							ftex._px = px
							ftex:SetPoint("TOPLEFT", fogPool.layer, "TOPLEFT", px, -py)
							perf.pointUpdates = perf.pointUpdates + 1
						end
						local w, h = ix1 - ix0, iy1 - iy0
						if ftex._w ~= w or ftex._h ~= h then
							ftex._w, ftex._h = w, h
							ftex._fastInfo = nil
							ftex:SetSize(w, h)
							perf.sizeUpdates = perf.sizeUpdates + 1
						end
						-- Fog overlay solids are dedicated ADD colour quads with
						-- fixed UV/blend/rotation (set once in poolTake); only
						-- position/size/colour can change.
						if ftex._cr ~= ar or ftex._cg ~= ag or ftex._cb ~= ab or ftex._ca ~= 1 then
							ftex._cr, ftex._cg, ftex._cb, ftex._ca = ar, ag, ab, 1
							ftex._fastTint = nil
							ftex:SetVertexColor(ar, ag, ab, 1)
							perf.colorUpdates = perf.colorUpdates + 1
						end
						if not ftex._shown then
							ftex._shown = true
							ftex:Show()
							perf.showUpdates = perf.showUpdates + 1
						end
					end
					bgFogAddN = bgFogAddN + 1
				end
			end
		end
	end
	stats.bgDrawn = bgDrawnN
	stats.bgFogged = bgFoggedN
	stats.bgFogAdd = bgFogAddN
	if poolId and bgN > 0 then drawCounts[poolId] = drawCounts[poolId] + bgN end
	if fogPool and fogN > 0 then drawCounts[fogPool.id] = fogN end
	if pool then
		if not cache then
			cache = {}
			quads._bgCache = cache
		end
		cache.rev = quadsRev
		cache.pool = pool
		cache.epoch = sheetEpoch
		cache.path = pool.path
		cache.n = n
		cache.fogR, cache.fogG, cache.fogB = fogRn, fogGn, fogBn
		cache.fogRev = bg._fogRev.n
		cache.addDrawn = bgDrawnN - baseDrawn
		cache.addFogged = bgFoggedN - baseFogged
		cache.addFogAdd = bgFogAddN - baseFogAdd
		cache.bgN = bgN
		cache.fogN = fogN
		cache.fogPool = fogPool
		cache.poolId = poolId
		cache.fogPid = fogPool and fogPool.id
	else
		quads._bgCache = nil
	end
end


-- Unchanged-frame bullet snapshot helpers (0.60.0). Kept as module functions
-- (outside Play.Render) so their string field keys do not push Render's
-- numeric RK constants past Lua 5.1's 8-bit constant index limit, which would
-- turn hot rc[2..14] GETTABLE instructions into LOADK+GETTABLE pairs.
SU.bulletFrame = nil

-- Visible bullet metadata watcher (0.82.0, extended 0.87.0 with angle):
-- `sprite`, `spriteOffset` and (for rotating bullets only) `angle` are the
-- per-bullet render fields the steady/moving validation loops read that are
-- rarely touched by the simulation. Move them behind a tiny proxy that bumps
-- a shared revision counter on change; the unchanged-frame validator then
-- only compares active/state/position/age (rotating-angle changes bump the
-- revision and miss the snapshot, while non-rotating angle writes keep the
-- hit exactly like the old per-loop check). Direct assignments (including
-- tests/simulation) still update through the proxy and bump the revision,
-- preserving exact invalidation semantics. Bullets that slide off-screen
-- have their watcher disabled until the next visible capture.
SU.bulletMetaRev = { n = 0 }
SU.bulletWrap = setmetatable({}, { __mode = "k" })

function SU.wrapBulletMeta(b, rev, watchAngle, watchAge)
	local h = SU.bulletWrap[b]
	local wantAge = watchAge and true or false
	if h then
		h.watch = true
		h.watchAngle = watchAngle and true or false
		if wantAge ~= h.watchAge then
			if wantAge then
				h.state.age = b.age
				rawset(b, "age", nil)
				h.ageHooked = true
			elseif h.ageHooked then
				rawset(b, "age", h.state.age)
				h.ageHooked = false
			end
			h.watchAge = wantAge
		end
		return
	end
	local state = { sprite = b.sprite, spriteOffset = b.spriteOffset, angle = b.angle }
	rawset(b, "sprite", nil)
	rawset(b, "spriteOffset", nil)
	rawset(b, "angle", nil)
	if wantAge then
		state.age = b.age
		rawset(b, "age", nil)
	end
	h = {
		watch = true, state = state, watchAngle = watchAngle and true or false,
		watchAge = wantAge, ageHooked = wantAge,
	}
	setmetatable(b, {
		__index = state,
		__newindex = function(t, k, v)
			if k == "sprite" or k == "spriteOffset" then
				local old = state[k]
				if old ~= v then
					state[k] = v
					if h.watch then rev.n = rev.n + 1 end
				end
			elseif k == "angle" then
				local old = state.angle
				if old ~= v then
					state.angle = v
					if h.watch and h.watchAngle then rev.n = rev.n + 1 end
				end
			elseif k == "age" then
				local old = state.age
				if old ~= v then
					state.age = v
					if h.watch and h.watchAge then rev.n = rev.n + 1 end
				end
			else
				rawset(t, k, v)
			end
		end,
	})
	SU.bulletWrap[b] = h
end

function SU.setBulletWatch(b, on)
	local h = SU.bulletWrap[b]
	if h then
		h.watch = on
		if not on and h.ageHooked then
			rawset(b, "age", h.state.age)
			h.ageHooked = false
			h.watchAge = false
		end
	end
end

local function newBulletFrame()
	return {
		valid = false, snapN = 0,
		watched = {}, watchedN = 0, metaRev = nil, forceMiss = false,
		r1 = {}, sp1 = {}, co1 = {}, x1 = {}, y1 = {}, te1 = {}, la1 = {}, xo1 = {}, yo1 = {}, in1 = {},
		n1 = 0, v1 = 0,
		r2 = {}, sp2 = {}, co2 = {}, x2 = {}, y2 = {}, te2 = {}, la2 = {}, xo2 = {}, yo2 = {}, in2 = {}, ang2 = {},
		n2 = 0, v2 = 0,
		r3 = {}, sp3 = {}, co3 = {}, x3 = {}, y3 = {}, te3 = {}, la3 = {}, xo3 = {}, yo3 = {}, in3 = {},
		ang3 = {}, age3 = {},
		n3 = 0, v3 = 0,
		-- Off-screen capture buffers (0.77.0): active entries are packed
		-- visible-first in the category arrays so the continuous loop never
		-- branches on texture presence for visible bullets.
		or1 = {}, osp1 = {}, oco1 = {}, ox1 = {}, oy1 = {},
		or2 = {}, osp2 = {}, oco2 = {}, ox2 = {}, oy2 = {}, oang2 = {},
		or3 = {}, osp3 = {}, oco3 = {}, ox3 = {}, oy3 = {}, oang3 = {}, oage3 = {},
		inactive = {}, inactiveN = 0,
		probeRef = nil, pRef = nil, pSprite = nil, pCol = nil, pAngle = nil, pAge = nil,
		mainId = nil, fxId = nil, mainPool = nil, fxPool = nil, epoch = nil,
		pool = nil, mainStart = nil, fxStart = nil, endMain = nil, endFx = nil,
		enemyBulletsN = 0, poolN = nil,
		cont = false,
	}
end

function SU.bulletFrameHit(v, templates, pool, poolN)
	local SU = SU
	local dc = drawCounts
	local sheetEpoch = SU.sheetEpoch
	local mainPool = v.bfMainPool
	local mainId = v.bfMainId
	local fxPool = v.bfFxPool
	local fxId = v.bfFxId
	local mainCount = mainId and dc[mainId] or 0
	local fxCount = fxId and dc[fxId] or 0
	local bf = SU.bulletFrame
	if not bf or bf.owner ~= v or bf.templates ~= templates or bf.epoch ~= sheetEpoch then
		bf = newBulletFrame()
		bf.owner, bf.templates, bf.epoch = v, templates, sheetEpoch
		SU.bulletFrame = bf
	end
	local fc = bf.frame
	if not fc then fc = newBulletFrame(); bf.frame = fc end
	bf.capture = false
	if fc.valid and not fc.forceMiss and fc.mainId == mainId and fc.fxId == fxId
		and fc.epoch == sheetEpoch and fc.mainStart == mainCount
		and fc.fxStart == fxCount and fc.poolN == poolN and fc.pool == pool
		and fc.metaRev == SU.bulletMetaRev.n then
		local hit = true
		local moved = false
		local perf = SU.perf
		local pu = 0
		-- Check previously inactive slots first: a newly active bullet can
		-- change pool texture ordering, so positions must not be partly applied.
		if fc.inactiveN > 0 then
			local inactive = fc.inactive
			for j = 1, fc.inactiveN do
				local ib = pool[inactive[j]]
				if ib and ib.active then hit = false; fc.probeRef = ib; break end
			end
		end
		-- Single-pass validation + position-only fast path (0.62.0, parallel
		-- snapshot arrays 0.76.0): each category's snapshot fields live in
		-- plain arrays so the hot validation loop avoids per-bullet snapshot
		-- table indirection. Non-rotating bullets still skip angle/age reads.
		-- Continuous-motion fast path (0.77.0): once a frame has moved bullets,
		-- visible pooled textures already carry the previous top-left, so the
		-- next frames compare the desired top-left directly against the
		-- texture instead of snapshotting x/y for every moved bullet. A frame
		-- with no movement repopulates the steady snapshot arrays and returns
		-- to the steady validation loop.
		if hit and fc.cont then
			local maxX, maxY = PF_W + 64, PF_H + 64
			local layer = bulletLayer
			local r1, sp1, co1, x1, y1 = fc.r1, fc.sp1, fc.co1, fc.x1, fc.y1
			local te1, xo1, yo1 = fc.te1, fc.xo1, fc.yo1
			local v1, n1 = fc.v1, fc.n1
			for i = 1, v1 do
				local b = r1[i]
				if not b.active or b.state ~= 1 then
					hit = false; fc.probeRef = b; break
				end
				local bx, by = b.x, b.y
				local tex = te1[i]
				local px, py = xo1[i] + bx, yo1[i] + by
				if tex._px ~= px or tex._py ~= py then
					if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
						hit = false; fc.probeRef = b; break
					end
					tex._py = py
					tex._px = px
					tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
					pu = pu + 1
				end
			end
			if hit then
				for i = v1 + 1, n1 do
					local b = r1[i]
					local bx, by = b.x, b.y
					if bx ~= x1[i] or by ~= y1[i] then
						moved = true
						if bx > -64 and bx < maxX and by > -64 and by < maxY then
							hit = false; fc.probeRef = b; break
						end
						x1[i] = bx
						y1[i] = by
					end
				end
			end
			if hit then
				local r2, sp2, co2, x2, y2 = fc.r2, fc.sp2, fc.co2, fc.x2, fc.y2
				local te2, xo2, yo2 = fc.te2, fc.xo2, fc.yo2
				local v2, n2 = fc.v2, fc.n2
				for i = 1, v2 do
					local b = r2[i]
					if not b.active or b.state ~= 1 then
						hit = false; fc.probeRef = b; break
					end
					local bx, by = b.x, b.y
					local tex = te2[i]
					local px, py = xo2[i] + bx, yo2[i] + by
					if tex._px ~= px or tex._py ~= py then
						if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
							hit = false; fc.probeRef = b; break
						end
						tex._py = py
						tex._px = px
						tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
						pu = pu + 1
					end
				end
				if hit then
					for i = v2 + 1, n2 do
						local b = r2[i]
						local bx, by = b.x, b.y
						if bx ~= x2[i] or by ~= y2[i] then
							moved = true
							if bx > -64 and bx < maxX and by > -64 and by < maxY then
								hit = false; fc.probeRef = b; break
							end
							x2[i] = bx
							y2[i] = by
						end
					end
				end
			end
			if hit then
				local r3, sp3, co3, x3, y3 = fc.r3, fc.sp3, fc.co3, fc.x3, fc.y3
				local te3, xo3, yo3 = fc.te3, fc.xo3, fc.yo3
				local age3 = fc.age3
				local v3, n3 = fc.v3, fc.n3
				for i = 1, v3 do
					local b = r3[i]
					if not b.active or b.state ~= 1 then
						hit = false; fc.probeRef = b; break
					end
					local bx, by = b.x, b.y
					local tex = te3[i]
					local px, py = xo3[i] + bx, yo3[i] + by
					if tex._px ~= px or tex._py ~= py then
						if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
							hit = false; fc.probeRef = b; break
						end
						tex._py = py
						tex._px = px
						tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
						pu = pu + 1
					end
				end
				if hit then
					for i = v3 + 1, n3 do
						local b = r3[i]
						local bx, by = b.x, b.y
						if bx ~= x3[i] or by ~= y3[i] then
							moved = true
							if bx > -64 and bx < maxX and by > -64 and by < maxY then
								hit = false; fc.probeRef = b; break
							end
							x3[i] = bx
							y3[i] = by
						end
					end
				end
			end
			if hit then
				if pu > 0 then moved = true end
				if not moved then
					-- No bullet moved this frame: repopulate the steady x/y
					-- snapshot from the current positions and leave continuous mode.
					for i = 1, v1 do local b = r1[i]; x1[i], y1[i] = b.x, b.y end
					local r2, x2, y2 = fc.r2, fc.x2, fc.y2
					for i = 1, fc.v2 do local b = r2[i]; x2[i], y2[i] = b.x, b.y end
					local r3, x3, y3 = fc.r3, fc.x3, fc.y3
					for i = 1, fc.v3 do local b = r3[i]; x3[i], y3[i] = b.x, b.y end
					fc.cont = false
				end
			end
		elseif hit then
			local maxX, maxY = PF_W + 64, PF_H + 64
			local r1, sp1, co1, x1, y1 = fc.r1, fc.sp1, fc.co1, fc.x1, fc.y1
			local te1, xo1, yo1 = fc.te1, fc.xo1, fc.yo1
			local layer = bulletLayer
			local v1, n1 = fc.v1, fc.n1
			for i = 1, v1 do
				local b = r1[i]
				if not b.active or b.state ~= 1 then
					hit = false; fc.probeRef = b; break
				end
				local bx, by = b.x, b.y
				if bx ~= x1[i] or by ~= y1[i] then
					if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
						hit = false; fc.probeRef = b; break
					end
					local tex = te1[i]
					local px, py = xo1[i] + bx, yo1[i] + by
					tex._py = py
					tex._px = px
					tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
					pu = pu + 1
					x1[i] = bx
					y1[i] = by
				end
			end
			if hit then
				for i = v1 + 1, n1 do
					local b = r1[i]
					local bx, by = b.x, b.y
					if bx ~= x1[i] or by ~= y1[i] then
						moved = true
						if bx > -64 and bx < maxX and by > -64 and by < maxY then
							hit = false; fc.probeRef = b; break
						end
						x1[i] = bx
						y1[i] = by
					end
				end
			end
			if hit then
				local r2, sp2, co2, x2, y2 = fc.r2, fc.sp2, fc.co2, fc.x2, fc.y2
				local te2, xo2, yo2 = fc.te2, fc.xo2, fc.yo2
				local v2, n2 = fc.v2, fc.n2
				for i = 1, v2 do
					local b = r2[i]
					if not b.active or b.state ~= 1 then
						hit = false; fc.probeRef = b; break
					end
					local bx, by = b.x, b.y
					if bx ~= x2[i] or by ~= y2[i] then
						if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
							hit = false; fc.probeRef = b; break
						end
						local tex = te2[i]
						local px, py = xo2[i] + bx, yo2[i] + by
						tex._py = py
						tex._px = px
						tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
						pu = pu + 1
						x2[i] = bx
						y2[i] = by
					end
				end
				if hit then
					for i = v2 + 1, n2 do
						local b = r2[i]
						local bx, by = b.x, b.y
						if bx ~= x2[i] or by ~= y2[i] then
							moved = true
							if bx > -64 and bx < maxX and by > -64 and by < maxY then
								hit = false; fc.probeRef = b; break
							end
							x2[i] = bx
							y2[i] = by
						end
					end
				end
			end
			if hit then
				local r3, sp3, co3, x3, y3 = fc.r3, fc.sp3, fc.co3, fc.x3, fc.y3
				local te3, xo3, yo3 = fc.te3, fc.xo3, fc.yo3
				local age3 = fc.age3
				local v3, n3 = fc.v3, fc.n3
				for i = 1, v3 do
					local b = r3[i]
					if not b.active or b.state ~= 1 then
						hit = false; fc.probeRef = b; break
					end
					local bx, by = b.x, b.y
					if bx ~= x3[i] or by ~= y3[i] then
						if not (bx > -64 and bx < maxX and by > -64 and by < maxY) then
							hit = false; fc.probeRef = b; break
						end
						local tex = te3[i]
						local px, py = xo3[i] + bx, yo3[i] + by
						tex._py = py
						tex._px = px
						tex:SetPoint("TOPLEFT", layer, "TOPLEFT", px, -py)
						pu = pu + 1
						x3[i] = bx
						y3[i] = by
					end
				end
				if hit then
					for i = v3 + 1, n3 do
						local b = r3[i]
						local bx, by = b.x, b.y
						if bx ~= x3[i] or by ~= y3[i] then
							moved = true
							if bx > -64 and bx < maxX and by > -64 and by < maxY then
								hit = false; fc.probeRef = b; break
							end
							x3[i] = bx
							y3[i] = by
						end
					end
				end
			end
			if hit and (moved or pu > 0) then fc.cont = true end
		end
		if hit then
			if pu > 0 then
				moved = true
				perf.pointUpdates = perf.pointUpdates + pu
			end
			local endMain, endFx, ebn = fc.endMain, fc.endFx, fc.enemyBulletsN
			if moved then bf.moveHits = (bf.moveHits or 0) + 1 else bf.hits = (bf.hits or 0) + 1 end
			lastRenderStats.enemyBullets = ebn
			if mainId then drawCounts[mainId] = endMain end
			if fxId then drawCounts[fxId] = endFx end
			return true
		end
		if pu > 0 then perf.pointUpdates = perf.pointUpdates + pu end
		fc.valid = false
	end
	-- Probe stability for snapshot capture: compare non-position fields only, so
	-- moving scenes still arm capture and then reuse the position-only path.
	local pb = fc.probeRef
	if not (pb and pb.active and pb.state == 1) then
		pb = nil
		for j = 1, poolN do
			local bj = pool[j]
			if bj and bj.active and bj.state == 1 then pb = bj; break end
		end
		fc.probeRef = pb
	end
	local qSprite, qCol, qAngle, qAge = nil, nil, nil, nil
	if pb then
		qSprite = pb.sprite
		qCol = pb.spriteOffset or pb.color or 0
		qAngle = pb.angle or 0
		qAge = pb.age or 0
	end
	local same = fc.pRef ~= nil and fc.pRef == pb and pb ~= nil
		and fc.pSprite == qSprite and fc.pCol == qCol and fc.pAngle == qAngle
	if same and qSprite == 7 and fc.pAge ~= qAge then same = false end
	fc.pRef, fc.pSprite, fc.pCol, fc.pAngle, fc.pAge = pb, qSprite, qCol, qAngle, qAge
	if same then bf.capture = true end
	return false
end

function SU.bulletFrameEnd(v, templates, pool, poolN, startMain, startFx, mainId, fxId,
	mainPool, fxPool, mainCount, fxCount, sheetEpoch, enemyBulletsN, stats, dc,
	hasNonFast, usedOtherPool)
	local bf = SU.bulletFrame
	if not bf or not bf.capture then return end
	bf.capture = false
	local fc = bf.frame
	if hasNonFast or usedOtherPool then
		fc.valid = false
		return
	end
	local inactive = fc.inactive
	local r1, sp1, co1, x1, y1, te1, la1, xo1, yo1, in1 = fc.r1, fc.sp1, fc.co1, fc.x1, fc.y1, fc.te1, fc.la1, fc.xo1, fc.yo1, fc.in1
	local r2, sp2, co2, x2, y2, te2, la2, xo2, yo2, in2, ang2 = fc.r2, fc.sp2, fc.co2, fc.x2, fc.y2, fc.te2, fc.la2, fc.xo2, fc.yo2, fc.in2, fc.ang2
	local r3, sp3, co3, x3, y3, te3, la3, xo3, yo3, in3, ang3, age3 = fc.r3, fc.sp3, fc.co3, fc.x3, fc.y3, fc.te3, fc.la3, fc.xo3, fc.yo3, fc.in3, fc.ang3, fc.age3
	local oR1, oSp1, oCo1, oX1, oY1 = fc.or1, fc.osp1, fc.oco1, fc.ox1, fc.oy1
	local oR2, oSp2, oCo2, oX2, oY2, oAng2 = fc.or2, fc.osp2, fc.oco2, fc.ox2, fc.oy2, fc.oang2
	local oR3, oSp3, oCo3, oX3, oY3, oAng3, oAge3 = fc.or3, fc.osp3, fc.oco3, fc.ox3, fc.oy3, fc.oang3, fc.oage3
	local nSnap, nInactive, v1, v2, v3, o1, o2, o3 = 0, 0, 0, 0, 0, 0, 0, 0
	local mainC, fxC = startMain, startFx
	local mainItems = mainPool and mainPool.items
	local fxItems = fxPool and fxPool.items
	local rcache = v.bulletDrawCache
	local maxX, maxY = PF_W + 64, PF_H + 64
	local okSnap = true
	for k = 1, poolN do
		local bk = pool[k]
		if bk and bk.active then
			if bk.state ~= 1 then okSnap = false; break end
			local spr = bk.sprite
			local col = bk.spriteOffset
			if col == nil then col = bk.color or 0 end
			local bx, by = bk.x, bk.y
			local inb = bx > -64 and bx < maxX and by > -64 and by < maxY
			local tex, layer, xOff, yOff = false, nil, nil, nil
			local rot = false
			if inb then
				local rc = rcache and rcache[k]
				if rc and rc[4] then
					local pid = rc[9]
					if pid == mainId then
						mainC = mainC + 1
						tex = mainItems and mainItems[mainC] or false
					elseif pid == fxId then
						fxC = fxC + 1
						tex = fxItems and fxItems[fxC] or false
					else
						okSnap = false; break
					end
					layer, xOff, yOff = rc[11], rc[12], rc[13]
					rot = rc[5] and true or false
				end
			end
			nSnap = nSnap + 1
			local age = (spr == 7) and (bk.age or 0) or nil
			if age ~= nil then
				if tex then
					v3 = v3 + 1
					r3[v3], sp3[v3], co3[v3] = bk, spr, col
					x3[v3], y3[v3], in3[v3] = bx, by, inb
					te3[v3], la3[v3], xo3[v3], yo3[v3] = tex, layer, xOff, yOff
					if rot then ang3[v3] = bk.angle or 0 else ang3[v3] = false end
					age3[v3] = age
				else
					o3 = o3 + 1
					oR3[o3], oSp3[o3], oCo3[o3] = bk, spr, col
					oX3[o3], oY3[o3] = bx, by
					if rot then oAng3[o3] = bk.angle or 0 else oAng3[o3] = false end
					oAge3[o3] = age
				end
			elseif rot then
				if tex then
					v2 = v2 + 1
					r2[v2], sp2[v2], co2[v2] = bk, spr, col
					x2[v2], y2[v2], in2[v2] = bx, by, inb
					te2[v2], la2[v2], xo2[v2], yo2[v2] = tex, layer, xOff, yOff
					ang2[v2] = bk.angle or 0
				else
					o2 = o2 + 1
					oR2[o2], oSp2[o2], oCo2[o2] = bk, spr, col
					oX2[o2], oY2[o2] = bx, by
					oAng2[o2] = bk.angle or 0
				end
			else
				if tex then
					v1 = v1 + 1
					r1[v1], sp1[v1], co1[v1] = bk, spr, col
					x1[v1], y1[v1], in1[v1] = bx, by, inb
					te1[v1], la1[v1], xo1[v1], yo1[v1] = tex, layer, xOff, yOff
				else
					o1 = o1 + 1
					oR1[o1], oSp1[o1], oCo1[o1] = bk, spr, col
					oX1[o1], oY1[o1] = bx, by
				end
			end
		else
			nInactive = nInactive + 1
			inactive[nInactive] = k
		end
	end
	if not okSnap or mainC ~= mainCount or fxC ~= fxCount then
		fc.valid = false
		return
	end
	-- A visible bullet with nil spriteOffset falls back to color every draw
	-- (the old validator compared nil ~= co every frame and always missed).
	local hasNilOffset = false
	for i = 1, v1 do if r1[i].spriteOffset == nil then hasNilOffset = true; break end end
	if not hasNilOffset then
		for i = 1, v2 do if r2[i].spriteOffset == nil then hasNilOffset = true; break end end
	end
	if not hasNilOffset then
		for i = 1, v3 do if r3[i].spriteOffset == nil then hasNilOffset = true; break end end
	end
	-- Watch metadata for the visible bullets only; off-screen/absent bullet
	-- metadata cannot affect the frame (exact 0.78.0 off-screen skip semantics).
	local rev = SU.bulletMetaRev
	local oldW, oldWN = fc.watched, fc.watchedN
	for j = 1, oldWN do SU.setBulletWatch(oldW[j], false) end
	local wN = 0
	for i = 1, v1 do local wb = r1[i]; SU.wrapBulletMeta(wb, rev, false, false); wN = wN + 1; oldW[wN] = wb end
	for i = 1, v2 do local wb = r2[i]; SU.wrapBulletMeta(wb, rev, true, false); wN = wN + 1; oldW[wN] = wb end
	for i = 1, v3 do local wb = r3[i]; SU.wrapBulletMeta(wb, rev, ang3[i] ~= false, true); wN = wN + 1; oldW[wN] = wb end
	fc.watchedN = wN
	fc.metaRev = rev.n
	fc.forceMiss = hasNilOffset
	for j = 1, o1 do
		local idx = v1 + j
		r1[idx], sp1[idx], co1[idx] = oR1[j], oSp1[j], oCo1[j]
		x1[idx], y1[idx], in1[idx] = oX1[j], oY1[j], false
		te1[idx], la1[idx], xo1[idx], yo1[idx] = false, nil, nil, nil
	end
	for j = 1, o2 do
		local idx = v2 + j
		r2[idx], sp2[idx], co2[idx] = oR2[j], oSp2[j], oCo2[j]
		x2[idx], y2[idx], in2[idx] = oX2[j], oY2[j], false
		te2[idx], la2[idx], xo2[idx], yo2[idx] = false, nil, nil, nil
		ang2[idx] = oAng2[j]
	end
	for j = 1, o3 do
		local idx = v3 + j
		r3[idx], sp3[idx], co3[idx] = oR3[j], oSp3[j], oCo3[j]
		x3[idx], y3[idx], in3[idx] = oX3[j], oY3[j], false
		te3[idx], la3[idx], xo3[idx], yo3[idx] = false, nil, nil, nil
		ang3[idx], age3[idx] = oAng3[j], oAge3[j]
	end
	fc.snapN, fc.inactiveN = nSnap, nInactive
	fc.n1, fc.n2, fc.n3 = v1 + o1, v2 + o2, v3 + o3
	fc.v1, fc.v2, fc.v3 = v1, v2, v3
	fc.cont = false
	fc.valid = true
	fc.mainId, fc.fxId = mainId, fxId
	fc.mainPool, fc.fxPool = mainPool, fxPool
	fc.epoch = sheetEpoch
	fc.pool = pool
	fc.mainStart, fc.fxStart = startMain, startFx
	fc.endMain, fc.endFx = mainCount, fxCount
	fc.enemyBulletsN = enemyBulletsN
	fc.poolN = poolN
end

-- Enemy laser drawing (0.60.0): kept in a module function with a per-visual
-- unchanged-laser snapshot. Repeated/frozen laser frames restore the shared
-- bullet-pool draw count and laser counter without recomputing widths,
-- trig and property guards; any laser field or pool/epoch change redraws all
-- lasers and refreshes the snapshot.
SU.laserDrawCache = nil

-- Laser render-state watcher (0.85.0, extended 0.86.0): every field the laser
-- draw path reads (sprite/color/width/startTime/endTime/flags plus the
-- dynamic angle/startOffset/endOffset/timer/state and inUse) and the position
-- table's x/y live behind a revision-bump proxy for every laser slot, so the
-- snapshot validator checks one shared revision plus slot identity instead
-- of per-laser field comparisons and inactive-slot state reads. All laser
-- slots are wrapped on capture; setupLaser's slot replacement is caught by
-- the per-slot identity check, and direct scalar/position writes bump the
-- revision (same-value writes keep the hit). Laser objects are few (<= 64
-- slots, <= 8 active) so simulation access through the proxy is negligible.
SU.laserMetaRev = { n = 0 }
SU.laserWrap = setmetatable({}, { __mode = "k" })
SU.laserPosWrap = setmetatable({}, { __mode = "k" })
SU.LASER_META_FIELDS = {
	sprite = true, color = true, width = true,
	startTime = true, endTime = true, flags = true,
	angle = true, startOffset = true, endOffset = true,
	timer = true, state = true, inUse = true, pos = true,
}
SU.LASER_POS_FIELDS = { x = true, y = true }

function SU.wrapLaserPos(p, rev)
	if type(p) ~= "table" then return end
	if SU.laserPosWrap[p] then return end
	local state = { x = p.x, y = p.y }
	local h = { watch = true, state = state }
	SU.makeFxProxy(p, state, SU.LASER_POS_FIELDS, rev, h)
	SU.laserPosWrap[p] = h
end

function SU.wrapLaserMeta(l, rev)
	local h = SU.laserWrap[l]
	if h then
		h.watch = true
		SU.wrapLaserPos(l.pos, rev)
		return
	end
	local state = {
		sprite = l.sprite, color = l.color, width = l.width,
		startTime = l.startTime, endTime = l.endTime, flags = l.flags,
		angle = l.angle, startOffset = l.startOffset, endOffset = l.endOffset,
		timer = l.timer, state = l.state, inUse = l.inUse, pos = l.pos,
	}
	h = { watch = true, state = state }
	SU.makeFxProxy(l, state, SU.LASER_META_FIELDS, rev, h)
	SU.wrapLaserPos(l.pos, rev)
	SU.laserWrap[l] = h
end

function SU.drawLasers(v, combat, stats, dc, sheetEpoch)
	local SU = SU
	local lasers = combat.lasers
	local n = #lasers
	local cache = SU.laserDrawCache
	if cache and cache.owner == v and cache.epoch == sheetEpoch
		and cache.n == n and cache.sheetValid == SU.drawSheetValid["bullets"] then
		local poolId = cache.poolId
		local startCount = (poolId and dc[poolId]) or 0
		if cache.startCount == startCount then
			local refs = cache.refs
			local hit = cache.rev == SU.laserMetaRev.n
			if hit then
				-- One direct slot-identity pass over the whole array (0.86.0):
				-- active/inactive index lists are only needed on recapture.
				for i = 1, n do
					if lasers[i] ~= refs[i] then hit = false; break end
				end
			end
			if hit then
				cache.hits = (cache.hits or 0) + 1
				if poolId and cache.draws > 0 then dc[poolId] = startCount + cache.draws end
				stats.lasers = cache.beams
				return
			end
		end
		cache.valid = false
	end
	local pool = SU.poolLookup["bullet"] and SU.poolLookup["bullet"]["bullets"]
	if pool and pool.epoch ~= sheetEpoch then pool = nil end
	local poolId = pool and pool.id
	local startCount = (poolId and dc[poolId]) or 0
	local beams0 = 0
	-- Lasers (etama3 scripts 9.. + color sprite offset, additive beam + origin
	-- big-ball glow from BulletManager::OnDraw).
	local laserBulletFile = Anm.GetFile("bullets")
	local laserInfos = laserBulletFile and SU.spriteCache[laserBulletFile]
	if laserBulletFile and not laserInfos then
		laserInfos = {}
		SU.spriteCache[laserBulletFile] = laserInfos
	end
	for i = 1, #combat.lasers do
		local l = combat.lasers[i]
		if l and l.inUse then
			local base = laserBaseSprite(v, l.sprite)
			local color = floor(tonumber(l.color) or 0)
			local spriteId = base + color
			local info = laserInfos and laserInfos[spriteId]
			if info == nil and laserBulletFile then
				info = SU.spriteLookup(laserBulletFile, spriteId)
			end
			if not info then
				spriteId = base
				info = laserInfos and laserInfos[base]
				if info == nil and laserBulletFile then
					info = SU.spriteLookup(laserBulletFile, base)
				end
			end
			local length = (l.endOffset or 0) - (l.startOffset or 0)
			if info and length > 0 and l.width and l.width > 0 then
				local visWidth = l.width
				local flagsBit1 = hasFlag(l.flags, 1)
				if l.state == 0 and not flagsBit1 then
					local st = l.startTime or 0
					local res = min(st, 30)
					local local14
					if st > 0 and (st - res) < (l.timer or 0) then
						local14 = (l.timer or 0) * l.width / st
					else
						local14 = 1.2
					end
					visWidth = local14
				elseif l.state == 2 and not flagsBit1 and (l.endTime or 0) > 0 then
					visWidth = l.width - ((l.timer or 0) * l.width) / l.endTime
				end
				local ca, sa = cos(l.angle or 0), sin(l.angle or 0)
				local midOff = ((l.startOffset or 0) + (l.endOffset or 0)) / 2
				local alpha = 1
				if flagsBit1 and ((l.state == 0 and (l.startTime or 0) > 0) or
						(l.state == 2 and (l.startTime or 0) > 0)) then
					alpha = clamp((l.timer or 0) / l.startTime, 0, 1)
				end
				local lo = SU.laserOpts
				if visWidth > 0 then
					lo.scaleX = visWidth / info.w
					lo.scaleY = length / info.h
					lo.scale = nil
					lo.rot = PI / 2 - (l.angle or 0)
					lo.add = true
					lo.a = alpha
					drawSprite("bullet", "bullets", spriteId,
						l.pos.x + ca * midOff, l.pos.y + sa * midOff, lo, info)
					beams0 = beams0 + 1
				end
				if (l.startOffset or 0) < 16 or (l.speed or 0) == 0 then
					local off = BULLET_OFF16[(color % 16) + 1] or 0
					local orbSprite = 140 + off
					local sc = ((l.width or 0) / 10) * ((16 - (l.startOffset or 0)) / 16)
					if sc < 0 then sc = (l.width or 0) / 10 end
					if sc > 0 then
						local orbInfo = laserInfos and laserInfos[orbSprite]
						if orbInfo == nil and laserBulletFile then
							orbInfo = SU.spriteLookup(laserBulletFile, orbSprite)
						end
						if orbInfo then
							lo.scaleX = nil
							lo.scaleY = nil
							lo.scale = sc
							lo.rot = nil
							lo.add = true
							lo.a = 1
							drawSprite("bullet", "bullets", orbSprite,
								l.pos.x + ca * (l.startOffset or 0),
								l.pos.y + sa * (l.startOffset or 0), lo, orbInfo)
						end
					end
				end
			end
		end
	end

	local beams = beams0
	stats.lasers = beams
	local poolAfter = SU.poolLookup["bullet"] and SU.poolLookup["bullet"]["bullets"]
	local poolIdAfter = poolAfter and poolAfter.id
	local draws = 0
	if poolIdAfter then draws = (dc[poolIdAfter] or 0) - startCount end
	if not cache or cache.owner ~= v then
		cache = { snap = {}, refs = {}, activeIdx = {}, inactiveIdx = {} }
		SU.laserDrawCache = cache
	end
	local snap = cache.snap
	local refs = cache.refs
	local activeIdx, inactiveIdx = cache.activeIdx, cache.inactiveIdx
	local rev = SU.laserMetaRev
	local activeN, inactiveN = 0, 0
	for i = 1, n do
		local l = lasers[i]
		refs[i] = l
		if l then SU.wrapLaserMeta(l, rev) end
		if l and l.inUse then
			activeN = activeN + 1
			activeIdx[activeN] = i
			local s = snap[i]
			if not s then s = {}; snap[i] = s end
			s.px, s.py = l.pos.x, l.pos.y
			s.angle = l.angle
			s.startOffset, s.endOffset = l.startOffset, l.endOffset
			s.timer, s.state = l.timer, l.state
		else
			inactiveN = inactiveN + 1
			inactiveIdx[inactiveN] = i
		end
	end
	cache.rev = rev.n
	cache.activeN, cache.inactiveN = activeN, inactiveN
	cache.owner = v
	cache.epoch = sheetEpoch
	cache.poolId = poolIdAfter
	cache.startCount = startCount
	cache.n = n
	cache.sheetValid = SU.drawSheetValid["bullets"]
	cache.draws = draws
	cache.beams = beams
	cache.valid = true
end

-- Unchanged-frame item snapshot (0.62.0): validates active item type/x/y and
-- pool/epoch/start-count inputs; on an unchanged frame restores stats.items and
-- the shared bullet-pool draw count without re-running the item placement loop.
SU.itemFrame = nil

-- Item metadata watcher (0.84.0): active/type sit behind a revision-bump proxy
-- for visible items so the snapshot validator skips those per-item reads while
-- direct mutations (including despawn/collect/type changes) still invalidate.
SU.itemMetaRev = { n = 0 }
SU.itemWrap = setmetatable({}, { __mode = "k" })

function SU.wrapItemMeta(it, rev)
	local h = SU.itemWrap[it]
	if h then
		h.watch = true
		return
	end
	local state = { active = it.active, type = it.type }
	rawset(it, "active", nil)
	rawset(it, "type", nil)
	h = { watch = true, state = state }
	setmetatable(it, {
		__index = state,
		__newindex = function(t, k, v)
			if k == "active" or k == "type" then
				local old = state[k]
				if old ~= v then
					state[k] = v
					if h.watch then rev.n = rev.n + 1 end
				end
			else
				rawset(t, k, v)
			end
		end,
	})
	SU.itemWrap[it] = h
end

local function newItemFrame()
	return {
		valid = false, snapN = 0,
		r = {}, ty = {}, xs = {}, ys = {},
		inactive = {}, inactiveN = 0, itemRev = nil,
		probeRef = nil, pRef = nil, pType = nil, pX = nil, pY = nil,
		poolId = nil, epoch = nil, items = nil, len = nil, start = nil,
		endCount = nil, itemsN = 0,
	}
end

function SU.itemFrameHit(v, combat)
	local SU = SU
	local bf = SU.itemFrame
	local epoch = SU.sheetEpoch
	if not bf or bf.owner ~= v or bf.epoch ~= epoch then
		bf = newItemFrame()
		bf.owner, bf.epoch = v, epoch
		SU.itemFrame = bf
	end
	local fc = bf.frame
	if not fc then fc = newItemFrame(); bf.frame = fc end
	bf.capture = false
	local items = combat.items
	local itemsLen = #items
	local poolId = v.itemPid
	local itemStart = poolId and drawCounts[poolId] or 0
	if fc.valid and fc.poolId == poolId and fc.start == itemStart
		and fc.len == itemsLen and fc.items == items
		and fc.itemRev == SU.itemMetaRev.n then
		local r, xs, ys = fc.r, fc.xs, fc.ys
		local n = fc.snapN
		local hit = true
		for i = 1, n do
			local it = r[i]
			if it.x ~= xs[i] or it.y ~= ys[i] then
				hit = false; fc.probeRef = it; break
			end
		end
		if hit and fc.inactiveN > 0 then
			local inact = fc.inactive
			for j = 1, fc.inactiveN do
				local it = items[inact[j]]
				if it and it.active and it.type and it.type >= 0 then
					hit = false; fc.probeRef = it; break
				end
			end
		end
		if hit then
			bf.hits = (bf.hits or 0) + 1
			if poolId then drawCounts[poolId] = fc.endCount end
			lastRenderStats.items = fc.itemsN
			return true
		end
		fc.valid = false
	end
	local pb = fc.probeRef
	if not (pb and pb.active and pb.type and pb.type >= 0) then
		pb = nil
		for j = 1, itemsLen do
			local it = items[j]
			if it and it.active and it.type and it.type >= 0 then pb = it; break end
		end
		fc.probeRef = pb
	end
	local qType, qX, qY = nil, nil, nil
	if pb then qType, qX, qY = pb.type, pb.x, pb.y end
	local same = fc.pRef ~= nil and fc.pRef == pb and pb ~= nil
		and fc.pType == qType and fc.pX == qX and fc.pY == qY
	fc.pRef, fc.pType, fc.pX, fc.pY = pb, qType, qX, qY
	if same and poolId ~= nil and v.itemInfos ~= nil then bf.capture = true end
	return false
end

function SU.itemFrameEnd(v, combat, poolId, itemStart, itemsLen, itemsN, endCount)
	local SU = SU
	local bf = SU.itemFrame
	if not bf or not bf.capture then return end
	bf.capture = false
	local fc = bf.frame
	if not poolId or not v.itemInfos then
		fc.valid = false
		return
	end
	local items = combat.items
	local r, ty, xs, ys = fc.r, fc.ty, fc.xs, fc.ys
	local inactive = fc.inactive
	local nSnap, nInactive = 0, 0
	local rev = SU.itemMetaRev
	for i = 1, itemsLen do
		local it = items[i]
		if it and it.active and it.type and it.type >= 0 then
			nSnap = nSnap + 1
			r[nSnap], ty[nSnap], xs[nSnap], ys[nSnap] = it, it.type, it.x, it.y
			SU.wrapItemMeta(it, rev)
		else
			nInactive = nInactive + 1
			inactive[nInactive] = i
		end
	end
	fc.snapN, fc.inactiveN = nSnap, nInactive
	fc.itemRev = rev.n
	fc.valid = true
	fc.poolId, fc.epoch = poolId, SU.sheetEpoch
	fc.items, fc.len = items, itemsLen
	fc.start, fc.endCount, fc.itemsN = itemStart, endCount, itemsN
end

------------------------------------------------------------------------ rendering
SU.renderTail = function(v, sim, pl, stats, P, bgInfo, dlgOn)
	local SU = SU
	local hudUpdates = 0
	-- Spellcard orbit effects (ECL SPELLCARDEFFECT / Enemy::UpdateEffects).
	local fxCount = 0
	local tails = 0
	local orbits = v.orbits
	if #orbits > 0 then
	for i = 1, #orbits do
		local o = orbits[i]
		local ovm = o.vm
		if not ovm.finished then
			drawVMDef("fx", ovm, o.pos1x, o.pos1y)
			fxCount = fxCount + 1
		end
	end
	end
	-- Particles / effects (etama4 scripts + EffectManager callbacks).
	local fxAdd, tailAdd = SU.drawFxList(v.fx)
	fxCount = fxCount + fxAdd
	tails = tails + tailAdd
	stats.effects = fxCount
	stats.tailParticles = tails

	-- Player bullet collision animations (player00 script 96/97, source
	-- Player::DrawBulletExplosions; additive 30/20-tick fade).
	local collisionsN = 0
	local collisions = v.collisions
	if collisions and #collisions > 0 then
		for i = 1, #collisions do
			local c = collisions[i]
			if not c.vm.finished then
				drawVMDef("fx", c.vm, c.x, c.y)
				collisionsN = collisionsN + 1
			end
		end
	end
	stats.collisions = collisionsN

	-- Declaration portraits first, then the source front.anm name-bar
	-- backgrounds + text banners in Gui::DrawStageElements order:
	-- playerSpellcardPortrait, enemySpellcardPortrait, bomb background+name,
	-- enemy spellcard background+name.
	if v.bombPortraitVM and v.bombPortraitVM.visible then
		drawVM("ui", v.bombPortraitVM, v.bombPortraitVM.posX - PF_X,
			v.bombPortraitVM.posY - PF_Y, nil)
		stats.bombPortrait = true
	end
	if v.spellPortraitVM and v.spellPortraitVM.visible then
		drawVM("ui", v.spellPortraitVM, v.spellPortraitVM.posX - PF_X,
			v.spellPortraitVM.posY - PF_Y, nil)
		stats.spellPortrait = true
	end

	-- Player bomb declaration background + left-aligned name
	-- (Gui::ShowBombNamePortrait; front.anm script 23 sprite 21 with the
	-- source pos.x/scaleX override).
	if v.bombNameVM and v.bombNameVM.visible and v.bombNameCell then
		local vm = v.bombNameVM
		local cell = v.bombNameCell
		local len = v.bombNameBarLength or 0
		local bgVM = v.bombBgVM
		if bgVM and bgVM.visible and bgVM.sprite and bgVM.spriteFile then
			bgVM.posX = vm.posX + len * 16 / 15 / 2 - 128 - 16
			bgVM.posY = vm.posY
			bgVM.scaleX = len / 14
			drawVMDef("ui", bgVM, bgVM.posX - PF_X, bgVM.posY - PF_Y)
			stats.bombBar = true
		end
		local a = vm.a / 255
		if a > 0.004 and vm.scaleX > 0.001 and vm.scaleY > 0.001 then
			local sheets = stageSheets()
			local sheet, sheetKey = textSheetForCell(sheets, cell)
			local texW = sheet and sheet.width or SPRITE_SHEET
			local texH = sheet and sheet.height or SPRITE_SHEET
			local cx, cy = vm.posX - PF_X, vm.posY - PF_Y
			local w, h = cell.w * vm.scaleX, cell.h * vm.scaleY
			local left = cx - 128 * vm.scaleX
			local top = cy - h / 2
			if w > 0 and h > 0 then
				drawRect("ui", sheetKey, left, top, w, h,
					cell.x / texW, cell.y / texH, (cell.x + cell.w) / texW, (cell.y + cell.h) / texH,
					1, 1, 1, a)
				stats.bombName = true
			end
		end
	end

	-- Enemy spellcard background + right-aligned name (Gui::ShowSpellcard;
	-- front.anm script 24 sprite 22 with the source pos.x/scaleX override).
	if v.spellNameVM and v.spellNameVM.visible and v.spellNameCell then
		local vm = v.spellNameVM
		local cell = v.spellNameCell
		local len = v.spellNameBarLength or 0
		local bgVM = v.spellBgVM
		if bgVM and bgVM.visible and bgVM.sprite and bgVM.spriteFile then
			bgVM.posX = vm.posX + 128 - len * 16 / 15 / 2
			bgVM.posY = vm.posY
			bgVM.scaleX = len / 14
			drawVMDef("ui", bgVM, bgVM.posX - PF_X, bgVM.posY - PF_Y)
			stats.spellBar = true
		end
		local a = vm.a / 255
		if a > 0.004 and vm.scaleX > 0.001 and vm.scaleY > 0.001 then
			local sheets = stageSheets()
			local sheet, sheetKey = textSheetForCell(sheets, cell)
			local texW = sheet and sheet.width or SPRITE_SHEET
			local texH = sheet and sheet.height or SPRITE_SHEET
			local cx, cy = vm.posX - PF_X, vm.posY - PF_Y
			local w, h = cell.w * vm.scaleX, cell.h * vm.scaleY
			local left = cx + 128 * vm.scaleX - w
			local top = cy - h / 2
			if w > 0 and h > 0 then
				drawRect("ui", sheetKey, left, top, w, h,
					cell.x / texW, cell.y / texH, (cell.x + cell.w) / texW, (cell.y + cell.h) / texH,
					1, 1, 1, a)
				stats.spellName = true
			end
		end
	end

	-- Dialogue box, portraits and text lines (source GuiImpl::DrawDialogue).
	if dlgOn or SU.dialogueUiShown then
		drawDialogueState(v)
	end

	finishDraws()

	-- Hitbox dot (guarded so a steady player position does no API call).
	local hpx, hpy = pl.x, pl.y
	if SU.hitPlayerX ~= hpx or SU.hitPlayerY ~= hpy then
		SU.hitPlayerX, SU.hitPlayerY = hpx, hpy
		hitboxDot:SetPoint("TOPLEFT", uiLayer, "TOPLEFT", PF_X + hpx - 2, -(PF_Y + hpy - 2))
	end
	if not SU.hitboxShown then
		SU.hitboxShown = true
		hitboxDot:Show()
	end

	-- Boss health bar and labels (guarded so unchanged frames do no
	-- SetWidth/SetText/format work).
	local hc = SU.hudCache
	local boss
	for _, b in pairs(sim.bosses) do
		if not b._dead then boss = b; break end
	end
	if boss and (boss.maxLife or 0) > 0 then
		local frac = clamp((boss.life or 0) / boss.maxLife, 0, 1)
		if not SU.bossTrackShown then SU.bossTrackShown = true; bossTrack:Show() end
		if not SU.bossFillShown then SU.bossFillShown = true; bossFill:Show() end
		local width = math.max(1, (PF_W - 72) * frac)
		if hc.bossWidth ~= width then
			hc.bossWidth = width
			bossFill:SetWidth(width)
		end
		local pct = math.floor(frac * 100 + 0.5)
		if hc.bossPct ~= pct or not hc.bossShown then
			hc.bossPct, hc.bossShown = pct, true
			setText(hud.boss, string.format("BOSS  %d%%", pct))
			hudUpdates = hudUpdates + 1
			P.hudFormats = P.hudFormats + 1
		end
	else
		if SU.bossTrackShown then SU.bossTrackShown = false; bossTrack:Hide() end
		if SU.bossFillShown then SU.bossFillShown = false; bossFill:Hide() end
		hc.bossWidth, hc.bossPct = nil, nil
		if hc.bossShown then
			hc.bossShown = false
			setText(hud.boss, "")
			hudUpdates = hudUpdates + 1
		end
	end
	local spellActive = sim.spellcardActive
	local spellSeconds = sim.spellcardSecondsRemaining or 0
	local msgActive = sim.msgActive
	local finalBoss = sim.timelineIndex > #sim.timeline and #sim.enemies > 0
	if hc.spellActive ~= spellActive or hc.spellSeconds ~= spellSeconds
		or hc.spellMsg ~= msgActive or hc.spellFinal ~= finalBoss then
		hc.spellActive, hc.spellSeconds = spellActive, spellSeconds
		hc.spellMsg, hc.spellFinal = msgActive, finalBoss
		local spell = ""
		if spellActive then
			spell = string.format("SPELL CARD  %ds", spellSeconds)
		elseif msgActive then
			spell = "DIALOGUE"
		elseif finalBoss then
			spell = "FINAL BOSS"
		end
		setText(hud.spell, spell)
		hudUpdates = hudUpdates + 1
		if spellActive then P.hudFormats = P.hudFormats + 1 end
	end

	-- HUD values: format strings only when the underlying values change
	-- (previously every rendered frame re-ran formatScore/string.format even
	-- though setText discarded the result).
	local score = sim.score
	if hc.score ~= score then
		hc.score = score
		setText(hud.score, formatScore(score))
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end
	local high = sim.highScore
	if hc.high ~= high then
		hc.high = high
		setText(hud.high, "High " .. formatScore(high))
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end
	local lives, bombs = pl.lives, pl.bombs
	if hc.lives ~= lives or hc.bombs ~= bombs then
		hc.lives, hc.bombs = lives, bombs
		setText(hud.lives, string.format("Lives %d   Bombs %d", lives, bombs))
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end
	local power = sim.power
	if hc.power ~= power then
		hc.power = power
		setText(hud.power, string.format("Power %d / 128", power))
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end
	local graze, items = sim.graze, sim.itemsCollected
	if hc.graze ~= graze or hc.items ~= items then
		hc.graze, hc.items = graze, items
		setText(hud.graze, string.format("Graze %d   Items %d", graze, items))
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end
	if SU.updateHudContinues() then
		hudUpdates = hudUpdates + 1
		P.hudFormats = P.hudFormats + 1
	end

	-- Per-frame deterministic HUD update counter; perf deltas are resolved
	-- lazily in Play._GetRenderStats from the start snapshots stored above.
	stats.hudUpdates = hudUpdates
	P.frames = P.frames + 1
	if phase == "playing" and SU.fps.tickerShown then
		SU.fps.frames = SU.fps.frames + 1
	end
	local tb = SU.bgTotals
	tb[1] = tb[1] + stats.bgCells
	tb[2] = tb[2] + stats.bgDrawn
	tb[3] = tb[3] + stats.bgFogAdd
	tb[4] = tb[4] + bgInfo.coarsened
	tb[5] = tb[5] + bgInfo.dropped
	tb[6] = tb[6] + bgInfo.refined
	tb[7] = tb[7] + bgInfo.culled
	tb[8] = tb[8] + bgInfo.instancesCulled
	lastRenderStats = stats
end

function Play.Render()
	if not frame or not view then return end
	if not sim or not combat then
		-- Menu behind the overlay: blank scene with HUD/help hidden.
		hideTex(hitboxDot)
		SU.hitboxShown = false
		SU.bossTrackShown, SU.bossFillShown = false, false
		bossTrack:Hide(); bossFill:Hide()
		bombDark:Hide()
		hideDialogue()
		SU.setHudVisible(false)
		finishDraws()
		setText(hud.score, "0")
		setText(hud.high, "High " .. formatScore(SU.highScoreForSelection()))
		setText(hud.lives, "Lives 3   Bombs 3")
		setText(hud.power, "Power 0 / 128")
		setText(hud.graze, "Graze 0   Items 0")
		setText(hud.continues, "")
		setText(hud.boss, "")
		setText(hud.spell, "")
		return
	end
	-- Local aliases for the module tables used repeatedly below (avoids an
	-- upvalue load before each table access on the hot path).
	local SU = SU
	local sim = sim
	local combat = combat
	local Bg = Bg
	local Combat = Combat
	local v = advanceVisuals()
	if not v then return end
	if SU.hudVisibleApplied ~= true then
		SU.setHudVisible(true)
	end
	local dlg = v.dialogue
	local dlgOn = sim.msgActive or (dlg and dlg.active)
	if dlgOn then
		syncDialogueState(v)
		stepDialogueState(v)
	end
	local pl = sim.player
	local pstate = pl.state
	local P = SU.perf
	-- Reuse the render stats table across frames (0.52.0): it has ~45 fields
	-- (~3 KB/frame of steady allocation churn when recreated). Every field is
	-- reset to the same defaults as the old per-frame table literal. Perf
	-- deltas are stored as lazy start snapshots and resolved by
	-- Play._GetRenderStats (0.86.0), keeping Render's fixed bookkeeping small.
	local stats = lastRenderStats
	if not stats then
		stats = {}
		lastRenderStats = stats
	end
	stats._pPoint, stats._pSize, stats._pTC, stats._pVC = P.pointUpdates, P.sizeUpdates, P.texcoordUpdates, P.colorUpdates
	stats._pBlend, stats._pRot, stats._pShow, stats._pHide = P.blendUpdates, P.rotationUpdates, P.showUpdates, P.hideUpdates
	stats._pText, stats._pPool, stats._pDraw, stats._pHud = P.textUpdates, P.poolCreated, P.drawCalls, P.hudFormats
	stats._pCapped = P.poolCapped or 0
	stats.player = false
	stats.bgDrawn = 0
	stats.bgFogged = 0
	stats.bgFogAdd = 0
	stats.spellBackground = false
	stats.sfxPlayed = v.sfxPlayed
	stats.spellName = false
	stats.spellPortrait = false
	stats.spellBar = false
	stats.bombName = false
	stats.bombPortrait = false
	stats.bombBar = false
	stats.bombSprites = nil
	stats.dialogue = not not (sim.msgActive and v.dialogue and v.dialogue.active)

	-- Source clear colour is the stage sky/fog colour (dark indigo at start).
	local bgv = v.bg
	local fogPacked = bgv.fogColor
	if bgFill._fog ~= fogPacked then
		bgFill._fog = fogPacked
		bgFill:SetColorTexture(bgv.fogR / 255, bgv.fogG / 255, bgv.fogB / 255, 1)
	end

	-- Stage 1 STD background (perspective-projected, axis-aligned quads).
	local quads = Bg.CollectQuads(bgv, v.bgQuads)
	local qn = #quads
	stats.bgVisible = qn
	stats.bgCells = qn
	local bgInfo = Bg.lastStats
	stats._bgInfo = bgInfo
	SU.drawBackgroundCells(quads, stats, bgv)

	-- Spellcard declaration background (eff01 cloud tiled over the playfield).
	if sim.spellcardActive then
		local svm = v.spellVM
		if svm and svm.visible then
			SU.drawSpellCloud(v, svm, stats)
		end
	end

	-- Items (etama3 item sprites 0..6, off-screen indicators 7..13).
	-- Resolve the bullet sheet pool + sprite info once per frame/first draw
	-- instead of repeating the lookup chain for every item (0.52.0).
	local itemsN = 0
	local itemEpoch = SU.sheetEpoch
	if v.itemResolveEpoch ~= itemEpoch and #combat.items > 0 then
		v.itemResolveEpoch = itemEpoch
		if SU.drawSheetValid["bullets"] then
			v.itemPool = getPool("bullet", "bullets")
			local f = Anm.GetFile("bullets")
			v.itemFile = f
			local infos = f and SU.spriteCache[f]
			if f and not infos then
				infos = {}
				SU.spriteCache[f] = infos
			end
			v.itemInfos = infos
			if f then SU.fileCacheKey, SU.fileCacheFile = "bullets", f end
			if infos then
				local seq = SU.bulletTokenSeq or 0
				for sid = 0, 13 do
					local inf = infos[sid]
					if inf == nil then inf = SU.spriteLookup(f, sid) end
					if inf and not inf._itemTok then
						seq = seq + 1
						inf._itemTok = seq
					end
				end
				SU.bulletTokenSeq = seq
			end
		else
			v.itemPool = false
			v.itemFile = nil
			v.itemInfos = nil
		end
		v.itemPid = v.itemPool and v.itemPool.id
	end
	if not SU.itemFrameHit(v, combat) then
	local itemPool = v.itemPool
	local itemPid = v.itemPid
	local itemStartCount = itemPid and drawCounts[itemPid] or 0
	local itemsList = combat.items
	local itemsLen = #itemsList
	local itemInfos = v.itemInfos
	local itemItems = itemPool and itemPool.items
	local itemLayer = itemPool and itemPool.layer
	local itemCount = itemStartCount
	local itemPointUpdates = 0
	local itemPerf = SU.perf
	local itemMaxX, itemMaxY = PF_W + 32, PF_H + 32
	local itemPfx, itemPfy = PF_X, PF_Y
	local itemCap = SU.itemFrame and SU.itemFrame.capture
	for i = 1, itemsLen do
		local it = itemsList[i]
		local itType = it.type
		if it.active and itType and itType >= 0 then
			local spriteId = itType
			local y = it.y
			local alpha = 1
			if y < -8 then
				y = 8
				spriteId = 7 + itType
				local ia = 255 - ((8 - it.y) * 255) / 128
				if ia < 64 then ia = 64 end
				alpha = ia / 255
			end
			local ix = it.x
			if ix > -32 and ix < itemMaxX and y > -32 and y < itemMaxY then
				local info = itemInfos and itemInfos[spriteId]
				if info == nil and itemPool and v.itemFile then
					info = SU.spriteLookup(v.itemFile, spriteId) or false
				end
				if info then
					-- Item state token (0.58.0): an opaque item quad's state
					-- is exactly (sprite info, alpha=1, BLEND, rot 0), so a
					-- token stored on the sprite info proves every property of
					-- the pooled texture; only the position guard remains.
					-- Off-screen indicator items (alpha ~= 1) use sentinel 0.
					local tok = 0
					if alpha == 1 then tok = info._itemTok end
					itemCount = itemCount + 1
					local tex = itemItems and itemItems[itemCount]
					if not tex then tex = poolTake(itemPool, itemCount) end
					if tex then
						local px, py = itemPfx + ix - info.hw, itemPfy + y - info.hh
						if tex._px ~= px or tex._py ~= py then
							tex._py = py
							tex._px = px
							tex:SetPoint("TOPLEFT", itemLayer, "TOPLEFT", px, -py)
							itemPointUpdates = itemPointUpdates + 1
						end
						if tex._bToken ~= tok then
							if tex._fastInfo ~= info then
								local w, h = info.w, info.h
								if tex._w ~= w or tex._h ~= h then
									tex._w, tex._h = w, h
									tex:SetSize(w, h)
									itemPerf.sizeUpdates = itemPerf.sizeUpdates + 1
								end
								local u0, v0, u1, v1 = info.u0, info.v0, info.u1, info.v1
								if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
									tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
									tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
									itemPerf.texcoordUpdates = itemPerf.texcoordUpdates + 1
								end
								tex._fastInfo = info
							end
							if tex._fastTint ~= alpha then
								if tex._cr ~= 1 or tex._cg ~= 1 or tex._cb ~= 1 or tex._ca ~= alpha then
									tex._cr, tex._cg, tex._cb, tex._ca = 1, 1, 1, alpha
									tex:SetVertexColor(1, 1, 1, alpha)
									itemPerf.colorUpdates = itemPerf.colorUpdates + 1
								end
								tex._fastTint = alpha
							end
							if tex._wantBlend ~= "BLEND" then
								tex._wantBlend = "BLEND"
								itemPerf.blendUpdates = itemPerf.blendUpdates + 1
								if tex.SetBlendMode then
									local ok = pcall(tex.SetBlendMode, tex, "BLEND")
									if not ok then
										pcall(tex.SetBlendMode, tex, "BLEND")
										tex._wantBlend = "BLEND"
									end
								end
							end
							if tex._rot ~= 0 then
								tex._rot = 0
								itemPerf.rotationUpdates = itemPerf.rotationUpdates + 1
								if rotationSupported and tex.SetRotation then
									local ok = pcall(tex.SetRotation, tex, 0)
									if not ok then rotationSupported = false end
								end
							end
							if not tex._shown then
								tex._shown = true
								tex:Show()
								itemPerf.showUpdates = itemPerf.showUpdates + 1
							end
							if tok ~= 0 then tex._bToken = tok else tex._bToken = nil end
						end
					end
				end
				itemsN = itemsN + 1
			end
		end
	end
	if itemPid then drawCounts[itemPid] = itemCount end
	if itemPointUpdates > 0 then itemPerf.pointUpdates = itemPerf.pointUpdates + itemPointUpdates end
	stats.items = itemsN
	if itemCap then
		SU.itemFrameEnd(v, combat, itemPid, itemStartCount, itemsLen, itemsN, itemCount)
	end
	end

	-- Enemies (ANM scripts driven by ECL ANM_SET_MAIN / slots / poses).
	local enemiesN = 0
	local enemies = sim.enemies
	if #enemies > 0 then
	for i = 1, #enemies do
		local e = enemies[i]
		if not e._dead and not (e.flags and e.flags.isInvisible) then
			local st = v.enemyVMs[e]
			if st then
				local x, y = e.position.x, e.position.y
				if x > -96 and x < PF_W + 96 and y > -96 and y < PF_H + 96 then
					local flash = (e.hitFlash or 0) > 0
					for s = 0, 3 do SU.drawEnemySlot(st.slots[s], false, x, y, e, flash) end
					if st.main then SU.drawEnemySlot(st.main, true, x, y, e, flash) end
					for s = 4, 7 do SU.drawEnemySlot(st.slots[s], false, x, y, e, flash) end
					enemiesN = enemiesN + 1
				end
			end
		end
	end
	end
	stats.enemies = enemiesN

	-- Player (ANM idle/move/stop scripts, spawn/death scale, invuln flash) and
	-- focus option orbs.
	if not pl.gameOver then
		local opts
		if pstate == Combat.PLAYER_STATE_SPAWNING then
			local f = clamp((pl.stateTimer or 0) / 30, 0, 1)
			opts = { scaleX = f, scaleY = 2 * (1 - f) + 1, alpha = f, add = true }
		elseif pstate == Combat.PLAYER_STATE_DEAD then
			local f = clamp((pl.stateTimer or 0) / 30, 0, 1)
			opts = { scaleX = 1 - f, scaleY = 3 * f + 1, alpha = 1 - f, add = true }
		elseif pstate == Combat.PLAYER_STATE_INVULNERABLE then
			local t = pl.stateTimer or 0
			if t > 0 and (t % 8) < 2 then
				opts = { flash = true, add = true }
			end
		end
		if opts then
			drawVM("entity", v.playerVM, pl.x, pl.y, opts)
		else
			drawVMDef("entity", v.playerVM, pl.x, pl.y)
		end
		stats.player = true
		if pl.optionState ~= Combat.OPTION_HIDDEN
			and (pstate == Combat.PLAYER_STATE_ALIVE or pstate == Combat.PLAYER_STATE_INVULNERABLE) then
			local o1, o2 = pl.optionPosition[1], pl.optionPosition[2]
			drawVMDef("entity", v.orbs[1], o1.x, o1.y)
			drawVMDef("entity", v.orbs[2], o2.x, o2.y)
		end
	end

	-- Player shots: per-bullet ANM VMs on the active character's sheet
	-- (ReimuA/B: player00 scripts 64..66; MarisaA: player01 64..68;
	-- MarisaB: player01 64 main shot + 69..71 orb lasers).
	local playerBulletsN = 0
	local playerBullets = combat.playerBullets
	if #playerBullets > 0 then
	for i = 1, #playerBullets do
		local b = playerBullets[i]
		if b.active and b.state ~= "collided" then
			local entry = v.playerBulletVMs[b]
			if entry and entry.vm then
				drawVMDef("entity", entry.vm, b.x, b.y)
			end
			playerBulletsN = playerBulletsN + 1
		end
	end
	end
	stats.playerBullets = playerBulletsN

	local sheetEpoch = SU.sheetEpoch
	SU.drawLasers(v, combat, stats, drawCounts, sheetEpoch)

	-- Enemy bullets (template scripts/sprites, spawn-effect states 2..4 and
	-- donut fade state 5 driven by per-bullet ANM VMs).
	local pool = combat.enemyBullets
	local templates = v.templates
	local dc = drawCounts
	-- Resolve all bullet template sheet pools once per sheet epoch (0.55.0):
	-- removes per-bullet pool/epoch checks from the dense bullet loop.
	-- Pools are still lazy texture-wise (no textures until drawn).
	if v.bulletPoolEpoch ~= sheetEpoch then
		v.bulletPoolEpoch = sheetEpoch
		local sheetValid = SU.drawSheetValid
		for ti = 0, 9 do
			local tpl = templates[ti]
			if tpl then
				if sheetValid[tpl.fileKey] then
					tpl.pool = getPool("bullet", tpl.fileKey)
				else
					tpl.pool = nil
				end
			end
		end
		local t0, t9 = templates[0], templates[9]
		local mp = t0 and t0.pool
		local fp = t9 and t9.pool
		local fid = fp and fp.id
		if fid == (mp and mp.id) then fid = nil end
		v.bfMainPool, v.bfMainId = mp, mp and mp.id
		v.bfFxPool, v.bfFxId = fp, fid
	end
	local poolN = #pool
	if not SU.bulletFrameHit(v, templates, pool, poolN) then
	local mainPool = v.bfMainPool
	local mainId = v.bfMainId
	local fxPool = v.bfFxPool
	local fxId = v.bfFxId
	local mainCount = mainId and dc[mainId] or 0
	local fxCount = fxId and dc[fxId] or 0
	local defaultTemplate = templates[0]
	local halfPiMinus = PI * 0.5
	local maxX, maxY = PF_W + 64, PF_H + 64
	local perf = SU.perf
	local pfx, pfy = PF_X, PF_Y
	local enemyBulletsN = 0
	local rcache = v.bulletDrawCache
	if not rcache or v.bulletDrawGenPool ~= templates or v.bulletDrawGenEpoch ~= sheetEpoch then
		rcache = {}
		v.bulletDrawCache = rcache
		v.bulletDrawGenPool = templates
		v.bulletDrawGenEpoch = sheetEpoch
		v.bulletDrawPrefill = 0
	end
	if (v.bulletDrawPrefill or 0) < poolN then
		for j = (v.bulletDrawPrefill or 0) + 1, poolN do
			if not rcache[j] then rcache[j] = {} end
		end
		v.bulletDrawPrefill = poolN
	end
	local mainItems = mainPool and mainPool.items
	local fxItems = fxPool and fxPool.items
	local tokenSeq = SU.bulletTokenSeq or 0
	local pointUpdatesN = 0
	local hasNonFast = false
	local usedOtherPool = false
	local startMain, startFx = mainCount, fxCount
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active then
			local bx, by = b.x, b.y
			if bx > -64 and bx < maxX and by > -64 and by < maxY then
				if b.state == 1 then
					-- Per-bullet resolved draw cache (0.57.0, numeric array 0.58.0)
					-- + per-texture state token (0.58.0): when the cached
					-- resolution/angle/state is unchanged and the pooled texture
					-- still carries the same token, all size/UV/tint/blend/
					-- rotation/show guards are already proven and only the
					-- position check remains.
					-- [2]=sprite [3]=col [4]=info [5]=rot [6]=angle
					-- [7]=token [8]=pool [9]=pid [10]=items [11]=layer
					-- [12]=xOff [13]=yOff [14]=rawAngle
					local rc = rcache[i]
					local rawSprite = b.sprite
					local rawCol = b.spriteOffset or b.color or 0
					local info = rc[4]
					if rawSprite == 7 or rc[2] ~= rawSprite or rc[3] ~= rawCol then
						local tpl = templates[rawSprite] or defaultTemplate
						local color = rawCol
						if color % 1 ~= 0 then color = floor(color) end
						local sprites = tpl.sprites
						local spriteId
						if rawSprite == 7 then
							if (b.age or 0) < 5 and color > 0 and sprites[tpl.baseSprite + color] then
								spriteId = tpl.baseSprite + color
							else
								spriteId = tpl.baseSprite + floor(((b.age or 0) % 20) / 5)
							end
						else
							spriteId = tpl.baseSprite + color
							if not sprites[spriteId] then spriteId = tpl.baseSprite end
						end
						local tplPool = tpl.pool
						local got = false
						if tplPool then
							local infos = tpl.infos
							local vinfo = infos[spriteId]
							if vinfo == nil then
								vinfo = SU.spriteLookup(tpl.file, spriteId) or false
								infos[spriteId] = vinfo
							end
							got = vinfo
						end
						rc[2] = rawSprite
						rc[3] = rawCol
						rc[8] = tplPool
						rc[4] = got
						local rot = tpl.autoRotate ~= 0
						rc[5] = rot
						if got then
							rc[9] = tplPool.id
							rc[10] = tplPool.items
							rc[11] = tplPool.layer
							rc[12] = pfx - got.hw
							rc[13] = pfy - got.hh
							if rot then
								local ra = b.angle or 0
								rc[14] = ra
								rc[6] = ra - halfPiMinus
							else
								rc[14] = 0
								rc[6] = 0
							end
							tokenSeq = tokenSeq + 1
							rc[7] = tokenSeq
						end
						info = got
					end
					if info then
						local token = rc[7]
						if rc[5] then
							local ra = b.angle or 0
							if ra ~= rc[14] then
								rc[14] = ra
								rc[6] = ra - halfPiMinus
								tokenSeq = tokenSeq + 1
								token = tokenSeq
								rc[7] = token
							end
						end
						local pid = rc[9]
						local n, tex
						if pid == mainId then
							n = mainCount + 1
							mainCount = n
							tex = mainItems[n]
						elseif pid == fxId then
							n = fxCount + 1
							fxCount = n
							tex = fxItems[n]
						else
							usedOtherPool = true
							n = dc[pid] + 1
							dc[pid] = n
							tex = rc[10][n]
						end
						if not tex then
							tex = poolTake(rc[8], n)
						end
						if tex then
							local px, py = rc[12] + bx, rc[13] + by
							if tex._px ~= px or tex._py ~= py then
								tex._py = py
								tex._px = px
								tex:SetPoint("TOPLEFT", rc[11], "TOPLEFT", px, -py)
								pointUpdatesN = pointUpdatesN + 1
							end
							if tex._bToken ~= token then
								local angle = rc[6]
								if tex._fastInfo ~= info then
									local w, h = info.w, info.h
									if tex._w ~= w or tex._h ~= h then
										tex._w, tex._h = w, h
										tex:SetSize(w, h)
										perf.sizeUpdates = perf.sizeUpdates + 1
									end
									local u0, v0, u1, v1 = info.u0, info.v0, info.u1, info.v1
									if tex._u0 ~= u0 or tex._v0 ~= v0 or tex._u1 ~= u1 or tex._v1 ~= v1 then
										tex._u0, tex._v0, tex._u1, tex._v1 = u0, v0, u1, v1
										tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
										perf.texcoordUpdates = perf.texcoordUpdates + 1
									end
									tex._fastInfo = info
								end
								if tex._fastTint ~= 1 then
									if tex._cr ~= 1 or tex._cg ~= 1 or tex._cb ~= 1 or tex._ca ~= 1 then
										tex._cr, tex._cg, tex._cb, tex._ca = 1, 1, 1, 1
										tex:SetVertexColor(1, 1, 1, 1)
										perf.colorUpdates = perf.colorUpdates + 1
									end
									tex._fastTint = 1
								end
								if tex._wantBlend ~= "BLEND" then
									tex._wantBlend = "BLEND"
									perf.blendUpdates = perf.blendUpdates + 1
									if tex.SetBlendMode then
										local ok = pcall(tex.SetBlendMode, tex, "BLEND")
										if not ok then
											pcall(tex.SetBlendMode, tex, "BLEND")
											tex._wantBlend = "BLEND"
										end
									end
								end
								if tex._rot ~= angle then
									tex._rot = angle
									perf.rotationUpdates = perf.rotationUpdates + 1
									if rotationSupported and tex.SetRotation then
										local ok = pcall(tex.SetRotation, tex, angle)
										if not ok then rotationSupported = false end
									end
								end
								if not tex._shown then
									tex._shown = true
									tex:Show()
									perf.showUpdates = perf.showUpdates + 1
								end
								tex._bToken = token
							end
						end
					end
				else
					local entry = v.bulletVMs[b]
					if entry and entry.vm and not entry.vm.finished then
						hasNonFast = true
						-- Non-fast bullet VMs share the bullet template pools;
						-- flush/refresh the local pool counters around drawVM so
						-- the two draw paths never overlap pooled texture slots.
						if mainId then dc[mainId] = mainCount end
						if fxId then dc[fxId] = fxCount end
						drawVM("bullet", entry.vm, bx, by)
						if mainId then mainCount = dc[mainId] or 0 end
						if fxId then fxCount = dc[fxId] or 0 end
					end
				end
				enemyBulletsN = enemyBulletsN + 1
			end
		end
	end
	SU.bulletTokenSeq = tokenSeq
	if pointUpdatesN > 0 then perf.pointUpdates = perf.pointUpdates + pointUpdatesN end
	if mainId then dc[mainId] = mainCount end
	if fxId then dc[fxId] = fxCount end
	stats.enemyBullets = enemyBulletsN
	SU.bulletFrameEnd(v, templates, pool, poolN, startMain, startFx, mainId, fxId, mainPool, fxPool, mainCount, fxCount, sheetEpoch, enemyBulletsN, stats, dc, hasNonFast, usedOtherPool)

	end

	-- Bomb viewport darkening (all four bombs) + shot-type sprites.
	if combat.bomb and combat.bomb.active then
		local t = combat.bomb.timer or 0
		local dur = combat.bomb.duration or 300
		local dark
		if t < 60 then
			dark = floor((t * 176) / 60)
		elseif t >= dur - 60 then
			dark = floor(((dur - t) * 176) / 60)
			if dark < 0 then dark = 0 end
		else
			dark = 176
		end
		if dark > 0 then
			bombDark:SetAlpha(dark / 255)
			if not SU.bombDarkShown then SU.bombDarkShown = true; bombDark:Show() end
		else
			if SU.bombDarkShown then SU.bombDarkShown = false; bombDark:Hide() end
		end
		local key = combat.shotKey or 0
		if key == 0 then
			for i = 0, Combat.REIMU_A_PROJECTILES - 1 do
				local p = combat.bomb.projectiles[i]
				local entry = v.bombVMs[i]
				if p and p.state ~= 0 and entry then
					for b = 1, 4 do
						local vm = entry.vms[b]
						if vm and not vm.finished then
							drawVM("fx", vm, p.x + vm.posOffsetX, p.y + vm.posOffsetY)
						end
					end
				end
			end
		elseif v.bombOther and v.bombOther.key == key then
			local vms = v.bombOther.vms
			local positions = combat.bomb.positions or {}
			if key == 1 then
				-- Four sweeping beams; combat already includes the ANM posOffset.
				for i = 1, 4 do
					local vm, p = vms[i], positions[i - 1]
					if vm and p and not vm.finished then
						drawVM("fx", vm, p.x, p.y, nil)
						stats.bombSprites = (stats.bombSprites or 0) + 1
					end
				end
			elseif key == 2 then
				-- Eight star sprites with the two trailing ghosts.
				for i = 1, 8 do
					local vm, p = vms[i], positions[i - 1]
					local vel = combat.bomb.velocities and combat.bomb.velocities[i - 1]
					if vm and p and not vm.finished then
						drawVM("fx", vm, p.x, p.y, { scaleX = 3.2, scaleY = 3.2 })
						if vel then
							drawVM("fx", vm, p.x - vel.x * 6 - 32, p.y - vel.y * 6 - 32, { scaleX = 2.2, scaleY = 2.2 })
							drawVM("fx", vm, p.x - vel.x * 10, p.y - vel.y * 10, { scaleX = 1.0, scaleY = 1.0 })
						end
						stats.bombSprites = (stats.bombSprites or 0) + 1
					end
				end
			elseif key == 3 then
				-- Master Spark orbs orbit the live player position.
				for i = 1, 4 do
					local vm = vms[i]
					if vm and not vm.finished then
						local spriteAngle = (((PI / 5) * (i - 1)) / 3.0 - PI) + ((2 * PI) / 5)
						local h = (vm.sprite and vm.sprite.h or 94) * (vm.scaleY or 1)
						local px = pl.x + cos(spriteAngle) * h / 2
						local py = pl.y + sin(spriteAngle) * h / 2
						drawVM("fx", vm, px, py, nil)
						stats.bombSprites = (stats.bombSprites or 0) + 1
					end
				end
			end
		end
	else
		if SU.bombDarkShown then SU.bombDarkShown = false; bombDark:Hide() end
	end

	SU.renderTail(v, sim, pl, stats, P, bgInfo, dlgOn)
end

------------------------------------------------------------------------ settings panel API
function Play.IsSettingsOpen()
	return settingsUI.panel ~= nil and settingsUI.panel:IsShown()
end

function Play.RefreshSettings()
	Play.RefreshLayoutScale()
	SU.refreshSettingsLabels()
	SU.syncFps()
	if T.Settings and T.Settings.SyncLowGraphics then
		T.Settings.SyncLowGraphics(frame ~= nil and frame:IsShown() and phase ~= "hidden")
	end
	SU.refreshFooterSafe()
end

function Play.RefreshMenu()
	if not frame then return end
	refreshStageLabels()
	if phase == "menu" and overlay and overlay:IsShown() then
		local sid, shortName = stageInfo()
		showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
			menuDescription(sid, shortName),
			SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
		SU.refreshFooterSafe()
	elseif phase == "gameover" and SU.continueRunBtn then
		local canContinue = saveState.practice == true and SU.practiceSetting() == true
			and sim and sim.practice == true and not SU.isReplayActive()
		SU.setMainCardState("continueRun", SU.continueRunBtn, canContinue)
		refreshSetupChoice()
	else
		refreshSetupChoice()
	end
end

function Play.OpenSettings()
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	if not settingsUI.panel then return false end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	SU.refreshSettingsLabels()
	settingsUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseSettings()
	if settingsUI.panel then settingsUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.ToggleSettings()
	if Play.IsSettingsOpen() then return Play.CloseSettings() end
	return Play.OpenSettings()
end

function Play.IsReplaysOpen()
	return replayUI.panel ~= nil and replayUI.panel:IsShown()
end

function Play.OpenReplays()
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	if not replayUI.panel then return false end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	replayUI.index = 1
	SU.refreshReplayPanel()
	replayUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseReplays()
	if replayUI.panel then replayUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.RefreshReplays()
	if replayUI.panel and replayUI.panel:IsShown() then SU.refreshReplayPanel() end
end

function Play.ToggleReplays()
	if Play.IsReplaysOpen() then return Play.CloseReplays() end
	return Play.OpenReplays()
end

------------------------------------------------------------------------ leaderboard panel API
function Play.IsLeaderboardOpen()
	return SU.boardUI.panel ~= nil and SU.boardUI.panel:IsShown()
end

function Play.OpenLeaderboard(board, opts)
	opts = opts or {}
	if not buildUI() then return false end
	if phase == "hidden" then
		if not Play.Open() then return false end
	end
	if phase == "playing" then Play.Pause("paused") end
	local ui = SU.boardUI
	if not ui.panel then return false end
	if board == "guild" or board == "server" then
		ui.board = board
		ui.page = 1
		ui.flash = nil
	end
	if opts.campaign then
		if ui.stage and (ui.stage or 0) ~= 0 then ui.lastStage = ui.stage end
		ui.stage = 0
		if ui.diff == 4 or ui.diff == nil then ui.diff = 1 end
	elseif not ui.stage or ui.stage < 0 or ui.stage > 7 then
		local sid = activeStageId or 1
		if sid < 1 or sid > 7 then sid = 1 end
		ui.stage = sid
	end
	if not ui.diff or ui.diff < 0 or ui.diff > 4 then
		ui.diff = ui.stage == 7 and 4 or ui.stage == 0 and 1 or (activeDifficulty or 1)
	end
	if ui.stage == 7 then ui.diff = 4 elseif ui.diff == 4 then ui.diff = 1 end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	if ui.board == "server" and T.Leaderboard and T.Leaderboard.ShareEnabled and T.Leaderboard.ShareEnabled()
		and T.Leaderboard.JoinServerChannel then
		T.Leaderboard.JoinServerChannel()
	end
	ui.panel:Show()
	if ui.panel.EnableKeyboard then ui.panel:EnableKeyboard(true) end
	SU.syncMainCardVisibility()
	SU.refreshBoardPanel()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseLeaderboard()
	local ui = SU.boardUI
	if ui.panel then
		if ui.panel.EnableKeyboard then ui.panel:EnableKeyboard(false) end
		ui.panel:Hide()
	end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.RefreshLeaderboard()
	if Play.IsLeaderboardOpen() then SU.refreshBoardPanel() end
end

function Play.ToggleLeaderboard(board)
	if Play.IsLeaderboardOpen() then return Play.CloseLeaderboard() end
	return Play.OpenLeaderboard(board)
end

function Play.RequestLeaderboardRefresh()
	local ui = SU.boardUI
	local board = ui.board or "guild"
	local ok, err = false, nil
	if T.Leaderboard and T.Leaderboard.RequestSync then
		ok, err = T.Leaderboard.RequestSync(board)
	end
	if ok then
		ui.flash = "Request queued (" .. board .. ")"
	elseif err == "sharing off" then
		ui.flash = "Sharing is off - cached entries only"
	else
		ui.flash = "Request throttled - try again shortly"
	end
	SU.refreshBoardPanel()
	return ok, err
end

function Play.SelectLeaderboardRow(index)
	if not Play.IsLeaderboardOpen() then return false end
	return SU.boardSelectRow(index)
end

function Play.CancelLeaderboardReplayFetch()
	return SU.boardCancelFetch()
end

-- Select a row (default current selection / 1) and watch/fetch its replay.
-- Opens the board panel when hidden; prints/returns the resulting status.
function Play.WatchLeaderboardRow(index)
	local ui = SU.boardUI
	if index ~= nil then
		index = tonumber(index)
		if not index or index ~= floor(index) or index < 1 then return false, "invalid row" end
		if not Play.IsLeaderboardOpen() then
			if not Play.OpenLeaderboard() then return false, "open failed" end
		end
		SU.refreshBoardPanel()
		local n = ui.lastQuery and ui.lastQuery.rows and #ui.lastQuery.rows or 0
		if index > n then
			ui.flash = "No row selected"
			SU.refreshBoardPanel()
			return false, "no row", ui.flash
		end
		ui.selected = index
		SU.refreshBoardPanel()
	elseif not Play.IsLeaderboardOpen() then
		if not Play.OpenLeaderboard() then return false, "open failed" end
	end
	local ok, info = SU.boardWatchSelected()
	return ok, info, ui.flash
end

function Play._GetReplayVerification()
	local active = replayUI.verify
	local out = nil
	if active then
		out = {
			active = true, board = active.board, key = active.key,
			name = active.name, realm = active.realm,
			stage = active.stage, diff = active.diff,
			reportedScore = active.reportedScore, replayScore = active.replayScore,
			checksum = active.checksum,
		}
	end
	return out, replayUI.lastVerification
end

------------------------------------------------------------------------ inspection (tests)
function Play.IsShown()
	return frame ~= nil and frame:IsShown()
end

function Play._GetFrame() return frame end
function Play._GetContentFrame() return SU.layout.window end
function Play._GetLayoutBackdrop() return SU.layout.frameBg end
function Play._GetView() return view end
function Play._GetHudFrame() return SU.layout.hud end
function Play._GetCharFrame() return SU.layout.char end
function Play._GetCharUI() return SU.charUI end
function Play._GetHeaderFrame() return SU.layout.header end
function Play._GetFooterFrame() return SU.layout.footer end
function Play._GetChromeFrame() return SU.layout.chrome end
function Play._GetChromeLayout()
	local lay = SU.chrome and SU.chrome.layout
	return lay or {}
end
function Play._GetChromeWidgets()
	return {
		title = SU.chrome and SU.chrome.title or nil,
		badge = SU.chrome and SU.chrome.badge or nil,
		status = SU.chrome and SU.chrome.status or nil,
		fps = SU.chrome and SU.chrome.fps or nil,
		buttons = SU.chrome and SU.chrome.buttons or {},
		frame = SU.layout.chrome,
		bg = SU.layout.chromeBg,
	}
end
function Play._GetLayoutScale() return layoutScale end
function Play._GetPhase() return phase end
function Play._GetSim() return sim end
function Play._GetCombat() return combat end
function Play._GetButtons()
	return {
		resume = cardResume, restart = cardRestart, close = cardClose,
		continue = cardContinue, continueRun = SU.continueRunBtn, practice = SU.practiceBtn, mode = SU.modeBtn,
		stagePrev = stagePrevBtn, stageNext = stageNextBtn,
		shotPrev = shotPrevBtn, shotNext = shotNextBtn,
		diffPrev = diffPrevBtn, diffNext = diffNextBtn,
		pause = pauseBtn, restartFooter = restartBtn, closeFooter = closeBtn,
		slotsFooter = SU.slotUI.footerBtn,
		settingsFooter = settingsUI.footerBtn, replaysFooter = replayUI.footerBtn,
		musicFooter = SU.musicUI.footerBtn, endingFooter = SU.endingUI.footerBtn,
		boardFooter = SU.boardUI.buttons.footer,
		ending = SU.endingUI.cardBtn,
	}
end
function Play._GetMusicButtons()
	return {
		footer = SU.musicUI.footerBtn,
		panel = SU.musicUI.panel,
		title = SU.musicUI.title,
		desc = SU.musicUI.desc,
		count = SU.musicUI.countLabel,
		prev = SU.musicUI.buttons.prev,
		next = SU.musicUI.buttons.next,
		play = SU.musicUI.buttons.play,
		back = SU.musicUI.buttons.back,
	}
end
function Play._GetMusicState()
	local ui = SU.musicUI
	return {
		open = Play.IsMusicRoomOpen(),
		index = ui.index,
		playing = ui.playing,
		currentPath = ui.currentPath,
		trackCount = #ui.tracks,
	}
end
function Play._GetEndingButtons()
	return {
		footer = SU.endingUI.footerBtn,
		card = SU.endingUI.cardBtn,
		panel = SU.endingUI.panel,
		title = SU.endingUI.title,
		pageTitle = SU.endingUI.pageTitle,
		body = SU.endingUI.body,
		counter = SU.endingUI.counter,
		note = SU.endingUI.note,
		prev = SU.endingUI.buttons.prev,
		next = SU.endingUI.buttons.next,
		back = SU.endingUI.buttons.back,
	}
end
function Play._GetEndingState()
	local ui = SU.endingUI
	local data = ui.data
	return {
		open = Play.IsEndingOpen(),
		kind = ui.kind,
		page = ui.page,
		pageCount = (data and type(data.pages) == "table") and #data.pages or 0,
		availableKind = ui.availableKind,
		title = data and data.title or nil,
	}
end
function Play._GetSaveSlotButtons()
	return {
		footer = SU.slotUI.footerBtn,
		panel = SU.slotUI.panel,
		title = SU.slotUI.title,
		desc = SU.slotUI.desc,
		count = SU.slotUI.countLabel,
		nameLabel = SU.slotUI.nameLabel,
		nameInput = SU.slotUI.nameInput,
		switch = SU.slotUI.buttons.switch,
		new = SU.slotUI.buttons.new,
		clear = SU.slotUI.buttons.clear,
		delete = SU.slotUI.buttons.delete,
		rename = SU.slotUI.buttons.rename,
		prev = SU.slotUI.buttons.prev,
		next = SU.slotUI.buttons.next,
		back = SU.slotUI.buttons.back,
	}
end
function Play._GetSaveSlotState()
	return {
		open = Play.IsSaveSlotsOpen(),
		index = SU.slotUI.index,
	}
end
function Play._GetReplayButtons()
	return {
		footer = replayUI.footerBtn,
		panel = replayUI.panel,
		title = replayUI.title,
		nameLabel = replayUI.nameLabel,
		nameInput = replayUI.nameInput,
		desc = replayUI.desc,
		count = replayUI.countLabel,
		play = replayUI.buttons.play,
		clear = replayUI.buttons.clear,
		delete = replayUI.buttons.delete,
		rename = replayUI.buttons.rename,
		prev = replayUI.buttons.prev,
		next = replayUI.buttons.next,
		back = replayUI.buttons.back,
	}
end
function Play._GetReplayResult()
	return replayUI.lastResult
end
function Play._GetReplayState()
	return {
		mode = replayUI.mode,
		committed = replayUI.committed,
		record = replayUI.record,
		hasRecorder = replayUI.recorder ~= nil,
	}
end
function Play._GetSettingsButtons()
	return {
		footer = settingsUI.footerBtn,
		title = settingsUI.title,
		music = settingsUI.buttons.music, sfx = settingsUI.buttons.sfx,
		autoOpen = settingsUI.buttons.autoOpen, autoClose = settingsUI.buttons.autoClose,
		openOnLogin = settingsUI.buttons.openOnLogin,
		showFps = settingsUI.buttons.showFps,
		autoLowGfx = settingsUI.buttons.autoLowGfx,
		playFullscreen = settingsUI.buttons.playFullscreen,
		fullscreen = settingsUI.buttons.playFullscreen,
		shareLeaderboard = settingsUI.buttons.shareLeaderboard,
		shareboard = settingsUI.buttons.shareLeaderboard,
		back = settingsUI.backBtn, resetKeys = settingsUI.resetBtn,
		keyPrev = function(action) return settingsUI.keyRows[action] and settingsUI.keyRows[action].prev end,
		keyNext = function(action) return settingsUI.keyRows[action] and settingsUI.keyRows[action].next end,
		keyValue = function(action) return settingsUI.keyRows[action] and settingsUI.keyRows[action].value end,
	}
end
function Play._GetSave()
	return SU.currentSave()
end
function Play._GetLastScoreResult()
	return saveState.lastScoreResult
end
function Play._GetStageLabel() return stageSelectLabel and stageSelectLabel:GetText() or "" end
function Play._GetShotLabel() return shotSelectLabel and shotSelectLabel:GetText() or "" end
function Play._GetDifficultyLabel() return diffSelectLabel and diffSelectLabel:GetText() or "" end
function Play._GetTextBackdrops() return { dialogueBox = dialogueBox } end
function Play._IsCapturing() return capturing end
function Play._GetHeld() return held end
function Play._GetMouseZone() return SU.mouseZone end
function Play._GetMouseState()
	return {
		shootHeld = held[SU.MOUSE_SHOOT_KEY] == true,
		bombHeld = held[SU.MOUSE_BOMB_KEY] == true,
		allowed = SU.mouseInputAllowed(),
	}
end
function Play._GetOverlayTitle() return overlayTitle and overlayTitle:GetText() or "" end
function Play._GetOverlayDesc() return overlayDesc and overlayDesc:GetText() or "" end
function Play._GetOverlayBackdrop() return SU.overlayBackdrop end
function Play._GetMainCardWidgets() return SU.mainCardWidgets() end
function Play._GetSubmenuPanels()
	return {
		settings = settingsUI.panel,
		replays = replayUI.panel,
		slots = SU.slotUI.panel,
		music = SU.musicUI.panel,
		ending = SU.endingUI.panel,
		board = SU.boardUI.panel,
	}
end
function Play._GetLeaderboardButtons()
	local ui = SU.boardUI
	return {
		footer = ui.buttons.footer,
		panel = ui.panel,
		title = ui.title,
		tabGuild = ui.buttons.tabGuild, tabServer = ui.buttons.tabServer,
		campaign = ui.buttons.campaign,
		stagePrev = ui.buttons.stagePrev, stageNext = ui.buttons.stageNext,
		stageLabel = ui.stageLabel,
		diffPrev = ui.buttons.diffPrev, diffNext = ui.buttons.diffNext,
		diffLabel = ui.diffLabel,
		rows = ui.rows, highlights = ui.highlights,
		status = ui.status, pageLabel = ui.pageLabel,
		pagePrev = ui.buttons.pagePrev, pageNext = ui.buttons.pageNext,
		refresh = ui.buttons.refresh, share = ui.buttons.share,
		back = ui.buttons.back, note = ui.note,
		watch = ui.watch, cancel = ui.cancel, retry = ui.retry,
		rowButtons = ui.rowButtons,
		selectHighlight = ui.selectHighlight,
	}
end
function Play._GetLeaderboardState()
	local ui = SU.boardUI
	local q = ui.lastQuery
	local rows = {}
	if q and q.rows then
		for i = 1, #q.rows do
			local r = q.rows[i]
			local key = SU.boardVerifyKey(ui.board, r.key, q.stage, q.difficulty)
			local vr = ui.verifyResults[key]
			rows[i] = {
				rank = r.rank, name = r.name, realm = r.realm,
				displayName = r.displayName, class = r.class,
				shot = r.shot, shotName = r.shotName, score = r.score,
				updated = r.updated, isOwn = r.isOwn and true or false,
				key = r.key, replayState = r.replayState or "none",
				replayChecksum = r.replayChecksum,
				verification = (vr and vr.status) or
					(((r.replayState == "checksum failed" or r.replayState == "replay invalid")
						and r.replayState) or nil),
				verificationResult = vr,
			}
		end
	end
	local label, enabled, selRow, selKey, selState = SU.boardWatchStatus(q)
	local fetchState = SU.boardFetchState()
	local selFailure = nil
	if selRow and q then
		selFailure = SU.boardFetchFailure(ui.board, selRow.key, q.stage, q.difficulty)
	end
	local results = {}
	for k, v in pairs(ui.verifyResults) do
		results[k] = T.CopyPlain and T.CopyPlain(v) or v
	end
	return {
		open = Play.IsLeaderboardOpen(),
		board = ui.board, stage = ui.stage, difficulty = ui.diff,
		page = q and q.page or ui.page, pageCount = q and q.pageCount or 1,
		total = q and q.total or 0,
		entryCount = q and q.entryCount or 0,
		recordCount = q and q.recordCount or 0,
		lastSync = q and q.lastSync or 0,
		share = (T.Leaderboard and T.Leaderboard.ShareEnabled and T.Leaderboard.ShareEnabled()) or false,
		rows = rows, flash = ui.flash,
		statusText = ui.status and ui.status:GetText() or "",
		selected = ui.selected or 1,
		selectedRow = selRow,
		watchLabel = label, watchEnabled = enabled == true,
		fetch = fetchState, fetchActive = fetchState.active == true,
		fetchGot = fetchState.got or 0, fetchCount = fetchState.count or 0,
		cancelEnabled = fetchState.active == true,
		retryEnabled = (selFailure ~= nil) and fetchState.active ~= true,
		selectedFailure = selFailure,
		verifyResults = results,
		verificationActive = replayUI.verify ~= nil,
		lastVerification = replayUI.lastVerification,
	}
end
function Play._GetSubmenuLayout() return SU.SUBMENU_LAYOUT end
function Play._GetOverlayLayout()
	local L = SU.OVERLAY_LAYOUT
	local descTop = VIEW_H / 2 - L.descTopOffset
	local function rect(cx, cy, w, h)
		return { left = cx - w / 2, right = cx + w / 2, top = cy + h / 2, bottom = cy - h / 2 }
	end
	return {
		descMaxLines = L.descMaxLines,
		descWidth = L.descWidth,
		descHeight = L.descHeight,
		stageLabelWidth = L.stageLabelWidth,
		stageLabelWidthUsed = SU.measureText(stageSelectLabel and stageSelectLabel:GetText() or "", "GameFontNormal"),
		titleWidthUsed = SU.measureText(overlayTitle and overlayTitle:GetText() or "", "GameFontNormalLarge"),
		descLines = SU.wrapLineCount(overlayDesc and overlayDesc:GetText() or "", L.descWidth, "GameFontNormalSmall"),
		desc = { left = -L.descWidth / 2, right = L.descWidth / 2, top = descTop, bottom = descTop - L.descHeight },
		title = rect(0, L.titleY, L.titleWidth, 24),
		buttons = {
			resume = rect(0, L.startY, L.startW, L.startH),
			restart = rect(0, L.secondY, L.secondW, L.secondH),
			continue = rect(0, L.secondY, L.secondW, L.secondH),
			continueRun = rect(0, L.secondY, L.secondW, L.secondH),
			ending = rect(0, L.secondY, L.secondW, L.secondH),
			close = rect(0, L.closeY, L.closeW, L.closeH),
			stagePrev = rect(-L.stageBtnX, L.stageY, L.stageBtnW, L.stageRowH),
			stageNext = rect(L.stageBtnX, L.stageY, L.stageBtnW, L.stageRowH),
			shotPrev = rect(-L.selectorBtnX, L.shotY, L.selectorBtnW, L.shotRowH),
			shotNext = rect(L.selectorBtnX, L.shotY, L.selectorBtnW, L.shotRowH),
			diffPrev = rect(-L.selectorBtnX, L.diffY, L.selectorBtnW, L.diffRowH),
			diffNext = rect(L.selectorBtnX, L.diffY, L.selectorBtnW, L.diffRowH),
			practice = rect(L.practiceX or -88, L.practiceY, L.practiceW, L.practiceH),
			mode = rect(L.modeX or 88, L.practiceY, L.modeW or L.practiceW, L.practiceH),
		},
		stageLabel = rect(0, L.stageY, L.stageLabelWidth, L.stageRowH),
	}
end
function Play._FitText(text, maxWidth, template)
	return SU.fitText(text, maxWidth, template or "GameFontNormal")
end
function Play._MeasureText(text, template)
	return SU.measureText(text, template or "GameFontNormal")
end
function Play._GetMenuStyle()
	return {
		header = SU.menuHeader and SU.menuHeader:GetText() or "",
		headerShown = SU.menuHeader ~= nil and SU.menuHeader:IsShown(),
		badge = SU.menuBadge and SU.menuBadge:GetText() or "",
		badgeShown = SU.menuBadge ~= nil and SU.menuBadge:IsShown(),
	}
end
function Play._GetStatusText() return statusText and statusText:GetText() or "" end
function Play._GetHud() return hud end
function Play._GetFpsState()
	local enabled = T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps() or false
	return {
		enabled = enabled,
		shown = SU.fps.shown == true,
		tickerShown = SU.fps.tickerShown == true,
		text = SU.fps.label and SU.fps.label:GetText() or "",
		raw = SU.fps.raw or 0,
		timer = SU.fps.timer,
		frames = SU.fps.frames,
		labelVisible = SU.fps.label ~= nil and SU.fps.label:IsShown(),
		label = SU.fps.label,
	}
end
function Play._GetDialogueShown() return dialogueBox ~= nil and dialogueBox:IsShown() end
function Play._GetVisual() return visual end
function Play._GetStageId() return activeStageId end
function Play._GetStage() return stageData end
function Play._GetRenderStats()
	local s = lastRenderStats
	if s and s._pPoint ~= nil then
		local P = SU.perf
		local bi = s._bgInfo
		if bi then
			s.bgCoarsened = bi.coarsened
			s.bgDropped = bi.dropped
			s.bgRefined = bi.refined
			s.bgCulled = bi.culled
			s.bgInstCulled = bi.instancesCulled
			s.bgBudget = Bg.CELL_BUDGET
			s.bgTolerance = Bg.CELL_TOLERANCE
			s.bgSubstepTolerance = Bg.SUBSTEP_TOLERANCE
		end
		s.hudFormats = P.hudFormats - s._pHud
		s.textUpdates = P.textUpdates - s._pText
		s.poolCreated = P.poolCreated - s._pPool
		s.drawCalls = P.drawCalls - s._pDraw
		s.apiPoint = P.pointUpdates - s._pPoint
		s.apiSize = P.sizeUpdates - s._pSize
		s.apiTexCoord = P.texcoordUpdates - s._pTC
		s.apiColor = P.colorUpdates - s._pVC
		s.apiBlend = P.blendUpdates - s._pBlend
		s.apiRotate = P.rotationUpdates - s._pRot
		s.apiShow = P.showUpdates - s._pShow
		s.apiHide = P.hideUpdates - s._pHide
		s.poolCapped = (P.poolCapped or 0) - s._pCapped
	end
	return s
end
function Play._GetPerfMetrics()
	local p, tb = SU.perf, SU.bgTotals
	p.bgCellsTotal = tb[1]
	p.bgDrawnTotal = tb[2]
	p.bgFogAddTotal = tb[3]
	p.bgCoarsenedTotal = tb[4]
	p.bgDroppedTotal = tb[5]
	p.bgRefinedTotal = tb[6]
	p.bgCulledTotal = tb[7]
	p.bgInstCulledTotal = tb[8]
	return p
end
function Play.ResetPerf()
	for k, v in pairs(SU.perf) do
		if type(v) == "number" then SU.perf[k] = 0 end
	end
	local tb = SU.bgTotals
	for i = 1, 8 do tb[i] = 0 end
end
function Play.GetPerfSummary()
	local p = Play._GetPerfMetrics()
	local f = p.frames > 0 and p.frames or 1
	local g = SU.gc
	local s = Play.GetGCState()
	local fpsOn = T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps() or false
	return string.format(
		"Render perf: renderFps=%.1f showFps=%s frames=%d bgCells=%.1f/f bgDrawn=%.1f/f bgFogAdd=%.1f/f " ..
		"bgCulled=%.1f/f bgInstCulled=%.1f/f " ..
		"bgCoarsened=%d bgDropped=%d bgRefined=%d " ..
		"drawCalls=%.1f/f point=%.1f/f size=%.1f/f texcoord=%.1f/f color=%.1f/f " ..
		"blend=%.1f/f rotate=%.1f/f show=%.1f/f hide=%.1f/f text=%.2f/f poolCreated=%d poolCapped=%d " ..
		"hudFmt=%.2f/f footerFmt=%d footerSkipped=%d " ..
		"gcRuns=%d gcFreedPools=%d gcFreedTextures=%d gcFreedWarm=%d gcFreedBgJobs=%d " ..
		"livePools=%d liveTextures=%d liveFrames=%d liveRegions=%d luaKB=%.0f baselineKB=%.0f",
		SU.fps.raw or 0, fpsOn and "on" or "off",
		p.frames, p.bgCellsTotal / f, p.bgDrawnTotal / f,
		(p.bgFogAddTotal or 0) / f, (p.bgCulledTotal or 0) / f,
		(p.bgInstCulledTotal or 0) / f, p.bgCoarsenedTotal, p.bgDroppedTotal,
		(p.bgRefinedTotal or 0),
		p.drawCalls / f, p.pointUpdates / f, p.sizeUpdates / f, p.texcoordUpdates / f,
		p.colorUpdates / f, p.blendUpdates / f, p.rotationUpdates / f, p.showUpdates / f,
		p.hideUpdates / f, p.textUpdates / f, p.poolCreated, p.poolCapped or 0,
		p.hudFormats / f, p.footerFormats, p.footerSkips,
		g.runs, g.freedPools, g.freedTextures, g.freedWarm, g.freedBgJobs,
		s.livePools or 0, s.liveTextures or 0, s.liveFrames or 0, s.liveRegions or 0,
		s.luaKB or 0, s.baselineKB or 0)
end
function Play._GetGCState() return Play.GetGCState() end
function Play._GetTexturePools() return pools end
function Play._GetRenderCaches()
	return {
		poolLookup = SU.poolLookup,
		allPools = SU.allPools,
		allPoolCount = SU.allPoolCount,
		drawSheetValid = SU.drawSheetValid,
		drawSheetPath = SU.drawSheetPath,
		sheetEpoch = SU.sheetEpoch,
		spriteLookup = SU.spriteLookup,
		spriteCache = SU.spriteCache,
		hudCache = SU.hudCache,
		footerCache = SU.footerCache,
		fileCacheKey = SU.fileCacheKey,
		compareBgQuads = SU.compareBgQuads,
		sortBackgroundCells = SU.sortBackgroundCells,
		drawBackgroundCells = SU.drawBackgroundCells,
		bgSortScratch = SU.bgSortScratch,
		bulletFrame = SU.bulletFrame,
		itemFrame = SU.itemFrame,
		fxSnap = SU.fxSnap,
		laserDrawCache = SU.laserDrawCache,
		drawLasers = SU.drawLasers,
		tileCache = SU.tileCache,
	}
end
function Play._GetPreloadStats() return preloadStats end
function Play._GetStageLoadState()
	local sl = SU.stageLoad
	local copy = {
		active = sl.active == true, stage = sl.stage,
		poolTotal = sl.poolTotal or 0, poolDone = sl.poolDone or 0,
		jobsTotal = sl.jobsTotal or 0, jobsDone = sl.jobsDone or 0,
		frames = sl.frames or 0, totalOps = sl.totalOps or 0,
		lastFrameOps = sl.lastFrameOps or 0, maxFrameOps = sl.maxFrameOps or 0,
		flushOps = sl.flushOps or 0, budget = SU.STAGE_LOAD_BUDGET,
		lastStage = sl.lastStage,
	}
	if type(sl.lastResult) == "table" then
		local r = {}
		for k, v in pairs(sl.lastResult) do r[k] = v end
		copy.lastResult = r
	end
	return copy
end
function Play._GetStageSwitchStats()
	local copy = {}
	for k, v in pairs(SU.stageSwitch) do
		if k == "byKind" then
			local bk = {}
			for kk, vv in pairs(v) do
				local c = {}
				for a, b in pairs(vv) do c[a] = b end
				bk[kk] = c
			end
			copy.byKind = bk
		elseif k == "last" and type(v) == "table" then
			local c = {}
			for a, b in pairs(v) do c[a] = b end
			copy.last = c
		else
			copy[k] = v
		end
	end
	return copy
end
function Play._GetWarmTextures() return warmTextures end
function Play._GetMemStats(collect)
	if collect then
		SU.collectNow()
		SU.refreshMem(true)
	end
	local live = SU.countLiveResources()
	local m = SU.mem
	return {
		luaKB = m.luaKB, baselineKB = m.baselineKB, addonKB = m.addonKB,
		liveFrames = live.liveFrames, liveRegions = live.liveRegions,
		livePools = live.livePools, liveTextures = live.liveTextures,
		warmTextures = live.warmTextures, bgJobs = live.bgJobs,
		spriteFiles = live.spriteFiles, sheetEntries = live.sheetEntries,
		hudKeys = live.hudKeys, footerKeys = live.footerKeys,
		anmLoaded = live.anmLoaded, simLoaded = sim ~= nil,
		stageLoaded = stageData ~= nil,
	}
end
function Play._GetPoolCaps() return SU.POOL_CAPS, SU.POOL_CAP_DEFAULT end
function Play._GetPlayerVM() return visual and visual.playerVM or nil end

return Play
