-- Stage switch delay regression guard (0.73.0): auto-low graphics applies
-- once when the play window opens and stays applied across stage switches,
-- restarts, fullscreen toggles, transient hide/show pairs and loading; stage
-- switches never reissue graphics CVars, and pooled-texture rebinding is
-- spread across update ticks (bounded work per frame with a visible Loading
-- status) instead of blocking a single frame.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage_switch (skipped: local data pack not generated)")
	return
end
probe:close()

local highCvars = {
	graphicsQuality = "9",
	graphicsViewDistance = "9",
	graphicsShadowQuality = "5",
	graphicsSSAO = "4",
	raidGraphicsQuality = "4",
	raidGraphicsSSAO = "2",
	groundEffectDist = 320,
	shadowNumCascades = 4,
	shadowTextureSize = "2048",
	maxFPS = "120",
	vsync = "0",
}
local env = H.boot({ dataPack = true, apiCostMs = 0.00005, cvars = highCvars })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "play menu auto-opened")
H.check(Play.SetExtraUnlocked(true), "unlock Extra for stage switch checks")

local function totalCalls(map)
	local n = 0
	for _, v in pairs(map) do n = n + v end
	return n
end
local function assertNoCvarWrites(label, beforeCounts)
	H.eq(totalCalls(M.cvarSetCalls), 0, label .. ": no SetCVar calls")
	for name, count in pairs(beforeCounts or {}) do
		H.eq(M.cvarSetCalls[name], count, label .. ": unchanged SetCVar count for " .. name)
	end
end

-- ------------------------------------------------ low graphics applied once
env.command("/fpttouhou lowgfx on")
H.eq(Settings.GetAutoLowGfx(), true, "lowgfx enabled")
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx active while window visible")
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "lowgfx applied once on open")
H.eq(M.cvars.graphicsQuality, "0", "graphicsQuality lowered")
H.eq(M.cvars.graphicsViewDistance, "0", "graphicsViewDistance lowered")
H.eq(M.cvarSetCalls.maxFPS, nil, "maxFPS untouched")
local baseStats = Settings.GetLowGraphicsStats()
local saveGfxPending = rawget(_G, "FlightpathTouhouDB").play.lowGfx
H.check(type(saveGfxPending) == "table" and saveGfxPending.active == true, "pending lowgfx snapshot persisted")
M.cvarSetCalls = {}
local callsBefore = {}
assertNoCvarWrites("initial reset", callsBefore)

-- ------------------------------------------ menu stage switches: no CVars
for _, sid in ipairs({ 2, 3, 4, 5, 6, 7, 1 }) do
	H.check(Play.SetStage(sid), "menu SetStage " .. sid)
	H.eq(Play._GetStageId(), sid, "menu active stage " .. sid)
	H.contains(Play._GetOverlayTitle(), "STAGE " .. sid, "menu title stage " .. sid)
	H.contains(Play._GetStatusText(), "Stage " .. sid .. " menu", "menu status stage " .. sid)
	H.eq(Play._GetStageLoadState().active, false, "no pool loading in empty menu switch " .. sid)
	H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx still active after stage " .. sid)
	H.eq(M.cvarSetCalls.graphicsQuality, nil, "stage " .. sid .. " did not rewrite graphicsQuality")
	H.eq(M.cvarSetCalls.graphicsViewDistance, nil, "stage " .. sid .. " did not rewrite graphicsViewDistance")
	H.eq(totalCalls(M.cvarSetCalls), 0, "stage " .. sid .. " issued zero SetCVar calls")
	local sw = Play._GetStageSwitchStats().last
	H.check(type(sw) == "table" and sw.kind == "select" and sw.stage == sid, "stage switch stats recorded " .. sid)
	H.eq(sw.cvarWrites, 0, "stage switch stats cvarWrites=0 for " .. sid)
	H.eq(sw.lowGfxApplies, 0, "stage switch stats applies=0 for " .. sid)
	H.eq(sw.lowGfxRestores, 0, "stage switch stats restores=0 for " .. sid)
end
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "still only one lowgfx apply after menu switches")
H.eq(Settings.GetLowGraphicsStats().restoreCount, 0, "no lowgfx restore during menu switches")

