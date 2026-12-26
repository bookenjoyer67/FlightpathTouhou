-- ANM VM semantics (synthetic scripts, no data pack required).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")
local env = H.boot({})
local T = env.T
local Anm = T.Anm
H.check(Anm ~= nil, "Anm module loaded")
local OP = Anm.OP

local function makeData(scripts, sprites)
	local file = {
		width = 256, height = 256, format = 5, colorKey = 0,
		name = "synthetic.png", alphaName = "", sheet = "synthetic",
		sprites = sprites or {
			[1] = { x = 0, y = 0, w = 16, h = 16 },
			[2] = { x = 16, y = 0, w = 16, h = 16 },
			[3] = { x = 32, y = 0, w = 16, h = 16 },
			[4] = { x = 48, y = 0, w = 16, h = 16 },
		},
		scripts = scripts,
	}
	return { stage1 = { anmFiles = { synthetic = file, other = file } } }
end

local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end

-- 1. Immediate t=0 execution, timed sprite change, exit semantics.
Anm.Init(makeData({
	[1] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SET_SCALE, 2.0, 3.0),
		ins(4, OP.SET_SPRITE, 2),
		ins(8, OP.EXIT_HIDE),
	},
	[2] = { ins(0, OP.SET_SPRITE, 1), ins(2, OP.EXIT) },
}))
local vm = Anm.NewVM("synthetic", 1)
H.eq(vm.spriteId, 1, "t=0 sprite applied during NewVM")
H.near(vm.scaleX, 2.0, 1e-6, "t=0 scaleX")
H.near(vm.scaleY, 3.0, 1e-6, "t=0 scaleY")
H.eq(vm.time, 1, "time advanced to 1 after initial execute")
H.eq(vm.finished, false, "script still active")
for _ = 1, 3 do Anm.Step(vm) end
H.eq(vm.spriteId, 1, "sprite unchanged before frame 4")
Anm.Step(vm)
H.eq(vm.spriteId, 2, "sprite changed at frame 4")
for _ = 1, 4 do Anm.Step(vm) end
H.eq(vm.finished, true, "ExitHide finished the script")
H.eq(vm.visible, true, "ExitHide keeps visibility")

local vmExit = Anm.NewVM("synthetic", 2)
H.eq(vmExit.spriteId, 1, "Exit script sets sprite first")
Anm.Step(vmExit)
H.eq(vmExit.finished, false, "Exit at frame 2 waits")
Anm.Step(vmExit)
H.eq(vmExit.finished, true, "Exit ends script at frame 2")
H.eq(vmExit.visible, false, "Exit hides the sprite")

-- 2. Jump loop with time reset (player idle script behavior).
Anm.Init(makeData({
	[1] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(3, OP.SET_SPRITE, 2),
		ins(6, OP.JUMP, 1),
	},
}))
local loopVm = Anm.NewVM("synthetic", 1)
H.eq(loopVm.spriteId, 1, "loop starts at sprite 1")
Anm.Step(loopVm); Anm.Step(loopVm)
H.eq(loopVm.spriteId, 1, "still sprite 1 before frame 3")
Anm.Step(loopVm)
H.eq(loopVm.spriteId, 2, "sprite 2 at frame 3")
Anm.Step(loopVm)
H.eq(loopVm.spriteId, 2, "frame 4 keeps sprite 2")
Anm.Step(loopVm)
H.eq(loopVm.spriteId, 2, "frame 5 keeps sprite 2")
Anm.Step(loopVm)
H.eq(loopVm.spriteId, 1, "jump at frame 6 restarts loop at sprite 1")
H.eq(loopVm.finished, false, "loop still active")

