-- 0.48.0 closed-window persistence + delayed GC slice: every close path
-- (menu, gameplay, pause, /fpttouhou close, practice) saves the same state a
-- pause/close does; pooled textures/warm textures/sprite/ANM/background/HUD
-- caches are released only after the configured idle delay while the window
-- is closed; reopening before or after GC rebuilds cleanly and renders the
-- same frame.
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
H.eq(T.VERSION, "0.48.0", "addon version")
H.check(Play ~= nil and Settings ~= nil and Replay ~= nil, "modules loaded")
H.eq(Play.DEFAULT_GC_DELAY, 60, "default closed-window GC delay constant 60s")
H.eq(Settings.DEFAULT_GC_DELAY, 60, "settings default GC delay 60s")
H.eq(Play.GetGCDelay(), 60, "fresh boot GC delay 60")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(db.play.gcDelay, 60, "gcDelay persisted default 60")
H.eq(type(Play.GetGCSummary()), "string", "GC summary available")
H.check(Play.GetGCSummary():find("GC:", 1, true) == 1, "GC summary prefix")
H.check(Play.GetPerfSummary():find("gcRuns=0", 1, true) ~= nil, "perf summary exposes GC counters")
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

-- ---------------------------------------------------------- command/config
env.command("/fpttouhou gc")
H.check(H.findMessage(env, "GC: delay=60s pending=false") ~= nil, "gc status prints delay/pending")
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
local poolTableBefore = Play._GetTexturePools()
local np0, nt0, npaths0 = poolStats()
H.check(np0 > 0 and nt0 > 0, "pools prewarmed on menu open")
local warmTableBefore = Play._GetWarmTextures()
local warmCount0 = countKeys(warmTableBefore)
H.check(warmCount0 > 0, "warm textures created on menu open")
local warmSamplePath
for _, tex in pairs(warmTableBefore) do warmSamplePath = tex; break end
H.check(warmSamplePath ~= nil and warmSamplePath.path ~= nil, "warm texture bound")
Replay.Clear(db)
T.Save.Clear(db)
local g0 = Play._GetGCState()
H.eq(g0.runs, 0, "no GC yet")

-- Menu card Close button closes without a run save and schedules delayed GC.
Play._GetButtons().close:Click()
H.check(not Play.IsShown(), "card Close hides play window")
H.eq(Play._GetPhase(), "hidden", "phase hidden after card Close")
H.check(Play.IsGCPending(), "menu close schedules GC")
H.eq(Play.GetGCState().elapsed, 0, "GC elapsed starts at 0")
H.eq(db.play.stage, 2, "stage selection persisted on close")
H.eq(db.play.difficulty, 2, "difficulty persisted on close")
H.eq(db.play.character, 1, "character persisted on close")
H.eq(db.play.shot, 1, "shot persisted on close")
H.eq(db.play.music, false, "music setting persisted on close")
H.eq(db.play.sfx, false, "sfx setting persisted on close")
H.eq(db.play.save, nil, "menu close writes no run save")
H.eq(#Replay.List(db), 0, "menu close writes no replay")
H.assertSerializable(db, "DB after menu close")

-- No GC before the configured delay; pools/textures stay bound.
env.step(0.1); env.step(0.1); env.step(0.1); env.step(0.1)
local gp = Play._GetGCState()
H.eq(gp.runs, 0, "no GC before delay")
H.check(gp.pending, "GC still pending before delay")
H.near(gp.elapsed, 0.4, 1e-6, "GC elapsed tracks closed time")
local np1, nt1, npaths1 = poolStats()
H.eq(np1, np0, "pool count unchanged before delay")
H.eq(nt1, nt0, "pool texture count unchanged before delay")
H.eq(npaths1, npaths0, "pool texture bindings unchanged before delay")
H.eq(Play._GetTexturePools(), poolTableBefore, "same pools table before delay")
H.check(warmSamplePath.path ~= nil, "warm texture still bound before delay")
H.check(Bg.PooledCount() == 0, "no bg jobs in menu")

-- Reopen before the delay cancels GC and reuses everything as-is.
H.check(Play.Open(), "reopen before delay")
H.eq(Play._GetPhase(), "menu", "reopens into menu")
local gr = Play._GetGCState()
H.eq(gr.runs, 0, "reopen before delay runs no GC")
H.eq(gr.pending, false, "reopen clears pending GC")
H.eq(Play._GetTexturePools(), poolTableBefore, "reopen before delay reuses pools table")
H.eq(poolStats(), np0, "reopen keeps pool count")
H.eq(select(2, poolStats()), nt0, "reopen keeps pooled texture count")
H.eq(countKeys(Play._GetWarmTextures()), warmCount0, "reopen keeps warm textures")
assertMenuEqual(menuBefore, menuSnapshot(), "menu reopen before delay")
hoverCheck(Play._GetButtons().resume, "menu before-delay")
H.assertSerializable(db, "DB after before-delay reopen")

-- Closing again restarts the idle timer; after the full delay GC drains.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "footer Close hides play window")
H.eq(Play.GetGCState().elapsed, 0, "re-close resets GC timer")
H.check(Play.IsGCPending(), "re-close schedules GC")
local poolFirstKey, poolFirstTex
for key, pool in pairs(Play._GetTexturePools()) do
	poolFirstKey = key
	poolFirstTex = pool.items[1]
	break
