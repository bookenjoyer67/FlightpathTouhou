-- Flightpath Touhou: TH06 ANM script VM (presentation layer).
--
-- Decodes the pack's pre-parsed ANM scripts (sprites, frame-timed opcodes,
-- rotation/scale/fade/position interpolation) and executes one script tick
-- per 60 Hz frame. It never consumes gameplay RNG; SetRandomSprite uses a
-- private visual LCG. Rendering is done by stage1_play.lua from the VM state.
local T = FlightpathTouhou
local Anm = {}
T.Anm = Anm

local floor = math.floor
local PI = math.pi
local TWO_PI = PI * 2

-- Opcodes (AnmVm.hpp)
local OP = {
	EXIT = 0, SET_SPRITE = 1, SET_SCALE = 2, SET_ALPHA = 3, SET_COLOR = 4,
	JUMP = 5, NOP = 6, FLIP_X = 7, FLIP_Y = 8, SET_ROTATION = 9,
	SET_ANGLE_VEL = 10, SET_SCALE_SPEED = 11, FADE = 12,
	SET_BLEND_ADD = 13, SET_BLEND_DEFAULT = 14, EXIT_HIDE = 15,
	SET_RANDOM_SPRITE = 16, SET_POSITION = 17, POS_TIME_LINEAR = 18,
	POS_TIME_DECEL = 19, POS_TIME_ACCEL = 20, STOP = 21,
	INTERRUPT_LABEL = 22, ANCHOR_TOP_LEFT = 23, STOP_HIDE = 24,
	USE_POS_OFFSET = 25, SET_AUTO_ROTATE = 26, UV_SCROLL_X = 27,
	UV_SCROLL_Y = 28, SET_VISIBILITY = 29, SCALE_TIME = 30,
	SET_Z_WRITE_DISABLE = 31,
}
Anm.OP = OP

local files -- decoded anmFiles table
local randState = 0x1234567

local function toInt32(v)
	v = tonumber(v) or 0
	return v >= 2147483648 and (v - 4294967296) or v
end

local function low16signed(v)
	v = floor(tonumber(v) or 0) % 65536
	if v >= 32768 then v = v - 65536 end
	return v
end

local function normalizeAngle(a)
	local i = 0
	a = tonumber(a) or 0
	while a > PI do a = a - TWO_PI; i = i + 1; if i > 18 then break end end
	i = 0
	while a < -PI do a = a + TWO_PI; i = i + 1; if i > 18 then break end end
	return a
end

local function stageTable(data, stageId)
	if type(data) ~= "table" then return nil end
	if type(data.stages) == "table" then
		return data.stages[stageId or 1] or data.stages[1]
	end
	return data.stage1
end

function Anm.Init(data, stageId)
	local s = stageTable(data, stageId)
	files = s and s.anmFiles or {}
	randState = 0x1234567
	return files
end

function Anm.InitStage(stageData)
	files = stageData and stageData.anmFiles or {}
	randState = 0x1234567
	return files
end

-- Release the cached ANM file/script tables while the play window is closed
-- and idle; Init/InitStage/GetFile load them again on reopen.
function Anm.Release()
	local had = files ~= nil
	files = nil
	randState = 0x1234567
	return had
end

function Anm.IsLoaded()
	return files ~= nil
end

local function ensureInit()
	if not files then
		local d = T.Stage1 and T.Stage1.LoadPack and T.Stage1.LoadPack() or nil
		local s = stageTable(d, 1)
		files = (s and s.anmFiles) or {}
	end
	return files
end

function Anm.GetFile(key)
	ensureInit()
	return files[key]
end

function Anm.HasData()
	local f = ensureInit()
	return next(f) ~= nil
end

local function visualRandom(count)
	count = floor(count or 0)
	if count <= 1 then return 0 end
	randState = (randState * 1103515245 + 12345) % 2147483648
	return floor(randState / 65536) % count
end

local function bumpGeo(vm)
	vm._geoRev = (vm._geoRev or 0) + 1
end

local function resetSprite(vm)
	vm.spriteId = nil
	vm.sprite = nil
	vm.spriteFile = nil
	bumpGeo(vm)
end

