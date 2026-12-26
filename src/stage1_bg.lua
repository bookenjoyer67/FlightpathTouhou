-- Flightpath Touhou: multi-stage STD background runtime (presentation layer).
--
-- Runs the decoded stageN.std camera script, object ANM scripts and projects
-- each stage quad through the same 30-degree perspective camera as Stage.cpp
-- (viewport 384x448), including the source camera facing vector (pitch/yaw
-- from SetupCamera), 3D quad rotations from AnmManager::Draw3DRotated and
-- auto-rotate billboard quads (Stage.cpp RenderObjects). WoW textures are
-- affine 2D, so a projected quad/cell is drawn as its axis-aligned screen
-- bounding rectangle: flat camera + axis-aligned quads remain one exact
-- rectangle; pitched/yawed or 3D-rotated quads are subdivided into a small
-- grid of affine cells. Per-quad depth fog is returned as a factor from the
-- source fog near/far planes; Bg.FogBlend gives the exact D3D linear-fog
-- split used by the renderer (base texture * (1-fog), plus an additive fog
-- colour overlay for fog * fogColor, 0.37.0).
local T = FlightpathTouhou
local Anm = T.Anm

local Bg = {}
T.StageBg = Bg

local floor = math.floor
local abs = math.abs
local PI = math.pi
local tan = math.tan

Bg.VIEW_W, Bg.VIEW_H = 384, 448
Bg.CAMERA_DIST = 224 / tan(PI * (30 / 180) / 2) -- ~835.92 px
local CAM = Bg.CAMERA_DIST

local FOV_ASPECT = Bg.VIEW_W / Bg.VIEW_H

-- ZunColor is AABBGGRR on disk (COLOR_RED_BYTE_IDX=0..3 in ZunColor.hpp),
-- so the low byte is red and the next byte is green.
local function unpackColor(packed)
	packed = tonumber(packed) or 0
	return floor(packed / 16777216) % 256,
		packed % 256,
		floor(packed / 256) % 256,
		floor(packed / 65536) % 256
end

function Bg.New(std, anmData)
	local bg = {
		std = std,
		script = std.script or {},
		index = 1,
		time = 0,
		posX = 0, posY = 0, posZ = 0,
		posInitX = 0, posInitY = 0, posInitZ = 0,
		posFinalX = 0, posFinalY = 0, posFinalZ = 0,
		posStart = 0, posEnd = 0,
		facingX = 0, facingY = 0, facingZ = 1,
		facingInitX = 0, facingInitY = 0, facingInitZ = 1,
		facingFinalX = 0, facingFinalY = 0, facingFinalZ = 1,
		facingDuration = 1, facingTimer = 0,
		fogColor = 0xff000000,
		fogR = 0, fogG = 0, fogB = 0, fogA = 255,
		fogNear = 200, fogFar = 500,
		fogInterpInit = {},
		fogInterpFinal = {},
		fogInterpDuration = 0,
		fogInterpTimer = 0,
		unpause = false,
		objects = {},
	}
	-- Default facing interpolation duration is 1 with timer 0 (AddedCallback).
	bg.facingDuration = 1
	bg.facingTimer = 0
	bg.facingInitX, bg.facingInitY, bg.facingInitZ = 0, 0, 1
	bg.facingFinalX, bg.facingFinalY, bg.facingFinalZ = 0, 0, 1

	for oi, obj in ipairs(std.objectList or {}) do
		local o = { def = obj, active = true, quads = {}, _geomDirty = true, _staticsDirty = true }
		for qi, q in ipairs(obj.quads or {}) do
			local vm = Anm.NewVM("bg_objects", q.anmScript)
			vm.quad = q
			o.quads[qi] = vm
		end
		bg.objects[oi] = o
	end
	return bg
end

local function updateObjects(bg)
	for _, o in ipairs(bg.objects) do
		if o.active then
			local unfinished = 0
			for _, vm in ipairs(o.quads) do
				if not vm.finished then
					Anm.Step(vm)
					o._geomDirty = true
					o._staticsDirty = true
					if not vm.finished then unfinished = unfinished + 1 end
				end
			end
			if unfinished == 0 then o.active = false end
		end
	end
end

-- Stage::OnUpdate (the parts that affect the 2D background: camera path,
-- facing and fog).
function Bg.Step(bg)
	local script = bg.script
	if #script == 0 then return end
	local guard = 0
	while true do
		guard = guard + 1
		if guard > 64 then break end
		local ins = script[bg.index]
		if not ins then break end
		local op = ins.op
		local a = ins.args
		local cont = false
		if op == 0 then -- CAMERA_POSITION_KEY
			if ins.frame == -1 then
				bg.posInitX, bg.posInitY, bg.posInitZ = a[1], a[2], a[3]
				bg.posX, bg.posY, bg.posZ = a[1], a[2], a[3]
			elseif bg.time >= ins.frame then
				bg.posX, bg.posY, bg.posZ = a[1], a[2], a[3]
				bg.posInitX, bg.posInitY, bg.posInitZ = a[1], a[2], a[3]
				bg.posStart = ins.frame
				bg.index = bg.index + 1
				local j = bg.index
				while j <= #script and script[j].op ~= 0 do j = j + 1 end
				if j <= #script then
					bg.posEnd = script[j].frame
					bg.posFinalX, bg.posFinalY, bg.posFinalZ = script[j].args[1], script[j].args[2], script[j].args[3]
				else
					bg.posEnd = ins.frame
					bg.posFinalX, bg.posFinalY, bg.posFinalZ = a[1], a[2], a[3]
				end
			end
		elseif op == 1 then -- FOG
			if bg.time >= ins.frame then
				bg.fogColor = a[1]
				bg.fogA, bg.fogR, bg.fogG, bg.fogB = unpackColor(a[1])
				bg.fogNear, bg.fogFar = a[2], a[3]
				bg.index = bg.index + 1
				bg.fogInterpFinal = { color = a[1], near = a[2], far = a[3] }
				cont = true
			end
		elseif op == 2 then -- CAMERA_FACING
			if bg.time >= ins.frame then
				bg.facingInitX, bg.facingInitY, bg.facingInitZ =
					bg.facingFinalX, bg.facingFinalY, bg.facingFinalZ
				bg.facingFinalX, bg.facingFinalY, bg.facingFinalZ = a[1], a[2], a[3]
				bg.index = bg.index + 1
				cont = true
			end
		elseif op == 3 then -- CAMERA_FACING_INTERP_LINEAR
			if bg.time >= ins.frame then
				bg.facingDuration = a[1]
				bg.facingTimer = 0
				bg.index = bg.index + 1
				cont = true
			end
		elseif op == 4 then -- FOG_INTERP
			if bg.time >= ins.frame then
				bg.fogInterpInit = { color = bg.fogColor, near = bg.fogNear, far = bg.fogFar }
				bg.fogInterpDuration = a[1]
				bg.fogInterpTimer = 0
				bg.index = bg.index + 1
				cont = true
			end
		elseif op == 5 then -- PAUSE
			if bg.unpause then
				bg.index = bg.index + 1
				bg.unpause = false
				cont = true
			end
		else
			bg.index = bg.index + 1
			cont = true
		end
		if not cont then break end
	end
	local ins = script[bg.index]
	-- Position interpolation
	if ins and ins.frame ~= -1 then
		local denom = bg.posEnd - bg.posStart
		if denom ~= 0 then
			local r = (bg.time - bg.posStart) / denom
			bg.posX = (bg.posFinalX - bg.posInitX) * r + bg.posInitX
			bg.posY = (bg.posFinalY - bg.posInitY) * r + bg.posInitY
			bg.posZ = (bg.posFinalZ - bg.posInitZ) * r + bg.posInitZ
		end
	end
	-- Facing interpolation timer
	if bg.facingDuration ~= 0 then
		if bg.facingTimer < bg.facingDuration then
			bg.facingTimer = bg.facingTimer + 1
		else
			bg.facingTimer = bg.facingDuration
		end
		local r = bg.facingTimer / bg.facingDuration
		bg.facingX = bg.facingFinalX * r + bg.facingInitX * (1 - r)
		bg.facingY = bg.facingFinalY * r + bg.facingInitY * (1 - r)
		bg.facingZ = bg.facingFinalZ * r + bg.facingInitZ * (1 - r)
	end
	-- Fog interpolation
	if bg.fogInterpDuration ~= 0 then
		bg.fogInterpTimer = bg.fogInterpTimer + 1
		local r = bg.fogInterpTimer / bg.fogInterpDuration
		if r >= 1 then r = 1 end
		local fi, ff = bg.fogInterpInit, bg.fogInterpFinal
		if fi and ff then
			local ai, ar, ag, ab = unpackColor(fi.color)
			local af, fr, fg, fb = unpackColor(ff.color)
			fr = floor((fr - ar) * r + ar)
			fg = floor((fg - ag) * r + ag)
			fb = floor((fb - ab) * r + ab)
			local na = floor(ai + (af - ai) * r + 0.5)
			if na < 0 then na = 0 elseif na > 255 then na = 255 end
			fr = floor(fr + 0.5); fg = floor(fg + 0.5); fb = floor(fb + 0.5)
			if fr < 0 then fr = 0 elseif fr > 255 then fr = 255 end
			if fg < 0 then fg = 0 elseif fg > 255 then fg = 255 end
			if fb < 0 then fb = 0 elseif fb > 255 then fb = 255 end
			bg.fogA, bg.fogR, bg.fogG, bg.fogB = na, fr, fg, fb
			bg.fogColor = na * 16777216 + fb * 65536 + fg * 256 + fr
			bg.fogNear = (ff.near - fi.near) * r + fi.near
			bg.fogFar = (ff.far - fi.far) * r + fi.far
		end
		if bg.fogInterpTimer >= bg.fogInterpDuration then bg.fogInterpDuration = 0 end
	end
	if not ins or ins.op ~= 5 then bg.time = bg.time + 1 end
	updateObjects(bg)
