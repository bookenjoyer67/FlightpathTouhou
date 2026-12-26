-- Optional Auto-low graphics in window (0.66.0): persistent play.autoLowGfx
-- default off, Settings panel toggle + /fpttouhou lowgfx command, lowers only
-- existing safe visual CVars while the play window is visible, restores the
-- exact original string/number values on hide/close/logout/disable, persists
-- a pending snapshot for reload recovery, and never reapplies per frame.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: auto_low_gfx (skipped: local data pack not generated)")
	return
end
probe:close()

local TARGETS = {
	graphicsQuality = "1",
	viewDistance = "1", environmentDetail = "0", groundEffectDensity = "0",
	groundEffectDist = "0", shadowQuality = "0", particleDensity = "0",
	textureResolution = "0", texRes = "0", projectedTextures = "0",
	waterDetail = "0", sunshafts = "0", ssao = "0", specular = "0",
	trilinear = "0", multisampling = "0",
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

-- ---------------------------------------------------------------- default off
local originals = {
	graphicsQuality = "5",
	viewDistance = "7",
	environmentDetail = "3",
	groundEffectDensity = "8",
	groundEffectDist = 0,       -- numeric zero original form
	shadowQuality = 3,          -- numeric original form
	particleDensity = "5",
	textureResolution = "1",
	projectedTextures = "1",
	waterDetail = "2",
	sunshafts = "1",
	ssao = "1",
	specular = "2",
	trilinear = "1",
	multisampling = "2",
	maxFPS = "120",
	Sound_EnableSFX = "0",
	fullscreen = "0",
}
local env = H.boot({ dataPack = true, apiCostMs = 0.00005, cvars = originals })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
H.eq(T.VERSION, "0.67.0", "addon version")
H.eq(Settings.GetAutoLowGfx(), false, "autoLowGfx defaults off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.autoLowGfx, false, "autoLowGfx persisted plain false")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "autoLowGfx: off", "summary includes autoLowGfx off")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "play menu auto-opened")
H.eq(next(M.cvarSetCalls), nil, "default off never calls SetCVar on boot")
env.frames(120)
H.eq(next(M.cvarSetCalls), nil, "default off never calls SetCVar while open")
for name, value in pairs(originals) do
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
H.eq(state.count, 15, "15 existing target CVars incl. graphicsQuality recorded (texRes missing)")
local pending = rawget(_G, "FlightpathTouhouDB").play.lowGfx
H.check(type(pending) == "table" and pending.active == true, "pending snapshot persisted active")
H.check(type(pending.originals) == "table", "pending snapshot stores originals")
H.eq(pending.originals.texRes, nil, "missing texRes not recorded")
H.eq(M.cvarSetCalls.texRes, nil, "missing texRes never SetCVar")
H.eq(M.cvarSetCalls.maxFPS, nil, "non-visual maxFPS never SetCVar")
H.eq(M.cvarSetCalls.Sound_EnableSFX, nil, "audio CVar never SetCVar")
H.eq(M.cvarSetCalls.fullscreen, nil, "display CVar never SetCVar")
H.eq(M.cvarSetCalls.vsync, nil, "vsync never SetCVar")
for name, low in pairs(TARGETS) do
	if originals[name] ~= nil then
		expectRestored(state.originals[name], originals[name], "saved original " .. name)
		expectRestored(pending.originals[name], originals[name], "persisted original " .. name)
		H.eq(M.cvars[name], low, "lowered " .. name)
		H.eq(M.cvarSetCalls[name], 1, "SetCVar called once to lower " .. name)
	else
		H.eq(M.cvars[name], nil, "missing cvar remains nil: " .. name)
		H.eq(M.cvarSetCalls[name], nil, "missing cvar not set: " .. name)
	end
end
for name, value in pairs({ maxFPS = "120", Sound_EnableSFX = "0", fullscreen = "0", vsync = "0" }) do
	expectRestored(M.cvars[name], value, "unrelated cvar untouched " .. name)
end
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "low gfx DB plain")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "settings closed")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "window still visible")

-- ------------------------------------------- steady frames: no repeated SetCVar
local callsSnapshot = copyMap(M.cvarSetCalls)
env.frames(120)
local same, diffName = sameCalls(M.cvarSetCalls, callsSnapshot)
H.check(same, "no repeated SetCVar across steady frames (changed " .. tostring(diffName) .. ")")
H.eq(Settings.GetLowGraphicsState().active, true, "still active after steady frames")
H.eq(Settings.GetLowGraphicsState().count, 15, "same originals after steady frames")
for name, low in pairs(TARGETS) do
	if originals[name] ~= nil then H.eq(M.cvars[name], low, "still lowered " .. name) end
