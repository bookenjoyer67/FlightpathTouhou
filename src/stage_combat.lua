-- Flightpath Touhou: headless combat layer for Stage 1.
--
-- Attaches to a StageSim and adds a real 640-slot enemy bullet pool, player
-- movement/shooting, ReimuA talisman shots, enemy damage/death callbacks, item
-- drops/collection, bombs, lives, graze and score. Bullet movement currently
-- covers the base aimed/fan/circle/random patterns; extended bullet flags
-- (acceleration, bouncing, angle-over-time), player options/homing shots,
-- lasers as hazards and score details are not yet implemented.
local T = FlightpathTouhou
local Sim, Ecl = T.StageSim, T.Ecl
local Combat = {}
T.Combat = Combat

local floor = math.floor
local toF32 = Ecl.ToF32
local atan2 = math.atan2 or math.atan
local cos, sin = math.cos, math.sin
local PI = 3.1415927410125732
local TWO_PI = 6.2831854820251465
local HALF_PI = 1.5707963705062866

Combat.BULLET_CAP = 640
Combat.BULLET_HIT_SIZE = 6.0
Combat.PLAYER_HITBOX_HALF = 1.25
Combat.PLAYER_SPEED_UNFOCUSED = 4.0
Combat.PLAYER_SPEED_FOCUSED = 2.0
Combat.PLAYER_BOUNDS = { left = 8, top = 16, right = 376, bottom = 432 }
Combat.PLAYER_START_X, Combat.PLAYER_START_Y = 192, 384
Combat.PLAYER_BULLET_SIZE = 12.0
Combat.PLAYER_BULLET_SPRITE_SIZE = 14.0
Combat.MAX_PLAYER_BULLETS = 80
Combat.SHOT_TIMER_MAX = 30
Combat.FOCUS_DELAY = 8
Combat.GRAZE_MARGIN = 20.0
Combat.POWER_PER_LEVEL = 16
Combat.MAX_POWER = 128
Combat.LEVEL_1 = 8
Combat.INVULN_TICKS = 240
Combat.BOMB_DURATION = 300
Combat.BOMB_START_DURATION = 999
Combat.REIMU_A_PROJECTILES = 8
Combat.PLAYER_STATE_ALIVE = 0
Combat.PLAYER_STATE_SPAWNING = 1
Combat.PLAYER_STATE_DEAD = 2
Combat.PLAYER_STATE_INVULNERABLE = 3
Combat.OPTION_HIDDEN = 0
Combat.OPTION_UNFOCUSED = 1
Combat.OPTION_FOCUSING = 2
Combat.OPTION_FOCUSED = 3
Combat.OPTION_UNFOCUSING = 4
Combat.PLAYER_BULLET_DEFAULT = 0
Combat.PLAYER_BULLET_HOMING = 1
Combat.PLAYER_BULLET_ACCELERATE = 2
Combat.PLAYER_BULLET_LASER = 3
Combat.OPTION_MAX_AGE = 360
Combat.OPTION_TURN_RATE = 0.12
Combat.ITEM_COLLECT_DIST = 24.0

-- Character/shot selection: character 0 Reimu, 1 Marisa; shotType 0 A, 1 B.
-- CharacterShotType = character * 2 + shotType (0 ReimuA, 1 ReimuB, 2 MarisaA,
-- 3 MarisaB), matching GameManager::CharacterShotType().
Combat.CHARACTER_REIMU = 0
Combat.CHARACTER_MARISA = 1
Combat.SHOT_A = 0
Combat.SHOT_B = 1
Combat.SHOT_NAMES = { [0] = "ReimuA", [1] = "ReimuB", [2] = "MarisaA", [3] = "MarisaB" }
Combat.CHARACTER_ANM = { [0] = "player", [1] = "player_marisa" }
Combat.CHARACTER_FACE_KEYS = {
	[0] = { "face_chara_a", "face_chara_b", "face_chara_c" },
	[1] = { "face_chara_m_a", "face_chara_m_b", "face_chara_m_c" },
}
-- CharacterData from Player.cpp: orthogonal speed and focused speed
-- (diagonal = orthogonal / sqrt(2), applied by normalising input).
Combat.CHARACTER_SPEEDS = {
	[0] = { orthogonal = 4.0, focus = 2.0 },
	[1] = { orthogonal = 5.0, focus = 2.5 },
}
Combat.PLAYER_LASER_DURATION = 60

-- Shot tables transcribed from 1.02h BulletData.cpp
-- (g_CharacterPowerDataReimuA/B, g_CharacterPowerDataMarisaA/B). Entry fields:
-- { fireRate, delay/bulletFrame, offsetX, offsetY, angle, speed, damage,
--   spawnIndex, bulletType, spriteScript, soundIdx, sizeX, sizeY,
--   spriteW, spriteH }
-- spawnIndex 0 = player, 1 = option 0, 2 = option 1. The first level whose
-- nextPowerThreshold is greater than current power is used.
Combat.REIMUA_LEVELS = {
	{ nextPowerThreshold = 8, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 16, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-120.0), 10.0, 14, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-60.0), 10.0, 14, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 32, entries = {
		{ 5, 0, -4.0, 0.0, math.rad(-91.0), 12.0, 30, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 4.0, 0.0, math.rad(-89.0), 12.0, 30, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-120.0), 10.0, 14, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-60.0), 10.0, 14, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 48, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-96.0), 12.0, 24, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 30, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-84.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-120.0), 10.0, 14, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-60.0), 10.0, 14, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 64, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 24, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 30, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-120.0), 10.0, 12, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-60.0), 10.0, 12, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 80, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 24, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 29, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-120.0), 10.0, 9, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-60.0), 10.0, 9, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-150.0), 10.0, 12, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-30.0), 10.0, 12, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 96, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 24, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 28, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-110.0), 10.0, 10, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 0, 0.0, 0.0, math.rad(-70.0), 10.0, 10, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 10, 0.0, 0.0, math.rad(-130.0), 10.0, 9, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 10, 0.0, 0.0, math.rad(-50.0), 10.0, 9, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 20, 0.0, 0.0, math.rad(-150.0), 10.0, 11, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 30, 20, 0.0, 0.0, math.rad(-30.0), 10.0, 11, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 127, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 24, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 28, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-110.0), 10.0, 8, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, 0.0, math.rad(-70.0), 10.0, 8, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 5, 0.0, 0.0, math.rad(-130.0), 10.0, 8, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 5, 0.0, 0.0, math.rad(-50.0), 10.0, 8, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 10, 0.0, 0.0, math.rad(-150.0), 10.0, 8, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 15, 10, 0.0, 0.0, math.rad(-30.0), 10.0, 8, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 999, entries = {
		{ 5, 0, -8.0, 0.0, math.rad(-97.0), 12.0, 23, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, -8.0, 0.0, math.rad(-90.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 8.0, 0.0, math.rad(-90.0), 12.0, 24, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 8.0, 0.0, math.rad(-83.0), 12.0, 23, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 16, 0, 0.0, 0.0, math.rad(-110.0), 10.0, 10, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 0, 0.0, 0.0, math.rad(-70.0), 10.0, 10, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 4, 0.0, 0.0, math.rad(-130.0), 10.0, 8, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 4, 0.0, 0.0, math.rad(-50.0), 10.0, 8, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 8, 0.0, 0.0, math.rad(-150.0), 10.0, 7, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 8, 0.0, 0.0, math.rad(-30.0), 10.0, 7, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 12, 0.0, 0.0, math.rad(-170.0), 10.0, 10, 1, 1, 65, -1, 12.0, 12.0, 14, 14 },
		{ 16, 12, 0.0, 0.0, math.rad(-9.9999979), 10.0, 10, 2, 1, 65, -1, 12.0, 12.0, 14, 14 },
	}},
}

Combat.REIMUB_LEVELS = {
	{ nextPowerThreshold = 8, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
	}},
	{ nextPowerThreshold = 16, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 15, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 15, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 32, entries = {
		{ 5, 0, -4.0, 0.0, math.rad(-91.0), 12.0, 32, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 4.0, 0.0, math.rad(-89.0), 12.0, 32, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 10, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 10, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 48, entries = {
		{ 5, 0, -4.0, 0.0, math.rad(-91.0), 12.0, 30, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 4.0, 0.0, math.rad(-89.0), 12.0, 30, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 8, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 8, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 64, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 20, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 28, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 8, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 8, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 12, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 80, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-97.0), 12.0, 16, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 27, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-83.0), 12.0, 16, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 8.0, -16.0, math.rad(-90.0), 22.0, 12, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, 8.0, -16.0, math.rad(-90.0), 22.0, 12, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 8, 0, -8.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 8, 0, -8.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 96, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-98.0), 12.0, 16, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 22, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-82.0), 12.0, 16, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 3, 0, 8.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, 0, 12.0, 40.0, 14, 46 },
		{ 3, 0, 8.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, -8.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, -8.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 127, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-106.0), 12.0, 9, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-98.0), 12.0, 17, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-82.0), 12.0, 17, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-74.0), 12.0, 9, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 3, 0, 12.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, 0, 12.0, 40.0, 14, 46 },
		{ 3, 0, 12.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, -12.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, -12.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 10, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 10, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
	{ nextPowerThreshold = 999, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-106.0), 12.0, 9, 0, 0, 64, 0, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-98.0), 12.0, 17, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-82.0), 12.0, 17, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 5, 0, 0.0, 0.0, math.rad(-74.0), 12.0, 9, 0, 0, 64, -1, 12.0, 12.0, 14, 14 },
		{ 3, 0, 12.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, 0, 12.0, 40.0, 14, 46 },
		{ 3, 0, 12.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 3, 0, -12.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 3, 0, -12.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 10, 1, 0, 66, -1, 12.0, 40.0, 14, 46 },
		{ 5, 0, 0.0, -16.0, math.rad(-90.0), 22.0, 10, 2, 0, 66, -1, 12.0, 40.0, 14, 46 },
	}},
}

Combat.MARISAA_LEVELS = {
	{ nextPowerThreshold = 8, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
	}},
	{ nextPowerThreshold = 16, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 36, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 30, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 18, 1, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 30, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 18, 2, 2, 65, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 32, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 32, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 30, 0, 0.0, 0.0, math.rad(-95.0), 3.0, 16, 1, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 30, 0, 0.0, 0.0, math.rad(-85.0), 3.0, 16, 2, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 30, 15, 0.0, 0.0, math.rad(-85.0), 3.0, 10, 1, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 30, 15, 0.0, 0.0, math.rad(-95.0), 3.0, 10, 2, 2, 65, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 48, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 32, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 15, 0, 0.0, 0.0, math.rad(-95.0), 3.0, 15, 1, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 15, 0, 0.0, 0.0, math.rad(-85.0), 3.0, 15, 2, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 15, 15, 0.0, 0.0, math.rad(-85.0), 3.0, 10, 1, 2, 65, -1, 12.0, 12.0, 16, 16 },
		{ 15, 15, 0.0, 0.0, math.rad(-95.0), 3.0, 10, 2, 2, 65, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 64, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 32, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 15, 0, 0.0, 0.0, math.rad(-95.0), 3.0, 16, 1, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 15, 0, 0.0, 0.0, math.rad(-85.0), 3.0, 16, 2, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 15, 20, 0.0, 0.0, math.rad(-85.0), 3.0, 11, 1, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 15, 20, 0.0, 0.0, math.rad(-95.0), 3.0, 11, 2, 2, 66, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 80, entries = {
		{ 5, 0, -8.0, -8.0, math.rad(-90.0), 12.0, 16, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 5, 0, 8.0, -8.0, math.rad(-90.0), 12.0, 16, 0, 0, 64, -1, 12.0, 24.0, 16, 32 },
		{ 10, 0, 0.0, 0.0, math.rad(-95.0), 3.0, 16, 1, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-85.0), 3.0, 16, 2, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 15, 5, 0.0, 0.0, math.rad(-85.0), 3.0, 10, 1, 2, 66, -1, 12.0, 12.0, 16, 16 },
		{ 15, 5, 0.0, 0.0, math.rad(-95.0), 3.0, 10, 2, 2, 66, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 96, entries = {
		{ 5, 0, -8.0, -8.0, math.rad(-90.0), 12.0, 13, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 5, 0, 8.0, -8.0, math.rad(-90.0), 12.0, 13, 0, 0, 64, -1, 12.0, 24.0, 16, 32 },
		{ 10, 0, 0.0, 0.0, math.rad(-98.0), 3.0, 16, 1, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-82.0), 3.0, 16, 2, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-82.0), 3.0, 10, 1, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-98.0), 3.0, 10, 2, 2, 67, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 127, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-94.0), 12.0, 8, 0, 0, 64, 0, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 12, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-86.0), 12.0, 8, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 10, 0, 0.0, 0.0, math.rad(-98.0), 3.0, 15, 1, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-82.0), 3.0, 15, 2, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-82.0), 3.0, 10, 1, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-98.0), 3.0, 10, 2, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 15, 0, 0.0, 0.0, math.rad(-78.0), 3.0, 9, 1, 2, 67, -1, 12.0, 12.0, 16, 16 },
		{ 15, 0, 0.0, 0.0, math.rad(-102.0), 3.0, 9, 2, 2, 67, -1, 12.0, 12.0, 16, 16 },
	}},
	{ nextPowerThreshold = 999, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-94.0), 12.0, 8, 0, 0, 64, 0, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 12, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-86.0), 12.0, 8, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 10, 0, 0.0, 0.0, math.rad(-98.0), 3.0, 14, 1, 2, 68, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-82.0), 3.0, 14, 2, 2, 68, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-82.0), 3.0, 10, 1, 2, 68, -1, 12.0, 12.0, 16, 16 },
		{ 10, 5, 0.0, 0.0, math.rad(-98.0), 3.0, 10, 2, 2, 68, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-75.0), 3.0, 10, 1, 2, 68, -1, 12.0, 12.0, 16, 16 },
		{ 10, 0, 0.0, 0.0, math.rad(-105.0), 3.0, 10, 2, 2, 68, -1, 12.0, 12.0, 16, 16 },
	}},
}

Combat.MARISAB_LEVELS = {
	{ nextPowerThreshold = 8, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 48, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
	}},
	{ nextPowerThreshold = 16, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 32, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 120, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 1, 3, 69, -1, 10.0, 480.0, 14, 14 },
		{ 120, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 2, 3, 69, -1, 10.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 32, entries = {
		{ 5, 0, 0.0, -8.0, math.rad(-90.0), 12.0, 32, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 170, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 1, 3, 69, -1, 10.0, 480.0, 14, 14 },
		{ 170, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 2, 3, 69, -1, 10.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 48, entries = {
		{ 5, 0, -8.0, -8.0, math.rad(-92.0), 12.0, 22, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 5, 0, 8.0, -8.0, math.rad(-88.0), 12.0, 22, 0, 0, 64, -1, 12.0, 24.0, 16, 32 },
		{ 200, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 1, 3, 69, -1, 10.0, 480.0, 14, 14 },
		{ 200, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 2, 3, 69, -1, 10.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 64, entries = {
		{ 5, 0, -8.0, -8.0, math.rad(-92.0), 12.0, 22, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 5, 0, 8.0, -8.0, math.rad(-88.0), 12.0, 22, 0, 0, 64, -1, 12.0, 24.0, 16, 32 },
		{ 210, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 1, 3, 70, -1, 10.0, 480.0, 14, 14 },
		{ 210, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 3, 2, 3, 70, -1, 10.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 80, entries = {
		{ 5, 0, -8.0, -8.0, math.rad(-92.0), 12.0, 20, 0, 0, 64, 0, 12.0, 24.0, 16, 32 },
		{ 5, 0, 8.0, -8.0, math.rad(-88.0), 12.0, 20, 0, 0, 64, -1, 12.0, 24.0, 16, 32 },
		{ 230, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 4, 1, 3, 70, -1, 15.0, 480.0, 14, 14 },
		{ 230, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 4, 2, 3, 70, -1, 15.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 96, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-95.0), 12.0, 15, 0, 0, 64, 0, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-85.0), 12.0, 15, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 250, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 4, 1, 3, 70, -1, 15.0, 480.0, 14, 14 },
		{ 250, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 4, 2, 3, 70, -1, 15.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 127, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-95.0), 12.0, 15, 0, 0, 64, 0, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-85.0), 12.0, 15, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 270, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 5, 1, 3, 71, -1, 20.0, 480.0, 14, 14 },
		{ 270, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 5, 2, 3, 71, -1, 20.0, 480.0, 14, 14 },
	}},
	{ nextPowerThreshold = 999, entries = {
		{ 5, 0, 0.0, 0.0, math.rad(-100.0), 12.0, 12, 0, 0, 64, 0, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-95.0), 12.0, 15, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-90.0), 12.0, 20, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-85.0), 12.0, 15, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 5, 0, 0.0, 0.0, math.rad(-80.0), 12.0, 12, 0, 0, 64, -1, 12.0, 12.0, 16, 32 },
		{ 330, 0, 0.0, 0.0, math.rad(-90.0), 3.0, 6, 1, 3, 71, -1, 20.0, 480.0, 14, 14 },
		{ 330, 1, 0.0, 0.0, math.rad(-90.0), 3.0, 6, 2, 3, 71, -1, 20.0, 480.0, 14, 14 },
	}},
}