end
H.check(poolFirstKey ~= nil and poolFirstTex ~= nil, "captured pooled texture reference")
for i = 1, 4 do env.step(0.1) end
H.eq(Play.GetGCState().runs, 0, "timer reset means no GC at old deadline")
env.step(0.11)
local gm = Play._GetGCState()
H.eq(gm.runs, 1, "GC ran after full delay while closed")
H.eq(gm.pending, false, "pending cleared after GC")
H.check(gm.last ~= nil and gm.last.reason == "idle", "last GC reason idle")
H.check(gm.last.pools > 0, "freed pools reported")
H.check(gm.last.textures > 0, "freed textures reported")
H.check(gm.last.warm > 0, "freed warm textures reported")
H.eq(gm.livePools, 0, "no live pools after menu GC")
H.eq(gm.liveTextures, 0, "no live pooled textures after menu GC")
H.eq(gm.warmTextures, 0, "no live warm textures after menu GC")
H.eq(gm.freedPools, gm.last.pools, "cumulative freedPools")
H.eq(gm.freedTextures, gm.last.textures, "cumulative freedTextures")
H.eq(gm.freedWarm, gm.last.warm, "cumulative freedWarm")
H.eq(next(Play._GetTexturePools()), nil, "pools map drained")
local cAfter = Play._GetRenderCaches()
H.eq(cAfter.allPoolCount, 0, "allPoolCount drained")
H.eq(next(cAfter.allPools), nil, "allPools drained")
H.eq(next(cAfter.poolLookup), nil, "poolLookup drained")
H.eq(next(Play._GetWarmTextures()), nil, "warmTextures drained")
H.eq(poolFirstTex.path, nil, "old pooled texture SetTexture(nil)")
H.check(not poolFirstTex._shown, "old pooled texture unshown")
H.eq(warmSamplePath.path, nil, "old warm texture SetTexture(nil)")
H.eq(Play._GetStage(), nil, "cached stage data released")
H.eq(Anm.IsLoaded(), false, "ANM file cache released")
H.eq(Bg.PooledCount(), 0, "BG job pool empty")
H.eq(gm.spriteFiles, 0, "sprite cache drained")
H.eq(gm.sheetEntries, 0, "sheet cache drained")
H.eq(gm.hudKeys, 0, "HUD cache drained")
H.eq(gm.footerKeys, 0, "footer cache drained")
H.eq(next(cAfter.spriteCache), nil, "sprite cache table empty")
H.eq(next(cAfter.hudCache), nil, "hud cache table empty")
H.eq(next(cAfter.footerCache), nil, "footer cache table empty")

env.command("/fpttouhou gc status")
local gcMsg = H.findMessage(env, "GC: delay=")
H.check(gcMsg ~= nil, "gc status command after GC")
H.contains(gcMsg, "runs=1", "gc status reports runs")
H.contains(gcMsg, "freedPools=", "gc status reports freed pools")
H.contains(gcMsg, "freedTextures=", "gc status reports freed textures")
H.contains(Play.GetPerfSummary(), "gcRuns=1", "perf summary reports gcRuns")
H.contains(Play.GetPerfSummary(), "gcFreedPools=", "perf summary reports freed pools")