end

-- Submenus keep the window visible: graphics stay lowered without churn.
H.check(Play.OpenReplays(), "replays submenu opens")
env.frames(5)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar while submenu open")
H.eq(Settings.GetLowGraphicsState().active, true, "still active in submenu")
Play.CloseReplays()
env.frames(5)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar after submenu closes")
H.eq(M.cvars.viewDistance, "1", "still lowered after submenu")

-- --------------------------------------------- disable while active restores
env.command("/fpttouhou lowgfx off")
H.check(H.findMessage(env, "lowgfx: off") ~= nil, "lowgfx off chat response")
H.eq(Settings.GetAutoLowGfx(), false, "command turns autoLowGfx off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.autoLowGfx, false, "command off persisted")
H.eq(Settings.GetLowGraphicsState().active, false, "restored when setting turned off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "pending snapshot cleared on restore")
for name, original in pairs(originals) do
	expectRestored(M.cvars[name], original, "restored exact " .. name)
end
for name, low in pairs(TARGETS) do
	if originals[name] ~= nil then
		H.eq(M.cvarSetCalls[name], 2, "one lower + one restore SetCVar for " .. name)
	end
end
H.eq(M.cvarSetCalls.maxFPS, nil, "maxFPS still never touched")
callsSnapshot = copyMap(M.cvarSetCalls)
env.frames(60)
H.check(sameCalls(M.cvarSetCalls, callsSnapshot), "no SetCVar after restoring")

-- Toggle on via command while visible lowers again with fresh originals.
env.command("/fpttouhou lowgfx on")
H.check(H.findMessage(env, "lowgfx: on") ~= nil, "lowgfx on chat response")
H.eq(Settings.GetAutoLowGfx(), true, "command on")
H.eq(M.cvars.shadowQuality, "0", "lowered again via command")
H.eq(Settings.GetLowGraphicsState().originals.shadowQuality, 3, "fresh numeric original captured")
H.eq(Settings.GetLowGraphicsState().originals.groundEffectDist, 0, "fresh zero numeric original captured")
env.command("/fpttouhou lowgfx status")
H.check(H.findMessage(env, "lowgfx: on (active)") ~= nil, "status reports on active")
H.eq(M.cvars.viewDistance, "1", "status does not alter CVars")

-- Panel toggle off while active restores exact originals too.
H.check(Play.OpenSettings(), "settings opens again")
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: On", "panel shows On while active")
sb.autoLowGfx:Click()
H.eq(Settings.GetAutoLowGfx(), false, "panel turns autoLowGfx off while active")
H.eq(Settings.GetLowGraphicsState().active, false, "panel toggle-off restores")
for name, original in pairs(originals) do
	expectRestored(M.cvars[name], original, "panel restore exact " .. name)
end
H.eq(sb.autoLowGfx.label:GetText(), "Auto-low graphics: Off", "panel label Off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "pending cleared after panel restore")
sb.back:Click()

-- -------------------------- closing the window restores; reopening lowers anew
env.command("/fpttouhou lowgfx on")
H.eq(M.cvars.shadowQuality, "0", "lowered before close")
local beforeCloseCalls = copyMap(M.cvarSetCalls)
Play.Close()
H.check(not Play.IsShown(), "play window closed")
H.eq(Settings.GetLowGraphicsState().active, false, "close restores graphics")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "close clears pending snapshot")
for name, original in pairs(originals) do
	expectRestored(M.cvars[name], original, "close restore exact " .. name)
end
H.eq(M.cvarSetCalls.viewDistance, beforeCloseCalls.viewDistance + 1, "close restored viewDistance once")
env.frames(60)
H.check(sameCalls(M.cvarSetCalls, {
	graphicsQuality = beforeCloseCalls.graphicsQuality + 1,
	viewDistance = beforeCloseCalls.viewDistance + 1,
	environmentDetail = beforeCloseCalls.environmentDetail + 1,
	groundEffectDensity = beforeCloseCalls.groundEffectDensity + 1,
	groundEffectDist = beforeCloseCalls.groundEffectDist + 1,
	shadowQuality = beforeCloseCalls.shadowQuality + 1,
	particleDensity = beforeCloseCalls.particleDensity + 1,
	textureResolution = beforeCloseCalls.textureResolution + 1,
	projectedTextures = beforeCloseCalls.projectedTextures + 1,
	waterDetail = beforeCloseCalls.waterDetail + 1,
	sunshafts = beforeCloseCalls.sunshafts + 1,
	ssao = beforeCloseCalls.ssao + 1,
	specular = beforeCloseCalls.specular + 1,
	trilinear = beforeCloseCalls.trilinear + 1,
	multisampling = beforeCloseCalls.multisampling + 1,
}), "closed window never reapplies")
H.check(Play.Open(), "reopen window")
H.eq(Settings.GetLowGraphicsState().active, true, "reopen lowers again while setting on")
H.eq(M.cvars.shadowQuality, "0", "reopen lowered shadowQuality")
H.eq(Settings.GetLowGraphicsState().originals.shadowQuality, 3, "reopen recaptured numeric original")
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
for name, original in pairs(originals) do
	expectRestored(M.cvars[name], original, "hidden cvar unchanged " .. name)
end
H.check(Play.Open(), "open after hidden enable")
H.eq(Settings.GetLowGraphicsState().active, true, "open lowers")
H.eq(M.cvars.viewDistance, "1", "open lowered viewDistance")
env.command("/fpttouhou lowgfx bogus")
H.check(H.findMessage(env, "usage: /fpttouhou lowgfx") ~= nil, "lowgfx usage on bad argument")

-- ------------------------------------------------------- logout restores all
M.SendEvent("PLAYER_LOGOUT")
H.eq(Settings.GetLowGraphicsState().active, false, "logout restores graphics")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "logout clears pending snapshot")
for name, original in pairs(originals) do
	expectRestored(M.cvars[name], original, "logout restore exact " .. name)
end

-- ------------------------------------------ reload restores pending on boot
local envReload = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = { graphicsQuality = "1", viewDistance = "1", shadowQuality = "0", ssao = "0", maxFPS = "120" },
	graphicsQualityPresets = { ["5"] = { viewDistance = "6", shadowQuality = 4, ssao = "2" } },
	seed = {
		play = {
			autoLowGfx = true,
			openOnLogin = false,
			lowGfx = {
				active = true,
				originals = { graphicsQuality = "5", viewDistance = "7", shadowQuality = 3, ssao = "1" },
			},
		},
	},
})
local MR, TR, PlayR = envReload.M, envReload.T, envReload.T.Play
local SR = TR.Settings
H.eq(SR.GetAutoLowGfx(), true, "reload seed keeps autoLowGfx on")
expectRestored(MR.cvars.graphicsQuality, "5", "reload restored graphicsQuality preset")
expectRestored(MR.cvars.viewDistance, "7", "reload restored viewDistance")
expectRestored(MR.cvars.shadowQuality, 3, "reload restored numeric shadowQuality")
expectRestored(MR.cvars.ssao, "1", "reload restored ssao")
H.eq(MR.cvars.maxFPS, "120", "reload did not touch maxFPS")
H.eq(MR.cvarSetCalls.maxFPS, nil, "reload no maxFPS SetCVar")
H.eq(MR.cvarSetCalls.viewDistance, 2, "reload restored viewDistance then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.shadowQuality, 2, "reload restored shadowQuality then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.ssao, 2, "reload restored ssao then re-asserted after preset cascade")
H.eq(MR.cvarSetCalls.graphicsQuality, 1, "reload restored graphicsQuality once before any apply")
H.eq(SR.GetLowGraphicsState().active, false, "reload pending restored then cleared")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "reload pending snapshot cleared")
H.check(not PlayR.IsShown(), "openOnLogin off leaves window closed after restore")
envReload.frames(60)
H.eq(MR.cvarSetCalls.viewDistance, 2, "closed reload window does not reapply")
expectRestored(MR.cvars.viewDistance, "7", "closed reload viewDistance stays restored")
-- Manual open now lowers again and saves the restored originals (not lowered).
envReload.command("/fpttouhou play")
H.check(PlayR.IsShown(), "manual open after reload")
H.eq(MR.cvars.graphicsQuality, "1", "manual open lowered graphicsQuality")
H.eq(MR.cvars.viewDistance, "1", "manual open lowered viewDistance")
H.eq(MR.cvars.shadowQuality, "0", "manual open lowered shadowQuality")
H.eq(SR.GetLowGraphicsState().originals.graphicsQuality, "5", "fresh preset original from restored values")
H.eq(SR.GetLowGraphicsState().originals.viewDistance, "7", "fresh originals from restored values")
H.eq(SR.GetLowGraphicsState().originals.shadowQuality, 3, "fresh numeric originals from restored values")
PlayR.Close()
expectRestored(MR.cvars.graphicsQuality, "5", "manual close restored graphicsQuality")
expectRestored(MR.cvars.viewDistance, "7", "manual close restored viewDistance")
expectRestored(MR.cvars.shadowQuality, 3, "manual close restored numeric shadowQuality")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "manual close cleared pending")

