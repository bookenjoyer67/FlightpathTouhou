-- Headless Stage 1 combat core: bullets, player, collision, damage, items.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage1_combat (skipped: local data pack not generated)")
	return
end
probe:close()

dofile(H.ADDON_DIR .. "/src/core.lua")
dofile(H.ADDON_DIR .. "/src/ecl.lua")
dofile(H.ADDON_DIR .. "/src/stage1_sim.lua")
dofile(H.ADDON_DIR .. "/src/stage1_combat.lua")
dofile(H.DATA_DIR .. "/data.lua")
local Sim = FlightpathTouhou.StageSim
local Ecl = FlightpathTouhou.Ecl
local Combat = FlightpathTouhou.Combat
local stage = FlightpathTouhouData.stage1
local OP = Ecl.OP
assert(type(Combat) == "table", "Combat module loaded")

local function close(a, b, eps) return math.abs(a - b) <= (eps or 1e-4) end
local function pointScore(difficulty, y)
	local top, bottom, slope
	if difficulty == 2 then top, bottom, slope = 150000, 100000, 180
	elseif difficulty == 3 then top, bottom, slope = 200000, 150000, 270
	elseif difficulty == 4 then top, bottom, slope = 300000, 200000, 400
	else top, bottom, slope = 100000, 60000, 100 end
	if y < 128 then return top end
	return bottom - (math.floor(y) - 128) * slope
end
local function wrap(a)
	while a > math.pi do a = a - 2 * math.pi end
	while a < -math.pi do a = a + 2 * math.pi end
	return a
end