-- Stage selector buttons and slash command also switch without CVar writes.
local buttons = Play._GetButtons()
Play.SetStage(1)
buttons = Play._GetButtons()
buttons.stageNext:Click()
H.eq(Play._GetStageId(), 2, "Next selects Stage 2")
buttons.stagePrev:Click()
H.eq(Play._GetStageId(), 1, "Prev selects Stage 1")
env.command("/fpttouhou stage 4")
H.eq(Play._GetStageId(), 4, "stage command selects Stage 4")
assertNoCvarWrites("selector/command switches", callsBefore)
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount unchanged by selector/command")

-- Fullscreen toggles while the window stays open never touch CVars.
env.command("/fpttouhou fullscreen on")
H.eq(Play.IsFullscreen(), true, "fullscreen enabled")
H.check(Play.SetStage(5), "switch stage in fullscreen")
H.eq(Play._GetStageId(), 5, "fullscreen stage switch active")
env.command("/fpttouhou fullscreen off")
H.eq(Play.IsFullscreen(), false, "fullscreen disabled")
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx active across fullscreen toggles")
assertNoCvarWrites("fullscreen toggles", callsBefore)
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount unchanged by fullscreen toggles")

-- Restart/start keeps lowgfx applied with zero SetCVar calls.
Play.Restart()
H.eq(Play._GetPhase(), "playing", "Restart starts the selected stage")
H.eq(Play._GetStageId(), 5, "restart stage id 5")
H.eq(Play._GetSim().stageId, 5, "restart sim stage 5")
env.frames(10)
H.check(Play._GetPhase() == "playing" and Play._GetSim().stageId == 5, "stage 5 advances after start")
assertNoCvarWrites("start/restart", callsBefore)
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx still active while playing")
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount unchanged by restart")
local swStart = Play._GetStageSwitchStats().byKind.start
H.eq(swStart.cvarWrites, 0, "start stats zero cvar writes")
H.eq(swStart.lowGfxApplies, 0, "start stats zero applies")

-- ------------------------------------ switch while playing: bounded loading
local poolsBefore = 0
local poolTexturesBefore = 0
for _, pool in pairs(Play._GetTexturePools()) do
	poolsBefore = poolsBefore + 1
	poolTexturesBefore = poolTexturesBefore + #pool.items
end
H.check(poolTexturesBefore > 100, "stage 5 gameplay created pooled textures to rebind ("
	.. tostring(poolTexturesBefore) .. ")")
H.eq(Play._GetStageLoadState().active, false, "no load pending before switch")

M.textureCalls = 0
local selectStartCalls = totalCalls(M.cvarSetCalls)
H.check(Play.SetStage(2), "switch playing Stage 5 -> Stage 2")
H.eq(Play._GetStageId(), 2, "active stage 2")
H.eq(Play._GetPhase(), "menu", "stage switch returns to menu in place")
H.check(Play.IsShown(), "play frame stays shown across stage switch")
H.eq(M.textureCalls <= 16, true, "synchronous stage switch rebind work bounded ("
	.. tostring(M.textureCalls) .. " SetTexture calls)")
H.eq(totalCalls(M.cvarSetCalls), selectStartCalls, "playing stage switch issued zero SetCVar calls")
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx active after playing switch")
local load = Play._GetStageLoadState()
H.check(load.active, "playing stage switch starts incremental pool rebind")
H.check(load.poolTotal > load.budget, "deferred rebind exceeds one frame budget ("
	.. tostring(load.poolTotal) .. " > " .. tostring(load.budget) .. ")")
H.check(load.poolTotal >= 100, "queued large pool rebind work")
H.contains(Play._GetStatusText(), "Loading Stage 2", "loading progress visible in footer")
local saveAfterSwitch = rawget(_G, "FlightpathTouhouDB").play.save
H.check(saveAfterSwitch ~= nil and saveAfterSwitch.stage == 5, "switch while playing saves the Stage 5 run")

local maxStepTex = 0
local stepTexTotal = 0
local loadFrames = 0
while Play._GetStageLoadState().active and loadFrames < 80 do
	local beforeTex = M.textureCalls
	env.step(1 / 60)
	local delta = M.textureCalls - beforeTex
	if delta > maxStepTex then maxStepTex = delta end
	stepTexTotal = stepTexTotal + delta
	loadFrames = loadFrames + 1
	H.check(delta <= load.budget, "no stage-load frame exceeds texture-call budget ("
		.. tostring(delta) .. " > " .. tostring(load.budget) .. ")")
	H.check(Play._GetStageLoadState().lastFrameOps <= load.budget, "lastFrameOps bounded")