function Anm.SetStaticSprite(vm, fileKey, spriteId)
	ensureInit()
	local f = files[fileKey]
	vm.fileKey = fileKey
	vm.file = f
	vm.spriteId = spriteId
	vm.sprite = f and f.sprites[spriteId] or nil
	vm.spriteFile = fileKey
	vm.spriteSheet = f and (f.sheet or fileKey) or nil
	bumpGeo(vm)
	vm.visible = vm.sprite ~= nil
	return vm.sprite ~= nil
end

local function initVM(vm)
	vm.time = 0
	vm.pc = 1
	vm.finished = false
	vm.stopped = false
	vm.pendingInterrupt = 0
	vm.visible = true
	vm.r, vm.g, vm.b, vm.a = 255, 255, 255, 255
	vm.scaleX, vm.scaleY = 1, 1
	vm.scaleFinalX, vm.scaleFinalY = 0, 0
	vm.scaleEnd = 0
	vm.scaleTimer = 0
	vm.scaleInitialX, vm.scaleInitialY = 1, 1
	vm.rotationX, vm.rotationY, vm.rotationZ = 0, 0, 0
	vm.angleVelX, vm.angleVelY, vm.angleVelZ = 0, 0, 0
	vm.uvx, vm.uvy = 0, 0
	vm.autoRotate = 0
	vm.anchorLeft = false
	vm.anchorTop = false
	vm.usePosOffset = false
	vm.flip = 0
	vm.blendAdd = false
	vm.colorAdd = false
	vm.posX, vm.posY, vm.posZ = 0, 0, 0
	vm.posOffsetX, vm.posOffsetY, vm.posOffsetZ = 0, 0, 0
	vm.posTime = 0
	vm.posEnd = 0
	vm.posTimer = 0
	vm.posInitX, vm.posInitY, vm.posInitZ = 0, 0, 0
	vm.posFinalX, vm.posFinalY, vm.posFinalZ = 0, 0, 0
	vm.alphaEnd = 0
	vm.alphaTimer = 0
	vm.fadeInitR, vm.fadeInitG, vm.fadeInitB, vm.fadeInitA = 255, 255, 255, 255
	vm.fadeFinalR, vm.fadeFinalG, vm.fadeFinalB, vm.fadeFinalA = 255, 255, 255, 255
	vm.zWriteDisable = false
	vm.timeOfLastSpriteSet = 0
	resetSprite(vm)
end

function Anm.NewVM(fileKey, scriptId)
	local vm = {}
	initVM(vm)
	if scriptId then Anm.SetScript(vm, fileKey, scriptId) end
	return vm
end

function Anm.ResetVM(vm)
	initVM(vm)
end

local function setSprite(vm, spriteId)
	local f = vm.file
	if not f then return false end
	local sp = f.sprites[spriteId]
	if not sp then return false end
	vm.spriteId = spriteId
	vm.sprite = sp
	vm.spriteFile = vm.fileKey
	vm.spriteSheet = f.sheet or vm.fileKey
	bumpGeo(vm)
	vm.matrix = 1
	return true
end

local function setRGB(vm, color)
	color = tonumber(color) or 0
	vm.r = floor(color / 65536) % 256
	vm.g = floor(color / 256) % 256
	vm.b = color % 256
	bumpGeo(vm)
end

local function updateAngles(vm)
	if vm.angleVelX ~= 0 then vm.rotationX = normalizeAngle(vm.rotationX + vm.angleVelX) end
	if vm.angleVelY ~= 0 then vm.rotationY = normalizeAngle(vm.rotationY + vm.angleVelY) end
	if vm.angleVelZ ~= 0 then vm.rotationZ = normalizeAngle(vm.rotationZ + vm.angleVelZ) end
end

