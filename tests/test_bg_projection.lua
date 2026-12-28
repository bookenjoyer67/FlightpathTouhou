-- 0.33.0 STD background polish: camera facing/pitch/yaw projection, in-plane
-- 90-degree rotation axis handling, out-of-plane 3D rotations, auto-rotate
-- billboards, near-plane clipping and per-quad depth fog factor/tint.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
local hasPack = probe ~= nil
if probe then probe:close() end

local env = H.boot({ dataPack = hasPack, apiCostMs = 0.00005 })
local T = env.T
local Play, Anm, Bg = T.Play, T.Anm, T.StageBg
H.eq(T.VERSION, "0.100.0", "addon version")

-- ------------------------------------------------------------ real pack mock render
if hasPack then
	Play.SetExtraUnlocked(true)
	H.check(Play.Open(), "play window opens for background render check")
	H.eq(Play._GetPhase(), "menu", "menu phase at open")
	Play._GetButtons().resume:Click()
	local sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 30 do env.step(1 / 60) end
	local visual = Play._GetVisual()
	H.check(visual ~= nil and visual.bg ~= nil, "background runtime exists")
	H.near(visual.bg.facingY, 500, 1, "Stage 1 background camera facing pitch applied")
	H.near(visual.bg.facingZ, 0.9, 0.01, "Stage 1 background camera facing z applied")
	local st = Play._GetRenderStats()
	H.check((st.bgVisible or 0) > 60, "pitched Stage 1 background exposes many quads/cells, got " .. tostring(st.bgVisible))
	H.check((st.bgDrawn or 0) > 60, "pitched Stage 1 background draws many quads/cells")
	H.check((st.bgFogged or 0) > 0, "Stage 1 background quads get per-quad fog")
	local cells = Bg.CollectQuads(visual.bg, {})
	H.check(#cells > 0, "Stage 1 emits projected background cells")
	local sawFog, sawPartialFog = false, false
	for _, q in ipairs(cells) do
		H.check(q.x == q.x and q.y == q.y and q.w == q.w and q.h == q.h, "finite bg cell geometry")
		H.check(q.w > 0 and q.h > 0, "positive bg cell size")
		local fg = q.fog or 0
		if fg > 0.001 then sawFog = true end
		if fg > 0.01 and fg < 0.99 then sawPartialFog = true end
	end
	H.check(sawFog, "Stage 1 projected cells carry fog factors")
	H.check(sawPartialFog, "Stage 1 depth range produces partial fog factors")
	-- Fog tint is applied to the pooled bg texture vertex colours.
	local pool = Play._GetTexturePools()["bg:bg_objects"]
	H.check(pool ~= nil and #pool.items > 0, "bg_objects pool exists")
	local dimmed = false
	for _, tex in ipairs(pool.items) do
		if tex.visible and tex.vc and (tex.vc[1] < 0.9 or tex.vc[3] < 0.9) then
			dimmed = true
			break
		end
	end
	H.check(dimmed, "fogged background quads draw with fog-tinted vertex colours")
	H.check(pool.shown <= 400, "bg pool draw count stays bounded, got " .. tostring(pool.shown))
	Play.Close()

	H.check(Play.Open() and Play.SetStage(5), "select Stage 5")
	Play._GetButtons().resume:Click()
	sim = Play._GetSim()
	sim.autoAdvanceDialogue = true
	for _ = 1, 20 do env.step(1 / 60) end
	visual = Play._GetVisual()
	H.near(visual.bg.facingY, 700, 1, "Stage 5 background camera pitch applied")
	H.near(visual.bg.facingZ, 0.65, 0.01, "Stage 5 background camera facing z applied")
	st = Play._GetRenderStats()
	H.check((st.bgVisible or 0) > 20, "Stage 5 background cells visible")
	H.check((st.bgDrawn or 0) > 20, "Stage 5 background cells drawn")
	Play.Close()
end

-- ------------------------------------------------------------ synthetic STD tests
local OP = Anm.OP
local function ins(t, o, ...) return { t = t, o = o, a = { ... } } end
Anm.Init({ stage1 = { anmFiles = { bg_objects = {
	width = 256, height = 256, sheet = "bg_objects",
	sprites = {
		[1] = { x = 0, y = 0, w = 16, h = 16 },
		[2] = { x = 32, y = 0, w = 32, h = 16 },
	},
	scripts = {
		[1] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.EXIT_HIDE) },
		[2] = { ins(0, OP.SET_SPRITE, 2), ins(0, OP.SET_ROTATION, 0, 0, math.pi / 2), ins(0, OP.EXIT_HIDE) },
		[3] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_AUTO_ROTATE, 2), ins(0, OP.EXIT_HIDE) },
		[4] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_ROTATION, -math.pi / 2, 0, 0), ins(0, OP.EXIT_HIDE) },
		[5] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.SET_ROTATION, math.pi, math.pi, 0), ins(0, OP.EXIT_HIDE) },
		[6] = { ins(0, OP.SET_SPRITE, 1), ins(0, OP.ANCHOR_TOP_LEFT), ins(0, OP.SET_SCALE, 2, 2), ins(0, OP.EXIT_HIDE) },
	},
} } } })

