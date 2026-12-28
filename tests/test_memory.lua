-- 0.50.0 real-client memory bug slice: offline memory/footprint checks.
-- Uses collectgarbage("count") with LuaJIT JIT disabled (WoW runs plain Lua
-- 5.1), live frame/region counts and the pool/cache census to assert that:
--   * opening the menu allocates no prewarmed texture pools (warm sheets only),
--   * gameplay grows pools lazily within caps and prunes consumed visual logs,
--   * closing releases every pool/warm/cache/stage reference immediately,
--     forces a Lua GC pass and returns to the small closed-window baseline,
--   * reopening rebuilds identical menu state and keeps metrics repeatable.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: memory (skipped: local data pack not generated)")
	return
end
probe:close()
if jit then jit.off() end

local function collectKB()
	collectgarbage("collect")
	return collectgarbage("count")
end

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
H.eq(T.VERSION, "0.100.0", "addon version")
H.eq(Play.DEFAULT_GC_DELAY, 0, "close release immediate by default")
H.eq(T.Settings.DEFAULT_GC_DELAY, 0, "settings default delay 0")

local caps, defaultCap = Play._GetPoolCaps()
H.eq(caps["bg:bg_objects"], 256, "bg pool cap")
H.eq(caps["bullet:bullets"], 1536, "bullet pool cap covers items + lasers + all bullets")
H.eq(caps["entity:player"], 192, "player pool cap covers player + options + all bullets")
H.eq(caps["bg:fogSolid"], 256, "fog pool cap")
H.eq(defaultCap, 128, "default pool cap")

-- Capture the closed-window baseline first (Play auto-opened the menu at boot).
Play.Close()
local baseKB = collectKB()
local base = Play._GetMemStats(false)
local baseFrames = base.liveFrames
local baseRegions = base.liveRegions
local baseMockTextures = #M.Textures()
H.check(baseKB > 1000, "baseline Lua KB measured")
H.check(baseRegions > 0, "persistent UI regions counted in baseline")
H.eq(base.livePools, 0, "baseline no live pools")
H.eq(base.liveTextures, 0, "baseline no live pooled textures")
H.eq(base.warmTextures, 0, "baseline no warm textures")
H.check(base.baselineKB > 0, "baselineKB recorded")
H.eq(base.simLoaded, false, "baseline sim released")
H.eq(base.stageLoaded, false, "baseline stage released")
H.eq(base.anmLoaded, false, "baseline ANM released")