local function updateInterp(vm)
	if vm.scaleEnd > 0 then
		vm.scaleTimer = vm.scaleTimer + 1
		if vm.scaleTimer >= vm.scaleEnd then
			vm.scaleX = vm.scaleFinalX
			vm.scaleY = vm.scaleFinalY
			vm.scaleEnd = 0
			vm.scaleFinalX, vm.scaleFinalY = 0, 0
		else
			local r = vm.scaleTimer / vm.scaleEnd
			vm.scaleX = (vm.scaleFinalX - vm.scaleInitialX) * r + vm.scaleInitialX
			vm.scaleY = (vm.scaleFinalY - vm.scaleInitialY) * r + vm.scaleInitialY
		end
		if vm.flip % 2 == 1 then vm.scaleX = vm.scaleX * -1 end
		if floor(vm.flip / 2) % 2 == 1 then vm.scaleY = vm.scaleY * -1 end
	else
		vm.scaleX = vm.scaleX + vm.scaleFinalX
		vm.scaleY = vm.scaleY + vm.scaleFinalY
	end

	if vm.alphaEnd > 0 then
		vm.alphaTimer = vm.alphaTimer + 1
		local t = vm.alphaTimer / vm.alphaEnd
		if t >= 1 then t = 1 end
		local function lerp(a, b)
			local v = a + (b - a) * t
			if v < 0 then v = 0 elseif v > 255 then v = 255 end
			return floor(v)
		end
		vm.r = lerp(vm.fadeInitR, vm.fadeFinalR)
		vm.g = lerp(vm.fadeInitG, vm.fadeFinalG)
		vm.b = lerp(vm.fadeInitB, vm.fadeFinalB)
		vm.a = lerp(vm.fadeInitA, vm.fadeFinalA)
		bumpGeo(vm)
		if vm.r < 0 then vm.r = 0 elseif vm.r > 255 then vm.r = 255 end
		if vm.g < 0 then vm.g = 0 elseif vm.g > 255 then vm.g = 255 end
		if vm.b < 0 then vm.b = 0 elseif vm.b > 255 then vm.b = 255 end
		if vm.a < 0 then vm.a = 0 elseif vm.a > 255 then vm.a = 255 end
		if vm.alphaTimer >= vm.alphaEnd then vm.alphaEnd = 0 end
	end

	if vm.posEnd ~= 0 then
		local t = vm.posTimer / vm.posEnd
		if t >= 1 then t = 1 end
		if vm.posTime == 1 then
			t = 1 - t
			t = t * t
			t = 1 - t
		elseif vm.posTime == 2 then
			t = 1 - t
			t = t * t
			t = t * t
			t = 1 - t
		end
		local ix, iy, iz = vm.posInitX, vm.posInitY, vm.posInitZ
		local fx, fy, fz = vm.posFinalX, vm.posFinalY, vm.posFinalZ
		local nx = t * fx + (1 - t) * ix
		local ny = t * fy + (1 - t) * iy
		local nz = t * fz + (1 - t) * iz
		if vm.usePosOffset then
			vm.posOffsetX, vm.posOffsetY, vm.posOffsetZ = nx, ny, nz
		else
			vm.posX, vm.posY, vm.posZ = nx, ny, nz
		end
		if vm.posTimer >= vm.posEnd then vm.posEnd = 0 end
		vm.posTimer = vm.posTimer + 1
	end
end

-- Mirrors the interrupted script scan in AnmManager::ExecuteScript.
local function jumpToInterrupt(vm)
	local pid = vm.pendingInterrupt
	local target, fallback = nil, nil
	local instrs = vm.instrs or {}
	for i = 1, #instrs do
		local ins = instrs[i]
		if ins.o == OP.INTERRUPT_LABEL then
			local id = toInt32(ins.a[1])
			if id == pid then target = i; break end
			if id == -1 then fallback = i end
		elseif ins.o == OP.EXIT or ins.o == OP.EXIT_HIDE then
			break
		end
	end
	vm.pendingInterrupt = 0
	vm.stopped = false
	if not target then target = fallback end
	if not target then
		vm.time = vm.time - 1
		return false
	end
	vm.pc = target + 1
	if vm.pc > #instrs then
		vm.finished = true
		vm.visible = false
		return false
	end
	vm.time = instrs[vm.pc].t
	vm.visible = true
	return true
end

