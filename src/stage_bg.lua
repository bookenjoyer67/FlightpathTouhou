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

-- Instance placement tables are immutable data-pack metadata except that the
-- placement `pos` table can be replaced at runtime (tests/diagnostics replace
-- std.instances[i].pos). Each instance is wrapped once with a lightweight
-- pos accessor that bumps a shared revision counter; the unchanged-frame
-- CollectQuads cache validates that single revision instead of reading every
-- instance placement table each frame (0.78.0).
local instanceWraps = setmetatable({}, { __mode = "k" })
-- Shared background content revision (0.88.0): object/instance/scene changes
-- all bump one counter so the CollectQuads cache validates a single value
-- instead of three revision fields per frame.
local bgContentRev = { n = 0 }

local function wrapInstances(std)
	local wrap = instanceWraps[std]
	if wrap then return wrap end
	local rev = bgContentRev
	local list = {}
	local insts = std.instances
	if insts then
		for i = 1, #insts do
			local inst = insts[i]
			local data = { id = inst.id, pos = inst.pos }
			for k, v in pairs(inst) do
				if k ~= "id" and k ~= "pos" then data[k] = v end
			end
			local proxy = {}
			setmetatable(proxy, {
				__index = function(_, k) return data[k] end,
				__newindex = function(_, k, v)
					if k == "pos" then
						data.pos = v
						rev.n = rev.n + 1
					else
						data[k] = v
					end
				end,
			})
			insts[i] = proxy
			list[i] = data
		end
	end
	wrap = { rev = rev, list = list }
	instanceWraps[std] = wrap
	return wrap
end

local function wrapObject(o, rev)
	local state = { active = true, _geomDirty = true, _staticsDirty = true }
	o.active, o._geomDirty, o._staticsDirty = nil, nil, nil
	o._statics = o._statics or false
	setmetatable(o, {
		__index = function(_, k) return state[k] end,
		__newindex = function(t, k, v)
			if k == "active" or k == "_geomDirty" or k == "_staticsDirty" then
				if state[k] ~= v then
					state[k] = v
					rev.n = rev.n + 1
				end
			else
				rawset(t, k, v)
			end
		end,
	})
	return o
end

-- Background camera/config watcher (0.88.0): camera position/facing/fog
-- fields sit behind a revision-bump proxy (same mechanism as the play-window
-- watchers) so the unchanged-frame CollectQuads cache validates a shared
-- revision instead of comparing 17 raw scalar fields per frame. Direct
-- assignments (Bg.Step interpolation, tests) still update the proxy state and
-- bump the revision on value change; same-value writes keep the cache hit.
local bgFieldRev = { n = 0 }
local bgFogRev = { n = 0 }
local bgCfgRev = { n = 0 }
local BG_WATCH_FIELDS = {
	posX = true, posY = true, posZ = true,
	facingX = true, facingY = true, facingZ = true,
	fogNear = true, fogFar = true,
}
local BG_FOG_FIELDS = { fogR = true, fogG = true, fogB = true }

local function wrapBg(bg)
	if bg._watched then return bg end
	local state = {
		posX = bg.posX, posY = bg.posY, posZ = bg.posZ,
		facingX = bg.facingX, facingY = bg.facingY, facingZ = bg.facingZ,
		fogNear = bg.fogNear, fogFar = bg.fogFar,
		fogR = bg.fogR, fogG = bg.fogG, fogB = bg.fogB,
	}
	for k in pairs(state) do rawset(bg, k, nil) end
	bg._watched = true
	bg._rev = bgFieldRev
	bg._fogRev = bgFogRev
	setmetatable(bg, {
		__index = state,
		__newindex = function(t, k, v)
			if BG_WATCH_FIELDS[k] then
				local old = state[k]
				if old ~= v then
					state[k] = v
					bgFieldRev.n = bgFieldRev.n + 1
				end
			elseif BG_FOG_FIELDS[k] then
				local old = state[k]
				if old ~= v then
					state[k] = v
					bgFogRev.n = bgFogRev.n + 1
				end
			else
				rawset(t, k, v)
			end
		end,
	})
	return bg
end

function Bg.New(std, anmData)
	local iwrap = wrapInstances(std)
	local objRev = bgContentRev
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
		_sceneRev = 0,
		_instData = iwrap.list,
		_instRev = iwrap.rev,
		_objRev = objRev,
	}
	-- Default facing interpolation duration is 1 with timer 0 (AddedCallback).
	bg.facingDuration = 1
	bg.facingTimer = 0
	bg.facingInitX, bg.facingInitY, bg.facingInitZ = 0, 0, 1
	bg.facingFinalX, bg.facingFinalY, bg.facingFinalZ = 0, 0, 1

	for oi, obj in ipairs(std.objectList or {}) do
		local o = wrapObject({ def = obj, quads = {} }, objRev)
		for qi, q in ipairs(obj.quads or {}) do
			local vm = Anm.NewVM("bg_objects", q.anmScript)
			vm.quad = q
			o.quads[qi] = vm
		end
		bg.objects[oi] = o
	end
	return wrapBg(bg)
end

local function updateObjects(bg)
	local stepped = false
	for _, o in ipairs(bg.objects) do
		if o.active then
			local unfinished = 0
			for _, vm in ipairs(o.quads) do
				if not vm.finished then
					Anm.Step(vm)
					o._geomDirty = true
					o._staticsDirty = true
					stepped = true
					if not vm.finished then unfinished = unfinished + 1 end
				end
			end
			if unfinished == 0 then o.active = false end
		end
	end
	if stepped then
		bg._sceneRev = (bg._sceneRev or 0) + 1
		bgContentRev.n = bgContentRev.n + 1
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
local refineJobs = {}
local refineCount = 0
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
	refineJobs = {}
	refineCount = 0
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
	-- Object frustum-cull bases (0.56.0): the object AABB centre is fixed
	-- in object space, so its camera transform and the linear screen-space
	-- reject terms are precomputed here; each instance adds its fixed offset.
	local halfW, halfH = Bg.VIEW_W * 0.5, Bg.VIEW_H * 0.5
	local dxq = obj._bcx - halfW
	local dyq = obj._bcy + halfH
	local pzq = obj._bcz
	local bx = dxq * cam.ax + dyq * cam.ay + pzq * cam.az
	local by = dxq * cam.yx + dyq * cam.yy + pzq * cam.yz
	local bz = dxq * cam.fwdx + dyq * cam.fwdy + pzq * cam.fwdz
	local zmaxB = bz + obj._bez
	obj._cullZmaxB = zmaxB
	obj._cullZminB = bz - obj._bez
	obj._cullL = halfW * zmaxB + CAM * (bx + obj._bex)
	obj._cullR = CAM * (bx - obj._bex) - halfW * zmaxB
	obj._cullT = halfH * zmaxB - CAM * (by - obj._bey)
	obj._cullB = CAM * (by + obj._bey) + halfH * zmaxB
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
				local px, py, pz = q.pos[1], q.pos[2], q.pos[3]
				s.px, s.py, s.pz = px, py, pz
				s.cxq = px + s.leftPre + hw
				s.cyq = -(py + s.topPre + hh)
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
					-- Unified world-local corner offsets and corner UVs relative to
					-- the quad centre (0.53.0): lets CollectQuads share one
					-- camera-space transform per quad and precomputed camera-local
					-- corner offsets instead of transforming four corners per
					-- instance-quad.
					if s.zeroRot then
						s.l00x, s.l00y, s.l00z = -hw, hh, 0
						s.l10x, s.l10y, s.l10z = hw, hh, 0
						s.l01x, s.l01y, s.l01z = -hw, -hh, 0
						s.l11x, s.l11y, s.l11z = hw, -hh, 0
						s.c00u, s.c00v = s.uL, s.vT
						s.c10u, s.c10v = s.uR, s.vT
						s.c01u, s.c01v = s.uL, s.vB
						s.c11u, s.c11v = s.uR, s.vB
						s.effOutOfPlane = false
					elseif s.rotAxis then
						local rz = s.rotZ
						s.l00x, s.l00y, s.l00z = s.rotMinX, s.rotMaxY, rz
						s.l10x, s.l10y, s.l10z = s.rotMaxX, s.rotMaxY, rz
						s.l01x, s.l01y, s.l01z = s.rotMinX, s.rotMinY, rz
						s.l11x, s.l11y, s.l11z = s.rotMaxX, s.rotMinY, rz
						s.c00u, s.c00v = s.rotU00, s.rotV00
						s.c10u, s.c10v = s.rotU10, s.rotV10
						s.c01u, s.c01v = s.rotU01, s.rotV01
						s.c11u, s.c11v = s.rotU11, s.rotV11
						s.effOutOfPlane = false
					else
						s.c00u, s.c00v = s.uL, s.vT
						s.c10u, s.c10v = s.uR, s.vT
						s.c01u, s.c01v = s.uL, s.vB
						s.c11u, s.c11v = s.uR, s.vB
						s.effOutOfPlane = s.outOfPlane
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
	obj._camValid = false