end

-- Source near plane (SetupCameraStageBackground: D3DXMatrixPerspectiveFovLH
-- near=100); quads/clumps closer than this are clipped by D3D.
Bg.NEAR = 100
Bg.MAX_STRIPS = 4
Bg.MAX_GRID = 3
-- Adaptive affine detail / per-frame cell budget (0.36.0): grid cells are
-- coarsened while their screen-space edge taper stays within this many pixels
-- (never adding cells compared with the old fixed 64px/128px grid), and the
-- total emitted cells per CollectQuads call are deterministically capped.
Bg.CELL_TOLERANCE = 3.0
Bg.CELL_BUDGET = 256
-- Finer intra-cell substeps (0.42.0): after the coarse adaptive grid is
-- chosen, spare per-frame cell budget is spent splitting cells further toward
-- a tighter edge-taper tolerance (up to the bounded substep grid caps below)
-- so perspective/taper distortion inside a cell is reduced without ever
-- exceeding the 256-cell per-frame budget or the per-quad caps. Setting
-- SUBSTEP_TOLERANCE <= 0 disables the finer pass (0.36.0 cell counts).
Bg.SUBSTEP_TOLERANCE = 1.25
Bg.MAX_SUBGRID = 6
Bg.MAX_SUBSTRIPS = 8
-- Conservative whole-instance and per-quad frustum culling (0.45.0).
-- Culling only rejects geometry that would emit no on-screen cell, so the
-- emitted cell list is identical to the uncull path; the flags exist for
-- exact-parity regression tests and diagnostics.
Bg.INSTANCE_CULL = true
Bg.QUAD_CULL = true
Bg.lastStats = {
	cells = 0, coarsened = 0, dropped = 0, refined = 0,
	culled = 0, instancesCulled = 0,
	budget = 256, tolerance = 3.0, substepTolerance = 1.25,
}

-- Exact linear depth-fog split for the affine WoW pipeline (0.37.0).
-- Source D3D table fog computes `tex * vertex * (1 - fog) + fogColor * fog`
-- before alpha/additive blending. WoW can multiply a texture by its vertex
-- colour, so the base pass carries `c * (1 - fog)` and a separate additive
-- solid-colour quad adds `fogColor * fog * alpha`. Black fog has zero additive
-- term (the old multiplicative tint was already exact there); bright fog now
-- brightens toward fogColor instead of staying darkened by the texture.
-- Returns baseR, baseG, baseB, addR, addG, addB (fog clamped to 0..1).
function Bg.FogBlend(r, g, b, a, fog, fogR, fogG, fogB)
	fog = tonumber(fog) or 0
	if fog < 0 then fog = 0 elseif fog > 1 then fog = 1 end
	if fog <= 0.001 then
		return r, g, b, 0, 0, 0
	end
	local keep = 1 - fog
	local alpha = (a == nil) and 1 or a
	if alpha < 0 then alpha = 0 elseif alpha > 1 then alpha = 1 end
	local scale = fog * alpha
	return r * keep, g * keep, b * keep,
		(fogR or 0) * scale, (fogG or 0) * scale, (fogB or 0) * scale
end

local function reduceAngle(a)
	local k = floor(a / PI + 0.5)
	return a - k * PI, k
end

local camScratch = {}
local function buildCamera(bg)
	local fx = tonumber(bg.facingX) or 0
	local fy = tonumber(bg.facingY) or 0
	local fz = tonumber(bg.facingZ) or 1
	if abs(fz) < 1e-6 then fz = 1 end
	local fwdx, fwdy, fwdz = fx, fy, CAM * fz
	local fl = math.sqrt(fwdx * fwdx + fwdy * fwdy + fwdz * fwdz)
	if fl < 1e-9 then fwdx, fwdy, fwdz, fl = 0, 0, 1, 1 end
	fwdx, fwdy, fwdz = fwdx / fl, fwdy / fl, fwdz / fl
	-- right = normalize(cross(up=(0,1,0), forward))
	local ax, az = fwdz, -fwdx
	local al = math.sqrt(ax * ax + az * az)
	if al < 1e-9 then ax, az = 1, 0 else ax, az = ax / al, az / al end
	-- up = cross(forward, right)
	local yx = fwdy * az
	local yy = fwdz * ax - fwdx * az
	local yz = -fwdy * ax
	-- SetupCamera: eye=(W/2, -H/2, -CAM*facingZ), target=(W/2+fx, -H/2+fy, 0)
	local ez = -CAM * fz
	local cam = camScratch
	cam.fwdx, cam.fwdy, cam.fwdz = fwdx, fwdy, fwdz
	cam.ax, cam.ay, cam.az = ax, 0, az
	cam.yx, cam.yy, cam.yz = yx, yy, yz
	cam.ez = ez
	cam.pitched = (abs(fwdx) > 1e-6 or abs(fwdy) > 1e-6)
	cam.yaw = (abs(az) > 1e-6)
	-- Yaw-free camera basis (the common case: all stage facings have facingX
	-- 0): ay=az=yx=camFx=0, so each camera transform drops the zero terms
	-- (5 multiplies instead of 9; 0.52.0).
	cam.flatYaw = (fwdx == 0)
	return cam
end

-- Camera-space transform (vb = view-space depth along the camera forward).
local function toCam(cam, wx, wy, wz)
	local dx = wx - Bg.VIEW_W * 0.5
	local dy = wy + Bg.VIEW_H * 0.5
	local dz = wz - cam.ez
	return dx * cam.ax + dy * cam.ay + dz * cam.az,
		dx * cam.yx + dy * cam.yy + dz * cam.yz,
		dx * cam.fwdx + dy * cam.fwdy + dz * cam.fwdz
end

local function projWorld(cam, wx, wy, wz)
	local vx, vy, vz = toCam(cam, wx, wy, wz)
	if vz <= Bg.NEAR then return nil, nil, vz end
	return Bg.VIEW_W * 0.5 + CAM * vx / vz,
		Bg.VIEW_H * 0.5 - CAM * vy / vz, vz
end