local function makeStd(script, quads, pos)
	local objQuads = {}
	for i, q in ipairs(quads) do
		objQuads[i] = { type = 0, anmScript = q.script, pos = q.pos or { 192, 224, 0 }, size = q.size or { 0, 0 } }
	end
	return {
		objectList = {
			{ id = 0, zLevel = 0, pos = { 0, 0, 0 }, size = { 0, 0, 0 }, quads = objQuads },
		},
		instances = { { id = 0, pos = pos or { 0, 0, 0 } } },
		script = script or {},
	}
end

-- Independent copy of SetupCamera's look-at + perspective projection.
local function projectPoint(fx, fy, fz, wx, wy, wz)
	local W, Hh, CAM = 384, 448, Bg.CAMERA_DIST
	local fwdx, fwdy, fwdz = fx, fy, CAM * fz
	local fl = math.sqrt(fwdx * fwdx + fwdy * fwdy + fwdz * fwdz)
	fwdx, fwdy, fwdz = fwdx / fl, fwdy / fl, fwdz / fl
	local ax, az = fwdz, -fwdx
	local al = math.sqrt(ax * ax + az * az)
	ax, az = ax / al, az / al
	local yx, yy, yz = fwdy * az, fwdz * ax - fwdx * az, -fwdy * ax
	local ez = -CAM * fz
	local dx, dy, dz = wx - W / 2, wy + Hh / 2, wz - ez
	local vx = dx * ax + dy * 0 + dz * az
	local vy = dx * yx + dy * yy + dz * yz
	local vz = dx * fwdx + dy * fwdy + dz * fwdz
	return W / 2 + CAM * vx / vz, Hh / 2 - CAM * vy / vz, vz
end