-- Reopen after GC rebuilds pools/warm textures and the exact menu state.
H.check(Play.Open(), "reopen after GC")
H.eq(Play._GetPhase(), "menu", "menu after GC reopen")
local gAgain = Play._GetGCState()
H.eq(gAgain.runs, 1, "reopen after GC does not run GC again")
H.eq(gAgain.pending, false, "reopen after GC leaves no pending timer")
local np2, nt2, npaths2 = poolStats()
H.check(np2 > 0 and nt2 > 0, "pools rebuilt after GC")
H.check(npaths2 > 0, "rebuilt pools bound to textures")
H.check(countKeys(Play._GetWarmTextures()) > 0, "warm textures rebuilt after GC")
H.check(Play._GetTexturePools() ~= poolTableBefore, "rebuilt pool table is new")
H.check(cAfter ~= nil, "render caches table still accessible")
H.check(countKeys(Play._GetRenderCaches().drawSheetValid) > 0, "sheet cache rebuilt")
H.check(Play._GetRenderCaches().allPoolCount > 0, "allPools rebuilt")
H.check(next(Play._GetRenderCaches().poolLookup) ~= nil, "poolLookup rebuilt")
assertMenuEqual(menuBefore, menuSnapshot(), "menu reopen after GC")
hoverCheck(Play._GetButtons().resume, "menu after-GC")
hoverCheck(Play._GetButtons().continue, "menu after-GC continue")
H.assertSerializable(db, "DB after menu GC reopen")

-- ------------------------------------------------- gameplay close + GC parity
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
for i = 1, 1000 do
	env.step(1 / 60)
end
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
-- Settle one frame, then capture deterministic steady render stats/draws.
Play.Render()
Play.Render()
local beforeState = {
	tick = sim.tick, timelineTime = sim.timelineTime, rngSeed = sim.rngSeed,
	score = sim.score, lives = sim.player.lives, bombs = sim.player.bombs,
	power = sim.power, playerX = sim.player.x, playerY = sim.player.y,
}
local preStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then preStats[k] = v end
end
local preDraws = drawDescriptors()
H.check(#preDraws > 0, "gameplay frame has drawn textures")
M.ResetCounters()
Play.Render()
local preMock = {
	texture = M.textureCalls, texcoord = M.texcoordCalls, point = M.pointCalls,
	text = M.textCalls, blend = M.blendCalls, rotate = M.rotationCalls,
}
local preSteadyStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then preSteadyStats[k] = v end
end
H.eq(preSteadyStats.apiPoint or 0, 0, "pre-close steady frame no point churn")
local preSpriteFiles = Play._GetGCState().spriteFiles
H.check(preSpriteFiles > 0, "sprite cache populated during gameplay")
local preBgJobs = Bg.PooledCount()
H.check(preBgJobs > 0, "background job pool populated during gameplay")
local preHud = Play._GetGCState().hudKeys
H.check(preHud > 0, "HUD cache populated during gameplay")
local liveBeforeClose = Play._GetGCState().livePools
H.check(liveBeforeClose > 0, "live pools before gameplay close")
local poolsBeforeGameplayClose = Play._GetTexturePools()

-- Gameplay footer Close button: saves checkpoint + replay + settings.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "gameplay close hides window")
H.eq(Play._GetPhase(), "hidden", "gameplay close phase hidden")
H.check(Play.IsGCPending(), "gameplay close schedules GC")
H.eq(Play.GetGCState().elapsed, 0, "gameplay close starts GC timer at 0")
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
H.assertSerializable(db, "DB after gameplay close")

-- No GC before delay; caches still alive.
env.step(0.1); env.step(0.1); env.step(0.1); env.step(0.1)
H.eq(Play.GetGCState().runs, 1, "no gameplay GC before delay")
local livePoolsDuring = Play._GetGCState().livePools
H.eq(livePoolsDuring, liveBeforeClose, "pools retained before gameplay GC delay")
H.eq(Play._GetTexturePools(), poolsBeforeGameplayClose, "same pools table before gameplay GC delay")
H.eq(Play._GetGCState().spriteFiles, preSpriteFiles, "sprite cache retained before delay")
H.eq(Bg.PooledCount(), preBgJobs, "bg jobs retained before delay")

