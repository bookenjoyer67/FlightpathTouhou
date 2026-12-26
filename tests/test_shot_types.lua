-- 0.25.0 shot types slice: ReimuB / MarisaA / MarisaB shot tables, options,
-- lasers, bombs, character speeds, selectors/persistence and play rendering.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: shot_types (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play = env.M, env.T, env.T.Play
Play.SetExtraUnlocked(true)
local Sim, Combat, Ecl = T.StageSim, T.Combat, T.Ecl
local OP = Ecl.OP
H.eq(T.VERSION, "0.46.0", "addon version")

local NOP = { frame = 1000000, op = OP.NOP, offset = 0, args = {} }
local staticData = { subs = { { NOP } }, timeline = {} }
local function makeCombat(char, shot, difficulty, seed, opts)
	local sim = Sim.New(staticData, {
		difficulty = difficulty or 1, seed = seed or 0x1234,
		character = char or 0, shotType = shot or 0,
	})
	local c = Combat.Attach(sim, {
		godMode = (opts and opts.godMode ~= nil) and opts.godMode or true,
		lives = 3, bombs = 3,
		character = char or 0, shotType = shot or 0,
	})
	sim.player.state = Combat.PLAYER_STATE_ALIVE
	sim.player.stateTimer = 0
	sim.player.respawnTimer = 6
	sim.player.invulnerable = 0
	sim.player.bulletGracePeriod = 0
	sim.player.x, sim.player.y = 192, 384
	return sim, c
end

local function countActiveBullets(c)
	local n = 0
	for i = 1, #c.playerBullets do if c.playerBullets[i].active then n = n + 1 end end
	return n
end

local function addTarget(sim, x, y, life, hitbox)
	local e = Ecl.NewEnemy({ x = x, y = y, z = 0 }, life or 100000, 1, 500)
	e.flags.isInteractable = true
	e.flags.isDamageable = true
	e.flags.hasBeenInBounds = true
	e.flags.hasContactHitbox = false
	e.flags.isBoss = false
	e.hitboxSize.x, e.hitboxSize.y, e.hitboxSize.z = hitbox or 48, hitbox or 48, 24
	e.currentContext = Ecl.NewContext(0, 0, 0)
	sim.enemies[1] = e
	return e
end

-- ---------------------------------------------- character speeds
do
	local sim = Sim.New(staticData, { difficulty = 1, seed = 1, character = 1, shotType = 0 })
	Combat.Attach(sim, { godMode = true, character = 1, shotType = 0 })
	sim.player.state = Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	sim.player.x, sim.player.y = 100, 300
	sim.input = { right = true }
	sim:Step()
	H.near(sim.player.x, 105, 1e-9, "Marisa unfocused speed is 5 px/tick")
	sim.input = { right = true, focus = true }
	sim:Step()
	H.near(sim.player.x, 107.5, 1e-9, "Marisa focused speed is 2.5 px/tick")
	local sim2 = Sim.New(staticData, { difficulty = 1, seed = 1, character = 1, shotType = 1 })
	Combat.Attach(sim2, { godMode = true, character = 1, shotType = 1 })
	sim2.player.state = Combat.PLAYER_STATE_ALIVE
	sim2.player.bulletGracePeriod = 0
	sim2.player.x, sim2.player.y = 100, 300
	sim2.input = { dx = 1, dy = 1 }
	sim2:Step()
	H.near(sim2.player.x, 100 + 5 / math.sqrt(2), 1e-6, "Marisa diagonal is normalised 5/sqrt2")
	H.near(sim2.player.y, 300 + 5 / math.sqrt(2), 1e-6, "Marisa diagonal y normalised")
	H.eq(Combat.CHARACTER_ANM[1], "player_marisa", "Marisa uses player_marisa ANM")
	H.eq(Combat.SHOT_NAMES[3], "MarisaB", "shot index 3 name")
end

-- ---------------------------------------------- shot tables / volleys
do
	-- ReimuB power 8: main talisman + two straight persuasion needles.
	local sim, c = makeCombat(0, 1, 1)
	sim.power = 8
	sim.input = { shoot = true }
	sim:Step()
	H.eq(c.shotsFired, 1, "ReimuB power 8 main shot")
	H.eq(c.optionShotsFired, 2, "ReimuB power 8 two needles")
	H.eq(#c.playerBullets, 3, "ReimuB power 8 volley size")
	local needle = c.playerBullets[2]
	H.near(needle.vy, -22.0, 1e-6, "ReimuB needle speed 22 upward")
	H.near(needle.vx, 0, 1e-6, "ReimuB needle flies straight up")
	H.eq(needle.sizeX, 12.0, "ReimuB needle hitbox width 12")
	H.eq(needle.sizeY, 40.0, "ReimuB needle hitbox height 40")
	H.eq(needle.spriteScript, 66, "ReimuB needle uses player00 script 66")
	H.eq(needle.bulletType, Combat.PLAYER_BULLET_DEFAULT, "ReimuB needle is a plain bullet")
	H.near(c.playerBullets[3].x, 192 + 24, 1e-6, "ReimuB needle option 1 x offset")

	-- ReimuB power 128 (rank 9): 5 main talismans + 6 needles (11 entries,
	-- 6 due on timer 0: main + first needle pair + second pair? Delay 0 pairs
	-- fire all four option entries plus main entries = 9 bullets on timer 0).
	local sr, cr = makeCombat(0, 1, 1)
	sr.power = 128
	sr.input = { shoot = true }
	sr:Step()
	H.eq(cr.shotsFired, 5, "ReimuB power 128 five main talismans")
	H.eq(cr.optionShotsFired, 6, "ReimuB power 128 six needles on timer 0")
	H.eq(#cr.playerBullets, 11, "ReimuB power 128 volley = 11 bullets")

	-- MarisaA power 8: main shot + two slow accelerating missiles (type 2).
	local sm, cm = makeCombat(1, 0, 1)
	sm.power = 8
	sm.input = { shoot = true }
	sm:Step()
	H.eq(cm.shotsFired, 1, "MarisaA main shot")
	H.eq(cm.optionShotsFired, 2, "MarisaA two option missiles")
	local missile = cm.playerBullets[2]
	H.eq(missile.bulletType, Combat.PLAYER_BULLET_ACCELERATE, "MarisaA missile type 2")
	H.eq(missile.spriteScript, 65, "MarisaA rank 2 missile script 65")
	H.near(missile.speed, 3.0, 1e-6, "MarisaA missile speed 3")
	H.near(missile.vy, -3.0, 1e-6, "MarisaA rank 2 missile initial vy (-90 deg)")
	sm.input = { shoot = false }
	sm:Step()
	H.near(missile.vy, -3.3, 1e-6, "MarisaA missile accelerates -0.3 y per tick")

	local sm9, cm9 = makeCombat(1, 0, 1)
	sm9.power = 128
	sm9.input = { shoot = true }
	sm9:Step()
	H.eq(cm9.shotsFired, 3, "MarisaA power 128 three main shots")
	H.eq(cm9.optionShotsFired, 4, "MarisaA power 128 four delay-0 missiles")
	H.eq(#cm9.playerBullets, 7, "MarisaA power 128 first tick volley")
	H.eq(cm9.playerBullets[4].spriteScript, 68, "MarisaA rank 9 uses missile script 68")

	-- MarisaB power 8: main shot + two long-lived orb lasers (type LASER).
	local sb, cb = makeCombat(1, 1, 1)
	sb.power = 8
	sb.input = { shoot = true }
	sb:Step()
	H.eq(cb.shotsFired, 1, "MarisaB main shot")
	H.eq(cb.optionShotsFired, 2, "MarisaB two orb lasers")
	H.eq(#cb.playerBullets, 3, "MarisaB power 8 volley")
	local l0, l1 = cb.playerBullets[2], cb.playerBullets[3]
	H.eq(l0.bulletType, Combat.PLAYER_BULLET_LASER, "MarisaB orb bullet is a laser")
	H.eq(l0.laserFrame, 0, "laser 0 uses laserTimer 0")
	H.eq(l1.laserFrame, 1, "laser 1 uses laserTimer 1")
	H.eq(cb.laserTimers[0], 120, "laser 0 waitBetweenBullets 120")
	H.eq(cb.laserTimers[1], 120, "laser 1 waitBetweenBullets 120")
	H.eq(l0.spriteScript, 69, "MarisaB rank 2 laser script 69")
	sb.input = { shoot = false }
	sb:Step()
	H.eq(cb.laserTimers[0], 119, "laser timer decrements each tick")
	H.near(l0.x, 192 - 24, 1e-6, "laser x follows left orb")
	H.near(l0.y, 384 / 2 - 3, 1e-6, "laser y = orb.y/2 - speed*dt")
	H.near(l0.sizeY, 384, 1e-6, "laser hitbox height = orb.y")
	H.near(l0.scaleY, 384 / 14, 1e-6, "laser sprite scaleY = orb.y/14")
	-- Laser expires after its 60-tick script and cannot fire again until the
	-- 120-tick laserTimer reaches zero.
	H.check(l0.active, "laser active after one update")
	for _ = 1, 60 do sb:Step() end
	H.eq(l0.active, false, "laser bullet expires after 60-tick script")
	H.check(cb.laserTimers[0] < 60, "laser timer still counting down")

	-- MarisaB power 128 rank 9: five main shots + two wide lasers (script 71).
	local sb9, cb9 = makeCombat(1, 1, 1)
	sb9.power = 128
	sb9.input = { shoot = true }
	sb9:Step()
	H.eq(cb9.shotsFired, 5, "MarisaB power 128 five main bullets")
	H.eq(cb9.optionShotsFired, 2, "MarisaB power 128 two lasers")
	local laser9 = cb9.playerBullets[6]
	H.eq(laser9.spriteScript, 71, "MarisaB rank 9 laser script 71")
	H.eq(laser9.sizeX, 20.0, "MarisaB rank 9 laser hitbox width 20")
	H.eq(cb9.laserTimers[0], 330, "MarisaB rank 9 laser cadence 330")
end

-- ---------------------------------------------- ReimuB straight needles / collision cue
do
	local sim, c = makeCombat(0, 1, 1)
	sim.power = 8
	local target = addTarget(sim, 192 + 24, 200, 1000, 36)
	sim.input = { shoot = true }
	-- Let the option needle (fired straight up at x=+24) hit the target.
	for _ = 1, 80 do
		sim:Step()
		if target.life < 1000 then break end
	end
	H.check(target.life < 1000, "ReimuB needle hit the off-axis target")
	H.check(#c.collisionCues > 0, "ReimuB needle emitted a collision cue")
	local lastCue = c.collisionCues[#c.collisionCues]
	H.eq(lastCue.script, 98, "ReimuB orb needle collision script 66+32=98")
end

-- ---------------------------------------------- MarisaA missile collision / multi-hit
do
	local sim, c = makeCombat(1, 0, 1)
	sim.power = 8
	local target = addTarget(sim, 192 + 24, 260, 1000, 16)
	sim.input = { shoot = true }
	local firstCue
	for _ = 1, 90 do
		sim:Step()
		if #c.collisionCues > 0 then firstCue = c.collisionCues[1]; break end
	end
	H.check(firstCue ~= nil, "MarisaA missile collided with target")
	H.check(firstCue.script == 97 or firstCue.script == 98, "MarisaA missile collision script 65/66+32")
	-- Missiles are BULLET_TYPE_2: they stay in the pool after colliding and
	-- continue to damage with reduced damage/size growth.
	local collided
	for i = 1, #c.playerBullets do
		local b = c.playerBullets[i]
		if b.bulletType == Combat.PLAYER_BULLET_ACCELERATE and b.hit then collided = b break end
	end
	H.check(collided ~= nil, "collided MarisaA missile remains in the pool")
	H.check(collided.sizeX == 32 or collided.sizeX == 42, "collided missile grows its hitbox")
	-- Place a second target overlapping the collided missile next tick.
	local second = Ecl.NewEnemy({ x = collided.x, y = collided.y, z = 0 }, 1000, 1, 500)
	second.flags.isInteractable = true
	second.flags.isDamageable = true
	second.flags.hasBeenInBounds = true
	second.flags.hasContactHitbox = false
	second.flags.isBoss = false
	second.hitboxSize.x, second.hitboxSize.y, second.hitboxSize.z = 48, 48, 24
	second.currentContext = Ecl.NewContext(0, 0, 0)
	sim.enemies[2] = second
	sim.input = { shoot = false }
	sim:Step()
	H.check(second.life < 1000, "collided MarisaA missile keeps damaging overlapping enemies")
end

-- ---------------------------------------------- MarisaB lasers collide each tick
do
	local sim, c = makeCombat(1, 1, 1)
	sim.power = 8
	local target = addTarget(sim, 192 - 24, 150, 100000, 60)
	sim.input = { shoot = true }
	sim:Step()
	sim.input = { shoot = false }
	local before = target.life
	sim:Step()
	local afterOne = target.life
	H.check(afterOne < before, "MarisaB laser damages an overlapping enemy")
	sim:Step()
	H.check(target.life < afterOne, "MarisaB laser damages again on the next tick (not consumed)")
	local laser
	for i = 1, #c.playerBullets do
		local b = c.playerBullets[i]
		if b.bulletType == Combat.PLAYER_BULLET_LASER then laser = b break end
	end
	H.check(laser ~= nil and laser.state == "fired" and not laser.hit, "laser stays fired (no collided state)")

	-- MarisaB cannot spawn shots during its bomb, but the 30-tick shot timer
	-- still runs and shots resume after the bomb.
	local sb, cb = makeCombat(1, 1, 1, 0x1234, { godMode = false })
	sb.input = { shoot = true }
	sb:Step()
	local mainBefore = cb.shotsFired
	sb.input = { shoot = true, bomb = true }
	sb:Step()
	H.check(cb.bomb.active, "MarisaB bomb active")
	sb.input = { shoot = true, bomb = false }
	for _ = 1, 20 do sb:Step() end
	H.eq(cb.shotsFired, mainBefore, "MarisaB does not fire main shots while bomb is active")
	sb.input = { bomb = false }
	for _ = 1, 290 do sb:Step() end
	H.check(not cb.bomb.active, "MarisaB bomb ended")
	sb.input = { shoot = true }
	sb:Step()
	H.check(cb.shotsFired > mainBefore, "MarisaB shooting resumes after the bomb")
end

-- ---------------------------------------------- bombs for the three new shot types
do
	-- ReimuB: 140 ticks, invuln 200, four sweeping beams, odd-tick regions.
	local sim, c = makeCombat(0, 1, 1, 0x1234, { godMode = false })
	c:spawnItem(100, 100, Combat.ITEM_POINT, 0)
	sim.player.x, sim.player.y = 200, 300
	sim.input = { bomb = true }
	sim:Step()
	H.eq(c.bomb.active, true, "ReimuB bomb active")
	H.eq(c.bomb.duration, 140, "ReimuB bomb duration 140")
	H.eq(sim.player.stateTimer > 190 and sim.player.stateTimer <= 200, true, "ReimuB bomb invulnerability 200")
	H.eq(#c.items, 0, "ReimuB bomb removes items")
	H.eq(#c.bombRegions, 0, "ReimuB timer 0 has no damage regions")
	sim.input = { bomb = false }
	sim:Step() -- timer 1 (odd): regions appear
	H.eq(#c.bombRegions, 4, "ReimuB timer 1 has four beam regions")
	H.eq(#c.cancelRegions >= 4, true, "ReimuB timer 1 cancels bullets in four beams")
	local reg0 = c.bombRegions[1]
	H.eq(reg0.w, 62, "ReimuB vertical beam width 62")
	H.eq(reg0.h, 448, "ReimuB vertical beam height 448")
	H.eq(reg0.damage, 8, "ReimuB beam damage 8")
	H.near(reg0.x, 200, 1e-6, "ReimuB beam 0 x at player start")
	H.near(reg0.y, 224, 1e-6, "ReimuB beam 0 y fixed 224")
	local cancelBullet = { x = 200, y = 100, grazeSize = 4 }
	H.eq(c:checkGraze(cancelBullet), "cancel", "ReimuB vertical beam cancels bullets")
	sim:Step() -- timer 2 (even): cleared again
	H.eq(#c.bombRegions, 0, "ReimuB even timer has no regions")
	sim:Run(58) -- timer 60
	sim:Step() -- timer 61: offset starts moving
	H.check(c.bomb.positions[0].x < 200, "ReimuB left beam sweeps left after t=60")
	H.check(c.bomb.positions[2].x > 200, "ReimuB right beam sweeps right after t=60")
	sim:Run(80)
	H.eq(c.bomb.active, false, "ReimuB bomb ends at 140 ticks")

	-- MarisaA: 250 ticks, invuln 300, 8 radial 128x128 stars.
	local sm, cm = makeCombat(1, 0, 1, 0x1234, { godMode = false })
	sm.player.x, sm.player.y = 192, 300
	sm.input = { bomb = true }
	sm:Step()
	H.eq(cm.bomb.duration, 250, "MarisaA bomb duration 250")
	H.check(sm.player.stateTimer > 290 and sm.player.stateTimer <= 300, "MarisaA bomb invulnerability 300")
	sm.input = { bomb = false }
	sm:Step() -- timer 1: move then active
	H.eq(#cm.bombRegions, 8, "MarisaA timer 1 has eight star regions")
	H.eq(cm.bombRegions[1].w, 128, "MarisaA star region size 128")
	H.eq(cm.bombRegions[1].damage, 8, "MarisaA star damage 8")
	H.near(cm.bomb.velocities[0].x, 2.0, 1e-6, "MarisaA star 0 vx = 2")
	H.near(cm.bomb.velocities[0].y, 0, 1e-6, "MarisaA star 0 vy = 0")
	H.near(cm.bomb.positions[0].x, 194, 1e-6, "MarisaA star 0 moved 2 px right")
	sm:Step() -- timer 2
	H.eq(#cm.bombRegions, 8, "MarisaA timer 2 has eight regions")
	sm:Step() -- timer 3 (%3==0): none
	H.eq(#cm.bombRegions, 0, "MarisaA every 3rd tick has no star regions")
	sm:Run(250)
	H.eq(cm.bomb.active, false, "MarisaA bomb ends at 250 ticks")

	-- MarisaB: 300 ticks, invuln 360, 30% move speed, full-width beam.
	local mb, cmb = makeCombat(1, 1, 1, 0x1234, { godMode = false })
	mb.player.x, mb.player.y = 192, 300
	mb.input = { bomb = true }
	mb:Step()
	H.eq(cmb.bomb.duration, 300, "MarisaB bomb duration 300")
	H.check(mb.player.stateTimer > 350 and mb.player.stateTimer <= 360, "MarisaB bomb invulnerability 360")
	H.near(cmb.speedMultiplierX, 0.3, 1e-6, "MarisaB bomb sets 30% move speed")
	mb.input = { bomb = false, right = true }
	local x0 = mb.player.x
	mb:Step() -- timer 1: move at 1.5 px/tick then region
	H.near(mb.player.x - x0, 1.5, 1e-6, "MarisaB bomb slows movement to 1.5 px/tick")
	H.eq(#cmb.bombRegions, 1, "MarisaB timer 1 has one master spark region")
	local mr = cmb.bombRegions[1]
	H.eq(mr.w, 384, "MarisaB spark full width 384")
	H.near(mr.h, mb.player.y, 1e-6, "MarisaB spark height = player.y")
	H.near(mr.x, 192, 1e-6, "MarisaB spark centered x=192")
	H.near(mr.y, mb.player.y / 2, 1e-6, "MarisaB spark centered y=player.y/2")
	H.eq(mr.damage, 12, "MarisaB spark damage 12")
	mb:Step() -- timer 2
	H.eq(#cmb.bombRegions, 1, "MarisaB timer 2 has a region")
	mb.input = { right = false }
	mb:Run(2) -- timer 4 (%4==0)
	H.eq(#cmb.bombRegions, 0, "MarisaB every 4th tick has no spark region")
	mb:Run(300)
	H.eq(cmb.bomb.active, false, "MarisaB bomb ends at 300 ticks")
	H.near(cmb.speedMultiplierX, 1.0, 1e-6, "MarisaB bomb restores move speed")
	H.near(cmb.speedMultiplierY, 1.0, 1e-6, "MarisaB bomb restores vertical speed")
end

-- ---------------------------------------------- play window selectors / persistence / render
do
	Play.Close()
	H.check(Play.SetStage(1), "select stage 1")
	Play.Open()
	local buttons = Play._GetButtons()
	H.check(buttons.shotPrev ~= nil and buttons.shotNext ~= nil, "shot selector buttons exist")
	H.check(buttons.diffPrev ~= nil and buttons.diffNext ~= nil, "difficulty selector buttons exist")
	H.eq(Play._GetShotLabel(), "ReimuA", "default shot label")
	H.eq(Play._GetDifficultyLabel(), "Normal", "default difficulty label")
	H.contains(Play._GetOverlayDesc(), "Normal difficulty  -  ReimuA", "menu description default setup")

	buttons.shotNext:Click()
	H.eq(Play._GetShotLabel(), "ReimuB", "shot next cycles ReimuA -> ReimuB")
	H.eq(Play._GetHud().sub:GetText(), "Normal  -  ReimuB", "HUD shot label updates")
	local db = rawget(_G, "FlightpathTouhouDB")
	H.eq(db.play.character, 0, "SavedVariables character persisted")
	H.eq(db.play.shot, 1, "SavedVariables shot persisted")
	buttons.shotNext:Click()
	H.eq(Play.GetShotName(), "MarisaA", "shot next cycles ReimuB -> MarisaA")
	H.eq(db.play.character, 1, "SavedVariables character Marisa")
	buttons.shotNext:Click()
	H.eq(Play.GetShotName(), "MarisaB", "shot next cycles MarisaA -> MarisaB")
	buttons.shotPrev:Click()
	H.eq(Play.GetShotName(), "MarisaA", "shot prev cycles back")
	buttons.shotNext:Click()
	H.eq(Play.GetShotName(), "MarisaB", "selected MarisaB")
	buttons.diffNext:Click()
	H.eq(Play._GetDifficultyLabel(), "Hard", "diff next cycles Normal -> Hard")
	H.eq(Play.GetDifficulty(), 2, "difficulty index 2 Hard")
	H.eq(db.play.difficulty, 2, "SavedVariables difficulty persisted")
	H.contains(Play._GetOverlayDesc(), "Hard difficulty  -  MarisaB", "menu description follows selectors")

	-- Start: the simulation receives character/shot/difficulty and Marisa uses
	-- the player_marisa sheet/scripts (including bomb sprites and player shots).
	buttons.resume:Click()
	H.eq(Play._GetPhase(), "playing", "playing after start")
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	H.eq(sim.character, 1, "sim character Marisa")
	H.eq(sim.shotType, 1, "sim shotType B")
	H.eq(sim.difficulty, 2, "sim difficulty Hard")
	H.eq(sim.playerShot, 3, "CharacterShotType MarisaB = 3")
	H.eq(combat.shotKey, 3, "combat shot key MarisaB")
	H.eq(Play._GetHud().sub:GetText(), "Hard  -  MarisaB", "HUD shows Hard - MarisaB")
	local visual = Play._GetVisual()
	H.eq(visual.playerKey, "player_marisa", "Marisa visual uses player_marisa ANM")
	H.eq(visual.playerVM.fileKey, "player_marisa", "Marisa player VM file key")
	H.eq(visual.orbs[1].fileKey, "player_marisa", "Marisa orb VM file key")
	H.check(Play._GetWarmTextures()[T.Stage1.LoadPack().stages[1].sheets.player_marisa.path] ~= nil,
		"player_marisa sheet warmed before play")
	H.check(Play._GetWarmTextures()[T.Stage1.LoadPack().stages[1].sheets.face_chara_m_a.path] ~= nil,
		"Marisa face sheet warmed before play")
	H.check(Play._GetTexturePools()["entity:player_marisa"] ~= nil, "Marisa entity pool prewarmed")

	combat.godMode = true
	sim.player.state = Combat.PLAYER_STATE_ALIVE
	sim.player.stateTimer = 0
	sim.player.bulletGracePeriod = 0
	sim.power = 8
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	env.step(1 / 60)
	env.keyUp(frame, "Z")
	local st = Play._GetRenderStats()
	H.check((st.playerBullets or 0) > 0, "MarisaB player shots rendered through VMs")
	H.check(#combat.playerBullets >= 3, "MarisaB main + orb lasers spawned in play")
	local sawLaserVM = false
	for _, entry in pairs(visual.playerBulletVMs) do
		if entry.vm and entry.vm.sprite then sawLaserVM = true end
	end
	H.check(sawLaserVM, "player shot ANM VMs created on player_marisa")
	-- MarisaB bomb in play: active, darkening/beam sprites drawn, slowed movement.
	env.keyDown(frame, "X")
	env.step(1 / 60)
	env.keyUp(frame, "X")
	H.check(combat.bomb.active, "MarisaB bomb active in play")
	env.step(1 / 60)
	st = Play._GetRenderStats()
	H.check((st.bombSprites or 0) > 0, "MarisaB Master Spark sprites drawn")
	H.check(visual.bombOther ~= nil and visual.bombOther.key == 3, "MarisaB bomb VMs created")
	-- Finish the bomb quickly in the mock then check MarisaA/ReimuB rendering
	-- by restarting with those selections.
	Play.Close()

	Play.SetShotName("ReimuB")
	Play.SetDifficulty("Easy")
	Play.Open()
	H.eq(Play._GetShotLabel(), "ReimuB", "ReimuB selected via API")
	H.eq(Play._GetDifficultyLabel(), "Easy", "Easy difficulty selected via API")
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	H.eq(sim.difficulty, 0, "Easy difficulty passed to sim")
	H.eq(sim.character, 0, "ReimuB character Reimu")
	H.eq(sim.shotType, 1, "ReimuB shotType B")
	sim.player.state = Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	sim.power = 8
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	env.step(1 / 60)
	env.keyUp(frame, "Z")
	st = Play._GetRenderStats()
	H.check((st.playerBullets or 0) > 0, "ReimuB needles rendered")
	env.keyDown(frame, "X")
	env.step(1 / 60)
	env.keyUp(frame, "X")
	H.check(combat.bomb.active and combat.bomb.duration == 140, "ReimuB bomb in play")
	env.step(1 / 60)
	st = Play._GetRenderStats()
	H.check((st.bombSprites or 0) > 0, "ReimuB beam sprites drawn")
	Play.Close()

	Play.SetShotName("MarisaA")
	Play.SetDifficulty("Lunatic")
	Play.Open()
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	combat = Play._GetCombat()
	H.eq(sim.difficulty, 3, "Lunatic difficulty passed to sim")
	H.eq(sim.character, 1, "MarisaA character Marisa")
	H.eq(sim.shotType, 0, "MarisaA shotType A")
	sim.player.state = Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	sim.power = 8
	env.keyDown(frame, "Z")
	env.step(1 / 60)
	env.step(1 / 60)
	env.keyUp(frame, "Z")
	st = Play._GetRenderStats()
	H.check((st.playerBullets or 0) > 0, "MarisaA missiles rendered")
	env.keyDown(frame, "X")
	env.step(1 / 60)
	env.keyUp(frame, "X")
	H.check(combat.bomb.active and combat.bomb.duration == 250, "MarisaA bomb in play")
	env.step(1 / 60)
	st = Play._GetRenderStats()
	H.check((st.bombSprites or 0) > 0, "MarisaA star sprites drawn")
	Play.Close()

	-- Difficulty selector is locked to Extra on Stage 7.
	Play.SetStage(7)
	Play.Open()
	H.eq(Play._GetDifficultyLabel(), "Extra", "Stage 7 selector shows Extra")
	H.check(not Play._GetButtons().diffPrev.enabled, "Stage 7 diff prev disabled")
	H.check(not Play._GetButtons().diffNext.enabled, "Stage 7 diff next disabled")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetSim().difficulty, 4, "Stage 7 forced Extra regardless of selected difficulty")
	Play.Close()

	-- Commands select character/shot/difficulty and persist.
	Play.SetStage(1)
	Play.Open()
	Play.Close()
	env.command("/fpttouhou shot reimub")
	H.check(H.findMessage(env, "Shot: ReimuB") ~= nil, "/fpttouhou shot reimub")
	H.eq(Play.GetShotName(), "ReimuB", "command selected ReimuB")
	env.command("/fpttouhou character marisa")
	H.check(H.findMessage(env, "Character: Marisa") ~= nil, "/fpttouhou character marisa")
	H.eq(Play.GetShotName(), "MarisaB", "character command keeps shot letter")
	env.command("/fpttouhou shot a")
	H.eq(Play.GetShotName(), "MarisaA", "shot a selects MarisaA")
	env.command("/fpttouhou difficulty hard")
	H.check(H.findMessage(env, "Difficulty: Hard") ~= nil, "/fpttouhou difficulty hard")
	H.eq(Play.GetDifficulty(), 2, "command selected Hard")
	env.command("/fpttouhou shot bogus")
	H.check(H.findMessage(env, "Unknown shot 'bogus'") ~= nil, "bad shot rejected")
	env.command("/fpttouhou difficulty bogus")
	H.check(H.findMessage(env, "Unknown difficulty 'bogus'") ~= nil, "bad difficulty rejected")
	env.command("/fpttouhou help")
	H.check(H.findMessage(env, "/fpttouhou shot") ~= nil, "help mentions shot")
	H.check(H.findMessage(env, "/fpttouhou difficulty") ~= nil, "help mentions difficulty")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "SavedVariables after selectors")
end

-- Restored selections from SavedVariables on boot.
do
	local env2 = H.boot({
		dataPack = true, apiCostMs = 0.00001,
		seed = { play = { stage = 2, difficulty = 2, character = 1, shot = 1 } },
	})
	local P2 = env2.T.Play
	H.eq(P2.GetStage(), 2, "saved stage restored")
	H.eq(P2.GetDifficulty(), 2, "saved difficulty restored")
	H.eq(P2.GetCharacter(), 1, "saved character restored")
	H.eq(P2.GetShotType(), 1, "saved shot restored")
	H.eq(P2._GetShotLabel(), "MarisaB", "restored shot label")
	H.eq(P2._GetDifficultyLabel(), "Hard", "restored difficulty label")
	P2._GetButtons().resume:Click()
	local s2 = P2._GetSim()
	H.eq(s2.stageId, 2, "restored stage 2 sim")
	H.eq(s2.character, 1, "restored character in sim")
	H.eq(s2.shotType, 1, "restored shot in sim")
	H.eq(s2.difficulty, 2, "restored difficulty in sim")
	H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "restored SavedVariables serializable")
end

H.finish("shot_types")
