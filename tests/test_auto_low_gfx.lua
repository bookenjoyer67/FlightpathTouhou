-- Optional Auto-low graphics in window: persistent play.autoLowGfx default
-- off, Settings panel toggle + /fpttouhou lowgfx command, lowers the real
-- modern WoW Forever 1.60 Config.wtf dual-profile CVars (normal graphics* +
-- shared + raidGraphics*/RAID* + legacy fallbacks) while the play window is
-- visible, restores exact original string/number values on hide/close/logout/
-- disable, persists a pending snapshot for reload recovery, never reapplies
-- per frame, and provides /fpttouhou lowgfx probe diagnostics.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: auto_low_gfx (skipped: local data pack not generated)")
	return
end
probe:close()

local EXPECTED_TARGETS = {
	graphicsQuality = "0",
	graphicsViewDistance = "0",
	graphicsEnvironmentDetail = "0",
	graphicsGroundClutter = "0",
	graphicsShadowQuality = "0",
	graphicsParticleDensity = "0",
	graphicsSpellDensity = "0",
	graphicsTextureResolution = "0",
	graphicsLiquidDetail = "0",
	graphicsPBRLiquidDetail = "0",
	graphicsProjectedTextures = "0",
	graphicsSSAO = "0",
	graphicsDepthEffects = "0",
	graphicsLightMode = "0",
	graphicsComputeEffects = "0",
	graphicsOutlineMode = "0",
	graphicsSunshafts = "0",
	sunShafts = "0",
	waterDetail = "0",
	projectedTextures = "0",
	SSAO = "0",
	pbrLiquidDetail = "0",
	groundEffectDensity = "0",
	groundEffectDist = "70",
	groundEffectFade = "0",
	shadowMode = "0",
	shadowNumCascades = "1",
	shadowSoft = "0",
	shadowTextureSize = "512",
	shadowBlendCascades = "0",
	raidGraphicsQuality = "0",
	raidGraphicsViewDistance = "0",
	raidGraphicsEnvironmentDetail = "0",
	raidGraphicsGroundClutter = "0",
	raidGraphicsShadowQuality = "0",
	raidGraphicsParticleDensity = "0",
	raidGraphicsSpellDensity = "0",
	raidGraphicsTextureResolution = "0",
	raidGraphicsLiquidDetail = "0",
	raidGraphicsPBRLiquidDetail = "0",
	raidGraphicsProjectedTextures = "0",
	raidGraphicsSSAO = "0",
	raidGraphicsDepthEffects = "0",
	raidGraphicsLightMode = "0",
	raidGraphicsComputeEffects = "0",
	raidGraphicsOutlineMode = "0",
	raidGraphicsSunshafts = "0",
	RAIDsunShafts = "0",
	RAIDWaterDetail = "0",
	RAIDprojectedTextures = "0",
	RAIDSSAO = "0",
	RAIDgroundEffectDensity = "0",
	RAIDgroundEffectDist = "70",
	RAIDshadowMode = "0",
	RAIDshadowNumCascades = "1",
	RAIDshadowBlendCascades = "0",
	RAIDparticleDensity = "0",
	RAIDparticleMTDensity = "0",
}

local function copyMap(t)
	local out = {}
	for k, v in pairs(t) do out[k] = v end
	return out
end

local function sameCalls(a, b)
	for k, v in pairs(a) do if b[k] ~= v then return false, k end end
	for k, v in pairs(b) do if a[k] ~= v then return false, k end end
	return true
end

local function expectRestored(actual, original, label)
	H.eq(actual, original, label .. " value")
	H.eq(type(actual), type(original), label .. " exact value type")
end

local function buildTargets(settings)
	local targets = {}
	local count = 0
	for i = 1, #settings.LOW_GFX_TARGETS do
		local name, low = settings.LOW_GFX_TARGETS[i][1], settings.LOW_GFX_TARGETS[i][2]
		H.eq(targets[name], nil, "duplicate low-gfx target " .. name)
		targets[name] = low
		count = count + 1
	end
	return targets, count
end