-- Reopen before the delay (no GC): cancel timer, reuse caches, Resume Run
-- baseline frame for the post-GC parity comparison.
H.check(Play.Open(), "reopen before delay after gameplay close")
H.eq(Play._GetPhase(), "menu", "menu after gameplay close reopen before delay")
H.eq(Play.GetGCState().pending, false, "reopen before delay cancels gameplay GC")
H.eq(Play.GetGCState().runs, 1, "no GC on gameplay reopen before delay")
H.eq(Play._GetTexturePools(), poolsBeforeGameplayClose, "reopen before delay reuses gameplay pools")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1  -  Normal  -  ReimuA", "menu saved run before GC")
H.contains(Play._GetOverlayDesc(), "Tick " .. tostring(beforeState.tick), "menu saved tick before GC")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run before GC playing")
local bsim, bcombat = Play._GetSim(), Play._GetCombat()
H.eq(bsim.tick, beforeState.tick, "before-GC resumed tick matches")
H.eq(bsim.timelineTime, beforeState.timelineTime, "before-GC resumed timeline matches")
H.eq(bsim.rngSeed, beforeState.rngSeed, "before-GC resumed RNG seed matches")
H.eq(bsim.score, beforeState.score, "before-GC resumed score matches")
H.eq(bsim.player.lives, beforeState.lives, "before-GC resumed lives matches")
H.eq(bsim.player.bombs, beforeState.bombs, "before-GC resumed bombs matches")
H.eq(bsim.power, beforeState.power, "before-GC resumed power matches")
H.near(bsim.player.x, beforeState.playerX, 1e-9, "before-GC resumed player x")
H.near(bsim.player.y, beforeState.playerY, 1e-9, "before-GC resumed player y")
H.check(Play._GetVisual() ~= nil, "before-GC resumed visual exists")
H.check(Anm.IsLoaded(), true, "ANM cache loaded on before-GC resume")
H.check(bcombat ~= nil, "combat present on resume")
bsim = Play._GetSim()
local baselineState = {
	tick = bsim.tick, timelineTime = bsim.timelineTime, rngSeed = bsim.rngSeed,
	score = bsim.score, lives = bsim.player.lives, bombs = bsim.player.bombs,
	power = bsim.power, playerX = bsim.player.x, playerY = bsim.player.y,
}
H.eq(baselineState.tick, beforeState.tick, "baseline resume at same tick")
Play.Render()
Play.Render()
local baselineDraws = drawDescriptors()
H.check(#baselineDraws > 0, "baseline resume frame has drawn textures")
local baselineStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then baselineStats[k] = v end
end
M.ResetCounters()
Play.Render()
local baselineMock = {
	texture = M.textureCalls, texcoord = M.texcoordCalls, point = M.pointCalls,
	text = M.textCalls, blend = M.blendCalls, rotate = M.rotationCalls,
}
local baselineSteadyStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then baselineSteadyStats[k] = v end
end
H.eq(baselineSteadyStats.apiPoint or 0, 0, "baseline resume steady frame no point churn")

-- Close #2 at the new tick, check timer/no-GC, then reopen before delay to
-- capture the saved menu snapshot at this exact tick.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "second gameplay close hides window")
H.check(Play.IsGCPending(), "second gameplay close schedules GC")
H.eq(Play.GetGCState().elapsed, 0, "second gameplay close resets GC timer")
saved = db.play.save
H.check(saved ~= nil, "second close save exists")
H.eq(saved.reason, "close", "second close save reason")
H.eq(saved.tick, baselineState.tick, "second close saves baseline tick")
H.eq(saved.score, baselineState.score, "second close saves baseline score")
H.eq(#Replay.List(db), 1, "zero-step resumed close writes no duplicate replay")
H.eq(Replay.List(db)[1].reason, "closed", "original replay preserved")
for i = 1, 4 do env.step(0.1) end
H.eq(Play.GetGCState().runs, 1, "no GC before delay after second gameplay close")
H.check(Play._GetGCState().livePools > 0, "pools retained before second delay expiry")
H.check(Play._GetGCState().spriteFiles > 0, "sprite cache retained before second delay expiry")
H.check(Bg.PooledCount() > 0, "bg jobs retained before second delay expiry")
H.check(Play._GetGCState().hudKeys > 0, "HUD cache retained before second delay expiry")
H.check(Play.Open(), "reopen before delay after second gameplay close")
H.eq(Play.GetGCState().pending, false, "reopen cancels second-close GC timer")
H.eq(Play.GetGCState().runs, 1, "reopen before delay runs no GC")
H.eq(Play._GetTexturePools(), poolsBeforeGameplayClose, "pools still reused on second reopen")
local menuFinalBeforeGC = menuSnapshot()
H.contains(menuFinalBeforeGC.desc, "Tick " .. tostring(baselineState.tick), "menu shows baseline saved tick")
H.eq(menuFinalBeforeGC.continueShown, true, "Resume Run shown at baseline tick")

-- Menu close schedules a fresh idle timer without touching save/replays.
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "menu close after baseline hides window")
H.check(Play.IsGCPending(), "menu close schedules GC")
H.eq(Play.GetGCState().elapsed, 0, "menu close resets timer")
H.eq(db.play.save.tick, baselineState.tick, "menu close keeps saved tick")
H.eq(#Replay.List(db), 1, "menu close writes no extra replay")
for i = 1, 4 do env.step(0.1) end
H.eq(Play.GetGCState().runs, 1, "no GC before menu-close delay expiry")
env.step(0.11)

-- After delay, GC frees full gameplay caches.
local gGame = Play._GetGCState()
H.eq(gGame.runs, 2, "gameplay GC ran after delay")
H.check(gGame.last.pools > 0, "gameplay GC freed pools")
H.check(gGame.last.textures > 0, "gameplay GC freed textures")
H.check(gGame.last.warm > 0, "gameplay GC freed warm textures")
H.check(gGame.last.spriteFiles > 0, "gameplay GC freed sprite cache files")
H.check(gGame.last.bgJobs > 0, "gameplay GC freed background job tables")
H.check(gGame.last.hudKeys > 0, "gameplay GC freed HUD cache keys")
H.check(gGame.last.sheetEntries > 0, "gameplay GC freed sheet cache entries")
H.eq(gGame.livePools, 0, "gameplay GC drained pools")
H.eq(gGame.liveTextures, 0, "gameplay GC drained pooled textures")
H.eq(gGame.warmTextures, 0, "gameplay GC drained warm textures")
H.eq(gGame.spriteFiles, 0, "gameplay GC drained sprite cache")
H.eq(gGame.bgJobs, 0, "gameplay GC drained background jobs")
H.eq(gGame.hudKeys, 0, "gameplay GC drained HUD cache")
H.eq(gGame.footerKeys, 0, "gameplay GC drained footer cache")
H.eq(gGame.sheetEntries, 0, "gameplay GC drained sheet cache")
H.eq(Anm.IsLoaded(), false, "gameplay GC released ANM cache")
H.eq(Play._GetStage(), nil, "gameplay GC released stage cache")
H.eq(Play._GetVisual(), nil, "gameplay GC visual cleared")
H.eq(Play._GetSim(), nil, "gameplay GC sim cleared")

-- Reopen after GC: rebuilt menu matches the before-GC menu snapshot.
H.check(Play.Open(), "reopen Stage 1 after gameplay GC")
H.eq(Play._GetPhase(), "menu", "menu after gameplay GC")
local menuAfterGame = menuSnapshot()
assertMenuEqual(menuFinalBeforeGC, menuAfterGame, "menu after gameplay GC")
H.contains(menuAfterGame.title, "STAGE 1", "menu title after gameplay GC")
H.contains(menuAfterGame.desc, "Saved run: Stage 1  -  Normal  -  ReimuA", "menu saved run summary after GC")
H.contains(menuAfterGame.desc, "Tick " .. tostring(baselineState.tick), "menu saved tick after GC")
H.eq(menuAfterGame.continueShown, true, "Resume Run shown after GC")
H.eq(menuAfterGame.continueLabel, "Resume Run", "Resume Run label after GC")
H.contains(menuAfterGame.status, "Resume Run", "footer mentions Resume Run after GC")
H.check(poolStats() > 0, "pools rebuilt after gameplay GC")
H.check(countKeys(Play._GetWarmTextures()) > 0, "warm textures rebuilt after gameplay GC")
H.check(countKeys(Play._GetRenderCaches().drawSheetValid) > 0, "sheet cache rebuilt after gameplay GC")
hoverCheck(Play._GetButtons().continue, "post-GC Resume Run")
hoverCheck(Play._GetButtons().resume, "post-GC Start")
H.assertSerializable(db, "DB after gameplay GC reopen")

-- Resume Run after GC restores the exact tick/state and renders the same
-- frame as the before-GC Resume Run baseline (stats + mock draw properties).
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "Resume Run after GC playing")
local rsim, rcombat = Play._GetSim(), Play._GetCombat()
H.eq(rsim.tick, baselineState.tick, "resumed tick matches")
H.eq(rsim.timelineTime, baselineState.timelineTime, "resumed timeline matches")
H.eq(rsim.rngSeed, baselineState.rngSeed, "resumed RNG seed matches")
H.eq(rsim.score, baselineState.score, "resumed score matches")
H.eq(rsim.player.lives, baselineState.lives, "resumed lives matches")
H.eq(rsim.player.bombs, baselineState.bombs, "resumed bombs matches")
H.eq(rsim.power, baselineState.power, "resumed power matches")
H.near(rsim.player.x, baselineState.playerX, 1e-9, "resumed player x")
H.near(rsim.player.y, baselineState.playerY, 1e-9, "resumed player y")
H.check(Play._GetVisual() ~= nil, "resumed visual rebuilt")
H.check(Anm.IsLoaded(), true, "ANM cache reloaded on resume")
Play.Render()
Play.Render()
local postDraws = drawDescriptors()
assertDescriptorsEqual(baselineDraws, postDraws, "post-GC resume")
local postSteadyStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then postSteadyStats[k] = v end
end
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
assertStatsEqual(baselineStats, postSteadyStats, statKeys, "post-GC resume stats")
assertStatsEqual(baselineSteadyStats, postSteadyStats,
	{ "drawCalls", "bgCells", "bgDrawn", "enemyBullets", "items", "enemies",
		"player", "playerBullets", "lasers", "effects", "apiPoint", "apiSize",
		"apiTexCoord", "apiColor", "apiBlend", "apiRotate", "apiShow", "apiHide",
		"textUpdates", "hudFormats" },
	"post-GC steady stats")