end
H.check(not Play._GetStageLoadState().active, "incremental stage load completes")
H.check(loadFrames >= 2, "stage load spanned multiple update ticks (" .. loadFrames .. ")")
H.check(loadFrames <= 30, "stage load completed in bounded frames (" .. loadFrames .. ")")
H.check(maxStepTex <= load.budget, "peak per-frame texture work bounded (" .. maxStepTex .. " <= " .. load.budget .. ")")
H.eq(stepTexTotal, load.poolTotal, "every queued pool texture rebound exactly once")
local loadResult = Play._GetStageLoadState().lastResult
H.check(type(loadResult) == "table", "last stage load result recorded")
H.eq(loadResult.stage, 2, "last load stage 2")
H.eq(loadResult.poolDone, load.poolTotal, "all pool items rebound")
H.eq(loadResult.maxFrameOps <= load.budget, true, "maxFrameOps bounded")
H.eq(loadResult.flushOps, 0, "incremental load needed no synchronous flush")
H.contains(Play._GetStatusText(), "Stage 2 menu", "normal menu status restored after loading")
H.eq(totalCalls(M.cvarSetCalls), selectStartCalls, "loading ticks issued zero SetCVar calls")
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount unchanged across playing switch")

-- Pool objects are reused, rebound to the new stage sheets, and current.
local pack = T.Stage1.LoadPack()
local stage2Sheets = {}
for sheetKey, sh in pairs(pack.stages[2].sheets) do stage2Sheets[sheetKey] = sh.path end
local sheetEpoch = Play._GetRenderCaches().sheetEpoch
local poolsAfter = Play._GetTexturePools()
for key, pool in pairs(poolsAfter) do
	local sheetKey = key:match("^[^:]+:(.+)$")
	if sheetKey and stage2Sheets[sheetKey] and not pool.solid then
		H.eq(pool.path, stage2Sheets[sheetKey], "pool rebound to stage 2 sheet: " .. key)
		H.eq(pool.epoch, sheetEpoch, "pool epoch current: " .. key)
		for i = 1, #pool.items do
			H.eq(pool.items[i].path, stage2Sheets[sheetKey], "pool item rebound: " .. key .. "[" .. i .. "]")
		end
	end
end
local warm2 = Play._GetWarmTextures()
for sheetKey, sh in pairs(pack.stages[2].sheets) do
	H.check(warm2[sh.path] ~= nil, "stage 2 sheet warmed: " .. sheetKey)
end
-- No stale stage 5 background sheet remains warmed.
for sheetKey, sh in pairs(pack.stages[5].sheets) do
	if not stage2Sheets[sheetKey] or stage2Sheets[sheetKey] ~= sh.path then
		H.eq(warm2[sh.path], nil, "no stale stage 5 warm texture: " .. sheetKey)
	end
end

-- Starting stage 2 after loading still works and keeps lowgfx active.
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 2 starts after loading")
H.eq(Play._GetSim().stageId, 2, "Stage 2 sim stage")
H.eq(Play._GetVisual().playerVM.fileKey, "player", "Stage 2 player visual")
env.frames(6)
H.check(Play._GetRenderStats().player == true, "Stage 2 renders player first frames")
H.check((Play._GetRenderStats().bgCells or 0) > 0, "Stage 2 renders background first frames")
H.eq(Play._GetRenderStats().poolCapped or 0, 0, "no capped sprites on Stage 2 start")
assertNoCvarWrites("start after bounded load", callsBefore)
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount still one after bounded start")

-- Restart while playing does not touch CVars.
Play.Restart()
H.eq(Play._GetPhase(), "playing", "Restart while playing")
env.frames(2)
assertNoCvarWrites("restart while playing", callsBefore)
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount still one after restart")

-- ------------------------------------- rapid switching / cancellation safe
H.check(Play.SetStage(3), "rapid switch to 3")
H.eq(Play._GetPhase(), "menu", "rapid switch 3 returns menu")
env.step(1 / 60)
H.check(Play._GetStageLoadState().active, "stage 3 load in progress")
H.check(Play.SetStage(4), "rapid switch to 4 cancels previous queue")
env.step(1 / 60)
H.check(Play.SetStage(5), "rapid switch to 5")
H.eq(Play.SetStage(5), true, "same-stage SetStage while loading is a no-op")
local rapidFrames = 0
while Play._GetStageLoadState().active and rapidFrames < 80 do
	env.step(1 / 60)
	rapidFrames = rapidFrames + 1