-- Config.wtf-style values from the real modern client (dual profile:
-- normal/world + shared + raidGraphics*/RAID* + legacy fallbacks).
local configCvars = {
	graphicsQuality = "9",
	graphicsViewDistance = "9",
	graphicsEnvironmentDetail = "9",
	graphicsGroundClutter = "9",
	graphicsShadowQuality = "5",
	graphicsParticleDensity = "4",
	graphicsSpellDensity = "2",
	graphicsTextureResolution = "2",
	graphicsLiquidDetail = "3",
	graphicsPBRLiquidDetail = "2",
	graphicsProjectedTextures = "1",
	graphicsSSAO = "4",
	graphicsDepthEffects = "3",
	graphicsLightMode = "3",
	graphicsComputeEffects = "4",
	graphicsOutlineMode = "0",
	graphicsSunshafts = "3",
	sunShafts = "2",
	waterDetail = "3",
	projectedTextures = "1",
	SSAO = "4",
	pbrLiquidDetail = "2",
	groundEffectDensity = "48",
	groundEffectDist = 320,       -- numeric original form
	groundEffectFade = "370",
	shadowMode = "4",
	shadowNumCascades = 4,        -- numeric original form
	shadowSoft = "1",
	shadowTextureSize = "2048",
	shadowBlendCascades = "1",
	refraction = "2",
	weatherDensity = "3",
	volumeFogLevel = "4",
	giQuality = "4",
	raidGraphicsQuality = "4",
	raidGraphicsViewDistance = "4",
	raidGraphicsEnvironmentDetail = "4",
	raidGraphicsGroundClutter = "4",
	raidGraphicsShadowQuality = "2",
	raidGraphicsParticleDensity = "2",
	raidGraphicsSpellDensity = "1",
	raidGraphicsTextureResolution = "2",
	raidGraphicsLiquidDetail = "2",
	raidGraphicsPBRLiquidDetail = "1",
	raidGraphicsProjectedTextures = "1",
	raidGraphicsSSAO = "2",
	raidGraphicsDepthEffects = "2",
	raidGraphicsLightMode = "1",
	raidGraphicsComputeEffects = "2",
	raidGraphicsOutlineMode = "1",
	raidGraphicsSunshafts = "2",
	RAIDsunShafts = "1",
	RAIDWaterDetail = "2",
	RAIDprojectedTextures = "1",
	RAIDSSAO = "2",
	RAIDpbrLiquidDetail = "1",
	RAIDgroundEffectDensity = "32",
	RAIDgroundEffectDist = "160",
	RAIDgroundEffectFade = "370",
	RAIDshadowMode = "2",
	RAIDshadowNumCascades = "3",
	RAIDshadowSoft = "1",
	RAIDshadowTextureSize = "2048",
	RAIDshadowBlendCascades = "1",
	RAIDparticleDensity = "50",
	RAIDparticleMTDensity = "70",
	RAIDentityShadowFadeScale = "20",
	RAIDrefraction = "1",
	RAIDweatherDensity = "1",
	RAIDVolumeFogLevel = "2",
	RAIDgiQuality = "2",
	RAIDOutlineEngineMode = "1",
	RAIDreflectionMode = "2",
	RAIDrippleDetail = "1",
	viewDistance = "7",
	environmentDetail = "3",
	shadowQuality = 3,            -- numeric legacy original form
	particleDensity = "5",
	textureResolution = "1",
	texRes = "1",
	specular = "2",
	trilinear = "1",
	multisampling = "2",
	maxFPS = "120",
	Sound_EnableSFX = "0",
	fullscreen = "0",
	vsync = "0",
	uiScale = "1",
	resolution = "1920x1080",
}

-- ---------------------------------------------------------------- default off
local env = H.boot({ dataPack = true, apiCostMs = 0.00005, cvars = configCvars })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
local TARGETS, TARGET_COUNT = buildTargets(Settings)
H.eq(T.VERSION, "0.100.0", "addon version")
for name, low in pairs(EXPECTED_TARGETS) do
	H.eq(TARGETS[name], low, "required real-profile low target " .. name)
end
for _, forbidden in ipairs({
	"vsync", "fullscreen", "resolution", "refreshRate", "uiScale",
	"Sound_EnableSFX", "Sound_MasterVolume", "maxFPS", "GxWindowedResolution",
	"GxApi", "targetFPS",
}) do
	H.eq(TARGETS[forbidden], nil, "forbidden cvar excluded from targets: " .. forbidden)
end
for name in pairs(TARGETS) do
	H.check(configCvars[name] ~= nil, "test config seeds every target cvar: " .. name)
end
H.eq(Settings.GetAutoLowGfx(), false, "autoLowGfx defaults off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.autoLowGfx, false, "autoLowGfx persisted plain false")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "autoLowGfx: off", "summary includes autoLowGfx off")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "play menu auto-opened")
H.eq(next(M.cvarSetCalls), nil, "default off never calls SetCVar on boot")
env.frames(120)
H.eq(next(M.cvarSetCalls), nil, "default off never calls SetCVar while open")
for name, value in pairs(configCvars) do
	expectRestored(M.cvars[name], value, "default off untouched " .. name)
end
H.eq(Settings.GetLowGraphicsState().active, false, "state inactive by default")

-- Settings panel has the toggle and shows Off.
H.check(Play.OpenSettings(), "settings panel opens")
local sb = Play._GetSettingsButtons()
H.check(sb.autoLowGfx ~= nil, "settings panel has Auto-low graphics toggle")
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: Off", "toggle label off by default")
H.eq(next(M.cvarSetCalls), nil, "opening settings does not touch CVars while off")

-- ------------------------------------------- enable via panel: lower existing
sb.autoLowGfx:Click()
H.eq(Settings.GetAutoLowGfx(), true, "panel click enables autoLowGfx")
H.eq(rawget(_G, "FlightpathTouhouDB").play.autoLowGfx, true, "panel toggle persisted on")
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: On", "toggle label on")
local state = Settings.GetLowGraphicsState()
H.eq(state.active, true, "graphics lowering active while window visible")
H.eq(state.count, TARGET_COUNT, "every real-profile target cvar original recorded")
local pending = rawget(_G, "FlightpathTouhouDB").play.lowGfx
H.check(type(pending) == "table" and pending.active == true, "pending snapshot persisted active")
H.check(type(pending.originals) == "table", "pending snapshot stores originals")
for name, low in pairs(TARGETS) do
	expectRestored(state.originals[name], configCvars[name], "saved original " .. name)
	expectRestored(pending.originals[name], configCvars[name], "persisted original " .. name)
	H.eq(M.cvars[name], low, "lowered " .. name)
	local alreadyTarget = tostring(configCvars[name]) == tostring(low)
	local wantCalls = 1
	if alreadyTarget then wantCalls = nil end
	H.eq(M.cvarSetCalls[name], wantCalls,
		"SetCVar called once to lower " .. name .. (alreadyTarget and " (skipped because already target)" or ""))
end
H.check(Settings.GetLowGraphicsState().skippedEqual >= 1, "already-target CVar counted as skipped")
for name, value in pairs({ maxFPS = "120", Sound_EnableSFX = "0", fullscreen = "0", vsync = "0", uiScale = "1", resolution = "1920x1080" }) do
	expectRestored(M.cvars[name], value, "unrelated cvar untouched " .. name)
	H.eq(M.cvarSetCalls[name], nil, "unrelated cvar never SetCVar " .. name)
end
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "low gfx DB plain")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "settings closed")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "window still visible")