-- Full AnmManager::Draw3DRotated rotation order: X, then Y, then Z
-- (D3DX row-vector matrices, v' = ((v * RX) * RY) * RZ).
local function rot3(x, y, z, crx, srx, cry, sry, crz, srz)
	if srx ~= 0 or crx ~= 1 then
		local ny = y * crx - z * srx
		local nz = y * srx + z * crx
		y, z = ny, nz
	end
	if sry ~= 0 or cry ~= 1 then
		local nx = x * cry + z * sry
		local nz = -x * sry + z * cry
		x, z = nx, nz
	end
	if srz ~= 0 or crz ~= 1 then
		local nx = x * crz - y * srz
		local ny = x * srz + y * crz
		x, y = nx, ny
	end
	return x, y, z
end

-- Writes one projected cell into out[index], reusing the existing table object
-- when CollectQuads is called repeatedly with the same output buffer (the play
-- window passes its persistent bgQuads table every frame), so steady-state
-- rendering allocates no per-cell tables. Inlined into emit (0.47.0) to avoid
-- a second function call + 20-argument forwarding per cell.


-- Projects all visible background quads to playfield-space rectangles.
-- Appends { sheet, x, y, w, h, u0, v0, u1, v1, r,g,b,a, blendAdd, z,
--           zLevel, fog, vz, billboard } entries to out and returns out.
-- A flat camera + axis-aligned quad yields one exact rectangle; pitched/yawed
-- or 3D-rotated quads are subdivided into affine screen-space cells.
-- Reusable per-quad job tables (one pooled slot per visible quad; the pool is
-- only grown when a frame has more quads, so steady frames allocate no cell
-- or job tables). Two passes: pass 1 reserves the coarse adaptive grid within
-- the per-frame budget, then spare budget is spent fairly on finer intra-cell
-- substeps, then pass 2 emits every cell in draw order.
local jobPool = {}
local jobCount = 0
-- Reused cell-writer / grid-vertex / near-clip scratch buffers (0.51.0):
-- steady CollectQuads calls allocate no closure/table/points per cell.
local gridCap = 64
local gX, gY, gZ, gSx, gSy, gU, gV = {}, {}, {}, {}, {}, {}, {}
for i = 1, gridCap do
	gX[i], gY[i], gZ[i], gSx[i], gSy[i], gU[i], gV[i] = 0, 0, 0, 0, 0, 0, 0
end
local clipPX, clipPY, clipPZ = { 0, 0, 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0, 0, 0 }
local clipIdx = { 0, 0, 0, 0 }
local polyPX, polyPY, polyPZ = { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }

-- Release the pooled per-quad job tables (held at module level across frames)
-- when the play window is closed and idle. Returns the number freed.
function Bg.Release()
	local freed = #jobPool
	jobPool = {}
	jobCount = 0
	return freed
end

function Bg.PooledCount()
	return #jobPool
end

local function nextJob()
	jobCount = jobCount + 1
	local j = jobPool[jobCount]
	if not j then
		j = {}
		jobPool[jobCount] = j
	end
	return j
end

-- Conservative per-object local AABB for whole-instance culling: repeated
-- STD instances share the same object ANM quad states, so their bounds are
-- computed once per CollectQuads call and each instance's world AABB is
-- tested against the camera frustum once before its quad list. Billboard
-- objects fall back to per-quad culling (mode 2); objects with no visible
-- sized quads are mode 0 (skip every instance).
local collectStamp = 0
local function computeObjectBounds(obj, cam)
	local min, max, abs = math.min, math.max, math.abs
	if obj._geomDirty or obj._boundsMode == nil then
		local loX, hiX, loY, hiY, loZ, hiZ = 1e30, -1e30, 1e30, -1e30, 1e30, -1e30
		local any = false
		for _, vm in ipairs(obj.quads) do
			local q = vm.quad
			local sp = vm.sprite
			if vm.visible and sp then
				local sx, sy = vm.scaleX, vm.scaleY
				if q.size[1] ~= 0 then sx = q.size[1] / sp.w end
				if q.size[2] ~= 0 then sy = q.size[2] / sp.h end
				local wSigned, hSigned = sp.w * sx, sp.h * sy
				local aw, ah = abs(wSigned), abs(hSigned)
				if aw > 0.001 and ah > 0.001 then
					if floor(tonumber(vm.autoRotate) or 0) == 2 then
						obj._boundsMode = 2
						obj._geomDirty = false
						return
					end
					local hw, hh = aw / 2, ah / 2
					local lcx = q.pos[1]
					if vm.anchorLeft then lcx = lcx + min(0, wSigned) + hw end
					local lcy = -q.pos[2]
					if vm.anchorTop then lcy = lcy - (min(0, hSigned) + hh) end
					local lcz = q.pos[3]
					local r = math.sqrt(hw * hw + hh * hh)
					local x0, x1 = lcx - r, lcx + r
					local y0, y1 = lcy - r, lcy + r
					local z0, z1 = lcz - r, lcz + r
					if x0 < loX then loX = x0 end
					if x1 > hiX then hiX = x1 end
					if y0 < loY then loY = y0 end
					if y1 > hiY then hiY = y1 end
					if z0 < loZ then loZ = z0 end
					if z1 > hiZ then hiZ = z1 end
					any = true
				end
			end
		end
		if not any then
			obj._boundsMode = 0
			obj._geomDirty = false
			return
		end
		obj._bhx, obj._bhy, obj._bhz = (hiX - loX) / 2, (hiY - loY) / 2, (hiZ - loZ) / 2
		obj._bcx, obj._bcy, obj._bcz = (loX + hiX) / 2, (loY + hiY) / 2, (loZ + hiZ) / 2
		obj._boundsMode = 1
		obj._geomDirty = false
	end
	if obj._boundsMode ~= 1 then return end
	local hx, hy, hz = obj._bhx, obj._bhy, obj._bhz
	obj._bex = abs(cam.ax) * hx + abs(cam.ay) * hy + abs(cam.az) * hz
	obj._bey = abs(cam.yx) * hx + abs(cam.yy) * hy + abs(cam.yz) * hz
	obj._bez = abs(cam.fwdx) * hx + abs(cam.fwdy) * hy + abs(cam.fwdz) * hz
end

-- Per-object quad statics (0.47.0): repeated STD instances share the same
-- object quads, so sprite size/UV/colour/anchor/rotation/trig/corner offsets
-- are computed once per CollectQuads call instead of once per instance-quad.
local function prepareObjectQuads(obj)
	local statics = obj._statics
	if not statics then
		statics = {}
		obj._statics = statics
	end
	local quads = obj.quads
	for i = 1, #quads do
		local vm = quads[i]
		local s = statics[i]
		if not s then
			s = {}
			statics[i] = s
		end
		local q = vm.quad
		local sp = vm.sprite
		s.q = q
		if vm.visible and sp then
			local sx = vm.scaleX
			local sy = vm.scaleY
			if q.size[1] ~= 0 then sx = q.size[1] / sp.w end
			if q.size[2] ~= 0 then sy = q.size[2] / sp.h end
			local wSigned, hSigned = sp.w * sx, sp.h * sy
			local aw, ah = abs(wSigned), abs(hSigned)
			if aw > 0.001 and ah > 0.001 then
				s.valid = true
				local hw, hh = aw / 2, ah / 2
				s.hw, s.hh = hw, hh
				if vm.anchorLeft then s.leftPre = math.min(0, wSigned) else s.leftPre = -aw / 2 end
				if vm.anchorTop then s.topPre = math.min(0, hSigned) else s.topPre = -ah / 2 end
				s.radius = math.sqrt(hw * hw + hh * hh)
				local autoRotate = floor(tonumber(vm.autoRotate) or 0)
				s.autoRotate = autoRotate
				s.anchorLeft = vm.anchorLeft
				s.anchorTop = vm.anchorTop
				local texW = (vm.file and vm.file.width) or 256
				local texH = (vm.file and vm.file.height) or 256
				local rx = sp.x % texW
				local ry = sp.y % texH
				local ru0, ru1 = rx / texW, (rx + sp.w) / texW
				local rv0, rv1 = ry / texH, (ry + sp.h) / texH
				if ru1 > 1 and sp.w <= texW then ru1 = 1 end
				if rv1 > 1 and sp.h <= texH then rv1 = 1 end
				s.r, s.g, s.b, s.a = vm.r / 255, vm.g / 255, vm.b / 255, vm.a / 255
				s.blendAdd = vm.blendAdd
				local flipX, flipY = sx < 0, sy < 0
				s.flipX, s.flipY = flipX, flipY
				s.spW, s.spH = sp.w, sp.h
				s.worldW = (q.size[1] ~= 0) and q.size[1] or (sp.w * abs(sx))
				s.uL0 = flipX and ru1 or ru0
				s.uR0 = flipX and ru0 or ru1
				s.vT0 = flipY and rv1 or rv0
				s.vB0 = flipY and rv0 or rv1
				if autoRotate ~= 2 then
					local rxAng, kx = reduceAngle(tonumber(vm.rotationX) or 0)
					local ryAng, ky = reduceAngle(tonumber(vm.rotationY) or 0)
					local rzAng, kz = reduceAngle(tonumber(vm.rotationZ) or 0)
					if kx % 2 ~= 0 then flipY = not flipY end
					if ky % 2 ~= 0 then flipX = not flipX end
					if kz % 2 ~= 0 then flipX = not flipX; flipY = not flipY end
					s.uL = flipX and ru1 or ru0
					s.uR = flipX and ru0 or ru1
					s.vT = flipY and rv1 or rv0
					s.vB = flipY and rv0 or rv1
					s.outOfPlane = abs(rxAng) > 1e-6 or abs(ryAng) > 1e-6
					if abs(rxAng) <= 1e-6 and abs(ryAng) <= 1e-6 and abs(rzAng) <= 1e-6 then
						s.zeroRot = true
						s.rotAxis = false
					else
						s.zeroRot = false
						local crx, srx = math.cos(rxAng), math.sin(rxAng)
						local cry, sry = math.cos(ryAng), math.sin(ryAng)
						local crz, srz = math.cos(rzAng), math.sin(rzAng)
						local l00x, l00y, l00z = rot3(-hw, hh, 0, crx, srx, cry, sry, crz, srz)
						local l10x, l10y, l10z = rot3(hw, hh, 0, crx, srx, cry, sry, crz, srz)
						local l01x, l01y, l01z = rot3(-hw, -hh, 0, crx, srx, cry, sry, crz, srz)
						local l11x, l11y, l11z = rot3(hw, -hh, 0, crx, srx, cry, sry, crz, srz)
						s.l00x, s.l00y, s.l00z = l00x, l00y, l00z
						s.l10x, s.l10y, s.l10z = l10x, l10y, l10z
						s.l01x, s.l01y, s.l01z = l01x, l01y, l01z
						s.l11x, s.l11y, s.l11z = l11x, l11y, l11z
						-- Static in-plane/90-degree axis-aligned detection (0.52.0):
						-- these offsets depend only on the object quad, so the world
						-- rect bounds and rotated-corner UV mapping are cached here
						-- instead of re-detected for every instance every frame.
						s.rotAxis = false
						if abs(l00z - l10z) <= 1e-4 and abs(l00z - l01z) <= 1e-4
							and abs(l00z - l11z) <= 1e-4 then
							local ax1, ax2 = l00x, l00x
							if l10x < ax1 then ax1 = l10x end
							if l10x > ax2 then ax2 = l10x end
							if l01x < ax1 then ax1 = l01x end
							if l01x > ax2 then ax2 = l01x end
							if l11x < ax1 then ax1 = l11x end
							if l11x > ax2 then ax2 = l11x end
							local ay1, ay2 = l00y, l00y
							if l10y < ay1 then ay1 = l10y end
							if l10y > ay2 then ay2 = l10y end
							if l01y < ay1 then ay1 = l01y end
							if l01y > ay2 then ay2 = l01y end
							if l11y < ay1 then ay1 = l11y end
							if l11y > ay2 then ay2 = l11y end
							local eps = 1e-4
							local fit = true
							if not ((abs(l00x - ax1) <= eps or abs(l00x - ax2) <= eps)
								and (abs(l00y - ay1) <= eps or abs(l00y - ay2) <= eps)
								and (abs(l10x - ax1) <= eps or abs(l10x - ax2) <= eps)
								and (abs(l10y - ay1) <= eps or abs(l10y - ay2) <= eps)
								and (abs(l01x - ax1) <= eps or abs(l01x - ax2) <= eps)
								and (abs(l01y - ay1) <= eps or abs(l01y - ay2) <= eps)
								and (abs(l11x - ax1) <= eps or abs(l11x - ax2) <= eps)
								and (abs(l11y - ay1) <= eps or abs(l11y - ay2) <= eps)) then
								fit = false
							end
							if fit then
								s.rotAxis = true
								s.rotZ = l00z
								s.rotMinX, s.rotMaxX = ax1, ax2
								s.rotMinY, s.rotMaxY = ay1, ay2
								local uL, uR, vT, vB = s.uL, s.uR, s.vT, s.vB
								local u00, v00, u10, v10, u01, v01, u11, v11
								-- Match the source recovery priority order for
								-- each world rect corner (TL=x1,y2; TR=x2,y2;
								-- BL=x1,y1; BR=x2,y1).
								if abs(l00x - ax1) <= eps and abs(l00y - ay2) <= eps then
									u00, v00 = uL, vT
								elseif abs(l10x - ax1) <= eps and abs(l10y - ay2) <= eps then
									u00, v00 = uR, vT
								elseif abs(l01x - ax1) <= eps and abs(l01y - ay2) <= eps then
									u00, v00 = uL, vB
								else
									u00, v00 = uR, vB
								end
								if abs(l10x - ax2) <= eps and abs(l10y - ay2) <= eps then
									u10, v10 = uR, vT
								elseif abs(l00x - ax2) <= eps and abs(l00y - ay2) <= eps then
									u10, v10 = uL, vT
								elseif abs(l11x - ax2) <= eps and abs(l11y - ay2) <= eps then
									u10, v10 = uR, vB
								else
									u10, v10 = uL, vB
								end
								if abs(l01x - ax1) <= eps and abs(l01y - ay1) <= eps then
									u01, v01 = uL, vB
								elseif abs(l11x - ax1) <= eps and abs(l11y - ay1) <= eps then
									u01, v01 = uR, vB
								elseif abs(l00x - ax1) <= eps and abs(l00y - ay1) <= eps then
									u01, v01 = uL, vT
								else
									u01, v01 = uR, vT
								end
								if abs(l11x - ax2) <= eps and abs(l11y - ay1) <= eps then
									u11, v11 = uR, vB
								elseif abs(l01x - ax2) <= eps and abs(l01y - ay1) <= eps then
									u11, v11 = uL, vB
								elseif abs(l10x - ax2) <= eps and abs(l10y - ay1) <= eps then
									u11, v11 = uR, vT
								else
									u11, v11 = uL, vT
								end
								s.rotU00, s.rotV00 = u00, v00
								s.rotU10, s.rotV10 = u10, v10
								s.rotU01, s.rotV01 = u01, v01
								s.rotU11, s.rotV11 = u11, v11
							end
						end
					end
				end
			else
				s.valid = false
			end
		else
			s.valid = false
		end
	end
	obj._staticsDirty = false
end

function Bg.CollectQuads(bg, out)
	out = out or {}
	local viewW, viewH = Bg.VIEW_W, Bg.VIEW_H
	local min, max, abs = math.min, math.max, math.abs
	local halfW, halfH = viewW * 0.5, viewH * 0.5
	local NEAR = Bg.NEAR
	local used = 0
	local budget = tonumber(Bg.CELL_BUDGET) or 256
	local tolerance = tonumber(Bg.CELL_TOLERANCE) or 1.25
	local substepTolerance = tonumber(Bg.SUBSTEP_TOLERANCE) or 0
	local maxSubGrid = floor(tonumber(Bg.MAX_SUBGRID) or 6)
	if maxSubGrid < 1 then maxSubGrid = 1 end
	local maxSubStrips = floor(tonumber(Bg.MAX_SUBSTRIPS) or 8)
	if maxSubStrips < 1 then maxSubStrips = 1 end
	local coarsened, dropped, refined, culled, instCulled = 0, 0, 0, 0, 0
	local positionCull = Bg.QUAD_CULL ~= false
	local instanceCull = Bg.INSTANCE_CULL ~= false
	local cam = buildCamera(bg)
	-- Localized camera basis for the hot projection/cell loops: inlining the
	-- toCam/projWorld math avoids ~1500 Lua function calls and repeated
	-- global table lookups per dense background frame (0.46.0).
	local camAx, camAy, camAz = cam.ax, cam.ay, cam.az
	local camYx, camYy, camYz = cam.yx, cam.yy, cam.yz
	local camFx, camFy, camFz = cam.fwdx, cam.fwdy, cam.fwdz
	local camEz = cam.ez
	local flatYaw = cam.flatYaw
	local fogNear = tonumber(bg.fogNear) or 200
	local fogFar = tonumber(bg.fogFar) or 500
	local fogSpan = fogFar - fogNear
	local usedBase = 0
	jobCount = 0
	collectStamp = collectStamp + 1
	local stamp = collectStamp
	for _, inst in ipairs(bg.std.instances or {}) do
		local obj = bg.objects[inst.id + 1]
		if obj then
			local ip = inst.pos
			local skipInstance = false
			if instanceCull then
			if obj._boundsStamp ~= stamp then
				obj._boundsStamp = stamp
				computeObjectBounds(obj, cam)
			end
			skipInstance = obj._boundsMode == 0
			if obj._boundsMode == 1 then
				local wcx = obj._bcx + ip[1] - bg.posX
				local wcy = obj._bcy - ip[2] + bg.posY
				local wcz = obj._bcz + ip[3] - bg.posZ
				local dx = wcx - halfW
				local dy = wcy + halfH
				local dz = wcz - cam.ez
				local vcx, vcy, vcz
				if flatYaw then
					vcx = dx * cam.ax
					vcy = dy * cam.yy + dz * cam.yz
					vcz = dy * cam.fwdy + dz * cam.fwdz
				else
					vcx = dx * cam.ax + dy * cam.ay + dz * cam.az
					vcy = dx * cam.yx + dy * cam.yy + dz * cam.yz
					vcz = dx * cam.fwdx + dy * cam.fwdy + dz * cam.fwdz
				end
				local ex, ey, ez = obj._bex, obj._bey, obj._bez
				if vcz + ez <= NEAR then
					skipInstance = true
				elseif vcz - ez > NEAR then
					local zmin, zmax = vcz - ez, vcz + ez
					local xa, xb = vcx - ex, vcx + ex
					local xminRatio, xmaxRatio
					if xa >= 0 then
						xminRatio, xmaxRatio = xa / zmax, xb / zmin
					elseif xb <= 0 then
						xminRatio, xmaxRatio = xa / zmin, xb / zmax
					else
						xminRatio, xmaxRatio = xa / zmin, xb / zmin
					end
					if halfW + CAM * xminRatio >= viewW
						or halfW + CAM * xmaxRatio <= 0 then
						skipInstance = true
					else
						local ya, yb = vcy - ey, vcy + ey
						local yminRatio, ymaxRatio
						if ya >= 0 then
							yminRatio, ymaxRatio = ya / zmax, yb / zmin
						elseif yb <= 0 then
							yminRatio, ymaxRatio = ya / zmin, yb / zmax
						else
							yminRatio, ymaxRatio = ya / zmin, yb / zmin
						end
						if halfH - CAM * ymaxRatio >= viewH
							or halfH - CAM * yminRatio <= 0 then
							skipInstance = true
						end
					end
				end
			end
			end
		if skipInstance then
			instCulled = instCulled + 1
		else
			if obj._staticsDirty or not obj._statics then
				prepareObjectQuads(obj)
			end
			local zLevel = obj.def.zLevel or 0
			local statics = obj._statics
			for qi = 1, #obj.quads do
				local s = statics[qi]
				if s.valid then
					local q = s.q
					local qx = q.pos[1] + ip[1] - bg.posX
					local qy = q.pos[2] + ip[2] - bg.posY
					local qz = q.pos[3] + ip[3] - bg.posZ
					local autoRotate = s.autoRotate
					local cx, cyw
					local cull = false
					if autoRotate ~= 2 then
						local leftW = qx + s.leftPre
						local topW = qy + s.topPre
						cx = leftW + s.hw
						cyw = -(topW + s.hh)
						if positionCull then
						-- Conservative bounding-sphere frustum cull: the
						-- world-space bounding sphere of the quad is tested
						-- against the near plane and viewport before the four
						-- corner projections/adaptive subdivision. Only
						-- spheres wholly behind the near plane or wholly in
						-- front and completely outside the viewport are
						-- rejected; near-plane-straddling quads keep the
						-- clipping path and every emitted cell is unchanged.
						local radius = s.radius
						local dx = cx - halfW
						local dy = cyw + halfH
						local dz = qz - camEz
						local vcx, vcy, vcz
						if flatYaw then
							vcx = dx * camAx
							vcy = dy * camYy + dz * camYz
							vcz = dy * camFy + dz * camFz
						else
							vcx = dx * camAx + dy * camAy + dz * camAz
							vcy = dx * camYx + dy * camYy + dz * camYz
							vcz = dx * camFx + dy * camFy + dz * camFz
						end
						if vcz + radius <= NEAR then
							cull = true
						elseif vcz - radius > NEAR then
							local zmin, zmax = vcz - radius, vcz + radius
							local xa, xb = vcx - radius, vcx + radius
							local xminRatio, xmaxRatio
							if xa >= 0 then
								xminRatio, xmaxRatio = xa / zmax, xb / zmin
							elseif xb <= 0 then
								xminRatio, xmaxRatio = xa / zmin, xb / zmax
							else
								xminRatio, xmaxRatio = xa / zmin, xb / zmin
							end
							local sxmin = halfW + CAM * xminRatio
							local sxmax = halfW + CAM * xmaxRatio
							if sxmax <= 0 or sxmin >= viewW then
								cull = true
							else
								local ya, yb = vcy - radius, vcy + radius
								local yminRatio, ymaxRatio
								if ya >= 0 then
									yminRatio, ymaxRatio = ya / zmax, yb / zmin
								elseif yb <= 0 then
									yminRatio, ymaxRatio = ya / zmin, yb / zmax
								else
									yminRatio, ymaxRatio = ya / zmin, yb / zmin
								end
								local symin = halfH - CAM * ymaxRatio
								local symax = halfH - CAM * yminRatio
								if symax <= 0 or symin >= viewH then
									cull = true
								end
							end
						end
						end
					end
					if cull then culled = culled + 1 end
					if not cull then
						local r, g, b, a = s.r, s.g, s.b, s.a
						local blendAdd = s.blendAdd
						if autoRotate == 2 then
							-- Stage.cpp RenderObjects billboard branch:
							-- project vm.pos and vm.pos + (worldWidth,0,0),
							-- scale uniformly from the projected width, then
							-- Draw2DSmooth as a screen-space rect.
							local wx, wy, wz = qx, -qy, qz
							local psx, psy, pvz = projWorld(cam, wx, wy, wz)
							if psx then
								local worldW = s.worldW
								local px2 = projWorld(cam, wx + worldW, wy, wz)
								local widthPx
								if px2 then
									widthPx = abs(px2 - psx)
								else
									widthPx = abs(worldW) * CAM / pvz
								end
								local scaleNew = widthPx / s.spW
								local heightPx = s.spH * scaleNew
								local left = s.anchorLeft and psx or (psx - widthPx / 2)
								local top = s.anchorTop and psy or (psy - heightPx / 2)
								if widthPx > 0.01 and heightPx > 0.01
									and left < viewW and left + widthPx > 0
									and top < viewH and top + heightPx > 0 then
									if budget > 0 and usedBase >= budget then
										dropped = dropped + 1
									else
										usedBase = usedBase + 1
										local j = nextJob()
										j.kind = 2
										j.x0, j.y0 = left, top
										j.x1, j.y1 = left + widthPx, top + heightPx
										j.u0, j.v0, j.u1, j.v1 = s.uL0, s.vT0, s.uR0, s.vB0
										j.r, j.g, j.b, j.a = r, g, b, a
										j.blendAdd, j.qz, j.zLevel = blendAdd, qz, zLevel
										local fog
										if fogSpan <= 0 then
											fog = 0
										else
											local f = (pvz - fogNear) / fogSpan
											if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
										end
										j.fog, j.vz = fog, pvz
									end
								end
							end
						else
							local uL, uR, vT, vB = s.uL, s.uR, s.vT, s.vB
							local hw, hh = s.hw, s.hh

							local p00x, p00y, p00z, p10x, p10y, p10z
							local p01x, p01y, p01z, p11x, p11y, p11z
							-- UVs at the four geometric corners (TL,TR,BL,BR).
							local c00u, c00v = uL, vT
							local c10u, c10v = uR, vT
							local c01u, c01v = uL, vB
							local c11u, c11v = uR, vB
							local outOfPlane = s.outOfPlane
							if s.zeroRot then
								p00x, p00y, p00z = cx - hw, cyw + hh, qz
								p10x, p10y, p10z = cx + hw, cyw + hh, qz
								p01x, p01y, p01z = cx - hw, cyw - hh, qz
								p11x, p11y, p11z = cx + hw, cyw - hh, qz
							elseif s.rotAxis then
								-- Static in-plane 90-degree recovery (0.52.0): the
								-- world rect bounds and rotated UV corner mapping
								-- were precomputed with the quad statics above.
								local pz = qz + s.rotZ
								p00x, p00y, p00z = cx + s.rotMinX, cyw + s.rotMaxY, pz
								p10x, p10y, p10z = cx + s.rotMaxX, cyw + s.rotMaxY, pz
								p01x, p01y, p01z = cx + s.rotMinX, cyw + s.rotMinY, pz
								p11x, p11y, p11z = cx + s.rotMaxX, cyw + s.rotMinY, pz
								c00u, c00v = s.rotU00, s.rotV00
								c10u, c10v = s.rotU10, s.rotV10
								c01u, c01v = s.rotU01, s.rotV01
								c11u, c11v = s.rotU11, s.rotV11
								outOfPlane = false
							else
								p00x, p00y, p00z = cx + s.l00x, cyw + s.l00y, qz + s.l00z
								p10x, p10y, p10z = cx + s.l10x, cyw + s.l10y, qz + s.l10z
								p01x, p01y, p01z = cx + s.l01x, cyw + s.l01y, qz + s.l01z
								p11x, p11y, p11z = cx + s.l11x, cyw + s.l11y, qz + s.l11z
							end

							local nx, ny = 1, 1
							local needsGrid = cam.pitched or outOfPlane
							local skipQuad = false
							local quadDw, quadDh = 0, 0
							local singleProj = false
							local sp1x, sp1y, sp1z, sp2x, sp2y, sp2z
							local sp3x, sp3y, sp3z, sp4x, sp4y, sp4z
							local v00x, v00y, v00z, v10x, v10y, v10z
							local v01x, v01y, v01z, v11x, v11y, v11z
							if not needsGrid then
								-- Flat/axis-aligned quads are one exact cell; cull
								-- completely off-screen quads before reserving
								-- budget so later visible quads are never starved.
								local d1x, d1y, d1z = p00x - halfW, p00y + halfH, p00z - camEz
								local v1x, v1y, v1z
								local d2x, d2y, d2z = p10x - halfW, p10y + halfH, p10z - camEz
								local v2x, v2y, v2z
								local d3x, d3y, d3z = p01x - halfW, p01y + halfH, p01z - camEz
								local v3x, v3y, v3z
								local d4x, d4y, d4z = p11x - halfW, p11y + halfH, p11z - camEz
								local v4x, v4y, v4z
								if flatYaw then
									v1x, v1y, v1z = d1x * camAx, d1y * camYy + d1z * camYz, d1y * camFy + d1z * camFz
									v2x, v2y, v2z = d2x * camAx, d2y * camYy + d2z * camYz, d2y * camFy + d2z * camFz
									v3x, v3y, v3z = d3x * camAx, d3y * camYy + d3z * camYz, d3y * camFy + d3z * camFz
									v4x, v4y, v4z = d4x * camAx, d4y * camYy + d4z * camYz, d4y * camFy + d4z * camFz
								else
									v1x = d1x * camAx + d1y * camAy + d1z * camAz
									v1y = d1x * camYx + d1y * camYy + d1z * camYz
									v1z = d1x * camFx + d1y * camFy + d1z * camFz
									v2x = d2x * camAx + d2y * camAy + d2z * camAz
									v2y = d2x * camYx + d2y * camYy + d2z * camYz
									v2z = d2x * camFx + d2y * camFy + d2z * camFz
									v3x = d3x * camAx + d3y * camAy + d3z * camAz
									v3y = d3x * camYx + d3y * camYy + d3z * camYz
									v3z = d3x * camFx + d3y * camFy + d3z * camFz
									v4x = d4x * camAx + d4y * camAy + d4z * camAz
									v4y = d4x * camYx + d4y * camYy + d4z * camYz
									v4z = d4x * camFx + d4y * camFy + d4z * camFz
								end
								local c1x, c1y
								if v1z > NEAR then c1x, c1y = halfW + CAM * v1x / v1z, halfH - CAM * v1y / v1z end
								local c2x, c2y
								if v2z > NEAR then c2x, c2y = halfW + CAM * v2x / v2z, halfH - CAM * v2y / v2z end
								local c3x, c3y
								if v3z > NEAR then c3x, c3y = halfW + CAM * v3x / v3z, halfH - CAM * v3y / v3z end
								local c4x, c4y
								if v4z > NEAR then c4x, c4y = halfW + CAM * v4x / v4z, halfH - CAM * v4y / v4z end
								local fc, x0, x1, y0, y1 = 0, 1e30, -1e30, 1e30, -1e30
								if c1x then fc = fc + 1
									if c1x < x0 then x0 = c1x end; if c1x > x1 then x1 = c1x end
									if c1y < y0 then y0 = c1y end; if c1y > y1 then y1 = c1y end end
								if c2x then fc = fc + 1
									if c2x < x0 then x0 = c2x end; if c2x > x1 then x1 = c2x end
									if c2y < y0 then y0 = c2y end; if c2y > y1 then y1 = c2y end end
								if c3x then fc = fc + 1
									if c3x < x0 then x0 = c3x end; if c3x > x1 then x1 = c3x end
									if c3y < y0 then y0 = c3y end; if c3y > y1 then y1 = c3y end end
								if c4x then fc = fc + 1
									if c4x < x0 then x0 = c4x end; if c4x > x1 then x1 = c4x end
									if c4y < y0 then y0 = c4y end; if c4y > y1 then y1 = c4y end end
								if fc == 0 then
									skipQuad = true
								elseif fc == 4 and (x1 <= 0 or x0 >= viewW or y1 <= 0 or y0 >= viewH) then
									skipQuad = true
								elseif fc == 4 then
									-- The single-cell emit below can reuse these
									-- exact corner projections instead of repeating
									-- the 4 bilinear/camera/project evaluations.
									singleProj = true
									sp1x, sp1y, sp1z = c1x, c1y, v1z
									sp2x, sp2y, sp2z = c2x, c2y, v2z
									sp3x, sp3y, sp3z = c4x, c4y, v4z
									sp4x, sp4y, sp4z = c3x, c3y, v3z
								end
							end
							if needsGrid then
								local minx, maxx, miny, maxy = 1e30, -1e30, 1e30, -1e30
								local frontCount = 0
								local s00x, s00y, s00z, s10x, s10y, s10z
								local s01x, s01y, s01z, s11x, s11y, s11z
								local psx, psy
								local gdx, gdy, gdz = p00x - halfW, p00y + halfH, p00z - camEz
								local gvx, gvy, gvz
								if flatYaw then
									gvx = gdx * camAx
									gvy = gdy * camYy + gdz * camYz
									gvz = gdy * camFy + gdz * camFz
								else
									gvx = gdx * camAx + gdy * camAy + gdz * camAz
									gvy = gdx * camYx + gdy * camYy + gdz * camYz
									gvz = gdx * camFx + gdy * camFy + gdz * camFz
								end
								v00x, v00y, v00z = gvx, gvy, gvz
								if gvz > NEAR then
									psx, psy = halfW + CAM * gvx / gvz, halfH - CAM * gvy / gvz
									frontCount = frontCount + 1
									s00x, s00y, s00z = psx, psy, gvz
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								gdx, gdy, gdz = p10x - halfW, p10y + halfH, p10z - camEz
								if flatYaw then
									gvx = gdx * camAx
									gvy = gdy * camYy + gdz * camYz
									gvz = gdy * camFy + gdz * camFz
								else
									gvx = gdx * camAx + gdy * camAy + gdz * camAz
									gvy = gdx * camYx + gdy * camYy + gdz * camYz
									gvz = gdx * camFx + gdy * camFy + gdz * camFz
								end
								v10x, v10y, v10z = gvx, gvy, gvz
								if gvz > NEAR then
									psx, psy = halfW + CAM * gvx / gvz, halfH - CAM * gvy / gvz
									frontCount = frontCount + 1
									s10x, s10y, s10z = psx, psy, gvz
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								gdx, gdy, gdz = p01x - halfW, p01y + halfH, p01z - camEz
								if flatYaw then
									gvx = gdx * camAx
									gvy = gdy * camYy + gdz * camYz
									gvz = gdy * camFy + gdz * camFz
								else
									gvx = gdx * camAx + gdy * camAy + gdz * camAz
									gvy = gdx * camYx + gdy * camYy + gdz * camYz
									gvz = gdx * camFx + gdy * camFy + gdz * camFz
								end
								v01x, v01y, v01z = gvx, gvy, gvz
								if gvz > NEAR then
									psx, psy = halfW + CAM * gvx / gvz, halfH - CAM * gvy / gvz
									frontCount = frontCount + 1
									s01x, s01y, s01z = psx, psy, gvz
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								gdx, gdy, gdz = p11x - halfW, p11y + halfH, p11z - camEz
								if flatYaw then
									gvx = gdx * camAx
									gvy = gdy * camYy + gdz * camYz
									gvz = gdy * camFy + gdz * camFz
								else
									gvx = gdx * camAx + gdy * camAy + gdz * camAz
									gvy = gdx * camYx + gdy * camYy + gdz * camYz
									gvz = gdx * camFx + gdy * camFy + gdz * camFz
								end
								v11x, v11y, v11z = gvx, gvy, gvz
								if gvz > NEAR then
									psx, psy = halfW + CAM * gvx / gvz, halfH - CAM * gvy / gvz
									frontCount = frontCount + 1
									s11x, s11y, s11z = psx, psy, gvz
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								if frontCount == 4 then
									singleProj = true
									sp1x, sp1y, sp1z = s00x, s00y, s00z
									sp2x, sp2y, sp2z = s10x, s10y, s10z
									sp3x, sp3y, sp3z = s11x, s11y, s11z
									sp4x, sp4y, sp4z = s01x, s01y, s01z
								end
								if frontCount == 0 then
									skipQuad = true
								elseif frontCount == 4 and (maxx <= 0 or minx >= viewW
									or maxy <= 0 or miny >= viewH) then
									skipQuad = true
								elseif frontCount < 4 then
									nx = (outOfPlane or cam.yaw) and 2 or 1
									ny = 3
								else
									-- Adaptive affine detail: subdivide only as far as
									-- the screen-space edge taper needs to stay within
									-- CELL_TOLERANCE pixels (previously every pitched
									-- quad was split to the 64px/4-strip cap even when
									-- its projection was nearly affine).
									local wpx, hpx = maxx - minx, maxy - miny
									local maxNy = outOfPlane and Bg.MAX_GRID or Bg.MAX_STRIPS
									local oldNx, oldNy
									if outOfPlane or cam.yaw then
										oldNx = floor(math.ceil(wpx / 128))
										if oldNx < 1 then oldNx = 1 elseif oldNx > Bg.MAX_GRID then oldNx = Bg.MAX_GRID end
									else
										oldNx = 1
									end
									oldNy = floor(math.ceil(hpx / 64))
									if oldNy < 1 then oldNy = 1 elseif oldNy > maxNy then oldNy = maxNy end
									local wTop = math.sqrt((s10x - s00x) ^ 2 + (s10y - s00y) ^ 2)
									local wBot = math.sqrt((s11x - s01x) ^ 2 + (s11y - s01y) ^ 2)
									local hL = math.sqrt((s01x - s00x) ^ 2 + (s01y - s00y) ^ 2)
									local hR = math.sqrt((s11x - s10x) ^ 2 + (s11y - s10y) ^ 2)
									local dw, dh = abs(wTop - wBot), abs(hL - hR)
									quadDw, quadDh = dw, dh
									local errNx = 1
									if outOfPlane or cam.yaw then
										errNx = floor(math.ceil(dh / (2 * tolerance)))
										if errNx < 1 then errNx = 1 elseif errNx > Bg.MAX_GRID then errNx = Bg.MAX_GRID end
									end
									local errNy = floor(math.ceil(dw / (2 * tolerance)))
									if errNy < 1 then errNy = 1 elseif errNy > maxNy then errNy = maxNy end
									-- Adaptive detail only coarsens the old fixed-pixel
									-- grid; finer substeps are added later only when
									-- spare budget allows.
									nx = min(oldNx, errNx)
									ny = min(oldNy, errNy)
									if outOfPlane then
										if oldNx >= 2 and nx < 2 then nx = 2 end
										if oldNy >= 2 and ny < 2 then ny = 2 end
									end
								end
							end
							if not skipQuad then
								if needsGrid then
									local remaining = budget - usedBase
									if budget > 0 and nx * ny > remaining then
										if remaining < 1 then
											skipQuad = true
											dropped = dropped + 1
										else
											coarsened = coarsened + 1
											if nx > remaining then nx = remaining end
											if ny > floor(remaining / nx) then ny = floor(remaining / nx) end
											if ny < 1 then ny = 1 end
											if nx * ny > remaining then nx = 1 end
										end
									end
								else
									if budget > 0 and usedBase >= budget then
										skipQuad = true
										dropped = dropped + 1
									end
								end
							end
							if not skipQuad then
								usedBase = usedBase + nx * ny
								local targetNx, targetNy = nx, ny
								if substepTolerance > 0 then
									local fineMaxNx = (outOfPlane or cam.yaw) and maxSubGrid or 1
									local fineMaxNy = outOfPlane and maxSubGrid or maxSubStrips
									targetNx = floor(math.ceil(quadDh / (2 * substepTolerance)))
									if targetNx < 1 then targetNx = 1 elseif targetNx > fineMaxNx then targetNx = fineMaxNx end
									targetNy = floor(math.ceil(quadDw / (2 * substepTolerance)))
									if targetNy < 1 then targetNy = 1 elseif targetNy > fineMaxNy then targetNy = fineMaxNy end
									if targetNx < nx then targetNx = nx end
									if targetNy < ny then targetNy = ny end
								end
								local j = nextJob()
								j.kind = 1
								-- Camera-space bilinear coefficients (0.47.0): transform
								-- the quad's 4 corners once instead of camera-transforming
								-- all 4 corners of every emitted cell.
								if not (singleProj and nx == 1 and ny == 1
									and targetNx == 1 and targetNy == 1) then
									local q00x, q00y, q00z, q10x, q10y, q10z
									local q01x, q01y, q01z, q11x, q11y, q11z
									if singleProj and needsGrid then
										-- Reuse the camera-space corner coordinates
										-- already computed by the grid projection
										-- above (bit-identical arithmetic order).
										q00x, q00y, q00z = v00x, v00y, v00z
										q10x, q10y, q10z = v10x, v10y, v10z
										q01x, q01y, q01z = v01x, v01y, v01z
										q11x, q11y, q11z = v11x, v11y, v11z
									elseif flatYaw then
										local ax, ay, az = p00x - halfW, p00y + halfH, p00z - camEz
										q00x = ax * camAx
										q00y = ay * camYy + az * camYz
										q00z = ay * camFy + az * camFz
										ax, ay, az = p10x - halfW, p10y + halfH, p10z - camEz
										q10x = ax * camAx
										q10y = ay * camYy + az * camYz
										q10z = ay * camFy + az * camFz
										ax, ay, az = p01x - halfW, p01y + halfH, p01z - camEz
										q01x = ax * camAx
										q01y = ay * camYy + az * camYz
										q01z = ay * camFy + az * camFz
										ax, ay, az = p11x - halfW, p11y + halfH, p11z - camEz
										q11x = ax * camAx
										q11y = ay * camYy + az * camYz
										q11z = ay * camFy + az * camFz
									else
										local ax, ay, az = p00x - halfW, p00y + halfH, p00z - camEz
										q00x = ax * camAx + ay * camAy + az * camAz
										q00y = ax * camYx + ay * camYy + az * camYz
										q00z = ax * camFx + ay * camFy + az * camFz
										ax, ay, az = p10x - halfW, p10y + halfH, p10z - camEz
										q10x = ax * camAx + ay * camAy + az * camAz
										q10y = ax * camYx + ay * camYy + az * camYz
										q10z = ax * camFx + ay * camFy + az * camFz
										ax, ay, az = p01x - halfW, p01y + halfH, p01z - camEz
										q01x = ax * camAx + ay * camAy + az * camAz
										q01y = ax * camYx + ay * camYy + az * camYz
										q01z = ax * camFx + ay * camFy + az * camFz
										ax, ay, az = p11x - halfW, p11y + halfH, p11z - camEz
										q11x = ax * camAx + ay * camAy + az * camAz
										q11y = ax * camYx + ay * camYy + az * camYz
										q11z = ax * camFx + ay * camFy + az * camFz
									end
									j.cx0, j.cxu, j.cxv, j.cxuv =
										q00x, q10x - q00x, q01x - q00x, q11x - q10x - q01x + q00x
									j.cy0, j.cyu, j.cyv, j.cyuv =
										q00y, q10y - q00y, q01y - q00y, q11y - q10y - q01y + q00y
									j.cz0, j.czu, j.czv, j.czuv =
										q00z, q10z - q00z, q01z - q00z, q11z - q10z - q01z + q00z
								end
								j.c00u, j.c00v = c00u, c00v
								j.c10u, j.c10v = c10u, c10v
								j.c01u, j.c01v = c01u, c01v
								j.c11u, j.c11v = c11u, c11v
								j.r, j.g, j.b, j.a = r, g, b, a
								j.blendAdd, j.qz, j.zLevel = blendAdd, qz, zLevel
								j.nx, j.ny = nx, ny
								j.targetNx, j.targetNy = targetNx, targetNy
								j.quadDw, j.quadDh = quadDw, quadDh
								j.single = singleProj
								if singleProj then
									j.sp1x, j.sp1y, j.sp1z = sp1x, sp1y, sp1z
									j.sp2x, j.sp2y, j.sp2z = sp2x, sp2y, sp2z
									j.sp3x, j.sp3y, j.sp3z = sp3x, sp3y, sp3z
									j.sp4x, j.sp4y, j.sp4z = sp4x, sp4y, sp4z
								end
							end
						end
					end
				end
			end
		end
		end
	end

	-- Finer intra-cell substeps (0.42.0): round-robin over all reserved quads
	-- so spare budget splits cells fairly where taper error asks for it;
	-- base cells are never dropped/coarsened to make room.
	if substepTolerance > 0 and jobCount > 0 then
		local active = true
		while active do
			active = false
			for i = 1, jobCount do
				local j = jobPool[i]
				if j.kind == 1 and (j.nx < j.targetNx or j.ny < j.targetNy) then
					local canNx = j.nx < j.targetNx
					local canNy = j.ny < j.targetNy
					local growX
					if canNx and canNy then
						growX = (j.quadDh / j.nx) >= (j.quadDw / j.ny)
					else
						growX = canNx
					end
					local cost = growX and j.ny or j.nx
					if budget <= 0 or usedBase + cost <= budget then
						if growX then j.nx = j.nx + 1 else j.ny = j.ny + 1 end
						usedBase = usedBase + cost
						refined = refined + cost
						active = true
					end
				end
			end
		end
	end

	-- Emit all prepared cells in draw order. Cell writes and fog clamps are
	-- inlined here (0.51.0) instead of calling a per-call emit closure/fogAt
	-- closure for every cell. Single-column strip jobs stream row boundaries
	-- in locals; wider out-of-plane/yaw grids evaluate each bilinear grid
	-- vertex and its projection once instead of four times per cell.
	for i = 1, jobCount do
		local j = jobPool[i]
		if j.kind == 2 then
			local x0, y0, x1, y1 = j.x0, j.y0, j.x1, j.y1
			local u0, v0, u1, v1 = j.u0, j.v0, j.u1, j.v1
			local r, g, b, a = j.r, j.g, j.b, j.a
			local blendAdd, qz, zLevel = j.blendAdd, j.qz, j.zLevel
			local vzAvg = j.vz
			local fog = j.fog
			if budget > 0 and used >= budget then
				dropped = dropped + 1
			else
				used = used + 1
				local q = out[used]
				if not q then
					q = {}
					out[used] = q
				end
				q.sheet = "bg_objects"
				q.x = x0
				q.y = y0
				q.w = x1 - x0
				q.h = y1 - y0
				q.u0 = u0
				q.v0 = v0
				q.u1 = u1
				q.v1 = v1
				q.r = r
				q.g = g
				q.b = b
				q.a = a
				q.blendAdd = blendAdd
				q.z = qz
				q.zLevel = zLevel
				q.fog = fog
				q.vz = vzAvg
				q.billboard = true
			end
		elseif j.single and j.nx == 1 and j.ny == 1 then
			-- Single-cell fast path (0.47.0): the quad-level grid projection
			-- already computed exact projected corners and camera depths at
			-- ua/vb = 0/1, which are identical to the emit loop's bilinear
			-- field at the four cell corners (byte-identical cells).
			local x0, x1 = j.sp1x, j.sp1x
			local sx = j.sp2x
			if sx < x0 then x0 = sx end
			if sx > x1 then x1 = sx end
			sx = j.sp3x
			if sx < x0 then x0 = sx end
			if sx > x1 then x1 = sx end
			sx = j.sp4x
			if sx < x0 then x0 = sx end
			if sx > x1 then x1 = sx end
			local y0, y1 = j.sp1y, j.sp1y
			local sy = j.sp2y
			if sy < y0 then y0 = sy end
			if sy > y1 then y1 = sy end
			sy = j.sp3y
			if sy < y0 then y0 = sy end
			if sy > y1 then y1 = sy end
			sy = j.sp4y
			if sy < y0 then y0 = sy end
			if sy > y1 then y1 = sy end
			if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
				and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
				local c00u, c00v = j.c00u, j.c00v
				local duu, duv = j.c10u - c00u, j.c01u - c00u
				local duuv = j.c11u - j.c10u - j.c01u + c00u
				local dvu, dvv = j.c10v - c00v, j.c01v - c00v
				local dvuv = j.c11v - j.c10v - j.c01v + c00v
				local u0 = c00u
				local v0 = c00v
				local u1 = c00u + duu * 1 + duv * 1 + duuv * 1
				local v1 = c00v + dvu * 1 + dvv * 1 + dvuv * 1
				local vzAvg = (j.sp1z + j.sp2z + j.sp3z + j.sp4z) * 0.25
				local r, g, b, a = j.r, j.g, j.b, j.a
				local blendAdd, qz, zLevel = j.blendAdd, j.qz, j.zLevel
				local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) / fogSpan
	if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
