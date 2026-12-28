-- 0.50.0 closed-window memory release: every close path persists the same
-- state as before (v2 checkpoint save, replay commit, settings + selection),
-- releases all pooled texture regions, warm sheet textures, caches, stage/ANM
-- references immediately and forces a Lua GC pass on close; play.gcDelay
-- (default 0) is only an optional follow-up idle collect grace. Reopening
-- rebuilds cleanly and renders the same frame/state.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: close_gc (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
local Settings, Save, Replay, Anm, Bg = T.Settings, T.Save, T.Replay, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Play ~= nil and Settings ~= nil and Replay ~= nil, "modules loaded")
H.eq(Play.DEFAULT_GC_DELAY, 0, "default closed-window release is immediate (delay 0)")
H.eq(Settings.DEFAULT_GC_DELAY, 0, "settings default GC delay 0")
H.eq(Play.GetGCDelay(), 0, "fresh boot GC delay 0")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(db.play.gcDelay, 0, "gcDelay persisted default 0")
H.eq(type(Play.GetGCSummary()), "string", "GC summary available")
H.check(Play.GetGCSummary():find("GC:", 1, true) == 1, "GC summary prefix")
H.check(Play.GetPerfSummary():find("gcRuns=0", 1, true) ~= nil, "perf summary exposes GC counters")
H.check(Play.GetPerfSummary():find("liveFrames=", 1, true) ~= nil, "perf summary exposes liveFrames")
H.check(Play.GetPerfSummary():find("liveTextures=", 1, true) ~= nil, "perf summary exposes liveTextures")
H.check(Play.GetPerfSummary():find("luaKB=", 1, true) ~= nil, "perf summary exposes luaKB")
H.check(Play.GetPerfSummary():find("baselineKB=", 1, true) ~= nil, "perf summary exposes baselineKB")
H.check(type(Play._GetGCState()) == "table", "_GetGCState exposed")
H.eq(Play.GetGCState().runs, 0, "no GC runs at boot")

local function countKeys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function poolStats()
	local pools = Play._GetTexturePools()
	local np, nt, npaths = 0, 0, 0
	for _, pool in pairs(pools) do
		np = np + 1
		if type(pool.items) == "table" then
			nt = nt + #pool.items
			for i = 1, #pool.items do
				local tex = pool.items[i]
				if tex and tex.path then npaths = npaths + 1 end
			end
		end
	end
	return np, nt, npaths
end

local function menuSnapshot()
	local b = Play._GetButtons()
	return {
		title = Play._GetOverlayTitle(),
		desc = Play._GetOverlayDesc(),
		status = Play._GetStatusText(),
		startLabel = b.resume.label:GetText(),
		startShown = b.resume:IsShown(),
		continueLabel = b.continue.label:GetText(),
		continueShown = b.continue:IsShown(),
		stageLabel = Play._GetStageLabel(),
		shotLabel = Play._GetShotLabel(),
		diffLabel = Play._GetDifficultyLabel(),
		practiceLabel = b.practice.label:GetText(),
	}
end

local function assertMenuEqual(a, b, label)
	for k, v in pairs(a) do
		H.eq(b[k], v, label .. " " .. k)
	end
end

local function hoverCheck(btn, label)
	H.check(btn ~= nil and btn.bg ~= nil and btn.scriptEvents == nil, label .. " button exists")
	local style = btn.style
	local before = btn.bg.color
	btn.scripts.OnEnter(btn)
	local hover = btn.bg.color
	H.check(hover ~= nil and math.abs(hover[1] - style.hover[1]) < 1e-9
		and math.abs(hover[2] - style.hover[2]) < 1e-9, label .. " hover paint")
	btn.scripts.OnLeave(btn)
	local normal = btn.bg.color
	H.check(normal ~= nil and math.abs(normal[1] - style.normal[1]) < 1e-9
		and math.abs(normal[2] - style.normal[2]) < 1e-9, label .. " leave restores normal paint")
	if before and normal then
		H.near(before[1], normal[1], 1e-9, label .. " normal red unchanged")
	end