-- Probe diagnostics list candidate names/values/write/lowered state.
env.command("/fpttouhou lowgfx probe")
local probeText = table.concat(env.M.messages, "\n")
H.contains(probeText, "lowgfx probe: autoLowGfx=on active=on", "probe summary line")
H.contains(probeText, "lowgfx probe graphicsQuality: exists=yes value=0 target=0 original=9 write=ok lowered=yes",
	"probe graphicsQuality lowered")
H.contains(probeText, "lowgfx probe graphicsViewDistance: exists=yes value=0 target=0 original=9 write=ok lowered=yes",
	"probe graphicsViewDistance")
H.contains(probeText, "lowgfx probe graphicsSSAO: exists=yes value=0 target=0 original=4 write=ok lowered=yes",
	"probe graphicsSSAO")
H.contains(probeText, "lowgfx probe raidGraphicsQuality: exists=yes value=0 target=0 original=4 write=ok lowered=yes",
	"probe raidGraphicsQuality")
H.contains(probeText, "lowgfx probe RAIDSSAO: exists=yes value=0 target=0 original=2 write=ok lowered=yes",
	"probe RAIDSSAO")
H.contains(probeText, "lowgfx probe groundEffectDist: exists=yes value=70 target=70 original=320 write=ok lowered=yes",
	"probe groundEffectDist numeric original")
H.contains(probeText, "lowgfx probe shadowTextureSize: exists=yes value=512 target=512 original=2048 write=ok lowered=yes",
	"probe shadowTextureSize")
H.check(not probeText:find("lowgfx probe maxFPS", 1, true), "probe omits non-target maxFPS")
H.check(not probeText:find("lowgfx probe vsync", 1, true), "probe omits excluded vsync")

-- ------------------------------------------- steady frames: no repeated SetCVar
local callsSnapshot = copyMap(M.cvarSetCalls)
env.frames(120)
local same, diffName = sameCalls(M.cvarSetCalls, callsSnapshot)
H.check(same, "no repeated SetCVar across steady frames (changed " .. tostring(diffName) .. ")")
H.eq(Settings.GetLowGraphicsState().active, true, "still active after steady frames")
H.eq(Settings.GetLowGraphicsState().count, TARGET_COUNT, "same originals after steady frames")
for name, low in pairs(TARGETS) do
	H.eq(M.cvars[name], low, "still lowered " .. name)
end

-- Submenus keep the window visible: graphics stay lowered without churn.
H.check(Play.OpenReplays(), "replays submenu opens")
env.frames(5)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar while submenu open")
H.eq(Settings.GetLowGraphicsState().active, true, "still active in submenu")
Play.CloseReplays()
env.frames(5)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar after submenu closes")
H.eq(M.cvars.graphicsViewDistance, "0", "still lowered after submenu")