end
H.check(not Play._GetStageLoadState().active, "rapid final stage load completes")
H.eq(Play._GetStageId(), 5, "final rapid stage is 5")
H.contains(Play._GetOverlayTitle(), "STAGE 5", "final menu title after rapid switching")
H.contains(Play._GetStatusText(), "Stage 5 menu", "final status after rapid switching")
H.eq(Play._GetStageLoadState().lastResult.stage, 5, "final load result stage 5")
local stage5Sheets = {}
for sheetKey, sh in pairs(pack.stages[5].sheets) do stage5Sheets[sheetKey] = sh.path end
local epoch5 = Play._GetRenderCaches().sheetEpoch
for key, pool in pairs(Play._GetTexturePools()) do
	local sheetKey = key:match("^[^:]+:(.+)$")
	if sheetKey and stage5Sheets[sheetKey] and not pool.solid then
		H.eq(pool.path, stage5Sheets[sheetKey], "rapid final pool path " .. key)
		H.eq(pool.epoch, epoch5, "rapid final pool epoch " .. key)
	end
end
local warm5 = Play._GetWarmTextures()
for sheetKey, sh in pairs(pack.stages[5].sheets) do
	H.check(warm5[sh.path] ~= nil, "rapid final stage 5 sheet warmed: " .. sheetKey)
end
for sheetKey, sh in pairs(pack.stages[4].sheets) do
	if not stage5Sheets[sheetKey] or stage5Sheets[sheetKey] ~= sh.path then
		H.eq(warm5[sh.path], nil, "rapid switching left no stage 4 warm texture: " .. sheetKey)
	end
end
assertNoCvarWrites("rapid switching", callsBefore)
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx active after rapid switching")
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount unchanged by rapid switching")

-- Immediate Start with pending load flushes remaining work before gameplay.
H.check(Play.SetStage(6), "switch to 6 before immediate start")
H.check(Play._GetStageLoadState().active, "stage 6 load pending before immediate start")
Play.Restart()
H.eq(Play._GetPhase(), "playing", "Restart flushes pending load and plays")
H.eq(Play._GetStageLoadState().active, false, "pending load flushed before play")
H.check(Play._GetStageLoadState().lastResult.flushOps > 0, "flush completed remaining pool rebinds")
H.eq(Play._GetSim().stageId, 6, "immediate start sim stage 6")
env.frames(3)
H.eq(Play._GetRenderStats().player, true, "flushed stage 6 renders player")
H.eq(Settings.GetLowGraphicsState().active, true, "lowgfx active after immediate start")
assertNoCvarWrites("immediate start flush", callsBefore)
H.eq(Settings.GetLowGraphicsState().applyCount, 1, "applyCount still one")

-- ------------------------------------------- debounced transient hide/show
H.check(Play.IsShown(), "window shown before transient hide")
local frame = Play._GetFrame()
local statsBeforeHide = Settings.GetLowGraphicsStats()
frame:Hide()
H.eq(Play._GetPhase(), "hidden", "frame hide sets hidden phase")
H.eq(Settings.IsLowGraphicsDebouncePending(), true, "hide schedules lowgfx restore debounce")
env.frames(2)
H.eq(Settings.GetLowGraphicsState().active, true, "debounce keeps lowgfx applied briefly")
frame:Show()
Play.Open()
H.eq(Play._GetPhase(), "menu", "transient show returns to menu")
H.eq(Settings.IsLowGraphicsDebouncePending(), false, "show cancels pending restore debounce")
env.frames(30)
H.eq(Settings.GetLowGraphicsState().active, true, "fast hide/show keeps lowgfx active")
H.eq(Settings.GetLowGraphicsStats().restoreCount, statsBeforeHide.restoreCount, "fast hide/show caused no restore")
H.eq(Settings.GetLowGraphicsStats().applyCount, statsBeforeHide.applyCount, "fast hide/show caused no reapply")
assertNoCvarWrites("fast hide/show", callsBefore)