-- Runs one AnmManager::ExecuteScript call. Returns true when the script ended.
function Anm.Step(vm)
	if vm.finished then return true end
	if vm.pendingInterrupt ~= 0 then
		if not jumpToInterrupt(vm) then
			updateAngles(vm)
			updateInterp(vm)
			vm.time = vm.time + 1
			return false
		end
	end
	local instrs = vm.instrs or {}
	local guard = 0
	local stoppedHere = false
	while vm.pc <= #instrs and instrs[vm.pc].t <= vm.time do
		guard = guard + 1
		if guard > 10000 then break end
		local ins = instrs[vm.pc]
		local op = ins.o
		local a = ins.a
		local advance = true
		if op == OP.EXIT then
			vm.visible = false
			vm.finished = true
			vm.visible = false
			return true
		elseif op == OP.EXIT_HIDE then
			vm.finished = true
			return true
		elseif op == OP.SET_SPRITE then
			vm.visible = true
			setSprite(vm, a[1])
			vm.timeOfLastSpriteSet = vm.time
		elseif op == OP.SET_RANDOM_SPRITE then
			vm.visible = true
			local base = floor(a[1] or 0)
			local count = floor(a[2] or 1)
			setSprite(vm, base + visualRandom(count))
			vm.timeOfLastSpriteSet = vm.time
		elseif op == OP.SET_SCALE then
			vm.scaleX, vm.scaleY = a[1] or 0, a[2] or 0
		elseif op == OP.SET_ALPHA then
			vm.a = floor(a[1] or 0) % 256
		elseif op == OP.SET_COLOR then
			setRGB(vm, a[1])
		elseif op == OP.JUMP then
			local target = floor(a[1] or 0)
			if target >= 1 and target <= #instrs then
				vm.pc = target
				vm.time = instrs[target].t
				advance = false
			else
				vm.finished = true
				vm.visible = false
				return true
			end
		elseif op == OP.FLIP_X then
			vm.flip = vm.flip % 2 == 1 and (vm.flip - 1) or (vm.flip + 1)
			vm.scaleX = vm.scaleX * -1
		elseif op == OP.FLIP_Y then
			vm.flip = floor(vm.flip / 2) % 2 == 1 and (vm.flip - 2) or (vm.flip + 2)
			vm.scaleY = vm.scaleY * -1
		elseif op == OP.USE_POS_OFFSET then
			vm.usePosOffset = (tonumber(a[1]) or 0) ~= 0
		elseif op == OP.SET_ROTATION then
			vm.rotationX, vm.rotationY, vm.rotationZ = a[1] or 0, a[2] or 0, a[3] or 0
		elseif op == OP.SET_ANGLE_VEL then
			vm.angleVelX, vm.angleVelY, vm.angleVelZ = a[1] or 0, a[2] or 0, a[3] or 0
		elseif op == OP.SET_SCALE_SPEED then
			vm.scaleFinalX, vm.scaleFinalY = a[1] or 0, a[2] or 0
			vm.scaleEnd = 0
		elseif op == OP.SCALE_TIME then
			vm.scaleFinalX, vm.scaleFinalY = a[1] or 0, a[2] or 0
			vm.scaleEnd = low16signed(a[3] or 0)
			vm.scaleTimer = 0
			vm.scaleInitialX, vm.scaleInitialY = vm.scaleX, vm.scaleY
		elseif op == OP.FADE then
			vm.fadeInitR, vm.fadeInitG, vm.fadeInitB, vm.fadeInitA = vm.r, vm.g, vm.b, vm.a
			vm.fadeFinalR, vm.fadeFinalG, vm.fadeFinalB = vm.r, vm.g, vm.b
			vm.fadeFinalA = floor(a[1] or 0) % 256
			vm.alphaEnd = tonumber(a[2]) or 0
			vm.alphaTimer = 0
		elseif op == OP.SET_BLEND_ADD then
			vm.blendAdd = true
			bumpGeo(vm)
		elseif op == OP.SET_BLEND_DEFAULT then
			vm.blendAdd = false
			bumpGeo(vm)
		elseif op == OP.SET_POSITION then
			if vm.usePosOffset then
				vm.posOffsetX, vm.posOffsetY, vm.posOffsetZ = a[1] or 0, a[2] or 0, a[3] or 0
			else
				vm.posX, vm.posY, vm.posZ = a[1] or 0, a[2] or 0, a[3] or 0
			end
		elseif op == OP.POS_TIME_LINEAR or op == OP.POS_TIME_DECEL or op == OP.POS_TIME_ACCEL then
			vm.posTime = (op == OP.POS_TIME_ACCEL) and 2 or (op == OP.POS_TIME_DECEL and 1 or 0)
			if vm.usePosOffset then
				vm.posInitX, vm.posInitY, vm.posInitZ = vm.posOffsetX, vm.posOffsetY, vm.posOffsetZ
			else
				vm.posInitX, vm.posInitY, vm.posInitZ = vm.posX, vm.posY, vm.posZ
			end
			vm.posFinalX, vm.posFinalY, vm.posFinalZ = a[1] or 0, a[2] or 0, a[3] or 0
			vm.posEnd = tonumber(a[4]) or 0
			vm.posTimer = 0
		elseif op == OP.STOP_HIDE or op == OP.STOP then
			if op == OP.STOP_HIDE then vm.visible = false end
			if vm.pendingInterrupt == 0 then
				vm.stopped = true
				vm.time = vm.time - 1
				stoppedHere = true
				break
			else
				if jumpToInterrupt(vm) then
					advance = false
				else
					stoppedHere = true
					break
				end
			end
		elseif op == OP.SET_VISIBILITY then
			vm.visible = (tonumber(a[1]) or 0) ~= 0
		elseif op == OP.ANCHOR_TOP_LEFT then
			vm.anchorLeft, vm.anchorTop = true, true
			bumpGeo(vm)
		elseif op == OP.SET_AUTO_ROTATE then
			vm.autoRotate = tonumber(a[1]) or 0
		elseif op == OP.UV_SCROLL_X then
			vm.uvx = vm.uvx + (a[1] or 0)
			if vm.uvx >= 1 then vm.uvx = vm.uvx - 1
			elseif vm.uvx < 0 then vm.uvx = vm.uvx + 1 end
		elseif op == OP.UV_SCROLL_Y then
			vm.uvy = vm.uvy + (a[1] or 0)
			if vm.uvy >= 1 then vm.uvy = vm.uvy - 1
			elseif vm.uvy < 0 then vm.uvy = vm.uvy + 1 end
		elseif op == OP.SET_Z_WRITE_DISABLE then
			vm.zWriteDisable = (tonumber(a[1]) or 0) ~= 0
		end
		if advance then
			vm.pc = vm.pc + 1
		else
			-- Jump already set pc/time; keep executing at the new time.
		end
		if stoppedHere then break end
	end
	updateAngles(vm)
	updateInterp(vm)
	vm.time = vm.time + 1
	return false