end
				if budget > 0 and used >= budget then
	dropped = dropped + 1
else
	used = used + 1
	local q = out[used]
	if not q then
		q = {}
		out[used] = q
	end
	q.sheet = "bg_objects"
	q.x = x0
	q.y = y0
	q.w = x1 - x0
	q.h = y1 - y0
	q.u0 = u0
	q.v0 = v0
	q.u1 = u1
	q.v1 = v1
	q.r = r
	q.g = g
	q.b = b
	q.a = a
	q.blendAdd = blendAdd
	q.z = qz
	q.zLevel = zLevel
	q.fog = fog
	q.vz = vzAvg
	q.billboard = nil
end
			end
		else
			local nx, ny = j.nx, j.ny
			local cx0, cxu, cxv, cxuv = j.cx0, j.cxu, j.cxv, j.cxuv
			local cy0, cyu, cyv, cyuv = j.cy0, j.cyu, j.cyv, j.cyuv
			local cz0, czu, czv, czuv = j.cz0, j.czu, j.czv, j.czuv
			local c00u, c00v = j.c00u, j.c00v
			local c10u, c10v = j.c10u, j.c10v
			local c01u, c01v = j.c01u, j.c01v
			local c11u, c11v = j.c11u, j.c11v
			local r, g, b, a = j.r, j.g, j.b, j.a
			local blendAdd, qz, zLevel = j.blendAdd, j.qz, j.zLevel
			local invNx, invNy = 1 / nx, 1 / ny
			local duu, duv, duuv = c10u - c00u, c01u - c00u, c11u - c10u - c01u + c00u
			local dvu, dvv, dvuv = c10v - c00v, c01v - c00v, c11v - c10v - c01v + c00v
			if nx == 1 then
				-- Single-column strip streaming: carry the shared top corners
				-- and projections in locals across the ny cells.
				local vl = 0
				local tlx = cx0 + cxv * vl
				local tly = cy0 + cyv * vl
				local tlz = cz0 + czv * vl
				local trx = cx0 + cxu + cxv * vl + cxuv * vl
				local try_ = cy0 + cyu + cyv * vl + cyuv * vl
				local trz = cz0 + czu + czv * vl + czuv * vl
				local tlu = c00u + duv * vl
				local tlv = c00v + dvv * vl
				local tlsx, tlsy, trsx, trsy
				if tlz >= NEAR then
					tlsx, tlsy = halfW + CAM * tlx / tlz, halfH - CAM * tly / tlz
				end
				if trz >= NEAR then
					trsx, trsy = halfW + CAM * trx / trz, halfH - CAM * try_ / trz
				end
				for iy = 0, ny - 1 do
					local vb = vl + invNy
					local blx = cx0 + cxv * vb
					local bly = cy0 + cyv * vb
					local blz = cz0 + czv * vb
					local brx = cx0 + cxu + cxv * vb + cxuv * vb
					local bry = cy0 + cyu + cyv * vb + cyuv * vb
					local brz = cz0 + czu + czv * vb + czuv * vb
					local blu = c00u + duv * vb
					local blv = c00v + dvv * vb
					local bru = c00u + duu + duv * vb + duuv * vb
					local brv = c00v + dvu + dvv * vb + dvuv * vb
					local blsx, blsy, brsx, brsy
					if blz >= NEAR then
						blsx, blsy = halfW + CAM * blx / blz, halfH - CAM * bly / blz
					end
					if brz >= NEAR then
						brsx, brsy = halfW + CAM * brx / brz, halfH - CAM * bry / brz
					end
					local minz, maxz = tlz, tlz
					if trz < minz then minz = trz end
					if trz > maxz then maxz = trz end
					if brz < minz then minz = brz end
					if brz > maxz then maxz = brz end
					if blz < minz then minz = blz end
					if blz > maxz then maxz = blz end
					if minz >= NEAR then
						local x0, x1 = tlsx, tlsx
						local sx = trsx
						if sx < x0 then x0 = sx end
						if sx > x1 then x1 = sx end
						sx = brsx
						if sx < x0 then x0 = sx end
						if sx > x1 then x1 = sx end
						sx = blsx
						if sx < x0 then x0 = sx end
						if sx > x1 then x1 = sx end
						local y0, y1 = tlsy, tlsy
						local sy = trsy
						if sy < y0 then y0 = sy end
						if sy > y1 then y1 = sy end
						sy = brsy
						if sy < y0 then y0 = sy end
						if sy > y1 then y1 = sy end
						sy = blsy
						if sy < y0 then y0 = sy end
						if sy > y1 then y1 = sy end
						if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
							and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
							local vzAvg = (tlz + trz + brz + blz) * 0.25
							local u0, v0 = tlu, tlv
							local u1, v1 = bru, brv
							local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) / fogSpan
	if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