M.ResetCounters()
Play.Render()
H.eq(M.textureCalls, baselineMock.texture, "post-GC steady mock texture calls")
H.eq(M.texcoordCalls, baselineMock.texcoord, "post-GC steady mock texcoord calls")
H.eq(M.pointCalls, baselineMock.point, "post-GC steady mock point calls")
H.eq(M.textCalls, baselineMock.text, "post-GC steady mock text calls")
H.eq(M.blendCalls, baselineMock.blend, "post-GC steady mock blend calls")
H.eq(M.rotationCalls, baselineMock.rotate, "post-GC steady mock rotation calls")
H.assertSerializable(db, "DB after resume post-GC")

-- ------------------------------------------------------- pause close path
-- Pause, then close via /fpttouhou close: same close persistence/timer.
for i = 1, 10 do env.step(1 / 60) end
H.eq(Play._GetPhase(), "playing", "still playing before pause")
rsim.score = 222222
rsim.guiScore = 222222
rsim.player.lives = 2
rsim.player.bombs = 2
rsim.power = 80
rsim.playerPower = 80
local pausedTick = rsim.tick
Play._GetButtons().pause:Click()
H.eq(Play._GetPhase(), "paused", "paused via footer Pause")
H.check(not Play._IsCapturing(), "pause releases keyboard")
H.eq(db.play.save.reason, "pause", "pause save reason")
H.eq(db.play.save.tick, pausedTick, "pause save tick")
local poolsBeforePauseClose = Play._GetTexturePools()
local livePausePools = Play._GetGCState().livePools
local replayCountBeforePauseClose = #Replay.List(db)
env.command("/fpttouhou close")
H.check(not Play.IsShown(), "/fpttouhou close closes play window")
H.eq(Play._GetPhase(), "hidden", "/fpttouhou close hides phase")
H.check(H.findMessage(env, "Play window closed; SavedVariables updated") ~= nil, "close command message")
H.check(Play.IsGCPending(), "pause close schedules GC")
H.eq(Play.GetGCState().elapsed, 0, "pause close resets GC timer")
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
H.assertSerializable(db, "DB after pause close")