-- Corrupt pending data is sanitized (unknown/non-scalar originals dropped),
-- only valid known CVars restored, and invalid snapshots cleared.
local envBad = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = { graphicsQuality = "1", viewDistance = "1", shadowQuality = "0", maxFPS = "120" },
	seed = {
		play = {
			openOnLogin = false,
			lowGfx = {
				active = true,
				originals = {
					graphicsQuality = "4",
					viewDistance = "6",
					shadowQuality = { bad = true },
					maxFPS = "60",
					unknownCvar = "5",
				},
			},
		},
	},
})
H.eq(envBad.M.cvars.graphicsQuality, "4", "valid pending preset original restored")
H.eq(envBad.M.cvars.viewDistance, "6", "valid pending original restored")
H.eq(envBad.M.cvars.shadowQuality, "0", "non-scalar pending original dropped")
H.eq(envBad.M.cvars.maxFPS, "120", "non-target pending cvar dropped")
H.eq(envBad.M.cvarSetCalls.maxFPS, nil, "non-target pending cvar never restored")
H.eq(rawget(_G, "FlightpathTouhouDB").play.lowGfx, nil, "corrupt pending snapshot cleared")

-- -------------------- graphicsQuality preset cascade (apply + exact restore)
-- The client rewrites dependent CVars internally when the preset slider
-- changes. Apply snapshots every original before SetCVar("graphicsQuality"),
-- and restore re-asserts the saved individual originals after the saved
-- preset cascades back so neither the preset nor dependent CVars are lost.
local cascadePresets = {
	["1"] = {
		viewDistance = "1", environmentDetail = "0", groundEffectDensity = "0",
		groundEffectDist = "0", shadowQuality = "0", particleDensity = "0",
		textureResolution = "0", projectedTextures = "0", waterDetail = "0",
		sunshafts = "0", ssao = "0", specular = "0", trilinear = "0",
		multisampling = "0",
	},
	["5"] = {
		viewDistance = "6", environmentDetail = "2", groundEffectDensity = "6",
		groundEffectDist = "90", shadowQuality = 4, particleDensity = "4",
		textureResolution = "1", projectedTextures = "1", waterDetail = "1",
		sunshafts = "1", ssao = "2", specular = "2", trilinear = "1",
		multisampling = "2",
	},
}
local cascadeOriginals = {
	graphicsQuality = "5",
	viewDistance = "7", environmentDetail = "3", groundEffectDensity = "8",
	groundEffectDist = 0, shadowQuality = 3, particleDensity = "5",
	textureResolution = "1", projectedTextures = "1", waterDetail = "2",
	sunshafts = "1", ssao = "1", specular = "2", trilinear = "1",
	multisampling = "2", maxFPS = "120", Sound_EnableSFX = "0",
}
local envCascade = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = cascadeOriginals,
	graphicsQualityPresets = cascadePresets,
	seed = { play = { autoLowGfx = false, openOnLogin = true } },
})
local MC, TC, PlayC = envCascade.M, envCascade.T, envCascade.T.Play
local SC = TC.Settings
H.eq(MC.cvars.graphicsQuality, "5", "cascade test starts at preset 5")
MC.cvarSetCalls = {}
MC.cvarCascadeCalls = {}
H.check(PlayC.OpenSettings(), "cascade settings opens")
local sbC = PlayC._GetSettingsButtons()
sbC.autoLowGfx:Click()
H.eq(SC.GetLowGraphicsState().active, true, "cascade apply active")
H.eq(MC.cvars.graphicsQuality, "1", "apply sets base preset all the way left (1)")
H.eq(MC.cvarSetCalls.graphicsQuality, 1, "preset SetCVar called once on apply")
H.check((MC.cvarCascadeCalls.viewDistance or 0) >= 1, "preset cascade rewrote viewDistance")
H.check((MC.cvarCascadeCalls.shadowQuality or 0) >= 1, "preset cascade rewrote shadowQuality")
local stC = SC.GetLowGraphicsState()
H.eq(stC.count, 15, "saved originals include graphicsQuality + 14 existing individuals")
for name, original in pairs(cascadeOriginals) do
	if name ~= "maxFPS" and name ~= "Sound_EnableSFX" then
		expectRestored(stC.originals[name], original, "cascade saved original " .. name)
		expectRestored(rawget(_G, "FlightpathTouhouDB").play.lowGfx.originals[name], original, "cascade pending original " .. name)
	end