-- ---- menu open: no pool prewarm (old 0.48 allocated 1,105 texture regions)
H.check(Play.Open(), "open menu")
local openMenuKB = collectKB()
local openMenu = Play._GetMemStats(false)
H.eq(openMenu.livePools, 0, "menu open prewarms no pools")
H.eq(openMenu.liveTextures, 0, "menu open prewarms no pooled textures")
H.check(openMenu.warmTextures > 0, "menu open warms active-stage sheet textures")
H.check(openMenu.warmTextures <= 24, "warm sheet textures bounded, got " .. tostring(openMenu.warmTextures))
H.check(openMenu.liveFrames <= baseFrames + 2, "menu adds at most warm frame, got " .. tostring(openMenu.liveFrames))
H.check(openMenu.liveRegions <= baseRegions + 32, "menu regions only warm sheet textures, got " .. tostring(openMenu.liveRegions))
H.check(#M.Textures() <= baseMockTextures + 32, "mock textures only warm sheets on menu")
H.check(openMenuKB <= baseKB + 400, "menu retained Lua memory small, delta " .. string.format("%.0f", openMenuKB - baseKB))
local menuBefore = {
	title = Play._GetOverlayTitle(), desc = Play._GetOverlayDesc(),
	status = Play._GetStatusText(), stage = Play._GetStageLabel(),
	shot = Play._GetShotLabel(), diff = Play._GetDifficultyLabel(),
}

-- ---- lazy gameplay: pool growth follows visible draws and respects caps
Play.SetStage(1)
Play.SetDifficulty("Normal")
Play.SetShotName("ReimuA")
T.Settings.SetPractice(true)
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice Stage 1 playing")
local sim, combat = Play._GetSim(), Play._GetCombat()
combat.godMode = true
sim.autoAdvanceDialogue = true
local frame = Play._GetFrame()
env.keyDown(frame, "Z")
for _ = 1, 1200 do env.step(1 / 60) end
env.keyUp(frame, "Z")
combat:spawnItem(100, 120, 0, 0)
combat:spawnItem(140, 160, 2, 0)
combat:spawnItem(180, 200, 5, 0)
Play.Render()
Play.Render()
local playKB = collectKB()
local play = Play._GetMemStats(false)
H.check(play.livePools > 0, "gameplay lazily created pools")
H.check(play.liveTextures > 0, "gameplay lazily created pooled textures")
H.check(play.liveTextures < 900, "gameplay pooled texture count bounded (<900), got " .. tostring(play.liveTextures))
H.check(play.liveTextures < 1105, "far below the old 1,105-texture prewarm")
H.check(play.bgJobs > 0, "bg job pool populated")
H.check(play.spriteFiles > 0, "sprite cache populated")
local pools = Play._GetTexturePools()
for key, pool in pairs(pools) do
	local cap = caps[key] or defaultCap
	H.check(#pool.items <= cap, "pool " .. tostring(key) .. " within cap " .. tostring(cap))
end
H.check(pools["bg:bg_objects"] ~= nil and #pools["bg:bg_objects"].items <= 256,
	"background pool bounded")
H.check(pools["bullet:bullets"] ~= nil, "bullet pool lazily present")
H.check(playKB > baseKB + 500, "gameplay retained Lua memory increased")
H.check(playKB < baseKB + 12000, "gameplay peak Lua memory bounded, delta " .. string.format("%.0f", playKB - baseKB))

-- Consumed visual event logs are pruned so long runs do not grow forever.
H.check(#sim.sfx <= 150, "sfx log pruned, got " .. tostring(#sim.sfx))
H.check(#sim.particles <= 150, "particle log pruned, got " .. tostring(#sim.particles))
H.check(#sim.anms <= 150, "anm log pruned, got " .. tostring(#sim.anms))
H.check(#combat.collisionCues <= 150, "collision cue log pruned, got " .. tostring(#combat.collisionCues))

-- perf / mem command expose client-verifiable fields.
local perfMsg = Play.GetPerfSummary()
H.contains(perfMsg, "liveFrames=", "perf summary exposes liveFrames")
H.contains(perfMsg, "liveTextures=", "perf summary exposes liveTextures")
H.contains(perfMsg, "luaKB=", "perf summary exposes luaKB")
H.contains(perfMsg, "baselineKB=", "perf summary exposes baselineKB")
env.command("/fpttouhou mem")
local memMsg = H.findMessage(env, "Mem: luaKB=")
H.check(memMsg ~= nil, "/fpttouhou mem prints summary")
H.contains(memMsg, "liveFrames=", "mem summary liveFrames")
H.contains(memMsg, "liveRegions=", "mem summary liveRegions")
H.contains(memMsg, "liveTextures=", "mem summary liveTextures")
H.contains(memMsg, "warmTextures=", "mem summary warmTextures")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB plain during memory test")

-- Drop the test script's own references to the live simulation before
-- measuring the closed-window Lua heap.
sim, combat, frame, pools = nil, nil, nil, nil
collectgarbage("collect")

-- ---- close: immediate release + forced GC returns to the small baseline
local runsBefore = Play.GetGCState().runs
Play._GetButtons().closeFooter:Click()
H.check(not Play.IsShown(), "close hides window")
H.eq(Play.GetGCState().runs, runsBefore + 1, "core release + GC ran on close")
local closedNowKB = collectgarbage("count")
local closedKB = collectKB()
local closed = Play._GetMemStats(false)
H.check(closedKB <= closedNowKB + 64, "close already forced a GC pass (no extra drop)")
H.check(closedKB < playKB - 1000, string.format("close reclaimed significant Lua memory: %.0f -> %.0f KB", playKB, closedKB))
H.check(closedKB <= baseKB + 800, string.format("closed footprint near baseline: %.0f vs %.0f KB", closedKB, baseKB))
H.eq(closed.livePools, 0, "closed no pools")
H.eq(closed.liveTextures, 0, "closed no pooled textures")
H.eq(closed.warmTextures, 0, "closed no warm textures")
H.eq(closed.bgJobs, 0, "closed no bg jobs")
H.eq(closed.spriteFiles, 0, "closed no sprite cache files")
H.eq(closed.sheetEntries, 0, "closed no sheet cache entries")
H.eq(closed.hudKeys, 0, "closed no HUD cache keys")
H.eq(closed.footerKeys, 0, "closed no footer cache keys")
H.eq(closed.liveFrames, baseFrames, "closed frame count back to baseline")
H.eq(closed.liveRegions, baseRegions, "closed region count back to baseline")
H.eq(#M.Textures(), baseMockTextures, "closed mock texture count back to baseline")
H.eq(closed.simLoaded, false, "closed sim dropped")
H.eq(closed.stageLoaded, false, "closed stage dropped")
H.eq(closed.anmLoaded, false, "closed ANM dropped")
H.check(closed.baselineKB > 0, "closed baseline recorded")
H.eq(Play.GetGCState().pending, false, "no pending idle timer by default")
H.check(Play.GetGCState().freedTextures >= play.liveTextures, "freed counter reports pooled textures")

-- Reopen menu matches the pre-close menu state and rebuilds small.
T.Settings.SetPractice(false)
H.check(Play.Open(), "reopen menu after memory close")
H.eq(Play._GetPhase(), "menu", "reopened menu phase")
H.eq(Play._GetOverlayTitle(), menuBefore.title, "menu title identical")
H.eq(Play._GetOverlayDesc(), menuBefore.desc, "menu desc identical")
H.eq(Play._GetStageLabel(), menuBefore.stage, "menu stage label identical")
H.eq(Play._GetShotLabel(), menuBefore.shot, "menu shot label identical")
H.eq(Play._GetDifficultyLabel(), menuBefore.diff, "menu difficulty label identical")
H.eq(Play._GetMemStats(false).livePools, 0, "reopen menu still no prewarm")
H.check(Play._GetMemStats(false).warmTextures > 0, "reopen menu rebuilds warm sheets")
Play.RefreshMenu()

-- ---- pool cap enforcement: 1800 forced active bullets stop at cap 1536
Play.SetStage(1)
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "campaign Stage 1 playing for cap check")
local combat2 = Play._GetCombat()
local bullets = combat2.enemyBullets
for i = 1, #bullets do
	if bullets[i] then bullets[i].active = false end
end
for i = 1, 1800 do
	local b = bullets[i]
	if not b then b = {}; bullets[i] = b end
	b.active = true; b.state = 1; b.sprite = 0
	b.x = 10 + (i % 100); b.y = 10 + (i % 50)
	b.angle = 0; b.age = 10; b.spriteOffset = 0; b.color = 0
end
Play._GetPerfMetrics().poolCapped = 0
Play.Render()
local bulletPool = Play._GetTexturePools()["bullet:bullets"]
H.check(bulletPool ~= nil, "bullet pool exists for cap check")
H.eq(#bulletPool.items, 1536, "bullet pool capped at 1536")
H.check(Play._GetPerfMetrics().poolCapped > 0, "poolCapped counter reports skipped over-cap draws")
H.check((Play._GetRenderStats().poolCapped or 0) > 0, "per-frame poolCapped stat reports skipped draws")
H.contains(Play.GetPerfSummary(), "poolCapped=", "perf summary exposes poolCapped")
Play.Close()
H.eq(Play._GetMemStats(true).livePools, 0, "cap-check close releases pools")
H.eq(Play._GetMemStats(true).liveTextures, 0, "cap-check close releases pooled textures")

H.finish("memory")