-- 1. Flat camera + axis-aligned quad stays one exact projected rectangle, with
--    depth fog from the source near/far planes.
local std = makeStd({}, { { script = 1 } })
local bg = Bg.New(std)
bg.fogNear, bg.fogFar = 100, 1000
local quads = Bg.CollectQuads(bg, {})
H.eq(#quads, 1, "flat camera axis-aligned quad is one cell")
local q = quads[1]
H.near(q.x, 184, 1e-4, "flat centered x")
H.near(q.y, 216, 1e-4, "flat centered y")
H.near(q.w, 16, 1e-4, "flat centered width")
H.near(q.h, 16, 1e-4, "flat centered height")
H.near(q.u0, 0, 1e-6, "flat u0")
H.near(q.u1, 16 / 256, 1e-6, "flat u1")
local expectedVz = Bg.CAMERA_DIST
H.near(q.vz, expectedVz, 1e-4, "flat quad view depth equals camera distance")
H.near(q.fog, (expectedVz - 100) / 900, 1e-6, "flat quad fog factor from near/far")
H.check(q.billboard == nil, "axis-aligned quad is not a billboard")
bg.fogNear, bg.fogFar = 900, 1000
H.near(Bg.CollectQuads(bg, {})[1].fog, 0, 1e-6, "fog clamps at 0 before near plane")
bg.fogNear, bg.fogFar = 200, 300
H.near(Bg.CollectQuads(bg, {})[1].fog, 1, 1e-6, "fog clamps at 1 past far plane")
bg.fogNear, bg.fogFar = 500, 500
H.near(Bg.CollectQuads(bg, {})[1].fog, 0, 1e-6, "degenerate fog span yields 0")

-- 2. Anchor top-left + scale still matches the original geometry.
std = makeStd({}, { { script = 6, pos = { 100, 50, 0 } } })
bg = Bg.New(std)
quads = Bg.CollectQuads(bg, {})
H.eq(#quads, 1, "anchor/scale quad is one cell")
q = quads[1]
H.near(q.x, 100, 1e-4, "anchor top-left x")
H.near(q.y, 50, 1e-4, "anchor top-left y")
H.near(q.w, 32, 1e-4, "anchor top-left scaled width")
H.near(q.h, 32, 1e-4, "anchor top-left scaled height")

-- 3. In-plane rotationZ=+90 degrees: the world rect swaps axes and the texture
--    UVs follow the rotated corners (not stretched).
std = makeStd({}, { { script = 2 } })
bg = Bg.New(std)
quads = Bg.CollectQuads(bg, {})
H.eq(#quads, 1, "in-plane 90-degree quad is one exact cell on a flat camera")
q = quads[1]
H.near(q.x, 184, 1e-4, "rotated rect x")
H.near(q.y, 208, 1e-4, "rotated rect y")
H.near(q.w, 16, 1e-4, "rotated rect width (source height)")
H.near(q.h, 32, 1e-4, "rotated rect height (source width)")
H.near(q.u0, 64 / 256, 1e-6, "rotated rect world-left maps to source right u")
H.near(q.u1, 32 / 256, 1e-6, "rotated rect world-right maps to source left u")
H.near(q.v0, 0, 1e-6, "rotated rect top v")
H.near(q.v1, 16 / 256, 1e-6, "rotated rect bottom v")

-- 4. Two PI rotations reduce to UV flips (Stage 1 scripts 30..33).
std = makeStd({}, { { script = 5 } })
bg = Bg.New(std)
q = Bg.CollectQuads(bg, {})[1]
H.near(q.x, 184, 1e-4, "PI-rotated quad keeps rect x")
H.near(q.y, 216, 1e-4, "PI-rotated quad keeps rect y")
H.near(q.w, 16, 1e-4, "PI-rotated quad keeps rect width")
H.near(q.h, 16, 1e-4, "PI-rotated quad keeps rect height")
H.near(q.u0, 16 / 256, 1e-6, "PI rx ry flips u")
H.near(q.u1, 0, 1e-6, "PI rx ry flips u other edge")
H.near(q.v0, 16 / 256, 1e-6, "PI rx ry flips v")
H.near(q.v1, 0, 1e-6, "PI rx ry flips v other edge")

-- 5. Camera facing pitch: script op 2 drives the look-at pitch, quads subdivide
--    into affine screen-space strips whose union matches the projected bbox.
std = makeStd({
	{ frame = 0, op = 2, args = { 0, 500, 0.9 } },
}, { { script = 1, pos = { 192, -276, 0 }, size = { 128, 128 } } })
bg = Bg.New(std)
H.near(bg.facingY, 0, 1e-6, "facing starts flat before script step")
Bg.Step(bg)
H.near(bg.facingY, 500, 1, "script CAMERA_FACING updates facing y")
H.near(bg.facingZ, 0.9, 0.01, "script CAMERA_FACING updates facing z")
bg.fogNear, bg.fogFar = 300, 1200
quads = Bg.CollectQuads(bg, {})
H.check(#quads > 1, "pitched quad subdivides into multiple affine cells, got " .. #quads)
local fx, fy, fz = bg.facingX, bg.facingY, bg.facingZ
local cxw, cyw, czw = 192, 276, 0 -- world center (q.pos.y -276 => world y +276)
local expMinX, expMaxX, expMinY, expMaxY = 1e30, -1e30, 1e30, -1e30
for _, sx in ipairs({ -1, 1 }) do
	for _, sy in ipairs({ -1, 1 }) do
		local px, py = projectPoint(fx, fy, fz, cxw + sx * 64, cyw + sy * 64, czw)
		if px < expMinX then expMinX = px end
		if px > expMaxX then expMaxX = px end
		if py < expMinY then expMinY = py end
		if py > expMaxY then expMaxY = py end
	end
end
local uMinX, uMaxX, uMinY, uMaxY = 1e30, -1e30, 1e30, -1e30
local sawFogA, sawFogB = false, false
local prevFog
for _, c in ipairs(quads) do
	if c.x < uMinX then uMinX = c.x end
	if c.x + c.w > uMaxX then uMaxX = c.x + c.w end
	if c.y < uMinY then uMinY = c.y end
	if c.y + c.h > uMaxY then uMaxY = c.y + c.h end
	local expectedFog = (c.vz - 300) / 900
	if expectedFog < 0 then expectedFog = 0 elseif expectedFog > 1 then expectedFog = 1 end
	H.near(c.fog, expectedFog, 1e-5, "pitched cell fog matches its view depth")
	if c.fog > 0 and c.fog < 1 then sawFogA = true end
	if prevFog ~= nil and math.abs(c.fog - prevFog) > 1e-4 then sawFogB = true end
	prevFog = c.fog
end
H.near(uMinX, expMinX, 0.05, "pitched cell union left matches projected bbox")
H.near(uMaxX, expMaxX, 0.05, "pitched cell union right matches projected bbox")
H.near(uMinY, expMinY, 0.05, "pitched cell union top matches projected bbox")
H.near(uMaxY, expMaxY, 0.05, "pitched cell union bottom matches projected bbox")
H.check(sawFogA, "pitched cells include partial fog depths")
local sumH = 0
for _, c in ipairs(quads) do sumH = sumH + c.h end
H.near(sumH, expMaxY - expMinY, 2.0, "pitched strips partition the projected height")

-- 6. Auto-rotate billboard draws a screen-space rect scaled from projected width.
std = makeStd({}, { { script = 3, pos = { 192, 224, 0 }, size = { 32, 0 } } })
bg = Bg.New(std)
bg.fogNear, bg.fogFar = 700, 1200
quads = Bg.CollectQuads(bg, {})
H.eq(#quads, 1, "billboard is one screen rect")
q = quads[1]
H.check(q.billboard == true, "billboard flagged")
H.near(q.x, 176, 1e-4, "billboard centered x")
H.near(q.y, 208, 1e-4, "billboard centered y")
H.near(q.w, 32, 1e-4, "billboard width from world quad size")
H.near(q.h, 32, 1e-4, "billboard uniform scale keeps sprite aspect")
H.near(q.vz, Bg.CAMERA_DIST, 1e-4, "billboard view depth")
H.near(q.fog, (Bg.CAMERA_DIST - 700) / 500, 1e-6, "billboard fog factor")

-- 7. Out-of-plane 3D rotation (rotationX=-PI/2) seen through a pitched camera:
--    the quad tilts in z, subdivides into affine cells, and its projected union
--    bbox matches the four rotated corners.
std = makeStd({
	{ frame = 0, op = 2, args = { 0, 700, 0.7 } },
}, { { script = 4, pos = { 192, -476, 0 }, size = { 96, 96 } } })
bg = Bg.New(std)
Bg.Step(bg)
quads = Bg.CollectQuads(bg, {})
H.check(#quads >= 2, "out-of-plane rotated quad subdivides into cells, got " .. #quads)
local eMinX, eMaxX, eMinY, eMaxY = 1e30, -1e30, 1e30, -1e30
for _, lx in ipairs({ -48, 48 }) do
	for _, ly in ipairs({ -48, 48 }) do
		-- RX(-PI/2): local (lx, ly, 0) -> (lx, 0, -ly)
		local px, py = projectPoint(bg.facingX, bg.facingY, bg.facingZ, 192 + lx, 476, -ly)
		if px < eMinX then eMinX = px end
		if px > eMaxX then eMaxX = px end
		if py < eMinY then eMinY = py end
		if py > eMaxY then eMaxY = py end
	end
end
local oMinX, oMaxX, oMinY, oMaxY = 1e30, -1e30, 1e30, -1e30
for _, c in ipairs(quads) do
	if c.x < oMinX then oMinX = c.x end
	if c.x + c.w > oMaxX then oMaxX = c.x + c.w end
	if c.y < oMinY then oMinY = c.y end
	if c.y + c.h > oMaxY then oMaxY = c.y + c.h end
end
H.near(oMinX, eMinX, 0.1, "rotated cell union left matches corner projection")
H.near(oMaxX, eMaxX, 0.1, "rotated cell union right matches corner projection")
H.near(oMinY, eMinY, 0.1, "rotated cell union top matches corner projection")
H.near(oMaxY, eMaxY, 0.1, "rotated cell union bottom matches corner projection")
H.check(eMaxY - eMinY > 1, "rotated quad projects a visible height")

-- 8. Near-plane clipping: a quad entirely behind the source near plane is skipped.
std = makeStd({}, { { script = 1, pos = { 192, 224, 0 } } }, { 0, 0, -Bg.CAMERA_DIST })
bg = Bg.New(std)
H.eq(#Bg.CollectQuads(bg, {}), 0, "quad behind camera near plane is culled")

H.finish("bg_projection")