end

function Anm.SetScript(vm, fileKey, scriptId)
	ensureInit()
	local f = files[fileKey]
	Anm.ResetVM(vm)
	vm.fileKey = fileKey
	vm.file = f
	bumpGeo(vm)
	vm.scriptId = scriptId
	vm.instrs = f and f.scripts[scriptId] or nil
	vm.pc = 1
	vm.time = 0
	vm.visible = false
	vm.finished = vm.instrs == nil
	if not vm.instrs then return vm end
	Anm.Step(vm)
	return vm
end

function Anm.Interrupt(vm, id)
	vm.pendingInterrupt = tonumber(id) or 0
end

-- Sprite dimensions helpers (used by tests and enemy bounds).
function Anm.SpriteSize(vm)
	local sp = vm and vm.sprite
	if not sp then return 0, 0 end
	return sp.w, sp.h
end

function Anm.SelfTest()
	local data = {
		stage1 = { anmFiles = {
			test = {
				width = 256, height = 256,
				sprites = { [1] = { x = 0, y = 0, w = 16, h = 16 }, [2] = { x = 16, y = 0, w = 16, h = 16 } },
				scripts = {
					[1] = {
						{ t = 0, o = OP.SET_SPRITE, a = { 1 } },
						{ t = 0, o = OP.SET_SCALE, a = { 2.0, 2.0 } },
						{ t = 4, o = OP.SET_SPRITE, a = { 2 } },
						{ t = 8, o = OP.EXIT_HIDE, a = {} },
					},
				},
			},
		} },
	}
	files = data.stage1.anmFiles
	local vm = Anm.NewVM("test", 1)
	if not vm.sprite or vm.spriteId ~= 1 or vm.scaleX ~= 2 then error("Anm.SelfTest: initial sprite/scale failed") end
	if vm.finished then error("Anm.SelfTest: script finished too early") end
	for _ = 1, 4 do Anm.Step(vm) end
	if vm.spriteId ~= 2 then error("Anm.SelfTest: timed sprite change failed") end
	for _ = 1, 5 do Anm.Step(vm) end
	if not vm.finished then error("Anm.SelfTest: script did not exit") end
	return "ANM VM self-test passed: sprite timing, scale and exit OK"
end

return Anm