end
for name, low in pairs(TARGETS) do
	if cascadeOriginals[name] ~= nil then
		expectRestored(MC.cvars[name], low, "cascade lowered " .. name)
	end
end
for name in pairs(TARGETS) do
	if cascadeOriginals[name] ~= nil and name ~= "graphicsQuality" then
		H.eq(MC.cvarSetCalls[name], 1, "individual fallback SetCVar once on apply: " .. name)
	end
end
H.eq(MC.cvars.maxFPS, "120", "cascade untouched maxFPS")
H.eq(MC.cvars.Sound_EnableSFX, "0", "cascade untouched audio")
H.eq(MC.cvarSetCalls.maxFPS, nil, "cascade never SetCVar maxFPS")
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
H.eq(MC.cvarSetCalls.graphicsQuality, cascadeBeforeRestore.graphicsQuality + 1, "saved preset restored once")
H.check(MC.cvarSetCalls.viewDistance >= cascadeBeforeRestore.viewDistance + 2,
	"individual original re-asserted after saved preset cascade (viewDistance)")
H.check(MC.cvarSetCalls.shadowQuality >= cascadeBeforeRestore.shadowQuality + 2,
	"individual original re-asserted after saved preset cascade (shadowQuality)")
H.check(MC.cvarSetCalls.groundEffectDist >= cascadeBeforeRestore.groundEffectDist + 2,
	"individual original re-asserted after saved preset cascade (groundEffectDist)")
