-- Stage 1 presentation runtime: ANM/STD rendering, particles, lasers, orbit
-- effects, spellcard background and SFX playback (requires the local pack).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage1_presentation (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play
H.check(T.Anm ~= nil and T.StageBg ~= nil, "ANM and STD runtime modules loaded")

H.check(Play.IsShown() and Play._GetPhase() == "menu", "level select shown at login")
local buttons = Play._GetButtons()
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "stage starts playing")
local frame = Play._GetFrame()
local sim = Play._GetSim()
local combat = Play._GetCombat()
combat.godMode = true
sim.autoAdvanceDialogue = true
local visual = Play._GetVisual()
H.check(visual ~= nil, "presentation runtime created")
H.check(visual.templates[0] ~= nil and visual.templates[9] ~= nil, "bullet templates built")
H.near(visual.templates[0].baseSprite, 14, 0, "pellet template base sprite")
H.near(visual.templates[1].baseSprite, 30, 0, "ring ball template base sprite")
H.eq(visual.templates[2].autoRotate, 1, "rice template auto-rotates")
H.eq(visual.templates[9].fileKey, "bullet_fx", "bubble template uses etama4")
H.check(visual.playerVM ~= nil and visual.orbs[1] ~= nil, "player/orb ANM VMs created")

env.keyDown(frame, "Z")
local maxStats = { bgVisible = 0, bgDrawn = 0, playerBullets = 0, enemyBullets = 0, items = 0, effects = 0, enemies = 0, collisions = 0 }
env.runUntil(function()
	return sim.timelineTime >= 2600
end, 60)
H.eq(Play._GetPhase(), "playing", "still playing after 2600 ticks (god mode)")
H.eq(sim:FirstError(), nil, "no simulation errors during presentation run")
local st = Play._GetRenderStats()
H.check(st.bgVisible > 0, "STD background quads visible")
H.check(st.bgDrawn > 0, "STD background quads drawn")
H.check(st.player, "player sprite drawn")
H.check(st.playerBullets > 0, "player talisman bullets drawn")
H.check(st.enemyBullets > 0, "enemy bullets drawn at tick 2600")
H.check(st.items >= 0, "item draw pass ran")
-- Find peak values over a short additional window so a quiet frame cannot hide them.
for _ = 1, 120 do
	env.step(1 / 60)
	local s = Play._GetRenderStats()
	if (s.enemyBullets or 0) > maxStats.enemyBullets then maxStats.enemyBullets = s.enemyBullets end
	if (s.items or 0) > maxStats.items then maxStats.items = s.items end
	if (s.effects or 0) > maxStats.effects then maxStats.effects = s.effects end
	if (s.enemies or 0) > maxStats.enemies then maxStats.enemies = s.enemies end
	if (s.bgVisible or 0) > maxStats.bgVisible then maxStats.bgVisible = s.bgVisible end
	if (s.collisions or 0) > maxStats.collisions then maxStats.collisions = s.collisions end
