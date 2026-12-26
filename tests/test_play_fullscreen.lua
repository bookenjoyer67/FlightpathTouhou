-- 0.70.0 fullscreen play window: persistent play.playFullscreen (default
-- off), Settings panel Fullscreen toggle + /fpttouhou fullscreen command.
-- Fullscreen makes the outer play frame cover UIParent 0..1 on both axes and
-- uniformly scales/centers the fixed logical 656x576 content frame (contain
-- aspect, dark letterbox bars on widescreen), keeps every gameplay/UI
-- coordinate in the fixed 640x480 view / 384x448 playfield, preserves mouse
-- coordinate mapping, restores exact windowed geometry on toggle-off, and
-- persists across close/reopen/reload.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: play_fullscreen (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "0.70.0", "addon version")
local frame = Play._GetFrame()
local win = Play._GetContentFrame()
local backdrop = Play._GetLayoutBackdrop()
H.check(frame ~= nil and win ~= nil and backdrop ~= nil, "play frame/content/backdrop exist")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu auto-opened")

local function points(frameObj)
	local out = {}
	for i = 1, frameObj:GetNumPoints() do
		local point, rel, relPoint, x, y = frameObj:GetPoint(i)
		out[#out + 1] = {
			point = point, rel = rel, relPoint = relPoint,
			x = x, y = y,
			relName = rel and rel.name or nil,
		}
	end
	return out
end

local function snapshotGeometry()
	local ls = Play._GetLayoutState()
	return {
		framePoints = points(frame),
		frameW = frame:GetWidth(), frameH = frame:GetHeight(),
		frameScale = frame:GetScale(),
		frameClamped = frame.clamped,
		winPoints = points(win),
		winW = win:GetWidth(), winH = win:GetHeight(),
		winScale = win:GetScale(),
		backdropShown = backdrop:IsShown(),
		layout = ls,
	}
end

