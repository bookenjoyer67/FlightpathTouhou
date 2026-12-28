-- 0.44.0 Stage 7 / Extra asset + ANM resolution audit regression test.
-- Covers the verified Stage 7 pack sheet/ANM mapping, face12b/face10b shared
-- alpha masks, every Stage 7 enemy/boss ANM script and sheet path, slots,
-- pose scripts, bat transformation, bg objects, eff04/eff07 spellcard clouds,
-- face sprite offsets A/B/C + face12c reload and Marisa msg script IDs.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage7_assets (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play = env.M, env.T, env.T.Play
local Anm, Sim, Ecl = T.Anm, T.StageSim, T.Ecl
H.eq(T.VERSION, "0.100.0", "addon version")
Play.SetExtraUnlocked(true)

local pack = T.Stage1.LoadPack()
local s7 = pack.stages[7]
H.eq(pack.packVersion, "0.8.4", "pack version 0.8.4")
H.check(s7 ~= nil, "Stage 7 present in pack")

local function sortedKeys(t)
	local out = {}
	for k in pairs(t) do out[#out + 1] = k end
	table.sort(out)
	return out
end

local function listContains(list, value)
	for i = 1, #list do if list[i] == value then return true end end
	return false
end

-- 1. Stage 7 pack asset mapping matches the verified source files.
H.eq(s7.anmFiles.enemies.source, "stg7enm.anm", "Stage 7 enemies ANM source")
H.eq(s7.anmFiles.enemies2.source, "stg7enm2.anm", "Stage 7 enemies2 ANM source")
H.eq(s7.anmFiles.bg_objects.source, "stg7bg.anm", "Stage 7 bg_objects ANM source")
H.eq(s7.anmFiles.effects.source, "eff04.anm", "Stage 7 effects ANM source eff04")
H.eq(s7.anmFiles.effects_alt.source, "eff07.anm", "Stage 7 effects_alt ANM source eff07")
H.eq(s7.anmFiles.face_stage_a.source, "face08a.anm", "Stage 7 face A source face08a")
H.eq(s7.anmFiles.face_stage_b.source, "face12a.anm", "Stage 7 face B source face12a")
H.eq(s7.anmFiles.face_stage_c.source, "face12b.anm", "Stage 7 face C source face12b")
H.eq(s7.anmFiles.face_stage_alt_a.source, "face12c.anm", "Stage 7 alt face A source face12c")
H.check(s7.sheets.enemies.path:find("stage7_enemies.tga", 1, true) ~= nil, "Stage 7 enemies sheet path")
H.check(s7.sheets.enemies2.path:find("stage7_enemies2.tga", 1, true) ~= nil, "Stage 7 enemies2 sheet path")
H.check(s7.sheets.bg_objects.path:find("stage7_bg_objects.tga", 1, true) ~= nil, "Stage 7 bg sheet path")
H.check(s7.sheets.fx_cloud.path:find("stage7_fx_cloud.tga", 1, true) ~= nil, "Stage 7 eff04 cloud sheet path")
H.check(s7.sheets.fx_cloud_alt.path:find("stage7_fx_cloud_alt.tga", 1, true) ~= nil, "Stage 7 eff07 alt cloud sheet path")
H.check(s7.sheets.face_stage_a.path:find("stage7_face_stage_a.tga", 1, true) ~= nil, "Stage 7 face A sheet path")
H.check(s7.sheets.face_stage_b.path:find("stage7_face_stage_b.tga", 1, true) ~= nil, "Stage 7 face B sheet path")
H.check(s7.sheets.face_stage_c.path:find("stage7_face_stage_c.tga", 1, true) ~= nil, "Stage 7 face C sheet path")
H.check(s7.sheets.face_stage_alt_a.path:find("stage7_face_stage_alt_a.tga", 1, true) ~= nil, "Stage 7 face12c sheet path")
-- Every Stage 7 own sheet must be the stage7_* TGA (never a Stage 6 sheet).
for _, key in ipairs({ "enemies", "enemies2", "bg_objects", "fx_cloud", "fx_cloud_alt",
	"face_stage_a", "face_stage_b", "face_stage_c", "face_stage_alt_a" }) do
	local sh = s7.sheets[key]
	H.check(sh and sh.path:find("stage7_", 1, true) ~= nil, "Stage 7 own sheet is stage7_*: " .. key)
	H.check(sh.path:find("stage6_", 1, true) == nil, "Stage 7 sheet does not reuse Stage 6 path: " .. key)
end
H.eq(s7.sheets.fx_cloud.width, 512, "Stage 7 eff04 padded sheet width 512")
H.eq(s7.sheets.fx_cloud.height, 512, "Stage 7 eff04 padded sheet height 512")
H.eq(s7.anmFiles.effects.width, 512, "Stage 7 eff04 ANM width aligned to padded sheet")
H.eq(s7.anmFiles.effects.height, 512, "Stage 7 eff04 ANM height aligned to padded sheet")
H.eq(s7.sheets.fx_cloud_alt.width, 256, "Stage 7 eff07 sheet width 256")
H.eq(s7.sheets.fx_cloud_alt.height, 256, "Stage 7 eff07 sheet height 256")

-- Source script/sprite tables.
local enemyScripts = sortedKeys(s7.anmFiles.enemies.scripts)
local enemy2Scripts = sortedKeys(s7.anmFiles.enemies2.scripts)
for i = 0, 18 do H.check(listContains(enemyScripts, i), "enemies has script " .. i) end
for i = 64, 70 do H.check(listContains(enemyScripts, i), "enemies has pose script " .. i) end
for i = 160, 165 do H.check(listContains(enemy2Scripts, i), "enemies2 has script " .. i) end
for _, sid in ipairs(enemy2Scripts) do
	local sp = s7.anmFiles.enemies2.sprites[sid]
	H.check(sp ~= nil, "enemies2 script " .. sid .. " has matching sprite " .. sid)
end
H.eq(s7.anmFiles.enemies.sprites[37].w, 32, "Stage 7 Flandre boss sprite 37 width")
H.eq(s7.anmFiles.enemies.sprites[37].h, 48, "Stage 7 Flandre boss sprite 37 height")
H.eq(s7.anmFiles.enemies.sprites[46].w, 64, "Stage 7 boss sprite 46 width")
H.eq(s7.anmFiles.enemies.sprites[46].h, 64, "Stage 7 boss sprite 46 height")
H.eq(s7.anmFiles.enemies2.sprites[160].w, 64, "Stage 7 boss2 sprite 160 width")
H.eq(s7.anmFiles.enemies2.sprites[160].h, 80, "Stage 7 boss2 sprite 160 height")
H.eq(s7.anmFiles.enemies2.sprites[168].w, 64, "Stage 7 bat sprite 168 width")
H.eq(s7.anmFiles.enemies2.sprites[168].h, 32, "Stage 7 bat sprite 168 height")
H.eq(s7.anmFiles.enemies2.scripts[165][1].a[1], 168, "bat end script 165 selects sprite 168")

-- Every sprite referenced by every Stage 7 enemy/boss script exists in the
-- same ANM file.
for _, fileKey in ipairs({ "enemies", "enemies2" }) do
	local f = s7.anmFiles[fileKey]
	for _, sid in ipairs(sortedKeys(f.scripts)) do
		for _, ins in ipairs(f.scripts[sid]) do
			if ins.o == 1 then
				H.check(f.sprites[ins.a[1]] ~= nil,
					fileKey .. " script " .. sid .. " sprite " .. tostring(ins.a[1]) .. " resolves")
			elseif ins.o == 16 then
				H.check(f.sprites[ins.a[1]] ~= nil,
					fileKey .. " script " .. sid .. " random sprite base exists")
			end
		end
	end
end

-- 2. BG objects pack mapping (stg7bg: scripts 0..3, sprites 0..2, sides
-- rotated +/-90 degrees).
local bgf = s7.anmFiles.bg_objects
H.eq(bgf.scripts[0][1].a[1], 0, "bg script 0 sprite 0")
H.eq(bgf.scripts[1][1].a[1], 1, "bg script 1 sprite 1")
H.eq(bgf.scripts[2][1].a[1], 2, "bg script 2 sprite 2")
H.eq(bgf.scripts[3][1].a[1], 2, "bg script 3 sprite 2")
H.near(bgf.scripts[2][2].a[3], -1.5707963705063, 1e-5, "bg script 2 left pillar rotation")
H.near(bgf.scripts[3][2].a[3], 1.5707963705063, 1e-5, "bg script 3 right pillar rotation")

-- 3. Shared alpha masks: face12b.anm references face12a_a.png and
-- face10b.anm references face10a_a.png in the source ANM headers, so their
-- imported TGA alpha must match the shared masks instead of being opaque.
H.eq(s7.sheets.face_stage_c.mask, "face12a_a.png", "Stage 7 face12b uses face12a_a alpha mask")
H.eq(pack.stages[6].sheets.face_stage_c.mask, "face10a_a.png", "Stage 6 face10b uses face10a_a alpha mask")
local function readAlpha(fileName)
	local f = assert(io.open(H.DATA_DIR .. "/tex/" .. fileName, "rb"), "missing " .. fileName)
	local data = f:read("*a")
	f:close()
	local w = string.byte(data, 13) + string.byte(data, 14) * 256
	local h = string.byte(data, 15) + string.byte(data, 16) * 256
	H.eq(w, 256, fileName .. " width 256")
	H.eq(h, 256, fileName .. " height 256")
	local alpha = {}
	local transparent, opaque = 0, 0
	for i = 0, w * h - 1 do
		local a = string.byte(data, 19 + i * 4 + 3)
		alpha[i] = a
		if a < 128 then transparent = transparent + 1 elseif a > 200 then opaque = opaque + 1 end
	end
	return alpha, transparent, opaque
end
local a7c, tr7c, op7c = readAlpha("stage7_face_stage_c.tga")
local a7b = readAlpha("stage7_face_stage_b.tga")
H.check(tr7c > 20000 and op7c > 5000, "Stage 7 face_stage_c has transparent background + portrait pixels")
local same7 = true
for i = 0, 256 * 256 - 1 do if a7c[i] ~= a7b[i] then same7 = false; break end end
H.check(same7, "Stage 7 face_stage_c alpha equals face_stage_b (face12a_a.png mask)")
local a6c, tr6c, op6c = readAlpha("stage6_face_stage_c.tga")
local a6b = readAlpha("stage6_face_stage_b.tga")
H.check(tr6c > 20000 and op6c > 5000, "Stage 6 face_stage_c has transparent background + portrait pixels")
local same6 = true
for i = 0, 256 * 256 - 1 do if a6c[i] ~= a6b[i] then same6 = false; break end end
H.check(same6, "Stage 6 face_stage_c alpha equals face_stage_b (face10a_a.png mask)")

-- 4. Sim/Anm file resolution for every Stage 7 script (enemies vs enemies2).
for _, sid in ipairs(enemyScripts) do
	H.eq(Sim.enemyAnmFile(s7.anmFiles, sid), s7.anmFiles.enemies,
		"enemyAnmFile Stage 7 enemies script " .. sid)
end
for _, sid in ipairs(enemy2Scripts) do
	H.eq(Sim.enemyAnmFile(s7.anmFiles, sid), s7.anmFiles.enemies2,
		"enemyAnmFile Stage 7 enemies2 script " .. sid)
end
H.eq(Sim.enemyAnmFile(s7.anmFiles, 999), nil, "enemyAnmFile unknown script -> nil")
H.eq(Sim.enemyAnmFile(s7.anmFiles, 128), nil, "Stage 7 has no Stage 6 script 128")

-- 5. Play-window mock render resolution: every Stage 7 enemy/boss script
-- draws its first sprite from the correct Stage 7 sheet texture, slots and
-- pose scripts resolve to the right file, and the bat transformation swaps
-- to enemies2 script 165 -> 160/pose 161.
Play.Close()
H.check(Play.SetStage(7), "SetStage(7)")
H.check(Play.Open(), "Play.Open Stage 7")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 7 playing")
local psim = Play._GetSim()
local pcombat = Play._GetCombat()
pcombat.godMode = true
env.step(1 / 60)
local vis = Play._GetVisual()
H.check(vis ~= nil, "Stage 7 visual created")

local function makeEnemy(x, y)
	return {
		position = { x = x or 192, y = y or 140, z = 0 },
		flags = {
			mirrored = false, rotateAnm = false, isInvisible = false, isInteractable = true,
			isSlotOccupied = true,
		},
		_dead = false, hitFlash = 0, angle = 0.0, life = 100,
		axisSpeed = { x = 0, y = 0, z = 0 },
		anmPoseDefault = -1, anmPoseNeutralFromLeft = -1, anmPoseNeutralFromRight = -1,
		anmPoseLeft = -1, anmPoseRight = -1, anmPoseCurrent = 0, anmPoseSerial = 0,
	}
end

local function firstSprite(file, script)
	for _, ins in ipairs(file.scripts[script]) do
		if ins.o == 1 then return ins.a[1] end
	end
	return nil
end

local function renderTick()
	psim.tick = psim.tick + 1
	Play.Render()
end

local savedEnemies = psim.enemies
local savedBosses = psim.bosses
for _, fileKey in ipairs({ "enemies", "enemies2" }) do
	local f = s7.anmFiles[fileKey]
	for _, sid in ipairs(sortedKeys(f.scripts)) do
		local e = makeEnemy(40 + (sid % 17) * 8, 96)
		psim.enemies = { e }
		psim:setAnm(e, nil, sid)
		renderTick()
		local st = vis.enemyVMs[e]
		H.check(st ~= nil and st.main ~= nil, fileKey .. " script " .. sid .. " VM created")
		H.eq(st.main.fileKey, fileKey, fileKey .. " script " .. sid .. " fileKey")
		H.eq(st.main.scriptId, sid, fileKey .. " script " .. sid .. " scriptId")
		H.eq(st.main.spriteSheet, fileKey, fileKey .. " script " .. sid .. " sheet")
		local expected = firstSprite(f, sid)
		H.eq(st.main.spriteId, expected, fileKey .. " script " .. sid .. " initial sprite")
		H.check(Play._GetRenderStats().enemies >= 1, fileKey .. " script " .. sid .. " drawn")
		local pool = Play._GetTexturePools()["entity:" .. fileKey]
		H.check(pool ~= nil, "entity pool exists for " .. fileKey)
		H.check(pool.path:find("stage7_" .. fileKey .. ".tga", 1, true) ~= nil,
			"entity pool path is stage7_" .. fileKey .. ".tga")
		local sp = s7.anmFiles.enemies.sprites
		if fileKey == "enemies2" then sp = s7.anmFiles.enemies2.sprites end
		H.check(sp[st.main.spriteId] ~= nil, fileKey .. " script " .. sid .. " sprite exists in pack")
	end
end

-- Slots 16/17/18 live in enemies (sprites 46) while boss/pose scripts 160..165
-- live in enemies2.
do
	local e = makeEnemy(120, 120)
	psim.enemies = { e }
	psim:setAnm(e, nil, 16)
	for slot = 16, 18 do psim:setAnm(e, slot, slot) end
	renderTick()
	local st = vis.enemyVMs[e]
	H.eq(st.main.fileKey, "enemies", "Stage 7 main script 16 uses enemies")
	for slot = 16, 18 do
		H.check(st.slots[slot] ~= nil, "Stage 7 slot " .. slot .. " VM created")
		H.eq(st.slots[slot].fileKey, "enemies", "Stage 7 slot " .. slot .. " uses enemies")
		H.eq(st.slots[slot].spriteSheet, "enemies", "Stage 7 slot " .. slot .. " sheet enemies")
		H.eq(st.slots[slot].spriteId, 46, "Stage 7 slot " .. slot .. " sprite 46")
	end
end

-- Pose scripts: midboss poses 160..164 (enemies2) and Flandre poses
-- 65/69/70/67/68 (enemies) switch primaryVm to the right file/sheet.
do
	local e = makeEnemy(192, 100)
	e.anmPoseDefault, e.anmPoseNeutralFromLeft, e.anmPoseNeutralFromRight = 160, 163, 164
	e.anmPoseLeft, e.anmPoseRight = 161, 162
	e.anmPoseSerial = 1
	e.axisSpeed.x = 2
	psim.enemies = { e }
	psim:setAnm(e, nil, 160)
	renderTick()
	local st = vis.enemyVMs[e]
	H.eq(st.main.fileKey, "enemies2", "Stage 7 pose 162 resolves to enemies2")
	H.eq(st.main.scriptId, 162, "Stage 7 moving-right pose script 162")
	H.eq(st.main.spriteSheet, "enemies2", "Stage 7 pose 162 uses stage7 enemies2 sheet")
	e.axisSpeed.x = -2
	renderTick()
	H.eq(st.main.scriptId, 161, "Stage 7 moving-left pose script 161")
	e.axisSpeed.x = 0
	renderTick()
	H.eq(st.main.scriptId, 163, "Stage 7 neutral-from-left pose script 163")
	e.anmPoseSerial = 2
	renderTick()
	H.eq(st.main.scriptId, 160, "Stage 7 re-posed default script 160")

	local e2 = makeEnemy(192, 100)
	e2.anmPoseDefault, e2.anmPoseNeutralFromLeft, e2.anmPoseNeutralFromRight = 65, 69, 70
	e2.anmPoseLeft, e2.anmPoseRight = 67, 68
	e2.anmPoseSerial = 1
	e2.axisSpeed.x = 2
	psim:setAnm(e2, nil, 65)
	renderTick()
	local st2 = vis.enemyVMs[e2]
	H.eq(st2.main.fileKey, "enemies", "Stage 7 Flandre pose 68 resolves to enemies")
	H.eq(st2.main.scriptId, 68, "Stage 7 Flandre moving-right pose script 68")
	H.eq(st2.main.spriteSheet, "enemies", "Stage 7 Flandre pose uses stage7 enemies sheet")
	local pool = Play._GetTexturePools()["entity:enemies"]
	H.check(pool.path:find("stage7_enemies.tga", 1, true) ~= nil, "Stage 7 enemies pool texture path")
end

-- Bat transformation EX id 10 in Stage 7: bomb switches main to enemies2
-- script 165 (sprite 168..171) then restores 160 + pose 161 after 60 ticks.
do
	local e = makeEnemy(192, 100)
	e.maxLife = 100
	e.currentContext = Ecl.NewContext(0, 0, 0)
	e.anmPoseDefault, e.anmPoseNeutralFromLeft, e.anmPoseNeutralFromRight = 160, 163, 164
	e.anmPoseLeft, e.anmPoseRight = 161, 162
	e.anmPoseSerial = 1
	psim.enemies = { e }
	psim:setAnm(e, nil, 160)
	renderTick()
	pcombat.bomb.active = true
	psim:exInsStage6XFunc10(e)
	H.eq(e.anmPoseLeft, -1, "Stage 7 bomb disables poses")
	renderTick()
	local st = vis.enemyVMs[e]
	H.eq(st.main.scriptId, 165, "Stage 7 bomb switches main to enemies2 script 165")
	H.eq(st.main.fileKey, "enemies2", "Stage 7 script 165 resolves to enemies2")
	H.eq(st.main.spriteSheet, "enemies2", "Stage 7 script 165 uses stage7 enemies2 sheet")
	H.eq(st.main.spriteId, 168, "Stage 7 script 165 initial bat sprite 168")
	pcombat.bomb.active = false
	e.exInsFunc10Timer = 1
	psim:exInsStage6XFunc10(e)
	H.eq(e.anmPoseLeft, 161, "Stage 7 bat restore sets pose left 161")
	renderTick()
	H.eq(st.main.scriptId, 160, "Stage 7 bat restore main script 160")
	H.eq(st.main.fileKey, "enemies2", "Stage 7 restored script 160 uses enemies2")
	H.eq(st.main.spriteId, 160, "Stage 7 restored script 160 initial sprite 160")
end

-- Orbit/particle particle kind 16 uses the active effects slot later; restore
-- the real enemy lists before normal render/effects/dialogue tests.
psim.enemies = savedEnemies
psim.bosses = savedBosses
renderTick()

-- BG objects render from the Stage 7 stg7bg sheet.
H.check(vis.bg ~= nil and #vis.bg.objects == 4, "Stage 7 bg runtime has 4 objects")
local bgPool = Play._GetTexturePools()["bg:bg_objects"]
H.check(bgPool ~= nil, "bg:bg_objects pool created")
H.check(bgPool.path:find("stage7_bg_objects.tga", 1, true) ~= nil, "Stage 7 bg pool uses stage7_bg_objects.tga")
local bgq = vis.bg.objects[1] and vis.bg.objects[1].quads[1]
H.check(bgq ~= nil and bgq.fileKey == "bg_objects", "Stage 7 bg quad VM uses bg_objects ANM")
H.check((Play._GetRenderStats().bgDrawn or 0) > 0, "Stage 7 bg cells drawn")

local function poolVisible(layerSheet, substr)
	local pool = Play._GetTexturePools()[layerSheet]
	if not pool or not pool.path or not pool.path:find(substr, 1, true) then return false end
	for i = 1, #pool.items do
		if pool.items[i].visible then return true end
	end
	return false
end

-- 6. Stage 7 spellcard cloud/portrait before and after msg 0 / msg 10:
-- eff04 (fx_cloud / stage7_fx_cloud.tga) + face08a sprite 0 before the reload;
-- eff07 (fx_cloud_alt / stage7_fx_cloud_alt.tga) + face12c/face12a/face12b
-- sprite mapping after the persistent msg 0/10 reload.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
H.eq(vis.faceAKey, "face_stage_a", "Stage 7 starts with face_stage_a")
H.eq(vis.effectsKey, "effects", "Stage 7 starts with eff04 effects")
H.eq(vis.fxCloudSheet, "fx_cloud", "Stage 7 starts with fx_cloud sheet")
psim:showSpellcard(fakeEnemy, 0, 51, "Test")
renderTick()
renderTick()
local st = Play._GetRenderStats()
H.check(st.spellBackground == true, "Stage 7 pre-reload cloud drawn")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.fileKey, "face_stage_a",
	"Stage 7 pre-msg0 spellcard sprite 0 uses face08a A")
H.eq(vis.spellPortraitVM and vis.spellPortraitVM.spriteId, 0, "Stage 7 pre-msg0 portrait sprite 0")
H.check(poolVisible("bg:fx_cloud", "stage7_fx_cloud.tga"),
	"Stage 7 pre-reload cloud uses stage7_fx_cloud.tga")
H.eq(Play._GetTexturePools()["bg:fx_cloud_alt"], nil,
	"Stage 7 pre-reload does not draw the eff07 sheet")
psim:endSpellcard(fakeEnemy)
renderTick()

-- Reimu msg 0: persistent face12c + eff07 reload.
psim.msgActive = true
psim.msgScript = 0
psim.msgScriptId = 0
for _ = 1, 75 do env.step(1 / 60) end
H.check(Play._GetDialogueShown(), "Stage 7 msg 0 dialogue shown")
H.eq(vis.faceAKey, "face_stage_alt_a", "msg 0 switches A face to face12c")
H.eq(vis.effectsKey, "effects_alt", "msg 0 switches effects to eff07")
H.eq(vis.fxCloudSheet, "fx_cloud_alt", "msg 0 switches cloud sheet to fx_cloud_alt")
H.eq(vis.dialogue and vis.dialogue.script, 0, "Reimu msg 0 loads script 0")
psim.msgActive = false
env.step(1 / 60)

-- Post-reload spellcard sprites: 0 -> face12c (alt A), 2 -> face12a (B),
-- 3 -> face12b (C); cloud tiles stage7_fx_cloud_alt.tga.
local cases = {
	{ sprite = 0, sheet = "face_stage_alt_a", expectKey = "face_stage_alt_a", label = "sprite 0 face12c" },
	{ sprite = 2, sheet = "face_stage_b", expectKey = "face_stage_b", label = "sprite 2 face12a" },
	{ sprite = 3, sheet = "face_stage_c", expectKey = "face_stage_c", label = "sprite 3 face12b" },
}
for _, c in ipairs(cases) do
	psim:showSpellcard(fakeEnemy, c.sprite, 55, "Test")
	renderTick()
	renderTick()
	st = Play._GetRenderStats()
	H.check(st.spellBackground == true, "Stage 7 post-reload cloud drawn " .. c.label)
	H.eq(vis.spellPortraitVM and vis.spellPortraitVM.fileKey, c.expectKey,
		"Stage 7 post-reload portrait key " .. c.label)
	H.eq(vis.spellPortraitVM and vis.spellPortraitVM.spriteId, 0,
		"Stage 7 post-reload portrait local sprite 0 " .. c.label)
	H.eq(vis.spellPortraitVM and vis.spellPortraitVM.spriteSheet, c.sheet,
		"Stage 7 post-reload portrait sheet " .. c.label)
	H.check(poolVisible("bg:fx_cloud_alt", "stage7_fx_cloud_alt.tga"),
		"Stage 7 post-reload cloud uses stage7_fx_cloud_alt.tga " .. c.label)
	local pool = Play._GetTexturePools()["ui:" .. c.sheet]
	H.check(pool ~= nil and pool.path:find("stage7_" .. c.sheet .. ".tga", 1, true) ~= nil,
		"Stage 7 portrait pool path " .. c.label)
	psim:endSpellcard(fakeEnemy)
	renderTick()
end

-- Pre-reload Stage 7 script 2 stage portrait idx1 sprite mapping: sprite 1
-- (t=0) and sprite 0 (t=281) both stay on face_stage_a (face08a has 2 sprites).
Play.Close(false)
H.check(Play.Open(), "reopen Stage 7 menu")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "fresh Stage 7 run for pre-reload dialogue")
psim = Play._GetSim()
pcombat = Play._GetCombat()
pcombat.godMode = true
env.step(1 / 60)
vis = Play._GetVisual()
psim.msgActive = true
psim.msgScript = 2
psim.msgScriptId = 2
local sawA1, sawA0 = false, false
for _ = 1, 300 do
	env.step(1 / 60)
	local d = vis.dialogue
	local vm = d and d.portraits and d.portraits[2]
	if vm and vm.fileKey == "face_stage_a" then
		if vm.spriteId == 1 then sawA1 = true end
		if vm.spriteId == 0 then sawA0 = true end
	end
	if sawA1 and sawA0 then break end
end
H.check(sawA1, "Stage 7 script 2 idx1 sprite 1 uses face08a sprite 1")
H.check(sawA0, "Stage 7 script 2 idx1 sprite 0 uses face08a sprite 0")
H.eq(vis.faceAKey, "face_stage_a", "script 2 does not reload face A")
psim.msgActive = false
env.step(1 / 60)

-- 7. Marisa dialogue uses character-offset msg7 scripts 10/11/12, not the
-- Reimu scripts 0/1/2, and msg 10 still triggers the face12c/eff07 reload.
Play.Close(false)
H.check(Play.SetShotName("MarisaA"), "select MarisaA")
H.check(Play.Open(), "open Stage 7 menu for Marisa")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "Stage 7 Marisa playing")
psim = Play._GetSim()
pcombat = Play._GetCombat()
pcombat.godMode = true
H.eq(psim.character, 1, "Stage 7 Marisa sim character 1")
env.step(1 / 60)
vis = Play._GetVisual()
H.eq(vis.faceAKey, "face_stage_a", "Marisa Stage 7 starts with face08a")
psim.msgActive = true
psim.msgScript = 0
psim.msgScriptId = 10
for _ = 1, 75 do env.step(1 / 60) end
local dm = vis.dialogue
H.check(dm ~= nil, "Marisa msg 0 dialogue loaded")
H.eq(dm.script, 10, "Marisa msg 0 selects msg7 script 10")
H.eq(dm.instrs, s7.dialogue.scripts[10], "Marisa dialogue uses script 10 instructions")
H.eq(dm.lines[1] and dm.lines[1].cell, 479, "Marisa script 10 line cell 479 (not Reimu 391)")
H.eq(vis.faceAKey, "face_stage_alt_a", "Marisa msg 10 reloads face12c")
H.eq(vis.effectsKey, "effects_alt", "Marisa msg 10 reloads eff07")
H.eq(vis.fxCloudSheet, "fx_cloud_alt", "Marisa msg 10 switches cloud sheet")
psim.msgActive = false
env.step(1 / 60)
psim.msgActive = true
psim.msgScript = 1
psim.msgScriptId = 11
for _ = 1, 3 do env.step(1 / 60) end
dm = vis.dialogue
H.check(dm ~= nil and dm.script == 11, "Marisa post-boss msg 1 selects script 11")
H.check(dm.portraits[2] ~= nil and dm.portraits[2].fileKey == "face_stage_alt_a",
	"Marisa script 11 idx1 uses reloaded face12c")
H.eq(dm.portraits[2] and dm.portraits[2].spriteId, 0, "Marisa script 11 idx1 sprite 0")
psim.msgActive = false
env.step(1 / 60)

Play.Close()
H.finish("stage7_assets")