end

local function drawDescriptors()
	local out = {}
	for key, pool in pairs(Play._GetTexturePools()) do
		for i = 1, pool.shown or 0 do
			local t = pool.items[i]
			if t and t._shown then
				out[#out + 1] = {
					key = key, x = t._px, y = t._py, w = t._w, h = t._h,
					u0 = t._u0, v0 = t._v0, u1 = t._u1, v1 = t._v1,
					r = t._cr, g = t._cg, b = t._cb, a = t._ca,
					rot = t._rot, blend = t._wantBlend,
				}
			end
		end
	end
	table.sort(out, function(a, b)
		if a.key ~= b.key then return a.key < b.key end
		if a.x ~= b.x then return a.x < b.x end
		if a.y ~= b.y then return a.y < b.y end
		if a.w ~= b.w then return a.w < b.w end
		if a.h ~= b.h then return a.h < b.h end
		return (a.u0 or 0) < (b.u0 or 0)
	end)
	return out
end

local function assertDescriptorsEqual(a, b, label)
	H.eq(#b, #a, label .. " draw count")
	for i = 1, #a do
		local x, y = a[i], b[i]
		H.eq(y.key, x.key, label .. " key " .. i)
		H.eq(y.x, x.x, label .. " x " .. i)
		H.eq(y.y, x.y, label .. " y " .. i)
		H.eq(y.w, x.w, label .. " w " .. i)
		H.eq(y.h, x.h, label .. " h " .. i)
		H.eq(y.u0, x.u0, label .. " u0 " .. i)
		H.eq(y.v0, x.v0, label .. " v0 " .. i)
		H.eq(y.u1, x.u1, label .. " u1 " .. i)
		H.eq(y.v1, x.v1, label .. " v1 " .. i)
		H.eq(y.r, x.r, label .. " r " .. i)
		H.eq(y.g, x.g, label .. " g " .. i)
		H.eq(y.b, x.b, label .. " b " .. i)
		H.eq(y.a, x.a, label .. " a " .. i)
		H.eq(y.rot, x.rot, label .. " rot " .. i)
		H.eq(y.blend, x.blend, label .. " blend " .. i)
	end
end

local function assertStatsEqual(a, b, keys, label)
	for _, k in ipairs(keys) do
		H.eq(b[k], a[k], label .. " " .. k)
	end
end

local function captureStats()
	local out = {}
	for k, v in pairs(Play._GetRenderStats()) do
		if type(v) == "number" or type(v) == "boolean" then out[k] = v end
	end
	return out
end

local function assertClosed(label)
	M.ResetCounters()
	Play.Render() -- menu Render must not create pooled textures after close/reopen
	H.eq(select(1, poolStats()), 0, label .. ": no live pools after close")
	H.eq(select(2, poolStats()), 0, label .. ": no live pooled textures after close")
	local g = Play.GetGCState()
	H.eq(g.livePools, 0, label .. ": livePools 0")
	H.eq(g.liveTextures, 0, label .. ": liveTextures 0")
	H.eq(g.warmTextures, 0, label .. ": warmTextures 0")
	H.eq(g.spriteFiles, 0, label .. ": spriteFiles 0")
	H.eq(g.bgJobs, 0, label .. ": bgJobs 0")
	H.eq(g.sheetEntries, 0, label .. ": sheetEntries 0")
	H.eq(g.hudKeys, 0, label .. ": hudKeys 0")
	H.eq(g.footerKeys, 0, label .. ": footerKeys 0")
	H.eq(g.anmLoaded, false, label .. ": ANM cache released")
	H.eq(g.pending, false, label .. ": no pending GC with default delay 0")
	H.eq(Play._GetStage(), nil, label .. ": stage cache released")
	H.eq(Play._GetSim(), nil, label .. ": sim released")
	H.eq(Play._GetVisual(), nil, label .. ": visual released")
	H.eq(next(Play._GetTexturePools()), nil, label .. ": pools map drained")
	H.eq(next(Play._GetWarmTextures()), nil, label .. ": warm textures drained")
	local c = Play._GetRenderCaches()
	H.eq(next(c.spriteCache), nil, label .. ": sprite cache drained")
	H.eq(next(c.hudCache), nil, label .. ": HUD cache drained")
	H.eq(next(c.footerCache), nil, label .. ": footer cache drained")
	H.eq(next(c.drawSheetValid), nil, label .. ": sheet cache drained")
	H.eq(Bg.PooledCount(), 0, label .. ": bg job pool empty")
	local mem = Play._GetMemStats()
	H.check(mem.baselineKB > 0, label .. ": baseline lua KB recorded")
	H.check(mem.luaKB > 0, label .. ": lua KB recorded")
end

-- ---------------------------------------------------------- command/config
env.command("/fpttouhou gc")
H.check(H.findMessage(env, "GC: delay=0s pending=false") ~= nil, "gc status prints default delay 0/pending")
env.command("/fpttouhou gc bogus")
H.check(H.findMessage(env, "usage: /fpttouhou gc") ~= nil, "gc invalid usage")
env.command("/fpttouhou gc -5")
H.check(H.findMessage(env, "GC delay must be") ~= nil, "gc negative rejected")
env.command("/fpttouhou gc 0.5")
H.check(H.findMessage(env, "GC delay set to 0.5s") ~= nil, "gc delay command sets value")
H.eq(Play.GetGCDelay(), 0.5, "GC delay updated in runtime")
H.eq(db.play.gcDelay, 0.5, "GC delay persisted in SavedVariables")
env.command("/fpttouhou gc now")
H.check(H.findMessage(env, "Close the play window") ~= nil, "gc now refused while window open")
env.command("/fpttouhou mem")
local memMsg = H.findMessage(env, "Mem: luaKB=")
H.check(memMsg ~= nil, "/fpttouhou mem prints memory summary")
H.contains(memMsg, "baselineKB=", "mem summary has baselineKB")
H.contains(memMsg, "liveFrames=", "mem summary has liveFrames")
H.contains(memMsg, "liveRegions=", "mem summary has liveRegions")
H.contains(memMsg, "liveTextures=", "mem summary has liveTextures")
env.command("/fpttouhou gc 0")
H.check(H.findMessage(env, "GC delay set to 0s") ~= nil, "reset delay to 0")
H.assertSerializable(db, "DB after gc config")

-- ---------------------------------------------------------- menu close path
Play.SetStage(2)
Play.SetDifficulty("Hard")
Play.SetShotName("MarisaB")
Settings.SetBool("music", false)
Settings.SetBool("sfx", false)
Play.RefreshMenu()
H.eq(Play.GetStage(), 2, "stage 2 selected")
local menuBefore = menuSnapshot()
H.contains(menuBefore.title, "STAGE 2", "menu title before close")
H.eq(next(Play._GetTexturePools()), nil, "menu open prewarms no pools")
local np0, nt0 = poolStats()
H.eq(np0, 0, "no pools on menu open")
H.eq(nt0, 0, "no pooled textures on menu open")
local warmCount0 = countKeys(Play._GetWarmTextures())
H.check(warmCount0 > 0, "warm stage sheet textures created on menu open")
local warmSamplePath
for _, tex in pairs(Play._GetWarmTextures()) do warmSamplePath = tex; break end
H.check(warmSamplePath ~= nil and warmSamplePath.path ~= nil, "warm texture bound")
Replay.Clear(db)
T.Save.Clear(db)
local runs0 = Play.GetGCState().runs

-- Menu card Close button releases immediately and persists selection/settings.
Play._GetButtons().close:Click()
H.check(not Play.IsShown(), "card Close hides play window")
H.eq(Play._GetPhase(), "hidden", "phase hidden after card Close")
H.eq(Play.GetGCState().runs, runs0 + 1, "immediate release/GC ran on close")
H.check(Play.GetGCState().last ~= nil and Play.GetGCState().last.reason == "close", "last GC reason close")
H.check(Play.GetGCState().last.warm > 0, "menu close freed warm textures")
H.eq(warmSamplePath.path, nil, "released warm texture SetTexture(nil)")
H.eq(warmSamplePath.parent, nil, "released warm texture detached from parent")
H.eq(db.play.stage, 2, "stage selection persisted on close")
H.eq(db.play.difficulty, 2, "difficulty persisted on close")
H.eq(db.play.character, 1, "character persisted on close")
H.eq(db.play.shot, 1, "shot persisted on close")
H.eq(db.play.music, false, "music setting persisted on close")
H.eq(db.play.sfx, false, "sfx setting persisted on close")
H.eq(db.play.save, nil, "menu close writes no run save")
H.eq(#Replay.List(db), 0, "menu close writes no replay")
assertClosed("menu close")
H.assertSerializable(db, "DB after menu close")

-- Reopen after immediate release rebuilds identical menu state.
H.check(Play.Open(), "reopen after menu close")
H.eq(Play._GetPhase(), "menu", "reopens into menu")
H.eq(select(1, poolStats()), 0, "reopen menu still prewarms no pools")
H.check(countKeys(Play._GetWarmTextures()) > 0, "warm textures rebuilt after release")
assertMenuEqual(menuBefore, menuSnapshot(), "menu reopen after close")
hoverCheck(Play._GetButtons().resume, "menu after reopen")
H.assertSerializable(db, "DB after before-delay reopen")

-- ------------------------------------------------- gameplay close + parity
Settings.SetBool("music", true)
Settings.SetBool("sfx", true)
Play.SetStage(1)
Play.SetDifficulty("Normal")
Play.SetShotName("ReimuA")
Play.RefreshMenu()
Replay.Clear(db)
T.Save.Clear(db)
H.check(Play.Open(), "open Stage 1 menu")
H.check(Play.SetStage(1), "Stage 1 selected")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 1 playing")
local frame = Play._GetFrame()
local sim, combat = Play._GetSim(), Play._GetCombat()
combat.godMode = true
sim.autoAdvanceDialogue = true
env.keyDown(frame, "Z")
for i = 1, 1000 do env.step(1 / 60) end
env.keyUp(frame, "Z")
H.eq(Play._GetPhase(), "playing", "still playing after 1000 ticks")
H.check(combat.activeEnemyBullets > 0, "gameplay has active enemy bullets")
combat:spawnItem(100, 120, 0, 0)
combat:spawnItem(140, 160, 2, 0)
combat:spawnItem(180, 200, 5, 0)
sim.score = 123456
sim.guiScore = 123456
sim.player.lives = 2
sim.player.bombs = 1
sim.power = 96
sim.playerPower = 96
sim.graze = 77
Play.Render()
Play.Render()
local beforeState = {
	tick = sim.tick, timelineTime = sim.timelineTime, rngSeed = sim.rngSeed,
	score = sim.score, lives = sim.player.lives, bombs = sim.player.bombs,
	power = sim.power, playerX = sim.player.x, playerY = sim.player.y,
}
local baselineDraws = drawDescriptors()
H.check(#baselineDraws > 0, "gameplay frame has drawn textures")
local baselineStats = captureStats()
M.ResetCounters()
Play.Render()
local baselineMock = {
	texture = M.textureCalls, texcoord = M.texcoordCalls, point = M.pointCalls,
	text = M.textCalls, blend = M.blendCalls, rotate = M.rotationCalls,
}
local baselineSteadyStats = captureStats()
H.eq(baselineSteadyStats.apiPoint or 0, 0, "steady frame no point churn")
local preSpriteFiles = Play._GetGCState().spriteFiles
H.check(preSpriteFiles > 0, "sprite cache populated during gameplay")
local preBgJobs = Bg.PooledCount()
H.check(preBgJobs > 0, "background job pool populated during gameplay")
local preHud = Play._GetGCState().hudKeys
H.check(preHud > 0, "HUD cache populated during gameplay")
local liveBeforeClose = Play._GetGCState().livePools
H.check(liveBeforeClose > 0, "lazy pools exist during gameplay")
local texBeforeClose = Play._GetGCState().liveTextures
H.check(texBeforeClose > 0 and texBeforeClose < 1100, "lazy pool texture count bounded, got " .. tostring(texBeforeClose))
local oldPoolKey, oldPoolTex
for key, pool in pairs(Play._GetTexturePools()) do
	if pool.items[1] ~= nil then
		oldPoolKey = key
		oldPoolTex = pool.items[1]
		break
	end
end
H.check(oldPoolKey ~= nil and oldPoolTex ~= nil, "captured pooled texture reference")
local runsBeforeGameplayClose = Play.GetGCState().runs

-- Gameplay footer Close: saves checkpoint + replay + settings, releases at once.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "gameplay close hides window")
H.eq(Play._GetPhase(), "hidden", "gameplay close phase hidden")
H.eq(Play.GetGCState().runs, runsBeforeGameplayClose + 1, "immediate release/GC ran on gameplay close")
local saved = db.play.save
H.check(saved ~= nil, "gameplay close wrote run save")
H.eq(saved.version, 2, "gameplay close save v2")
H.check(type(saved.state) == "table", "gameplay close save has checkpoint state")
H.eq(saved.reason, "close", "gameplay close save reason")
H.eq(saved.stage, 1, "gameplay close save stage")
H.eq(saved.tick, beforeState.tick, "gameplay close save tick")
H.eq(saved.score, 123456, "gameplay close save score")
H.eq(saved.lives, 2, "gameplay close save lives")
H.eq(saved.bombs, 1, "gameplay close save bombs")
H.eq(saved.power, 96, "gameplay close save power")
local reps = Replay.List(db)
H.eq(#reps, 1, "gameplay close committed replay")
H.eq(reps[1].reason, "closed", "replay reason closed")
H.eq(reps[1].ticks, beforeState.tick, "replay ticks match close tick")
H.eq(db.play.stage, 1, "gameplay close persisted stage")
H.eq(db.play.difficulty, 1, "gameplay close persisted difficulty")
H.eq(db.play.character, 0, "gameplay close persisted character")
H.eq(db.play.shot, 0, "gameplay close persisted shot")
H.eq(db.play.music, true, "gameplay close persisted music setting")
H.eq(db.play.sfx, true, "gameplay close persisted sfx setting")
local gGame = Play.GetGCState()
H.check(gGame.freedPools >= liveBeforeClose, "gameplay close freed pools")
H.check(gGame.freedTextures >= texBeforeClose, "gameplay close freed pooled textures")
H.check(gGame.freedWarm > 0, "gameplay close freed warm textures")
H.check(gGame.freedSpriteFiles > 0, "gameplay close freed sprite cache files")
H.check(gGame.freedBgJobs > 0, "gameplay close freed background job tables")
H.check(gGame.freedSheetEntries > 0, "gameplay close freed sheet cache entries")
H.check(gGame.freedHudKeys > 0, "gameplay close freed HUD cache keys")
H.eq(oldPoolTex.path, nil, "old pooled texture SetTexture(nil)")
H.eq(oldPoolTex.parent, nil, "old pooled texture detached from layer frame")
H.check(not oldPoolTex._shown, "old pooled texture unshown")
assertClosed("gameplay close")
H.assertSerializable(db, "DB after gameplay close")

-- Reopen after immediate release: Resume Run restores exact tick/state and
-- renders the identical frame as the pre-close baseline.
H.check(Play.Open(), "reopen Stage 1 after gameplay close")
H.eq(Play._GetPhase(), "menu", "menu after gameplay reopen")
local menuAfterGame = menuSnapshot()
H.contains(menuAfterGame.desc, "Saved run: Stage 1  -  Normal  -  ReimuA", "menu saved run summary after release")
H.contains(menuAfterGame.desc, "Tick " .. tostring(beforeState.tick), "menu saved tick after release")
H.eq(menuAfterGame.continueShown, true, "Resume Run shown after release")
H.check(countKeys(Play._GetWarmTextures()) > 0, "warm textures rebuilt after gameplay release")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run after release playing")
local rsim, rcombat = Play._GetSim(), Play._GetCombat()
H.eq(rsim.tick, beforeState.tick, "resumed tick matches")
H.eq(rsim.timelineTime, beforeState.timelineTime, "resumed timeline matches")
H.eq(rsim.rngSeed, beforeState.rngSeed, "resumed RNG seed matches")
H.eq(rsim.score, beforeState.score, "resumed score matches")
H.eq(rsim.player.lives, beforeState.lives, "resumed lives matches")
H.eq(rsim.player.bombs, beforeState.bombs, "resumed bombs matches")
H.eq(rsim.power, beforeState.power, "resumed power matches")
H.near(rsim.player.x, beforeState.playerX, 1e-9, "resumed player x")
H.near(rsim.player.y, beforeState.playerY, 1e-9, "resumed player y")
H.check(Play._GetVisual() ~= nil, "resumed visual rebuilt")
H.check(Anm.IsLoaded(), true, "ANM cache reloaded on resume")
Play.Render()
Play.Render()
local baselineDraws = drawDescriptors()
H.check(#baselineDraws > 0, "resumed frame has drawn textures")
local baselineStats = captureStats()
M.ResetCounters()
Play.Render()
local baselineMock = {
	texture = M.textureCalls, texcoord = M.texcoordCalls, point = M.pointCalls,
	text = M.textCalls, blend = M.blendCalls, rotate = M.rotationCalls,
}
local baselineSteadyStats = captureStats()
H.eq(baselineSteadyStats.apiPoint or 0, 0, "resumed baseline steady frame no point churn")

-- Close the resumed run immediately (releases every texture/cache again),
-- reopen, resume the same checkpoint and compare the rendered frame/calls.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "second gameplay close hides window")
assertClosed("second gameplay close")
H.assertSerializable(db, "DB after second gameplay close")
H.check(Play.Open(), "reopen after second gameplay close")
H.eq(Play._GetPhase(), "menu", "menu after second gameplay reopen")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "second Resume Run playing")
local rsim2 = Play._GetSim()
H.eq(rsim2.tick, beforeState.tick, "second resumed tick matches")
H.eq(rsim2.timelineTime, beforeState.timelineTime, "second resumed timeline matches")
H.eq(rsim2.rngSeed, beforeState.rngSeed, "second resumed RNG seed matches")
H.eq(rsim2.score, beforeState.score, "second resumed score matches")
H.eq(rsim2.player.lives, beforeState.lives, "second resumed lives matches")
H.eq(rsim2.player.bombs, beforeState.bombs, "second resumed bombs matches")
H.eq(rsim2.power, beforeState.power, "second resumed power matches")
H.near(rsim2.player.x, beforeState.playerX, 1e-9, "second resumed player x")
H.near(rsim2.player.y, beforeState.playerY, 1e-9, "second resumed player y")
Play.Render()
Play.Render()
local postDraws = drawDescriptors()
assertDescriptorsEqual(baselineDraws, postDraws, "post-release resume")
local postStats = captureStats()
local statKeys = {
	"drawCalls", "bgCells", "bgDrawn", "bgFogAdd", "bgVisible", "bgCoarsened", "bgDropped",
	"bgRefined", "bgCulled", "bgInstCulled", "enemyBullets", "items", "enemies",
	"player", "playerBullets", "lasers", "effects", "tailParticles",
	"spellBackground", "spellName", "spellPortrait", "spellBar",
	"bombName", "bombPortrait", "bombBar", "dialogue", "collisions",
	"sfxPlayed", "hudUpdates", "hudFormats", "textUpdates",
	"apiPoint", "apiSize", "apiTexCoord", "apiColor", "apiBlend", "apiRotate",
	"apiShow", "apiHide",
}
assertStatsEqual(baselineStats, postStats, statKeys, "post-release resume stats")
assertStatsEqual(baselineSteadyStats, postStats,
	{ "drawCalls", "bgCells", "bgDrawn", "enemyBullets", "items", "enemies",
		"player", "playerBullets", "lasers", "effects", "apiPoint", "apiSize",
		"apiTexCoord", "apiColor", "apiBlend", "apiRotate", "apiShow", "apiHide",
		"textUpdates", "hudFormats" },
	"post-release steady stats")
M.ResetCounters()
Play.Render()
H.eq(M.textureCalls, baselineMock.texture, "post-release steady mock texture calls")
H.eq(M.texcoordCalls, baselineMock.texcoord, "post-release steady mock texcoord calls")
H.eq(M.pointCalls, baselineMock.point, "post-release steady mock point calls")
H.eq(M.textCalls, baselineMock.text, "post-release steady mock text calls")
H.eq(M.blendCalls, baselineMock.blend, "post-release steady mock blend calls")
H.eq(M.rotationCalls, baselineMock.rotate, "post-release steady mock rotation calls")
H.assertSerializable(db, "DB after resume post-release")

-- ------------------------------------------------------- pause close path
for i = 1, 10 do env.step(1 / 60) end
H.eq(Play._GetPhase(), "playing", "still playing before pause")
local pauseSim = Play._GetSim()
pauseSim.score = 222222
pauseSim.guiScore = 222222
pauseSim.player.lives = 2
pauseSim.player.bombs = 2
pauseSim.power = 80
pauseSim.playerPower = 80
local pausedTick = pauseSim.tick
Play._GetButtons().pause:Click()
H.eq(Play._GetPhase(), "paused", "paused via footer Pause")
H.check(not Play._IsCapturing(), "pause releases keyboard")
H.eq(db.play.save.reason, "pause", "pause save reason")
H.eq(db.play.save.tick, pausedTick, "pause save tick")
local replayCountBeforePauseClose = #Replay.List(db)
local runsBeforePauseClose = Play.GetGCState().runs
env.command("/fpttouhou close")
H.check(not Play.IsShown(), "/fpttouhou close closes play window")
H.eq(Play._GetPhase(), "hidden", "/fpttouhou close hides phase")
H.check(H.findMessage(env, "Play window closed; SavedVariables updated") ~= nil, "close command message")
H.eq(Play.GetGCState().runs, runsBeforePauseClose + 1, "pause close immediate release ran")
saved = db.play.save
H.check(saved ~= nil, "pause close leaves save")
H.eq(saved.reason, "close", "pause close updates reason close")
H.eq(saved.tick, pausedTick, "pause close keeps tick")
H.eq(saved.score, 222222, "pause close keeps score")
H.eq(saved.lives, 2, "pause close keeps lives")
H.eq(saved.bombs, 2, "pause close keeps bombs")
H.eq(saved.power, 80, "pause close keeps power")
H.eq(replayCountBeforePauseClose, 1, "one replay before pause close")
H.eq(#Replay.List(db), 2, "pause close committed replay")
H.eq(Replay.List(db)[2].reason, "closed", "pause close replay reason closed")
assertClosed("pause close")
H.assertSerializable(db, "DB after pause close")
H.check(Play.Open(), "reopen after pause close")
H.eq(Play._GetPhase(), "menu", "menu after pause close reopen")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1  -  Normal  -  ReimuA", "menu shows paused save")
H.contains(Play._GetOverlayDesc(), "Tick " .. tostring(pausedTick), "menu shows paused tick")
H.check(Play._GetButtons().continue:IsShown(), "Resume Run shown after pause close")
H.assertSerializable(db, "DB after pause reopen")

-- ------------------------------------------------------ practice close path
local campaignBefore = T.CopyPlain(db.play.save)
H.check(campaignBefore ~= nil, "campaign save present before practice")
Settings.SetPractice(true)
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run playing")
local psim = Play._GetSim()
H.eq(Play.IsPractice(), true, "practice run active")
H.check(psim ~= nil, "practice sim exists")
for i = 1, 30 do env.step(1 / 60) end
H.assertSerializable(db, "DB during practice")
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "practice close hides window")
H.eq(db.play.save.tick, campaignBefore.tick, "practice close preserves campaign save tick")
H.eq(db.play.save.score, campaignBefore.score, "practice close preserves campaign save score")
H.eq(db.play.save.reason, campaignBefore.reason, "practice close preserves campaign save reason")
assertClosed("practice close")
H.assertSerializable(db, "DB after practice close")
H.check(Play.Open(), "reopen after practice close")
H.eq(Play._GetPhase(), "menu", "menu after practice close reopen")
Settings.SetPractice(false)
Play.RefreshMenu()
H.assertSerializable(db, "DB after disabling practice")

-- ------------------------------------- optional idle follow-up collect grace
env.command("/fpttouhou gc 2")
H.check(H.findMessage(env, "GC delay set to 2s") ~= nil, "set optional follow-up delay 2s")
local runsBeforeGrace = Play.GetGCState().runs
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "close with follow-up grace")
H.eq(Play.GetGCState().runs, runsBeforeGrace + 1, "core release runs immediately even with non-zero grace")
H.eq(Play.GetGCState().livePools, 0, "core release drained pools immediately")
H.eq(Play.GetGCState().liveTextures, 0, "core release drained textures immediately")
H.eq(Play._GetPhase(), "hidden", "hidden phase")
H.check(Play.IsGCPending(), "follow-up collect grace pending")
for i = 1, 4 do env.step(0.45) end
H.eq(Play.GetGCState().runs, runsBeforeGrace + 1, "no follow-up collect before grace expires")
env.step(0.3)
H.eq(Play.GetGCState().runs, runsBeforeGrace + 2, "follow-up collect ran after grace")
H.eq(Play.GetGCState().pending, false, "grace pending cleared")
H.eq(Play.GetGCState().last.reason, "idle", "follow-up reason idle")
H.check(Play.Open(), "reopen after grace collect")
H.eq(Play._GetPhase(), "menu", "menu after grace reopen")
-- Reopen cancels a pending follow-up collect.
local runsBeforeCancel = Play.GetGCState().runs
Play._GetButtons().closeFooter:Click()
H.check(Play.IsGCPending(), "new close schedules optional follow-up grace")
H.check(Play.Open(), "reopen cancels grace")
H.eq(Play.GetGCState().pending, false, "reopen clears pending grace")
H.eq(Play.GetGCState().runs, runsBeforeCancel + 1, "reopen does not run grace collect")

-- Explicit /fpttouhou gc now drains/collects while closed.
env.command("/fpttouhou gc 5")
Play._GetButtons().closeFooter:Click()
H.check(Play.IsGCPending(), "close with 5s grace before gc now")
local runsBeforeNow = Play.GetGCState().runs
env.command("/fpttouhou gc now")
H.check(H.findMessage(env, "Closed-window GC ran") ~= nil, "gc now command ran")
H.eq(Play.GetGCState().runs, runsBeforeNow + 1, "gc now increments runs")
H.eq(Play.GetGCState().pending, false, "gc now clears pending")
H.eq(Play.GetGCState().livePools, 0, "gc now drained pools")
H.eq(Play.GetGCState().liveTextures, 0, "gc now drained textures")
env.command("/fpttouhou gc status")
H.check(H.findMessage(env, "freedPools=") ~= nil, "gc status after gc now")
env.command("/fpttouhou gc 0")
H.assertSerializable(db, "DB at end of main env")

-- ------------------------------------------------------ boot sanitization
do
	local env2 = H.boot({
		dataPack = true, apiCostMs = 0.00005,
		seed = { play = { gcDelay = 12.5 } },
	})
	local P2 = env2.T.Play
	H.eq(P2.GetGCDelay(), 12.5, "restored gcDelay 12.5")
	local env3 = H.boot({
		dataPack = false, apiCostMs = 0.00005,
		seed = { play = { gcDelay = "bad" } },
	})
	H.eq(env3.T.Play.GetGCDelay(), 0, "invalid gcDelay resets to default 0")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "sanitized gcDelay DB plain")
	local env4 = H.boot({
		dataPack = false, apiCostMs = 0.00005,
		seed = { play = { gcDelay = 999999 } },
	})
	H.eq(env4.T.Play.GetGCDelay(), 0, "over-max gcDelay resets to default 0")
end

H.finish("close_gc")