end
							if budget > 0 and used >= budget then
	dropped = dropped + 1
else
	used = used + 1
	local q = out[used]
	if not q then
		q = {}
		out[used] = q
	end
	q.sheet = "bg_objects"
	q.x = x0
	q.y = y0
	q.w = x1 - x0
	q.h = y1 - y0
	q.u0 = u0
	q.v0 = v0
	q.u1 = u1
	q.v1 = v1
	q.r = r
	q.g = g
	q.b = b
	q.a = a
	q.blendAdd = blendAdd
	q.z = qz
	q.zLevel = zLevel
	q.fog = fog
	q.vz = vzAvg
	q.billboard = nil
end
						end
					elseif maxz > NEAR then
						polyPX[1], polyPX[2], polyPX[3], polyPX[4] = tlx, trx, brx, blx
						polyPY[1], polyPY[2], polyPY[3], polyPY[4] = tly, try_, bry, bly
						polyPZ[1], polyPZ[2], polyPZ[3], polyPZ[4] = tlz, trz, brz, blz
						local cn = 0
						local prevX, prevY, prevZ = blx, bly, blz
						local prevIn = blz >= NEAR
						for pi = 1, 4 do
							local curX, curY, curZ = polyPX[pi], polyPY[pi], polyPZ[pi]
							local curIn = curZ >= NEAR
							if curIn ~= prevIn then
								local t = (NEAR - prevZ) / (curZ - prevZ)
								cn = cn + 1
								clipPX[cn] = prevX + (curX - prevX) * t
								clipPY[cn] = prevY + (curY - prevY) * t
								clipPZ[cn] = NEAR
							end
							if curIn then
								cn = cn + 1
								clipPX[cn] = curX
								clipPY[cn] = curY
								clipPZ[cn] = curZ
							end
							prevX, prevY, prevZ, prevIn = curX, curY, curZ, curIn
						end
						if cn >= 3 then
							local x0, x1, y0, y1 = 1e30, -1e30, 1e30, -1e30
							local zsum = 0
							for pi = 1, cn do
								local pz = clipPZ[pi]
								local px = halfW + CAM * clipPX[pi] / pz
								local py = halfH - CAM * clipPY[pi] / pz
								if px < x0 then x0 = px end
								if px > x1 then x1 = px end
								if py < y0 then y0 = py end
								if py > y1 then y1 = py end
								zsum = zsum + pz
							end
							if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
								and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
								local vzAvg = zsum / cn
								local u0, v0 = tlu, tlv
								local u1, v1 = bru, brv
								local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) / fogSpan
	if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