-- 3. Palette / alpha / flip / rotation / uv scroll / auto-rotate / anchor.
Anm.Init(makeData({
	[1] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SET_COLOR, 0xff112233),
		ins(0, OP.SET_ALPHA, 128),
		ins(0, OP.FLIP_X),
		ins(0, OP.FLIP_Y),
		ins(0, OP.SET_ROTATION, 0.0, 0.0, 0.5),
		ins(0, OP.SET_ANGLE_VEL, 0.0, 0.0, 0.1),
		ins(0, OP.SET_AUTO_ROTATE, 1),
		ins(0, OP.ANCHOR_TOP_LEFT),
		ins(0, OP.UV_SCROLL_Y, 0.6),
		ins(1, OP.UV_SCROLL_Y, 0.6),
		ins(0, OP.SET_BLEND_ADD),
		ins(0, OP.SET_BLEND_DEFAULT),
	},
	[2] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.FADE, 100, 10),
		ins(0, OP.SET_SCALE_SPEED, 0.1, -0.2),
	},
	[3] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SCALE_TIME, 4.0, 4.0, 10),
	},
	[4] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SET_POSITION, 10, 20, 0),
		ins(0, OP.POS_TIME_LINEAR, 20, 30, 0, 10),
	},
	[5] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SET_POSITION, 10, 20, 0),
		ins(0, OP.POS_TIME_DECEL, 20, 30, 0, 10),
	},
	[6] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.SET_POSITION, 10, 20, 0),
		ins(0, OP.POS_TIME_ACCEL, 20, 30, 0, 10),
	},
	[7] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(1, OP.STOP_HIDE),
		ins(2, OP.SET_SPRITE, 2),
	},
	[8] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(4, OP.INTERRUPT_LABEL, 1),
		ins(5, OP.SET_SPRITE, 2),
		ins(9, OP.SET_SPRITE, 3),
		ins(12, OP.EXIT_HIDE),
	},
}))
local fx = Anm.NewVM("synthetic", 1)
H.eq(fx.r, 0x11, "SetColor red")
H.eq(fx.g, 0x22, "SetColor green")
H.eq(fx.b, 0x33, "SetColor blue")
H.eq(fx.a, 128, "SetAlpha")
H.eq(fx.flip, 3, "FlipX and FlipY toggles both bits")
H.near(fx.scaleX, -1, 1e-6, "FlipX negates scaleX")
H.near(fx.scaleY, -1, 1e-6, "FlipY negates scaleY")
H.near(fx.rotationZ, 0.6, 1e-6, "angle velocity applied after initial execute")
H.eq(fx.autoRotate, 1, "SetAutoRotate")
H.eq(fx.anchorLeft, true, "AnchorTopLeft left")
H.eq(fx.anchorTop, true, "AnchorTopLeft top")
H.near(fx.uvy, 0.6, 1e-6, "UVScrollY applied")
Anm.Step(fx)
H.near(fx.uvy, 0.2, 1e-6, "UVScrollY wraps at 1.0")
H.eq(fx.blendAdd, false, "SetBlendDefault clears additive")

local fadeVm = Anm.NewVM("synthetic", 2)
H.eq(fadeVm.a, 239, "Fade first tick truncates interpolation")
H.near(fadeVm.scaleX, 1.1, 1e-6, "scale speed X")
H.near(fadeVm.scaleY, 0.8, 1e-6, "scale speed Y")
Anm.Step(fadeVm)
H.near(fadeVm.scaleX, 1.2, 1e-6, "scale speed accumulates")
H.near(fadeVm.scaleY, 0.6, 1e-6, "scale speed accumulates Y")
for _ = 1, 9 do Anm.Step(fadeVm) end
H.eq(fadeVm.a, 100, "Fade reaches final alpha")
H.eq(fadeVm.alphaEnd, 0, "Fade interpolation ends")

local scaleVm = Anm.NewVM("synthetic", 3)
H.near(scaleVm.scaleX, 1.3, 1e-6, "ScaleTime first interpolation step")
for _ = 1, 9 do Anm.Step(scaleVm) end
H.near(scaleVm.scaleX, 4.0, 1e-6, "ScaleTime reaches final scale")
H.eq(scaleVm.scaleEnd, 0, "ScaleTime ends")