end

-- Camera-space local corner offsets for an object's cached quad statics
-- (0.53.0): camera transforms are linear, so the local corner offsets can be
-- transformed once per quad and reused across every instance and (while the
-- camera basis is unchanged) across frames. CollectQuads then only transforms
-- each quad centre once and adds the cached local corner offsets.
local function prepareQuadCamera(obj, cam)
	local flatYaw = cam.flatYaw
	local halfW, halfH = Bg.VIEW_W * 0.5, Bg.VIEW_H * 0.5
	local ax, ay, az = cam.ax, cam.ay, cam.az
	local yx, yy, yz = cam.yx, cam.yy, cam.yz
	local fx, fy, fz = cam.fwdx, cam.fwdy, cam.fwdz
	local statics = obj._statics
	local quads = obj.quads
	for i = 1, #quads do
		local s = statics[i]
		if s and s.valid and s.autoRotate ~= 2 then
			local x, y, z = s.l00x, s.l00y, s.l00z
			if flatYaw then
				s.cv00x = x * ax
				s.cv00y = y * yy + z * yz
				s.cv00z = y * fy + z * fz
			else
				s.cv00x = x * ax + y * ay + z * az
				s.cv00y = x * yx + y * yy + z * yz
				s.cv00z = x * fx + y * fy + z * fz
			end
			x, y, z = s.l10x, s.l10y, s.l10z
			if flatYaw then
				s.cv10x = x * ax
				s.cv10y = y * yy + z * yz
				s.cv10z = y * fy + z * fz
			else
				s.cv10x = x * ax + y * ay + z * az
				s.cv10y = x * yx + y * yy + z * yz
				s.cv10z = x * fx + y * fy + z * fz
			end
			x, y, z = s.l01x, s.l01y, s.l01z
			if flatYaw then
				s.cv01x = x * ax
				s.cv01y = y * yy + z * yz
				s.cv01z = y * fy + z * fz
			else
				s.cv01x = x * ax + y * ay + z * az
				s.cv01y = x * yx + y * yy + z * yz
				s.cv01z = x * fx + y * fy + z * fz
			end
			x, y, z = s.l11x, s.l11y, s.l11z
			if flatYaw then
				s.cv11x = x * ax
				s.cv11y = y * yy + z * yz
				s.cv11z = y * fy + z * fz
			else
				s.cv11x = x * ax + y * ay + z * az
				s.cv11y = x * yx + y * yy + z * yz
				s.cv11z = x * fx + y * fy + z * fz
			end
			-- Conservative camera-space local AABB of the four corners
			-- (0.53.0): replaces the bounding-sphere quad cull with a much
			-- tighter box test (rejects off-screen quads before the four
			-- corner projections, with a box that always contains the quad).
			local minX, maxX = s.cv00x, s.cv00x
			local minY, maxY = s.cv00y, s.cv00y
			local minZ, maxZ = s.cv00z, s.cv00z
			local v = s.cv10x
			if v < minX then minX = v elseif v > maxX then maxX = v end
			v = s.cv01x
			if v < minX then minX = v elseif v > maxX then maxX = v end
			v = s.cv11x
			if v < minX then minX = v elseif v > maxX then maxX = v end
			v = s.cv10y
			if v < minY then minY = v elseif v > maxY then maxY = v end
			v = s.cv01y
			if v < minY then minY = v elseif v > maxY then maxY = v end
			v = s.cv11y
			if v < minY then minY = v elseif v > maxY then maxY = v end
			v = s.cv10z
			if v < minZ then minZ = v elseif v > maxZ then maxZ = v end
			v = s.cv01z
			if v < minZ then minZ = v elseif v > maxZ then maxZ = v end
			v = s.cv11z
			if v < minZ then minZ = v elseif v > maxZ then maxZ = v end
			s.cvCx, s.cvCy, s.cvCz = (minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5
			s.cvEx, s.cvEy, s.cvEz = (maxX - minX) * 0.5, (maxY - minY) * 0.5, (maxZ - minZ) * 0.5
			-- Camera-transform bases (0.56.0): the centre transform is
			-- linear in the per-instance world offset (ox, -oy, oz-camEz),
			-- so the quad-only terms are cached here once per camera/statics
			-- change and CollectQuads adds one per-instance triple per quad.
			local dxq = s.cxq - Bg.VIEW_W * 0.5
			local dyq = s.cyq + Bg.VIEW_H * 0.5
			local pzq = s.pz
			if flatYaw then
				s.vBx = dxq * ax
				s.vBy = dyq * yy + pzq * yz
				s.vBz = dyq * fy + pzq * fz
			else
				s.vBx = dxq * ax + dyq * ay + pzq * az
				s.vBy = dxq * yx + dyq * yy + pzq * yz
				s.vBz = dxq * fx + dyq * fy + pzq * fz
			end
			-- Per-quad frustum-cull bases (0.56.0): each cull test is linear
			-- in the per-instance camera-offset triple, so the quad/camera
			-- terms are precomputed once and CollectQuads only adds the
			-- per-instance offsets (4 adds + 4 compares per culled quad).
			local zmaxB = s.vBz + s.cvCz + s.cvEz
			s.cullZmaxB = zmaxB
			s.cullZminB = s.vBz + s.cvCz - s.cvEz
			local cxB, cyB = s.vBx + s.cvCx, s.vBy + s.cvCy
			s.cullL = halfW * zmaxB + CAM * (cxB + s.cvEx)
			s.cullR = CAM * (cxB - s.cvEx) - halfW * zmaxB
			s.cullT = halfH * zmaxB - CAM * (cyB - s.cvEy)
			s.cullB = CAM * (cyB + s.cvEy) + halfH * zmaxB
		end
	end
	obj._camValid = true
	obj._camAx, obj._camAy, obj._camAz = ax, ay, az
	obj._camYx, obj._camYy, obj._camYz = yx, yy, yz
	obj._camFx, obj._camFy, obj._camFz = fx, fy, fz
	obj._camEz = cam.ez
end

function Bg.CollectQuads(bg, out)
	out = out or {}
	jobCountL = 0
	refineCountL = 0
	-- Unchanged-frame cache (0.57.0): Play passes the same persistent output
	-- array every frame. If the camera/config, scene inputs and object dirty
	-- state are all unchanged, the previous cells and stats are still exact, so
	-- skip re-projecting/emitting the whole background. Any change misses and
	-- rebuilds normally (including cull toggles, instance moves, statics rebuilds
	-- and Bg.Step object animation). The facing inputs are compared directly so
	-- a cache hit skips buildCamera's sqrt/normalization work as well (0.58.0).
	-- Config globals are compared raw (0.77.0) so a hit skips every tonumber/
	-- floor/validation local used only for projection/emission.
	if not bg._watched then wrapBg(bg) end
	local cacheData = bg._cacheData
	local cacheHit = out._bgOwner == bg and bg._cacheOut == out and cacheData ~= nil
	if cacheHit then
		if bg._cacheRev ~= bg._rev.n or bg._cacheCfgRev ~= bgCfgRev.n
			or bg._cacheContentRev ~= bgContentRev.n then
			cacheHit = false
		end
	end
	if cacheHit then
		-- Point lastStats at this background's cached stats directly instead of
		-- copying nine fields every unchanged frame (0.86.0).
		Bg.lastStats = bg._cacheStats
		return out
	end
	local floorL = floor
	local budget = tonumber(Bg.CELL_BUDGET) or 256
	local tolerance = tonumber(Bg.CELL_TOLERANCE) or 1.25
	local substepTolerance = tonumber(Bg.SUBSTEP_TOLERANCE) or 0
	local maxSubGrid = floorL(tonumber(Bg.MAX_SUBGRID) or 6)
	if maxSubGrid < 1 then maxSubGrid = 1 end
	local maxSubStrips = floorL(tonumber(Bg.MAX_SUBSTRIPS) or 8)
	if maxSubStrips < 1 then maxSubStrips = 1 end
	local maxStrips = Bg.MAX_STRIPS
	local maxGrid = Bg.MAX_GRID
	local NEAR = Bg.NEAR
	local positionCull = Bg.QUAD_CULL ~= false
	local instanceCull = Bg.INSTANCE_CULL ~= false
	local bgPosX, bgPosY, bgPosZ = bg.posX, bg.posY, bg.posZ
	local fogNear = tonumber(bg.fogNear) or 200
	local fogFar = tonumber(bg.fogFar) or 500
	local CAM_ = CAM
	local jobPoolL = jobPool
	local refineJobsL = refineJobs
	local gX_, gY_, gZ_, gSx_, gSy_, gU_, gV_ = gX, gY, gZ, gSx, gSy, gU, gV
	local viewW, viewH = Bg.VIEW_W, Bg.VIEW_H
	local min, max, abs = math.min, math.max, math.abs
	local sqrt, ceil = math.sqrt, math.ceil
	local halfW, halfH = viewW * 0.5, viewH * 0.5
	local used = 0
	local tol2 = 2 * tolerance
	local substepOn = substepTolerance > 0
	local sub2 = 2 * substepTolerance
	local coarsened, dropped, refined, culled, instCulled = 0, 0, 0, 0, 0
	local cam = buildCamera(bg)
	-- Localized camera basis for the hot projection/cell loops: inlining the
	-- toCam/projWorld math avoids ~1500 Lua function calls and repeated
	-- global table lookups per dense background frame (0.46.0).
	local camAx, camAy, camAz = cam.ax, cam.ay, cam.az
	local camYx, camYy, camYz = cam.yx, cam.yy, cam.yz
	local camFx, camFy, camFz = cam.fwdx, cam.fwdy, cam.fwdz
	local camEz = cam.ez
	local flatYaw = cam.flatYaw
	local fogSpan = fogFar - fogNear
	local invFogSpan = fogSpan > 0 and (1 / fogSpan) or 0
	local usedBase = 0
	collectStamp = collectStamp + 1
	local stamp = collectStamp
	local instData = bg._instData or {}
	for ii = 1, #instData do
		local inst = instData[ii]
		local obj = bg.objects[inst.id + 1]
		if obj then
			local ip = inst.pos
			local ox = ip[1] - bgPosX
			local oy = ip[2] - bgPosY
			local oz = ip[3] - bgPosZ
			local instVx, instVy, instVz
			if flatYaw then
				local dz = oz - camEz
				local ny_ = -oy
				instVx = ox * camAx
				instVy = ny_ * camYy + dz * camYz
				instVz = ny_ * camFy + dz * camFz
			else
				local dz = oz - camEz
				local ny_ = -oy
				instVx = ox * camAx + ny_ * camAy + dz * camAz
				instVy = ox * camYx + ny_ * camYy + dz * camYz
				instVz = ox * camFx + ny_ * camFy + dz * camFz
			end
			local instCullL = halfW * instVz + CAM_ * instVx
			local instCullR = CAM_ * instVx - halfW * instVz
			local instCullT = halfH * instVz - CAM_ * instVy
			local instCullB = CAM_ * instVy + halfH * instVz
			local skipInstance = false
			if instanceCull then
			if obj._boundsStamp ~= stamp then
				obj._boundsStamp = stamp
				computeObjectBounds(obj, cam)
			end
			skipInstance = obj._boundsMode == 0
			if obj._boundsMode == 1 then
				if obj._cullZmaxB + instVz <= NEAR then
					skipInstance = true
				elseif obj._cullZminB + instVz > NEAR then
					-- Division-free conservative viewport reject (0.55.0)
					-- with precomputed object/instance cull terms (0.56.0).
					if obj._cullL + instCullL <= 0
						or obj._cullR + instCullR >= 0
						or obj._cullT + instCullT <= 0
						or obj._cullB + instCullB <= 0 then
						skipInstance = true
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
			if not obj._camValid or obj._camAx ~= camAx or obj._camAy ~= camAy
				or obj._camAz ~= camAz or obj._camYx ~= camYx or obj._camYy ~= camYy
				or obj._camYz ~= camYz or obj._camFx ~= camFx or obj._camFy ~= camFy
				or obj._camFz ~= camFz or obj._camEz ~= camEz then
				prepareQuadCamera(obj, cam)
			end
			local zLevel = obj.def.zLevel or 0
			local statics = obj._statics
			for qi = 1, #obj.quads do
				local s = statics[qi]
				if s.valid then
					local qz = s.pz + oz
					local autoRotate = s.autoRotate
					local cx, cyw
					local cull = false
					local v00x, v00y, v00z, v10x, v10y, v10z
					local v01x, v01y, v01z, v11x, v11y, v11z
					if autoRotate ~= 2 then
						-- One camera-space quad-centre transform built from the
						-- cached quad base + per-instance offset triple (0.56.0):
						-- culling and all four camera-space corners reuse it.
						local vOx = s.vBx + instVx
						local vOy = s.vBy + instVy
						local vOz = s.vBz + instVz
						if positionCull then
							-- Conservative camera-space AABB frustum cull
							-- (0.56.0): quad bases are precomputed per camera
							-- and instances contribute fixed offset terms.
							if s.cullZmaxB + instVz <= NEAR then
								cull = true
							elseif s.cullZminB + instVz > NEAR then
								if s.cullL + instCullL <= 0
									or s.cullR + instCullR >= 0
									or s.cullT + instCullT <= 0
									or s.cullB + instCullB <= 0 then
									cull = true
								end
							end
						end
						if not cull then
							if flatYaw and not s.effOutOfPlane then
								v00x = vOx + s.cv00x; v10x = vOx + s.cv10x
								v00y = vOy + s.cv00y; v01y = vOy + s.cv01y
								v00z = vOz + s.cv00z; v01z = vOz + s.cv01z
							else
								v00x = vOx + s.cv00x; v00y = vOy + s.cv00y; v00z = vOz + s.cv00z
								v10x = vOx + s.cv10x; v10y = vOy + s.cv10y; v10z = vOz + s.cv10z
								v01x = vOx + s.cv01x; v01y = vOy + s.cv01y; v01z = vOz + s.cv01z
								v11x = vOx + s.cv11x; v11y = vOy + s.cv11y; v11z = vOz + s.cv11z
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
							local wx, wy, wz = s.px + ox, -(s.py + oy), qz
							local psx, psy, pvz = projWorld(cam, wx, wy, wz)
							if psx then
								local worldW = s.worldW
								local px2 = projWorld(cam, wx + worldW, wy, wz)
								local widthPx
								if px2 then
									widthPx = abs(px2 - psx)
								else
									widthPx = abs(worldW) * CAM_ / pvz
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
										jobCountL = jobCountL + 1
								local j = jobPoolL[jobCountL]
								if not j then
									j = {}
									jobPoolL[jobCountL] = j
								end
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
											local f = (pvz - fogNear) * invFogSpan
											if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
										end
										j.fog, j.vz = fog, pvz
									end
								end
							end
						else
local c00u, c00v = s.c00u, s.c00v
							local c10u, c10v = s.c10u, s.c10v
							local c01u, c01v = s.c01u, s.c01v
							local c11u, c11v = s.c11u, s.c11v
							local outOfPlane = s.effOutOfPlane
														if flatYaw and not outOfPlane then
								-- Specialized flat-yaw in-plane quad path (0.56.0):
								-- camera-space left/right x are constant along v and
								-- each row's corners share y/z, so only top/bottom row
								-- projections (2 reciprocals) are needed for bounds and
								-- adaptive taper metrics.
								local xL, xR = v00x, v10x
								local yT, yB = v00y, v01y
								local zT, zB = v00z, v01z
								local frontCount = 0
								local minx, maxx, miny, maxy = 1e30, -1e30, 1e30, -1e30
								local yTop, yBot, xLT, xRT, xLB, xRB
								if zT > NEAR then
									local iz = 1 / zT
									yTop = halfH - CAM_ * yT * iz
									xLT = halfW + CAM_ * xL * iz
									xRT = halfW + CAM_ * xR * iz
									frontCount = frontCount + 2
									if xLT < minx then minx = xLT end
									if xLT > maxx then maxx = xLT end
									if xRT < minx then minx = xRT end
									if xRT > maxx then maxx = xRT end
									if yTop < miny then miny = yTop end
									if yTop > maxy then maxy = yTop end
								end
								if zB > NEAR then
									local iz = 1 / zB
									yBot = halfH - CAM_ * yB * iz
									xLB = halfW + CAM_ * xL * iz
									xRB = halfW + CAM_ * xR * iz
									frontCount = frontCount + 2
									if xLB < minx then minx = xLB end
									if xLB > maxx then maxx = xLB end
									if xRB < minx then minx = xRB end
									if xRB > maxx then maxx = xRB end
									if yBot < miny then miny = yBot end
									if yBot > maxy then maxy = yBot end
								end
								local skipQuad = false
								local quadDw = 0
								local ny = 1
								if frontCount == 0 then
									skipQuad = true
								elseif frontCount == 4 and (maxx <= 0 or minx >= viewW
									or maxy <= 0 or miny >= viewH) then
									skipQuad = true
								elseif frontCount < 4 then
									ny = 3
								else
									local hpx = maxy - miny
									local maxNy = maxStrips
									local wTop = abs(xRT - xLT)
									local wBot = abs(xRB - xLB)
									local dw = abs(wTop - wBot)
									local oldNy = ceil(hpx / 64)
									if oldNy < 1 then oldNy = 1 elseif oldNy > maxNy then oldNy = maxNy end
									quadDw = dw
									local errNy = ceil(dw / tol2)
									if errNy < 1 then errNy = 1 elseif errNy > maxNy then errNy = maxNy end
									ny = oldNy < errNy and oldNy or errNy
								end
								if not skipQuad then
									local remaining = budget - usedBase
									if budget > 0 and ny > remaining then
										if remaining < 1 then
											skipQuad = true
											dropped = dropped + 1
										else
											coarsened = coarsened + 1
											if ny > remaining then ny = remaining end
											if ny < 1 then ny = 1 end
										end
									end
								end
								if not skipQuad then
									usedBase = usedBase + ny
									local targetNy = ny
									if substepOn then
										targetNy = ceil(quadDw / sub2)
										if targetNy < 1 then targetNy = 1 elseif targetNy > maxSubStrips then targetNy = maxSubStrips end
										if targetNy < ny then targetNy = ny end
									end
									local singleFinal = frontCount == 4 and ny == 1 and targetNy == 1
									jobCountL = jobCountL + 1
								local j = jobPoolL[jobCountL]
								if not j then
									j = {}
									jobPoolL[jobCountL] = j
								end
									if singleFinal then
										local vzAvg = (zT + zB) * 0.5
										local fog
										if fogSpan <= 0 then
											fog = 0
										else
											local f = (vzAvg - fogNear) * invFogSpan
											if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
										end
										j.kind = 3
										j.x0, j.y0, j.x1, j.y1 = minx, miny, maxx, maxy
										j.vz, j.fog = vzAvg, fog
										j.c00u, j.c00v = c00u, c00v
										j.c11u, j.c11v = c11u, c11v
										j.r, j.g, j.b, j.a = r, g, b, a
										j.blendAdd, j.qz, j.zLevel = blendAdd, qz, zLevel
										j.vis = maxx > 0 and minx < viewW and maxy > 0 and miny < viewH
											and maxx - minx > 0.01 and maxy - miny > 0.01
									else
										j.kind = 4
										j.allFront = frontCount == 4
										j.xL0 = v00x
										j.xR0 = v10x
										j.sxL = CAM_ * v00x
										j.sxR = CAM_ * v10x
										j.y0, j.yv = v00y, v01y - v00y
										j.z0, j.zv = v00z, v01z - v00z
										j.fullVis = minx >= 0 and maxx <= viewW and miny >= 0 and maxy <= viewH
											and maxx - minx > 0.01 and maxy - miny > 0.01
										j.c00u, j.c00v = c00u, c00v
										j.c10u, j.c10v = c10u, c10v
										j.c01u, j.c01v = c01u, c01v
										j.c11u, j.c11v = c11u, c11v
										j.r, j.g, j.b, j.a = r, g, b, a
										j.blendAdd, j.qz, j.zLevel = blendAdd, qz, zLevel
										j.nx, j.ny = 1, ny
										j.targetNx, j.targetNy = 1, targetNy
										if ny < targetNy then
											refineCountL = refineCountL + 1
											refineJobsL[refineCountL] = j
										end
									end
								end
							else
local nx, ny = 1, 1
							local needsGrid = cam.pitched or outOfPlane
							local skipQuad = false
							local quadDw, quadDh = 0, 0
							local singleProj = false
							local sp1x, sp1y, sp1z, sp2x, sp2y, sp2z
							local sp3x, sp3y, sp3z, sp4x, sp4y, sp4z
							local rectX0, rectX1, rectY0, rectY1
							if not needsGrid then
								-- Flat/axis-aligned quads are one exact cell; cull
								-- completely off-screen quads before reserving
								-- budget so later visible quads are never starved.
								local v1x, v1y, v1z = v00x, v00y, v00z
								local v2x, v2y, v2z = v10x, v10y, v10z
								local v3x, v3y, v3z = v01x, v01y, v01z
								local v4x, v4y, v4z = v11x, v11y, v11z
								local c1x, c1y
								if v1z > NEAR then local iz = 1 / v1z; c1x, c1y = halfW + CAM_ * v1x * iz, halfH - CAM_ * v1y * iz end
								local c2x, c2y
								if v2z > NEAR then local iz = 1 / v2z; c2x, c2y = halfW + CAM_ * v2x * iz, halfH - CAM_ * v2y * iz end
								local c3x, c3y
								if v3z > NEAR then local iz = 1 / v3z; c3x, c3y = halfW + CAM_ * v3x * iz, halfH - CAM_ * v3y * iz end
								local c4x, c4y
								if v4z > NEAR then local iz = 1 / v4z; c4x, c4y = halfW + CAM_ * v4x * iz, halfH - CAM_ * v4y * iz end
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
									sp3x, sp3y, sp3z = c3x, c3y, v3z
									sp4x, sp4y, sp4z = c4x, c4y, v4z
									rectX0, rectX1, rectY0, rectY1 = x0, x1, y0, y1
								end
							end
							if needsGrid then
								local minx, maxx, miny, maxy = 1e30, -1e30, 1e30, -1e30
								local frontCount = 0
								local s00x, s00y, s00z, s10x, s10y, s10z
								local s01x, s01y, s01z, s11x, s11y, s11z
								local psx, psy
								-- Paired z (0.56.0): for flat-yaw in-plane quads the
								-- left/right corners of each row share the exact same
								-- camera-space depth, so one reciprocal serves both
								-- corners (halves divisions on all bundled stages).
								local izTop = nil
								if v00z > NEAR then
									local iz = 1 / v00z
									izTop = iz
									psx, psy = halfW + CAM_ * v00x * iz, halfH - CAM_ * v00y * iz
									frontCount = frontCount + 1
									s00x, s00y, s00z = psx, psy, v00z
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								if v10z > NEAR then
									local iz
									if v10z == v00z and izTop then iz = izTop else iz = 1 / v10z end
									psx, psy = halfW + CAM_ * v10x * iz, halfH - CAM_ * v10y * iz
									frontCount = frontCount + 1
									s10x, s10y, s10z = psx, psy, v10z
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								local izBot = nil
								if v01z > NEAR then
									local iz = 1 / v01z
									izBot = iz
									psx, psy = halfW + CAM_ * v01x * iz, halfH - CAM_ * v01y * iz
									frontCount = frontCount + 1
									s01x, s01y, s01z = psx, psy, v01z
									if psx < minx then minx = psx end
									if psx > maxx then maxx = psx end
									if psy < miny then miny = psy end
									if psy > maxy then maxy = psy end
								end
								if v11z > NEAR then
									local iz
									if v11z == v01z and izBot then iz = izBot else iz = 1 / v11z end
									psx, psy = halfW + CAM_ * v11x * iz, halfH - CAM_ * v11y * iz
									frontCount = frontCount + 1
									s11x, s11y, s11z = psx, psy, v11z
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
									rectX0, rectX1, rectY0, rectY1 = minx, maxx, miny, maxy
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
									local hpx = maxy - miny
									local maxNy = outOfPlane and maxGrid or maxStrips
									local wideGrid = outOfPlane or cam.yaw
									local wdx, wdy = s10x - s00x, s10y - s00y
									local wTop = sqrt(wdx * wdx + wdy * wdy)
									wdx, wdy = s11x - s01x, s11y - s01y
									local wBot = sqrt(wdx * wdx + wdy * wdy)
									local dw = abs(wTop - wBot)
									if wideGrid then
										local oldNx = ceil((maxx - minx) / 128)
										if oldNx < 1 then oldNx = 1 elseif oldNx > maxGrid then oldNx = maxGrid end
										local oldNy = ceil(hpx / 64)
										if oldNy < 1 then oldNy = 1 elseif oldNy > maxNy then oldNy = maxNy end
										local hlx, hly = s01x - s00x, s01y - s00y
										local hL = sqrt(hlx * hlx + hly * hly)
										local hrx, hry = s11x - s10x, s11y - s10y
										local hR = sqrt(hrx * hrx + hry * hry)
										local dh = abs(hL - hR)
										quadDw, quadDh = dw, dh
										local errNx = ceil(dh / tol2)
										if errNx < 1 then errNx = 1 elseif errNx > maxGrid then errNx = maxGrid end
										local errNy = ceil(dw / tol2)
										if errNy < 1 then errNy = 1 elseif errNy > maxNy then errNy = maxNy end
										nx = oldNx < errNx and oldNx or errNx
										ny = oldNy < errNy and oldNy or errNy
										if outOfPlane then
											if oldNx >= 2 and nx < 2 then nx = 2 end
											if oldNy >= 2 and ny < 2 then ny = 2 end
										end
									else
										-- Pitched axis-aligned quads (all bundled stages):
										-- nx stays 1 and horizontal-edge work is skipped.
										local oldNy = ceil(hpx / 64)
										if oldNy < 1 then oldNy = 1 elseif oldNy > maxNy then oldNy = maxNy end
										quadDw, quadDh = dw, 0
										local errNy = ceil(dw / tol2)
										if errNy < 1 then errNy = 1 elseif errNy > maxNy then errNy = maxNy end
										nx = 1
										ny = oldNy < errNy and oldNy or errNy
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
											if ny > floorL(remaining / nx) then ny = floorL(remaining / nx) end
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
								if substepOn then
									local fineMaxNx = (outOfPlane or cam.yaw) and maxSubGrid or 1
									local fineMaxNy = outOfPlane and maxSubGrid or maxSubStrips
									targetNx = ceil(quadDh / sub2)
									if targetNx < 1 then targetNx = 1 elseif targetNx > fineMaxNx then targetNx = fineMaxNx end
									targetNy = ceil(quadDw / sub2)
									if targetNy < 1 then targetNy = 1 elseif targetNy > fineMaxNy then targetNy = fineMaxNy end
									if targetNx < nx then targetNx = nx end
									if targetNy < ny then targetNy = ny end
								end
								local singleFinal = singleProj and nx == 1 and ny == 1
									and targetNx == 1 and targetNy == 1
								jobCountL = jobCountL + 1
								local j = jobPoolL[jobCountL]
								if not j then
									j = {}
									jobPoolL[jobCountL] = j
								end
								if singleFinal then
									local x0, x1, y0, y1 = rectX0, rectX1, rectY0, rectY1
									local vzAvg = (sp1z + sp2z + sp3z + sp4z) * 0.25
									local fog
									if fogSpan <= 0 then
										fog = 0
									else
										local f = (vzAvg - fogNear) * invFogSpan
										if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
									end
									j.kind = 3
									j.x0, j.y0, j.x1, j.y1 = x0, y0, x1, y1
									j.vz, j.fog = vzAvg, fog
									j.c00u, j.c00v = c00u, c00v
									j.c11u, j.c11v = c11u, c11v
									j.r, j.g, j.b, j.a = r, g, b, a
									j.blendAdd, j.qz, j.zLevel = blendAdd, qz, zLevel
									j.vis = x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
										and x1 - x0 > 0.01 and y1 - y0 > 0.01
								else
									j.kind = 1
									-- Camera-space bilinear coefficients (0.47.0): the
									-- quad's 4 camera-space corners are already computed
									-- above (centre transform + cached local offsets),
									-- so no per-cell corner transforms are needed.
									j.cx0, j.cxu, j.cxv, j.cxuv =
										v00x, v10x - v00x, v01x - v00x, v11x - v10x - v01x + v00x
									j.cy0, j.cyu, j.cyv, j.cyuv =
										v00y, v10y - v00y, v01y - v00y, v11y - v10y - v01y + v00y
									j.cz0, j.czu, j.czv, j.czuv =
										v00z, v10z - v00z, v01z - v00z, v11z - v10z - v01z + v00z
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
									if nx < targetNx or ny < targetNy then
										refineCountL = refineCountL + 1
										refineJobsL[refineCountL] = j
									end
									if singleProj and nx == 1 and ny == 1 then
										-- Only the budget-capped 1x1 fallback reads these.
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
		end
	end

	-- Finer intra-cell substeps (0.42.0): round-robin over all reserved quads
	-- so spare budget splits cells fairly where taper error asks for it;
	-- base cells are never dropped/coarsened to make room.
	if substepTolerance > 0 and refineCountL > 0 then
		local active = true
		while active do
			active = false
			local kept = 0
			for ri = 1, refineCountL do
				local j = refineJobsL[ri]
				local canNx = j.nx < j.targetNx
				local canNy = j.ny < j.targetNy
				local growX
				if canNx and canNy then
					growX = j.quadDh * j.ny >= j.quadDw * j.nx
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
				if j.nx < j.targetNx or j.ny < j.targetNy then
					kept = kept + 1
					refineJobsL[kept] = j
				end
			end
			refineCountL = kept
		end
	end

	-- Emit all prepared cells in draw order. Cell writes and fog clamps are
	-- inlined here (0.51.0) instead of calling a per-call emit closure/fogAt
	-- closure for every cell. Single-column strip jobs stream row boundaries
	-- in locals; wider out-of-plane/yaw grids evaluate each bilinear grid
	-- vertex and its projection once instead of four times per cell.
	for oi = 1, jobCountL do
		local j = jobPoolL[oi]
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
		elseif j.kind == 3 then
			-- Single-cell job resolved in pass 1 (0.57.0): visibility was
			-- precomputed there; copy the projected fields to the output cell.
			if j.vis then
				used = used + 1
				local q = out[used]
				if not q then
					q = {}
					out[used] = q
				end
				q.sheet = "bg_objects"
				q.x = j.x0
				q.y = j.y0
				q.w = j.x1 - j.x0
				q.h = j.y1 - j.y0
				q.u0 = j.c00u
				q.v0 = j.c00v
				q.u1 = j.c11u
				q.v1 = j.c11v
				q.r = j.r
				q.g = j.g
				q.b = j.b
				q.a = j.a
				q.blendAdd = j.blendAdd
				q.z = j.qz
				q.zLevel = j.zLevel
				q.fog = j.fog
				q.vz = j.vz
				q.billboard = nil
			end
		elseif j.kind == 4 then
			-- Flat-yaw strip job (0.56.0): one reciprocal per row serves both
			-- left/right corners (identical camera-space y/z), screen y is
			-- shared by both corners, and camera-space x is constant.
			local ny = j.ny
			local invNy = 1 / ny
			local xL0, xR0 = j.xL0, j.xR0
			local ly0, lyv = j.y0, j.yv
			local lz0, lzv = j.z0, j.zv
			local c00u, c00v = j.c00u, j.c00v
			local c10u, c10v = j.c10u, j.c10v
			local c01u, c01v = j.c01u, j.c01v
			local c11u, c11v = j.c11u, j.c11v
			local r, g, b, a = j.r, j.g, j.b, j.a
			local blendAdd, qz, zLevel = j.blendAdd, j.qz, j.zLevel
			local duu, duv, duuv = c10u - c00u, c01u - c00u, c11u - c10u - c01u + c00u
			local dvu, dvv, dvuv = c10v - c00v, c01v - c00v, c11v - c10v - c01v + c00v
			local lu0, luv = c00u, duv
			local lv0, lvv = c00v, dvv
			local ru0, ruv = c00u + duu, duv + duuv
			local rv0, rvv = c00v + dvu, dvv + dvuv
			local tly, tlz = ly0, lz0
			local tlu, tlv = lu0, lv0
			local dLy, dLz = lyv * invNy, lzv * invNy
			local dLu, dLv = luv * invNy, lvv * invNy
			local dRu, dRv = ruv * invNy, rvv * invNy
			local bly, blz = ly0 + dLy, lz0 + dLz
			local blu, blv = lu0 + dLu, lv0 + dLv
			local bru, brv = ru0 + dRu, rv0 + dRv
			if j.allFront then
				-- All-front fast path (0.57.0): every interpolated row stays in
				-- front of the near plane, so each row only needs one reciprocal
				-- and the bbox/clip checks are skipped.
				local sxL, sxR = j.sxL, j.sxR
				local fullVis = j.fullVis
				local iz = 1 / tlz
				local lsx = halfW + sxL * iz
				local rsx = halfW + sxR * iz
				local tlsy = halfH - CAM_ * tly * iz
				local tMinX, tMaxX = lsx, rsx
				if lsx > rsx then tMinX, tMaxX = rsx, lsx end
				for iy = 0, ny - 1 do
					local biz = 1 / blz
					local blsx = halfW + sxL * biz
					local brsx = halfW + sxR * biz
					local blsy = halfH - CAM_ * bly * biz
					local bMinX, bMaxX = blsx, brsx
					if blsx > brsx then bMinX, bMaxX = brsx, blsx end
					local x0 = tMinX <= bMinX and tMinX or bMinX
					local x1 = tMaxX >= bMaxX and tMaxX or bMaxX
					local y0 = tlsy <= blsy and tlsy or blsy
					local y1 = tlsy >= blsy and tlsy or blsy
					if (fullVis or (x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH))
						and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
						local vzAvg = (tlz + blz) * 0.5
						local fog
						if fogSpan <= 0 then
							fog = 0
						else
							local f = (vzAvg - fogNear) * invFogSpan
							if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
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
						q.u0 = tlu
						q.v0 = tlv
						q.u1 = bru
						q.v1 = brv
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
					tMinX, tMaxX = bMinX, bMaxX
					tlsy = blsy
					tly, tlz = bly, blz
					tlu, tlv = blu, blv
					bly, blz = bly + dLy, blz + dLz
					blu, blv = blu + dLu, blv + dLv
					bru, brv = bru + dRu, brv + dRv
				end
			else
			local topOK = false
			local topMinX, topMaxX, topMinY, topMaxY
			if tlz >= NEAR then
				local iz = 1 / tlz
				local lsx = halfW + CAM_ * xL0 * iz
				local rsx = halfW + CAM_ * xR0 * iz
				local lsy = halfH - CAM_ * tly * iz
				topOK = true
				if lsx <= rsx then topMinX, topMaxX = lsx, rsx else topMinX, topMaxX = rsx, lsx end
				topMinY, topMaxY = lsy, lsy
			end
			for iy = 0, ny - 1 do
				local blsx, brsx, blsy
				if blz >= NEAR then
					local iz = 1 / blz
					blsx = halfW + CAM_ * xL0 * iz
					brsx = halfW + CAM_ * xR0 * iz
					blsy = halfH - CAM_ * bly * iz
				end
				local botOK = blz >= NEAR
				if topOK and botOK then
					local botMinX, botMaxX
					if blsx <= brsx then botMinX, botMaxX = blsx, brsx else botMinX, botMaxX = brsx, blsx end
					local x0 = topMinX <= botMinX and topMinX or botMinX
					local x1 = topMaxX >= botMaxX and topMaxX or botMaxX
					local y0 = topMinY <= blsy and topMinY or blsy
					local y1 = topMaxY >= blsy and topMaxY or blsy
					if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
						and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
						local vzAvg = (tlz + blz) * 0.5
						local u0, v0 = tlu, tlv
						local u1, v1 = bru, brv
						local fog
						if fogSpan <= 0 then
							fog = 0
						else
							local f = (vzAvg - fogNear) * invFogSpan
							if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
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
						q.z = qz
						q.zLevel = zLevel
						q.fog = fog
						q.vz = vzAvg
						q.billboard = nil
					end
					topMinX, topMaxX = botMinX, botMaxX
					topMinY, topMaxY = blsy, blsy
					topOK = botOK
				else
					local maxz = tlz
					if blz > maxz then maxz = blz end
					if maxz > NEAR then
						polyPX[1], polyPX[2], polyPX[3], polyPX[4] = xL0, xR0, xR0, xL0
						polyPY[1], polyPY[2], polyPY[3], polyPY[4] = tly, tly, bly, bly
						polyPZ[1], polyPZ[2], polyPZ[3], polyPZ[4] = tlz, tlz, blz, blz
						local cn = 0
						local prevX, prevY, prevZ = xL0, bly, blz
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
								local iz = 1 / pz
								local px = halfW + CAM_ * clipPX[pi] * iz
								local py = halfH - CAM_ * clipPY[pi] * iz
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
									local f = (vzAvg - fogNear) * invFogSpan
									if f < 0 then fog = 0 elseif f > 1 then fog = 1 else fog = f end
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
								q.z = qz
								q.zLevel = zLevel
								q.fog = fog
								q.vz = vzAvg
								q.billboard = nil
							end
						end
					end
					if botOK then
						if blsx <= brsx then topMinX, topMaxX = blsx, brsx else topMinX, topMaxX = brsx, blsx end
						topMinY, topMaxY = blsy, blsy
					end
					topOK = botOK
				end
				tly, tlz = bly, blz
				tlu, tlv = blu, blv
				bly, blz = bly + dLy, blz + dLz
				blu, blv = blu + dLu, blv + dLv
				bru, brv = bru + dRu, brv + dRv
			end
			end
		elseif j.single and j.nx == 1 and j.ny == 1 then
			-- Single-cell fallback for jobs whose refinement was budget-capped.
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
				local u0, v0 = j.c00u, j.c00v
				local u1, v1 = j.c11u, j.c11v
				local vzAvg = (j.sp1z + j.sp2z + j.sp3z + j.sp4z) * 0.25
				local r, g, b, a = j.r, j.g, j.b, j.a
				local blendAdd, qz, zLevel = j.blendAdd, j.qz, j.zLevel
				local fog
				if fogSpan <= 0 then
					fog = 0
				else
					local f = (vzAvg - fogNear) * invFogSpan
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
				-- and projections in locals across the ny cells. The left (u=0)
				-- and right (u=1) edges of the bilinear field are linear in v,
				-- so their start/slope coefficients are built once per job.
				local lx0, lxv = cx0, cxv
				local ly0, lyv = cy0, cyv
				local lz0, lzv = cz0, czv
				local rx0, rxv = cx0 + cxu, cxv + cxuv
				local ry0, ryv = cy0 + cyu, cyv + cyuv
				local rz0, rzv = cz0 + czu, czv + czuv
				local lu0, luv = c00u, duv
				local lv0, lvv = c00v, dvv
				local ru0, ruv = c00u + duu, duv + duuv
				local rv0, rvv = c00v + dvu, dvv + dvuv
				local tlx = lx0
				local tly = ly0
				local tlz = lz0
				local trx = rx0
				local try_ = ry0
				local trz = rz0
				local tlu = lu0
				local tlv = lv0
				-- Per-row linear edge deltas (0.55.0): step the bottom edge
				-- values by addition instead of re-evaluating 10 linear forms.
				local dLx, dLy, dLz = lxv * invNy, lyv * invNy, lzv * invNy
				local dRx, dRy, dRz = rxv * invNy, ryv * invNy, rzv * invNy
				local dLu, dLv = luv * invNy, lvv * invNy
				local dRu, dRv = ruv * invNy, rvv * invNy
				local blx, bly, blz = lx0 + dLx, ly0 + dLy, lz0 + dLz
				local brx, bry, brz = rx0 + dRx, ry0 + dRy, rz0 + dRz
				local blu, blv = lu0 + dLu, lv0 + dLv
				local bru, brv = ru0 + dRu, rv0 + dRv
				local tlsx, tlsy, trsx, trsy
				local topOK = false
				local topMinX, topMaxX, topMinY, topMaxY
				if tlz >= NEAR then
					local iz = 1 / tlz
					tlsx, tlsy = halfW + CAM_ * tlx * iz, halfH - CAM_ * tly * iz
				end
				if trz >= NEAR then
					local iz = 1 / trz
					trsx, trsy = halfW + CAM_ * trx * iz, halfH - CAM_ * try_ * iz
				end
				if tlz >= NEAR and trz >= NEAR then
					topOK = true
					if tlsx <= trsx then topMinX, topMaxX = tlsx, trsx else topMinX, topMaxX = trsx, tlsx end
					if tlsy <= trsy then topMinY, topMaxY = tlsy, trsy else topMinY, topMaxY = trsy, tlsy end
				end
				for iy = 0, ny - 1 do
					local blsx, blsy, brsx, brsy
					if blz >= NEAR then
						local iz = 1 / blz
						blsx, blsy = halfW + CAM_ * blx * iz, halfH - CAM_ * bly * iz
					end
					if brz >= NEAR then
						local iz = 1 / brz
						brsx, brsy = halfW + CAM_ * brx * iz, halfH - CAM_ * bry * iz
					end
					local botOK = blz >= NEAR and brz >= NEAR
					if topOK and botOK then
						-- All four corners in front: combine per-row screen
						-- bboxes (4+4 compares vs 12 per cell) (0.55.0).
						local botMinX, botMaxX, botMinY, botMaxY
						if blsx <= brsx then botMinX, botMaxX = blsx, brsx else botMinX, botMaxX = brsx, blsx end
						if blsy <= brsy then botMinY, botMaxY = blsy, brsy else botMinY, botMaxY = brsy, blsy end
						local x0 = topMinX <= botMinX and topMinX or botMinX
						local x1 = topMaxX >= botMaxX and topMaxX or botMaxX
						local y0 = topMinY <= botMinY and topMinY or botMinY
						local y1 = topMaxY >= botMaxY and topMaxY or botMaxY
						if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
							and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
							local vzAvg = (tlz + trz + brz + blz) * 0.25
							local u0, v0 = tlu, tlv
							local u1, v1 = bru, brv
							local fog
							if fogSpan <= 0 then
								fog = 0
							else
								local f = (vzAvg - fogNear) * invFogSpan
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
						if botOK then
							topMinX, topMaxX, topMinY, topMaxY = botMinX, botMaxX, botMinY, botMaxY
						end
						topOK = botOK
					else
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
		local f = (vzAvg - fogNear) * invFogSpan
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
									local iz = 1 / pz
									local px = halfW + CAM_ * clipPX[pi] * iz
									local py = halfH - CAM_ * clipPY[pi] * iz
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
		local f = (vzAvg - fogNear) * invFogSpan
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
						if botOK then
							if blsx <= brsx then topMinX, topMaxX = blsx, brsx else topMinX, topMaxX = brsx, blsx end
							if blsy <= brsy then topMinY, topMaxY = blsy, brsy else topMinY, topMaxY = brsy, blsy end
						end
						topOK = botOK
					end
					tlx, tly, tlz = blx, bly, blz
					trx, try_, trz = brx, bry, brz
					tlu, tlv = blu, blv
					tlsx, tlsy = blsx, blsy
					trsx, trsy = brsx, brsy
					blx, bly, blz = blx + dLx, bly + dLy, blz + dLz
					brx, bry, brz = brx + dRx, bry + dRy, brz + dRz
					blu, blv = blu + dLu, blv + dLv
					bru, brv = bru + dRu, brv + dRv
				end
			else
				local ncols = nx + 1
				local count = ncols * (ny + 1)
				if count > gridCap then
					local newCap = count * 2
					for gi = gridCap + 1, newCap do
						gX_[gi], gY_[gi], gZ_[gi], gSx_[gi], gSy_[gi], gU_[gi], gV_[gi] = 0, 0, 0, 0, 0, 0, 0
					end
					gridCap = newCap
				end
				if j.single then
					-- All four quad corners are in front of the near plane, so
					-- every bilinear grid vertex is too (convex combination):
					-- skip camera-space x/y storage and near-plane clipping.
					for iy = 0, ny do
						local v = iy * invNy
						local row = iy * ncols + 1
						local ax0, ax1 = cx0 + cxv * v, cxu + cxuv * v
						local ay0, ay1 = cy0 + cyv * v, cyu + cyuv * v
						local az0, az1 = cz0 + czv * v, czu + czuv * v
						local au0, au1 = c00u + duv * v, duu + duuv * v
						local av0, av1 = c00v + dvv * v, dvu + dvuv * v
						for ix = 0, nx do
							local u = ix * invNx
							local idx = row + ix
							gU_[idx] = au0 + au1 * u
							gV_[idx] = av0 + av1 * u
							local px = ax0 + ax1 * u
							local py = ay0 + ay1 * u
							local pz = az0 + az1 * u
							local iz = 1 / pz
							gZ_[idx] = pz
							gSx_[idx] = halfW + CAM_ * px * iz
							gSy_[idx] = halfH - CAM_ * py * iz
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
							local sx1, sx2, sx3, sx4 = gSx_[i1], gSx_[i2], gSx_[i3], gSx_[i4]
							local sy1, sy2, sy3, sy4 = gSy_[i1], gSy_[i2], gSy_[i3], gSy_[i4]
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
								local vzAvg = (gZ_[i1] + gZ_[i2] + gZ_[i3] + gZ_[i4]) * 0.25
								local u0, v0 = gU_[i1], gV_[i1]
								local u1, v1 = gU_[i3], gV_[i3]
								local fog
								if fogSpan <= 0 then
									fog = 0
								else
									local f = (vzAvg - fogNear) * invFogSpan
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
				else
					-- Evaluate the bilinear camera-space/UV field and perspective
					-- projection once per grid vertex; each row precomputes its
					-- linear u coefficients (0.55.0), cutting per-vertex multiplies
					-- from 15 to 6 while keeping the same bilinear field.
					for iy = 0, ny do
						local v = iy * invNy
						local row = iy * ncols + 1
						local ax0, ax1 = cx0 + cxv * v, cxu + cxuv * v
						local ay0, ay1 = cy0 + cyv * v, cyu + cyuv * v
						local az0, az1 = cz0 + czv * v, czu + czuv * v
						local au0, au1 = c00u + duv * v, duu + duuv * v
						local av0, av1 = c00v + dvv * v, dvu + dvuv * v
						for ix = 0, nx do
							local u = ix * invNx
							local idx = row + ix
							gU_[idx] = au0 + au1 * u
							gV_[idx] = av0 + av1 * u
							local px = ax0 + ax1 * u
							local py = ay0 + ay1 * u
							local pz = az0 + az1 * u
							gX_[idx], gY_[idx], gZ_[idx] = px, py, pz
							if pz >= NEAR then
								local iz = 1 / pz
								gSx_[idx] = halfW + CAM_ * px * iz
								gSy_[idx] = halfH - CAM_ * py * iz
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
						local c1z, c2z, c3z, c4z = gZ_[i1], gZ_[i2], gZ_[i3], gZ_[i4]
						local minz, maxz = c1z, c1z
						if c2z < minz then minz = c2z end
						if c2z > maxz then maxz = c2z end
						if c3z < minz then minz = c3z end
						if c3z > maxz then maxz = c3z end
						if c4z < minz then minz = c4z end
						if c4z > maxz then maxz = c4z end
						if minz >= NEAR then
							local sx1, sx2, sx3, sx4 = gSx_[i1], gSx_[i2], gSx_[i3], gSx_[i4]
							local sy1, sy2, sy3, sy4 = gSy_[i1], gSy_[i2], gSy_[i3], gSy_[i4]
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
								local u0, v0 = gU_[i1], gV_[i1]
								local u1, v1 = gU_[i3], gV_[i3]
								local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) * invFogSpan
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
							local prevX, prevY, prevZ = gX_[prevIdx], gY_[prevIdx], gZ_[prevIdx]
							local prevIn = prevZ >= NEAR
							for pi = 1, 4 do
								local ci = clipIdx[pi]
								local curX, curY, curZ = gX_[ci], gY_[ci], gZ_[ci]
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
									local iz = 1 / pz
									local px = halfW + CAM_ * clipPX[pi] * iz
									local py = halfH - CAM_ * clipPY[pi] * iz
									if px < x0 then x0 = px end
									if px > x1 then x1 = px end
									if py < y0 then y0 = py end
									if py > y1 then y1 = py end
									zsum = zsum + pz
								end
								if x1 > 0 and x0 < viewW and y1 > 0 and y0 < viewH
									and x1 - x0 > 0.01 and y1 - y0 > 0.01 then
									local vzAvg = zsum / cn
									local u0, v0 = gU_[i1], gV_[i1]
									local u1, v1 = gU_[i3], gV_[i3]
									local fog