end
								if budget > 0 and used >= budget then
	dropped = dropped + 1
else
	used = used + 1
	local q = out[used]
	if not q then
		q = {}
		out[used] = q
	end
	q.sheet = "bg_objects"
	q.x = x0
	q.y = y0
	q.w = x1 - x0
	q.h = y1 - y0
	q.u0 = u0
	q.v0 = v0
	q.u1 = u1
	q.v1 = v1
	q.r = r
	q.g = g
	q.b = b
	q.a = a
	q.blendAdd = blendAdd
	q.z = qz
	q.zLevel = zLevel
	q.fog = fog
	q.vz = vzAvg
	q.billboard = nil
end
							end
						end
					end
					tlx, tly, tlz = blx, bly, blz
					trx, try_, trz = brx, bry, brz
					tlu, tlv = blu, blv
					tlsx, tlsy = blsx, blsy
					trsx, trsy = brsx, brsy
					vl = vb
				end
			else
				local ncols = nx + 1
				local count = ncols * (ny + 1)
				if count > gridCap then
					local newCap = count * 2
					for gi = gridCap + 1, newCap do
						gX[gi], gY[gi], gZ[gi], gSx[gi], gSy[gi], gU[gi], gV[gi] = 0, 0, 0, 0, 0, 0, 0
					end
					gridCap = newCap
				end
				-- Evaluate the bilinear camera-space/UV field and perspective
				-- projection once per grid vertex for wider grids.
				for iy = 0, ny do
					local v = iy * invNy
					local row = iy * ncols + 1
					for ix = 0, nx do
						local u = ix * invNx
						local uv = u * v
						local idx = row + ix
						gU[idx] = c00u + duu * u + duv * v + duuv * uv
						gV[idx] = c00v + dvu * u + dvv * v + dvuv * uv
						local px = cx0 + cxu * u + cxv * v + cxuv * uv
						local py = cy0 + cyu * u + cyv * v + cyuv * uv
						local pz = cz0 + czu * u + czv * v + czuv * uv
						gX[idx], gY[idx], gZ[idx] = px, py, pz
						if pz >= NEAR then
							gSx[idx] = halfW + CAM * px / pz
							gSy[idx] = halfH - CAM * py / pz
						end
					end
				end
				for iy = 0, ny - 1 do
					local row = iy * ncols + 1
					local nextRow = row + ncols
					for ix = 0, nx - 1 do
						local i1 = row + ix
						local i2 = i1 + 1
						local i4 = nextRow + ix
						local i3 = i4 + 1
						local c1z, c2z, c3z, c4z = gZ[i1], gZ[i2], gZ[i3], gZ[i4]
						local minz, maxz = c1z, c1z
						if c2z < minz then minz = c2z end
						if c2z > maxz then maxz = c2z end
						if c3z < minz then minz = c3z end
						if c3z > maxz then maxz = c3z end
						if c4z < minz then minz = c4z end
						if c4z > maxz then maxz = c4z end
						if minz >= NEAR then
							local sx1, sx2, sx3, sx4 = gSx[i1], gSx[i2], gSx[i3], gSx[i4]
							local sy1, sy2, sy3, sy4 = gSy[i1], gSy[i2], gSy[i3], gSy[i4]
							local x0, x1 = sx1, sx1
							if sx2 < x0 then x0 = sx2 end
							if sx2 > x1 then x1 = sx2 end
							if sx3 < x0 then x0 = sx3 end
							if sx3 > x1 then x1 = sx3 end
							if sx4 < x0 then x0 = sx4 end
							if sx4 > x1 then x1 = sx4 end
							local y0, y1 = sy1, sy1
							if sy2 < y0 then y0 = sy2 end
							if sy2 > y1 then y1 = sy2 end
							if sy3 < y0 then y0 = sy3 end
							if sy3 > y1 then y1 = sy3 end
							if sy4 < y0 then y0 = sy4 end
							if sy4 > y1 then y1 = sy4 end
							if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
								and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
								local vzAvg = (c1z + c2z + c3z + c4z) * 0.25
								local u0, v0 = gU[i1], gV[i1]
								local u1, v1 = gU[i3], gV[i3]
								local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) / fogSpan
	if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
