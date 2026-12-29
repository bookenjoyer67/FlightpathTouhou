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
-- The stage_layout/dialogue/ui/saves modules loaded before this file hold the
-- moved UI/layout/dialogue/save functions. Their top-level SU/Play definitions
-- leave lightweight `key = false`/`key = nil` placeholders at the original
-- source positions below (real definitions are installed at the end of this
-- file) so Lua 5.1's table hash layout and hot-path lookup cost stay identical.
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
-- Replay export copy dialog state (dedicated multiline scrollable EditBox
-- popup above the replay panel; kept in a table for the 200-local limit).
SU.exportUI = {
	frame = nil, panel = nil, scroll = nil, bg = nil, scrollBg = nil,
	input = nil, title = nil, info = nil, hint = nil, buttons = {},
	index = nil, line = nil, charCount = 0, lines = 1,
	contentHeight = 0, editW = 560, editH = 232, viewW = 560, viewH = 232,
	pendingFocus = false,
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

-- Moved module entry points (installed at the end of this file; forwarded here
-- so existing closures keep local call sites without module lookup overhead).
local startSpellcardVisuals, startBombVisuals, syncDialogueState, stepDialogueState, drawDialogueState, hideDialogue
local menuDescription, refreshSetupLabels, buildUI, refreshStageLabels, showCard, refreshFooter

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function persistSelection(key, value)
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) == "table" and type(db.play) == "table" then
		if db.play[key] ~= value then
			db.play[key] = value
			if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("selection") end
		end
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

SU.advanceDialogue = false