if fogSpan <= 0 then
	fog = 0
else
	local f = (vzAvg - fogNear) * invFogSpan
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
	end
	for i = #out, used + 1, -1 do out[i] = nil end
	out._bgSorted = false
	out._bgRev = (out._bgRev or 0) + 1
	local cs = bg._cacheStats
	if not cs then cs = {}; bg._cacheStats = cs end
	Bg.lastStats = cs
	local stats = cs
	stats.cells = used
	stats.coarsened = coarsened
	stats.dropped = dropped
	stats.refined = refined
	stats.culled = culled
	stats.instancesCulled = instCulled
	stats.budget = budget
	stats.tolerance = tolerance
	stats.substepTolerance = substepTolerance
	if not cacheData then
		cacheData = {}
		bg._cacheData = cacheData
	end
	cacheData.objN = #bg.objects
	cacheData.instN = #(bg._instData or {})
	bg._cacheOut = out
	out._bgOwner = bg
	bg._cacheRev = bg._rev.n
	bg._cacheCfgRev = bgCfgRev.n
	bg._cacheContentRev = bgContentRev.n
	jobCount = jobCountL
	return out
end

-- Background configuration watcher (0.88.0): tunables and cull switches live
-- behind a revision-bump metatable on Bg so the CollectQuads cache hit checks
-- one config revision instead of comparing 10 globals every frame. Reads and
-- writes (Bg.CELL_BUDGET = ..., tests) behave exactly like the raw fields.
local BG_CFG_FIELDS = {
	CELL_BUDGET = true, CELL_TOLERANCE = true, SUBSTEP_TOLERANCE = true,
	MAX_SUBGRID = true, MAX_SUBSTRIPS = true, MAX_STRIPS = true,
	MAX_GRID = true, NEAR = true, INSTANCE_CULL = true, QUAD_CULL = true,
}
local bgCfgState = {}
for k in pairs(BG_CFG_FIELDS) do
	bgCfgState[k] = Bg[k]
	rawset(Bg, k, nil)
end
setmetatable(Bg, {
	__index = bgCfgState,
	__newindex = function(t, k, v)
		if BG_CFG_FIELDS[k] then
			local old = bgCfgState[k]
			if old ~= v then
				bgCfgState[k] = v
				bgCfgRev.n = bgCfgRev.n + 1
			end
		else
			rawset(t, k, v)
		end
	end,
})

return Bg
