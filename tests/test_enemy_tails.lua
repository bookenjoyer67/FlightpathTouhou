-- 0.36.0 F4 enemy tails: Remilia/Flandre bat-wing trail presentation
-- (EnemyEclInstr.cpp ExInsBatWingEffect / ExInsBatTransformation). Covers
-- source-exact kind-19 PARTICLE_DIM_SPARK velocities/acceleration, Effect_Move
-- motion in the renderer, orbit-effect reset when invisible, the
-- ANM_SCRIPT_ENEMY_END (0xa5) / script 160 + pose 161 bomb transformation
-- switch, and mock Stage 6 render stats for drawn trail particles.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: enemy_tails (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play = env.M, env.T, env.T.Play
local Anm, Sim, Combat, Ecl = T.Anm, T.StageSim, T.Combat, T.Ecl
local toF32 = Ecl.ToF32
Play.SetExtraUnlocked(true)

-- 1. Pack: bullet_fx script 19 is PARTICLE_DIM_SPARK (random spark sprite
-- 7..10, additive blend, alpha 48, scale 3 shrinking -0.025/frame, 120-tick
-- fade/exit); Stage 6 and 7 enemies2 carry the bat pose/end scripts.
local pack = T.Stage1.LoadPack()
local bfx = pack.shared.anmFiles.bullet_fx
H.check(bfx ~= nil and bfx.scripts[19] ~= nil, "bullet_fx script 19 present")
for _, sid in ipairs({ 6, 7 }) do
	local f = pack.stages[sid].anmFiles.enemies2
	H.check(f ~= nil and f.scripts[160] ~= nil and f.scripts[161] ~= nil
		and f.scripts[165] ~= nil, "stage " .. sid .. " enemies2 has scripts 160/161/165")
end
local vm19 = Anm.NewVM("bullet_fx", 19)
H.eq(vm19.scriptId, 19, "script id 19")
H.check(vm19.spriteId >= 7 and vm19.spriteId <= 10, "script 19 selects sprite 7..10")
H.eq(vm19.blendAdd, true, "script 19 uses additive blend")
-- NewVM runs one Step: t=0 sets scale 3 then the per-frame shrink applies.
H.near(vm19.scaleX, 2.975, 1e-4, "script 19 scale after creation step (3 - 0.025)")
H.near(vm19.scaleFinalX, -0.025, 1e-6, "script 19 scale speed -0.025")
H.eq(vm19.alphaEnd, 120, "script 19 fades over 120 ticks")
local vmSteps = 0
while not vm19.finished and vmSteps < 200 do
	Anm.Step(vm19)
	vmSteps = vmSteps + 1
end
H.check(vm19.finished, "script 19 exits")
H.check(vmSteps >= 118 and vmSteps <= 121, "script 19 exits at t=120, took " .. tostring(vmSteps))

local stageAnm = pack.stages[6].anmFiles
local staticData = {
	subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } },
	timeline = {}, anmFiles = stageAnm,
}
local function newCombat(difficulty, seed)
	local sim = Sim.New(staticData, { difficulty = difficulty or 1, seed = seed or 0x1234 })
	local c = Combat.Attach(sim, { godMode = true })
	sim.player.x, sim.player.y = 192, 384
	return sim, c
end

local function expectedRandomF32(scratch, range)
	local u = scratch:randomU32()
	local zeroToOne = toF32(toF32(u) / 4294967296.0)
	return toF32(zeroToOne * range)
end

