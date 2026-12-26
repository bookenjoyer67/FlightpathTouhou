-- Flightpath Touhou: Stage 1 STD background runtime (presentation layer).
--
-- Runs the decoded stage1.std camera script, object ANM scripts and projects
-- each axis-aligned stage quad through the same 30-degree perspective camera
-- as Stage.cpp (viewport 384x448). WoW textures only support affine placement,
-- but every Stage 1 background quad is axis-aligned and unrotated (apart from
-- the 180-degree x/y-flipped tiles), so each projected quad is an exact screen
-- rectangle. Fog and the sky gradient are approximated by the view tint.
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
		facingX = 0, facingY = 500, facingZ = 0.9,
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

-- Projects all visible background quads to playfield-space rectangles.
-- Appends { sheet, x, y, w, h, x0, y0, x1, y1, u0, v0, u1, v1, r,g,b,a,
--           blendAdd, z } entries to out and returns out.
function Bg.CollectQuads(bg, out)
	out = out or {}
	for i = #out, 1, -1 do out[i] = nil end
	local viewW, viewH = Bg.VIEW_W, Bg.VIEW_H
	local cam = CAM
	local floor = floor
	local min, max, abs = math.min, math.max, math.abs
	for _, inst in ipairs(bg.std.instances or {}) do
		local obj = bg.objects[inst.id + 1]
		if obj then
			local odef = obj.def
			local ip = inst.pos
			for _, vm in ipairs(obj.quads) do
				local q = vm.quad
				local sp = vm.sprite
				if vm.visible and sp then
					local sx = vm.scaleX
					local sy = vm.scaleY
					if q.size[1] ~= 0 then sx = q.size[1] / sp.w end
					if q.size[2] ~= 0 then sy = q.size[2] / sp.h end
					-- x/y rotation by PI flips the quad axes (script 30..33).
					local flipX = sx < 0
					local flipY = sy < 0
					if abs(vm.rotationX) > 1.5 and abs(vm.rotationX) < 1.7 then flipY = not flipY end
					if abs(vm.rotationY) > 1.5 and abs(vm.rotationY) < 1.7 then flipX = not flipX end
					-- rotationZ is unused by the Stage 1 background scripts.
					if abs(vm.rotationZ) > 0.001 then
						-- Skip arbitrary 3D-rotated quads (none in Stage 1 data).
					else
						local wSigned = sp.w * sx
						local hSigned = sp.h * sy
						local aw, ah = abs(wSigned), abs(hSigned)
						local qx = q.pos[1] + ip[1] - bg.posX
						local qy = q.pos[2] + ip[2] - bg.posY
						local qz = q.pos[3] + ip[3] - bg.posZ
						local leftW, topW
						if vm.anchorLeft then leftW = qx + min(0, wSigned) else leftW = qx - aw / 2 end
						if vm.anchorTop then topW = qy + min(0, hSigned) else topW = qy - ah / 2 end
						local dz = cam + qz
						if dz > 16 then
							local s = cam / dz
							local x = viewW / 2 + (leftW - viewW / 2) * s
							local y = viewH / 2 + (topW - viewH / 2) * s
							local wq, hq = aw * s, ah * s
							if wq > 0.01 and hq > 0.01 and x < viewW and x + wq > 0 and y < viewH and y + hq > 0 then
								local texW = (vm.file and vm.file.width) or 256
								local texH = (vm.file and vm.file.height) or 256
								local rx = sp.x % texW
								local ry = sp.y % texH
								local u0, u1 = rx / texW, (rx + sp.w) / texW
								local v0, v1 = ry / texH, (ry + sp.h) / texH
								if u1 > 1 and sp.w <= texW then u1 = 1 end
								if v1 > 1 and sp.h <= texH then v1 = 1 end
								if flipX then u0, u1 = u1, u0 end
								if flipY then v0, v1 = v1, v0 end
								out[#out + 1] = {
									sheet = "bg_objects",
									x = x, y = y, w = wq, h = hq,
									u0 = u0, v0 = v0, u1 = u1, v1 = v1,
									r = vm.r / 255, g = vm.g / 255, b = vm.b / 255,
									a = vm.a / 255,
									blendAdd = vm.blendAdd,
									z = qz,
									zLevel = odef.zLevel or 0,
								}
							end
						end
					end
				end
			end
		end
	end
	return out
end

return Bg