-- --------------------------------------------- disable while active restores
env.command("/fpttouhou lowgfx off")
H.check(H.findMessage(env, "lowgfx: off") ~= nil, "lowgfx off chat response")
H.eq(Settings.GetAutoLowGfx(), false, "command turns autoLowGfx off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.autoLowGfx, false, "command off persisted")
H.eq(Settings.GetLowGraphicsState().active, false, "restored when setting turned off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "pending snapshot cleared on restore")
for name, original in pairs(configCvars) do
	expectRestored(M.cvars[name], original, "restored exact " .. name)
end
for name, low in pairs(TARGETS) do
	local alreadyTarget = tostring(configCvars[name]) == tostring(low)
	local wantCalls = 2
	if alreadyTarget then wantCalls = nil end
	H.eq(M.cvarSetCalls[name], wantCalls,
		"one lower + one restore SetCVar for " .. name)
end
H.eq(M.cvarSetCalls.maxFPS, nil, "maxFPS still never touched")
H.eq(M.cvarSetCalls.vsync, nil, "vsync still never touched")
callsSnapshot = copyMap(M.cvarSetCalls)
env.frames(60)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar after restoring")

-- Toggle on via command while visible lowers again with fresh originals.
env.command("/fpttouhou lowgfx on")
H.check(H.findMessage(env, "lowgfx: on") ~= nil, "lowgfx on chat response")
H.eq(Settings.GetAutoLowGfx(), true, "command on")
H.eq(M.cvars.graphicsShadowQuality, "0", "lowered again via command")
H.eq(M.cvars.graphicsViewDistance, "0", "lowered graphicsViewDistance again via command")
H.eq(Settings.GetLowGraphicsState().originals.graphicsShadowQuality, "5", "fresh string original captured")
H.eq(Settings.GetLowGraphicsState().originals.shadowQuality, 3, "fresh numeric legacy original captured")
H.eq(Settings.GetLowGraphicsState().originals.groundEffectDist, 320, "fresh numeric groundEffectDist original captured")
env.command("/fpttouhou lowgfx status")
H.check(H.findMessage(env, "lowgfx: on (active)") ~= nil, "status reports on active")
H.eq(M.cvars.graphicsViewDistance, "0", "status does not alter CVars")

-- Panel toggle off while active restores exact originals too.
H.check(Play.OpenSettings(), "settings opens again")
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: On", "panel shows On while active")
sb.autoLowGfx:Click()
H.eq(Settings.GetAutoLowGfx(), false, "panel turns autoLowGfx off while active")
H.eq(Settings.GetLowGraphicsState().active, false, "panel toggle-off restores")
for name, original in pairs(configCvars) do
	expectRestored(M.cvars[name], original, "panel restore exact " .. name)
end
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: Off", "panel label Off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "pending cleared after panel restore")
sb.back:Click()

-- -------------------------- closing the window restores; reopening lowers anew
env.command("/fpttouhou lowgfx on")
H.eq(M.cvars.graphicsShadowQuality, "0", "lowered before close")
local beforeCloseCalls = copyMap(M.cvarSetCalls)
Play.Close()
H.check(not Play.IsShown(), "play window closed")
H.eq(Settings.GetLowGraphicsState().active, false, "close restores graphics")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "close clears pending snapshot")
for name, original in pairs(configCvars) do
	expectRestored(M.cvars[name], original, "close restore exact " .. name)
end
for name, low in pairs(TARGETS) do
	local alreadyTarget = tostring(configCvars[name]) == tostring(low)
	if not alreadyTarget then
		H.eq(M.cvarSetCalls[name], (beforeCloseCalls[name] or 0) + 1, "close restored target once: " .. name)
	else
		H.eq(M.cvarSetCalls[name], beforeCloseCalls[name], "already-target CVar wrote nothing on close: " .. name)
	end
end
local afterCloseCalls = copyMap(M.cvarSetCalls)
env.frames(60)
H.check(sameCalls(M.cvarSetCalls, afterCloseCalls), "closed window never reapplies")
H.check(Play.Open(), "reopen window")
H.eq(Settings.GetLowGraphicsState().active, true, "reopen lowers again while setting on")
H.eq(M.cvars.graphicsShadowQuality, "0", "reopen lowered graphicsShadowQuality")
H.eq(Settings.GetLowGraphicsState().originals.graphicsShadowQuality, "5", "reopen recaptured original")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx.active, true, "reopen persisted fresh pending")

-- ------------------------------------- hidden window: enabling does not apply
Play.Close()
H.eq(Settings.GetLowGraphicsState().active, false, "closed restored before hidden test")
env.command("/fpttouhou lowgfx off")
callsSnapshot = copyMap(M.cvarSetCalls)
env.command("/fpttouhou lowgfx on")
H.eq(Settings.GetAutoLowGfx(), true, "enabled while hidden")
H.eq(Settings.GetLowGraphicsState().active, false, "enabling while hidden does not lower")
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "hidden enable made no SetCVar calls")
for name, original in pairs(configCvars) do
	expectRestored(M.cvars[name], original, "hidden cvar unchanged " .. name)
end
H.check(Play.Open(), "open after hidden enable")
H.eq(Settings.GetLowGraphicsState().active, true, "open lowers")
H.eq(M.cvars.graphicsViewDistance, "0", "open lowered graphicsViewDistance")
env.command("/fpttouhou lowgfx bogus")
H.check(H.findMessage(env, "usage: /fpttouhou lowgfx") ~= nil, "lowgfx usage on bad argument")

-- ------------------------------------------------------- logout restores all
M.SendEvent("PLAYER_LOGOUT")
H.eq(Settings.GetLowGraphicsState().active, false, "logout restores graphics")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "logout clears pending snapshot")
for name, original in pairs(configCvars) do
	expectRestored(M.cvars[name], original, "logout restore exact " .. name)
end