-- Waiting-only ECL data for isolated physics tests (no real enemy scripts).
local function staticData(extraSub)
	local subs = { { { frame = 1000000, op = OP.NOP, offset = 0, args = {} } } }
	if extraSub then subs[#subs + 1] = extraSub end
	return { subs = subs, timeline = {} }
end

local function props(overrides)
	local p = {
		position = { x = 100, y = 100, z = 0 }, sprite = 0, color = 2, aimMode = 0,
		count1 = 1, count2 = 1, speed1 = 3.0, speed2 = 3.0, angle1 = 0, angle2 = 0,
		flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
	}
	for k, v in pairs(overrides or {}) do p[k] = v end
	return p
end

local function dummyEnemy(x, y)
	return Ecl.NewEnemy({ x = x or 0, y = y or 0, z = 0 }, 1, 0, 0)
end

-- Put the player straight into the normal ALIVE state (skipping the initial
-- spawning/invulnerable timer) for isolated collision tests.
local function makeAlive(s)
	s.player.state = Combat.PLAYER_STATE_ALIVE
	s.player.stateTimer = 0
	s.player.respawnTimer = 6
	s.player.invulnerable = 0
	s.player.bulletGracePeriod = 0
end

local function liveCount(c)
	local n = 0
	for i = 1, #c.enemyBullets do if c.enemyBullets[i].active then n = n + 1 end end
	return n
end

-- Cancel and rewind the round-robin allocator so the next spawns land in slots 1..n.
local function resetPool(c)
	c:cancelEnemyBullets()
	c.nextBulletIndex = 0
end

-- ------------------------------------------------------------ self-test
local stOk, stMsg = Combat.SelfTest(stage.ecl)
H.check(stOk, "Combat.SelfTest passed: " .. tostring(stMsg))
H.contains(stMsg, "fan/circle formulas OK, cap 640, hit test OK", "self-test summary")
H.contains(stMsg, "ReimuA tables OK, bomb/death OK", "self-test ReimuA/bomb/death")

-- ------------------------------------------------------ spawn formulas
local s = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local c = Combat.Attach(s, { godMode = true })
s.player.x, s.player.y = 192, 384
local dummy = dummyEnemy(100, 100)
s.enemies[1] = dummy
local aim = math.atan2(384 - 100, 192 - 100)

-- Fan aimed: 4 bullets per row, 2 rows, speeds 4 -> 2; row 0 = 4, row 1 = 3.
s:spawnBullets(dummy, props({ aimMode = 0, count1 = 4, count2 = 2, speed1 = 4.0, speed2 = 2.0, angle1 = 0.1, angle2 = 0.2 }))
H.eq(c.activeEnemyBullets, 8, "fan aimed spawned 4x2 bullets")
H.eq(liveCount(c), 8, "pool active count matches")
local b = c.enemyBullets
H.near(b[1].speed, 4.0, 1e-6, "fan row 0 speed1")
H.near(b[5].speed, 3.0, 1e-6, "fan row 1 interpolated speed 3")
-- Even fan: center gap of half angle2, alternating sides, plus angle1 = 0.1.
H.near(b[1].angle, wrap(aim + 0.2), 1e-4, "fan even bullet 0 angle")
H.near(b[2].angle, wrap(aim + 0.0), 1e-4, "fan even bullet 1 angle negative side")
H.near(b[3].angle, wrap(aim + 0.4), 1e-4, "fan even bullet 2 angle")
H.near(b[4].angle, wrap(aim - 0.2), 1e-4, "fan even bullet 3 angle")
H.near(b[1].vx, math.cos(b[1].angle) * 4.0, 1e-5, "velocity x from reduced angle and speed")
H.near(b[1].vy, math.sin(b[1].angle) * 4.0, 1e-5, "velocity y")
H.eq(b[1].x, 100, "bullet starts at shooter x")
H.eq(b[1].y, 100, "bullet starts at shooter y")
resetPool(c)
H.eq(c.activeEnemyBullets, 0, "cancel clears active count")
H.eq(liveCount(c), 0, "cancel clears pool flags")

-- Non-aimed fan (mode 1) ignores player angle.
s:spawnBullets(dummy, props({ aimMode = 1, count1 = 3, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = 0.5, angle2 = 0.2 }))
H.near(b[1].angle, 0.5, 1e-5, "non-aimed fan center")
H.near(b[2].angle, 0.3, 1e-5, "non-aimed fan left")
H.near(b[3].angle, 0.7, 1e-5, "non-aimed fan right")
resetPool(c)

-- Circle aimed: 3 bullets, row 1 turns by angle2.
s:spawnBullets(dummy, props({ aimMode = 2, count1 = 3, count2 = 2, speed1 = 5.0, speed2 = 3.0, angle1 = 0.2, angle2 = 0.4 }))
for i = 1, 3 do
	H.near(b[i].angle, wrap(aim + (i - 1) * 2 * math.pi / 3 + 0.2), 1e-4, "circle aimed row0 bullet " .. i)
	H.near(b[i + 3].angle, wrap(aim + (i - 1) * 2 * math.pi / 3 + 0.4 + 0.2), 1e-4, "circle aimed row1 bullet " .. i)
	H.near(b[i + 3].speed, 4.0, 1e-6, "circle row1 speed interpolates 5 -> 3")
end
resetPool(c)

-- Offset circle: adds pi/count1, no player aim when unaimed (mode 5).
s:spawnBullets(dummy, props({ aimMode = 5, count1 = 4, count2 = 1, speed1 = 3.0, speed2 = 3.0, angle1 = 0.0, angle2 = 0.0 }))
for i = 1, 4 do
	H.near(b[i].angle, wrap(math.pi / 4 + (i - 1) * math.pi / 2), 1e-4, "offset circle bullet " .. i)
end
resetPool(c)

-- Random angle bullets all get angles in [angle2, angle1] (angle1 > angle2).
s:spawnBullets(dummy, props({ aimMode = 6, count1 = 5, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = 1.0, angle2 = 0.2 }))
for i = 1, 5 do
	H.check(b[i].angle >= 0.1999 and b[i].angle <= 1.0001, "random angle in range, got " .. b[i].angle)
end
resetPool(c)

-- Bullet cap: 1000 requested, only 640 active; overflow is logged once.
s:spawnBullets(dummy, props({ aimMode = 3, count1 = 100, count2 = 10, speed1 = 1.0, speed2 = 1.0 }))
H.eq(c.activeEnemyBullets, 640, "bullet pool caps at 640")
H.eq(liveCount(c), 640, "640 pool slots active")
local capEvents = 0
for _, ev in ipairs(c.events) do if ev.type == "bullet_cap_reached" then capEvents = capEvents + 1 end end
H.eq(capEvents, 1, "one cap-reached event")
s:spawnBullets(dummy, props({ aimMode = 3, count1 = 10, count2 = 1 }))
H.eq(c.activeEnemyBullets, 640, "still capped after another spawn attempt")
resetPool(c)
H.eq(liveCount(c), 0, "all 640 cancelled")

-- ---------------------------------------------- direct hit / invulnerability
-- Initial player state matches Player::AddedCallback: SPAWNING with 120-tick
-- timer, which on the first update becomes INVULNERABLE for 240 ticks.
local s0 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local c0 = Combat.Attach(s0, {})
H.eq(s0.player.state, Combat.PLAYER_STATE_SPAWNING, "player starts in SPAWNING state")
H.eq(s0.player.stateTimer, 120, "initial spawning timer 120")
s0:Step()
H.eq(s0.player.state, Combat.PLAYER_STATE_INVULNERABLE, "tick 1 becomes INVULNERABLE")
H.eq(s0.player.stateTimer, 239, "invulnerable timer decremented on tick 1")
H.eq(s0.player.x, 192, "start x 192")
H.eq(s0.player.y, 384, "start y 384")
s0:Run(239)
H.eq(s0.player.state, Combat.PLAYER_STATE_ALIVE, "alive at tick 240")

local sh = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local ch = Combat.Attach(sh, {})
makeAlive(sh)
sh.player.x, sh.player.y = 100, 100
sh.player.lives, sh.player.bombs, sh.power = 3, 3, 40
local dummy2 = dummyEnemy(0, 0)
sh.enemies[1] = dummy2
sh:spawnBullets(dummy2, props({ position = { x = 100, y = 110, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = -math.pi / 2, angle2 = 0 }))
H.eq(ch.activeEnemyBullets, 1, "one bullet heading for the player")
for _ = 1, 10 do
	sh:Step()
	if sh.player.state == Combat.PLAYER_STATE_DEAD then break end
end
H.eq(sh.player.state, Combat.PLAYER_STATE_DEAD, "direct hit kills an alive player")
H.eq(sh.player.lives, 3, "life is not deducted on the hit tick")
H.eq(ch.hitsTaken, 1, "one hit recorded")
H.eq(ch.deaths, 1, "one death recorded")
H.eq(ch.activeEnemyBullets, 1, "the hitting bullet stays in the state-5 fade")
H.eq(ch.enemyBullets[1].state, Combat.BULLET_STATE_DESPAWN, "hitting bullet state 5")
H.eq(sh.player.x, 100, "death leaves the player where they were hit")
H.eq(sh.player.y, 100, "death leaves y where they were hit")
local hitEvents = 0
for _, ev in ipairs(ch.events) do if ev.type == "player_hit" then hitEvents = hitEvents + 1 end end
H.eq(hitEvents, 1, "player_hit event logged")

-- respawnTimer reaches 0 after 6 ticks: drop 1 big + 5 small power items and
-- lose 16 power. The life is still not deducted yet.
sh:Run(6)
H.eq(ch.deaths, 1, "still one death during the respawn timer")
H.eq(#ch.items, 6, "death drops one big and five small power items")
H.eq(sh.power, 24, "death power penalty subtracts 16")
H.eq(sh.player.lives, 3, "life still not deducted before spawning")

-- 30 ticks after death: SPAWNING, life--, bombs reset, position reset.
sh:Run(25)
H.eq(sh.player.state, Combat.PLAYER_STATE_SPAWNING, "enters SPAWNING 30 ticks after death")
H.eq(sh.player.lives, 2, "one life lost at respawn")
H.eq(sh.player.bombs, 3, "bombs reset at respawn")
H.eq(sh.player.x, Combat.PLAYER_START_X, "player respawns at stage start x")
H.eq(sh.player.y, Combat.PLAYER_START_Y, "player respawns at stage start y")

-- 30 ticks of spawning then 240 ticks of invulnerability.
sh:Run(30)
H.eq(sh.player.state, Combat.PLAYER_STATE_INVULNERABLE, "invulnerable after spawning")
H.eq(sh.player.invulnerable, 239, "invulnerability tick mirror")
local beforeLives = sh.player.lives
sh:spawnBullets(dummy2, props({ position = { x = sh.player.x, y = sh.player.y, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0 }))
sh:Step()
H.eq(sh.player.lives, beforeLives, "invulnerable player ignores bullets")
H.eq(ch.deaths, 1, "no extra death while invulnerable")
H.eq(ch.activeEnemyBullets, 1, "a bullet touching an invulnerable player enters the state-5 fade")
local activeAfterTouch
for i = 1, #ch.enemyBullets do
	if ch.enemyBullets[i].active then activeAfterTouch = ch.enemyBullets[i] end
end
H.check(activeAfterTouch ~= nil and activeAfterTouch.state == Combat.BULLET_STATE_DESPAWN,
	"invulnerable touch sets state 5")
sh:Run(239)
H.eq(sh.player.state, Combat.PLAYER_STATE_ALIVE, "back to ALIVE after 240 invulnerable ticks")
c = nil

-- Graze: bullet 20px to the side never hits, but grazes once and awards 500.
local sg = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cg = Combat.Attach(sg, {})
makeAlive(sg)
sg.player.x, sg.player.y = 100, 100
sg.player.lives = 3
local dummyG = dummyEnemy(0, 0)
sg.enemies[1] = dummyG
sg:spawnBullets(dummyG, props({ position = { x = 120, y = 110, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = -math.pi / 2, angle2 = 0 }))
H.eq(cg.activeEnemyBullets, 1, "graze bullet spawned")
local scoreBefore = sg.score
sg:Run(3)
H.eq(cg.grazes, 1, "graze counted once")
H.eq(sg.graze, 1, "sim graze total")
H.eq(sg.player.grazes, 1, "player graze total")
H.eq(sg.player.lives, 3, "graze does not damage")
H.eq(sg.score, scoreBefore + 500, "graze adds 500 score")
sg:Run(70)
H.eq(cg.grazes, 1, "bullet cannot graze twice")
H.eq(cg.activeEnemyBullets, 0, "graze bullet eventually leaves the field")

-- Off-screen bullets are removed.
local so = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local co = Combat.Attach(so, { godMode = true })
so.enemies[1] = dummyEnemy(0, 0)
so:spawnBullets(so.enemies[1], props({ position = { x = 10, y = 10, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 4.0, speed2 = 4.0, angle1 = -math.pi / 2, angle2 = 0 }))
so:Run(12)
H.eq(co.activeEnemyBullets, 0, "off-screen bullet despawned")
H.eq(liveCount(co), 0, "pool slot released")

-- ---------------------------------------------- movement, focus, shots, bomb
local sm = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cm = Combat.Attach(sm, { godMode = true })
sm.input = { right = true }
sm:Run(10)
H.near(sm.player.x, 192 + 40, 1e-6, "unfocused movement: 4 px/tick right for 10 ticks")
sm.input = { right = true, focus = true }
sm:Run(10)
H.near(sm.player.x, 252, 1e-6, "focused movement: 2 px/tick right for 10 ticks")
H.check(sm.player.focus == true, "focus flag recorded")
sm.player.x = 370
sm.player.invulnerable = 0
sm.input = { right = true, down = true }
sm:Run(1)
H.check(sm.player.x <= 376, "player clamped at right edge")
H.check(sm.player.y <= 432, "player clamped at bottom edge")

-- Diagonal movement is normalised (4 px total, not 5.66).
local sd = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
Combat.Attach(sd, { godMode = true })
sd.player.x, sd.player.y = 200, 200
sd.input = { dx = 1, dy = 1 }
sd:Run(1)
H.near(sd.player.x, 200 + 4 * 0.7071067811865476, 1e-6, "diagonal dx normalised")
H.near(sd.player.y, 200 + 4 * 0.7071067811865476, 1e-6, "diagonal dy normalised")

-- Shooting cadence: FireSingleBullet fires on fireTimer % fireRate == delay.
-- Power 0: fireRate 5, delay 0 -> shot on timers 0,5,10,15,20,25; the timer
-- starts at 0 on the first held tick and runs to 30 even after shoot is released.
local ss = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cs = Combat.Attach(ss, { godMode = true })
makeAlive(ss)
ss.input = { shoot = true }
ss:Step()
H.eq(cs.shotsFired, 1, "first talisman fires on the first held tick (timer 0)")
H.eq(#cs.playerBullets, 1, "one player bullet in flight")
H.near(cs.playerBullets[1].vy, -12.0, 1e-9, "ReimuA talisman flies upward at speed 12")
ss:Run(4)
H.eq(cs.shotsFired, 1, "no shot on timers 1..4")
ss:Run(1)
H.eq(cs.shotsFired, 2, "second shot on timer 5")
H.eq(#cs.playerBullets, 2, "two player bullets in flight")
ss.input = { shoot = false }
ss:Run(15)
H.eq(cs.shotsFired, 5, "burst continues after release (timers 10, 15 and 20)")
ss:Run(10)
H.eq(cs.shotsFired, 6, "burst finishes at the 30-tick timer limit")
ss:Run(10)
H.eq(cs.shotsFired, 6, "no more shots after the burst ends")

-- Power 8 level: one talisman + two homing option amulets every 30 ticks.
local sp8 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cp8 = Combat.Attach(sp8, { godMode = true })
makeAlive(sp8)
sp8.power = 8
sp8.input = { shoot = true }
sp8:Step()
H.eq(cp8.shotsFired, 1, "power 8 main talisman")
H.eq(cp8.optionShotsFired, 2, "power 8 fires two homing option amulets")
H.eq(#cp8.playerBullets, 3, "power 8 volley has three bullets")
H.eq(sp8.player.optionState, Combat.OPTION_UNFOCUSED, "options start unfocused")
H.near(cp8.playerBullets[2].x, 192 - 24, 1e-6, "option 0 unfocused offset x -24")
H.near(cp8.playerBullets[3].x, 192 + 24, 1e-6, "option 1 unfocused offset x +24")
H.near(cp8.playerBullets[2].vx, math.cos(math.rad(-120)) * 10, 1e-4, "homing amulet 0 angle -120 deg")
H.near(cp8.playerBullets[3].vx, math.cos(math.rad(-60)) * 10, 1e-4, "homing amulet 1 angle -60 deg")
H.eq(cp8.playerBullets[2].bulletType, Combat.PLAYER_BULLET_HOMING, "option amulet type homing")

-- Focus transition moves the options from x +/- 24 to x +/- 8, y -32 over 8 ticks.
sp8.input = { shoot = false, focus = true }
sp8:Run(1)
H.eq(sp8.player.optionState, Combat.OPTION_FOCUSING, "focus starts focusing state")
sp8:Run(7)
H.eq(sp8.player.optionState, Combat.OPTION_FOCUSED, "options focused after 8 ticks")
H.near(sp8.player.optionPosition[1].x, 192 - 8, 1e-6, "focused option 0 x offset")
H.near(sp8.player.optionPosition[2].x, 192 + 8, 1e-6, "focused option 1 x offset")
H.near(sp8.player.optionPosition[1].y, 384 - 32, 1e-6, "focused option y offset")

-- Power 128 (level 9): 4 main talismans on timer 0 plus six homing amulets
-- from fireRate/delay entries 0,4,8,12 (12 events at timer 0).
local sp9 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cp9 = Combat.Attach(sp9, { godMode = true })
makeAlive(sp9)
sp9.power = 128
sp9.input = { shoot = true }
sp9:Step()
H.eq(cp9.shotsFired, 4, "power 128 fires four main talismans")
H.eq(cp9.optionShotsFired, 2, "power 128 fires two delay-0 homing amulets at timer 0")
H.eq(#cp9.playerBullets, 6, "power 128 first tick volley = 4 talismans + 2 amulets")
sp9:Run(4)
H.eq(cp9.optionShotsFired, 4, "power 128 delay-4 homing pair fires on timer 4")

-- Bomb on rising edge: consumes one bomb, forces INVULNERABLE, cancels
-- nearby bullets via the 256px cancel region, and ends after 300 ticks.
local sb = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cb = Combat.Attach(sb, {})
makeAlive(sb)
sb.player.lives = 3
sb.player.x, sb.player.y = 192, 384
sb.enemies[1] = dummyEnemy(0, 0)
for i = 1, 4 do
	sb:spawnBullets(sb.enemies[1], props({ position = { x = 180 + i * 2, y = 360, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 0, speed2 = 0 }))
end
sb:spawnBullets(sb.enemies[1], props({ position = { x = 20, y = 20, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 0, speed2 = 0 }))
H.eq(cb.activeEnemyBullets, 5, "five bullets before bomb")
sb.input = { bomb = true }
sb:Step()
H.eq(sb.player.bombs, 2, "bomb consumes one bomb")
H.eq(cb.bombsUsed, 1, "one bomb used")
H.eq(cb.bomb.active, true, "bomb active")
H.eq(cb.bomb.duration, 300, "ReimuA bomb duration 300")
H.eq(sb.player.state, Combat.PLAYER_STATE_INVULNERABLE, "bomb forces invulnerable state")
H.eq(cb.activeEnemyBullets, 5, "nearby bullets stay active in the state-5 fade; far bullet survives")
for i = 1, 4 do
	H.eq(cb.enemyBullets[i].state, Combat.BULLET_STATE_DESPAWN, "near bullet " .. i .. " cancelled to state 5")
end
H.eq(cb.enemyBullets[5].state, Combat.BULLET_STATE_ACTIVE, "far bullet stays active")
sb:Run(2)
H.eq(sb.player.bombs, 2, "holding bomb consumes only one bomb")
H.eq(cb.bombsUsed, 1, "still one bomb used")
H.check(sb.player.invulnerable > 0, "bomb grants invulnerability")
sb.input = { bomb = false }
sb:Run(1)
sb.input = { bomb = true }
sb:Run(1)
H.eq(cb.bombsUsed, 1, "cannot start a second bomb while one is active")
sb:Run(305)
H.eq(cb.bomb.active, false, "bomb ends after 300 ticks")
sb.input = { bomb = false }
sb:Run(1)
sb.input = { bomb = true }
sb:Run(1)
H.eq(cb.bombsUsed, 2, "second rising edge uses a second bomb")
H.eq(sb.player.bombs, 1, "two bombs spent in total")
sb.input = { bomb = false }
sb:Run(305)
sb.player.bombs = 0
sb.input = { bomb = true }
sb:Run(1)
H.eq(cb.bombsUsed, 2, "no bomb left, no third bomb")
H.check(not cb.bomb.active, "no bomb active without bombs remaining")

-- Last life lost: hit -> DEAD, game over is set when the death animation
-- reaches the retry point; movement and shooting stop while dead.
local sgo = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cgo = Combat.Attach(sgo, {})
makeAlive(sgo)
sgo.player.lives = 1
sgo.player.x, sgo.player.y = 100, 100
sgo.enemies[1] = dummyEnemy(0, 0)
sgo:spawnBullets(sgo.enemies[1], props({ position = { x = 100, y = 100, z = 0 }, aimMode = 1, count1 = 1, count2 = 1, speed1 = 0, speed2 = 0 }))
sgo.input = { shoot = true }
sgo:Step()
H.eq(sgo.player.state, Combat.PLAYER_STATE_DEAD, "last life hit sets DEAD")
H.eq(sgo.player.gameOver, false, "game over not set on the hit tick")
local shotsAtDeath = cgo.shotsFired
sgo.input = { right = true, shoot = true }
for _ = 1, 10 do sgo:Step() end
H.eq(sgo.player.x, 100, "no movement while dead")
H.eq(cgo.shotsFired, shotsAtDeath, "no shooting while dead")
for _ = 1, 40 do
	sgo:Step()
	if sgo.player.gameOver then break end
end
H.eq(sgo.player.gameOver, true, "game over set at the retry point")
H.eq(sgo.player.lives, 0, "last life lost")
H.eq(sgo.player.x, Combat.PLAYER_START_X, "retry point resets the position")
local xAtGameOver = sgo.player.x
sgo:Run(5)
H.eq(sgo.player.x, xAtGameOver, "still no movement after game over")
H.eq(cgo.shotsFired, shotsAtDeath, "still no shooting after game over")

-- ---------------------------------------------- damage, death, drops, items
local sk = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local ck = Combat.Attach(sk, {})
sk.player.x, sk.player.y = 192, 384
local target = Ecl.NewEnemy({ x = 192, y = 200, z = 0 }, 100, 1, 500)
target.flags.isInteractable = true
target.flags.isDamageable = true
target.flags.hasBeenInBounds = true
target.flags.isBoss = false
target.deathMode = 0
target.deathCallbackSub = -1
target.hitboxSize.x, target.hitboxSize.y, target.hitboxSize.z = 48, 48, 24
target.currentContext = Ecl.NewContext(0, 0, 0)
sk.enemies[1] = target
sk.input = { shoot = true }
local hitCount = 0
for _ = 1, 60 do
	sk:Step()
	if target._deathHandled then break end
end
H.eq(target._deathHandled, true, "target killed by player shots")
H.eq(ck.enemiesKilled, 1, "enemy killed counter")
H.eq(target.life <= 0, true, "target life depleted")
H.eq(ck.shotsFired >= 3, true, "at least three shots were needed (48 damage each)")
H.check(sk.score >= 500 + 3 * 90, "score includes damage and kill reward, got " .. sk.score)
H.eq(ck.itemsDropped, 1, "one point item dropped")
H.eq(#ck.items, 1, "item active in the world")
local killEvents = 0
for _, ev in ipairs(ck.events) do if ev.type == "enemy_killed" then killEvents = killEvents + 1 end end
H.eq(killEvents, 1, "enemy_killed event logged")
sk:Run(2)
H.eq(#sk.enemies, 0, "killed non-boss despawns and is compacted")

-- Move the player onto the falling item; it is collected for the source
-- point-item score: 100000 at y < 128, else 60000 - (y-128)*100 on Normal.
sk.input = {}
local item = ck.items[1]
local itemYAfter = item.y + item.startY
sk.player.x, sk.player.y = item.x, item.y - 10
local scoreBeforeItem = sk.score
sk:Step()
H.eq(ck.itemsCollected, 1, "point item collected")
H.eq(#ck.items, 0, "collected item removed")
H.eq(sk.score, scoreBeforeItem + pointScore(1, itemYAfter), "point item adds source point score")
H.eq(sk.itemsCollected, 1, "sim tracks collected items")

-- Drop type 3 (bomb) and type 0 (power small) via direct spawns in a fresh sim.
local sit = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local cit = Combat.Attach(sit, { godMode = true })
makeAlive(sit)
cit:spawnItem(100, 100, 3)
cit:spawnItem(100, 100, 0)
sit.player.x, sit.player.y = 100, 90
local bombsBefore = sit.player.bombs
sit.input = {}
sit:Run(1)
H.eq(cit.itemsCollected, 2, "two items collected")
H.eq(sit.player.bombs, bombsBefore + 1, "bomb item adds a bomb")
H.eq(sit.power, 1, "power item adds 1 power")
cit:spawnItem(100, 100, 4) -- ITEM_FULL_POWER
sit.player.x, sit.player.y = 100, 90
sit:Run(1)
H.eq(sit.power, 128, "full power item sets power to 128")

-- ReimuA option homing shots: main talismans fire straight up at x=192 and miss
-- a target at x=260, but the homing option amulets steer into it and kill it.
local sh2 = Sim.New(staticData(), { difficulty = 1, seed = 0x1234 })
local ch2 = Combat.Attach(sh2, { godMode = true })
makeAlive(sh2)
sh2.power = 8
sh2.player.x, sh2.player.y = 192, 384
local sideTarget = Ecl.NewEnemy({ x = 260, y = 200, z = 0 }, 28, 0, 500)
sideTarget.flags.isInteractable = true
sideTarget.flags.isDamageable = true
sideTarget.flags.hasBeenInBounds = true
sideTarget.hitboxSize.x, sideTarget.hitboxSize.y, sideTarget.hitboxSize.z = 48, 48, 24
sideTarget.currentContext = Ecl.NewContext(0, 0, 0)
sh2.enemies[1] = sideTarget
sh2.input = { shoot = true }
for _ = 1, 220 do
	sh2:Step()
	if sideTarget._deathHandled then break end
end
H.check(ch2.optionShotsFired >= 2, "option amulets fired, got " .. ch2.optionShotsFired)
H.eq(sideTarget._deathHandled, true, "homing option amulets killed the off-axis target")
H.eq(ch2.shotsFired >= 3, true, "main talismans also fired")
H.eq(ch2.enemiesKilled, 1, "side target counted as killed")
H.check(sh2.score >= 540, "homing kill awarded score, got " .. sh2.score)

-- Boss revival path (EnemyDeath_DropItemsOnly / mode 2), matching Stage 1's
-- final boss: first 0 HP switches to the revive sub, which restores 7,500 HP
-- and switches deathMode to 3 with the true death callback for the next kill.
local waitInstr = { frame = 1000000, op = OP.NOP, offset = 0, args = {} }
local waitSub = { waitInstr }
local reviveSub = {
	{ frame = 0, op = OP.ENEMY_FLAGS_DEATH, offset = 0, args = { 3 } },
	{ frame = 0, op = OP.DEATH_CALLBACK_SUB, offset = 12, args = { 2 } },
	{ frame = 0, op = OP.ENEMY_LIFE_SET, offset = 24, args = { 7500 } },
	{ frame = 0, op = OP.ENEMY_FLAG_CAN_TAKE_DAMAGE, offset = 36, args = { 1 } },
	{ frame = 1000000, op = OP.NOP, offset = 48, args = {} },
}
local deleteSub = {
	{ frame = 0, op = OP.ENEMY_LIFE_SET, offset = 0, args = { 0 } },
	waitInstr,
	{ frame = 1000, op = OP.ENEMY_DELETE, offset = 0, args = {} },
}
local reviveData = { subs = { waitSub, reviveSub, deleteSub }, timeline = {} }
local sbd = Sim.New(reviveData, { difficulty = 1, seed = 0x1234 })
local cbd = Combat.Attach(sbd, {})
sbd.player.x, sbd.player.y = 192, 384
local boss = Ecl.NewEnemy({ x = 192, y = 200, z = 0 }, 48, 2, 1000) -- one talisman empties bar 1
boss.flags.isInteractable = true
boss.flags.isDamageable = true
boss.flags.hasBeenInBounds = true
boss.flags.isBoss = true
boss.flags.deathMode = 2 -- DropItemsOnly: first death is a revival phase
boss.bossId = 0
boss.deathCallbackSub = 1
boss.hitboxSize.x, boss.hitboxSize.y, boss.hitboxSize.z = 48, 48, 24
boss.currentContext = Ecl.NewContext(0, 0, 0)
sbd.enemies[1] = boss
sbd.bosses[0] = boss
sbd.bossPresent = true
sbd.input = { shoot = true }

-- First bar depleted: still interactable/present, callback Sub16-like started.
for _ = 1, 80 do
	sbd:Step()
	if boss._deathCount and boss._deathCount >= 1 then break end
end
H.eq(boss._deathCount, 1, "first bar depletion handled once")
H.eq(boss._deathHandled, nil, "mode 2 first death is not marked terminal")
H.eq(boss.flags.isInteractable, true, "boss stays interactable through the revival handoff")
H.eq(boss.flags.isDamageable, false, "boss is briefly non-damageable after the handoff")
H.eq(sbd.bossPresent, true, "boss remains present for the revival bar")
H.eq(sbd.bosses[0], boss, "boss table still points at the boss")
H.eq(boss.currentContext.subId, 1, "revival callback sub 1 started")
H.eq(cbd.enemiesKilled, 0, "first bar does not count as a terminal kill")
H.check(cbd.itemsDropped >= 1, "first depletion dropped its item(s)")

-- Next tick runs the revival script: life 7500, deathMode 3, true-death callback 2.
for _ = 1, 2000 do
	sbd:Step()
	if boss._deathCount and boss._deathCount >= 2 then break end
end
H.eq(boss._deathCount, 2, "revived boss was damaged down and killed a second time")
H.eq(boss._deathHandled, nil, "mode 3 does not retire the enemy in place")
H.eq(boss._terminalDeath, nil, "mode 3 leaves the enemy active for its callback")
H.eq(boss.life, 1, "mode 3 leaves 1 HP and disables damage")
H.eq(boss.flags.isDamageable, false, "mode 3 disables damage")
H.eq(boss.flags.isInteractable, true, "mode 3 leaves interactability for the callback damage pass")
H.eq(boss.flags.deathMode, 0, "mode 3 resets death mode to 0")
H.eq(sbd.bossPresent, false, "boss presence cleared at mode 3")
H.eq(sbd.bosses[0], boss, "bosses[] pointer stays until BOSS_SET(-1)")
H.eq(boss.currentContext.subId, 2, "true-death callback sub 2 started")
H.eq(cbd.enemiesKilled, 0, "mode 3 alone does not count a terminal kill")

sbd.input = { shoot = false }
sbd:Run(4)
-- Sub 2 sets life 0 in the damage pass; death mode 0 awards score, drops the
-- item, marks the boss terminal and despawns it.
H.eq(boss._deathHandled, true, "mode 0 death after life 0 is terminal")
H.eq(boss._terminalDeath, true, "terminal death flag set")
H.eq(boss.flags.isInteractable, false, "terminal boss no longer interactable")
H.eq(boss._dead, true, "terminal callback's ENEMY_DELETE despawned the boss")
H.eq(#sbd.enemies, 0, "no enemies remain after the terminal callback")
H.eq(cbd.enemiesKilled, 1, "boss counted as killed exactly once")
H.check(sbd.score >= 1000 + 3 * 90, "boss score awarded at terminal death, got " .. sbd.score)
H.eq(cbd.itemsDropped, 2, "terminal mode-0 death also falls through to the drop table")
H.eq(cbd:StageClearReady(), true, "stage clear is ready after the terminal death")

-- Real final-boss script regression: spawn Sub10, start its fight with interrupt 0,
-- and let an aim-bot player kill it through both bars. The first depletion must
-- switch to Sub16 (7,500 HP revival), the second must run Sub17 and make the stage
-- clear-ready even while the death animation is still on the field.
local sr = Sim.New(stage.ecl, { difficulty = 1, seed = 0x1234, autoAdvanceDialogue = true })
sr.timeline = {}
local cr = Combat.Attach(sr, { godMode = true })
local realBoss = sr:SpawnEnemy(10, { x = 320, y = -32, z = 0 }, 1, -1, 200000)
realBoss.pendingInterrupt = 0
local d1Tick, d2Tick, d1Ctx, d2Ctx, d1Present, d2Present, d1Inter, d1Dmg, maxBossLife = nil, nil, nil, nil, nil, nil, nil, nil, 0
for tick = 1, 4000 do
	if not realBoss._dead then
		sr.player.x, sr.player.y = realBoss.position.x, 384
	end
	sr.input = { shoot = true }
	sr:Step()
	if realBoss.life > maxBossLife then maxBossLife = realBoss.life end
	if realBoss._deathCount == 1 and not d1Tick then
		d1Tick, d1Ctx, d1Present, d1Inter, d1Dmg = tick, realBoss.currentContext.subId, sr.bossPresent, realBoss.flags.isInteractable, realBoss.flags.isDamageable
	end
	if realBoss._deathCount == 2 and not d2Tick then
		d2Tick, d2Ctx, d2Present = tick, realBoss.currentContext.subId, sr.bossPresent
	end
	if d2Tick and cr:StageClearReady() then break end
	if #sr.errors > 0 then break end
end
H.eq(sr:FirstError(), nil, "real final boss fight has no runtime errors")
H.eq(maxBossLife, 7500, "revival bar reaches 7500 max HP")
H.eq(d1Tick, 1629, "first bar depleted at tick 1629 by the aim bot")
H.eq(d1Ctx, 16, "first depletion runs revival script Sub16")
H.eq(d1Present, true, "boss still present during revival")
H.eq(d1Inter, true, "interaction stays enabled through revival")
H.eq(d1Dmg, false, "damage briefly disabled during the handoff")
H.eq(d2Tick, 3389, "revived bar emptied at tick 3389 (periodic subrank shifts the RNG stream)")
H.eq(d2Ctx, 17, "terminal death runs Sub17")
H.eq(d2Present, false, "boss cleared at terminal death")
H.eq(realBoss._terminalDeath, true, "real boss marked terminal")
H.eq(realBoss._deathHandled, true, "real boss terminal flag")
H.eq(realBoss.flags.isDamageable, false, "real boss no longer damageable")
H.eq(cr.enemiesKilled, 1, "real boss counted once")
H.eq(sr.spellcardCount, 2, "both real spellcards started")
H.eq(sr.spellcardEndCount, 2, "both real spellcards ended (captures on each bar)")
H.eq(sr.spellcardsCaptured, 2, "both spellcards captured before timeout")
H.eq(cr:StageClearReady(), true, "real stage is clear-ready after terminal death")
H.eq(realBoss._dead, true, "real boss despawned after its terminal callback")
H.eq(#sr.enemies, 0, "no enemies remain after the terminal callback")
H.check(sr.score > 1500000, "score includes both capture bonuses and bullet despawn bonuses")

-- ------------------------------------------- full Stage 1 combat smoke test
-- God mode + held fire for 16,000 ticks runs every real timeline wave, bullet
-- pattern, spellcard cancel and timer callback through the combat layer.
local full = Sim.New(stage.ecl, { difficulty = 1, seed = 0x1234, autoAdvanceDialogue = true })
local cf = Combat.Attach(full, { godMode = true, lives = 3, bombs = 3 })
full.input = { shoot = true }
local maxActive = 0
for _ = 1, 16000 do
	full:Step()
	if cf.activeEnemyBullets > maxActive then maxActive = cf.activeEnemyBullets end
	if #cf.enemyBullets > 0 and liveCount(cf) ~= cf.activeEnemyBullets then
		error("active bullet count diverged at tick " .. full.timelineTime)
	end
end
H.eq(full:FirstError(), nil, "full combat simulation has no runtime errors")
H.eq(#full.errors, 0, "full combat error list empty")
H.check(maxActive > 50, "real bullet pool filled during the stage, peak " .. maxActive)
H.check(maxActive <= 640, "active bullet count never exceeded 640")
H.eq(cf.activeEnemyBullets, liveCount(cf), "active count consistent at end")
H.eq(full.timelineIndex, #stage.ecl.timeline + 1, "timeline consumed with combat enabled")
H.eq(full.tick, 16000, "combat simulation ran 16000 game ticks")
H.check(cf.shotsFired > 3000, "player fired throughout, shots " .. cf.shotsFired)
H.check(full.bulletPatternCount > 0, "bullet patterns were spawned")
H.check(cf.itemsDropped > 0, "combat produced item drops")
H.check(full.score > 0, "score accumulated, got " .. full.score)
H.check(full.graze >= 0, "graze total valid")
H.eq(full.player.gameOver, false, "god-mode player is not game-over")

H.finish("stage1_combat")
