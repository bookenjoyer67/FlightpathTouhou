-- 0.24.0 real-client fixes: stage sheet preloading + pool rebinding across
-- stages, enemy ANM file/pose/auto-rotate sprite correctness, bullet
-- spriteOffset rendering and player sprite tracking across ticks (including
-- during the frozen-timeline boss wait).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: play_fixes (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play = env.M, env.T, env.T.Play
local Anm = T.Anm
H.eq(T.VERSION, "0.100.0", "addon version")

local function sheetList(stageId)
	local pack = T.Stage1.LoadPack()
	local list = {}
	for key, sh in pairs(pack.stages[stageId].sheets) do
		list[#list + 1] = { key = key, path = sh.path }
	end
	table.sort(list, function(a, b) return a.key < b.key end)
	return pack, list
end

-- 1. All active-stage sheets are warmed while the menu is shown, but
-- texture pools are created lazily by the draw path (no menu prewarm).
local pack, sheets1 = sheetList(1)
H.eq(Play._GetPhase(), "menu", "play window opens at menu")
local warm = Play._GetWarmTextures()
for _, sh in ipairs(sheets1) do
	local tex = warm[sh.path]
	H.check(tex ~= nil, "stage 1 sheet warmed before gameplay: " .. sh.key)
	H.eq(tex.path, sh.path, "warm texture path " .. sh.key)
	H.check(tex.visible, "warm texture is shown so WoW loads it: " .. sh.key)
end
H.eq(Play._GetPreloadStats().stage, 1, "preload stats stage")
H.eq(Play._GetPreloadStats().sheets, #sheets1, "preload stats sheet count")
local pools = Play._GetTexturePools()
H.eq(next(pools), nil, "no texture pools prewarmed on menu open")
H.eq(Play._GetGCState().liveTextures, 0, "no pooled texture regions allocated on menu open")

-- 2. Start Stage 1: the player texture anchor follows the logical player
-- position on every movement tick.
local buttons = Play._GetButtons()
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "stage 1 playing")
local frame = Play._GetFrame()
local sim = Play._GetSim()
local combat = Play._GetCombat()
combat.godMode = true
-- Skip the source spawn grace period so the test bullet is not despawned by
-- RemoveAllBullets and the player uses the normal alive sprite options.
sim.player.state = T.Combat.PLAYER_STATE_ALIVE
sim.player.stateTimer = 0
sim.player.bulletGracePeriod = 0
env.step(1 / 60)
local visual = Play._GetVisual()
pools = Play._GetTexturePools()
H.check(pools["entity:player"] ~= nil and #pools["entity:player"].items >= 1,
	"player pool created lazily on first draw")
H.contains(pools["entity:player"].path, "player.tga", "lazy player pool uses shared player path")
local ptex = pools["entity:player"].items[1]
H.check(ptex ~= nil and ptex.visible, "player texture is drawn")

local function checkPlayerAnchor(label)
	local pl = sim.player
	local vm = visual.playerVM
	local sp = vm.sprite
	local aw = math.abs(sp.w * vm.scaleX)
	local ah = math.abs(sp.h * vm.scaleY)
	local expectedX = 32 + pl.x - aw / 2
	local expectedTop = 16 + pl.y - ah / 2
	local pt = ptex.points[#ptex.points]
	H.near(pt.x, expectedX, 0.51, label .. " anchor x follows player.x")
	H.near(pt.y, -expectedTop, 0.51, label .. " anchor y follows player.y")
end
checkPlayerAnchor("idle")
local startX = sim.player.x
local anchorBefore = ptex.points[#ptex.points]
local anchorXBefore = anchorBefore.x
env.keyDown(frame, "RIGHT")
for tick = 1, 10 do
	env.step(1 / 60)
	checkPlayerAnchor("moving right tick " .. tick)
end
H.check(sim.player.x > startX + 30, "player moved right across ticks")
H.check(ptex.points[#ptex.points].x > anchorXBefore, "player texture SetPoint updated across ticks")
H.check(#ptex.points <= 1, "SetPoint replaces the anchor instead of accumulating history")
env.keyUp(frame, "RIGHT")
local xAfterRight = sim.player.x
local yBeforeUp = sim.player.y
env.keyDown(frame, "UP")
for tick = 1, 8 do
	env.step(1 / 60)
	checkPlayerAnchor("moving up tick " .. tick)
end
H.check(sim.player.y < yBeforeUp - 20, "player moved up across ticks")
env.keyUp(frame, "UP")
H.check(visual.playerDir == 0, "player direction returns to idle after movement")
env.keyDown(frame, "LEFT")
for tick = 1, 6 do
	env.step(1 / 60)
	checkPlayerAnchor("moving left tick " .. tick)
end
env.keyUp(frame, "LEFT")
H.check(sim.player.x < xAfterRight, "player moved left across ticks")
env.step(1 / 60)
checkPlayerAnchor("idle after left")
H.eq(visual.playerDir, 0, "player direction returns to idle after left movement")

-- 3. Bullet spriteOffset drives the drawn sheet cell (ECL color at spawn,
-- then EX id 0's override to 15).
local fakeOwner = { position = { x = 120, y = 100, z = 0 }, flags = {} }
sim:spawnBullets(fakeOwner, {
	position = { x = 123, y = 77, z = 0 }, sprite = 0, color = 2, aimMode = 1,
	count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
	flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
})
local testBullet
for i = 1, 640 do
	local b = combat.enemyBullets[i]
	if b and b.active and math.abs(b.x - 123) < 0.01 and math.abs(b.y - 77) < 0.01 then
		testBullet = b
		break
	end
end
H.check(testBullet ~= nil, "test bullet spawned")
H.eq(testBullet.spriteOffset, 2, "bullet initial spriteOffset inherits ECL color")

local function findBulletSpriteTex(spriteId, bx, by)
	local f = Anm.GetFile("bullets")
	local sp = f.sprites[spriteId]
	H.check(sp ~= nil, "bullet sprite " .. tostring(spriteId) .. " exists")
	local u0, v0 = sp.x / 256, sp.y / 256
	local u1, v1 = (sp.x + sp.w) / 256, (sp.y + sp.h) / 256
	local pool = Play._GetTexturePools()["bullet:bullets"]
	for _, t in ipairs(pool.items) do
		if t.visible and t.tc
			and math.abs(t.tc[1] - u0) < 0.001 and math.abs(t.tc[2] - v0) < 0.001
			and math.abs(t.tc[5] - u1) < 0.001 and math.abs(t.tc[4] - v1) < 0.001 then
			local pt = t.points[#t.points]
			if math.abs(pt.x - (32 + bx - sp.w / 2)) < 0.51
				and math.abs(pt.y - (-(16 + by - sp.h / 2))) < 0.51 then
				return t
			end
		end
	end
	return nil
end

env.step(1 / 60)
H.check(findBulletSpriteTex(16, testBullet.x, testBullet.y) ~= nil,
	"bullet color 2 draws template base 14 + 2 = sprite 16")
sim:exIns(fakeOwner, 0, { args = { 0, 0 } })
H.eq(testBullet.spriteOffset, 15, "EX 0 sets spriteOffset 15")
env.step(1 / 60)
H.check(findBulletSpriteTex(29, testBullet.x, testBullet.y) ~= nil,
	"EX 0 bullet draws base 14 + 15 = sprite 29")

-- 4. Visual clock: when the source timeline freezes during BOSS_WAIT, player
-- animation/script flips, SFX and new ANM events still run every game tick,
-- and the player anchor keeps tracking the logical position.
local frozenTime = sim.timelineTime
local fakeBoss = { _dead = false, maxLife = 100, life = 100, flags = { isSlotOccupied = true } }
sim.timeline = { { time = frozenTime, op = 12, arg = 0, args = { 0 } } }
sim.timelineIndex = 1
sim.bosses[0] = fakeBoss
sim.bossPresent = true
sim.msgActive = false
local soundsBefore = #M.music.sounds
sim:playSfx(30)
env.keyDown(frame, "RIGHT")
local seenSprites = {}
for tick = 1, 14 do
	env.step(1 / 60)
	H.eq(sim.timelineTime, frozenTime, "timelineTime frozen at BOSS_WAIT tick " .. tick)
	H.eq(visual.tick, sim.tick, "visual clock advances on game ticks during freeze " .. tick)
	checkPlayerAnchor("frozen boss wait tick " .. tick)
	seenSprites[tostring(visual.playerVM.spriteId)] = true
end
local statSprites = 0
for _ in pairs(seenSprites) do statSprites = statSprites + 1 end
H.check(statSprites >= 3, "player walk animation advances while timelineTime is frozen")
H.eq(visual.playerDir, 1, "player move script selected while timelineTime is frozen")
H.check(#M.music.sounds > soundsBefore, "SFX events play while timelineTime is frozen")
H.check(visual.playerVM.scaleX < 0, "moving-right FlipX applied while timelineTime is frozen")

local fakeEnemy = {
	position = { x = 100, y = 100, z = 0 },
	flags = { mirrored = false, rotateAnm = false, isInvisible = false },
	_dead = false, hitFlash = 0, angle = 0,
	axisSpeed = { x = 0, y = 0, z = 0 },
}
sim:setAnm(fakeEnemy, nil, 0)
env.step(1 / 60)
local frozenVM = visual.enemyVMs[fakeEnemy]
H.check(frozenVM ~= nil and frozenVM.main ~= nil, "ANM event processed during frozen timeline")
H.eq(frozenVM.main.scriptId, 0, "frozen-timeline ANM main script id")
H.eq(sim.timelineTime, frozenTime, "timelineTime still frozen after ANM event")
env.keyUp(frame, "RIGHT")

-- 5. Stage switch rebinds every pool texture to the new stage's sheets and
-- warms the new stage's sheets. Pool rebinding is spread over update ticks
-- with bounded per-frame work while the menu shows a Loading status.
H.check(Play.SetStage(6), "switch to Stage 6")
H.eq(Play._GetStageId(), 6, "active stage 6")
H.eq(Play._GetPhase(), "menu", "stage switch returns to menu")
local load6 = Play._GetStageLoadState()
H.check(load6.active, "stage switch starts incremental pool rebind")
H.check(load6.poolTotal > 0, "stage switch queued pooled texture rebinds")
H.contains(Play._GetStatusText(), "Loading Stage 6", "menu shows loading status during rebind")
local loadFrames = 0
while Play._GetStageLoadState().active and loadFrames < 60 do
	env.step(1 / 60)
	loadFrames = loadFrames + 1
	H.check(Play._GetStageLoadState().lastFrameOps <= load6.budget, "bounded stage-load work per frame")
end
H.check(not Play._GetStageLoadState().active, "stage load completes across frames")
H.check(loadFrames >= 1 and loadFrames <= 30, "stage load finishes in bounded frames (" .. loadFrames .. ")")
H.check(Play._GetStageLoadState().maxFrameOps <= load6.budget, "no frame exceeded stage-load budget")
H.check(Play._GetStageLoadState().flushOps == 0, "incremental load needed no synchronous flush")
local pack6, sheets6 = sheetList(6)
local warm6 = Play._GetWarmTextures()
for _, sh in ipairs(sheets6) do
	H.check(warm6[sh.path] ~= nil, "stage 6 sheet warmed: " .. sh.key)
end
local pools6 = Play._GetTexturePools()
local stage6SheetByKey = {}
for _, sh in ipairs(sheets6) do stage6SheetByKey[sh.key] = sh.path end
for key, pool in pairs(pools6) do
	local sheetKey = key:match("^[^:]+:(.+)$")
	if sheetKey and stage6SheetByKey[sheetKey] then
		H.eq(pool.path, stage6SheetByKey[sheetKey], "pool " .. key .. " rebound to stage 6 sheet")
		for i = 1, #pool.items do
			H.eq(pool.items[i].path, stage6SheetByKey[sheetKey], "pool item " .. key .. "[" .. i .. "] rebound")
		end
	end
end

-- 6. Stage 6 enemy script 128 lives in stg6enm.anm (not stg6enm2.anm), and
-- pose scripts / slot auto-rotate / invisibility are drawn source-exactly.
local anm6 = pack6.stages[6].anmFiles
H.eq(T.StageSim.enemyAnmFile(anm6, 128), anm6.enemies,
	"stage 6 script 128 resolves to enemies ANM file")
H.eq(T.StageSim.enemyAnmFile(anm6, 160), anm6.enemies2,
	"stage 6 script 160 resolves to enemies2 ANM file")
H.eq(T.StageSim.enemyAnmFile(pack.stages[4].anmFiles, 65), pack.stages[4].anmFiles.enemies,
	"stage 4 pose script 65 resolves to enemies ANM file")

Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "stage 6 playing")
local sim6 = Play._GetSim()
Play._GetCombat().godMode = true
env.step(1 / 60)
local visual6 = Play._GetVisual()
local e6 = {
	position = { x = 192, y = 120, z = 0 },
	flags = { mirrored = false, rotateAnm = false, isInvisible = false },
	_dead = false, hitFlash = 0, angle = 0.3,
	axisSpeed = { x = 2, y = 0, z = 0 },
}
sim6.enemies = { e6 }
local function renderOneTick()
	sim6.tick = sim6.tick + 1
	Play.Render()
end
sim6:setAnm(e6, nil, 128)
sim6:setAnm(e6, 0, 160)
renderOneTick()
local st6 = visual6.enemyVMs[e6]
H.check(st6 ~= nil and st6.main ~= nil and st6.slots[0] ~= nil, "stage 6 fake enemy VMs created")
H.eq(st6.main.fileKey, "enemies", "stage 6 script 128 main VM uses enemies file")
H.eq(st6.main.scriptId, 128, "stage 6 main script 128")
H.eq(st6.slots[0].fileKey, "enemies2", "stage 6 slot script 160 uses enemies2 file")
H.eq(st6.slots[0].scriptId, 160, "stage 6 slot script 160")
H.check(Play._GetRenderStats().enemies >= 1, "stage 6 fake enemy drawn")

-- Poses: moving right uses anmExRight (162); left -> anmExLeft (161); stopping
-- from left -> farLeft (163); moving right then stopping -> farRight (164);
-- re-issuing ANM_SET_POSES while stationary -> default (160).
e6.anmPoseDefault, e6.anmPoseNeutralFromLeft, e6.anmPoseNeutralFromRight = 160, 163, 164
e6.anmPoseLeft, e6.anmPoseRight = 161, 162
e6.anmPoseSerial = 1
e6.axisSpeed.x = 2
renderOneTick()
H.eq(st6.main.scriptId, 162, "moving-right pose uses anmExRight 162")
H.eq(st6.main.fileKey, "enemies2", "pose 162 resolves to enemies2")
e6.axisSpeed.x = -2
renderOneTick()
H.eq(st6.main.scriptId, 161, "moving-left pose uses anmExLeft 161")
e6.axisSpeed.x = 0
renderOneTick()
H.eq(st6.main.scriptId, 163, "stopping from left uses farLeft pose 163")
e6.axisSpeed.x = 2
renderOneTick()
H.eq(st6.main.scriptId, 162, "moving right again uses anmExRight 162")
e6.axisSpeed.x = 0
renderOneTick()
H.eq(st6.main.scriptId, 164, "stopping from right uses farRight pose 164")
e6.anmPoseSerial = 2
renderOneTick()
H.eq(st6.main.scriptId, 160, "re-issued ANM_SET_POSES uses default pose 160")

-- Slot autoRotate rotates with enemy angle; primary rotates only with
-- ANM_FLAG_ROTATION (flags.rotateAnm).
local epool = Play._GetTexturePools()["entity:enemies2"]
st6.slots[0].autoRotate = 1
e6.flags.rotateAnm = false
e6.angle = 0.3
renderOneTick()
H.near(epool.items[1].rotation or 0, 0.3, 0.001, "autoRotate slot rotates by enemy angle")
H.near(epool.items[2].rotation or 0, 0, 0.001, "primary does not rotate without ANM_FLAG_ROTATION")
e6.flags.rotateAnm = true
e6.angle = 0.25
renderOneTick()
H.near(epool.items[2].rotation or 0, 0.25, 0.001, "primary rotates with ANM_FLAG_ROTATION")

-- Invisible enemies are not drawn.
e6.flags.isInvisible = true
renderOneTick()
H.eq(Play._GetRenderStats().enemies, 0, "invisible enemy skipped")
e6.flags.isInvisible = false

Play.Close()
H.eq(Play._GetPhase(), "hidden", "play window closes")
H.finish("play_fixes")