-- Sustained direct hide (not Play.Close) restores after the debounce.
frame:Hide()
env.frames(20)
H.eq(Settings.IsLowGraphicsDebouncePending(), false, "debounce expired after sustained hide")
H.eq(Settings.GetLowGraphicsState().active, false, "sustained hide restores after debounce")
H.eq(M.cvars.graphicsQuality, "9", "graphicsQuality restored after sustained hide")
H.eq(M.cvars.graphicsViewDistance, "9", "graphicsViewDistance restored after sustained hide")
H.eq(M.cvars.graphicsSSAO, "4", "graphicsSSAO restored after sustained hide")
H.eq(M.cvars.maxFPS, "120", "maxFPS untouched by restore")
H.eq(M.cvarSetCalls.maxFPS, nil, "maxFPS never SetCVar")
frame:Show()
Play.Open()
H.eq(Settings.GetLowGraphicsState().active, true, "reopen after sustained hide reapplies once")
H.eq(M.cvars.graphicsQuality, "0", "graphicsQuality lowered again")
local applyAfterHide = Settings.GetLowGraphicsState().applyCount
H.eq(applyAfterHide, 2, "second logical open applies once")

-- ------------------------------------------- true close restores immediately
M.cvarSetCalls = {}
local restoreBeforeClose = Settings.GetLowGraphicsState().restoreCount
H.check(Play.IsShown(), "window shown before close")
Play.Close()
H.check(not Play.IsShown(), "Play.Close hides frame")
H.eq(Settings.GetLowGraphicsState().active, false, "Play.Close restores lowgfx immediately")
H.eq(Settings.GetLowGraphicsState().restoreCount, restoreBeforeClose + 1, "close counted one restore")
H.eq(Settings.IsLowGraphicsDebouncePending(), false, "close cancels debounce")
for name, original in pairs(highCvars) do
	H.eq(M.cvars[name], original, "close restored exact " .. name)
end
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "close cleared pending snapshot")
env.frames(30)
H.eq(Settings.GetLowGraphicsState().active, false, "closed window stays restored")
H.check(Play.Open(), "reopen after close")
H.eq(Settings.GetLowGraphicsState().active, true, "reopen applies lowgfx once")
H.eq(M.cvars.graphicsQuality, "0", "reopen lowered graphicsQuality")
H.eq(Settings.GetLowGraphicsState().applyCount, applyAfterHide + 1, "reopen incremented applyCount once")
H.eq(M.cvarSetCalls.maxFPS, nil, "reopen never touches maxFPS")

-- Setting off restores immediately; setting on applies once with zero
-- redundant SetCVar calls when target values are already in place.
env.command("/fpttouhou lowgfx off")
H.eq(Settings.GetLowGraphicsState().active, false, "setting off restores")
H.eq(M.cvars.graphicsQuality, "9", "setting off restored graphicsQuality")
env.command("/fpttouhou lowgfx probe")
local probeText = table.concat(M.messages, "\n")
H.contains(probeText, "lowgfx probe: autoLowGfx=off active=off", "probe summary after off")
H.contains(probeText, "applies=", "probe reports apply counter")
H.contains(probeText, "restores=", "probe reports restore counter")
H.contains(probeText, "writeCalls=", "probe reports write call counter")
H.contains(probeText, "skippedEqual=", "probe reports skipped redundant writes")
env.command("/fpttouhou lowgfx on")
H.eq(Settings.GetLowGraphicsState().active, true, "setting on applies again")
H.eq(M.cvars.graphicsQuality, "0", "setting on lowered again")

-- All CVars already at their low targets: enabling issues zero SetCVar calls.
env.command("/fpttouhou lowgfx off")
for name, low in pairs(Settings.LOW_GFX_NAMES) do M.cvars[name] = low end
M.cvarSetCalls = {}
env.command("/fpttouhou lowgfx on")
H.eq(Settings.GetLowGraphicsState().active, true, "already-low apply active")
H.eq(totalCalls(M.cvarSetCalls), 0, "redundant apply at targets issued zero SetCVar calls")
H.check(Settings.GetLowGraphicsState().skippedEqual >= #Settings.LOW_GFX_TARGETS,
	"every already-equal target counted as skipped")
env.command("/fpttouhou lowgfx off")
H.eq(totalCalls(M.cvarSetCalls), 0, "restoring already-equal originals issued zero SetCVar calls")

H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB plain after stage switch checks")
H.finish("stage_switch")