function SU.selectableStages()
	local all = Play.ListStages and Play.ListStages() or {}
	if SU.extraUnlocked() then return all end
	local out = {}
	for i = 1, #all do
		if SU.stageAllowed(all[i]) then out[#out + 1] = all[i] end
	end
	return out
end

SU.startLabel = false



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

SU.saveStageExists = false
SU.currentSave = false
SU.saveSummaryLine = false
SU.saveSummary = false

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

SU.hudTag = false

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

SU.diffKeyFor = false
SU.highScoreForSelection = false
SU.updateHudHigh = false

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

SU.scoreSummaryLines = false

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

SU.scoreResultLines = false

SU.measureText = false
SU.fitText = false
SU.wrapLineCount = false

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
SU.uiSize = false
SU.layoutMetrics = false
SU.HUD_WINDOWED_POS = false
SU.HUD_EXTRA_WIDGETS = false
SU.hudVisibleWanted = false
SU.sidePanelMetrics = false
SU.applyHudLayout = false
SU.chrome = false
SU.CHROME_BUTTON_KEYS = false
SU.CHROME_BUTTON_WINDOWED = false
SU.updateHeaderTitle = false
SU.applyChromeLayout = false
SU.applyCharLayout = false
SU.syncHudDecor = false
SU.applyLayout = false
SU.CHAR_PROFILES = false
SU.refreshCharPanel = false
SU.charVisibleApplied = nil
SU.syncCharVisibility = false
Play.RefreshLayoutScale = false
Play.IsFullscreen = false
Play.SetFullscreen = false
Play.ToggleFullscreen = false
Play.ViewToScreen = false
Play.ScreenToView = false
Play.ScreenToPlayfield = false
Play.OverlayToScreen = false
Play.ScreenToOverlay = false
Play.HudToScreen = false
Play.ScreenToHud = false
Play.CharToScreen = false
Play.ScreenToChar = false
Play.ChromeToScreen = false
Play.ScreenToChrome = false
Play.FooterToScreen = false
Play.HeaderToScreen = false
SU.copyLayoutRect = false
Play._GetLayoutState = false

SU.OVERLAY_LAYOUT = false
SU.HUD_WIDGETS = false
SU.setHudVisible = false
SU.SUBMENU_LAYOUT = false
SU.mainCardWidgets = false
SU.anySubmenuOpen = false
SU.setMainCardState = false
SU.syncMainCardVisibility = false
SU.configureSubmenuPanel = false

SU.SETTING_TOGGLES = false
SU.settingToggleValue = false
SU.fpsClock = false
SU.setFpsText = false
SU.resetFpsWindow = false
SU.syncFps = false
SU.fpsTick = false
SU.refreshKeyHints = false
SU.applyToggleSetting = false
SU.refreshSettingsLabels = false
SU.buildSettingsWidgets = false
SU.refreshReplayPanel = false
SU.buildReplayWidgets = false
SU.buildReplayExportWidgets = false
SU.openReplayExportDialog = false
SU.closeReplayExportDialog = false
SU.hideReplayExportDialog = false
SU.setReplayExportText = false
SU.focusReplayExportInput = false
SU.scheduleReplayExportFocus = false
SU.scrollReplayExport = false

SU.refreshSlotPanel = false
SU.buildSlotWidgets = false

SU.musicTracks = false
SU.musicTrackIndex = false
SU.refreshMusicRoom = false
SU.selectMusicTrack = false
SU.buildMusicWidgets = false
SU.refreshEndingPanel = false
SU.buildEndingWidgets = false
SU.boardQuery = false
SU.boardVerifyKey = false
SU.boardReplayMarker = false
SU.boardFetchState = false
SU.boardFetchFailure = false
SU.boardWatchStatus = false
SU.refreshBoardPanel = false
SU.boardSelectRow = false
SU.boardWatchSelected = false
SU.boardRetrySelected = false
SU.boardCancelFetch = false
SU.boardSetTab = false
SU.boardCycleStage = false
SU.boardToggleCampaign = false
SU.boardCycleDiff = false
SU.boardSetPage = false
SU.boardToggleShare = false
SU.buildBoardWidgets = false
local function stopMusicNow()
	if currentMusic then
		currentMusic = nil
		if type(StopMusic) == "function" then pcall(StopMusic) end
	end
end



------------------------------------------------------------------------ capture / phases
function Play.StopCapture()
	if frame then frame:EnableKeyboard(false) end
	capturing = false
	if SU.releaseMouseInput then SU.releaseMouseInput() end
	if SU.releaseGamepadInput then SU.releaseGamepadInput() end
	if SU.stopRumble then SU.stopRumble() end
	held = {}
end

function Play.StartCapture()
	if SU.stopRumble then SU.stopRumble() end
	if SU.releaseGamepadInput then SU.releaseGamepadInput() end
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

Play.StartMusicRoomTrack = false
Play.StopMusicRoom = false
Play.ToggleMusicRoomPlayback = false
Play.OpenMusicRoom = false
Play.CloseMusicRoom = false
Play.IsMusicRoomOpen = false
Play.RefreshMusicRoom = false
Play.GetMusicRoomTracks = false
Play.DescribeMusicTrack = false
Play.OpenEnding = false
Play.CloseEnding = false
Play.IsEndingOpen = false
Play.RefreshEnding = false
Play.NextEndingPage = false
Play.PrevEndingPage = false

SU.refreshFooterSafe = false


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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	SU.dialogueAccum = 0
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
			if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("rollback") end
		end
		if rb.replays and type(db) == "table" and type(db.play) == "table" then
			db.play.replays = rb.replays
			if T.Replay and T.Replay.Ensure then T.Replay.Ensure(db) end
			if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("rollback") end
		end
		if rb.leaderboard and type(db) == "table" and type(db.play) == "table" then
			db.play.leaderboard = rb.leaderboard
			if T.Leaderboard and T.Leaderboard.Ensure then T.Leaderboard.Ensure(db) end
			if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("rollback") end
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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
		SU.endingUI.availableRoute = {
			character = activeCharacter, shot = activeShotType,
			difficulty = selectedDifficultyFor(sid),
			continues = (sim and sim.continues) or 0,
			kind = endingKind,
		}
	end
	desc = desc .. SU.scoreResultLines(scoreResult)
	showCard(title, desc, "Play Again", false, true)
	if endingKind and SU.endingUI.cardBtn then
		SU.endingUI.availableKind = endingKind
		SU.setMainCardState("endingCard", SU.endingUI.cardBtn, true)
	end
	refreshFooter()
end

SU.captureProgress = false
Play.CaptureProgress = false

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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	if SU.stopEndingPlayback then SU.stopEndingPlayback() end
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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	refreshStageLabels()
	refreshFooter()
	Play.Render()
	SU.stageSwitchEnd("start", activeStageId, sw)
end

Play.ResumeSavedRun = false
Play.GetSavedRun = false
Play.DescribeSave = false
Play.SummarizeSave = false
Play.DescribeSaveSlot = false
Play.ListSaveSlots = false
Play.GetSaveSlot = false
Play.GetActiveSaveSlot = false
SU.abandonRunForSlotChange = false
SU.refreshMenuAfterSlotChange = false
Play.CreateSaveSlot = false
Play.SelectSaveSlot = false
Play.DeleteSaveSlot = false
Play.ClearSaveSlot = false
Play.RenameSaveSlot = false
Play.OpenSaveSlots = false
Play.CloseSaveSlots = false
Play.IsSaveSlotsOpen = false
Play.RefreshSaveSlots = false
Play.ToggleSaveSlots = false

-- Start deterministic replay playback from a validated plain-data record.
-- Playback does not write run saves, high scores, replay entries or Extra
-- unlocks; it only reproduces the recorded inputs and stage selection.
function Play.StartReplay(record, opts)
	opts = opts or {}
	if not buildUI() then return false end
	if SU.stopEndingPlayback then SU.stopEndingPlayback() end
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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	refreshStageLabels()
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
		if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
		if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	if SU.stopEndingPlayback then SU.stopEndingPlayback() end
	Play.StopCapture()
	hideDialogue()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	persistSelection("stage", id)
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
function Play.AreSelectorsLocked()
	return SU.selectorLocked and SU.selectorLocked() or false
end

function Play.SetCharacter(character)
	if SU.selectorLocked and SU.selectorLocked() then return false end
	character = tonumber(character)
	if character ~= 0 and character ~= 1 then return false end
	activeCharacter = character
	persistSelection("character", activeCharacter)
	refreshSetupLabels()
	return true
end

function Play.SetShotType(shotType)
	if SU.selectorLocked and SU.selectorLocked() then return false end
	shotType = tonumber(shotType)
	if shotType ~= 0 and shotType ~= 1 then return false end
	activeShotType = shotType
	persistSelection("shot", activeShotType)
	refreshSetupLabels()
	return true
end

function Play.SetShotName(name)
	if SU.selectorLocked and SU.selectorLocked() then return false end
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
	if SU.selectorLocked and SU.selectorLocked() then return false end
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
	if SU.stopEndingPlayback and SU.stopEndingPlayback() then
		if SU.syncMainCardVisibility then SU.syncMainCardVisibility() end
	end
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
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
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
	if SU.endingActive and SU.endingActive() then
		if SU.endingKeyDown then SU.endingKeyDown(key) end
		return
	end
	if key == "ESCAPE" and not capturing then
		if Play.IsReplayExportOpen and Play.IsReplayExportOpen() then
			Play.CloseReplayExportDialog()
			return
		end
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
	if SU.endingActive and SU.endingActive() then
		if SU.endingKeyUp then SU.endingKeyUp(key) end
		return
	end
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

-- Native gamepad input gate: persisted setting on, phase playing, play window
-- shown, no overlay/submenu open (same window/UI gate as mouse input) and not
-- during replay playback. Does not depend on keyboard capture (the mapped
-- C_GamePad state is polled on demand).
function SU.gamepadInputAllowed()
	if T.Settings and T.Settings.GetGamepad and not T.Settings.GetGamepad() then return false end
	if phase ~= "playing" then return false end
	if not frame or not frame:IsShown() then return false end
	if overlay and overlay:IsShown() then return false end
	if SU.anySubmenuOpen and SU.anySubmenuOpen() then return false end
	if replayUI.mode == "play" then return false end
	return true
end

function SU.releaseGamepadInput()
	if T.Gamepad and T.Gamepad.ClearHeld then T.Gamepad.ClearHeld() end
end

-- Small Low-channel gamepad rumble while the effective shoot input is held
-- (keyboard, mouse LMB or gamepad). Driven from Play.OnUpdate per frame
-- (edge/re-arm intervals only, never per simulation tick); stopped on
-- release/pause/close/hide/disconnect/disabled/non-playing states.
function SU.stopRumble()
	if T.Gamepad and T.Gamepad.StopRumble then T.Gamepad.StopRumble() end
end
Play.StopRumble = SU.stopRumble

function SU.rumbleEnabledNow()
	if not T.Settings or not T.Settings.GetGamepadRumble then return false end
	if not T.Settings.GetGamepadRumble() then return false end
	if phase ~= "playing" then return false end
	if not frame or not frame:IsShown() then return false end
	if overlay and overlay:IsShown() then return false end
	if SU.anySubmenuOpen and SU.anySubmenuOpen() then return false end
	return true
end

function SU.updateRumble(dt, shoot)
	if not (T.Gamepad and T.Gamepad.UpdateRumble) then return end
	local enabled = SU.rumbleEnabledNow()
	local intensity = T.Settings and T.Settings.GetGamepadRumbleIntensity
		and T.Settings.GetGamepadRumbleIntensity() or 0.2
	T.Gamepad.UpdateRumble(dt or 0, shoot == true and enabled, enabled, intensity)
end

function SU.pollGamepadInput()
	if not SU.gamepadInputAllowed() then
		SU.releaseGamepadInput()
		return nil
	end
	if not (T.Gamepad and T.Gamepad.Poll) then
		SU.releaseGamepadInput()
		return nil
	end
	local dz = T.Settings and T.Settings.GetGamepadDeadzone and T.Settings.GetGamepadDeadzone() or 0.35
	return T.Gamepad.Poll(dz)
end

-- Gamepad device events registered on the play frame: a disconnect or
-- active-device drop clears held bits immediately and pauses a live run so
-- shoot/move cannot stick; config changes invalidate cached button names.
function Play.OnGamepadEvent(event, a)
	if event == "GAME_PAD_CONFIGS_CHANGED" then
		if T.Gamepad and T.Gamepad.InvalidateNames then T.Gamepad.InvalidateNames() end
		return
	end
	if event == "GAME_PAD_ACTIVE_CHANGED" then
		local active = a
		SU.stopRumble()
		SU.releaseGamepadInput()
		if T.Gamepad and T.Gamepad.ResetState then T.Gamepad.ResetState() end
		if active == nil or active == false or active == 0 then
			if phase == "playing" and T.Settings and (not T.Settings.GetGamepad or T.Settings.GetGamepad()) then
				Play.Pause("interrupted")
			end
		end
		return
	end
	if event == "GAME_PAD_DISCONNECTED" then
		SU.stopRumble()
		SU.releaseGamepadInput()
		if T.Gamepad and T.Gamepad.ResetState then T.Gamepad.ResetState() end
		if phase == "playing" and T.Settings and (not T.Settings.GetGamepad or T.Settings.GetGamepad()) then
			Play.Pause("interrupted")
		end
		return
	end
	if event == "GAME_PAD_CONNECTED" then
		SU.stopRumble()
		SU.releaseGamepadInput()
		if T.Gamepad and T.Gamepad.ResetState then T.Gamepad.ResetState() end
		return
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

local function buildInput(gp)
	local padLeft = (gp and gp.left == true) or false
	local padRight = (gp and gp.right == true) or false
	local padUp = (gp and gp.up == true) or false
	local padDown = (gp and gp.down == true) or false
	local padFocus = (gp and gp.focus == true) or false
	local padShoot = (gp and gp.shoot == true) or false
	local padBomb = (gp and gp.bomb == true) or false
	return {
		left = SU.keyHeld("left") or padLeft,
		right = SU.keyHeld("right") or padRight,
		up = SU.keyHeld("up") or padUp,
		down = SU.keyHeld("down") or padDown,
		focus = SU.keyHeld("focus") or padFocus,
		shoot = SU.keyHeld("shoot") or held[SU.MOUSE_SHOOT_KEY] == true or padShoot,
		bomb = SU.keyHeld("bomb") or held[SU.MOUSE_BOMB_KEY] == true or padBomb,
	}
end

------------------------------------------------------------------------ update loop
-- Fixed 60 Hz dialogue clock (1.5.4): dialogue scripts, line fade and the
-- subtitle delay age advance exactly once per 60 Hz tick while playing,
-- independent of render frame count and frozen on pause/close/replay stop.
-- This is the same 60 Hz basis used by the visual ticks (spell/bomb) and the
-- ending playback loop, so all four delayed translation overlays time
-- identically. Extra Play.Render() calls never advance dialogue timing.
SU.stepDialogueClock = function(elapsed)
	if not sim or not sim.msgActive then
		SU.dialogueAccum = 0
		return false
	end
	local v = visual
	if (not v or v.sim ~= sim) and SU.ensureVisual then
		v = SU.ensureVisual()
	end
	if not v then return false end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	SU.dialogueAccum = (SU.dialogueAccum or 0) + elapsed
	local steps = 0
	while SU.dialogueAccum + 1e-9 >= STEP and steps < 4 do
		SU.dialogueAccum = SU.dialogueAccum - STEP
		steps = steps + 1
		syncDialogueState(v)
		stepDialogueState(v)
		if not sim.msgActive then break end
	end
	if steps >= 4 then SU.dialogueAccum = 0 end
	return steps > 0
end

function Play.OnUpdate(elapsed)
	if T.SaveWarn and T.SaveWarn.dirty then T.SaveWarn.Tick(elapsed) end
	if SU.endingActive and SU.endingActive() then
		if SU.stopRumble then SU.stopRumble() end
		if SU.endingTick then SU.endingTick(elapsed) end
		return
	end
	if not (sim and sim.msgActive and phase == "playing") then
		SU.dialogueAccum = 0
	end
	if held and (held[SU.MOUSE_SHOOT_KEY] or held[SU.MOUSE_BOMB_KEY]) and not SU.mouseInputAllowed() then
		SU.releaseMouseInput()
	end
	local gamepadPoll = nil
	if phase == "playing" and sim then
		gamepadPoll = SU.pollGamepadInput()
		if gamepadPoll then
			if gamepadPoll.stateLost and gamepadPoll.wasInUse then
				SU.stopRumble()
				SU.releaseGamepadInput()
				Play.Pause("interrupted")
				return
			end
			if sim.msgActive and gamepadPoll.advanceEdge and replayUI.mode ~= "play" then
				SU.advanceDialogue()
			elseif gamepadPoll.pauseEdge then
				SU.stopRumble()
				SU.releaseGamepadInput()
				Play.Pause("paused")
				return
			end
		end
	else
		SU.stopRumble()
		SU.releaseGamepadInput()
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
		SU.stopRumble()
		Play.Pause("interrupted")
		return
	end
	if sim.msgActive and replayUI.mode == "play" then
		if T.Replay and replayUI.player and T.Replay.PopAdvance(replayUI.player, SU.runTick()) then
			sim.msgActive = false
			sim.msgAdvances = (sim.msgAdvances or 0) + 1
		else
			SU.stopRumble()
			if SU.runTick() >= ((replayUI.record and replayUI.record.ticks) or 0) then
				finishReplay("End of replay")
				return
			end
			SU.stepDialogueClock(elapsed)
			Play.Render()
			refreshFooter()
			return
		end
	end
	if sim.msgActive then
		SU.stopRumble()
		SU.stepDialogueClock(elapsed)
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
			input = buildInput(gamepadPoll)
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
	if phase == "playing" and sim then
		SU.updateRumble(elapsed, sim.input and sim.input.shoot == true)
	else
		SU.stopRumble()
	end
	-- Frame-lock (play.frameLock, default off): when locked during gameplay,
	-- only redraw after a frame that actually ran >= 1 fixed 60 Hz sim tick
	-- (one render per tick; multi-tick catch-up frames render once with the
	-- final tick state; 0-tick client frames skip Play.Render and the footer
	-- refresh entirely while all per-frame input/rumble/save/GC work above
	-- still runs every WoW frame). Dialogue-wait and non-playing phases keep
	-- rendering every frame as before.
	if not (T.Settings and T.Settings.GetFrameLock and T.Settings.GetFrameLock()) or steps >= 1 then
		Play.Render()
		refreshFooter()
	end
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
SU.ensureVisual = ensureVisual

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
		v.bombDeclActive = false
		v.bombDeclFresh = false
		v.bombDeclAge = 0
		if v.bombNameVM then Anm.Interrupt(v.bombNameVM, 1) end
	end
	if v.bombNameVM and not v.bombNameVM.finished then
		if not startedBomb then Anm.Step(v.bombNameVM) end
	end
	if v.bombPortraitVM and not v.bombPortraitVM.finished then
		if not startedBomb then Anm.Step(v.bombPortraitVM) end
	end
	if v.bombNameVM and v.bombNameVM.finished then
		v.bombNameVM = nil
		v.bombDeclActive = false
		v.bombDeclFresh = false
		v.bombDeclAge = 0
	end
	if v.bombPortraitVM and v.bombPortraitVM.finished then v.bombPortraitVM = nil end
	-- Age advances once per 60 Hz visual tick, never on the declaration start
	-- tick and never before the first rendered frame (fresh flag cleared in
	-- SU.syncNameSubtitles) so catch-up frames keep the reference tick at 0.
	if v.bombDeclActive and v.bombNameVM and not v.bombDeclFresh
		and not startedBomb and not v.bombNameVM.finished then
		v.bombDeclAge = (v.bombDeclAge or 0) + 1
	end

	-- Spellcard declaration background (eff01 cloud, UV scroll + 60-tick fade)
	-- plus the source spellcard portrait and name banner (text.anm script 7,
	-- face00a script 3 + stage face sprite; Gui::ShowSpellcard/EndEnemySpellcard).
	local startedSpell = false
	if (sim.spellcardCount or 0) ~= v.spellCount then
		v.spellCount = sim.spellcardCount or 0
		if v.spellCount > 0 then
			v.spellVM = Anm.NewVM(v.effectsKey or "effects", 0)
			startSpellcardVisuals(v)
			startedSpell = true
		end
	end
	if sim.spellcardActive and v.spellVM then
		Anm.Step(v.spellVM)
		if v.spellNameVM and not v.spellNameVM.finished then Anm.Step(v.spellNameVM) end
		if v.spellPortraitVM and not v.spellPortraitVM.finished then Anm.Step(v.spellPortraitVM) end
		if v.spellDeclActive and v.spellNameVM and not v.spellDeclFresh
			and not startedSpell and not v.spellNameVM.finished then
			v.spellDeclAge = (v.spellDeclAge or 0) + 1
		end
	else
		if v.spellVM then v.spellVM = nil end
		if v.spellNameVM and not v.spellEnded then
			Anm.Interrupt(v.spellNameVM, 1)
			v.spellEnded = true
			v.spellDeclActive = false
			v.spellDeclFresh = false
			v.spellDeclAge = 0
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
-- Compact-layout declaration banner geometry + drawing (1.5.3). The source
-- VMs keep their source coordinates/animation; in the compact fullscreen
-- overlay layout the whole bar+name group is mapped (scaled down only when
-- needed) into the uncovered playfield strip via SU.fitTextGroup, and the
-- portrait VMs are shifted/clamped into the same uncovered area.
SU.updateBannerLayout = function(v, isSpell)
	local layout
	if isSpell then layout = v.spellBannerLayout else layout = v.bombBannerLayout end
	if not layout then
		layout = {
			valid = false, active = false, scale = 1,
			name = { x = 0, y = 0, w = 0, h = 0 },
			bar = { x = 0, y = 0, w = 0, h = 0 },
			union = { x = 0, y = 0, w = 0, h = 0 },
			portrait = { x = 0, y = 0, w = 0, h = 0, cx = 0, cy = 0,
				scale = 1, active = false, valid = false },
			_fit = {},
			barCenterX = 0, barCenterY = 0,
			nameScaleX = 0, barScaleX = 0, barScaleY = 0,
		}
		if isSpell then v.spellBannerLayout = layout else v.bombBannerLayout = layout end
	end
	layout.valid = false
	layout.active = false
	layout.scale = 1
	local area = SU.textAreaLayout
	local vm, cell, len, bgVM
	if isSpell then
		vm, cell = v.spellNameVM, v.spellNameCell
		len = v.spellNameBarLength or 0
		bgVM = v.spellBgVM
	else
		vm, cell = v.bombNameVM, v.bombNameCell
		len = v.bombNameBarLength or 0
		bgVM = v.bombBgVM
	end
	if vm and cell then
		local sx, sy = vm.scaleX, vm.scaleY
		local nw, nh = cell.w * sx, cell.h * sy
		local bgScaleX = len / 14
		local bgScaleY = (bgVM and bgVM.scaleY) or 1
		local bgPosX, nleft
		if bgVM then
			if isSpell then
				bgVM.posX = vm.posX + 128 - len * 16 / 15 / 2
			else
				bgVM.posX = vm.posX + len * 16 / 15 / 2 - 128 - 16
			end
			bgVM.posY = vm.posY
			bgVM.scaleX = bgScaleX
			bgPosX = bgVM.posX
		elseif isSpell then
			bgPosX = vm.posX + 128 - len * 16 / 15 / 2
		else
			bgPosX = vm.posX + len * 16 / 15 / 2 - 128 - 16
		end
		if isSpell then
			nleft = vm.posX + 128 * sx - nw
		else
			nleft = vm.posX - 128 * sx
		end
		local ntop = vm.posY - nh / 2
		local bw, bh = 14 * bgScaleX, 16 * bgScaleY
		local bleft, btop = bgPosX - bw / 2, vm.posY - bh / 2
		local ul, ur = min(nleft, bleft), max(nleft + nw, bleft + bw)
		local ut, ub = min(ntop, btop), max(ntop + nh, btop + bh)
		local refX
		if isSpell then refX = v.spellBannerRefX else refX = v.bombBannerRefX end
		local fit = SU.fitTextGroup(area, ul, ut, ur, ub, refX, layout._fit)
		local name, bar, uni = layout.name, layout.bar, layout.union
		if fit.active then
			local k, cx, cy, scx, scy = fit.scale, fit.cx, fit.cy, fit.srcCX, fit.srcCY
			name.x = cx + k * (nleft - scx)
			name.y = cy + k * (ntop - scy)
			name.w, name.h = nw * k, nh * k
			bar.x = cx + k * (bleft - scx)
			bar.y = cy + k * (btop - scy)
			bar.w, bar.h = bw * k, bh * k
			uni.x = cx + k * (ul - scx)
			uni.y = cy + k * (ut - scy)
			uni.w, uni.h = (ur - ul) * k, (ub - ut) * k
		else
			name.x, name.y, name.w, name.h = nleft, ntop, nw, nh
			bar.x, bar.y, bar.w, bar.h = bleft, btop, bw, bh
			uni.x, uni.y, uni.w, uni.h = ul, ut, ur - ul, ub - ut
		end
		layout.valid = true
		layout.active = fit.active == true
		layout.scale = fit.scale
		layout.nameScaleX = sx * fit.scale
		layout.barScaleX = bgScaleX * fit.scale
		layout.barScaleY = bgScaleY * fit.scale
		layout.barCenterX = bar.x + bar.w / 2
		layout.barCenterY = bar.y + bar.h / 2
	end
	-- Declaration portrait VM: shift/clamp inside the uncovered strip while
	-- preserving the source VM animation (never hidden under the char card).
	local pl = layout.portrait
	pl.valid = false
	pl.active = false
	pl.scale = 1
	pl.x, pl.y, pl.w, pl.h = 0, 0, 0, 0
	local pvm
	if isSpell then pvm = v.spellPortraitVM else pvm = v.bombPortraitVM end
	if pvm and pvm.visible and pvm.sprite then
		local sw, sh = pvm.sprite.w, pvm.sprite.h
		local psx, psy = pvm.scaleX or 1, pvm.scaleY or 1
		local pw, ph = abs(sw * psx), abs(sh * psy)
		if area and area.active and pw > 0 and ph > 0 then
			local k = 1
			if pw > area.w then k = area.w / pw end
			if ph > area.h then
				local kh = area.h / ph
				if kh < k then k = kh end
			end
			local settledX = isSpell and 320 or 160
			local settledW = sw * k
			local settledLeft = settledX - settledW / 2
			local settledRight = settledX + settledW / 2
			local shift = 0
			if settledRight > area.right then
				shift = area.x - settledLeft
			elseif settledLeft < area.x then
				shift = area.right - settledRight
			end
			local mw, mh = pw * k, ph * k
			local minCX, maxCX = area.x + mw / 2, area.right - mw / 2
			if maxCX < minCX then
				minCX = (area.x + area.right) / 2
				maxCX = minCX
			end
			local tcx = pvm.posX + shift
			if tcx < minCX then tcx = minCX elseif tcx > maxCX then tcx = maxCX end
			local minCY, maxCY = area.y + mh / 2, area.bottom - mh / 2
			if maxCY < minCY then
				minCY = (area.y + area.bottom) / 2
				maxCY = minCY
			end
			local tcy = pvm.posY
			if tcy < minCY then tcy = minCY elseif tcy > maxCY then tcy = maxCY end
			pl.active = true
			pl.scale = k
			pl.cx, pl.cy = tcx, tcy
			pl.x, pl.y = tcx - mw / 2, tcy - mh / 2
			pl.w, pl.h = mw, mh
			pl.valid = true
		else
			local sx0, sy0 = psx, psy
			local w0, h0 = abs(sw * sx0), abs(sh * sy0)
			pl.cx, pl.cy = pvm.posX, pvm.posY
			pl.w, pl.h = w0, h0
			pl.x = pvm.posX + (pvm.anchorLeft and min(0, sw * sx0) or -w0 / 2)
			pl.y = pvm.posY + (pvm.anchorTop and min(0, sh * sy0) or -h0 / 2)
			pl.valid = true
		end
	end
	return layout
end

SU.drawDeclaration = function(v, isSpell, stats)
	local layout = SU.updateBannerLayout(v, isSpell)
	local pvm
	if isSpell then pvm = v.spellPortraitVM else pvm = v.bombPortraitVM end
	local pl = layout.portrait
	if pvm and pvm.visible then
		if pl.valid and pl.active then
			local opts = nil
			if pl.scale ~= 1 then
				local po = SU.portraitOpts
				if not po then po = {}; SU.portraitOpts = po end
				po.scaleX = pl.scale
				po.scaleY = pl.scale
				opts = po
			end
			drawVM("ui", pvm, pl.cx - PF_X, pl.cy - PF_Y, opts)
		else
			drawVM("ui", pvm, pvm.posX - PF_X, pvm.posY - PF_Y, nil)
		end
		if isSpell then stats.spellPortrait = true else stats.bombPortrait = true end
	end
	local vm, cell, bgVM
	if isSpell then
		vm, cell, bgVM = v.spellNameVM, v.spellNameCell, v.spellBgVM
	else
		vm, cell, bgVM = v.bombNameVM, v.bombNameCell, v.bombBgVM
	end
	if not (vm and vm.visible and cell) then return layout end
	if bgVM and bgVM.visible and bgVM.sprite and bgVM.spriteFile then
		if layout.active then
			local bo = SU.bannerOpts
			if not bo then bo = {}; SU.bannerOpts = bo end
			bo.scaleX = layout.scale
			bo.scaleY = layout.scale
			drawVM("text", bgVM, layout.barCenterX - PF_X, layout.barCenterY - PF_Y, bo)
		else
			drawVMDef("text", bgVM, bgVM.posX - PF_X, bgVM.posY - PF_Y)
		end
		if isSpell then stats.spellBar = true else stats.bombBar = true end
	end
	local a = vm.a / 255
	if a > 0.004 and vm.scaleX > 0.001 and vm.scaleY > 0.001 then
		local sheets = stageSheets()
		local sheet, sheetKey = textSheetForCell(sheets, cell)
		local texW = sheet and sheet.width or SPRITE_SHEET
		local texH = sheet and sheet.height or SPRITE_SHEET
		local n = layout.name
		if n.w > 0 and n.h > 0 then
			drawRect("text", sheetKey, n.x - PF_X, n.y - PF_Y, n.w, n.h,
				cell.x / texW, cell.y / texH, (cell.x + cell.w) / texW, (cell.y + cell.h) / texH,
				1, 1, 1, a)
			if isSpell then stats.spellName = true else stats.bombName = true end
		end
	end
	return layout
end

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

	-- Declaration portraits (uiLayer) then source front.anm name bars +
	-- names on the dedicated text layer above portraits (Gui::DrawStageElements
	-- order: bomb portrait/bar/name, enemy spellcard portrait/bar/name). In the
	-- compact fullscreen overlay layout the whole bar+name group is rebased and
	-- fitted inside the uncovered playfield strip and the portraits are
	-- shifted/clamped into that strip.
	SU.drawDeclaration(v, false, stats)
	SU.drawDeclaration(v, true, stats)
	if SU.syncNameSubtitles then SU.syncNameSubtitles(v) end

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
	if SU.endingActive and SU.endingActive() then
		if SU.endingRender then SU.endingRender() end
		return
	end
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
		-- Dialogue script/subtitle ticks are driven at fixed 60 Hz in
		-- Play.OnUpdate (SU.stepDialogueClock); Render only syncs state.
		syncDialogueState(v)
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

Play.IsSettingsOpen = false
Play.RefreshSettings = false
Play.RefreshMenu = false
Play.OpenSettings = false
Play.CloseSettings = false
Play.ToggleSettings = false
Play.IsReplaysOpen = false
Play.OpenReplays = false
Play.CloseReplays = false
Play.RefreshReplays = false
Play.ToggleReplays = false
Play.IsReplayExportOpen = false
Play.OpenReplayExportDialog = false
Play.CloseReplayExportDialog = false
Play.ExportReplay = false
Play.SetReplayExportText = false
Play.IsLeaderboardOpen = false
Play.OpenLeaderboard = false
Play.CloseLeaderboard = false
Play.RefreshLeaderboard = false
Play.ToggleLeaderboard = false
Play.RequestLeaderboardRefresh = false
Play.SelectLeaderboardRow = false
Play.CancelLeaderboardReplayFetch = false
Play.WatchLeaderboardRow = false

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
		export = replayUI.buttons.export,
		exportInput = replayUI.exportInput,
		exportDialog = SU.exportUI.frame,
		exportPanel = SU.exportUI.panel,
		exportModal = SU.exportUI.modal,
		exportScroll = SU.exportUI.scroll,
		exportHint = SU.exportUI.hint,
		exportInfo = SU.exportUI.info,
		exportClose = SU.exportUI.buttons.close,
		clear = replayUI.buttons.clear,
		delete = replayUI.buttons.delete,
		rename = replayUI.buttons.rename,
		prev = replayUI.buttons.prev,
		next = replayUI.buttons.next,
		back = replayUI.buttons.back,
	}