Combat.SHOT_LEVELS = {
	[0] = Combat.REIMUA_LEVELS,
	[1] = Combat.REIMUB_LEVELS,
	[2] = Combat.MARISAA_LEVELS,
	[3] = Combat.MARISAB_LEVELS,
}
Combat.REIMUA_LEVELS = Combat.REIMUA_LEVELS

-- ItemType enum order from ItemManager.hpp (0 power small, 1 point, 2 power
-- big, 3 bomb, 4 full power, 5 life, 6 point bullet, -1 random/no item).
Combat.ITEM_POWER_SMALL = 0
Combat.ITEM_POINT = 1
Combat.ITEM_POWER_BIG = 2
Combat.ITEM_BOMB = 3
Combat.ITEM_FULL_POWER = 4
Combat.ITEM_LIFE = 5
Combat.ITEM_POINT_BULLET = 6
Combat.ITEM_NO_ITEM = -1
Combat.ITEM_TYPES = {
	[0] = "power_small", [1] = "point", [2] = "power_big", [3] = "bomb",
	[4] = "full_power", [5] = "life", [6] = "point_bullet",
}
Combat.RANDOM_DROP_CYCLE = { 0, 1, 0, 2, 1, 3, 0, 1 }
Combat.POWER_ITEM_SCORE = {
	10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 200, 300, 400, 500, 600, 700,
	800, 900, 1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000,
	11000, 12000, 51200,
}
Combat.DIFFICULTY_RANK = {
	{ min = 12, max = 20 }, -- Easy
	{ min = 10, max = 32 }, -- Normal
	{ min = 10, max = 32 }, -- Hard
	{ min = 10, max = 32 }, -- Lunatic
	{ min = 14, max = 18 }, -- Extra
}

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function angleToPlayer(sim, x, y)
	local dx, dy = sim.player.x - x, sim.player.y - y
	if dx == 0 and dy == 0 then return HALF_PI end
	return atan2(dy, dx)
end

local function centerBoxesOverlap(ax, ay, aw, ah, bx, by, bw, bh)
	local al, ar = ax - aw / 2, ax + aw / 2
	local at, ab = ay - ah / 2, ay + ah / 2
	local bl, br = bx - bw / 2, bx + bw / 2
	local bt, bb = by - bh / 2, by + bh / 2
	if al > br or ar < bl or at > bb or ab < bt then return false end
	return true
end

local function playerAlive(pl)
	if pl.gameOver then return false end
	return pl.state == Combat.PLAYER_STATE_ALIVE or pl.state == Combat.PLAYER_STATE_INVULNERABLE
end

------------------------------------------------------------------------ attach
function Combat.Attach(sim, opts)
	opts = opts or {}
	local C = setmetatable({ sim = sim, options = opts }, { __index = Combat })
	sim.combat = C
	C.enemyBullets = {}
	C.nextBulletIndex = 0
	C.activeEnemyBullets = 0
	C.lasers = {}
	for i = 1, 64 do C.lasers[i] = { active = false, inUse = false } end
	C.playerBullets = {}
	C.items = {}
	C.itemSlots = {}
	C.nextItemIndex = 0
	C.powerItemCount = 0
	C.subRank = 0
	C.grazes = 0
	C.hitsTaken = 0
	C.deaths = 0
	C.bombsUsed = 0
	C.itemsDropped = 0
	C.itemsCollected = 0
	C.shotsFired = 0
	C.optionShotsFired = 0
	C.enemiesKilled = 0
	C.godMode = opts.godMode and true or false
	C.infiniteLives = opts.infiniteLives and true or false
	C.randomDropIndex = 0
	C.randomItemSpawnIndex = sim.randomItemSpawnIndex or 0
	C.randomItemTableIndex = sim.randomItemTableIndex or 0
	C.events = {}

	C.character = tonumber(opts.character) or tonumber(sim.character) or 0
	C.shotType = tonumber(opts.shotType) or tonumber(sim.shotType) or 0
	if C.character ~= 0 and C.character ~= 1 then C.character = 0 end
	if C.shotType ~= 0 and C.shotType ~= 1 then C.shotType = 0 end
	sim.character = C.character
	sim.shotType = C.shotType
	if sim.playerShot == nil then sim.playerShot = C.character * 2 + C.shotType end
	C.shotKey = C.character * 2 + C.shotType
	C.laserTimers = { [0] = 0, [1] = 0 }
	C.laserHitCounter = 0
	C.speedMultiplierX, C.speedMultiplierY = 1.0, 1.0

	local pl = sim.player
	pl.x, pl.y, pl.z = Combat.PLAYER_START_X, Combat.PLAYER_START_Y, 0.49
	pl.hitbox = Combat.PLAYER_HITBOX_HALF
	pl.focus, pl.isFocused = false, false
	pl.state = Combat.PLAYER_STATE_SPAWNING
	pl.stateTimer = 120 -- Player::AddedCallback starts spawning with 120
	pl.respawnTimer = 8
	pl.bulletGracePeriod = 0
	pl.invulnerable = 0
	pl.lives = opts.lives or 3
	pl.bombs = opts.bombs or 3
	pl.gameOver = false
	pl.grazes = 0
	pl.shotsFired = 0
	pl.prevBomb = false
	pl.shotTimer = -1
	pl.shotTimerPrev = -999
	pl.optionState = Combat.OPTION_HIDDEN
	pl.focusTimer = 0
	pl.optionPosition = {
		{ x = pl.x, y = pl.y, z = 0.49 },
		{ x = pl.x, y = pl.y, z = 0.49 },
	}
	pl.homingPosition = { x = -999, y = -999, z = 0 }
	C.startBombs = pl.bombs
	C.bomb = {
		active = false, timer = 0, duration = Combat.BOMB_START_DURATION, started = false,
		projectiles = {}, positions = {}, basePositions = {}, velocities = {},
		movingPositions = {}, count = 0,
	}
	for i = 0, Combat.REIMU_A_PROJECTILES - 1 do
		C.bomb.projectiles[i] = { state = 0, custom = 0, x = 0, y = 0, vx = 0, vy = 0 }
	end
	C.bombDamageDealt = {}
	C.bombRegions = {}
	C.cancelRegions = {}
	C.pendingEffects = {}
	C.particleTimer = 0
	-- Presentation-only cues for the source bullet collision animation
	-- (Player::CalcDamageToEnemy re-runs the bullet ANM script +0x20).
	C.collisionCues = {}
	sim.score = opts.score or 0
	sim.power = sim.playerPower or opts.power or 0
	if opts.playerPower ~= nil then sim.power = opts.playerPower end
	sim.graze = 0
	sim.itemsCollected = 0

	-- Wrap the simulation's host hooks so recorded spawns also become real
	-- bullets, and cancels clear the pool.
	local baseSpawn = sim.spawnBullets
	sim.spawnBullets = function(s, enemy, props)
		baseSpawn(s, enemy, props)
		C:spawnPattern(props)
	end
	sim.spawnBulletPattern = sim.spawnBullets
	local baseCancel = sim.cancelBullets
	local function cancelWrapper(s, enemy)
		baseCancel(s, enemy)
		C:removeAllBullets(true)
	end
	sim.cancelBullets = cancelWrapper
	sim.cancelAllBullets = cancelWrapper
	local baseParticles = sim.spawnParticles
	sim.spawnParticles = function(s, effectId, pos, count, color, opts)
		local entry = baseParticles(s, effectId, pos, count, color, opts)
		C:spawnParticleEffects(effectId or 0, count or 1)
		return entry
	end
	local baseSpawnLaser = sim.spawnLaser
	sim.spawnLaser = function(s, enemy, props)
		local l = baseSpawnLaser(s, enemy, props)
		C:setupLaser(l)
		return l
	end
	local baseShowSpellcard = sim.showSpellcard
	sim.showSpellcard = function(s, enemy, sprite, id, name)
		baseShowSpellcard(s, enemy, sprite, id, name)
		C:onSpellcardStart(enemy, id)
	end
	local baseEndSpellcard = sim.endSpellcard
	sim.endSpellcard = function(s, enemy)
		C:onSpellcardEnd(enemy)
		baseEndSpellcard(s, enemy)
	end
	sim.onTimerCallbackClear = function(s, enemy)
		local info = s.spellcardInfo
		if info then
			info.isCapturing = false
			if info.isActive ~= 0 then info.isActive = info.isActive + 1 end
		end
		C:removeAllBullets(false)
	end
	local baseDropItems = sim.dropItems
	sim.dropItems = function(s, enemy, count)
		baseDropItems(s, enemy, count)
		C:dropItemsBurst(enemy, count)
	end
	local baseDropItem = sim.dropItem
	sim.dropItem = function(s, enemy, itemId)
		baseDropItem(s, enemy, itemId)
		C:spawnItem(enemy.position.x, enemy.position.y, itemId, 0)
	end

	local baseStep = sim.Step
	sim.Step = function(s)
		C:playerPreStep()
		baseStep(s)
		C:postStep()
	end
	return C
end