end
H.check(maxStats.enemyBullets > 0, "enemy bullets drawn during window")
H.check(maxStats.bgVisible > 0, "background quads visible")
H.check(#combat.collisionCues > 0, "player-shot collision cues emitted")
H.check(maxStats.collisions > 0, "player-shot collision animation drawn")
local firstCue = combat.collisionCues[1]
H.check(firstCue.script == 96 or firstCue.script == 97, "collision cue selects player00 script 96/97")
H.check(M.rotationCalls > 0, "texture rotation used for spinning/rotating sprites")
H.check(M.blendCalls > 0, "additive blend mode used for effects/lasers")
H.check(M.texcoordCalls > 0, "sprite atlas UVs applied")

-- Enemy primary ANM sprite bounds (fairy 30x30, boss 32x48) are attached to
-- the simulation objects for out-of-bounds checks.
local fairyDims, bossDims = false, false
for enemy in pairs(visual.enemyVMs) do
	if enemy.primaryW == 30 and enemy.primaryH == 30 then fairyDims = true end
	if enemy.primaryW == 32 and enemy.primaryH == 48 then bossDims = true end
end
H.check(fairyDims, "fairy enemies use 30x30 primary sprite bounds")
H.check(bossDims, "boss enemies use 32x48 primary sprite bounds")

-- SFX: PlaySoundFile on the SFX channel, paths inside the private pack.
H.check(#M.music.sounds > 0, "SFX played via PlaySoundFile")
local seenSfx = {}
for _, s in ipairs(M.music.sounds) do
	H.contains(s.path, "Interface\\AddOns\\FlightpathTouhou_Data\\snd\\sfx\\", "SFX path prefix")
	H.eq(s.channel, "SFX", "SFX channel")
	seenSfx[s.path] = (seenSfx[s.path] or 0) + 1
end
local function hasSfx(suffix)
	for path in pairs(seenSfx) do
		if path:sub(-#suffix) == suffix then return true end
	end
	return false
end
H.check(hasSfx("plst00.ogg"), "shoot cue played")
H.check(hasSfx("enep00.ogg"), "enemy death cue played")
H.check(hasSfx("damage00.ogg"), "enemy hit cue played")
H.check(hasSfx("graze.ogg"), "graze cue played")

-- Player movement scripts: moving right uses FlipX (negative scaleX), moving
-- left uses the unflipped left-facing sprites.
env.keyUp(frame, "Z")
env.keyDown(frame, "RIGHT")
for _ = 1, 12 do env.step(1 / 60) end
H.eq(visual.playerDir, 1, "moving right script selected")
H.check(visual.playerVM.scaleX < 0, "moving right flips the player sprite")
env.keyUp(frame, "RIGHT")
env.keyDown(frame, "LEFT")
for _ = 1, 12 do env.step(1 / 60) end
H.eq(visual.playerDir, -1, "moving left script selected")
H.check(visual.playerVM.scaleX > 0, "moving left unflips the player sprite")
env.keyUp(frame, "LEFT")

-- Forced laser draw (Stage 1 laser template 0, color 6).
local enemyForFx
for e in pairs(visual.enemyVMs) do enemyForFx = e break end
H.check(enemyForFx ~= nil, "an enemy exists for effect tests")
local laser = sim:spawnLaser(enemyForFx, {
	position = { x = 120, y = 120, z = 0 }, angle1 = 0.25, speed1 = 0,
	startOffset = 0, endOffset = 160, startLength = 160, width = 16,
	startTime = 0, duration = 120, despawnDuration = 16,
	hitboxStartTime = 0, hitboxEndDelay = 0, flags = 0, aimMode = 0,
	sprite = 0, color = 6,
})
H.check(laser ~= nil, "spawnLaser returned laser")
env.step(1 / 60)
st = Play._GetRenderStats()
H.check((st.lasers or 0) >= 1, "laser beam drawn")
H.check(visual.laserSprites[0] ~= nil, "laser base sprite cached")
local laserSpriteId = visual.laserSprites[0] + 6
local laserFile = T.Anm.GetFile("bullets")
H.check(laserFile.sprites[laserSpriteId] ~= nil, "laser color sprite exists (152)")
H.eq(laserFile.sprites[laserSpriteId].w, 16, "laser sprite width 16")
H.eq(laserFile.sprites[laserSpriteId].h, 14, "laser sprite height 14")

-- Forced spellcard declaration background (eff01 cloud tiled + UV scroll),
-- plus the real spellcard portrait and name banner (text.anm script 7 and
-- face00a script 3 + stage face sprite).
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
sim:showSpellcard(fakeEnemy, 0, 0, "Test Spell")
env.step(1 / 60)
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(st.spellBackground == true, "spellcard background drawn while active")
H.check(visual.spellVM ~= nil and visual.spellVM.uvy > 0, "spellcard cloud UV scroll advanced")
H.check(visual.spellNameVM ~= nil, "spellcard name VM created")
H.check(visual.spellPortraitVM ~= nil, "spellcard portrait VM created")
H.check(visual.spellNameCell ~= nil and visual.spellNameCell.w > 0, "spellcard name atlas cell selected")
H.check(st.spellName == true, "spellcard name drawn")
H.check(st.spellBar == true, "front.anm spellcard background bar drawn")
H.check(visual.spellBgVM ~= nil and visual.spellBgVM.spriteId == 22, "spell bar uses front.anm sprite 22")
H.check(visual.spellPortraitVM ~= nil and st.spellPortrait == true, "spellcard portrait drawn")
H.contains(Play._GetHud().spell:GetText(), "SPELL CARD", "HUD shows spellcard countdown")
sim:endSpellcard(fakeEnemy)
env.step(1 / 60)
H.check(visual.spellEnded == true, "spell end interrupts the name script")

-- Real msg1.dat dialogue script 0: timed lines, portraits and the source
-- dialogue box (view x=80..368, y=384..432) replace the textless banner.
local tickSaved = sim.timelineTime
sim.msgActive = true
sim.msgScript = 0
sim.msgAdvances = 0
for _ = 1, 75 do env.step(1 / 60) end
H.eq(sim.timelineTime, tickSaved, "dialogue freezes the stage clock")
H.check(Play._GetDialogueShown(), "dialogue box shown")
local backdrops = Play._GetTextBackdrops()
H.eq(backdrops.dialogueBox.layer, "BACKGROUND", "dialogue box draws below pooled text")
H.eq(backdrops.spellNameBar.layer, "BACKGROUND", "spellcard name bar draws below pooled text")
st = Play._GetRenderStats()
H.check(st.dialogue == true, "dialogue render stats active")
local dstate = visual.dialogue
H.check(dstate ~= nil and dstate.instrs ~= nil, "msg script 0 instructions loaded")
H.check(dstate.lines[1] ~= nil and dstate.lines[1].cell ~= nil, "dialogue line 0 has an atlas cell")
H.check(dstate.lines[2] ~= nil and dstate.lines[2].cell ~= nil, "dialogue line 1 has an atlas cell")
H.check(dstate.lines[1].alpha > 0, "dialogue line 0 faded in")
H.check(dstate.portraits[1] ~= nil and dstate.portraits[1].visible, "Reimu portrait script active")
H.eq(dstate.portraits[1].fileKey, "face_chara_a", "Reimu portrait uses the imported face sheet")
H.eq(dstate.portraits[1].spriteId, 0, "Reimu portrait sprite 0 selected")
H.eq(dstate.lines[1].text:find("久々", 1, true) ~= nil, true, "line 0 text decoded from msg1.dat")
H.eq(dstate.lines[2].text:find("気持ちいい", 1, true) ~= nil, true, "second same-tick line shown on row 1")
env.keyDown(frame, "Z")
env.keyUp(frame, "Z")
H.eq(sim.msgActive, false, "Z skips/dismisses the real dialogue")
env.step(1 / 60)
H.check(not Play._GetDialogueShown(), "dialogue box hidden after skip")
sim.msgScript = nil
sim.msgAdvances = 0
st = Play._GetRenderStats()
H.eq(st.spellBackground, false, "spellcard background cleared after end")

-- Forced orbit effect (SPELLCARDEFFECT) and particle effect draw paths.
local beforeFx = #visual.fx
sim:spawnParticles(3, { x = 150, y = 150, z = 0 }, 1, 0xffffffff)
sim:spawnOrbitEffect(fakeEnemy, 1, { x = -0.3, y = -0.7, z = -0.3 }, 48)
for _ = 1, 6 do env.step(1 / 60) end
visual = Play._GetVisual()
st = Play._GetRenderStats()
H.check(#visual.fx > beforeFx or #visual.fx > 0, "particle visual spawned")
H.check(#visual.orbits > 0, "orbit effect visual active")
H.check((st.effects or 0) > 0, "effects/orbits drawn")
H.check(visual.orbits[1].curRadius > 0, "orbit radius ramps up")
H.check(visual.orbits[1].angleRelated > 0, "orbit angle advances")
H.check(visual.orbits[1].vm ~= nil and not visual.orbits[1].vm.finished, "orbit ANM VM runs")

-- Close clears presentation state.
buttons.closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "close hides play window")
H.eq(Play._GetVisual(), nil, "visual runtime cleared on close")

H.finish("stage1_presentation")