local posVm = Anm.NewVM("synthetic", 4)
H.near(posVm.posX, 10, 1e-6, "linear pos starts at initial")
for _ = 1, 5 do Anm.Step(posVm) end
H.near(posVm.posX, 15, 1e-6, "linear pos halfway")
Anm.Step(posVm)
H.near(posVm.posX, 16, 1e-6, "linear pos frame 6")
for _ = 1, 5 do Anm.Step(posVm) end
H.near(posVm.posX, 20, 1e-6, "linear pos reaches final")

local decelVm = Anm.NewVM("synthetic", 5)
for _ = 1, 5 do Anm.Step(decelVm) end
H.near(decelVm.posX, 10 + 10 * 0.75, 1e-6, "decel ease-out at half")
local accelVm = Anm.NewVM("synthetic", 6)
for _ = 1, 5 do Anm.Step(accelVm) end
H.near(accelVm.posX, 10 + 10 * (1 - 0.5^4), 1e-6, "accel quartic ease-out at half")

-- 4. Stop / StopHide freeze instruction pointer and time.
local stopVm = Anm.NewVM("synthetic", 7)
Anm.Step(stopVm)
H.eq(stopVm.finished, false, "Stop keeps script alive")
H.eq(stopVm.stopped, true, "Stop marks stopped")
H.eq(stopVm.visible, false, "StopHide hides before stopping")
local tStopped = stopVm.time
Anm.Step(stopVm)
H.eq(stopVm.time, tStopped, "Stop keeps frame time frozen")
H.eq(stopVm.spriteId, 1, "instructions after Stop do not run")

-- 5. Interrupt label jumps to the instruction after the matching label.
local intVm = Anm.NewVM("synthetic", 8)
H.eq(intVm.spriteId, 1, "interrupt test starts sprite 1")
Anm.Interrupt(intVm, 1)
Anm.Step(intVm)
H.eq(intVm.spriteId, 2, "interrupt label 1 runs sprite 2")
H.eq(intVm.pendingInterrupt, 0, "pending interrupt cleared")
Anm.Step(intVm)
H.eq(intVm.spriteId, 2, "sprite stays 2 until frame 9")
Anm.Step(intVm); Anm.Step(intVm)
H.eq(intVm.spriteId, 2, "frame 8 still sprite 2")
Anm.Step(intVm)
H.eq(intVm.spriteId, 3, "frame 9 advances to sprite 3 after interrupt")

-- 6. SetRandomSprite uses a deterministic private visual LCG.
Anm.Init(makeData({
	[1] = { ins(0, OP.SET_RANDOM_SPRITE, 1, 4), ins(1, OP.EXIT_HIDE) },
}))
local r1 = Anm.NewVM("synthetic", 1).spriteId
Anm.Init(makeData({
	[1] = { ins(0, OP.SET_RANDOM_SPRITE, 1, 4), ins(1, OP.EXIT_HIDE) },
}))
local r2 = Anm.NewVM("synthetic", 1).spriteId
H.eq(r1, r2, "visual random sprite resets deterministically")
H.check(r1 >= 1 and r1 <= 4, "random sprite inside requested range")

-- 7. Interrupt fallback label -1 and STOP interrupt path.
Anm.Init(makeData({
	[1] = {
		ins(0, OP.SET_SPRITE, 1),
		ins(0, OP.INTERRUPT_LABEL, -1),
		ins(0, OP.SET_SPRITE, 3),
		ins(4, OP.STOP),
		ins(5, OP.SET_SPRITE, 2),
		ins(8, OP.EXIT_HIDE),
	},
}))
local fbVm = Anm.NewVM("synthetic", 1)
Anm.Interrupt(fbVm, 99)
Anm.Step(fbVm)
H.eq(fbVm.spriteId, 3, "unknown interrupt uses label -1 fallback")
Anm.Interrupt(fbVm, 99)
Anm.Step(fbVm)
H.eq(fbVm.spriteId, 3, "interrupt during STOP is handled")

H.contains(Anm.SelfTest(), "ANM VM self-test passed", "Anm.SelfTest")
H.finish("anm")