function Combat:log(kind, data)
	data = data or {}
	data.type = kind
	data.tick = self.sim.timelineTime
	self.events[#self.events + 1] = data
end

-- EffectManager particle RNG model. SpawnParticles executes the particle's
-- ANM script frame 0 immediately: particle scripts 9..16 contain
-- SetRandomSprite(range 4), consuming one RNG call per particle. RandomSplash
-- (effect ids 3..11) consumes two GetRandomF32ZeroToOne calls (4 RNG calls)
-- on the effect's first EffectManager update; Attract (17/18) one float (2
-- calls). Particle effects spawned before the EffectManager update in a tick
-- run that callback the same tick; ones spawned by BulletManager/Player hits
-- run it the next tick.
function Combat:spawnParticleEffects(effectId, count)
	if count < 0 then count = 0 end
	local immediate = ((effectId >= 4 and effectId <= 11) or effectId == 19) and 1 or 0
	local pending = 0
	if effectId == 3 or (effectId >= 4 and effectId <= 11) then
		pending = 4
	elseif effectId == 17 or effectId == 18 then
		pending = 2
	end
	for _ = 1, count do
		for _ = 1, immediate do self.sim:randomU16() end
		if pending > 0 then
			self.pendingEffects[#self.pendingEffects + 1] = pending
		end
	end
end

function Combat:onSpellcardStart(enemy, id)
	local info = self.sim.spellcardInfo
	if info then
		info.isActive = 1
		info.isCapturing = true
		info.idx = id or 0
		info.captureScore = Sim.SPELLCARD_SCORES[(id or 0) + 1] or 0
	end
end

-- EclManager SPELLCARDEND: when isActive == 1 the spell ends normally: bullets
-- become point items and, if still capturing, the capture bonus is awarded.
function Combat:onSpellcardEnd(enemy)
	local sim = self.sim
	local info = sim.spellcardInfo
	if info and info.isActive ~= 0 then
		if info.isActive == 1 then
			self:despawnBullets(true)
			if info.isCapturing then
				local bonus = info.captureScore + floor(info.captureScore * (sim.spellcardSecondsRemaining or 0) / 10)
				sim.score = sim.score + bonus
				sim.spellcardsCaptured = (sim.spellcardsCaptured or 0) + 1
				self:log("spellcard_captured", { idx = info.idx, bonus = bonus,
					seconds = sim.spellcardSecondsRemaining or 0 })
			end
		end
		info.isActive = 0
	end
end

-- EclManager DROPITEMS: each item gets a random +/-72 offset (two float draws
-- = 4 RNG calls), power big for the first and small for the rest while power
-- is below 128, otherwise point items.
function Combat:dropItemsBurst(enemy, count)
	local sim = self.sim
	for i = 1, count or 0 do
		local x = enemy.position.x + (sim:randomFloat(144) - 72)
		local y = enemy.position.y + (sim:randomFloat(144) - 72)
		if (sim.power or 0) < Combat.MAX_POWER then
			self:spawnItem(x, y, (i == 1) and Combat.ITEM_POWER_BIG or Combat.ITEM_POWER_SMALL, 0)
		else
			self:spawnItem(x, y, Combat.ITEM_POINT, 0)
		end
	end
end

function Combat:updateEffects()
	local list = self.pendingEffects
	if #list == 0 then return end
	self.pendingEffects = {}
	for i = 1, #list do
		for _ = 1, list[i] do self.sim:randomU16() end
	end
end

------------------------------------------------------------------------ enemy bullets
-- BulletManager bullet templates, from BulletManager::AddedCallback +
-- g_BulletTypeInfos + etama3/etama4.aNM script exit times. Sprite type indices:
-- 0 pellet, 1 ring ball, 2 rice, 3 ball, 4 kunai, 5 shard, 6 big ball,
-- 7 fireball, 8 dagger, 9 bubble.
Combat.BULLET_TEMPLATES = {
	{ w = 8,  h = 8,  graze = 4,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- pellet
	{ w = 16, h = 16, graze = 6,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- ring ball
	{ w = 14, h = 16, graze = 4,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- rice
	{ w = 16, h = 16, graze = 6,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- ball
	{ w = 14, h = 16, graze = 5,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- kunai
	{ w = 14, h = 16, graze = 4,  fast = 10, normal = 16, slow = 32, donut = 12 }, -- shard
	{ w = 32, h = 32, graze = 16, fast = 32, normal = 32, slow = 32, donut = 12 }, -- big ball
	{ w = 30, h = 30, graze = 11, fast = 32, normal = 32, slow = 32, donut = 12 }, -- fireball
	{ w = 32, h = 32, graze = 9,  fast = 32, normal = 32, slow = 32, donut = 12 }, -- dagger
	{ w = 64, h = 64, graze = 32, fast = 24, normal = 24, slow = 24, donut = 16 }, -- bubble
}
Combat.BULLET_STATE_ACTIVE = 1
Combat.BULLET_STATE_SPAWN_FAST = 2
Combat.BULLET_STATE_SPAWN_NORMAL = 3
Combat.BULLET_STATE_SPAWN_SLOW = 4
Combat.BULLET_STATE_DESPAWN = 5

local function hasFlag(flags, bit)
	if flags < bit then return false end
	return floor(flags / bit) % 2 == 1
end

local function normalizeAngle(a)
	local i = 0
	while a > PI do
		a = a - TWO_PI
		i = i + 1
		if i > 16 then break end
	end
	while a < -PI do
		a = a + TWO_PI
		i = i + 1
		if i > 16 then break end
	end
	return a
end

local function inBoundsSize(x, y, w, h)
	if x + w / 2 < 0 or x - w / 2 > Sim.PLAYFIELD_W then return false end
	if y + h / 2 < 0 or y - h / 2 > Sim.PLAYFIELD_H then return false end
	return true
end

function Combat:acquireBullet()
	local pool = self.enemyBullets
	for _ = 1, Combat.BULLET_CAP do
		self.nextBulletIndex = (self.nextBulletIndex % Combat.BULLET_CAP) + 1
		local idx = self.nextBulletIndex
		local b = pool[idx]
		if not b then b = { active = false }; pool[idx] = b end
		if not b.active then return b, idx end
	end
	return nil
end

function Combat:freeBullet(b)
	if b.active then
		b.active = false
		b.state = 0
		self.activeEnemyBullets = math.max(0, self.activeEnemyBullets - 1)
	end
end

local function setupBullet(b, x, y, angle, rawAngle, speed, props)
	local spriteType = props.sprite or 0
	local tpl = Combat.BULLET_TEMPLATES[spriteType + 1] or Combat.BULLET_TEMPLATES[1]
	local flags = props.flags or 0
	b.active = true
	b.x, b.y, b.z = toF32(x), toF32(y), 0.1
	b.spriteType = spriteType
	b.tpl = tpl
	b.grazeSize = tpl.graze
	b.spriteW, b.spriteH = tpl.w, tpl.h
	b.bulletHeight = tpl.h
	-- Source EnemyBulletShooter.spriteOffset is the ECL color value (or an
	-- explicit pattern override from EX instructions); keep the initial value
	-- on b.spriteOffset so EX tweaks (id 0/4/9/11/15) render source-exactly.
	local baseOffset = tonumber(props.spriteOffset)
	if baseOffset == nil then baseOffset = tonumber(props.color) or 0 end
	b.spriteOffset = baseOffset
	b.speed = toF32(speed)
	b.angle = toF32(normalizeAngle(angle))
	b.vx = toF32(cos(b.angle) * speed)
	b.vy = toF32(sin(b.angle) * speed)
	b.timer = 0
	b.spawnTimer = 0
	b.donutTimer = 0
	b.outOfBoundsTime = 0
	b.age = 0
	b.isGrazed = false
	b.exFlags = flags
	b.color = props.color or 0
	b.sprite = spriteType
	-- Spawn-effect state (EX_SPAWN_FAST 2, NORMAL 4, SLOW 8).
	b.state = 1
	if hasFlag(flags, 2) then b.state = 2
	elseif hasFlag(flags, 4) then b.state = 3
	elseif hasFlag(flags, 8) then b.state = 4 end
	local ei = props.exInts or {}
	local ef = props.exFloats or {}
	local ei1, ei2 = ei[1] or 0, ei[2] or 0
	local ef1, ef2 = ef[1] or 0, ef[2] or 0
	b.ex4AccelX, b.ex4AccelY = 0, 0
	b.ex5Int0, b.ex5Float0, b.ex5Float1 = 0, 0, 0
	b.dirChangeRotation, b.dirChangeSpeed, b.dirChangeInterval, b.dirChangeMaxTimes, b.dirChangeNumTimes = 0, 0, 0, 0, 0
	if hasFlag(flags, 0x10) then
		local accelAngle = (ef2 <= -999.0) and rawAngle or ef2
		b.ex4AccelX = cos(accelAngle) * ef1
		b.ex4AccelY = sin(accelAngle) * ef1
		b.ex5Int0 = (ei1 > 0) and ei1 or 99999
	elseif hasFlag(flags, 0x20) then
		b.ex5Float0 = ef1
		b.ex5Float1 = ef2
		b.ex5Int0 = ei1
	end
	if hasFlag(flags, 0x40) or hasFlag(flags, 0x80) or hasFlag(flags, 0x100) then
		b.dirChangeRotation = ef1
		b.dirChangeSpeed = (ef2 >= 0) and ef2 or speed
		b.dirChangeInterval = ei1
		b.dirChangeMaxTimes = ei2
		b.dirChangeNumTimes = 0
	end
	if hasFlag(flags, 0x400) or hasFlag(flags, 0x800) then
		b.dirChangeSpeed = (ef1 >= 0) and ef1 or speed
		b.dirChangeMaxTimes = ei1
		b.dirChangeNumTimes = 0
	end
end

-- BulletManager::SpawnBulletPattern + SpawnSingleBullet.
function Combat:spawnPattern(props)
	local sim = self.sim
	local count1, count2 = props.count1 or 1, props.count2 or 1
	if count1 < 1 then count1 = 1 end
	if count2 < 1 then count2 = 1 end
	local px, py = props.position.x, props.position.y
	local aim = angleToPlayer(sim, px, py)
	local mode = props.aimMode or 0
	local spawned = 0
	local angle1, angle2 = props.angle1 or 0, props.angle2 or 0
	for i2 = 0, count2 - 1 do
		for i1 = 0, count1 - 1 do
			local b = self:acquireBullet()
			if not b then
				self:log("bullet_cap_reached", { dropped = (count1 * count2) - spawned })
				return
			end
			local speed = props.speed1 - (props.speed1 - props.speed2) * i2 / count2
			local angle = 0
			if mode == 0 or mode == 1 then -- fan aimed / fan
				if count1 % 2 == 1 then
					angle = floor((i1 + 1) / 2) * angle2
				else
					angle = floor(i1 / 2) * angle2 + angle2 * 0.5
				end
				if i1 % 2 == 1 then angle = -angle end
				if mode == 0 then angle = angle + aim end
				angle = angle + angle1
			elseif mode == 2 or mode == 3 then -- circle aimed / circle
				if mode == 2 then angle = angle + aim end
				angle = angle + i1 * TWO_PI / count1 + i2 * angle2 + angle1
			elseif mode == 4 or mode == 5 then -- offset circle aimed / offset circle
				if mode == 4 then angle = angle + aim end
				angle = angle + math.pi / count1 + i1 * TWO_PI / count1 + angle1
			elseif mode == 6 then -- random angle
				angle = sim:randomFloat(angle1 - angle2) + angle2
			elseif mode == 7 then -- random speed
				speed = sim:randomFloat(props.speed1 - props.speed2) + props.speed2
				angle = i1 * TWO_PI / count1 + i2 * angle2 + angle1
			elseif mode == 8 then -- random angle + speed
				angle = sim:randomFloat(angle1 - angle2) + angle2
				speed = sim:randomFloat(props.speed1 - props.speed2) + props.speed2
			end
			local rawAngle = angle
			setupBullet(b, px, py, angle, rawAngle, speed, props)
			self.activeEnemyBullets = self.activeEnemyBullets + 1
			spawned = spawned + 1
		end
	end
end

function Combat:spawnLaserPointItems(l, includeOrigin)
	local lp = l.pos
	if includeOrigin then
		self:spawnItem(lp.x, lp.y, Combat.ITEM_POINT_BULLET, 1)
	end
	local offset = l.startOffset or 0
	local endOffset = l.endOffset or 0
	local ca, sa = cos(l.angle), sin(l.angle)
	while endOffset > offset do
		self:spawnItem(ca * offset + lp.x, sa * offset + lp.y, Combat.ITEM_POINT_BULLET, 1)
		offset = offset + 32.0
	end
end

-- BulletManager::RemoveAllBullets: turnIntoItem frees bullets immediately and
-- spawns point-bullet items (lasers enter state-2 fade and drop items along the
-- beam); otherwise bullets enter the state-5 donut fade.
function Combat:removeAllBullets(turnIntoItem)
	local pool = self.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active and b.state ~= Combat.BULLET_STATE_DESPAWN then
			if turnIntoItem then
				self:spawnItem(b.x, b.y, Combat.ITEM_POINT_BULLET, 1)
				self:freeBullet(b)
			else
				b.state = Combat.BULLET_STATE_DESPAWN
				b.donutTimer = 0
			end
		end
	end
	for i = 1, #self.lasers do
		local l = self.lasers[i]
		if l and l.inUse then
			if l.state < 2 then
				l.state = 2
				l.timer = 0
				if turnIntoItem then self:spawnLaserPointItems(l, false) end
			end
			l.grazeInterval = 0
		end
	end
end

-- Immediate pool reset helper used by tests/self-test (no items, no fade).
function Combat:cancelEnemyBullets()
	local pool = self.enemyBullets
	local n = 0
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active then
			b.active = false
			b.state = 0
			n = n + 1
		end
	end
	self.activeEnemyBullets = 0
	for i = 1, #self.lasers do
		local l = self.lasers[i]
		if l and l.active then self:freeLaser(l) end
	end
	return n
end

-- BulletManager::DespawnBullets: awardPoints spawns a point-bullet item per
-- bullet; every bullet enters the state-5 donut fade.
function Combat:despawnBullets(awardPoints)
	-- BulletManager::DespawnBullets(12800, awardPoints): bullets become point
	-- items (if awardPoints) and award a capped escalation bonus 2000,2010,...
	local totalBonusScore = 0
	local bulletScore = 2000
	local maxBonusScore = 12800
	local pool = self.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active and b.state ~= 0 then
			if awardPoints then
				self:spawnItem(b.x, b.y, Combat.ITEM_POINT_BULLET, 1)
			end
			totalBonusScore = totalBonusScore + bulletScore
			bulletScore = bulletScore + 10
			if bulletScore > maxBonusScore then bulletScore = maxBonusScore end
			if b.state ~= Combat.BULLET_STATE_DESPAWN then
				b.state = Combat.BULLET_STATE_DESPAWN
				b.donutTimer = 0
			end
		end
	end
	for i = 1, #self.lasers do
		local l = self.lasers[i]
		if l and l.inUse then
			if l.state < 2 then
				l.state = 2
				l.timer = 0
				if awardPoints then self:spawnLaserPointItems(l, true) end
			end
			l.grazeInterval = 0
		end
	end
	self.sim.score = self.sim.score + totalBonusScore
	return totalBonusScore
end

-- Laser manager: 64 slots, BulletManager::SpawnLaserPattern / OnUpdate.
function Combat:freeLaser(l)
	if l and (l.active or l.inUse) then
		l.active = false
		l.inUse = false
	end
end

function Combat:setupLaser(l)
	local sim = self.sim
	local lp = l.props or {}
	local slot
	for i = 1, #self.lasers do
		local s = self.lasers[i]
		if not s.inUse and not s.active then slot = i break end
	end
	if not slot then
		l.active = false
		l.inUse = false
		return
	end
	l.angle = lp.angle1 or 0
	if lp.aimMode == 1 then
		l.angle = l.angle + angleToPlayer(sim, l.pos.x, l.pos.y)
	end
	l.speed = lp.speed1 or 0
	l.startOffset = lp.startOffset or 0
	l.endOffset = lp.endOffset or 0
	l.startLength = lp.maxLength or lp.startLength or l.endOffset
	l.width = lp.maxWidth or lp.width or 0
	l.startTime = lp.startTime or 0
	l.duration = lp.duration or 0
	l.endTime = lp.despawnDuration or lp.endTime or 0
	l.grazeDelay = lp.hitboxStartTime or lp.grazeDelay or 0
	l.grazeInterval = lp.hitboxEndDelay or lp.grazeInterval or 0
	l.flags = lp.flags or 0
	l.color = lp.color or 0
	l.sprite = lp.sprite or 0
	l.timer = 0
	l.state = (l.startTime == 0) and 1 or 0
	l.active = true
	l.inUse = true
	self.lasers[slot] = l
end

function Combat:scoreGraze(x, y)
	local sim, pl = self.sim, self.sim.player
	sim:spawnParticles(8, { x = x, y = y, z = 0 }, 1, 0xffffffff)
	sim:playSfx(30) -- SOUND_GRAZE
	if not self.bomb.active then
		if (sim.graze or 0) < 9999 then
			sim.graze = (sim.graze or 0) + 1
			pl.grazes = (pl.grazes or 0) + 1
			self.grazes = self.grazes + 1
		end
	end
	sim.score = sim.score + 500
	self:increaseSubrank(6)
	self:log("graze", { grazes = sim.graze or 0 })
end

-- Player::CalcLaserHitbox. Returns 0 none, 1 hit (Die when ALIVE), 2 graze.
function Combat:calcLaserHitbox(laser, centerX, centerY, sizeX, sizeY, canGraze)
	local sim, pl = self.sim, self.sim.player
	local lpos = laser.pos
	local dx, dy = pl.x - lpos.x, pl.y - lpos.y
	local sinA, cosA = sin(laser.angle), cos(laser.angle)
	-- utils::Rotate: x' = cos*x + sin*y, y' = cos*y - sin*x, then + laser pos.
	local rx = cosA * dx + sinA * dy + lpos.x
	local ry = cosA * dy - sinA * dx + lpos.y
	local hb = Combat.PLAYER_HITBOX_HALF
	local prL, prR = rx - hb, rx + hb
	local prT, prB = ry - hb, ry + hb
	local boxL, boxR = centerX - sizeX / 2, centerX + sizeX / 2
	local boxT, boxB = centerY - sizeY / 2, centerY + sizeY / 2
	if not (prL > boxR or prR < boxL or prT > boxB or prB < boxT) then
		if pl.state ~= Combat.PLAYER_STATE_ALIVE then return 0 end
		if self.godMode then
			self.hitsTaken = self.hitsTaken + 1
			pl.invulnerable = 5
			return 0
		end
		self:die()
		return 1
	end
	if not canGraze then return 0 end
	boxL, boxT, boxR, boxB = boxL - 48, boxT - 48, boxR + 48, boxB + 48
	if prL > boxR or prR < boxL or prT > boxB or prB < boxT then return 0 end
	if pl.state == Combat.PLAYER_STATE_DEAD or pl.state == Combat.PLAYER_STATE_SPAWNING then return 0 end
	self:scoreGraze(pl.x, pl.y)
	return 2
end

function Combat:updateLasers()
	local sim = self.sim
	local dt = sim:gameSpeed()
	for i = 1, #self.lasers do
		local l = self.lasers[i]
		if l.inUse then
			l.endOffset = l.endOffset + dt * l.speed
			if l.startLength < l.endOffset - l.startOffset then
				l.startOffset = l.endOffset - l.startLength
			end
			if l.startOffset < 0 then l.startOffset = 0 end
			local laserSizeY = l.width / 2.0
			local laserSizeX = l.endOffset - l.startOffset
			local laserCenterX = (l.endOffset - l.startOffset) / 2.0 + l.startOffset + l.pos.x
			local laserCenterY = l.pos.y
			local finished = false
			while true do
				if l.state == 0 then
					if hasFlag(l.flags, 1) then
						-- Color fade only; hitbox stays full length.
					else
						local res = math.min(l.startTime, 30)
						local local14
						if l.startTime - res < l.timer then
							local14 = l.timer * l.width / l.startTime
						else
							local14 = 1.2
						end
						laserSizeX = local14 / 2.0
					end
					if l.timer >= l.grazeDelay then
						self:calcLaserHitbox(l, laserCenterX, laserCenterY, laserSizeX, laserSizeY,
							(l.timer % 12) == 0)
					end
					if l.timer < l.startTime then break end
					l.timer = 0
					l.state = 1
				end
				if l.state == 1 then
					self:calcLaserHitbox(l, laserCenterX, laserCenterY, laserSizeX, laserSizeY,
						(l.timer % 12) == 0)
					if l.timer < l.duration then break end
					l.timer = 0
					l.state = 2
					if l.endTime == 0 then
						self:freeLaser(l)
						finished = true
						break
					end
				end
				if l.state == 2 then
					if not hasFlag(l.flags, 1) and l.endTime > 0 then
						local local14 = l.width - (l.timer * l.width) / l.endTime
						laserSizeX = local14 / 2.0
					end
					if l.timer < l.grazeInterval then
						self:calcLaserHitbox(l, laserCenterX, laserCenterY, laserSizeX, laserSizeY,
							(l.timer % 12) == 0)
					end
					if l.timer < l.endTime then break end
					self:freeLaser(l)
					finished = true
					break
				end
				break
			end
			if not finished and l.inUse then
				if l.startOffset >= 640.0 then
					self:freeLaser(l)
				else
					l.timer = l.timer + dt
				end
			end
		end
	end
end

------------------------------------------------------------------------ player
local function isMsgActive(self)
	return self.sim.msgActive and true or false
end

local function addRegionRect(list, x, y, w, h, extra)
	local r = extra or {}
	r.x, r.y = x, y
	r.w, r.h = w, h
	r.size = w
	list[#list + 1] = r
end

function Combat:addBombRegion(index, x, y, w, h, damage)
	addRegionRect(self.bombRegions, x, y, w, h, { index = index, damage = damage })
end

function Combat:addCancelRegion(x, y, w, h)
	addRegionRect(self.cancelRegions, x, y, w, h)
end

function Combat:removeAllItems()
	local slots = self.itemSlots
	local changed = false
	for i = 1, #slots do
		local it = slots[i]
		if it and it.active then
			it.active = false
			changed = true
		end
	end
	if changed then self:syncItems() end
end

function Combat:startFireBulletTimer()
	local pl = self.sim.player
	if pl.shotTimer < 0 then
		pl.shotTimer = 0
		pl.shotTimerPrev = -999
	end
end

-- Player::HandlePlayerInputs: movement, focus flag, option/orb placement and
-- the shoot-timer start. Only called while not dead or spawning.
function Combat:handlePlayerInputs(input)
	local sim, pl = self.sim, self.sim.player
	pl.focus = input.focus and true or false
	pl.isFocused = pl.focus

	local dx, dy = 0, 0
	if input.dx or input.dy then
		dx, dy = input.dx or 0, input.dy or 0
	else
		if input.left then dx = dx - 1 end
		if input.right then dx = dx + 1 end
		if input.up then dy = dy - 1 end
		if input.down then dy = dy + 1 end
	end
	local len = math.sqrt(dx * dx + dy * dy)
	if len > 0 then
		dx, dy = dx / len, dy / len
		local chats = Combat.CHARACTER_SPEEDS[self.character or 0] or Combat.CHARACTER_SPEEDS[0]
		local speed = pl.focus and chats.focus or chats.orthogonal
		local multX = self.speedMultiplierX or 1.0
		local multY = self.speedMultiplierY or 1.0
		local dt = sim:gameSpeed()
		pl.x = pl.x + dx * speed * multX * dt
		pl.y = pl.y + dy * speed * multY * dt
	end
	local b = Combat.PLAYER_BOUNDS
	if pl.x < b.left then pl.x = b.left elseif pl.x > b.right then pl.x = b.right end
	if pl.y < b.top then pl.y = b.top elseif pl.y > b.bottom then pl.y = b.bottom end

	-- Option (orb) state machine with the 8-frame focusing transition.
	pl.optionPosition[1].x, pl.optionPosition[1].y = pl.x, pl.y
	pl.optionPosition[2].x, pl.optionPosition[2].y = pl.x, pl.y
	local offsetX, offsetY = 0.0, 0.0
	if (sim.power or 0) < Combat.LEVEL_1 then
		pl.optionState = Combat.OPTION_HIDDEN
	elseif pl.optionState == Combat.OPTION_HIDDEN then
		pl.optionState = Combat.OPTION_UNFOCUSED
	end

	local state = pl.optionState
	while true do
		if state == Combat.OPTION_HIDDEN then
			pl.focusTimer = 0
			break
		elseif state == Combat.OPTION_UNFOCUSED then
			offsetX, offsetY = 24.0, 0.0
			pl.focusTimer = 0
			if not pl.focus then break end
			state = Combat.OPTION_FOCUSING
		elseif state == Combat.OPTION_FOCUSING then
			pl.focusTimer = pl.focusTimer + 1
			local f = pl.focusTimer / Combat.FOCUS_DELAY
			offsetY = (1.0 - f) * 32.0 - 32.0
			f = f * f
			offsetX = -16.0 * f + 24.0
			if pl.focusTimer >= Combat.FOCUS_DELAY then state = Combat.OPTION_FOCUSED end
			if not pl.focus then
				state = Combat.OPTION_UNFOCUSING
				pl.focusTimer = Combat.FOCUS_DELAY - pl.focusTimer
			else
				break
			end
		elseif state == Combat.OPTION_FOCUSED then
			offsetX, offsetY = 8.0, -32.0
			pl.focusTimer = 0
			if pl.focus then break end
			state = Combat.OPTION_UNFOCUSING
		elseif state == Combat.OPTION_UNFOCUSING then
			pl.focusTimer = pl.focusTimer + 1
			local f = pl.focusTimer / Combat.FOCUS_DELAY
			offsetY = 32.0 * f - 32.0
			f = f * f
			f = 1.0 - f
			offsetX = -16.0 * f + 24.0
			if pl.focusTimer >= Combat.FOCUS_DELAY then state = Combat.OPTION_UNFOCUSED end
			if pl.focus then
				state = Combat.OPTION_FOCUSING
				pl.focusTimer = Combat.FOCUS_DELAY - pl.focusTimer
			else
				break
			end
		end
	end
	pl.optionState = state
	pl.optionPosition[1].x = pl.optionPosition[1].x - offsetX
	pl.optionPosition[2].x = pl.optionPosition[2].x + offsetX
	pl.optionPosition[1].y = pl.optionPosition[1].y + offsetY
	pl.optionPosition[2].y = pl.optionPosition[2].y + offsetY
	pl.optionPosition[1].z = 0.49
	pl.optionPosition[2].z = 0.49

	if input.shoot and not isMsgActive(self) then
		self:startFireBulletTimer()
	end
end

local function spawnBranch(self)
	local pl = self.sim.player
	pl.bulletGracePeriod = 90
	self.speedMultiplierX, self.speedMultiplierY = 1.0, 1.0
	pl.respawnTimer = 0
	if pl.stateTimer >= 30 then
		pl.state = Combat.PLAYER_STATE_INVULNERABLE
		pl.stateTimer = Combat.INVULN_TICKS
		pl.respawnTimer = 6
	end
end

-- Runs when respawnTimer reaches 0 after a hit: drop items and apply the
-- power penalty. The life is not deducted until the death animation ends.
function Combat:onRespawnTimerExpired()
	local sim, pl = self.sim, self.sim.player
	if pl.lives > 1 then
		self:spawnItem(pl.x, pl.y, Combat.ITEM_POWER_BIG, 2)
		for _ = 1, 5 do self:spawnItem(pl.x, pl.y, Combat.ITEM_POWER_SMALL, 2) end
		if (sim.power or 0) <= Combat.POWER_PER_LEVEL then
			sim.power = 0
		else
			sim.power = sim.power - Combat.POWER_PER_LEVEL
		end
	else
		for _ = 1, 5 do self:spawnItem(pl.x, pl.y, Combat.ITEM_FULL_POWER, 2) end
		sim.power = 0
		sim.livesEarned = -1
	end
	self:decreaseSubrank(1600)
end

-- Continue: revive the player in place with 3 lives without restarting the
-- stage, resetting score/power/position or touching the gameplay RNG. Uses the
-- normal respawn state machine so the next tick grants the source spawn
-- invulnerability/bullet-grace branch deterministically. Increments the run's
-- continue count (disqualifies the run from ranking).
--
-- Continue is a practice-only feature: a non-practice live run is refused
-- (opts.practice is Play's explicit practice marker; opts.replay is the
-- internal replay-playback auto-continue path for already-recorded continued
-- replays).
function Combat:continueRun(opts)
	local sim, pl = self.sim, self.sim.player
	if not pl or not pl.gameOver then return false end
	local practice = sim.practice == true
	if practice and T.Settings and T.Settings.GetPractice then
		-- The live practice toggle must still be on at the moment of revive
		-- (guards a practice run whose toggle was turned off mid-gameover).
		if T.Settings.GetPractice() ~= true then practice = false end
	end
	if not practice then
		local replayContinue = opts and opts.replay == true and sim.replayPlayback == true
		if not replayContinue then return false end
	end
	if opts and opts.practice == true and not practice then return false end
	pl.gameOver = false
	pl.lives = 3
	pl.bombs = self.startBombs
	pl.state = Combat.PLAYER_STATE_SPAWNING
	pl.stateTimer = 30
	pl.respawnTimer = 0
	pl.invulnerable = 0
	pl.bulletGracePeriod = 0
	sim.continues = (sim.continues or 0) + 1
	self:log("continue", { continues = sim.continues, lives = pl.lives })
	return true
end

-- Player::Die: mark dead; lives/bullets/power are handled by the state machine.
function Combat:die()
	local pl = self.sim.player
	if self.sim.spellcardInfo then self.sim.spellcardInfo.isCapturing = false end
	local pos = { x = pl.x, y = pl.y, z = 0 }
	self.sim:spawnParticles(12, pos, 1, 0xff4040ff) -- COLOR_NEONBLUE
	self.sim:spawnParticles(6, pos, 16, 0xffffffff)
	self.sim:playSfx(4) -- SOUND_PICHUN (Player::Die)
	self.deaths = self.deaths + 1
	self.hitsTaken = self.hitsTaken + 1
	pl.state = Combat.PLAYER_STATE_DEAD
	pl.stateTimer = 0
	self:log("player_hit", { lives = pl.lives - 1 })
end

function Combat:playerPreStep()
	local sim, pl = self.sim, self.sim.player
	-- GameManager (priority 4) runs before Player (7).
	sim._gmUpdatedThisTick = false
	sim:updateGameManager()
	sim._gmUpdatedThisTick = true
	if sim.isTimeStopped then
		local stoppedInput = sim.input or {}
		pl.prevBomb = stoppedInput.bomb and true or false
		return
	end
	self.bombRegions = {}
	self.cancelRegions = {}
	local input = sim.input or {}

	-- Bomb activation: rising edge, not during a dialogue, deathbomb window open.
	local bomb = self.bomb
	if bomb.active then
		self:bombCalc()
	elseif not isMsgActive(self) and pl.respawnTimer ~= 0 and pl.bombs > 0
		and input.bomb and not pl.prevBomb then
		pl.bombs = pl.bombs - 1
		self.bombsUsed = self.bombsUsed + 1
		bomb.active = true
		bomb.timer = 0
		bomb.duration = Combat.BOMB_START_DURATION
		bomb.started = false
		self:bombCalc()
		local info = sim.spellcardInfo
		if info then
			info.isCapturing = false
			self:decreaseSubrank(200)
			info.usedBomb = (info.isActive ~= 0)
		else
			self:decreaseSubrank(200)
		end
		self:log("bomb", { bombs = pl.bombs })
	end

	-- Player state machine.
	if pl.state == Combat.PLAYER_STATE_DEAD then
		if pl.respawnTimer ~= 0 then
			pl.respawnTimer = pl.respawnTimer - 1
			if pl.respawnTimer == 0 then self:onRespawnTimerExpired() end
		else
			if pl.stateTimer >= 30 then
				pl.state = Combat.PLAYER_STATE_SPAWNING
				pl.x, pl.y, pl.z = Combat.PLAYER_START_X, Combat.PLAYER_START_Y, 0.2
				pl.stateTimer = 0
				if pl.lives <= 1 then
					pl.lives = 0
					pl.gameOver = true
					self:log("game_over")
				else
					pl.lives = pl.lives - 1
					pl.bombs = self.startBombs
					spawnBranch(self)
				end
			end
		end
	elseif pl.state == Combat.PLAYER_STATE_SPAWNING then
		spawnBranch(self)
	end

	if pl.bulletGracePeriod ~= 0 then
		pl.bulletGracePeriod = pl.bulletGracePeriod - 1
		self:removeAllBullets(false)
	end

	if pl.state == Combat.PLAYER_STATE_INVULNERABLE then
		pl.stateTimer = pl.stateTimer - 1
		if pl.stateTimer <= 0 then
			pl.state = Combat.PLAYER_STATE_ALIVE
			pl.stateTimer = 0
		end
	else
		pl.stateTimer = pl.stateTimer + 1
	end
	pl.invulnerable = (pl.state == Combat.PLAYER_STATE_INVULNERABLE) and pl.stateTimer or 0

	if pl.state ~= Combat.PLAYER_STATE_DEAD and pl.state ~= Combat.PLAYER_STATE_SPAWNING then
		self:handlePlayerInputs(input)
	end

	self:updatePlayerBullets()

	pl.homingPosition.x, pl.homingPosition.y = -999.0, -999.0
	pl.homingPosition.z = 0

	self:updateFireBulletsTimer()
	pl.prevBomb = input.bomb and true or false
end

function Combat:bombCalc()
	local key = (self.character or 0) * 2 + (self.shotType or 0)
	if key == 1 then return self:bombReimuBCalc() end
	if key == 2 then return self:bombMarisaACalc() end
	if key == 3 then return self:bombMarisaBCalc() end
	return self:bombReimuACalc()
end

function Combat:bombReimuACalc()
	local sim, pl, bomb = self.sim, self.sim.player, self.bomb
	if bomb.timer >= bomb.duration then
		bomb.active = false
		return
	end
	if bomb.timer == 0 and not bomb.started then
		bomb.started = true
		bomb.duration = Combat.BOMB_DURATION
		pl.stateTimer = 360
		sim:playSfx(14) -- Gui::ShowBombNamePortrait SOUND_BOMB
		self:removeAllItems()
		for i = 0, Combat.REIMU_A_PROJECTILES - 1 do
			bomb.projectiles[i].state = 0
		end
		self:addCancelRegion(pl.x, pl.y, 256.0, 256.0)
	end
	if bomb.timer >= 60 and bomb.timer < 180 and (bomb.timer % 16) == 0 then
		local i = floor((bomb.timer - 60) / 16)
		if i ~= 0 then
			local p = bomb.projectiles[i]
			p.state = 1
			p.custom = 4.0
			p.x, p.y = pl.x, pl.y
			local angleX = sim:randomFloat(TWO_PI) - math.pi
			p.vx = cos(angleX) * p.custom
			p.vy = sin(angleX) * p.custom
			self.bombDamageDealt[i] = 0
			sim:playSfx(13) -- SOUND_BOMB_REIMU_A
		end
	end
	pl.state = Combat.PLAYER_STATE_INVULNERABLE
	local dt = sim:gameSpeed()
	for i = 0, Combat.REIMU_A_PROJECTILES - 1 do
		local p = bomb.projectiles[i]
		if p.state ~= 0 then
			if p.state == 1 then
				local pivotX, pivotY
				if pl.homingPosition.x > -100.0 then
					pivotX, pivotY = pl.homingPosition.x, pl.homingPosition.y
				else
					pivotX, pivotY = pl.x, pl.y
				end
				local dx, dy = pivotX - p.x, pivotY - p.y
				local vecLength = math.sqrt(dx * dx + dy * dy) / (p.custom / 8.0)
				if vecLength < 1.0 then vecLength = 1.0 end
				local vx = dx / vecLength + p.vx
				local vy = dy / vecLength + p.vy
				vecLength = math.sqrt(vx * vx + vy * vy)
				p.custom = math.min(vecLength, 10.0)
				if p.custom < 1.0 then p.custom = 1.0 end
				p.vx = vx * p.custom / vecLength
				p.vy = vy * p.custom / vecLength

				local regSize, regDamage, cancelSize = 48.0, 8, 48.0
				if (self.bombDamageDealt[i] or 0) >= 100 or bomb.timer >= bomb.duration - 30 then
					p.state = 2
					regSize, regDamage, cancelSize = 256.0, 200, 256.0
					sim:playSfx(15) -- SOUND_F
				end
				self:addBombRegion(i, p.x, p.y, regSize, regSize, regDamage)
				self:addCancelRegion(p.x, p.y, cancelSize, cancelSize)
			else
				p.state = p.state + 1
				if p.state >= 30 then p.state = 0 end
			end
			p.x = p.x + dt * p.vx
			p.y = p.y + dt * p.vy
		end
	end
	bomb.timer = bomb.timer + 1
end

-- BombData::BombReimuBCalc: four expanding screen-wide beams (two vertical,
-- two horizontal) sweeping out from the player over 140 ticks. The sprites'
-- ANM posOffset timelines (scripts 137..140: start moving at t=60, linear
-- 120-tick ±192 x / ±320 y) drive both the drawn beams and the hit regions.
local REIMUB_BOMB_SIZES = {
	[0] = { 62.0, 448.0 }, [1] = { 384.0, 62.0 },
	[2] = { 62.0, 448.0 }, [3] = { 384.0, 62.0 },
}
function Combat:bombReimuBCalc()
	local sim, pl, bomb = self.sim, self.sim.player, self.bomb
	if bomb.timer >= bomb.duration then
		bomb.active = false
		return
	end
	local t = bomb.timer
	if t == 0 and not bomb.started then
		bomb.started = true
		bomb.duration = 140
		pl.stateTimer = 200
		self:removeAllItems()
		sim:playSfx(6) -- SOUND_BOMB_REIMARI
		bomb.basePositions[0] = { x = pl.x, y = 224.0, z = 0.42 }
		bomb.basePositions[1] = { x = 192.0, y = pl.y, z = 0.415 }
		bomb.basePositions[2] = { x = pl.x, y = 224.0, z = 0.41 }
		bomb.basePositions[3] = { x = 192.0, y = pl.y, z = 0.405 }
	end
	local k = t - 60
	if k < 0 then k = 0 end
	local f = k / 120.0
	if f > 1 then f = 1 end
	local base = bomb.basePositions
	if base[0] then
		bomb.positions[0] = { x = base[0].x - 192.0 * f, y = base[0].y, z = base[0].z }
		bomb.positions[1] = { x = base[1].x, y = base[1].y - 320.0 * f, z = base[1].z }
		bomb.positions[2] = { x = base[2].x + 192.0 * f, y = base[2].y, z = base[2].z }
		bomb.positions[3] = { x = base[3].x, y = base[3].y + 320.0 * f, z = base[3].z }
	end
	if t >= 1 and (t % 2) == 1 and t < bomb.duration then
		for i = 0, 3 do
			local p = bomb.positions[i]
			local sz = REIMUB_BOMB_SIZES[i]
			if p and sz then
				self:addBombRegion(i, p.x, p.y, sz[1], sz[2], 8)
				self:addCancelRegion(p.x, p.y, sz[1], sz[2])
			end
		end
	end
	pl.state = Combat.PLAYER_STATE_INVULNERABLE
	bomb.timer = t + 1
end

-- BombData::BombMarisaACalc: eight coloured star sprites fly out in a ring at
-- speed 2, each a 128×128 (radius-64) damage/cancel region except every 3rd
-- tick (timer % 3 == 0), lasting 250 ticks.
function Combat:bombMarisaACalc()
	local sim, pl, bomb = self.sim, self.sim.player, self.bomb
	if bomb.timer >= bomb.duration then
		bomb.active = false
		return
	end
	local t = bomb.timer
	if t == 0 and not bomb.started then
		bomb.started = true
		bomb.duration = 250
		pl.stateTimer = 300
		self:removeAllItems()
		sim:playSfx(6) -- SOUND_BOMB_REIMARI
		bomb.count = 8
		for i = 0, 7 do
			bomb.positions[i] = { x = pl.x, y = pl.y, z = pl.z }
			bomb.velocities[i] = { x = 0, y = 0, z = 0 }
			local starAngle = i * TWO_PI / 8.0
			bomb.velocities[i].x = cos(starAngle) * 2.0
			bomb.velocities[i].y = sin(starAngle) * 2.0
			bomb.velocities[i].z = 0.0
		end
	elseif t >= 1 then
		local dt = sim:gameSpeed()
		for i = 0, 7 do
			local p, v = bomb.positions[i], bomb.velocities[i]
			if p and v then
				p.x = p.x + v.x * dt
				p.y = p.y + v.y * dt
			end
			if t < bomb.duration and (t % 3) ~= 0 and p then
				self:addBombRegion(i, p.x, p.y, 128.0, 128.0, 8)
				self:addCancelRegion(p.x, p.y, 128.0, 128.0)
			end
		end
	end
	pl.state = Combat.PLAYER_STATE_INVULNERABLE
	bomb.timer = t + 1
end

-- BombData::BombMarisaBCalc: Master Spark, a full-width beam from the top of
-- the playfield to the player's current y, active except every 4th tick, for
-- 300 ticks; player movement is slowed to 30% while active.
function Combat:bombMarisaBCalc()
	local sim, pl, bomb = self.sim, self.sim.player, self.bomb
	if bomb.timer >= bomb.duration then
		bomb.active = false
		self.speedMultiplierX, self.speedMultiplierY = 1.0, 1.0
		return
	end
	local t = bomb.timer
	if t == 0 and not bomb.started then
		bomb.started = true
		bomb.duration = 300
		pl.stateTimer = 360
		self:removeAllItems()
		sim:playSfx(19) -- SOUND_BOMB_MARISA_B
		bomb.count = 4
		for i = 0, 3 do
			bomb.positions[i] = { x = pl.x, y = pl.y, z = pl.z }
		end
		self.speedMultiplierX, self.speedMultiplierY = 0.3, 0.3
	elseif t >= 1 then
		for i = 0, 3 do
			bomb.positions[i] = { x = pl.x, y = pl.y, z = pl.z }
		end
		if t < bomb.duration and (t % 4) ~= 0 then
			local cy = pl.y / 2.0
			self:addBombRegion(0, 192.0, cy, 384.0, pl.y, 12)
			self:addCancelRegion(192.0, cy, 384.0, pl.y)
		end
	end
	pl.state = Combat.PLAYER_STATE_INVULNERABLE
	bomb.timer = t + 1
end

-- Player::FireSingleBullet. For BULLET_TYPE_LASER the entry's bulletFrame is
-- the laserTimer slot index (0/1) and firing only happens when that timer is
-- zero; otherwise the entry fires when timer % waitBetweenBullets == frame.
function Combat:spawnPlayerBullet(entry)
	local pl = self.sim.player
	if #self.playerBullets >= Combat.MAX_PLAYER_BULLETS then return false end
	local wait, frame, ox, oy, angle, speed, dmg, spawnIdx, btype =
		entry[1], entry[2], entry[3], entry[4], entry[5], entry[6], entry[7], entry[8], entry[9]
	local scriptId, soundIdx = entry[10] or 64, entry[11] or -1
	local sizeX, sizeY = entry[12] or Combat.PLAYER_BULLET_SIZE, entry[13] or Combat.PLAYER_BULLET_SIZE
	local spriteW, spriteH = entry[14] or Combat.PLAYER_BULLET_SPRITE_SIZE, entry[15] or Combat.PLAYER_BULLET_SPRITE_SIZE
	if btype == Combat.PLAYER_BULLET_LASER then
		local slot = frame or 0
		if (self.laserTimers[slot] or 0) ~= 0 then return false end
		self.laserTimers[slot] = wait
	end
	local px, py
	if spawnIdx == 0 then
		px, py = pl.x, pl.y
	else
		local opt = pl.optionPosition[spawnIdx] or pl
		px, py = opt.x, opt.y
	end
	px, py = px + ox, py + oy
	local b = {
		x = px, y = py, z = 0.495,
		size = sizeX, sizeX = sizeX, sizeY = sizeY,
		angle = angle, direction = angle, speed = speed,
		vx = cos(angle) * speed, vy = sin(angle) * speed,
		damage = dmg, bulletType = btype, spawnIdx = spawnIdx,
		spriteScript = scriptId, scriptId = scriptId, soundIdx = soundIdx,
		spriteW = spriteW, spriteH = spriteH,
		frame = frame, laserFrame = (btype == Combat.PLAYER_BULLET_LASER) and frame or nil,
		sidewaysMotion = (btype == Combat.PLAYER_BULLET_LASER) and ox or nil,
		lifetime = 0, age = 0, active = true, state = "fired", hit = false,
		collidedTicks = 0, homing = (btype == Combat.PLAYER_BULLET_HOMING),
		spriteInterrupt = 0,
	}
	self.playerBullets[#self.playerBullets + 1] = b
	if spawnIdx == 0 then
		pl.shotsFired = pl.shotsFired + 1
		self.shotsFired = self.shotsFired + 1
	else
		self.optionShotsFired = self.optionShotsFired + 1
	end
	if soundIdx >= 0 then
		self.sim:playSfx(soundIdx)
	end
	return true
end

-- Player::SpawnBullets: walk the current power level's entries in order and
-- spawn every entry due on this timer (lasers use their per-orb timers).
function Combat:spawnPlayerBullets(timer)
	local power = self.sim.power or 0
	local levels = Combat.SHOT_LEVELS[self.shotKey or 0] or Combat.REIMUA_LEVELS
	local idx = 1
	while idx < #levels and power >= levels[idx].nextPowerThreshold do idx = idx + 1 end
	local entries = levels[idx].entries
	for i = 1, #entries do
		local e = entries[i]
		local due
		if e[9] == Combat.PLAYER_BULLET_LASER then
			due = ((self.laserTimers[e[2] or 0] or 0) == 0)
		else
			due = (timer % e[1]) == e[2]
		end
		if due then
			if not self:spawnPlayerBullet(e) then break end
		end
	end
end

function Combat:updateFireBulletsTimer()
	local pl = self.sim.player
	if pl.shotTimer < 0 then return end
	if pl.shotTimer ~= pl.shotTimerPrev then
		-- Player::UpdateFireBulletsTimer: MarisaB does not spawn shots while a
		-- bomb (Master Spark) is active, though the 30-tick timer still runs.
		local blockMarisaB = self.bomb.active and (self.character == 1 and self.shotType == 1)
		if not blockMarisaB then
			self:spawnPlayerBullets(pl.shotTimer)
		end
	end
	pl.shotTimerPrev = pl.shotTimer
	pl.shotTimer = pl.shotTimer + 1
	if pl.shotTimer >= Combat.SHOT_TIMER_MAX
		or pl.state == Combat.PLAYER_STATE_DEAD or pl.state == Combat.PLAYER_STATE_SPAWNING then
		pl.shotTimer = -1
	end
end

local function inBoundsSize(x, y, w, h)
	local halfW, halfH = w / 2, h / 2
	if x + halfW < 0 or x - halfW > Sim.PLAYFIELD_W then return false end
	if y + halfH < 0 or y - halfH > Sim.PLAYFIELD_H then return false end
	return true
end

-- Player::UpdatePlayerBullets: move player bullets, steer homing amulets,
-- accelerate Marisa's missiles, keep MarisaB orb lasers attached to the orbs
-- and retire bullets that leave the field or finish their ANM script.
function Combat:updatePlayerBullets()
	local sim, pl = self.sim, self.sim.player
	for slot = 0, 1 do
		if (self.laserTimers[slot] or 0) ~= 0 then
			self.laserTimers[slot] = self.laserTimers[slot] - 1
		end
	end
	local kept = {}
	local dt = sim:gameSpeed()
	for i = 1, #self.playerBullets do
		local b = self.playerBullets[i]
		if b.active then
			local remove = false
			if b.bulletType == Combat.PLAYER_BULLET_HOMING then
				if b.state == "fired" then
					if pl.homingPosition.x > -100.0 and b.lifetime < 40 then
						local vectorX = pl.homingPosition.x - b.x
						local vectorY = pl.homingPosition.y - b.y
						local vecLength = math.sqrt(vectorX * vectorX + vectorY * vectorY) / (b.speed / 4.0)
						if vecLength < 1.0 then vecLength = 1.0 end
						vectorX = vectorX / vecLength + b.vx
						vectorY = vectorY / vecLength + b.vy
						vecLength = math.sqrt(vectorX * vectorX + vectorY * vectorY)
						b.speed = math.min(vecLength, 10.0)
						if b.speed < 1.0 then b.speed = 1.0 end
						b.vx = vectorX * b.speed / vecLength
						b.vy = vectorY * b.speed / vecLength
					else
						if b.speed < 10.0 then
							b.speed = b.speed + 1.0 / 3.0
							local vecLength = math.sqrt(b.vx * b.vx + b.vy * b.vy)
							b.vx = b.vx * b.speed / vecLength
							b.vy = b.vy * b.speed / vecLength
						end
					end
				end
			elseif b.bulletType == Combat.PLAYER_BULLET_ACCELERATE then
				if b.state == "fired" then b.vy = b.vy - 0.3 end
			elseif b.bulletType == Combat.PLAYER_BULLET_LASER then
				local slot = b.laserFrame or 0
				local timerVal = self.laserTimers[slot] or 0
				if timerVal == 70 or timerVal == 1 then
					b.spriteInterrupt = (b.spriteInterrupt or 0) + 1
				end
				local opt = pl.optionPosition[b.spawnIdx] or pl
				b.x = opt.x + (b.sidewaysMotion or 0)
				b.y = opt.y / 2.0
				b.z = 0.44
				b.sizeY = b.y * 2.0
				b.scaleY = (b.y * 2.0) / 14.0
				if b.y == 0 then
					-- Source leaves bullet->position.y at 0 / scale 0 in this edge case.
				end
			end
			b.x = b.x + b.vx * dt
			b.y = b.y + b.vy * dt
			b.age = b.lifetime
			if b.state == "collided" then b.collidedTicks = (b.collidedTicks or 0) + 1 end
			if b.bulletType == Combat.PLAYER_BULLET_LASER then
				if b.lifetime >= Combat.PLAYER_LASER_DURATION - 1 then remove = true end
			elseif not inBoundsSize(b.x, b.y, b.spriteW or Combat.PLAYER_BULLET_SPRITE_SIZE,
					b.spriteH or Combat.PLAYER_BULLET_SPRITE_SIZE) then
				remove = true
			elseif b.bulletType == Combat.PLAYER_BULLET_ACCELERATE and b.state == "collided"
				and (b.collidedTicks or 0) >= 20 then
				remove = true
			end
			if remove then
				b.active = false
			else
				b.lifetime = b.lifetime + 1
				kept[#kept + 1] = b
			end
		end
	end
	self.playerBullets = kept
end

function Combat:resetItems()
	-- Items on screen are not cleared on death in the original.
end

------------------------------------------------------------------------ items
-- ItemManager: 513-slot pool, state 0 falling, 1 magneted, 2 player-death
-- animation (random target over 60 ticks). C.items mirrors active slots in slot
-- order for tests/render; C.itemSlots preserves the oracle trace ordering.
function Combat:syncItems()
	local list = {}
	local slots = self.itemSlots
	for i = 1, #slots do
		local it = slots[i]
		if it and it.active then list[#list + 1] = it end
	end
	self.items = list
end

function Combat:spawnItem(x, y, itemType, state)
	state = state or 0
	local slots = self.itemSlots
	local item
	for _ = 1, 512 do
		self.nextItemIndex = (self.nextItemIndex % 512) + 1
		local idx = self.nextItemIndex
		item = slots[idx]
		if not item then
			item = { active = false }
			slots[idx] = item
		end
		if not item.active then break end
		item = nil
	end
	if not item then return nil end
	local now = self.sim.timelineTime
	item.active = true
	item.x, item.y, item.z = x, y, 0
	item.type = itemType
	item.state = state
	item.timer = 0
	item.startX, item.startY, item.startZ = 0, -2.2, 0
	item.targetX, item.targetY, item.targetZ = 0, 0, 0
	item.age = 0
	if state == 2 then
		local sim = self.sim
		item.targetX = toF32(toF32(sim:randomFloat(1) * 288.0) + 48.0)
		item.targetY = toF32(toF32(sim:randomFloat(1) * 192.0) - 64.0)
		item.startX, item.startY, item.startZ = toF32(x), toF32(y), 0
	end
	self.itemsDropped = self.itemsDropped + 1
	self:syncItems()
	return item
end

function Combat:increaseSubrank(amount)
	local sim = self.sim
	self.subRank = self.subRank + amount
	while self.subRank >= 100 do
		sim.rank = sim.rank + 1
		self.subRank = self.subRank - 100
	end
	local info = Combat.DIFFICULTY_RANK[(sim.difficulty or 1) + 1] or Combat.DIFFICULTY_RANK[2]
	if sim.rank > info.max then sim.rank = info.max end
end

function Combat:decreaseSubrank(amount)
	local sim = self.sim
	self.subRank = self.subRank - amount
	while self.subRank < 0 do
		sim.rank = sim.rank - 1
		self.subRank = self.subRank + 100
	end
	local info = Combat.DIFFICULTY_RANK[(sim.difficulty or 1) + 1] or Combat.DIFFICULTY_RANK[2]
	if sim.rank < info.min then sim.rank = info.min end
end

local function pointItemScore(difficulty, y)
	local top, bottom, slope
	if difficulty == 2 then top, bottom, slope = 150000, 100000, 180
	elseif difficulty == 3 then top, bottom, slope = 200000, 150000, 270
	elseif difficulty == 4 then top, bottom, slope = 300000, 200000, 400
	else top, bottom, slope = 100000, 60000, 100 end
	if y < 128 then return top end
	local iy = floor(y)
	return bottom - (iy - 128) * slope
end

local POWER_THRESHOLDS = { 8, 16, 32, 48, 64, 80, 96, 128 }
local function crossedPowerThreshold(oldPower, newPower)
	if newPower <= oldPower then return false end
	for i = 1, #POWER_THRESHOLDS do
		local t = POWER_THRESHOLDS[i]
		if oldPower < t and newPower >= t then return true end
	end
	return false
end

function Combat:collectItem(item)
	local sim, pl = self.sim, self.sim.player
	local oldPower = sim.power or 0
	local t = item.type
	if t == Combat.ITEM_POWER_SMALL then
		if (sim.power or 0) >= Combat.MAX_POWER then
			self.powerItemCount = math.min(30, self.powerItemCount + 1)
			sim.score = sim.score + Combat.POWER_ITEM_SCORE[self.powerItemCount + 1]
		else
			self.powerItemCount = 0
			sim.power = math.min(Combat.MAX_POWER, (sim.power or 0) + 1)
			if sim.power >= Combat.MAX_POWER then
				self:removeAllBullets(true)
			end
			sim.score = sim.score + 10
		end
		self:increaseSubrank(1)
	elseif t == Combat.ITEM_POINT then
		local score = pointItemScore(sim.difficulty, item.y)
		sim.score = sim.score + score
		self:increaseSubrank(item.y < 128 and 30 or 3)
		sim.pointItems = (sim.pointItems or 0) + 1
	elseif t == Combat.ITEM_POWER_BIG then
		if (sim.power or 0) >= Combat.MAX_POWER then
			self.powerItemCount = math.min(30, self.powerItemCount + 8)
			sim.score = sim.score + Combat.POWER_ITEM_SCORE[self.powerItemCount + 1]
		else
			sim.power = math.min(Combat.MAX_POWER, (sim.power or 0) + 8)
			if sim.power >= Combat.MAX_POWER then
				self:removeAllBullets(true)
			end
			sim.score = sim.score + 10
		end
	elseif t == Combat.ITEM_BOMB then
		if pl.bombs < 8 then pl.bombs = pl.bombs + 1 end
		self:increaseSubrank(5)
	elseif t == Combat.ITEM_FULL_POWER then
		if (sim.power or 0) < Combat.MAX_POWER then
			self:removeAllBullets(true)
		end
		sim.power = Combat.MAX_POWER
		sim.score = sim.score + 1000
	elseif t == Combat.ITEM_LIFE then
		if (pl.lives - 1) < 8 then pl.lives = pl.lives + 1 end
		self:increaseSubrank(200)
	elseif t == Combat.ITEM_POINT_BULLET then
		local score = floor((sim.graze or 0) / 3) * 10 + 500
		if self.bomb.active then score = 100 end
		sim.score = sim.score + score
	end
	-- ItemManager sound cues: power-up on a threshold/full-power change,
	-- 1UP on a life item, and item00 once per tick when anything is picked up.
	if t == Combat.ITEM_POWER_SMALL or t == Combat.ITEM_POWER_BIG then
		if crossedPowerThreshold(oldPower, sim.power or 0) then sim:playSfx(31) end
	elseif t == Combat.ITEM_FULL_POWER then
		if oldPower < Combat.MAX_POWER then sim:playSfx(31) end
	elseif t == Combat.ITEM_LIFE then
		sim:playSfx(28)
	end
	sim:playSfx(21)
	item.active = false
	self.itemsCollected = self.itemsCollected + 1
	sim.itemsCollected = (sim.itemsCollected or 0) + 1
	self:log("item_collected", { itemType = t, power = sim.power })
end

function Combat:updateItems()
	local sim, pl = self.sim, self.sim.player
	local dt = sim:gameSpeed()
	local slots = self.itemSlots
	local changed = false
	for i = 1, #slots do
		local item = slots[i]
		if item and item.active then
			local skipMovement = false
			local dtF = toF32(dt)
			if item.state == 2 then
				if item.timer < 60 then
					-- ItemManager state-2 interpolation is f32 throughout; the
					-- rounding decides exact item-box boundary collisions.
					local f = toF32(toF32(item.timer) / 60.0)
					local omf = toF32(1.0 - f)
					item.x = toF32(toF32(item.targetX * f) + toF32(item.startX * omf))
					item.y = toF32(toF32(item.targetY * f) + toF32(item.startY * omf))
					skipMovement = true
				elseif item.timer == 60 then
					item.startX, item.startY, item.startZ = 0, 0, 0
				end
			else
				if item.state == 1 or ((sim.power or 0) >= Combat.MAX_POWER and pl.y < 128) then
					local dx, dy = pl.x - item.x, pl.y - item.y
					local ang = (dx == 0 and dy == 0) and HALF_PI or atan2(dy, dx)
					item.startX = toF32(cos(ang) * 8.0)
					item.startY = toF32(sin(ang) * 8.0)
					item.state = 1
				else
					item.startX = 0
					item.startZ = 0
					if item.startY < -2.2 then item.startY = -2.2 end
				end
			end
			if not skipMovement then
				item.x = toF32(item.x + toF32(item.startX * dtF))
				item.y = toF32(item.y + toF32(item.startY * dtF))
			end
			if not skipMovement and item.y >= Sim.PLAYFIELD_H + 16 then
				item.active = false
				self:decreaseSubrank(3)
				changed = true
			else
				if not skipMovement and item.startY < 3.0 then
					item.startY = toF32(item.startY + toF32(dtF * 0.03))
				elseif not skipMovement then
					item.startY = 3.0
				end
				local canCollect = (pl.state == Combat.PLAYER_STATE_ALIVE or pl.state == Combat.PLAYER_STATE_INVULNERABLE)
				if canCollect and centerBoxesOverlap(pl.x, pl.y, 24, 24, item.x, item.y, 16, 16) then
					self:collectItem(item)
					changed = true
				else
					item.age = item.age + 1
					item.timer = item.timer + dt
				end
			end
		end
	end
	if changed then self:syncItems() end
end

------------------------------------------------------------------------ damage / death
function Combat:clearBoss(enemy)
	local sim = self.sim
	local id = enemy.bossId
	-- EnemyManager death switches clear the GUI boss-present flag; the
	-- bosses[] pointer is cleared only by the ECL BOSS_SET(-1) instruction.
	sim.bossPresent = false
	sim.events[#sim.events + 1] = { type = "boss_cleared", tick = sim.timelineTime, gameTick = sim.tick, id = id, enemy = enemy }
end

local RANDOM_ITEMS = {
	0, 0, 1, 0, 1, 0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 0,
	1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1, 1, 0, 2,
}

-- EnemyManager death item drop + its particle calls (order and counts match
-- the source: item/effect RNG draws are observable in the oracle trace).
function Combat:dropForEnemy(enemy, hitByBomb, particles)
	local sim = self.sim
	local drop = enemy.itemDrop
	local pos = enemy.position
	local spark = (enemy.deathSparkParticle or 0) + 4
	local state = hitByBomb and 1 or 0
	if drop ~= nil and drop >= 0 then
		if particles then sim:spawnParticles(spark, pos, 3, 0) end
		self:spawnItem(pos.x, pos.y, drop, state)
	elseif drop == -1 then
		if (self.randomItemSpawnIndex % 3) == 0 then
			if particles then sim:spawnParticles(spark, pos, 6, 0) end
			local itemType = RANDOM_ITEMS[(self.randomItemTableIndex % #RANDOM_ITEMS) + 1]
			self:spawnItem(pos.x, pos.y, itemType, state)
			self.randomItemTableIndex = self.randomItemTableIndex + 1
			if self.randomItemTableIndex >= #RANDOM_ITEMS then self.randomItemTableIndex = 0 end
		end
		self.randomItemSpawnIndex = self.randomItemSpawnIndex + 1
	end
end

function Combat:startDeathCallback(enemy, sub)
	local sim = self.sim
	if sub ~= nil and sub >= 0 then
		sim:resetRank(enemy)
		enemy.stackDepth = 0
		Ecl.SetContextSub(enemy, sub, sim.engine)
		enemy.deathCallbackSub = Sim.NO_SUB
		-- CallEclSub only rewrites subId/time/instr; funcSetFunc persists.
		return true
	end
	enemy.deathCallbackSub = Sim.NO_SUB
	return false
end

-- Mirrors the four EnemyDeathMode cases in EnemyManager_OnUpdate. Stage 1's
-- final boss relies on mode 2 (DropItemsOnly): its first "death" runs Sub16,
-- which restores 7,500 HP and continues the fight. Interaction and boss
-- presence must therefore stay enabled for that mode; only the true death
-- (mode 3, Sub17) clears the boss and releases the stage.
function Combat:handleEnemyDeath(enemy, hitByBomb)
	if enemy._deathHandled or enemy._terminalDeath then return end
	if not enemy.flags.isInteractable then return end
	local sim = self.sim
	local mode = enemy.flags.deathMode or 0
	enemy.lifeCallbackThreshold = -1
	enemy.timerCallbackThreshold = -1
	enemy._deathCount = (enemy._deathCount or 0) + 1
	local pos = enemy.position
	local deathAnm1 = enemy.deathParticle or 0
	local spark = (enemy.deathSparkParticle or 0) + 4
	sim:playSfx(2) -- EnemyManager death sound (SOUND_2/3 share enep00)
	local function spawnCommonDeathParticles()
		sim:spawnParticles(deathAnm1, pos, 1, 0xffffffff)
		sim:spawnParticles(spark, pos, 4, 0xffffffff)
	end

	if mode == 3 then -- EnemyDeath_SetHpTo1: terminal death animation (Sub17)
		enemy.life = 1
		enemy.flags.isDamageable = false
		-- Source death case 3 leaves flags.unk6 (interactable) set, so the
		-- damage/score/particle pass continues during the terminal animation.
		enemy.flags.deathMode = 0
		-- Mode 3 does not retire the enemy: it stays interactable and can
		-- trigger the normal death path again when its script sets life 0.
		sim:spawnParticles(deathAnm1, pos, 1, 0xffffffff)
		sim:spawnParticles(deathAnm1, pos, 1, 0xffffffff)
		sim:spawnParticles(deathAnm1, pos, 1, 0xffffffff)
		spawnCommonDeathParticles()
		-- Source death case 3 does not add enemy.score (only modes 0/1).
		if enemy.flags.isBoss then
			self:clearBoss(enemy)
		end
		self:log("enemy_killed", {
			enemy = enemy, subId = enemy.subId, x = pos.x, y = pos.y,
			drop = enemy.itemDrop, mode = 3,
		})
		self:startDeathCallback(enemy, enemy.deathCallbackSub)
		return
	end

	if mode == 2 then -- EnemyDeath_DropItemsOnly: revival/final-words path
		enemy.flags.isDamageable = false -- block leftover player bullets this tick until the callback runs
		self:dropForEnemy(enemy, hitByBomb, true)
		spawnCommonDeathParticles()
		if enemy.flags.isBoss and not sim.spellcardActive then self:despawnBullets(false) end
		self:log("enemy_depleted", {
			enemy = enemy, subId = enemy.subId, x = enemy.position.x, y = enemy.position.y,
			drop = enemy.itemDrop, mode = 2,
		})
		if self:startDeathCallback(enemy, enemy.deathCallbackSub) then
			return
		end
		-- No callback script: treat as terminal so the enemy cannot loop at 0 HP.
		enemy.flags.isInteractable = false
		enemy._deathHandled = true
		enemy._terminalDeath = true
		sim.score = sim.score + (enemy.score or 0)
		if enemy.flags.isBoss then self:clearBoss(enemy) end
		self.enemiesKilled = self.enemiesKilled + 1
		sim:DespawnEnemy(enemy, "killed")
		return
	end

	-- Modes 0 (despawn, no callback) and 1 (disable interaction, callback animation).
	enemy._deathHandled = true
	enemy._terminalDeath = true
	enemy.flags.isInteractable = false
	sim.score = sim.score + (enemy.score or 0)
	if enemy.flags.isBoss then self:clearBoss(enemy) end
	self:dropForEnemy(enemy, hitByBomb, true)
	spawnCommonDeathParticles()
	if enemy.flags.isBoss and not sim.spellcardActive then self:despawnBullets(false) end
	self.enemiesKilled = self.enemiesKilled + 1
	self:log("enemy_killed", {
		enemy = enemy, subId = enemy.subId, x = enemy.position.x, y = enemy.position.y,
		drop = enemy.itemDrop, mode = mode,
	})
	if mode == 1 and self:startDeathCallback(enemy, enemy.deathCallbackSub) then
		return
	end
	sim:DespawnEnemy(enemy, "killed")
end

-- A stage clears once the timeline is exhausted, no boss remains present and
-- every surviving enemy is only playing a terminal death animation.
function Combat:StageClearReady()
	local sim = self.sim
	if sim.timelineIndex <= #sim.timeline then return false end
	if sim.bossPresent then return false end
	for i = 1, #sim.enemies do
		local e = sim.enemies[i]
		if not e._dead and not e._terminalDeath then return false end
	end
	return true
end

-- Player::CheckGraze: expanded bullet box checks bomb cancel regions first,
-- then graze (which also scores 500). Dead/spawning players cannot graze.
function Combat:checkGraze(b)
	local pl, sim = self.sim.player, self.sim
	local gs = b.grazeSize or Combat.BULLET_HIT_SIZE
	local half = gs / 2 + Combat.GRAZE_MARGIN
	local gx, gy = b.x, b.y
	for i = 1, #self.cancelRegions do
		local r = self.cancelRegions[i]
		local rw, rh = r.w or r.size, r.h or r.size
		if centerBoxesOverlap(gx, gy, half * 2, half * 2, r.x, r.y, rw, rh) then
			return "cancel"
		end
	end
	if pl.state == Combat.PLAYER_STATE_DEAD or pl.state == Combat.PLAYER_STATE_SPAWNING then
		return "none"
	end
	local ph = Combat.PLAYER_HITBOX_HALF * 2
	if not centerBoxesOverlap(gx, gy, half * 2, half * 2, pl.x, pl.y, ph, ph) then return "none" end
	-- Player::ScoreGraze: 1.02b+ only counts graze while not bombing, but score
	-- is always added.
	self:scoreGraze((pl.x + b.x) / 2, (pl.y + b.y) / 2)
	return "graze"
end

-- Player::CheckCollision: cancel regions first (COLLISION_GRAZE), then the
-- 2.5x2.5 px player hitbox (COLLISION_HIT).
function Combat:checkCollision(b)
	local pl = self.sim.player
	local gs = b.grazeSize or Combat.BULLET_HIT_SIZE
	for i = 1, #self.cancelRegions do
		local r = self.cancelRegions[i]
		local rw, rh = r.w or r.size, r.h or r.size
		if centerBoxesOverlap(b.x, b.y, gs, gs, r.x, r.y, rw, rh) then
			return "cancel"
		end
	end
	local ph = Combat.PLAYER_HITBOX_HALF * 2
	if centerBoxesOverlap(b.x, b.y, gs, gs, pl.x, pl.y, ph, ph) then return "hit" end
	return "none"
end

-- EnemyManager's Player::CalcDamageToEnemy call for one enemy. Marks fired
-- player bullets as collided (they stay until the end of the damage pass) and
-- accumulates bomb-region damage.
function Combat:calcDamageToEnemy(enemy)
	local pl = self.sim.player
	local ep = enemy.position
	local esx = enemy.hitboxSize.x or 12
	local esy = enemy.hitboxSize.y or 12
	local damage = 0
	local hitByBomb = false
	for i = 1, #self.playerBullets do
		local b = self.playerBullets[i]
		if b.active and (b.state == "fired" or b.bulletType == Combat.PLAYER_BULLET_ACCELERATE) then
			local bsx = b.sizeX or Combat.PLAYER_BULLET_SIZE
			local bsy = b.sizeY or Combat.PLAYER_BULLET_SIZE
			if centerBoxesOverlap(b.x, b.y, bsx, bsy, ep.x, ep.y, esx, esy) then
				if not self.bomb.active then
					damage = damage + b.damage
				else
					local d = floor(b.damage / 3)
					if d == 0 then d = 1 end
					damage = damage + d
				end
				if b.bulletType == Combat.PLAYER_BULLET_ACCELERATE then
					b.damage = floor(b.damage / 4)
					if b.damage == 0 then b.damage = 1 end
					if not b.sizeUpdated then
						b.sizeUpdated = true
						local scriptId = b.spriteScript or 65
						local sz = (scriptId == 65 and 32.0) or (scriptId == 66 and 42.0) or (scriptId == 67 and 48.0) or (scriptId == 68 and 48.0) or 32.0
						b.sizeX, b.sizeY = sz, sz
					end
					if b.lifetime % 6 == 0 then
						self.sim:spawnParticles(5, { x = b.x, y = b.y, z = 0 }, 1, 0)
					end
				end
				if b.bulletType ~= Combat.PLAYER_BULLET_LASER then
					if b.state == "fired" then
						self.sim:spawnParticles(5, { x = b.x, y = b.y, z = 0 }, 1, 0)
						-- Source switches the bullet to its collision script
						-- (+0x20: 64->96 main, 65->97, 66->98, 67->99,
						-- 68->100) and slows it to 1/8 velocity.
						self.collisionCues[#self.collisionCues + 1] = {
							tick = self.sim.timelineTime, gameTick = self.sim.tick,
							x = b.x, y = b.y,
							vx = b.vx / 8.0, vy = b.vy / 8.0,
							script = (b.spriteScript or 64) + 32,
						}
					end
					b.state = "collided"
					b.hit = true
					b.vx = b.vx / 8.0
					b.vy = b.vy / 8.0
				else
					self.particleTimer = self.particleTimer + 1
					if self.particleTimer % 8 == 0 then
						self.sim:spawnParticles(5, { x = b.x, y = ep.y, z = 0 }, 1, 0)
					end
				end
			end
		end
	end
	for i = 1, #self.bombRegions do
		local r = self.bombRegions[i]
		local rw, rh = r.w or r.size or 0, r.h or r.size or 0
		if rw > 0 and rh > 0 and centerBoxesOverlap(r.x, r.y, rw, rh, ep.x, ep.y, esx, esy) then
			damage = damage + r.damage
			self.bombDamageDealt[r.index] = (self.bombDamageDealt[r.index] or 0) + r.damage
			if self.bomb.active then hitByBomb = true end
			self.particleTimer = self.particleTimer + 1
			if self.particleTimer % 4 == 0 then
				self.sim:spawnParticles(3, { x = ep.x, y = ep.y, z = 0 }, 1, 0)
			end
		end
	end
	return damage, hitByBomb
end

-- Player::CalcKillBoxCollision for enemy body contact: returns 2 when a bomb
-- region covers the hitbox, 1 on a player-hitbox overlap (Die when ALIVE), 0
-- otherwise.
function Combat:calcKillBoxCollision(enemy)
	local sim, pl = self.sim, self.sim.player
	local esx = (enemy.hitboxSize.x or 12) * (1.0 / 1.5)
	local esy = (enemy.hitboxSize.y or 12) * (1.0 / 1.5)
	local ep = enemy.position
	for i = 1, #self.bombRegions do
		local r = self.bombRegions[i]
		local rw, rh = r.w or r.size or 0, r.h or r.size or 0
		if rw > 0 and rh > 0 and centerBoxesOverlap(r.x, r.y, rw, rh, ep.x, ep.y, esx, esy) then
			return 2
		end
	end
	local ph = Combat.PLAYER_HITBOX_HALF * 2
	if not centerBoxesOverlap(pl.x, pl.y, ph, ph, ep.x, ep.y, esx, esy) then
		return 0
	end
	if pl.state ~= Combat.PLAYER_STATE_ALIVE then
		return 1
	end
	if self.godMode then
		self.hitsTaken = self.hitsTaken + 1
		pl.invulnerable = 5
		return 1
	end
	self:die()
	return 1
end

-- EnemyManager per-enemy damage pass. Source EnemyManager processes each
-- enemy's movement/ECL and then immediately its contact/damage/death before
-- moving to the next slot; Sim:Step calls this inside its ascending-slot loop
-- so RNG consumption (hit particles, drops) interleaves identically.
function Combat:applyEnemyDamage(enemy)
	if enemy._dead or not enemy.flags.isInteractable
		or not enemy.flags.hasBeenInBounds or enemy.flags.isInvisible then
		return
	end
	local sim, pl = self.sim, self.sim.player
	-- Enemy body contact (EnemyManager flags.unk7/unk8/unk15 block):
	-- CalcKillBoxCollision shrinks the enemy hitbox by 1.5; contact
	-- kills the player (unless a bomb region covers the enemy) and
	-- subtracts 10 life from non-boss interactable enemies.
	if enemy.flags.hasBeenInBounds and not enemy.flags.isInvisible
		and enemy.flags.hasContactHitbox then
		local contact = self:calcKillBoxCollision(enemy)
		if contact == 1 and enemy.flags.isInteractable and not enemy.flags.isBoss then
			local before = enemy.life
			enemy.life = enemy.life - 10
			if enemy.life < before then
				enemy.hitFlash = 4
				sim:playSfx(20)
			end
		end
	end
	local damage, hitByBomb = self:calcDamageToEnemy(enemy)
	if damage >= 70 then damage = 70 end
	sim.score = sim.score + floor(damage / 5) * 10
	local spell = sim.spellcardInfo
	if spell and spell.isActive ~= 0 then
		if not hitByBomb then
			if damage > 7 then damage = floor(damage / 7)
			elseif damage ~= 0 then damage = 1 end
		elseif spell.usedBomb then
			if damage > 3 then damage = floor(damage / 3)
			elseif damage ~= 0 then damage = 1 end
		else
			damage = 0
		end
	end
	local lifeBeforeDmg = enemy.life
	if enemy.flags.isDamageable then
		enemy.life = enemy.life - damage
	end
	if enemy.life < lifeBeforeDmg then
		enemy.hitFlash = 4
		sim:playSfx(20) -- SOUND_TOTAL_BOSS_DEATH (damage00.wav hit cue)
	end
	if damage > 0 then
		self:log("enemy_hit", { enemy = enemy, damage = damage, life = enemy.life })
	end
	if pl.homingPosition.y < enemy.position.y then
		pl.homingPosition.x = enemy.position.x
		pl.homingPosition.y = enemy.position.y
	end
	if enemy.life <= 0 and enemy.flags.isInteractable then
		self:handleEnemyDeath(enemy, hitByBomb)
	end
end

-- Collided ordinary bullets leave the pool after their hit cue (presentation
-- draws the +0x20 collision animation). Collided MarisaA accelerator bullets
-- stay fired-through-collided in the source and keep hitting overlapping
-- enemies with reduced damage until their 20-tick collision script ends.
function Combat:cleanupCollidedPlayerBullets()
	local kept = {}
	for i = 1, #self.playerBullets do
		local b = self.playerBullets[i]
		if b.active and (not b.hit or b.bulletType == Combat.PLAYER_BULLET_ACCELERATE) then
			kept[#kept + 1] = b
		end
	end
	self.playerBullets = kept
end

-- Batch helper kept for direct test callers; the real simulation runs
-- applyEnemyDamage per enemy inside Sim:Step.
function Combat:applyPlayerDamage()
	local enemies = self.sim.enemies
	for ei = 1, #enemies do
		self:applyEnemyDamage(enemies[ei])
	end
	self:cleanupCollidedPlayerBullets()
end
-- BulletManager::OnUpdate for bullets: spawn-effect states, EX flags, bounds
-- with bounce/off-screen leniency, graze/collision and the state-5 donut fade.
function Combat:updateEnemyBullets()
	local sim = self.sim
	local pl = sim.player
	local dt = sim:gameSpeed()
	local pool = self.enemyBullets
	for i = 1, #pool do
		local b = pool[i]
		if b and b.active then
			local removed = false
			local st = b.state
			if st == Combat.BULLET_STATE_SPAWN_FAST or st == Combat.BULLET_STATE_SPAWN_NORMAL
				or st == Combat.BULLET_STATE_SPAWN_SLOW then
				local div = (st == 2) and 2.0 or ((st == 3) and 2.5 or 3.0)
				b.x = toF32(b.x + toF32(toF32(b.vx / div) * dt))
				b.y = toF32(b.y + toF32(toF32(b.vy / div) * dt))
				b.spawnTimer = b.spawnTimer + 1
				local dur = (st == 2) and b.tpl.fast or ((st == 3) and b.tpl.normal or b.tpl.slow)
				if b.spawnTimer >= dur then
					b.state = Combat.BULLET_STATE_ACTIVE
					b.timer = 0
				else
					b.timer = b.timer + dt
				end
			end
			if b.active and b.state == Combat.BULLET_STATE_ACTIVE then
				local exf = b.exFlags
				if exf ~= 0 then
					if hasFlag(exf, 1) then
						if b.timer <= 16 then
							local bulletSpeed = 5.0 - b.timer * 5.0 / 16.0
							local mag = bulletSpeed + b.speed
							b.vx = toF32(cos(b.angle) * mag)
							b.vy = toF32(sin(b.angle) * mag)
						else
							b.exFlags = exf - 1
						end
					elseif hasFlag(exf, 0x10) then
						if b.timer >= b.ex5Int0 then
							b.exFlags = exf - 0x10
						else
							b.vx = toF32(b.vx + toF32(b.ex4AccelX * dt))
							b.vy = toF32(b.vy + toF32(b.ex4AccelY * dt))
							b.angle = atan2(b.vy, b.vx)
						end
					elseif hasFlag(exf, 0x20) then
						if b.timer >= b.ex5Int0 then
							b.exFlags = exf - 0x20
						else
							b.angle = normalizeAngle(b.angle + dt * b.ex5Float1)
							b.speed = b.speed + dt * b.ex5Float0
							b.vx = toF32(cos(b.angle) * b.speed)
							b.vy = toF32(sin(b.angle) * b.speed)
						end
					end
					local fx = b.exFlags
					if hasFlag(fx, 0x40) or hasFlag(fx, 0x100) or hasFlag(fx, 0x80) then
						local bit = hasFlag(fx, 0x40) and 0x40 or (hasFlag(fx, 0x100) and 0x100 or 0x80)
						if b.timer >= b.dirChangeInterval * (b.dirChangeNumTimes + 1) then
							b.dirChangeNumTimes = b.dirChangeNumTimes + 1
							if b.dirChangeNumTimes >= b.dirChangeMaxTimes then
								b.exFlags = b.exFlags - bit
							end
							if bit == 0x40 then
								b.angle = b.angle + b.dirChangeRotation
							elseif bit == 0x100 then
								b.angle = b.dirChangeRotation
							else
								b.angle = angleToPlayer(sim, b.x, b.y) + b.dirChangeRotation
							end
							b.speed = b.dirChangeSpeed
							local bulletSpeed = b.speed
							b.vx = toF32(cos(b.angle) * bulletSpeed)
							b.vy = toF32(sin(b.angle) * bulletSpeed)
						else
							local interval = b.dirChangeInterval
							local bulletSpeed
							if interval ~= 0 then
								bulletSpeed = b.speed - ((b.timer - interval * b.dirChangeNumTimes) * b.speed) / interval
							else
								bulletSpeed = b.speed
							end
							b.vx = toF32(cos(b.angle) * bulletSpeed)
							b.vy = toF32(sin(b.angle) * bulletSpeed)
						end
					elseif hasFlag(fx, 0x400) or hasFlag(fx, 0x800) then
						local bit = hasFlag(fx, 0x400) and 0x400 or 0x800
						if not inBoundsSize(b.x, b.y, b.spriteW, b.spriteH) then
							if b.x < 0 or b.x >= Sim.PLAYFIELD_W then
								b.angle = normalizeAngle(-b.angle - math.pi)
							end
							if bit == 0x400 then
								if b.y < 0 or b.y >= Sim.PLAYFIELD_H then b.angle = -b.angle end
							else
								if b.y < 0 then b.angle = -b.angle end
							end
							b.speed = b.dirChangeSpeed
							local bulletSpeed = b.speed
							b.vx = toF32(cos(b.angle) * bulletSpeed)
							b.vy = toF32(sin(b.angle) * bulletSpeed)
							b.dirChangeNumTimes = b.dirChangeNumTimes + 1
							if b.dirChangeNumTimes >= b.dirChangeMaxTimes then
								b.exFlags = b.exFlags - bit
							end
						end
					end
				end
				b.x = toF32(b.x + toF32(b.vx * dt))
				b.y = toF32(b.y + toF32(b.vy * dt))
				if not inBoundsSize(b.x, b.y, b.spriteW, b.spriteH) then
					local persistent = hasFlag(b.exFlags, 0x40) or hasFlag(b.exFlags, 0x100)
						or hasFlag(b.exFlags, 0x80) or hasFlag(b.exFlags, 0x400) or hasFlag(b.exFlags, 0x800)
					if not persistent and b.outOfBoundsTime == 0 then
						self:freeBullet(b)
						removed = true
					else
						b.outOfBoundsTime = b.outOfBoundsTime + 1
						if b.outOfBoundsTime >= 0x100 then
							self:freeBullet(b)
							removed = true
						end
					end
				else
					b.outOfBoundsTime = 0
				end
				if not removed then
					if not b.isGrazed then
						local gr = self:checkGraze(b)
						if gr == "cancel" then
							b.state = Combat.BULLET_STATE_DESPAWN
							b.donutTimer = 0
							self:spawnItem(b.x, b.y, Combat.ITEM_POINT_BULLET, 1)
						elseif gr == "graze" then
							b.isGrazed = true
						end
					end
					if b.isGrazed and b.state == Combat.BULLET_STATE_ACTIVE then
						local cr = self:checkCollision(b)
						if cr ~= "none" then
							b.state = Combat.BULLET_STATE_DESPAWN
							b.donutTimer = 0
							if cr == "cancel" then
								self:spawnItem(b.x, b.y, Combat.ITEM_POINT_BULLET, 1)
							elseif cr == "hit" then
								if self.godMode then
									self.hitsTaken = self.hitsTaken + 1
									pl.invulnerable = 5
								elseif pl.state == Combat.PLAYER_STATE_ALIVE then
									self:die()
								end
							end
						end
					end
					b.age = b.age + 1
					b.timer = b.timer + dt
				end
			elseif b.active and b.state == Combat.BULLET_STATE_DESPAWN then
				b.x = toF32(b.x + toF32(toF32(b.vx / 2.0) * dt))
				b.y = toF32(b.y + toF32(toF32(b.vy / 2.0) * dt))
				b.donutTimer = b.donutTimer + 1
				if b.donutTimer >= b.tpl.donut then
					self:freeBullet(b)
					removed = true
				else
					b.timer = b.timer + dt
				end
			end
		end
	end
end

function Combat:postStep()
	self:cleanupCollidedPlayerBullets()
	self:updateEffects()
	-- BulletManager::OnUpdate returns before ItemManager/bullets/lasers while
	-- GameManager.isTimeStopped is set (Stage 5 Sakuya time stop).
	if not self.sim.isTimeStopped then
		self:updateItems()
		self:updateEnemyBullets()
		self:updateLasers()
	end
end

------------------------------------------------------------------------ self-test
-- Small packaged check used by /fpttouhou combattest and the window button.
function Combat.SelfTest(eclData)
	local ok, detail = pcall(function()
		-- A waiting-only sub keeps dummy enemies completely still; the real
		-- bytecode is exercised separately by the VM and simulation self-tests.
		local staticData = { subs = { { { frame = 1000000, op = 0, offset = 0, args = {} } } }, timeline = {} }
		local function ready(s, c)
			s.player.state = Combat.PLAYER_STATE_ALIVE
			s.player.stateTimer = 0
			s.player.respawnTimer = 6
			s.player.invulnerable = 0
			s.player.bulletGracePeriod = 0
		end

		-- 1. Fan-aimed and circle spawn formulas + 640 cap.
		local s = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local c = Combat.Attach(s, { godMode = true })
		s.player.x, s.player.y = 192, 384
		local dummy = Ecl.NewEnemy({ x = 100, y = 100, z = 0 }, 1, 0, 0)
		s.enemies[1] = dummy
		s:spawnBullets(dummy, {
			position = { x = 100, y = 100, z = 0 }, sprite = 0, color = 2, aimMode = 0,
			count1 = 3, count2 = 1, speed1 = 4.0, speed2 = 2.0, angle1 = 0.1, angle2 = 0.2,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
		if c.activeEnemyBullets ~= 3 then error("fan aimed should spawn 3 bullets") end
		local aim = atan2(384 - 100, 192 - 100)
		local b1, b2, b3 = c.enemyBullets[1], c.enemyBullets[2], c.enemyBullets[3]
		local function close(a, b) return math.abs(a - b) < 1e-4 end
		local function wrap(a) while a > math.pi do a = a - TWO_PI end; while a < -math.pi do a = a + TWO_PI end; return a end
		if not close(b1.angle, wrap(aim + 0.1)) then error("fan center angle mismatch") end
		if not close(b2.angle, wrap(aim + 0.1 - 0.2)) then error("fan left angle mismatch") end
		if not close(b3.angle, wrap(aim + 0.1 + 0.2)) then error("fan right angle mismatch") end
		if not close(b1.speed, 4.0) then error("fan speed mismatch") end

		-- Cap: a 100x10 circle pattern cannot exceed 640 active bullets.
		c:cancelEnemyBullets()
		s:spawnBullets(dummy, {
			position = { x = 100, y = 100, z = 0 }, sprite = 0, color = 2, aimMode = 3,
			count1 = 100, count2 = 10, speed1 = 1.0, speed2 = 1.0, angle1 = 0, angle2 = 0,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
		if c.activeEnemyBullets ~= 640 then error("bullet cap should stop at 640, got " .. c.activeEnemyBullets) end
		c:cancelEnemyBullets()

		-- 2. ReimuA shot timer and tables: power 0 fires one talisman on shot
		-- timer 0 (the first held tick), then every 5 ticks; releasing shoot lets
		-- the 30-tick burst finish.
		local ss = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cs = Combat.Attach(ss, { godMode = true })
		ready(ss, cs)
		ss.input = { shoot = true }
		ss:Step()
		if cs.shotsFired ~= 1 then error("tick 1 should fire one talisman, got " .. tostring(cs.shotsFired)) end
		if #cs.playerBullets ~= 1 or not close(cs.playerBullets[1].vy, -12.0) then
			error("talisman velocity mismatch")
		end
		ss:Run(5)
		if cs.shotsFired ~= 2 then error("shot timer 5 should fire a second talisman") end

		-- Power 8 (level 1): talisman + two homing option amulets from the two
		-- option positions (unfocused offsets at x +/- 24).
		local so = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local co = Combat.Attach(so, { godMode = true })
		ready(so, co)
		so.power = 8
		so.input = { shoot = true }
		so:Step()
		if #co.playerBullets ~= 3 then error("power 8 should fire 3 bullets, got " .. #co.playerBullets) end
		if co.optionShotsFired ~= 2 then error("power 8 should fire 2 option amulets") end
		if not close(co.playerBullets[2].x, 192 - 24) or not close(co.playerBullets[3].x, 192 + 24) then
			error("unfocused option positions mismatch")
		end
		if not close(co.playerBullets[2].vx, math.cos(math.rad(-120)) * 10) then
			error("option amulet angle mismatch")
		end
		if so.player.optionState ~= Combat.OPTION_UNFOCUSED then error("option state should be unfocused") end

		-- Power 128 (level 9): 4 main talismans on timer 0.
		local sp = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cp = Combat.Attach(sp, { godMode = true })
		ready(sp, cp)
		sp.power = 128
		sp.input = { shoot = true }
		sp:Step()
		if cp.shotsFired ~= 4 then error("power 128 should fire 4 main talismans, got " .. tostring(cp.shotsFired)) end

		-- 3. Death sequence: hit -> DEAD, no immediate life loss; respawnTimer
		-- expiry drops 1 big + 5 small power items and loses 16 power; 30 ticks
		-- after death the player respawns (life--, bombs reset), then 30 ticks
		-- spawning and 240 ticks invulnerable.
		local sh = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local ch = Combat.Attach(sh, {})
		ready(sh, ch)
		sh.player.x, sh.player.y = 100, 100
		sh.player.lives, sh.player.bombs, sh.power = 3, 2, 40
		local dummy2 = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
		sh.enemies[1] = dummy2
		sh:spawnBullets(dummy2, {
			position = { x = 100, y = 110, z = 0 }, sprite = 0, color = 1, aimMode = 1,
			count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = -HALF_PI, angle2 = 0,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
		for _ = 1, 6 do
			sh:Step()
			if sh.player.state == Combat.PLAYER_STATE_DEAD then break end
		end
		if sh.player.state ~= Combat.PLAYER_STATE_DEAD then error("bullet should kill an alive player") end
		if sh.player.lives ~= 3 then error("life should not drop on the hit tick") end
		if ch.activeEnemyBullets ~= 1 or ch.enemyBullets[1].state ~= Combat.BULLET_STATE_DESPAWN then
			error("hit bullet should enter the state-5 fade")
		end
		if ch.deaths ~= 1 then error("one death recorded") end
		sh:Run(6)
		if #ch.items ~= 6 then error("expected 1 big + 5 small power drops, got " .. #ch.items) end
		if sh.power ~= 24 then error("expected power 40 - 16 = 24, got " .. tostring(sh.power)) end
		sh:Run(25)
		if sh.player.state ~= Combat.PLAYER_STATE_SPAWNING then error("expected spawning 30 ticks after death") end
		if sh.player.lives ~= 2 then error("life should drop at respawn, got " .. tostring(sh.player.lives)) end
		if sh.player.bombs ~= ch.startBombs then error("bombs should reset at respawn") end
		if sh.player.x ~= Combat.PLAYER_START_X or sh.player.y ~= Combat.PLAYER_START_Y then
			error("respawn position mismatch")
		end
		sh:Run(30)
		if sh.player.state ~= Combat.PLAYER_STATE_INVULNERABLE then error("expected invulnerable after spawning") end
		if sh.player.invulnerable <= 0 then error("invulnerable mirror should be positive") end
		sh:Run(240)
		if sh.player.state ~= Combat.PLAYER_STATE_ALIVE then error("expected alive after 240 invulnerable ticks") end

		-- 4. ReimuA bomb: rising edge consumes a bomb, activates for 300 ticks,
		-- forces invulnerability, cancels nearby bullets, and spawns homing
		-- projectiles from timer 76.
		local sb = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cb = Combat.Attach(sb, {})
		ready(sb, cb)
		sb.player.lives = 3
		sb.enemies[1] = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
		for i = 1, 4 do
			sb:spawnBullets(sb.enemies[1], {
				position = { x = 180 + i * 2, y = 360, z = 0 }, sprite = 0, color = 1, aimMode = 1,
				count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
				flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
			})
		end
		sb:spawnBullets(sb.enemies[1], {
			position = { x = 20, y = 20, z = 0 }, sprite = 0, color = 1, aimMode = 1,
			count1 = 1, count2 = 1, speed1 = 0, speed2 = 0, angle1 = 0, angle2 = 0,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
		if cb.activeEnemyBullets ~= 5 then error("five bullets before bomb") end
		sb.input = { bomb = true }
		sb:Step()
		if sb.player.bombs ~= 2 then error("bomb should consume one bomb") end
		if cb.bombsUsed ~= 1 then error("bombs used counter") end
		if not cb.bomb.active or cb.bomb.duration ~= 300 then error("bomb should be active for 300 ticks") end
		if sb.player.state ~= Combat.PLAYER_STATE_INVULNERABLE then error("bomb forces invulnerable") end
		for i = 1, 4 do
			if cb.enemyBullets[i].state ~= Combat.BULLET_STATE_DESPAWN then
				error("nearby bullet should be cancelled into the state-5 fade")
			end
		end
		if cb.enemyBullets[5].state ~= Combat.BULLET_STATE_ACTIVE then
			error("far bullet should survive the 256px cancel region")
		end
		if cb.activeEnemyBullets ~= 5 then error("cancelled bullets stay active while fading") end
		sb:Run(80)
		local spawned = 0
		for i = 0, 7 do if cb.bomb.projectiles[i].state ~= 0 then spawned = spawned + 1 end end
		if spawned ~= 1 then error("expected one bomb projectile by timer 80, got " .. spawned) end
		sb.input = { bomb = false }
		sb:Run(300)
		if cb.bomb.active then error("bomb should end after 300 ticks") end
		-- Holding bomb does not re-trigger until released and pressed again.
		local bombsBefore = sb.player.bombs
		sb.input = { bomb = true }
		sb:Run(1)
		if cb.bombsUsed ~= 2 then error("second rising edge should use a bomb") end

		-- 5. Deathbomb: pressing bomb inside the 6-tick respawnTimer window cancels death.
		local sdb = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cdb = Combat.Attach(sdb, {})
		ready(sdb, cdb)
		sdb.player.lives = 3
		sdb.enemies[1] = Ecl.NewEnemy({ x = 0, y = 0, z = 0 }, 1, 0, 0)
		sdb.player.x, sdb.player.y = 100, 100
		sdb:spawnBullets(sdb.enemies[1], {
			position = { x = 100, y = 110, z = 0 }, sprite = 0, color = 1, aimMode = 1,
			count1 = 1, count2 = 1, speed1 = 2.0, speed2 = 2.0, angle1 = -HALF_PI, angle2 = 0,
			flags = 0, exInts = { 0, 0, 0, 0 }, exFloats = { 0, 0, 0, 0 },
		})
		for _ = 1, 6 do
			sdb:Step()
			if sdb.player.state == Combat.PLAYER_STATE_DEAD then break end
		end
		if sdb.player.state ~= Combat.PLAYER_STATE_DEAD then error("deathbomb setup did not hit") end
		sdb.input = { bomb = true }
		sdb:Step()
		if sdb.player.state ~= Combat.PLAYER_STATE_INVULNERABLE then error("deathbomb should save the player") end
		if sdb.player.lives ~= 3 then error("deathbomb keeps lives") end
		if cdb.deaths ~= 1 then error("hit still counted as a death counter increment") end
		if #cdb.items ~= 0 then error("deathbomb should not drop death power items") end

		-- 5. ReimuB / MarisaA / MarisaB shot tables, option behaviors, lasers.
		local srb = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local crb = Combat.Attach(srb, { godMode = true, character = 0, shotType = 1 })
		ready(srb, crb)
		srb.power = 8
		srb.input = { shoot = true }
		srb:Step()
		if crb.shotsFired ~= 1 or crb.optionShotsFired ~= 2 then error("ReimuB power 8 volley mismatch") end
		if #crb.playerBullets ~= 3 or crb.playerBullets[2].vy ~= -22.0 then
			error("ReimuB needle velocity mismatch")
		end
		if crb.playerBullets[2].spriteScript ~= 66 or crb.playerBullets[2].sizeY ~= 40.0 then
			error("ReimuB needle script/size mismatch")
		end

		local sma = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cma = Combat.Attach(sma, { godMode = true, character = 1, shotType = 0 })
		ready(sma, cma)
		sma.power = 8
		sma.input = { shoot = true }
		sma:Step()
		if #cma.playerBullets ~= 3 then error("MarisaA power 8 volley mismatch") end
		if cma.playerBullets[2].bulletType ~= Combat.PLAYER_BULLET_ACCELERATE
			or cma.playerBullets[2].spriteScript ~= 65 then
			error("MarisaA accelerator bullet mismatch")
		end

		local smb = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		local cmb = Combat.Attach(smb, { godMode = true, character = 1, shotType = 1 })
		ready(smb, cmb)
		smb.power = 8
		smb.input = { shoot = true }
		smb:Step()
		if #cmb.playerBullets ~= 3 then error("MarisaB power 8 volley mismatch") end
		if cmb.playerBullets[2].bulletType ~= Combat.PLAYER_BULLET_LASER
			or cmb.playerBullets[2].laserFrame ~= 0 or cmb.laserTimers[0] ~= 120 then
			error("MarisaB orb laser 0 mismatch")
		end
		if cmb.playerBullets[3].laserFrame ~= 1 or cmb.laserTimers[1] ~= 120 then
			error("MarisaB orb laser 1 mismatch")
		end
		smb.input = { shoot = false }
		smb:Step()
		local laserBullet = cmb.playerBullets[2]
		if not laserBullet or math.abs(laserBullet.y - (384 / 2 - 3)) > 1e-4 then
			error("MarisaB laser position update mismatch")
		end

		-- Character movement speeds (Marisa 5 / 2.5, Reimu 4 / 2).
		local smv = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
		Combat.Attach(smv, { godMode = true, character = 1, shotType = 0 })
		smv.player.x, smv.player.y = 100, 300
		smv.input = { right = true }
		smv:Step()
		if math.abs(smv.player.x - 105) > 1e-6 then error("Marisa unfocused speed should be 5") end
		smv.input = { right = true, focus = true }
		smv:Step()
		if math.abs(smv.player.x - 107.5) > 1e-6 then error("Marisa focused speed should be 2.5") end

		-- Bomb durations/regions for the three additional shot types.
		local bombCases = {
			{ 0, 1, 140, "ReimuB" }, { 1, 0, 250, "MarisaA" }, { 1, 1, 300, "MarisaB" },
		}
		for _, bc in ipairs(bombCases) do
			local sb2 = Sim.New(staticData, { difficulty = 1, seed = 0x1234 })
			local cb2 = Combat.Attach(sb2, { character = bc[1], shotType = bc[2] })
			ready(sb2, cb2)
			sb2.player.x, sb2.player.y = 192, 300
			sb2.input = { bomb = true }
			sb2:Step()
			if not cb2.bomb.active or cb2.bomb.duration ~= bc[3] then
				error(bc[4] .. " bomb duration mismatch")
			end
			if sb2.player.bombs ~= 2 or sb2.player.state ~= Combat.PLAYER_STATE_INVULNERABLE then
				error(bc[4] .. " bomb activation mismatch")
			end
		end

		return string.format(
			"fan/circle formulas OK, cap 640, hit test OK, ReimuA tables OK, bomb/death OK, power-128 volley %d shots, shot types OK",
			cp.shotsFired)
	end)
	if ok then return true, detail end
	return false, tostring(detail)
end

return Combat