end
function Play._GetReplayExportButtons()
	local ui = SU.exportUI
	return {
		frame = ui.frame, dialog = ui.frame, panel = ui.panel, modal = ui.modal,
		scroll = ui.scroll, input = ui.input, editBox = ui.input,
		title = ui.title, info = ui.info, hint = ui.hint,
		close = ui.buttons.close, back = ui.buttons.close,
	}
end
function Play._GetReplayExportState()
	local ui = SU.exportUI
	return {
		open = Play.IsReplayExportOpen(),
		index = ui.index,
		line = ui.line,
		charCount = ui.charCount or 0,
		lines = ui.lines or 1,
		scrollOffset = (ui.scroll and ui.scroll.GetVerticalScroll and ui.scroll:GetVerticalScroll()) or 0,
		scrollRange = (ui.scroll and ui.scroll.GetVerticalScrollRange and ui.scroll:GetVerticalScrollRange()) or 0,
		focusPending = ui.pendingFocus == true,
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
		frameLock = settingsUI.buttons.frameLock,
		framelock = settingsUI.buttons.frameLock,
		showChatFullscreen = settingsUI.buttons.showChatFullscreen,
		chatinfullscreen = settingsUI.buttons.showChatFullscreen,
		gamepad = settingsUI.buttons.gamepad,
		gamepadRumble = settingsUI.buttons.gamepadRumble,
		rumble = settingsUI.buttons.gamepadRumble,
		subtitles = settingsUI.buttons.subtitles,
		saveWarn = settingsUI.buttons.saveWarn,
		savewarn = settingsUI.buttons.saveWarn,
		saveWarnings = settingsUI.buttons.saveWarn,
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
function Play._GetSubtitleState()
	local st = SU.subtitle or {}
	local d = visual and visual.dialogue
	local locale = "off"
	if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
	local delay = T.Settings and T.Settings.GetSubtitleDelay and T.Settings.GetSubtitleDelay() or 0.4
	local frameW, frameH = 0, 0
	if frame and frame.GetWidth then frameW = frame:GetWidth() or 0 end
	if frame and frame.GetHeight then frameH = frame:GetHeight() or 0 end
	return {
		visible = st.shown == true and SU.subtitleFrame ~= nil and SU.subtitleFrame:IsShown() == true,
		locale = locale,
		stageKey = d and d.subStageKey or nil,
		script = d and d.script or nil,
		key = d and d.subKey or nil,
		baseKey = d and d.subBaseKey or nil,
		age = d and d.subAge or 0,
		delay = delay,
		delayTicks = T.Subtitles.DelayTicks(),
		text = st.text or "",
		speaker = st.speaker or "",
		panel = { x = st.panelX or 0, y = st.panelY or 0, w = st.panelW or 0, h = st.panelH or 0 },
		jp = { x = st.jpX or 0, y = st.jpY or 0, w = st.jpW or 0, h = st.jpH or 0 },
		layout = d and {
			x = st.dx, y = st.dy, w = st.dw, h = st.dh,
			textX = st.textX, textY1 = st.textY1, textY2 = st.textY2,
			maxTextW = st.maxTextW, shifted = st.shifted,
		} or nil,
		frameW = frameW, frameH = frameH,
		renderedKey = st.renderedKey,
		renderedLocale = st.renderedLocale,
	}
end

function Play._GetSubtitleWidgets()
	return {
		frame = SU.subtitleFrame,
		bg = SU.subtitleBg,
		speaker = SU.subtitleSpeaker,
		text = SU.subtitleText,
	}
end

function Play._GetSpellSubtitleState()
	local st = SU.spellSubtitle or {}
	local v = visual
	local d = v and v.dialogue
	local locale = "off"
	if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
	local delay = T.Settings and T.Settings.GetSubtitleDelay and T.Settings.GetSubtitleDelay() or 0.4
	return {
		visible = st.shown == true and SU.spellSubFrame ~= nil and SU.spellSubFrame:IsShown() == true,
		locale = st.locale or locale,
		id = st.id or (v and v.spellNameId),
		text = st.text or "",
		speaker = st.speaker or "",
		age = v and v.spellDeclAge or st.age or 0,
		delay = delay,
		delayTicks = T.Subtitles.DelayTicks(),
		panel = { x = st.panelX or 0, y = st.panelY or 0, w = st.panelW or 0, h = st.panelH or 0 },
		jp = { x = st.jpX or 0, y = st.jpY or 0, w = st.jpW or 0, h = st.jpH or 0 },
		renderedId = st.renderedId,
		renderedLocale = st.renderedLocale,
	}
end

function Play._GetSpellSubtitleWidgets()
	return {
		frame = SU.spellSubFrame,
		bg = SU.spellSubBg,
		speaker = SU.spellSubSpeaker,
		text = SU.spellSubText,
	}
end

function Play._GetBombSubtitleState()
	local st = SU.bombSubtitle or {}
	local v = visual
	local locale = "off"
	if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
	local delay = T.Settings and T.Settings.GetSubtitleDelay and T.Settings.GetSubtitleDelay() or 0.4
	return {
		visible = st.shown == true and SU.bombSubFrame ~= nil and SU.bombSubFrame:IsShown() == true,
		locale = st.locale or locale,
		id = st.id or (v and v.bombNameId),
		text = st.text or "",
		speaker = st.speaker or "",
		age = v and v.bombDeclAge or st.age or 0,
		delay = delay,
		delayTicks = T.Subtitles.DelayTicks(),
		panel = { x = st.panelX or 0, y = st.panelY or 0, w = st.panelW or 0, h = st.panelH or 0 },
		jp = { x = st.jpX or 0, y = st.jpY or 0, w = st.jpW or 0, h = st.jpH or 0 },
		renderedId = st.renderedId,
		renderedLocale = st.renderedLocale,
	}
end

function Play._GetBombSubtitleWidgets()
	return {
		frame = SU.bombSubFrame,
		bg = SU.bombSubBg,
		speaker = SU.bombSubSpeaker,
		text = SU.bombSubText,
	}
end

function Play._GetBannerLayouts()
	local v = visual
	return {
		spell = v and v.spellBannerLayout or nil,
		bomb = v and v.bombBannerLayout or nil,
		textArea = SU.textAreaLayout,
	}
end

function Play._GetTextLayers()
	return {
		portrait = layers.ui,
		text = layers.text,
		dialogue = layers.dlg,
		subtitleFrame = SU.subtitleFrame,
		spellSubtitleFrame = SU.spellSubFrame,
		bombSubtitleFrame = SU.bombSubFrame,
		overlay = overlay,
		hud = SU.layout.hud,
		char = SU.layout.char,
		view = view,
	}
end

function Play._GetSaveWarnState()
	local st = (T.SaveWarn and T.SaveWarn.Status and T.SaveWarn.Status()) or {}
	st.markerShown = st.markerVisible == true and Play.IsShown() and Play._GetPhase() ~= "hidden"
	st.statusText = Play._GetStatusText and Play._GetStatusText() or ""
	return st
end
function Play.RefreshSaveWarnMarker()
	if SU.refreshFooterSafe then SU.refreshFooterSafe() end
end
function Play._GetRumbleState()
	local r = (T.Gamepad and T.Gamepad.rumble) or {}
	return {
		active = r.active == true,
		issued = r.issued == true,
		timer = r.timer or 0,
		emits = r.emits or 0,
		stops = r.stops or 0,
		intensity = r.intensity or (T.Settings and T.Settings.GetGamepadRumbleIntensity
			and T.Settings.GetGamepadRumbleIntensity() or 0.2),
		enabled = SU.rumbleEnabledNow and SU.rumbleEnabledNow() or false,
		setting = T.Settings and T.Settings.GetGamepadRumble and T.Settings.GetGamepadRumble() or false,
	}
end

function Play._GetGamepadState()
	local l = (T.Gamepad and T.Gamepad.last) or {}
	local heldBits = {
		left = l.left == true, right = l.right == true,
		up = l.up == true, down = l.down == true,
		shoot = l.shoot == true, bomb = l.bomb == true,
		focus = l.focus == true, any = l.any == true,
	}
	return {
		allowed = SU.gamepadInputAllowed(),
		setting = not not (T.Settings and T.Settings.GetGamepad and T.Settings.GetGamepad()),
		deadzone = (T.Settings and T.Settings.GetGamepadDeadzone and T.Settings.GetGamepadDeadzone()) or 0.35,
		available = l.available == true,
		enabled = l.enabled == true,
		statePresent = l.statePresent == true,
		stateLost = l.stateLost == true,
		wasInUse = l.wasInUse == true,
		deviceID = l.deviceID,
		name = l.name,
		stickX = l.stickX or 0, stickY = l.stickY or 0, stickLen = l.stickLen or 0,
		pauseEdge = l.pauseEdge == true,
		advanceEdge = l.advanceEdge == true,
		left = l.left == true, right = l.right == true,
		up = l.up == true, down = l.down == true,
		shoot = l.shoot == true, bomb = l.bomb == true, focus = l.focus == true,
		any = l.any == true,
		held = heldBits,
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
		export = SU.exportUI.panel,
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


------------------------------------------------------------------------ module wiring (pure code move)
local E, eGet, eSet = {}, {}, {}
local function eLive(name, get, set) eGet[name] = get; eSet[name] = set end
setmetatable(E, {
	__index = function(_, k)
		local g = eGet[k]
		if g then return g() end
		return rawget(E, k)
	end,
	__newindex = function(_, k, v)
		local s = eSet[k]
		if s then s(v) else rawset(E, k, v) end
	end,
})
eLive("accumulator", function() return accumulator end, function(v) accumulator = v end)
eLive("activeCharacter", function() return activeCharacter end, function(v) activeCharacter = v end)
eLive("activeDifficulty", function() return activeDifficulty end, function(v) activeDifficulty = v end)
eLive("activeShotType", function() return activeShotType end, function(v) activeShotType = v end)
eLive("activeStageId", function() return activeStageId end, function(v) activeStageId = v end)
eLive("bgFill", function() return bgFill end, function(v) bgFill = v end)
eLive("bgLayer", function() return bgLayer end, function(v) bgLayer = v end)
eLive("bombDark", function() return bombDark end, function(v) bombDark = v end)
eLive("bossFill", function() return bossFill end, function(v) bossFill = v end)
eLive("bossTrack", function() return bossTrack end, function(v) bossTrack = v end)
eLive("bulletLayer", function() return bulletLayer end, function(v) bulletLayer = v end)
eLive("cardClose", function() return cardClose end, function(v) cardClose = v end)
eLive("cardContinue", function() return cardContinue end, function(v) cardContinue = v end)
eLive("cardRestart", function() return cardRestart end, function(v) cardRestart = v end)
eLive("cardResume", function() return cardResume end, function(v) cardResume = v end)
eLive("clearTicks", function() return clearTicks end, function(v) clearTicks = v end)
eLive("closeBtn", function() return closeBtn end, function(v) closeBtn = v end)
eLive("combat", function() return combat end, function(v) combat = v end)
eLive("data", function() return data end, function(v) data = v end)
eLive("dialogueBox", function() return dialogueBox end, function(v) dialogueBox = v end)
eLive("dialogueText", function() return dialogueText end, function(v) dialogueText = v end)
eLive("diffNextBtn", function() return diffNextBtn end, function(v) diffNextBtn = v end)
eLive("diffPrevBtn", function() return diffPrevBtn end, function(v) diffPrevBtn = v end)
eLive("diffSelectLabel", function() return diffSelectLabel end, function(v) diffSelectLabel = v end)
eLive("entityLayer", function() return entityLayer end, function(v) entityLayer = v end)
eLive("frame", function() return frame end, function(v) frame = v end)
eLive("fxLayer", function() return fxLayer end, function(v) fxLayer = v end)
eLive("headerBadge", function() return headerBadge end, function(v) headerBadge = v end)
eLive("headerTitle", function() return headerTitle end, function(v) headerTitle = v end)
eLive("held", function() return held end, function(v) held = v end)
eLive("hitboxDot", function() return hitboxDot end, function(v) hitboxDot = v end)
eLive("layoutScale", function() return layoutScale end, function(v) layoutScale = v end)
eLive("maskLayer", function() return maskLayer end, function(v) maskLayer = v end)
eLive("overlay", function() return overlay end, function(v) overlay = v end)
eLive("overlayDesc", function() return overlayDesc end, function(v) overlayDesc = v end)
eLive("overlayTitle", function() return overlayTitle end, function(v) overlayTitle = v end)
eLive("pauseBtn", function() return pauseBtn end, function(v) pauseBtn = v end)
eLive("phase", function() return phase end, function(v) phase = v end)
eLive("pools", function() return pools end, function(v) pools = v end)
eLive("restartBtn", function() return restartBtn end, function(v) restartBtn = v end)
eLive("shotNextBtn", function() return shotNextBtn end, function(v) shotNextBtn = v end)
eLive("shotPrevBtn", function() return shotPrevBtn end, function(v) shotPrevBtn = v end)
eLive("shotSelectLabel", function() return shotSelectLabel end, function(v) shotSelectLabel = v end)
eLive("sim", function() return sim end, function(v) sim = v end)
eLive("stageData", function() return stageData end, function(v) stageData = v end)
eLive("stageNextBtn", function() return stageNextBtn end, function(v) stageNextBtn = v end)
eLive("stagePrevBtn", function() return stagePrevBtn end, function(v) stagePrevBtn = v end)
eLive("stageSelectLabel", function() return stageSelectLabel end, function(v) stageSelectLabel = v end)
eLive("statusText", function() return statusText end, function(v) statusText = v end)
eLive("uiLayer", function() return uiLayer end, function(v) uiLayer = v end)
eLive("view", function() return view end, function(v) view = v end)
eLive("visual", function() return visual end, function(v) visual = v end)
E.Anm = Anm
E.COLORS = COLORS
E.DIFFICULTY_NAMES = DIFFICULTY_NAMES
E.FRAME_H = FRAME_H
E.FRAME_W = FRAME_W
E.HUD_X = HUD_X
E.LAYOUT_MARGIN = LAYOUT_MARGIN
E.PF_H = PF_H
E.PF_W = PF_W
E.PF_X = PF_X
E.PF_Y = PF_Y
E.Play = Play
E.SPRITE_SHEET = SPRITE_SHEET
E.SU = SU
E.VIEW_H = VIEW_H
E.VIEW_W = VIEW_W
E.characterFaceKeys = characterFaceKeys
E.difficultyName = difficultyName
E.drawRect = drawRect
E.drawVM = drawVM
E.ensureData = ensureData
E.floor = floor
E.formatScore = formatScore
E.hud = hud
E.layers = layers
E.max = max
E.min = min
E.newSimulation = newSimulation
E.persistSelection = persistSelection
E.preloadStageTextures = preloadStageTextures
E.prewarmPools = prewarmPools
E.refreshStageData = refreshStageData
E.replayUI = replayUI
E.resolveStage = resolveStage
E.saveState = saveState
E.selectedDifficultyFor = selectedDifficultyFor
E.setText = setText
E.settingsUI = settingsUI
E.setupTag = setupTag
E.shotName = shotName
E.stageInfo = stageInfo
E.stageSheets = stageSheets
E.stopMusicNow = stopMusicNow
E.summaryText = summaryText
E.textSheetForCell = textSheetForCell
E.updateMusic = updateMusic
local mod
mod = T.StageDialogue.install(E)
startSpellcardVisuals = mod.startSpellcardVisuals
startBombVisuals = mod.startBombVisuals
syncDialogueState = mod.syncDialogueState
stepDialogueState = mod.stepDialogueState
drawDialogueState = mod.drawDialogueState
hideDialogue = mod.hideDialogue
E.hideDialogue = hideDialogue
mod = T.StageLayout.install(E)
mod = T.StageUI.install(E)
menuDescription = mod.menuDescription
refreshSetupLabels = mod.refreshSetupLabels
buildUI = mod.buildUI
refreshStageLabels = mod.refreshStageLabels
showCard = mod.showCard
refreshFooter = mod.refreshFooter
E.label = mod.label
E.makeButton = mod.makeButton
E.menuDescription = menuDescription
E.refreshSetupLabels = refreshSetupLabels
E.buildUI = buildUI
E.refreshStageLabels = refreshStageLabels
E.showCard = showCard
E.refreshFooter = refreshFooter
E.hideDialogue = hideDialogue
mod = T.StageSaves.install(E)
mod = T.EndingPlayer.install(E)
return Play