-- ------------------------------------------ reload restores pending on boot
local envReload = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = {
		graphicsQuality = "0", graphicsViewDistance = "0",
		graphicsShadowQuality = "0", graphicsSSAO = "0",
		graphicsGroundClutter = "0", shadowNumCascades = 1,
		raidGraphicsQuality = "0", raidGraphicsViewDistance = "0",
		maxFPS = "120",
	},
	graphicsQualityPresets = {
		["5"] = {
			graphicsViewDistance = "6", graphicsShadowQuality = "4",
			graphicsSSAO = "2", graphicsGroundClutter = "6",
		},
	},
	raidGraphicsQualityPresets = {
		["3"] = { raidGraphicsViewDistance = "4" },
	},
	seed = {
		play = {
			autoLowGfx = true,
			openOnLogin = false,
			lowGfx = {
				active = true,
				originals = {
					graphicsQuality = "5",
					graphicsViewDistance = "7",
					graphicsShadowQuality = 3,
					graphicsSSAO = "1",
					graphicsGroundClutter = "5",
					shadowNumCascades = 4,
					raidGraphicsQuality = "3",
					raidGraphicsViewDistance = "3",
				},
			},
		},
	},
})
local MR, TR, PlayR = envReload.M, envReload.T, envReload.T.Play
local SR = TR.Settings
H.eq(SR.GetAutoLowGfx(), true, "reload seed keeps autoLowGfx on")
expectRestored(MR.cvars.graphicsQuality, "5", "reload restored graphicsQuality preset")
expectRestored(MR.cvars.graphicsViewDistance, "7", "reload restored graphicsViewDistance")
expectRestored(MR.cvars.graphicsShadowQuality, 3, "reload restored numeric graphicsShadowQuality")
expectRestored(MR.cvars.graphicsSSAO, "1", "reload restored graphicsSSAO")
expectRestored(MR.cvars.graphicsGroundClutter, "5", "reload restored graphicsGroundClutter")
expectRestored(MR.cvars.shadowNumCascades, 4, "reload restored numeric shadowNumCascades")
expectRestored(MR.cvars.raidGraphicsQuality, "3", "reload restored raidGraphicsQuality preset")
expectRestored(MR.cvars.raidGraphicsViewDistance, "3", "reload restored raidGraphicsViewDistance")
H.eq(MR.cvars.maxFPS, "120", "reload did not touch maxFPS")
H.eq(MR.cvarSetCalls.maxFPS, nil, "reload no maxFPS SetCVar")
H.eq(MR.cvarSetCalls.graphicsViewDistance, 2, "reload restored graphicsViewDistance then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.graphicsShadowQuality, 2, "reload restored graphicsShadowQuality then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.graphicsSSAO, 2, "reload restored graphicsSSAO then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.graphicsGroundClutter, 2, "reload restored graphicsGroundClutter then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.raidGraphicsViewDistance, 2, "reload restored raidGraphicsViewDistance then re-asserted after raid cascade")
H.eq(MR.cvarSetCalls.graphicsQuality, 1, "reload restored graphicsQuality once before any apply")
H.eq(MR.cvarSetCalls.raidGraphicsQuality, 1, "reload restored raidGraphicsQuality once before any apply")
H.eq(SR.GetLowGraphicsState().active, false, "reload pending restored then cleared")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "reload pending snapshot cleared")
H.check(not PlayR.IsShown(), "openOnLogin off leaves window closed after restore")
envReload.frames(60)
H.eq(MR.cvarSetCalls.graphicsViewDistance, 2, "closed reload window does not reapply")
expectRestored(MR.cvars.graphicsViewDistance, "7", "closed reload graphicsViewDistance stays restored")
-- Manual open now lowers again and saves the restored originals (not lowered).
envReload.command("/fpttouhou play")
H.check(PlayR.IsShown(), "manual open after reload")
H.eq(MR.cvars.graphicsQuality, "0", "manual open lowered graphicsQuality")
H.eq(MR.cvars.graphicsViewDistance, "0", "manual open lowered graphicsViewDistance")
H.eq(MR.cvars.graphicsShadowQuality, "0", "manual open lowered graphicsShadowQuality")
H.eq(MR.cvars.raidGraphicsQuality, "0", "manual open lowered raidGraphicsQuality")
H.eq(SR.GetLowGraphicsState().originals.graphicsQuality, "5", "fresh preset original from restored values")
H.eq(SR.GetLowGraphicsState().originals.graphicsViewDistance, "7", "fresh originals from restored values")
H.eq(SR.GetLowGraphicsState().originals.graphicsShadowQuality, 3, "fresh numeric originals from restored values")
PlayR.Close()
expectRestored(MR.cvars.graphicsQuality, "5", "manual close restored graphicsQuality")
expectRestored(MR.cvars.graphicsViewDistance, "7", "manual close restored graphicsViewDistance")
expectRestored(MR.cvars.graphicsShadowQuality, 3, "manual close restored numeric graphicsShadowQuality")
expectRestored(MR.cvars.raidGraphicsQuality, "3", "manual close restored raidGraphicsQuality")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "manual close cleared pending")

-- Corrupt pending data is sanitized (unknown/non-scalar originals dropped),
-- only valid known CVars restored, and invalid snapshots cleared.
local envBad = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = {
		graphicsQuality = "0", graphicsViewDistance = "0",
		graphicsShadowQuality = "0", raidGraphicsQuality = "0",
		maxFPS = "120",
	},
	seed = {
		play = {
			openOnLogin = false,
			lowGfx = {
				active = true,
				originals = {
					graphicsQuality = "4",
					graphicsViewDistance = "6",
					graphicsShadowQuality = { bad = true },
					raidGraphicsQuality = "2",
					maxFPS = "60",
					unknownCvar = "5",
				},
			},
		},
	},
})
H.eq(envBad.M.cvars.graphicsQuality, "4", "valid pending preset original restored")
H.eq(envBad.M.cvars.graphicsViewDistance, "6", "valid pending graphics original restored")
H.eq(envBad.M.cvars.raidGraphicsQuality, "2", "valid pending raid preset original restored")
H.eq(envBad.M.cvars.graphicsShadowQuality, "0", "non-scalar pending original dropped")
H.eq(envBad.M.cvars.maxFPS, "120", "non-target pending cvar dropped")
H.eq(envBad.M.cvarSetCalls.maxFPS, nil, "non-target pending cvar never restored")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "corrupt pending snapshot cleared")

