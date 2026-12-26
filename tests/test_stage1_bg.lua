-- STD background runtime: camera script, fog and perspective projection
-- (synthetic data, no pack required).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
local env = H.boot({})
local T = env.T
local Anm, Bg = T.Anm, T.StageBg
H.check(Anm ~= nil and Bg ~= nil, "Anm and StageBg modules loaded")
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end

Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = {
		[1] = { x = 0, y = 0, w = 16, h = 16 },
		[2] = { x = 16, y = 0, w = 16, h = 16 },
	},
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.ANCHOR_TOP_LEFT), ins(0, OP.SET_SCALE, 4, 2), ins(0, OP.EXIT_HIDE) },
		[3] = { ins(0, OP.SET_SPRITE, 2), ins(0, OP.FLIP_X), ins(0, OP.EXIT_HIDE) },
	},
} } } })
local std = {
	objectList = {
		{ id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = {
			{ type = 0, anmScript = 1, pos = { 192, 224, 0 }, size = { 0, 0 } },
		} },
		{ id = 1, zLevel = 1, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = {
			{ type = 0, anmScript = 2, pos = { 100, 50, 0 }, size = { 64, 32 } },
		} },
		{ id = 2, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = {
			{ type = 0, anmScript = 3, pos = { 50, 60, 0 }, size = { 0, 0 } },
		} },
	},
	instances = {
		{ id = 0, pos = { 0, 0, 0 } },
		{ id = 1, pos = { 0, 0, 0 } },
		{ id = 2, pos = { 0, 0, 0 } },
	},
	script = {
		{ frame = 0, op = 1, args = { 0xff102030, 310.0, 900.0 } },
		{ frame = 0, op = 0, args = { 0, 0, 0 } },
		{ frame = 10, op = 0, args = { 0, -100, 0 } },
		{ frame = -1, op = 0, args = { 0, -100, 0 } },
	},
}
local bg = Bg.New(std)
local quads = Bg.CollectQuads(bg, {})
H.eq(#quads, 3, "three synthetic background quads")
local q0 = quads[1]
H.near(q0.x, 184, 1e-4, "centered quad x at camera origin")
H.near(q0.y, 216, 1e-4, "centered quad y at camera origin")
H.near(q0.w, 16, 1e-4, "centered quad width at z=0")
H.near(q0.h, 16, 1e-4, "centered quad height at z=0")
H.eq(q0.sheet, "bg_objects", "background sheet key")
local q1 = quads[2]
H.near(q1.x, 100, 1e-4, "anchor top-left uses quad x directly")
H.near(q1.y, 50, 1e-4, "anchor top-left uses quad y directly")
H.near(q1.w, 64, 1e-4, "quad size.x overrides sprite width")
H.near(q1.h, 32, 1e-4, "quad size.y overrides sprite height")
H.near(q1.u0, 0, 1e-6, "sprite u0")
H.near(q1.u1, 16 / 256, 1e-6, "sprite u1")
local q2 = quads[3]
H.near(q2.x, 42, 1e-4, "flipped sprite x (50 - 8)")
H.near(q2.y, 52, 1e-4, "flipped sprite y (60 - 8)")
H.near(q2.u0, 32 / 256, 1e-6, "flipped sprite u0 is right edge")
H.near(q2.u1, 16 / 256, 1e-6, "flipped sprite u1 is left edge")
H.near(q2.v0, 0, 1e-6, "sprite v0")
H.near(q2.v1, 16 / 256, 1e-6, "sprite v1")

-- Fog from the initial script op after one tick.
Bg.Step(bg)
H.eq(bg.fogColor, 0xff102030, "fog color packed")
H.eq(bg.fogR, 0x30, "fog red component (ZunColor low byte)")
H.eq(bg.fogG, 0x20, "fog green component")
H.eq(bg.fogB, 0x10, "fog blue component")
H.near(bg.fogNear, 310, 1e-6, "fog near plane")
H.near(bg.fogFar, 900, 1e-6, "fog far plane")
H.eq(bg.time, 1, "stage script time advanced")

-- Camera position interpolation: 0 -> (0,-100,0) over frames 0..10.
H.near(bg.posY, 0, 1e-6, "camera starts at key 0")
for _ = 1, 6 do Bg.Step(bg) end
H.near(bg.posY, -60, 1e-6, "camera linear interpolation at frame 6")
for _ = 1, 4 do Bg.Step(bg) end
H.near(bg.posY, -100, 1e-6, "camera reaches second key at frame 10")
quads = Bg.CollectQuads(bg, {})
H.near(quads[1].y, 316, 1e-4, "camera translation moves quad by +100 y")
H.near(quads[1].x, 184, 1e-4, "camera y translation keeps x")

-- Perspective depth scale with a negative z instance offset.
bg = Bg.New(std)
bg.objects[1].quads[1].quad = { type = 0, anmScript = 1, pos = { 192, 224, 0 }, size = { 0, 0 } }
std.instances[1].pos = { 0, 0, -100 }
local bg2 = Bg.New(std)
quads = Bg.CollectQuads(bg2, {})
local s = Bg.CAMERA_DIST / (Bg.CAMERA_DIST - 100)
H.near(quads[1].w, 16 * s, 1e-4, "perspective scale for z = -100")
H.near(quads[1].x, 192 - 8 * s, 1e-4, "perspective centered x for z = -100")
H.near(quads[1].y, 224 - 8 * s, 1e-4, "perspective centered y for z = -100")
std.instances[1].pos = { 0, 0, 0 }

-- Camera z=300 zoom (Stage 1 script frame 2000 behavior) uses the same formula.
std.instances[1].pos = { 0, 0, -20 }
local bg3 = Bg.New(std)
quads = Bg.CollectQuads(bg3, {})
local s3 = Bg.CAMERA_DIST / (Bg.CAMERA_DIST - 20)
H.near(quads[1].w, 16 * s3, 1e-4, "perspective scale for z = -20")

H.finish("stage1_bg")