H.eq(MC.cvarSetCalls.maxFPS, nil, "cascade restore never touches maxFPS")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "cascade DB plain")

-- Non-numeric graphicsQuality original is preserved and restored exactly
-- while still forcing the preset to leftmost 1 while active.
local envNonNumeric = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = { graphicsQuality = "custom", viewDistance = "7", shadowQuality = 2, maxFPS = "120" },
	seed = { play = { autoLowGfx = true, openOnLogin = true } },
})
H.eq(envNonNumeric.M.cvars.graphicsQuality, "1", "non-numeric preset lowered to leftmost 1")
H.eq(envNonNumeric.T.Settings.GetLowGraphicsState().originals.graphicsQuality, "custom",
	"non-numeric preset original preserved as string")
envNonNumeric.T.Play.Close()
expectRestored(envNonNumeric.M.cvars.graphicsQuality, "custom", "non-numeric preset restored exactly")
expectRestored(envNonNumeric.M.cvars.viewDistance, "7", "non-numeric env viewDistance restored")
expectRestored(envNonNumeric.M.cvars.shadowQuality, 2, "non-numeric env numeric shadowQuality restored")
H.eq(envNonNumeric.M.cvars.maxFPS, "120", "non-numeric env maxFPS untouched")

local envSmall = H.boot({
	dataPack = true,
	apiCostMs = 0.00005,
	cvars = { texRes = "1", maxFPS = "120", fullscreen = "0" },
	seed = { play = { autoLowGfx = true, openOnLogin = true } },
})
H.eq(envSmall.M.cvars.texRes, "0", "texRes variant lowered when present")
H.eq(envSmall.M.cvarSetCalls.texRes, 1, "texRes lowered once")
H.eq(envSmall.M.cvarSetCalls.viewDistance, nil, "absent viewDistance not set")
local smallState = envSmall.T.Settings.GetLowGraphicsState()
H.eq(smallState.count, 1, "only existing target recorded")
H.eq(smallState.originals.texRes, "1", "texRes original saved")
envSmall.T.Play.Close()
expectRestored(envSmall.M.cvars.texRes, "1", "texRes restored exactly")
H.eq(envSmall.M.cvars.fullscreen, "0", "fullscreen untouched")
H.eq(envSmall.M.cvars.maxFPS, "120", "maxFPS untouched")

-- Persistence of the plain setting across boot (off default seed with on).
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "small DB plain")

print("ALL OK: auto_low_gfx")