-- -------------------- dual preset cascade (apply + exact restore)
-- Both the normal graphicsQuality preset and the raidGraphicsQuality preset
-- may rewrite dependent CVars internally. Apply snapshots every original
-- before SetCVar, and restore re-asserts saved individuals after both cascades.
local cascadePresets = {
	["0"] = {
		graphicsViewDistance = "0", graphicsEnvironmentDetail = "0",
		graphicsGroundClutter = "0", graphicsShadowQuality = "0",
		graphicsParticleDensity = "0", graphicsSpellDensity = "0",
		graphicsTextureResolution = "0", graphicsLiquidDetail = "0",
		graphicsPBRLiquidDetail = "0", graphicsProjectedTextures = "0",
		graphicsSSAO = "0", graphicsDepthEffects = "0", graphicsLightMode = "0",
		graphicsComputeEffects = "0", graphicsOutlineMode = "0",
		sunShafts = "0", waterDetail = "0", groundEffectDensity = "0",
		groundEffectDist = "70", shadowMode = "0", shadowNumCascades = "1",
		shadowSoft = "0", shadowTextureSize = "512", shadowBlendCascades = "0",
	},
	["5"] = {
		graphicsViewDistance = "6", graphicsEnvironmentDetail = "2",
		graphicsGroundClutter = "5", graphicsShadowQuality = "4",
		graphicsParticleDensity = "4", graphicsSpellDensity = "1",
		graphicsTextureResolution = "1", graphicsLiquidDetail = "1",
		graphicsPBRLiquidDetail = "1", graphicsProjectedTextures = "1",
		graphicsSSAO = "2", graphicsDepthEffects = "2", graphicsLightMode = "2",
		graphicsComputeEffects = "2", graphicsOutlineMode = "1",
		sunShafts = "1", waterDetail = "1", groundEffectDensity = "6",
		groundEffectDist = "90", shadowMode = "2", shadowNumCascades = "4",
		shadowSoft = "1", shadowTextureSize = "2048", shadowBlendCascades = "1",
	},
}
local raidCascadePresets = {
	["0"] = {
		raidGraphicsViewDistance = "0", raidGraphicsEnvironmentDetail = "0",
		raidGraphicsGroundClutter = "0", raidGraphicsShadowQuality = "0",
		raidGraphicsParticleDensity = "0", raidGraphicsSpellDensity = "0",
		raidGraphicsTextureResolution = "0", raidGraphicsLiquidDetail = "0",
		raidGraphicsPBRLiquidDetail = "0", raidGraphicsProjectedTextures = "0",
		raidGraphicsSSAO = "0", raidGraphicsDepthEffects = "0",
		raidGraphicsLightMode = "0", raidGraphicsComputeEffects = "0",
		raidGraphicsOutlineMode = "0",
	},
	["4"] = {
		raidGraphicsViewDistance = "4", raidGraphicsEnvironmentDetail = "4",
		raidGraphicsGroundClutter = "4", raidGraphicsShadowQuality = "2",
		raidGraphicsParticleDensity = "2", raidGraphicsSpellDensity = "1",
		raidGraphicsTextureResolution = "2", raidGraphicsLiquidDetail = "2",
		raidGraphicsPBRLiquidDetail = "1", raidGraphicsProjectedTextures = "1",
		raidGraphicsSSAO = "2", raidGraphicsDepthEffects = "2",
		raidGraphicsLightMode = "1", raidGraphicsComputeEffects = "2",
		raidGraphicsOutlineMode = "1",
	},
}
local cascadeOriginals = {
	graphicsQuality = "5",
	graphicsViewDistance = "7",
	graphicsEnvironmentDetail = "3",
	graphicsGroundClutter = "6",
	graphicsShadowQuality = 3,
	graphicsSSAO = "1",
	groundEffectDist = 320,
	shadowNumCascades = 4,
	raidGraphicsQuality = "4",
	raidGraphicsViewDistance = "5",
	raidGraphicsShadowQuality = "3",
	maxFPS = "120",
	Sound_EnableSFX = "0",
}
local envCascade = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = cascadeOriginals,
	graphicsQualityPresets = cascadePresets,
	raidGraphicsQualityPresets = raidCascadePresets,
	seed = { play = { autoLowGfx = false, openOnLogin = true } },
})
local MC, TC, PlayC = envCascade.M, envCascade.T, envCascade.T.Play
local SC = TC.Settings
local cascadeTargets, cascadeTargetCount = buildTargets(SC)
H.eq(MC.cvars.graphicsQuality, "5", "cascade test starts at preset 5")
H.eq(MC.cvars.raidGraphicsQuality, "4", "raid cascade test starts at preset 4")
MC.cvarSetCalls = {}
MC.cvarCascadeCalls = {}
H.check(PlayC.OpenSettings(), "cascade settings opens")
local sbC = PlayC._GetSettingsButtons()
sbC.autoLowGfx:Click()
H.eq(SC.GetLowGraphicsState().active, true, "cascade apply active")
H.eq(MC.cvars.graphicsQuality, "0", "apply sets base preset all the way left (0 = UI 1)")
H.eq(MC.cvars.raidGraphicsQuality, "0", "apply sets raid base preset all the way left (0 = UI 1)")
H.eq(MC.cvarSetCalls.graphicsQuality, 1, "normal preset SetCVar called once on apply")
H.eq(MC.cvarSetCalls.raidGraphicsQuality, 1, "raid preset SetCVar called once on apply")
H.check((MC.cvarCascadeCalls.graphicsViewDistance or 0) >= 1, "normal preset cascade rewrote graphicsViewDistance")
H.check((MC.cvarCascadeCalls.graphicsShadowQuality or 0) >= 1, "normal preset cascade rewrote graphicsShadowQuality")
H.check((MC.cvarCascadeCalls.raidGraphicsShadowQuality or 0) >= 1, "raid preset cascade rewrote raidGraphicsShadowQuality")
local stC = SC.GetLowGraphicsState()
local expectedCascadeCount = 0
for name in pairs(cascadeOriginals) do
	if cascadeTargets[name] ~= nil then expectedCascadeCount = expectedCascadeCount + 1 end