end
								if budget > 0 and used >= budget then
	dropped = dropped + 1
else
	used = used + 1
	local q = out[used]
	if not q then
		q = {}
		out[used] = q
	end
	q.sheet = "bg_objects"
	q.x = x0
	q.y = y0
	q.w = x1 - x0
	q.h = y1 - y0
	q.u0 = u0
	q.v0 = v0
	q.u1 = u1
	q.v1 = v1
	q.r = r
	q.g = g
	q.b = b
	q.a = a
	q.blendAdd = blendAdd
	q.z = qz
	q.zLevel = zLevel
	q.fog = fog
	q.vz = vzAvg
	q.billboard = nil
end
							end
						elseif maxz > NEAR then
							-- Clip the cell to the near plane (rare) using reused
							-- scratch arrays instead of per-cell point tables.
							clipIdx[1], clipIdx[2], clipIdx[3], clipIdx[4] = i1, i2, i3, i4
							local cn = 0
							local prevIdx = i4
							local prevX, prevY, prevZ = gX[prevIdx], gY[prevIdx], gZ[prevIdx]
							local prevIn = prevZ >= NEAR
							for pi = 1, 4 do
								local ci = clipIdx[pi]
								local curX, curY, curZ = gX[ci], gY[ci], gZ[ci]
								local curIn = curZ >= NEAR
								if curIn ~= prevIn then
									local t = (NEAR - prevZ) / (curZ - prevZ)
									cn = cn + 1
									clipPX[cn] = prevX + (curX - prevX) * t
									clipPY[cn] = prevY + (curY - prevY) * t
									clipPZ[cn] = NEAR
								end
								if curIn then
									cn = cn + 1
									clipPX[cn] = curX
									clipPY[cn] = curY
									clipPZ[cn] = curZ
								end
								prevX, prevY, prevZ, prevIn = curX, curY, curZ, curIn
							end
							if cn >= 3 then
								local x0, x1, y0, y1 = 1e30, -1e30, 1e30, -1e30
								local zsum = 0
								for pi = 1, cn do
									local pz = clipPZ[pi]
									local px = halfW + CAM * clipPX[pi] / pz
									local py = halfH - CAM * clipPY[pi] / pz
									if px < x0 then x0 = px end
									if px > x1 then x1 = px end
									if py < y0 then y0 = py end
									if py > y1 then y1 = py end
									zsum = zsum + pz
								end
								if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
									and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
									local vzAvg = zsum / cn
									local u0, v0 = gU[i1], gV[i1]
									local u1, v1 = gU[i3], gV[i3]
									local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) / fogSpan
	if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
end
									if budget > 0 and used >= budget then
	dropped = dropped + 1
else
	used = used + 1
	local q = out[used]
	if not q then
		q = {}
		out[used] = q
	end
	q.sheet = "bg_objects"
	q.x = x0
	q.y = y0
	q.w = x1 - x0
	q.h = y1 - y0
	q.u0 = u0
	q.v0 = v0
	q.u1 = u1
	q.v1 = v1
	q.r = r
	q.g = g
	q.b = b
	q.a = a
	q.blendAdd = blendAdd
	q.z = qz
	q.zLevel = zLevel
	q.fog = fog
	q.vz = vzAvg
	q.billboard = nil
end
								end
							end
						end
					end
				end
			end
		end
	end
	for i = #out, used + 1, -1 do out[i] = nil end
	local stats = Bg.lastStats
	stats.cells = used
	stats.coarsened = coarsened
	stats.dropped = dropped
	stats.refined = refined
	stats.culled = culled
	stats.instancesCulled = instCulled
	stats.budget = budget
	stats.tolerance = tolerance
	stats.substepTolerance = substepTolerance
	return out
end

return Bg