local function assertSameGeometry(a, b, label)
	H.eq(#b.framePoints, #a.framePoints, label .. ": frame point count")
	for i = 1, #a.framePoints do
		local pa, pb = a.framePoints[i], b.framePoints[i]
		H.eq(pb.point, pa.point, label .. ": frame point name " .. i)
		H.eq(pb.relName, pa.relName, label .. ": frame point relative " .. i)
		H.eq(pb.relPoint, pa.relPoint, label .. ": frame relPoint " .. i)
		H.near(pb.x, pa.x, 1e-9, label .. ": frame point x " .. i)
		H.near(pb.y, pa.y, 1e-9, label .. ": frame point y " .. i)
	end
	H.near(b.frameW, a.frameW, 1e-9, label .. ": frame width")
	H.near(b.frameH, a.frameH, 1e-9, label .. ": frame height")
	H.near(b.frameScale, a.frameScale, 1e-9, label .. ": frame scale")
	H.eq(b.frameClamped, a.frameClamped, label .. ": frame clamped")
	H.eq(#b.winPoints, #a.winPoints, label .. ": content point count")
	for i = 1, #a.winPoints do
		local pa, pb = a.winPoints[i], b.winPoints[i]
		H.eq(pb.point, pa.point, label .. ": content point name " .. i)
		H.eq(pb.relName, pa.relName, label .. ": content point relative " .. i)
		H.eq(pb.relPoint, pa.relPoint, label .. ": content relPoint " .. i)
		H.near(pb.x, pa.x, 1e-9, label .. ": content point x " .. i)
		H.near(pb.y, pa.y, 1e-9, label .. ": content point y " .. i)
	end
	H.near(b.winW, a.winW, 1e-9, label .. ": content width")
	H.near(b.winH, a.winH, 1e-9, label .. ": content height")
	H.near(b.winScale, a.winScale, 1e-9, label .. ": content scale")
	H.eq(b.backdropShown, a.backdropShown, label .. ": backdrop visibility")
end

local function assertInside(inner, outer, eps, label)
	H.check(inner.left >= outer.left - eps, label .. ": left inside")
	H.check(inner.right <= outer.right + eps, label .. ": right inside")
	H.check(inner.bottom >= outer.bottom - eps, label .. ": bottom inside")
	H.check(inner.top <= outer.top + eps, label .. ": top inside")
end

local function logicalRectToScreen(left, top, width, height)
	local x1, y1 = Play.ViewToScreen(left - 8, top - 34)
	local x2, y2 = Play.ViewToScreen(left + width - 8, top + height - 34)
	return {
		left = math.min(x1, x2), right = math.max(x1, x2),
		bottom = math.min(y1, y2), top = math.max(y1, y2),
	}
end

-- ------------------------------------------------------ default off/windowed
H.eq(Settings.GetPlayFullscreen(), false, "playFullscreen defaults off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.playFullscreen, false, "persisted plain false")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "playFullscreen: off", "summary reports fullscreen off")
H.check(not Play.IsFullscreen(), "windowed by default")
H.eq(frame:GetWidth(), 656, "windowed frame logical width")
H.eq(frame:GetHeight(), 576, "windowed frame logical height")
H.near(frame:GetScale(), 1.5, 0.001, "windowed frame scale fits UIParent height")
H.eq(frame.clamped, true, "windowed frame clamped to screen")
local beforeWin = snapshotGeometry()
H.check(not beforeWin.backdropShown, "letterbox backdrop hidden windowed")
H.near(beforeWin.layout.frame.left, 308, 0.01, "windowed frame left")
H.near(beforeWin.layout.frame.bottom, 18, 0.01, "windowed frame bottom")
H.near(beforeWin.layout.frame.width, 984, 0.01, "windowed frame physical width")
H.near(beforeWin.layout.frame.height, 864, 0.01, "windowed frame physical height")
H.near(beforeWin.layout.content.left, beforeWin.layout.frame.left, 1e-9, "windowed content equals frame left")
H.near(beforeWin.layout.content.width, beforeWin.layout.frame.width, 1e-9, "windowed content equals frame width")
H.eq(win:GetWidth(), 656, "content logical width")
H.eq(win:GetHeight(), 576, "content logical height")
H.near(win:GetScale(), 1, 0.001, "windowed content scale 1")

-- ------------------------------------------------ settings panel toggle on/off
H.check(Play.OpenSettings(), "settings panel opens")
local sb = Play._GetSettingsButtons()
H.check(sb.playFullscreen ~= nil, "Settings panel has Fullscreen toggle")
H.eq(sb.fullscreen, sb.playFullscreen, "fullscreen alias exposed")
H.eq(sb.playFullscreen.label:GetText(), "Fullscreen: Off", "toggle label off")
sb.playFullscreen:Click()
H.eq(Settings.GetPlayFullscreen(), true, "panel click enables fullscreen")
H.eq(rawget(_G, "FlightpathTouhouDB").play.playFullscreen, true, "panel toggle persisted plain true")
H.eq(sb.playFullscreen.label:GetText(), "Fullscreen: On", "toggle label on")
H.check(Play.IsFullscreen(), "fullscreen layout active")
H.check(Play.IsSettingsOpen(), "settings panel stays open across fullscreen toggle")
H.eq(frame:GetWidth(), 1600, "fullscreen frame width equals UIParent")
H.eq(frame:GetHeight(), 900, "fullscreen frame height equals UIParent")
H.eq(frame:GetScale(), 1, "fullscreen outer frame scale 1")
H.eq(frame.clamped, false, "fullscreen frame not clamped")
local fp = points(frame)
H.eq(#fp, 1, "fullscreen frame has one TOPLEFT anchor plus UIParent size")
H.eq(fp[1].point, "TOPLEFT", "fullscreen TOPLEFT anchor")
H.eq(fp[1].rel, UIParent, "fullscreen TOPLEFT relative UIParent")
H.eq(fp[1].relPoint, "TOPLEFT", "fullscreen anchor uses UIParent TOPLEFT")
H.eq(fp[1].x, 0, "fullscreen TOPLEFT x 0")
H.eq(fp[1].y, 0, "fullscreen TOPLEFT y 0")
H.check(backdrop:IsShown(), "letterbox backdrop shown fullscreen")
local fs = Play._GetLayoutState()
H.eq(fs.fullscreen, true, "layout state fullscreen")
H.near(fs.frame.left, 0, 1e-9, "fullscreen bounds left 0")
H.near(fs.frame.bottom, 0, 1e-9, "fullscreen bounds bottom 0")
H.near(fs.frame.right, 1600, 1e-9, "fullscreen bounds right UIParent width")
H.near(fs.frame.top, 900, 1e-9, "fullscreen bounds top UIParent height")
H.near(fs.frame.width, 1600, 1e-9, "fullscreen bounds width UIParent")
H.near(fs.frame.height, 900, 1e-9, "fullscreen bounds height UIParent")
H.near(fs.contentScale, 900 / 576, 1e-9, "widescreen contain scale limited by height")
H.near(win:GetScale(), 900 / 576, 1e-9, "content frame scale applied")
H.near(fs.content.width, 656 * (900 / 576), 1e-6, "content physical width preserves logical width")
H.near(fs.content.height, 900, 1e-6, "content physical height fills UIParent height")
H.near(fs.content.width / fs.content.height, 656 / 576, 1e-9, "content aspect preserved")
H.near(fs.content.left, (1600 - 656 * (900 / 576)) / 2, 1e-6, "content centered horizontally")
H.near(fs.content.bottom, 0, 1e-9, "content fills height")
H.near(fs.bars.left, fs.bars.right, 1e-6, "symmetric pillarbox bars")
H.check(fs.bars.left > 0, "widescreen has dark side bars (no stretch)")
H.near(fs.bars.top, 0, 1e-9, "no top bar on 16:9")
H.near(fs.bars.bottom, 0, 1e-9, "no bottom bar on 16:9")
assertInside(fs.content, fs.frame, 1e-6, "fullscreen content inside UIParent frame")
H.eq(win:GetWidth(), 656, "fullscreen content keeps 656 logical width")
H.eq(win:GetHeight(), 576, "fullscreen content keeps 576 logical height")
local wp = points(win)
H.eq(#wp, 1, "fullscreen content centered anchor")
H.eq(wp[1].point, "CENTER", "fullscreen content anchor CENTER")
H.eq(wp[1].rel, frame, "fullscreen content relative frame")
H.eq(wp[1].x, 0, "fullscreen content center x 0")
H.eq(wp[1].y, 0, "fullscreen content center y 0")
H.check(Play._GetView():GetWidth() == 640 and Play._GetView():GetHeight() == 480,
	"logical 640x480 view unchanged in fullscreen")

-- Settings panel remains reachable, opaque and inside the scaled content.
local panels = Play._GetSubmenuPanels()
local panel = panels.settings
H.check(panel:IsShown(), "settings panel visible in fullscreen")
H.eq(panel.submenuW, 520, "settings panel logical width")
H.eq(panel.submenuH, 480, "settings panel logical height")
local panelRect = logicalRectToScreen(320 - 260, 240 - 240, 520, 480)
assertInside(panelRect, fs.content, 1e-6, "settings panel inside scaled content")
assertInside(panelRect, fs.frame, 1e-6, "settings panel inside UIParent")
H.check(not Play._GetMainCardWidgets().title:IsShown(), "main card hidden while settings open")
H.eq(panel:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(), true,
	"settings panel frame level above card overlay in fullscreen")
-- Footer Settings button hitbox logical center remains inside content.
local footerBtn = sb.footer
local fbtnCenter = logicalRectToScreen(286 + 76 / 2, 540 + 28 / 2, 0, 0)
assertInside({
	left = fbtnCenter.left - 38 * fs.contentScale, right = fbtnCenter.left + 38 * fs.contentScale,
	bottom = fbtnCenter.bottom - 14 * fs.contentScale, top = fbtnCenter.bottom + 14 * fs.contentScale,
}, fs.content, 1e-6, "footer Settings hitbox inside content")
H.check(footerBtn ~= nil, "footer settings button available")

-- Toggling off from the panel restores exact windowed geometry.
sb.playFullscreen:Click()
H.eq(Settings.GetPlayFullscreen(), false, "panel click disables fullscreen")
H.eq(sb.playFullscreen.label:GetText(), "Fullscreen: Off", "toggle label off again")
H.check(not Play.IsFullscreen(), "windowed layout restored")
H.check(Play.IsSettingsOpen(), "settings panel stays open after restoring windowed")
assertSameGeometry(beforeWin, snapshotGeometry(), "restore windowed geometry")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "Back closes settings")
H.check(Play._GetMainCardWidgets().title:IsShown(), "main card restored")

-- ------------------------------------------- command / alias / status / usage
env.command("/fpttouhou fullscreen on")
H.check(H.findMessage(env, "fullscreen: on") ~= nil, "fullscreen on chat response")
H.eq(Settings.GetPlayFullscreen(), true, "command enables fullscreen")
H.check(Play.IsFullscreen(), "command applies fullscreen immediately")
env.command("/fpttouhou fullscreen status")
H.check(H.findMessage(env, "fullscreen: on") ~= nil, "fullscreen status prints on")
env.command("/fpttouhou fullscreen toggle")
H.check(H.findMessage(env, "fullscreen: off") ~= nil, "fullscreen toggle chat")
H.eq(Settings.GetPlayFullscreen(), false, "toggle turns fullscreen off")
assertSameGeometry(beforeWin, snapshotGeometry(), "command off restores exact windowed geometry")
env.command("/fpttouhou fs on")
H.eq(Settings.GetPlayFullscreen(), true, "fs alias enables fullscreen")
env.command("/fpttouhou fullscreen bogus")
H.check(H.findMessage(env, "usage: /fpttouhou fullscreen") ~= nil, "fullscreen usage on bad argument")
env.command("/fpttouhou fullscreen off")
H.eq(Settings.GetPlayFullscreen(), false, "fullscreen off again")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou fullscreen") ~= nil, "help mentions fullscreen")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "fullscreen DB plain")

-- ------------------------------------------------- aspect/scale on other shapes
env.command("/fpttouhou fullscreen on")
local origW, origH = UIParent:GetWidth(), UIParent:GetHeight()
local function checkShape(w, h, expectBoundAxis, label)
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	local st = Play._GetLayoutState()
	H.eq(st.fullscreen, true, label .. ": still fullscreen")
	H.near(st.frame.left, 0, 1e-9, label .. ": frame left 0")
	H.near(st.frame.bottom, 0, 1e-9, label .. ": frame bottom 0")
	H.near(st.frame.right, w, 1e-9, label .. ": frame right UIParent width")
	H.near(st.frame.top, h, 1e-9, label .. ": frame top UIParent height")
	H.near(st.content.width, 656 * st.contentScale, 1e-6, label .. ": content logical width scaled")
	H.near(st.content.height, 576 * st.contentScale, 1e-6, label .. ": content logical height scaled")
	H.near(st.content.width / st.content.height, 656 / 576, 1e-9, label .. ": aspect not distorted")
	assertInside(st.content, st.frame, 1e-6, label)
	H.near(st.contentScale, math.min(w / 656, h / 576), 1e-9, label .. ": contain scale")
	if expectBoundAxis == "height" then
		H.near(st.content.height, h, 1e-6, label .. ": height fills UIParent")
		H.check(st.bars.left > 0 and st.bars.top == 0, label .. ": horizontal pillarbox only")
	else
		H.near(st.content.width, w, 1e-6, label .. ": width fills UIParent")
		H.check(st.bars.top > 0 and st.bars.left == 0, label .. ": vertical letterbox only")
	end
	H.eq(frame:GetWidth(), w, label .. ": frame width tracks UIParent")
	H.eq(frame:GetHeight(), h, label .. ": frame height tracks UIParent")
end
checkShape(1920, 1080, "height", "16:9 1920x1080")
checkShape(2560, 1080, "height", "ultrawide 2560x1080")
checkShape(1024, 768, "height", "4:3 1024x768 (frame ratio taller than 4:3)")
checkShape(800, 1200, "width", "portrait 800x1200")
UIParent:SetSize(origW, origH)
M.SendEvent("DISPLAY_SIZE_CHANGED")
env.command("/fpttouhou fullscreen off")
assertSameGeometry(beforeWin, snapshotGeometry(), "geometry restored after shape changes")

-- ------------------------------------------------------- input coordinate map
local function checkPointMapping(label)
	local inX, inY = 100, 120 -- logical playfield coordinates (384x448)
	local vx, vy = 32 + inX, 16 + inY
	local sx, sy = Play.ViewToScreen(vx, vy)
	local rx, ry, insideView = Play.ScreenToView(sx, sy)
	H.near(rx, vx, 1e-6, label .. ": view x roundtrip")
	H.near(ry, vy, 1e-6, label .. ": view y roundtrip")
	H.eq(insideView, true, label .. ": mapped point inside view")
	local px, py, insidePf = Play.ScreenToPlayfield(sx, sy)
	H.near(px, inX, 1e-6, label .. ": playfield x roundtrip")
	H.near(py, inY, 1e-6, label .. ": playfield y roundtrip")
	H.eq(insidePf, true, label .. ": mapped point inside playfield")
	-- playfield edges and corners stay exact
	for _, c in ipairs({ { 0, 0 }, { 384, 0 }, { 0, 448 }, { 384, 448 } }) do
		local cx, cy = Play.ViewToScreen(32 + c[1], 16 + c[2])
		local ex, ey, insideEdge = Play.ScreenToPlayfield(cx, cy)
		H.near(ex, c[1], 1e-6, label .. ": playfield corner x")
		H.near(ey, c[2], 1e-6, label .. ": playfield corner y")
		H.eq(insideEdge, true, label .. ": playfield corner inside")
	end
	-- HUD-side click maps inside view but outside playfield
	local hx, hy = Play.ViewToScreen(500, 200)
	local pfx, pfy, insideHud = Play.ScreenToPlayfield(hx, hy)
	H.near(pfx, 468, 1e-6, label .. ": HUD click x mapped")
	H.near(pfy, 184, 1e-6, label .. ": HUD click y mapped")
	H.eq(insideHud, false, label .. ": HUD click outside playfield")
	-- a click on the letterbox bar maps outside the view/playfield
	local barX, barY = Play.ViewToScreen(-40, 100)
	local bx, by, insideBar = Play.ScreenToPlayfield(barX, barY)
	H.check(not insideBar, label .. ": bar click outside playfield")
	H.check(bx < 0, label .. ": bar click maps left of playfield")
	-- view corners in screen space match the layout content rect
	local x0, y0 = Play.ViewToScreen(0, 0)
	local x1, y1 = Play.ViewToScreen(640, 480)
	H.near(x0, Play._GetLayoutState().content.left + 8 * Play._GetLayoutState().contentScale, 1e-6,
		label .. ": view top-left screen x")
	H.near(y0, Play._GetLayoutState().content.top - 34 * Play._GetLayoutState().contentScale, 1e-6,
		label .. ": view top-left screen y")
	return sx, sy
end
local windowedSX, windowedSY = checkPointMapping("windowed")
env.command("/fpttouhou fullscreen on")
local fullSX, fullSY = checkPointMapping("fullscreen")
H.check(math.abs(fullSX - windowedSX) > 1, "fullscreen maps the same logical point to different screen coordinates")
assertInside({
	left = fullSX, right = fullSX, top = fullSY, bottom = fullSY,
}, Play._GetLayoutState().frame, 1e-6, "fullscreen mapped click inside UIParent")

-- ---------------------------------------- gameplay alignment, FPS + panels
Settings.SetShowFps(true)
env.command("/fpttouhou fps on")
local buttons = Play._GetButtons()
-- keep the run deterministic / safe
Play.SetStage(1)
Play.SetDifficulty("Normal")
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "stage starts in fullscreen")
local sim, combat = Play._GetSim(), Play._GetCombat()
H.check(sim ~= nil and combat ~= nil, "simulation active")
combat.godMode = true
for _ = 1, 45 do env.step(1 / 60) end
H.check(sim.tick >= 45, "simulation advances in fullscreen")
H.check(Play.IsFullscreen(), "fullscreen persists during play")

local function collectViewTextures()
	local out = {}
	local function walk(f)
		local tex = f.textures or {}
		for i = 1, #tex do
			local t = tex[i]
			if t.visible then
				local p = t.points and t.points[1]
				out[#out + 1] = string.format("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s",
					tostring(t.path), tostring(t.parent and t.parent.name),
					tostring(p and p.point), tostring(p and p.x), tostring(p and p.y),
					tostring(t.w), tostring(t.h),
					tostring(t.tc and #t.tc or 0), tostring(t.vc and t.vc[1] or 0),
					tostring(t.rotation or 0))
			end
		end
		local kids = f.children or {}
		for i = 1, #kids do walk(kids[i]) end
	end
	walk(Play._GetView())
	return out
end

local function countVisibleTextures(list)
	local counts = {}
	for i = 1, #list do counts[list[i]] = (counts[list[i]] or 0) + 1 end
	return counts
end

local function sameCounts(a, b)
	for k, v in pairs(a) do if b[k] ~= v then return false, k end end
	for k, v in pairs(b) do if a[k] ~= v then return false, k end end
	return true
end

Play.Render()
local fsTextures = collectViewTextures()
H.check(#fsTextures > 0, "fullscreen renders visible textures")
local fsStats = Play._GetRenderStats()
local fsDrawCalls = fsStats.drawCalls
-- player/hitbox logical playfield mapping stays exact in fullscreen
local pvx, pvy = 32 + sim.player.x, 16 + sim.player.y
local psx, psy = Play.ViewToScreen(pvx, pvy)
local mpx, mpy, insidePlayer = Play.ScreenToPlayfield(psx, psy)
H.near(mpx, sim.player.x, 1e-5, "player x maps to same playfield coordinate in fullscreen")
H.near(mpy, sim.player.y, 1e-5, "player y maps to same playfield coordinate in fullscreen")
H.eq(insidePlayer, true, "player position inside playfield mapping")
-- FPS label is visible in fullscreen and physically inside the content frame
local fpsState = Play._GetFpsState()
H.check(fpsState.shown and fpsState.labelVisible, "FPS readout visible while playing in fullscreen")
local fpsX, fpsY = Play.ViewToScreen(656 - 12 - 8, 548 - 34)
local layoutFs = Play._GetLayoutState()
H.check(fpsX >= layoutFs.content.left and fpsX <= layoutFs.content.right
	and fpsY >= layoutFs.content.bottom and fpsY <= layoutFs.content.top,
	"FPS readout footer point inside fullscreen content")
-- Dialogue box logical rect (80,384 288x48) stays inside the scaled content
assertInside(logicalRectToScreen(80, 384, 288, 48), layoutFs.content, 1e-6,
	"dialogue box inside fullscreen content")
-- HUD right panel logical rect inside the view/content
assertInside(logicalRectToScreen(432, 0, 208, 480), layoutFs.content, 1e-6,
	"HUD panel inside fullscreen content")

-- Toggling fullscreen while playing leaves every logical render descriptor
-- unchanged (all drawing stays in fixed 640x480 view/384x448 playfield)
-- and the frame still renders with the same draw count.
env.command("/fpttouhou fullscreen off")
H.check(not Play.IsFullscreen(), "windowed while playing")
Play.Render()
local winTextures = collectViewTextures()
local same, diffKey = sameCounts(countVisibleTextures(fsTextures), countVisibleTextures(winTextures))
H.check(same, "logical render texture descriptors identical windowed vs fullscreen (diff " .. tostring(diffKey) .. ")")
local winStats = Play._GetRenderStats()
H.eq(winStats.drawCalls, fsDrawCalls, "draw call count unchanged across fullscreen toggle")
env.command("/fpttouhou fullscreen on")
H.check(Play.IsFullscreen(), "fullscreen again while playing")
Play.Render()
H.check(sameCounts(countVisibleTextures(fsTextures), countVisibleTextures(collectViewTextures())),
	"logical render descriptors still identical after re-entering fullscreen")
-- pause + settings panel in fullscreen remain usable/occluded correctly
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "pause works in fullscreen")
H.check(Play._GetButtons().resume:IsShown(), "pause card shown in fullscreen")
assertInside(logicalRectToScreen(0, 0, 640, 480), layoutFs.content, 1e-6,
	"card overlay inside fullscreen content")
H.check(Play.OpenSettings(), "settings opens from pause in fullscreen")
H.eq(Play._GetPhase(), "paused", "settings pauses/keeps paused")
H.check(Play.IsSettingsOpen() and not Play._GetMainCardWidgets().title:IsShown(),
	"submenu occlusion preserved in fullscreen")
local panel2 = Play._GetSubmenuPanels().settings
H.check(panel2:IsShown(), "settings panel visible over pause in fullscreen")
assertInside(logicalRectToScreen(320 - 260, 240 - 240, 520, 480), layoutFs.content, 1e-6,
	"settings panel inside fullscreen content from pause")
Play.CloseSettings()
H.check(Play._GetButtons().resume:IsShown(), "pause card restored after settings in fullscreen")
Play.Resume()
H.eq(Play._GetPhase(), "playing", "resume works in fullscreen")
H.check(not Play._GetOverlayBackdrop().parent:IsShown(), "card overlay hidden while playing fullscreen")
local closeBtn = Play._GetButtons().closeFooter
closeBtn:Click()
H.check(not Play.IsShown(), "close works from fullscreen")
H.eq(Play._GetPhase(), "hidden", "closed phase")

-- --------------------------------------------- close/reopen + reload persist
H.eq(Settings.GetPlayFullscreen(), true, "fullscreen persisted after close")
H.check(Play.Open(), "reopen play window")
H.eq(Play._GetPhase(), "menu", "reopened at menu")
H.check(Play.IsFullscreen(), "opening with fullscreen on starts fullscreen")
H.eq(frame:GetWidth(), 1600, "reopened frame full width")
H.eq(frame:GetHeight(), 900, "reopened frame full height")
env.command("/fpttouhou fullscreen off")
H.check(not Play.IsFullscreen(), "toggle off after reopen restores windowed")
env.command("/fpttouhou fullscreen on")
Play.Close()
env.command("/fpttouhou fullscreen off")
assertSameGeometry(beforeWin, snapshotGeometry(), "toggle off while hidden restores windowed geometry")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "final DB plain")

-- fresh boot with persisted fullscreen on starts fullscreen
local envFs = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = { play = { playFullscreen = true } } })
local PlayFs = envFs.T.Play
H.eq(envFs.T.Settings.GetPlayFullscreen(), true, "reload restores fullscreen on")
H.check(PlayFs.IsShown() and PlayFs._GetPhase() == "menu", "reload auto-opens menu")
H.check(PlayFs.IsFullscreen(), "reload opens window fullscreen")
local fframe = PlayFs._GetFrame()
H.eq(fframe:GetWidth(), 1600, "reload fullscreen frame width")
H.eq(fframe:GetHeight(), 900, "reload fullscreen frame height")
local stFs = PlayFs._GetLayoutState()
H.eq(stFs.fullscreen, true, "reload layout state fullscreen")
assertInside(stFs.content, stFs.frame, 1e-6, "reload content inside UIParent")
envFs.command("/fpttouhou fullscreen off")
H.eq(envFs.T.Settings.GetPlayFullscreen(), false, "reload instance toggles off")
H.check(not PlayFs.IsFullscreen(), "reload instance windowed after off")
H.near(fframe:GetScale(), 1.5, 0.001, "reload windowed scale restored")
H.eq(fframe:GetWidth(), 656, "reload windowed width")

-- corrupt value sanitized to default off
local envBad = H.boot({ dataPack = true, seed = { play = { playFullscreen = "yes" } } })
H.eq(envBad.T.Settings.GetPlayFullscreen(), false, "corrupt playFullscreen sanitized off")
H.check(not envBad.T.Play.IsFullscreen(), "sanitized default stays windowed")
H.eq(rawget(_G, "FlightpathTouhouDB").play.playFullscreen, false, "sanitized persisted false")

print("ALL OK: play_fullscreen")