end
H.eq(stC.count, expectedCascadeCount, "saved originals include all present targets")
for name, original in pairs(cascadeOriginals) do
	if cascadeTargets[name] ~= nil then
		expectRestored(stC.originals[name], original, "cascade saved original " .. name)
		expectRestored(rawget(_G, "FlightpathTouhouDB").play.lowGfx.originals[name], original, "cascade pending original " .. name)
		expectRestored(MC.cvars[name], cascadeTargets[name], "cascade lowered " .. name)
	end
end
for name in pairs(cascadeOriginals) do
	if cascadeTargets[name] ~= nil and name ~= "graphicsQuality" and name ~= "raidGraphicsQuality" then
		-- The preset cascade already lowered the dependent CVar to its target
		-- in this environment, so the redundant individual SetCVar is skipped.
		local cascadeAlreadyLow = tostring(MC.cvars[name]) == tostring(cascadeTargets[name])
		if cascadeAlreadyLow then
			H.eq(MC.cvarSetCalls[name], nil, "cascade-lowered target skipped redundant SetCVar: " .. name)
		else
			H.eq(MC.cvarSetCalls[name], 1, "individual fallback SetCVar once on apply: " .. name)
		end
	end
end
H.eq(MC.cvars.maxFPS, "120", "cascade untouched maxFPS")
H.eq(MC.cvars.Sound_EnableSFX, "0", "cascade untouched audio")
H.eq(MC.cvarSetCalls.maxFPS, nil, "cascade never SetCVar maxFPS")
H.eq(MC.cvarSetCalls.Sound_EnableSFX, nil, "cascade never SetCVar audio")
local cascadeApplyCalls = copyMap(MC.cvarSetCalls)
envCascade.frames(60)
H.check(sameCalls(MC.cvarSetCalls, cascadeApplyCalls), "cascade steady frames no SetCVar churn")
local cascadeBeforeRestore = copyMap(MC.cvarSetCalls)
sbC.autoLowGfx:Click()
H.eq(SC.GetLowGraphicsState().active, false, "cascade panel toggle-off restores")
for name, original in pairs(cascadeOriginals) do
	expectRestored(MC.cvars[name], original, "cascade restored exact " .. name)
end
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "cascade pending cleared")
H.eq(MC.cvarSetCalls.graphicsQuality, cascadeBeforeRestore.graphicsQuality + 1, "saved normal preset restored once")
H.eq(MC.cvarSetCalls.raidGraphicsQuality, cascadeBeforeRestore.raidGraphicsQuality + 1, "saved raid preset restored once")
H.check(MC.cvarSetCalls.graphicsViewDistance >= (cascadeBeforeRestore.graphicsViewDistance or 0) + 2,
	"individual original re-asserted after saved normal preset cascade (graphicsViewDistance)")
H.check(MC.cvarSetCalls.graphicsShadowQuality >= (cascadeBeforeRestore.graphicsShadowQuality or 0) + 2,
	"individual original re-asserted after saved normal preset cascade (graphicsShadowQuality)")
H.check(MC.cvarSetCalls.raidGraphicsShadowQuality >= (cascadeBeforeRestore.raidGraphicsShadowQuality or 0) + 2,
	"individual original re-asserted after saved raid preset cascade (raidGraphicsShadowQuality)")
H.check(MC.cvarSetCalls.groundEffectDist >= (cascadeBeforeRestore.groundEffectDist or 0) + 2,
	"individual original re-asserted after saved normal preset cascade (groundEffectDist)")
H.eq(MC.cvarSetCalls.maxFPS, nil, "cascade restore never touches maxFPS")
H.eq(MC.cvarSetCalls.Sound_EnableSFX, nil, "cascade restore never touches audio")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "cascade DB plain")