-- No GC before the delay; pools stay alive; after delay GC runs and the
-- paused close save/menu still reopen cleanly.
env.step(0.1); env.step(0.1)
H.eq(Play.GetGCState().runs, 2, "no GC before delay on pause close")
H.eq(Play._GetTexturePools(), poolsBeforePauseClose, "pause close keeps same pools before delay")
H.eq(Play._GetGCState().livePools, livePausePools, "live pools unchanged before pause GC delay")
env.step(0.31)
local gPause = Play.GetGCState()
H.eq(gPause.runs, 3, "pause close GC ran after delay")
H.eq(gPause.pending, false, "pause close GC clears pending")
H.eq(gPause.livePools, 0, "pause close GC drained pools")
H.eq(gPause.liveTextures, 0, "pause close GC drained textures")
H.eq(gPause.warmTextures, 0, "pause close GC drained warm textures")
H.check(gPause.last.spriteFiles > 0, "pause close GC freed sprite cache files")
H.check(gPause.last.bgJobs > 0, "pause close GC freed bg job tables")
H.check(gPause.last.hudKeys > 0, "pause close GC freed HUD cache")
H.check(Play.Open(), "reopen after pause-close GC")
H.eq(Play._GetPhase(), "menu", "menu after pause-close GC")
H.eq(Play.GetGCState().runs, 3, "reopen after pause GC runs no extra GC")
H.eq(Play._GetTexturePools() ~= poolsBeforePauseClose, true, "pause reopen after GC rebuilds pools")
H.check(poolStats() > 0, "pools rebuilt after pause-close GC")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1  -  Normal  -  ReimuA", "menu shows paused save")
H.contains(Play._GetOverlayDesc(), "Tick " .. tostring(pausedTick), "menu shows paused tick")
H.check(Play._GetButtons().continue:IsShown(), "Resume Run shown after pause-close GC")
H.assertSerializable(db, "DB after pause reopen")

