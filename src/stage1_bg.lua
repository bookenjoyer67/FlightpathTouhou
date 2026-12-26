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
		local o = { def = obj, active = true, quads = {} }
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
	return {
		fwdx = fwdx, fwdy = fwdy, fwdz = fwdz,
		ax = ax, ay = 0, az = az,
		yx = yx, yy = yy, yz = yz,
		ez = ez,
		pitched = (abs(fwdx) > 1e-6 or abs(fwdy) > 1e-6),
		yaw = (abs(az) > 1e-6),
	}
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
		return
	end
	local hx, hy, hz = (hiX - loX) / 2, (hiY - loY) / 2, (hiZ - loZ) / 2
	obj._bcx, obj._bcy, obj._bcz = (loX + hiX) / 2, (loY + hiY) / 2, (loZ + hiZ) / 2
	obj._bex = abs(cam.ax) * hx + abs(cam.ay) * hy + abs(cam.az) * hz
	obj._bey = abs(cam.yx) * hx + abs(cam.yy) * hy + abs(cam.yz) * hz
	obj._bez = abs(cam.fwdx) * hx + abs(cam.fwdy) * hy + abs(cam.fwdz) * hz
	obj._boundsMode = 1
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
					else
						s.zeroRot = false
						local crx, srx = math.cos(rxAng), math.sin(rxAng)
						local cry, sry = math.cos(ryAng), math.sin(ryAng)
						local crz, srz = math.cos(rzAng), math.sin(rzAng)
						s.l00x, s.l00y, s.l00z = rot3(-hw, hh, 0, crx, srx, cry, sry, crz, srz)
						s.l10x, s.l10y, s.l10z = rot3(hw, hh, 0, crx, srx, cry, sry, crz, srz)
						s.l01x, s.l01y, s.l01z = rot3(-hw, -hh, 0, crx, srx, cry, sry, crz, srz)
						s.l11x, s.l11y, s.l11z = rot3(hw, -hh, 0, crx, srx, cry, sry, crz, srz)
					end
				end
			else
				s.valid = false
			end
		else
			s.valid = false
		end
	end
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
	local function emit(x0, y0, x1, y1, u0, v0, u1, v1,
			r, g, b, a, blendAdd, z, zLevel, fog, vz, billboard)
		if budget > 0 and used >= budget then
			dropped = dropped + 1
			return
		end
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
		q.z = z
		q.zLevel = zLevel
		q.fog = fog
		q.vz = vz
		q.billboard = billboard or nil
	end
	local cam = buildCamera(bg)
	-- Localized camera basis for the hot projection/cell loops: inlining the
	-- toCam/projWorld math avoids ~1500 Lua function calls and repeated
	-- global table lookups per dense background frame (0.46.0).
	local camAx, camAy, camAz = cam.ax, cam.ay, cam.az
	local camYx, camYy, camYz = cam.yx, cam.yy, cam.yz
	local camFx, camFy, camFz = cam.fwdx, cam.fwdy, cam.fwdz
	local camEz = cam.ez
	local fogNear = tonumber(bg.fogNear) or 200
	local fogFar = tonumber(bg.fogFar) or 500
	local fogSpan = fogFar - fogNear
	local fogAt
	if fogSpan <= 0 then
		fogAt = function() return 0 end
	else
		fogAt = function(vz)
			local f = (vz - fogNear) / fogSpan
			if f < 0 then return 0 elseif f > 1 then return 1 end
			return f
		end
	end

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
				local vcx = dx * cam.ax + dy * cam.ay + dz * cam.az
				local vcy = dx * cam.yx + dy * cam.yy + dz * cam.yz
				local vcz = dx * cam.fwdx + dy * cam.fwdy + dz * cam.fwdz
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
			if obj._staticStamp ~= stamp then
				obj._staticStamp = stamp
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
						local vcx = dx * camAx + dy * camAy + dz * camAz
						local vcy = dx * camYx + dy * camYy + dz * camYz
						local vcz = dx * camFx + dy * camFy + dz * camFz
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
										j.fog, j.vz = fogAt(pvz), pvz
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
							else
								local q00x, q00y, q00z = cx + s.l00x, cyw + s.l00y, qz + s.l00z
								local q10x, q10y, q10z = cx + s.l10x, cyw + s.l10y, qz + s.l10z
								local q01x, q01y, q01z = cx + s.l01x, cyw + s.l01y, qz + s.l01z
								local q11x, q11y, q11z = cx + s.l11x, cyw + s.l11y, qz + s.l11z

								-- In-plane 90-degree rotations (Stage 5/7 side pillars)
								-- keep the quad axis-aligned in world x/y but swap the
								-- texture axes; recover the UVs at the world rect corners
								-- so the affine strips draw the rotated texture correctly.
								local axisAligned = abs(q00z - q10z) <= 1e-4
									and abs(q00z - q01z) <= 1e-4 and abs(q00z - q11z) <= 1e-4
								if axisAligned then
									local x1 = min(min(q00x, q10x), min(q01x, q11x))
									local x2 = max(max(q00x, q10x), max(q01x, q11x))
									local y1 = min(min(q00y, q10y), min(q01y, q11y))
									local y2 = max(max(q00y, q10y), max(q01y, q11y))
									local eps = 1e-4
									if not (
										(abs(q00x - x1) <= eps or abs(q00x - x2) <= eps)
										and (abs(q00y - y1) <= eps or abs(q00y - y2) <= eps)
										and (abs(q10x - x1) <= eps or abs(q10x - x2) <= eps)
										and (abs(q10y - y1) <= eps or abs(q10y - y2) <= eps)
										and (abs(q01x - x1) <= eps or abs(q01x - x2) <= eps)
										and (abs(q01y - y1) <= eps or abs(q01y - y2) <= eps)
										and (abs(q11x - x1) <= eps or abs(q11x - x2) <= eps)
										and (abs(q11y - y1) <= eps or abs(q11y - y2) <= eps)) then
										axisAligned = false
									end
									if axisAligned then
										-- Attach each local corner's (u,v) to the world
										-- rect corner it rotated onto.
										if abs(q00x - x1) <= eps and abs(q00y - y2) <= eps then
											c00u, c00v = uL, vT
										elseif abs(q10x - x1) <= eps and abs(q10y - y2) <= eps then
											c00u, c00v = uR, vT
										elseif abs(q01x - x1) <= eps and abs(q01y - y2) <= eps then
											c00u, c00v = uL, vB
										else
											c00u, c00v = uR, vB
										end
										if abs(q10x - x2) <= eps and abs(q10y - y2) <= eps then
											c10u, c10v = uR, vT
										elseif abs(q00x - x2) <= eps and abs(q00y - y2) <= eps then
											c10u, c10v = uL, vT
										elseif abs(q11x - x2) <= eps and abs(q11y - y2) <= eps then
											c10u, c10v = uR, vB
										else
											c10u, c10v = uL, vB
										end
										if abs(q01x - x1) <= eps and abs(q01y - y1) <= eps then
											c01u, c01v = uL, vB
										elseif abs(q11x - x1) <= eps and abs(q11y - y1) <= eps then
											c01u, c01v = uR, vB
										elseif abs(q00x - x1) <= eps and abs(q00y - y1) <= eps then
											c01u, c01v = uL, vT
										else
											c01u, c01v = uR, vT
										end
										if abs(q11x - x2) <= eps and abs(q11y - y1) <= eps then
											c11u, c11v = uR, vB
										elseif abs(q01x - x2) <= eps and abs(q01y - y1) <= eps then
											c11u, c11v = uL, vB
										elseif abs(q10x - x2) <= eps and abs(q10y - y1) <= eps then
											c11u, c11v = uR, vT
										else
											c11u, c11v = uL, vT
										end
										p00x, p00y, p00z = x1, y2, q00z
										p10x, p10y, p10z = x2, y2, q00z
										p01x, p01y, p01z = x1, y1, q00z
										p11x, p11y, p11z = x2, y1, q00z
										outOfPlane = false
									end
								end
								if not axisAligned then
									p00x, p00y, p00z = q00x, q00y, q00z
									p10x, p10y, p10z = q10x, q10y, q10z
									p01x, p01y, p01z = q01x, q01y, q01z
									p11x, p11y, p11z = q11x, q11y, q11z
								end
							end

							local nx, ny = 1, 1
							local needsGrid = cam.pitched or outOfPlane
							local skipQuad = false
							local quadDw, quadDh = 0, 0
							local singleProj = false
							local sp1x, sp1y, sp1z, sp2x, sp2y, sp2z
							local sp3x, sp3y, sp3z, sp4x, sp4y, sp4z
							if not needsGrid then
								-- Flat/axis-aligned quads are one exact cell; cull
								-- completely off-screen quads before reserving
								-- budget so later visible quads are never starved.
								local d1x, d1y, d1z = p00x - halfW, p00y + halfH, p00z - camEz
								local v1x = d1x * camAx + d1y * camAy + d1z * camAz
								local v1y = d1x * camYx + d1y * camYy + d1z * camYz
								local v1z = d1x * camFx + d1y * camFy + d1z * camFz
								local c1x, c1y
								if v1z > NEAR then c1x, c1y = halfW + CAM * v1x / v1z, halfH - CAM * v1y / v1z end
								local d2x, d2y, d2z = p10x - halfW, p10y + halfH, p10z - camEz
								local v2x = d2x * camAx + d2y * camAy + d2z * camAz
								local v2y = d2x * camYx + d2y * camYy + d2z * camYz
								local v2z = d2x * camFx + d2y * camFy + d2z * camFz
								local c2x, c2y
								if v2z > NEAR then c2x, c2y = halfW + CAM * v2x / v2z, halfH - CAM * v2y / v2z end
								local d3x, d3y, d3z = p01x - halfW, p01y + halfH, p01z - camEz
								local v3x = d3x * camAx + d3y * camAy + d3z * camAz
								local v3y = d3x * camYx + d3y * camYy + d3z * camYz
								local v3z = d3x * camFx + d3y * camFy + d3z * camFz
								local c3x, c3y
								if v3z > NEAR then c3x, c3y = halfW + CAM * v3x / v3z, halfH - CAM * v3y / v3z end
								local d4x, d4y, d4z = p11x - halfW, p11y + halfH, p11z - camEz
								local v4x = d4x * camAx + d4y * camAy + d4z * camAz
								local v4y = d4x * camYx + d4y * camYy + d4z * camYz
								local v4z = d4x * camFx + d4y * camFy + d4z * camFz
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
								local gvx = gdx * camAx + gdy * camAy + gdz * camAz
								local gvy = gdx * camYx + gdy * camYy + gdz * camYz
								local gvz = gdx * camFx + gdy * camFy + gdz * camFz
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
								gvx = gdx * camAx + gdy * camAy + gdz * camAz
								gvy = gdx * camYx + gdy * camYy + gdz * camYz
								gvz = gdx * camFx + gdy * camFy + gdz * camFz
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
								gvx = gdx * camAx + gdy * camAy + gdz * camAz
								gvy = gdx * camYx + gdy * camYy + gdz * camYz
								gvz = gdx * camFx + gdy * camFy + gdz * camFz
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
								gvx = gdx * camAx + gdy * camAy + gdz * camAz
								gvy = gdx * camYx + gdy * camYy + gdz * camYz
								gvz = gdx * camFx + gdy * camFy + gdz * camFz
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
									local ax, ay, az = p00x - halfW, p00y + halfH, p00z - camEz
									local q00x = ax * camAx + ay * camAy + az * camAz
									local q00y = ax * camYx + ay * camYy + az * camYz
									local q00z = ax * camFx + ay * camFy + az * camFz
									ax, ay, az = p10x - halfW, p10y + halfH, p10z - camEz
									local q10x = ax * camAx + ay * camAy + az * camAz
									local q10y = ax * camYx + ay * camYy + az * camYz
									local q10z = ax * camFx + ay * camFy + az * camFz
									ax, ay, az = p01x - halfW, p01y + halfH, p01z - camEz
									local q01x = ax * camAx + ay * camAy + az * camAz
									local q01y = ax * camYx + ay * camYy + az * camYz
									local q01z = ax * camFx + ay * camFy + az * camFz
									ax, ay, az = p11x - halfW, p11y + halfH, p11z - camEz
									local q11x = ax * camAx + ay * camAy + az * camAz
									local q11y = ax * camYx + ay * camYy + az * camYz
									local q11z = ax * camFx + ay * camFy + az * camFz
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

	-- Emit all prepared cells in draw order.
	for i = 1, jobCount do
		local j = jobPool[i]
		if j.kind == 2 then
			emit(j.x0, j.y0, j.x1, j.y1, j.u0, j.v0, j.u1, j.v1,
				j.r, j.g, j.b, j.a, j.blendAdd, j.qz, j.zLevel, j.fog, j.vz, true)
		elseif j.single and j.nx == 1 and j.ny == 1 then
			-- Single-cell fast path (0.47.0): the quad-level grid projection
			-- already computed exact projected corners and camera depths at
			-- ua/vb = 0/1, which are identical to the emit loop's bilinear
			-- field at the four cell corners (byte-identical cells).
			local x0 = min(min(j.sp1x, j.sp2x), min(j.sp3x, j.sp4x))
			local x1 = max(max(j.sp1x, j.sp2x), max(j.sp3x, j.sp4x))
			local y0 = min(min(j.sp1y, j.sp2y), min(j.sp3y, j.sp4y))
			local y1 = max(max(j.sp1y, j.sp2y), max(j.sp3y, j.sp4y))
			if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
				and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
				local c00u, c00v = j.c00u, j.c00v
				local duu, duv = j.c10u - c00u, j.c01u - c00u
				local duuv = j.c11u - j.c10u - j.c01u + c00u
				local dvu, dvv = j.c10v - c00v, j.c01v - c00v
				local dvuv = j.c11v - j.c10v - j.c01v + c00v
				local cu1 = c00u + duu * 1 + duv * 1 + duuv * 1
				local cv1 = c00v + dvu * 1 + dvv * 1 + dvuv * 1
				local vzAvg = (j.sp1z + j.sp2z + j.sp3z + j.sp4z) * 0.25
				emit(x0, y0, x1, y1, c00u, c00v, cu1, cv1,
					j.r, j.g, j.b, j.a, j.blendAdd, j.qz, j.zLevel,
					fogAt(vzAvg), vzAvg, false)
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
			-- Bilinear UV field over the quad's geometric parameter grid;
			-- supports swapped texture axes on 90-degree-rotated quads and
			-- 3D rotations.
			local duu, duv, duuv = c10u - c00u, c01u - c00u, c11u - c10u - c01u + c00u
			local dvu, dvv, dvuv = c10v - c00v, c01v - c00v, c11v - c10v - c01v + c00v
			for iy = 0, ny - 1 do
				local va = iy * invNy
				local vb = va + invNy
				for ix = 0, nx - 1 do
					local ua = ix * invNx
					local ub = ua + invNx
					local uava, uavb, ubva, ubvb = ua * va, ua * vb, ub * va, ub * vb
					local cu0 = c00u + duu * ua + duv * va + duuv * uava
					local cv0 = c00v + dvu * ua + dvv * va + dvuv * uava
					local cu1 = c00u + duu * ub + duv * vb + duuv * ubvb
					local cv1 = c00v + dvu * ub + dvv * vb + dvuv * ubvb
					local c1x = cx0 + cxu * ua + cxv * va + cxuv * uava
					local c1y = cy0 + cyu * ua + cyv * va + cyuv * uava
					local c1z = cz0 + czu * ua + czv * va + czuv * uava
					local c2x = cx0 + cxu * ub + cxv * va + cxuv * ubva
					local c2y = cy0 + cyu * ub + cyv * va + cyuv * ubva
					local c2z = cz0 + czu * ub + czv * va + czuv * ubva
					local c3x = cx0 + cxu * ub + cxv * vb + cxuv * ubvb
					local c3y = cy0 + cyu * ub + cyv * vb + cyuv * ubvb
					local c3z = cz0 + czu * ub + czv * vb + czuv * ubvb
					local c4x = cx0 + cxu * ua + cxv * vb + cxuv * uavb
					local c4y = cy0 + cyu * ua + cyv * vb + cyuv * uavb
					local c4z = cz0 + czu * ua + czv * vb + czuv * uavb
					local minz = min(min(c1z, c2z), min(c3z, c4z))
					local maxz = max(max(c1z, c2z), max(c3z, c4z))
					if minz >= NEAR then
						local sx1 = halfW + CAM * c1x / c1z
						local sx2 = halfW + CAM * c2x / c2z
						local sx3 = halfW + CAM * c3x / c3z
						local sx4 = halfW + CAM * c4x / c4z
						local sy1 = halfH - CAM * c1y / c1z
						local sy2 = halfH - CAM * c2y / c2z
						local sy3 = halfH - CAM * c3y / c3z
						local sy4 = halfH - CAM * c4y / c4z
						local x0 = min(min(sx1, sx2), min(sx3, sx4))
						local x1 = max(max(sx1, sx2), max(sx3, sx4))
						local y0 = min(min(sy1, sy2), min(sy3, sy4))
						local y1 = max(max(sy1, sy2), max(sy3, sy4))
						if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
							and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
							local vzAvg = (c1z + c2z + c3z + c4z) * 0.25
							emit(x0, y0, x1, y1, cu0, cv0, cu1, cv1,
								r, g, b, a, blendAdd, qz, zLevel,
								fogAt(vzAvg), vzAvg, false)
						end
					elseif maxz > NEAR then
						-- Clip the cell to the near plane (rare).
						local poly = {
							{ c1x, c1y, c1z }, { c2x, c2y, c2z },
							{ c3x, c3y, c3z }, { c4x, c4y, c4z },
						}
						local clipped = {}
						local prev = poly[4]
						local prevIn = prev[3] >= NEAR
						for pi = 1, 4 do
							local cur = poly[pi]
							local curIn = cur[3] >= NEAR
							if curIn ~= prevIn then
								local t = (NEAR - prev[3]) / (cur[3] - prev[3])
								clipped[#clipped + 1] = {
									prev[1] + (cur[1] - prev[1]) * t,
									prev[2] + (cur[2] - prev[2]) * t,
									NEAR,
								}
							end
							if curIn then clipped[#clipped + 1] = cur end
							prev, prevIn = cur, curIn
						end
						if #clipped >= 3 then
							local x0, x1, y0, y1 = 1e30, -1e30, 1e30, -1e30
							local zsum = 0
							for pi = 1, #clipped do
								local p = clipped[pi]
								local px = halfW + CAM * p[1] / p[3]
								local py = halfH - CAM * p[2] / p[3]
								if px < x0 then x0 = px end
								if px > x1 then x1 = px end
								if py < y0 then y0 = py end
								if py > y1 then y1 = py end
								zsum = zsum + p[3]
							end
							if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
								and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
								local vzAvg = zsum / #clipped
								emit(x0, y0, x1, y1, cu0, cv0, cu1, cv1,
									r, g, b, a, blendAdd, qz, zLevel,
									fogAt(vzAvg), vzAvg, false)
							end
						end
					end
				end
			end
		end
	end
	for i = #out, used + 1, -1 do out[i] = nil end
	Bg.lastStats = {
		cells = used,
		coarsened = coarsened,
		dropped = dropped,
		refined = refined,
		culled = culled,
		instancesCulled = instCulled,
		budget = budget,
		tolerance = tolerance,
		substepTolerance = substepTolerance,
	}
	return out
end

return Bg