-- Non-numeric graphicsQuality original is preserved and restored exactly
-- while still forcing the preset to leftmost 1 while active.
local envNonNumeric = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = {
		graphicsQuality = "custom", graphicsViewDistance = "7",
		graphicsShadowQuality = 2, raidGraphicsQuality = "4",
		maxFPS = "120",
	},
	seed = { play = { autoLowGfx = true, openOnLogin = true } },
})
H.eq(envNonNumeric.M.cvars.graphicsQuality, "0", "non-numeric preset lowered to leftmost 0")
H.eq(envNonNumeric.M.cvars.raidGraphicsQuality, "0", "non-numeric env raid preset lowered to 0")
H.eq(envNonNumeric.T.Settings.GetLowGraphicsState().originals.graphicsQuality, "custom",
	"non-numeric preset original preserved as string")
envNonNumeric.T.Play.Close()
expectRestored(envNonNumeric.M.cvars.graphicsQuality, "custom", "non-numeric preset restored exactly")
expectRestored(envNonNumeric.M.cvars.raidGraphicsQuality, "4", "non-numeric env raid preset restored")
expectRestored(envNonNumeric.M.cvars.graphicsViewDistance, "7", "non-numeric env graphicsViewDistance restored")
expectRestored(envNonNumeric.M.cvars.graphicsShadowQuality, 2, "non-numeric env numeric graphicsShadowQuality restored")
H.eq(envNonNumeric.M.cvars.maxFPS, "120", "non-numeric env maxFPS untouched")

-- GetCVar returning nil for a target: SetCVar is still attempted, readable
-- originals are captured/restored, unknown originals are skipped on restore,
-- and refused writes are reported by the probe.
local envNil = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = { graphicsQuality = "9", texRes = "1", maxFPS = "120", fullscreen = "0" },
	seed = { play = { autoLowGfx = true, openOnLogin = false } },
})
local MN, TN, PlayN = envNil.M, envNil.T, envNil.T.Play
local SN = TN.Settings
MN.cvarRefuse.graphicsSSAO = true
H.check(not PlayN.IsShown(), "nil-cvar env starts closed (openOnLogin off)")
envNil.command("/fpttouhou play")
H.check(PlayN.IsShown(), "nil-cvar env window open applies")
H.eq(MN.cvars.graphicsQuality, "0", "nil-cvar env lowered readable preset")
H.eq(MN.cvars.texRes, "0", "nil-cvar env lowered readable texRes")
H.eq(MN.cvars.graphicsViewDistance, "0", "nil-cvar env write attempted for GetCVar-nil target")
H.eq(MN.cvarSetCalls.graphicsViewDistance, 1, "nil-cvar env SetCVar attempted once for unknown original")
H.eq(MN.cvarSetCalls.graphicsSSAO, 1, "nil-cvar env refused target still attempted")
H.eq(MN.cvars.graphicsSSAO, nil, "nil-cvar env refused target value remains unreadable")
local nilState = SN.GetLowGraphicsState()
H.eq(nilState.count, 2, "nil-cvar env records only readable originals (graphicsQuality+texRes)")
H.eq(nilState.originals.texRes, "1", "nil-cvar env texRes original saved")
H.eq(nilState.originals.graphicsViewDistance, nil, "nil-cvar env unknown original skipped")
H.eq(nilState.originals.graphicsSSAO, nil, "nil-cvar env refused original skipped")
envNil.command("/fpttouhou lowgfx probe")
local nilProbeText = table.concat(MN.messages, "\n")
H.contains(nilProbeText,
	"lowgfx probe graphicsViewDistance: exists=yes value=0 target=0 original=nil write=ok lowered=yes",
	"nil-cvar probe reports write succeeded without original")
H.contains(nilProbeText,
	"lowgfx probe graphicsSSAO: exists=no value=nil target=0 original=nil write=fail lowered=nil",
	"nil-cvar probe reports refused write")
H.contains(nilProbeText,
	"lowgfx probe texRes: exists=yes value=0 target=0 original=1 write=ok lowered=yes",
	"nil-cvar probe reports readable target lowered")
PlayN.Close()
expectRestored(MN.cvars.graphicsQuality, "9", "nil-cvar env restored readable preset")
expectRestored(MN.cvars.texRes, "1", "nil-cvar env restored readable texRes")
H.eq(MN.cvarSetCalls.graphicsQuality, 2, "nil-cvar env readable preset restored once")
H.eq(MN.cvarSetCalls.texRes, 2, "nil-cvar env readable texRes restored once")
H.eq(MN.cvarSetCalls.graphicsViewDistance, 1, "nil-cvar env restore skips unknown original")
H.eq(MN.cvarSetCalls.graphicsSSAO, 1, "nil-cvar env restore skips refused unknown original")
H.eq(MN.cvars.fullscreen, "0", "nil-cvar env fullscreen untouched")
H.eq(MN.cvars.maxFPS, "120", "nil-cvar env maxFPS untouched")
H.eq(MN.cvarSetCalls.fullscreen, nil, "nil-cvar env fullscreen never SetCVar")
H.eq(MN.cvarSetCalls.maxFPS, nil, "nil-cvar env maxFPS never SetCVar")

-- Persistence of the plain setting across boot (off default seed with on).
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "nil-cvar DB plain")

print("ALL OK: auto_low_gfx")