-- ------------------------------------------------------ practice close path
-- Start a fresh campaign checkpoint marker, then confirm a practice close
-- does not overwrite or clear it.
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
H.check(Play.IsGCPending(), "practice close schedules GC")
H.eq(db.play.save.tick, campaignBefore.tick, "practice close preserves campaign save tick")
H.eq(db.play.save.score, campaignBefore.score, "practice close preserves campaign save score")
H.eq(db.play.save.reason, campaignBefore.reason, "practice close preserves campaign save reason")
H.assertSerializable(db, "DB after practice close")
H.check(Play.Open(), "reopen after practice close")
H.eq(Play._GetPhase(), "menu", "menu after practice close reopen")
Settings.SetPractice(false)
Play.RefreshMenu()
H.assertSerializable(db, "DB after disabling practice")

-- Immediate GC (delay 0) triggers synchronously on close.
env.command("/fpttouhou gc 0")
H.check(H.findMessage(env, "GC delay set to 0s") ~= nil, "set immediate GC delay")
H.assertSerializable(db, "DB after gc 0")
local runsBeforeZero = Play.GetGCState().runs
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "close with zero delay")
H.eq(Play.GetGCState().pending, false, "zero delay runs GC immediately")
H.eq(Play.GetGCState().runs, runsBeforeZero + 1, "zero-delay GC increment")
H.eq(Play.GetGCState().livePools, 0, "zero-delay GC drained pools")
H.eq(Play.GetGCState().liveTextures, 0, "zero-delay GC drained textures")

-- Explicit /fpttouhou gc now drains before the delay.
env.command("/fpttouhou gc 5")
H.check(Play.Open(), "reopen before gc now test")
H.check(Play.IsShown(), "window open before gc now")
Play._GetButtons().closeFooter:Click()
H.check(Play.IsGCPending(), "close with 5s delay pending")
local runsBeforeNow = Play.GetGCState().runs
env.command("/fpttouhou gc now")
H.check(H.findMessage(env, "Closed-window GC ran") ~= nil, "gc now command ran")
H.eq(Play.GetGCState().runs, runsBeforeNow + 1, "gc now increments runs")
H.eq(Play.GetGCState().pending, false, "gc now clears pending")
H.eq(Play.GetGCState().livePools, 0, "gc now drained pools")
H.eq(Play.GetGCState().liveTextures, 0, "gc now drained textures")
env.command("/fpttouhou gc status")
H.check(H.findMessage(env, "freedPools=") ~= nil, "gc status after gc now")

-- Reopen after gc now still rebuilds and renders (menu + saved run intact).
H.check(Play.Open(), "reopen after gc now")
H.eq(Play._GetPhase(), "menu", "menu after gc now")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1  -  Normal  -  ReimuA", "menu saved run survives gc now")
H.check(poolStats() > 0, "pools rebuilt after gc now")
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
	H.eq(env3.T.Play.GetGCDelay(), 60, "invalid gcDelay resets to default 60")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "sanitized gcDelay DB plain")
	local env4 = H.boot({
		dataPack = false, apiCostMs = 0.00005,
		seed = { play = { gcDelay = 999999 } },
	})
	H.eq(env4.T.Play.GetGCDelay(), 60, "over-max gcDelay resets to default 60")
end

H.finish("close_gc")