-- 2. Invisible early return: resets orbit effects (ResetOrbitEffects event),
-- sets effectIdx 0, consumes no RNG and does not tick the bat timer/angle.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	sim:spawnOrbitEffect(enemy, 1, { x = -0.3, y = -0.7, z = -0.3 }, 48)
	enemy.effectIdx = 5
	enemy.flags.isInvisible = true
	local gen = sim.rngGeneration
	local angle = enemy.exInsFunc6Angle
	sim:exInsStage6XFunc6(enemy)
	H.eq(enemy.effectIdx, 0, "invisible resets effect idx")
	H.eq(#sim.orbitResets, 1, "invisible records one orbit reset")
	H.eq(sim.orbitResets[1].enemy, enemy, "orbit reset targets the enemy")
	H.eq(sim.rngGeneration, gen, "invisible consumes no RNG")
	H.eq(enemy.exInsFunc6Timer, 0, "invisible does not tick the timer")
	H.eq(enemy.exInsFunc6Angle, angle, "invisible does not advance the wing angle")
	H.eq(#sim.particles, 0, "invisible spawns no particles")
end

-- 3. Visible emission at current=8: two symmetric COLOR_DEEP_BLUE (0xff3030ff)
-- kind-19 particles with source-exact f32 positions, velocities and
-- acceleration (-v/120); 7 U16 draws (range + 2 SetRandomSprite + 2x f32).
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.flags.isInvisible = false
	for _ = 1, 8 do sim:exInsStage6XFunc6(enemy) end
	H.eq(enemy.exInsFunc6Timer, 8, "timer advances to 8")
	H.eq(#sim.particles, 0, "no emission before current % 8 == 0")

	local seedBefore = sim.rngSeed
	local scratch = Sim.New(staticData, { difficulty = 1, seed = seedBefore,
		stageInitRng = false, anmFiles = stageAnm })
	local genBefore = sim.rngGeneration
	sim:exInsStage6XFunc6(enemy)
	H.eq(enemy.exInsFunc6Timer, 9, "timer advances to 9 after emission")
	H.eq(sim.rngGeneration - genBefore, 7, "7 U16 draws on an emission tick")
	H.eq(#sim.particles, 2, "two kind-19 particles spawned")

	local d1 = scratch:randomU16()
	local baseAngleModifier = (d1 % 4) + 4 -- half = 8 % 16 / 2 = 4
	local half = 4
	H.check(baseAngleModifier >= half and baseAngleModifier < half * 2, "bam in [4,8)")
	scratch:randomU16() -- particle 1 SetRandomSprite
	local r1 = expectedRandomF32(scratch, 40.0)
	scratch:randomU16() -- particle 2 SetRandomSprite
	local r2 = expectedRandomF32(scratch, 40.0)

	local ang = 0
	for _ = 1, 9 do
		ang = toF32(ang + math.rad(1.0))
		if ang >= math.rad(45.0) then ang = ang - math.rad(90.0) end
	end
	H.near(enemy.exInsFunc6Angle, ang, 1e-6, "bat wing angle after 9 calls")
	local distance = toF32((baseAngleModifier * 160.0) / 16.0 + 32.0)
	local finalAngle = toF32(enemy.exInsFunc6Angle - (baseAngleModifier * math.rad(180.0)) / 40.0)
	local dx, dy = toF32(math.cos(finalAngle) * distance), toF32(math.sin(finalAngle) * distance)
	local vy = toF32((8.0 * baseAngleModifier) / 60.0 - (4.0 / 15.0))
	local vx1 = toF32((r1 - 20.0) / 60.0)
	local vx2 = toF32((r2 - 20.0) / 60.0)

	local p1, p2 = sim.particles[1], sim.particles[2]
	for i, ev in ipairs({ p1, p2 }) do
		H.eq(ev.kind, 19, "particle " .. i .. " kind 19 (PARTICLE_DIM_SPARK)")
		H.eq(ev.count, 1, "particle " .. i .. " count 1")
		H.eq(ev.color, 0xff3030ff, "particle " .. i .. " COLOR_DEEP_BLUE")
	end
	H.near(p1.x, toF32(192 + dx), 1e-5, "particle 1 x = enemy.x + cos*distance")
	H.near(p1.y, toF32(100 + dy), 1e-5, "particle 1 y = enemy.y + sin*distance")
	H.near(p2.x, toF32(192 - dx), 1e-5, "particle 2 x = enemy.x - cos*distance")
	H.near(p2.y, toF32(100 + dy), 1e-5, "particle 2 y = enemy.y + sin*distance")
	H.near(p1.vx, vx1, 1e-6, "particle 1 vx = (rand40-20)/60")
	H.near(p2.vx, vx2, 1e-6, "particle 2 vx = (rand40-20)/60 (independent draw)")
	H.check(p1.vx ~= p2.vx, "the two sides roll independent vx")
	H.near(p1.vy, vy, 1e-6, "particle 1 vy = 8*bam/60 - 4/15")
	H.near(p2.vy, vy, 1e-6, "particle 2 shares vy")
	H.near(p1.ax, toF32(-vx1 / 120.0), 1e-7, "particle 1 ax = -vx/120")
	H.near(p1.ay, toF32(-vy / 120.0), 1e-7, "particle 1 ay = -vy/120")

	-- Cadence: every tick after 120, and the angle stays within (-45, 45).
	for _ = 1, 120 do sim:exInsStage6XFunc6(enemy) end
	H.eq(enemy.exInsFunc6Timer, 129, "timer continues to 129")
	H.check(math.abs(enemy.exInsFunc6Angle) <= math.rad(45.0) + 1e-5,
		"bat wing angle wraps at +-45 degrees")
	local before = #sim.particles
	sim:exInsStage6XFunc6(enemy)
	H.eq(#sim.particles - before, 2, "spawns every tick once timer > 120")
end

-- 4. EX id 10 bat transformation: bomb switches the primary ANM to
-- ANM_SCRIPT_ENEMY_END (local 0xa5), disables poses and interaction for 60
-- ticks, then restores script 160 + pose left 161 and interaction. A dead
-- enemy returns before doing either.
do
	local sim, c = newCombat(1, 0x1234)
	local enemy = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 100, 0, 0)
	enemy.currentContext = Ecl.NewContext(0, 0, 0)
	enemy.anmPoseDefault, enemy.anmPoseLeft, enemy.anmPoseRight = 160, 161, 162
	enemy.flags.isInteractable = true
	c.bomb.active = true
	local anmBefore = #sim.anms
	sim:exInsStage6XFunc10(enemy)
	H.eq(enemy.anmPoseLeft, -1, "bomb disables poses")
	H.eq(#sim.anms, anmBefore + 1, "bomb emits one primary ANM switch")
	H.eq(sim.anms[#sim.anms].script, 0xa5, "switch to ENEMY_END local script 0xa5")
	H.eq(sim.anms[#sim.anms].slot, "main", "primary slot selected")
	H.eq(enemy.flags.isInteractable, false, "bomb disables interaction")
	H.eq(enemy.exInsFunc10Timer, 60, "bomb sets 60-tick restore timer")
	-- Re-calling while bombed does not re-emit the script switch (poses off).
	sim:exInsStage6XFunc10(enemy)
	H.eq(#sim.anms, anmBefore + 1, "poses already disabled so no second script event")
	H.eq(enemy.exInsFunc10Timer, 60, "bomb re-arms timer to 60")
	c.bomb.active = false
	for _ = 1, 59 do sim:exInsStage6XFunc10(enemy) end
	H.eq(enemy.exInsFunc10Timer, 1, "timer at 1")
	H.eq(enemy.flags.isInteractable, false, "still non-interactable at timer 1")
	sim:exInsStage6XFunc10(enemy)
	H.eq(enemy.exInsFunc10Timer, 0, "timer reaches zero")
	H.eq(enemy.anmPoseLeft, 161, "pose left restored to 161")
	H.eq(sim.anms[#sim.anms].script, 160, "primary ANM restored to script 160")
	H.eq(enemy.flags.isInteractable, true, "interaction restored")

	local dead = Ecl.NewEnemy({ x = 192, y = 100, z = 0 }, 0, 0, 0)
	dead.life = 0
	sim:exInsStage6XFunc10(dead)
	H.eq(dead.anmPoseLeft, -1, "dead enemy: transformation returns early")
end

-- 5. Mock Stage 6 render: kind-19 trail particles draw, move by Effect_Move
-- (pos += v; v += a) with the deep-blue tint, finish after ~120 ticks, the
-- bat-transformation script switch reaches the enemies2 VMs, and an orbit
-- effect resets/fades when the invisible bat-wing early return fires.
do
	H.check(Play.SetStage(6), "select Stage 6")
	H.eq(Play._GetPhase(), "menu", "stage 6 menu")
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "stage 6 playing")
	local sim6 = Play._GetSim()
	local combat6 = Play._GetCombat()
	combat6.godMode = true
	env.step(1 / 60)
	local visual = Play._GetVisual()
	H.check(visual ~= nil, "stage 6 visual runtime created")

	local fake = {
		position = { x = 192, y = 120, z = 0 },
		flags = { mirrored = false, rotateAnm = false, isInvisible = false, isInteractable = true },
		_dead = false, hitFlash = 0, angle = 0,
		axisSpeed = { x = 0, y = 0, z = 0 },
		life = 100,
		-- Stationary pose default matches the ECL main script 128 until the
		-- bomb transformation switches poses off.
		anmPoseDefault = 128, anmPoseLeft = 161, anmPoseRight = 162,
		anmPoseSerial = 0,
	}
	sim6.enemies = { fake }
	sim6:setAnm(fake, nil, 128)
	local function renderNextTick()
		sim6.tick = sim6.tick + 1
		Play.Render()
	end
	renderNextTick()
	local st = visual.enemyVMs[fake]
	H.check(st ~= nil and st.main ~= nil, "fake stage 6 enemy VM created")
	H.eq(st.main.scriptId, 128, "main script 128")

	-- Bat-wing trail emission -> render next tick.
	fake.exInsFunc6Timer = 8
	fake.exInsFunc6TimerPrev = 0
	fake.exInsFunc6Angle = 0
	local eventsBefore = #sim6.particles
	sim6:exInsStage6XFunc6(fake)
	H.eq(#sim6.particles - eventsBefore, 2, "two trail events emitted")
	local ev1, ev2 = sim6.particles[eventsBefore + 1], sim6.particles[eventsBefore + 2]
	local function countKind19()
		local n = 0
		for i = 1, #visual.fx do
			if visual.fx[i].kind == 19 then n = n + 1 end
		end
		return n
	end
	local before19 = countKind19()
	renderNextTick()
	H.eq(countKind19() - before19, 2, "two kind-19 particle visuals spawned")
	local fx1, fx2
	for i = #visual.fx, 1, -1 do
		local e = visual.fx[i]
		if e.kind == 19 then
			if fx2 == nil then fx2 = e elseif fx1 == nil then fx1 = e end
		end
	end
	H.check(fx1 ~= nil and fx2 ~= nil, "both trail visuals found")
	H.eq(fx1.vm.spriteFile, "bullet_fx", "trail visual uses bullet_fx/etama4")
	H.eq(fx1.vm.scriptId, 19, "trail visual runs script 19")
	H.eq(fx1.vm.blendAdd, true, "trail visual additive blend")
	H.eq(fx1.vm.r, 0x30, "trail tint red 0x30")
	H.eq(fx1.vm.g, 0x30, "trail tint green 0x30")
	H.eq(fx1.vm.b, 0xff, "trail tint blue 0xff")
	-- First visual step: spawn tick update moves once (pos += v; v += a).
	H.near(fx1.pos1x, ev1.x + ev1.vx, 1e-4, "trail x moves by initial vx on first tick")
	H.near(fx1.pos1y, ev1.y + ev1.vy, 1e-4, "trail y moves by initial vy on first tick")
	H.near(fx1.vx, ev1.vx + ev1.ax, 1e-5, "trail vx integrates acceleration")
	H.near(fx1.vy, ev1.vy + ev1.ay, 1e-5, "trail vy integrates acceleration")
	H.near(fx2.pos1x, ev2.x + ev2.vx, 1e-4, "second trail x moves independently")
	st = Play._GetRenderStats()
	H.check((st.tailParticles or 0) >= 2, "render stats count tail particles")
	H.check((st.effects or 0) >= (st.tailParticles or 0), "tail particles counted in effects draw total")
	local px, py, pvx, pvy = fx1.pos1x, fx1.pos1y, fx1.vx, fx1.vy
	renderNextTick()
	for i = 1, #visual.fx do
		if visual.fx[i] == fx1 then break end
	end
	H.check(not fx1.vm.finished, "trail VM still running on second tick")
	H.near(fx1.pos1x, px + pvx, 1e-4, "second tick x += integrated vx")
	H.near(fx1.pos1y, py + pvy, 1e-4, "second tick y += integrated vy")
	H.near(fx1.vx, pvx + ev1.ax, 1e-5, "second tick vx += ax")
	H.near(fx1.vy, pvy + ev1.ay, 1e-5, "second tick vy += ay")

	-- Lifetime: trail particles finish after ~120 ticks and are removed.
	for _ = 1, 125 do renderNextTick() end
	H.eq(countKind19(), 0, "tail particles expire after script 19 ends")
	H.eq(Play._GetRenderStats().tailParticles or -1, 0, "no tail particles drawn after expiry")

	-- Bat transformation ANM switch reaches the renderer (enemies2 165/160).
	combat6.bomb.active = true
	sim6:exInsStage6XFunc10(fake)
	H.eq(fake.anmPoseLeft, -1, "bomb disables poses in play sim")
	renderNextTick()
	st = visual.enemyVMs[fake]
	H.eq(st.main.scriptId, 165, "bomb switches primary VM to enemies2 script 165")
	H.eq(st.main.fileKey, "enemies2", "script 165 resolves to enemies2")
	combat6.bomb.active = false
	for _ = 1, 60 do sim6:exInsStage6XFunc10(fake) end
	H.eq(fake.anmPoseLeft, 161, "pose left restored in play sim")
	H.eq(fake.flags.isInteractable, true, "interaction restored in play sim")
	renderNextTick()
	st = visual.enemyVMs[fake]
	H.eq(st.main.scriptId, 160, "restored primary VM script 160")
	H.eq(st.main.fileKey, "enemies2", "script 160 resolves to enemies2")

	-- Orbit effect reset via invisible ExInsBatWingEffect: fades out over 16
	-- ticks and is removed.
	sim6:spawnOrbitEffect(fake, 1, { x = -0.3, y = -0.7, z = -0.3 }, 48)
	renderNextTick()
	local orbitCount = 0
	for i = 1, #visual.orbits do
		if visual.orbits[i].enemy == fake then orbitCount = orbitCount + 1 end
	end
	H.eq(orbitCount, 1, "orbit visual active before reset")
	fake.flags.isInvisible = true
	sim6:exInsStage6XFunc6(fake)
	H.check(#sim6.orbitResets >= 1, "invisible bat wing records orbit reset event")
	renderNextTick()
	local orb
	for i = 1, #visual.orbits do
		if visual.orbits[i].enemy == fake then orb = visual.orbits[i] end
	end
	H.check(orb ~= nil and orb.dying == true, "orbit visual marked dying on reset")
	for _ = 1, 20 do renderNextTick() end
	local orbitLeft = 0
	for i = 1, #visual.orbits do
		if visual.orbits[i].enemy == fake then orbitLeft = orbitLeft + 1 end
	end
	H.eq(orbitLeft, 0, "reset orbit visual removed after fade")
	fake.flags.isInvisible = false
end

Play.Close()
H.eq(Play._GetPhase(), "hidden", "close hides play window")
H.finish("enemy_tails")
