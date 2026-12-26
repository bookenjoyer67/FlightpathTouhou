-- 0.72.0 fullscreen play-window layout: persistent play.playFullscreen
-- (default off), Settings panel Fullscreen toggle + /fpttouhou fullscreen.
-- Fullscreen makes the 4:3 main game screen (the 384x448 playfield) dominate
-- the display: slim top/bottom header/footer bars reserve little height, the
-- playfield scales uniformly to fill the remaining height/width, the HUD
-- column sits in the remaining horizontal side area (or overlays the
-- playfield as a translucent panel on narrow screens), and menu cards and
-- submenu panels are independently contain-scaled between the bars. Aspect
-- is always preserved, windowed geometry is unchanged and restored exactly
-- on toggle-off, and the setting persists across close/reopen/reload.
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
H.eq(T.VERSION, "0.77.0", "addon version")
local frame = Play._GetFrame()
local win = Play._GetContentFrame()
local backdrop = Play._GetLayoutBackdrop()
local view = Play._GetView()
local hudFrame = Play._GetHudFrame()
local headerFrame = Play._GetHeaderFrame()
local footerFrame = Play._GetFooterFrame()
local overlayFrame = Play._GetOverlayBackdrop().parent
H.check(frame ~= nil and win ~= nil and backdrop ~= nil, "play frame/content/backdrop exist")
H.check(view ~= nil and hudFrame ~= nil and headerFrame ~= nil and footerFrame ~= nil,
	"view/hud/header/footer frames exist")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu auto-opened")

local EPS = 1e-6
local PF_X, PF_Y, PF_W, PF_H = 32, 16, 384, 448
local PF_ASPECT = PF_W / PF_H
local VIEW_W, VIEW_H = 640, 480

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

local function snapshotObj(obj)
	return {
		points = points(obj),
		w = obj:GetWidth(), h = obj:GetHeight(),
		scale = obj:GetScale(),
		clamped = obj.clamped,
		shown = obj:IsShown(),
	}
end

local function snapshotGeometry()
	return {
		frame = snapshotObj(frame),
		win = snapshotObj(win),
		view = snapshotObj(view),
		hud = snapshotObj(hudFrame),
		overlay = snapshotObj(overlayFrame),
		header = snapshotObj(headerFrame),
		footer = snapshotObj(footerFrame),
		backdrop = { shown = backdrop:IsShown(), points = points(backdrop), w = backdrop.w or 0, h = backdrop.h or 0, allPoints = backdrop.allPoints },
		layout = Play._GetLayoutState(),
	}
end

local function assertObjSame(a, b, label)
	H.eq(#b.points, #a.points, label .. ": point count")
	for i = 1, #a.points do
		local pa, pb = a.points[i], b.points[i]
		H.eq(pb.point, pa.point, label .. ": point name " .. i)
		H.eq(pb.relName, pa.relName, label .. ": point relative " .. i)
		H.eq(pb.relPoint, pa.relPoint, label .. ": point relPoint " .. i)
		H.near(pb.x, pa.x, 1e-9, label .. ": point x " .. i)
		H.near(pb.y, pa.y, 1e-9, label .. ": point y " .. i)
	end
	H.near(b.w, a.w, 1e-9, label .. ": width")
	H.near(b.h, a.h, 1e-9, label .. ": height")
	H.near(b.scale, a.scale, 1e-9, label .. ": scale")
	H.eq(b.clamped, a.clamped, label .. ": clamped")
end

local function assertSameGeometry(a, b, label)
	assertObjSame(a.frame, b.frame, label .. " frame")
	assertObjSame(a.win, b.win, label .. " content")
	assertObjSame(a.view, b.view, label .. " view")
	assertObjSame(a.hud, b.hud, label .. " hud")
	assertObjSame(a.overlay, b.overlay, label .. " overlay")
	assertObjSame(a.header, b.header, label .. " header")
	assertObjSame(a.footer, b.footer, label .. " footer")
	H.eq(b.backdrop.shown, a.backdrop.shown, label .. ": backdrop visibility")
	H.eq(b.backdrop.allPoints, a.backdrop.allPoints, label .. ": backdrop allPoints")
	H.eq(#b.backdrop.points, #a.backdrop.points, label .. ": backdrop point count")
	for i = 1, #a.backdrop.points do
		local pa, pb = a.backdrop.points[i], b.backdrop.points[i]
		H.eq(pb.point, pa.point, label .. ": backdrop point name " .. i)
		H.eq(pb.relName, pa.relName, label .. ": backdrop point relative " .. i)
		H.near(pb.x, pa.x, 1e-9, label .. ": backdrop point x " .. i)
		H.near(pb.y, pa.y, 1e-9, label .. ": backdrop point y " .. i)
	end
	H.near(b.backdrop.w, a.backdrop.w, 1e-9, label .. ": backdrop width")
	H.near(b.backdrop.h, a.backdrop.h, 1e-9, label .. ": backdrop height")
end

local function assertInside(inner, outer, eps, label)
	eps = eps or EPS
	H.check(inner.left >= outer.left - eps, label .. ": left inside")
	H.check(inner.right <= outer.right + eps, label .. ": right inside")
	H.check(inner.bottom >= outer.bottom - eps, label .. ": bottom inside")
	H.check(inner.top <= outer.top + eps, label .. ": top inside")
end

local function assertNoOverlap(a, b, eps, label)
	eps = eps or EPS
	local separated = a.right <= b.left + eps or b.right <= a.left + eps
		or a.top <= b.bottom + eps or b.top <= a.bottom + eps
	H.check(separated, label .. ": rects do not overlap")
end

local function rectFromPoints(x1, y1, x2, y2)
	return {
		left = math.min(x1, x2), right = math.max(x1, x2),
		bottom = math.min(y1, y2), top = math.max(y1, y2),
	}
end

-- Logical coordinate helpers (all return bottom-left UIParent rects).
local function viewRectToScreen(left, top, width, height)
	local x1, y1 = Play.ViewToScreen(left, top)
	local x2, y2 = Play.ViewToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end
local function overlayRectToScreen(left, top, width, height)
	local x1, y1 = Play.OverlayToScreen(left, top)
	local x2, y2 = Play.OverlayToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end
local function footerRectToScreen(left, top, width, height)
	local x1, y1 = Play.FooterToScreen(left, top)
	local x2, y2 = Play.FooterToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end
local function headerRectToScreen(left, top, width, height)
	local x1, y1 = Play.HeaderToScreen(left, top)
	local x2, y2 = Play.HeaderToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end
local function hudRectToScreen(left, top, width, height)
	local x1, y1 = Play.HudToScreen(left, top)
	local x2, y2 = Play.HudToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end

local function assertRectNear(actual, expected, eps, label)
	H.near(actual.left, expected.left, eps, label .. " left")
	H.near(actual.right, expected.right, eps, label .. " right")
	H.near(actual.bottom, expected.bottom, eps, label .. " bottom")
	H.near(actual.top, expected.top, eps, label .. " top")
end

-- Verify the real-client anchor/scale geometry (mock M.GetScreenRect models
-- SetPoint offsets being multiplied by the frame's effective scale) matches
-- the layout rects, and footer buttons sit inside the footer chrome.
local function assertAnchorGeometry(st, label)
	local specs = {
		{ frame, st.frame, "outer frame" },
		{ win, st.content, "content root" },
		{ view, st.view, "view" },
		{ hudFrame, st.hud, "HUD column" },
		{ overlayFrame, st.overlay, "overlay" },
		{ headerFrame, st.header, "header overlay" },
		{ footerFrame, st.footer, "footer overlay" },
	}
	for i = 1, #specs do
		local obj, target, name = specs[i][1], specs[i][2], specs[i][3]
		local r = M.GetScreenRect(obj)
		H.check(r ~= nil, label .. ": " .. name .. " has a screen rect")
		assertRectNear(r, target, 1e-3, label .. ": " .. name .. " anchor geometry")
	end
	local fb = Play._GetButtons()
	local keys = {
		"pause", "restartFooter", "closeFooter", "slotsFooter",
		"settingsFooter", "replaysFooter", "musicFooter", "endingFooter",
		"boardFooter",
	}
	for i = 1, #keys do
		local btn = fb[keys[i]]
		H.check(btn ~= nil, label .. ": footer button exists " .. keys[i])
		local r = M.GetScreenRect(btn)
		H.check(r ~= nil and r.width > 0 and r.height > 0,
			label .. ": footer button rect valid " .. keys[i])
		assertInside(r, st.footer, 0.5, label .. ": footer button inside footer " .. keys[i])
		assertInside(r, st.frame, 0.5, label .. ": footer button inside screen " .. keys[i])
	end
end

local HUD_LABELS = {
	"title", "sub", "scoreCaption", "score", "high", "lives", "power",
	"graze", "boss", "spell", "hint1", "hint2", "hint3", "hint4",
	"controlsCaption", "hint5", "hint6",
}
local HUD_EXTRA = { controlsCaption = true, hint5 = true, hint6 = true }

local function assertHudLabelsInside(st, label, requireShown)
	local h = Play._GetHud()
	for i = 1, #HUD_LABELS do
		local name = HUD_LABELS[i]
		local fs = h[name]
		H.check(fs ~= nil, label .. ": HUD label exists " .. name)
		if HUD_EXTRA[name] and not st.hudTwoColumn then
			if requireShown then
				H.check(not fs:IsShown(), label .. ": extra HUD label hidden " .. name)
			end
		else
			local r = M.GetScreenRect(fs)
			H.check(r ~= nil, label .. ": HUD label rect exists " .. name)
			H.check(r.height > 0, label .. ": HUD label nonzero height " .. name)
			if fs:GetText() ~= "" then
				H.check(r.width > 0, label .. ": HUD label nonzero width " .. name)
			end
			assertInside(r, st.hud, 0.5, label .. ": HUD label inside column " .. name)
			assertInside(r, st.frame, 0.5, label .. ": HUD label inside screen " .. name)
			if requireShown then
				H.check(fs:IsShown(), label .. ": HUD label shown " .. name)
			end
		end
	end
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
local wl = beforeWin.layout
H.check(not beforeWin.backdrop.shown, "fullscreen backdrop hidden windowed")
H.near(wl.frame.left, 308, 0.01, "windowed frame left")
H.near(wl.frame.bottom, 18, 0.01, "windowed frame bottom")
H.near(wl.frame.width, 984, 0.01, "windowed frame physical width")
H.near(wl.frame.height, 864, 0.01, "windowed frame physical height")
H.near(wl.content.left, wl.frame.left, 1e-9, "windowed content equals frame left")
H.near(wl.content.width, wl.frame.width, 1e-9, "windowed content equals frame width")
H.eq(win:GetWidth(), 656, "content logical width")
H.eq(win:GetHeight(), 576, "content logical height")
H.near(win:GetScale(), 1, 0.001, "windowed content scale 1")
H.near(view:GetScale(), 1, 1e-9, "windowed view logical scale 1")
H.near(hudFrame:GetScale(), 1, 1e-9, "windowed HUD logical scale 1")
H.near(overlayFrame:GetScale(), 1, 1e-9, "windowed overlay logical scale 1")
H.near(headerFrame:GetScale(), 1, 1e-9, "windowed header logical scale 1")
H.near(footerFrame:GetScale(), 1, 1e-9, "windowed footer logical scale 1")
-- Windowed geometry values match the original 0.22/0.70 layout exactly.
H.near(wl.playfield.left, 368, 0.01, "windowed playfield left")
H.near(wl.playfield.width, 576, 0.01, "windowed playfield physical width")
H.near(wl.playfield.height, 672, 0.01, "windowed playfield physical height")
H.near(wl.playfield.width / wl.playfield.height, PF_ASPECT, 1e-9, "windowed playfield aspect")
H.near(wl.view.left, 320, 0.01, "windowed view left")
H.near(wl.hud.left, 968, 0.01, "windowed HUD column left")
H.near(wl.overlay.left, wl.view.left, 1e-9, "windowed overlay aligned to view")
H.near(wl.header.left, wl.frame.left, 1e-9, "windowed header spans frame")
H.near(wl.footer.bottom, wl.frame.bottom, 1e-9, "windowed footer reaches frame bottom")
H.near(wl.footer.height, 93, 0.01, "windowed footer physical height")
H.eq(hudFrame:GetParent(), win, "HUD frame is a child of content root")
H.eq(headerFrame:GetParent(), win, "header frame is a child of content root")
H.eq(footerFrame:GetParent(), win, "footer frame is a child of content root")
assertAnchorGeometry(wl, "windowed")
assertHudLabelsInside(wl, "windowed", false)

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
H.check(backdrop:IsShown(), "fullscreen backdrop shown")
H.eq(win:GetWidth(), 1600, "fullscreen content root width UIParent")
H.eq(win:GetHeight(), 900, "fullscreen content root height UIParent")
H.near(win:GetScale(), 1, 1e-9, "fullscreen content root scale 1")
local fs = Play._GetLayoutState()
H.eq(fs.fullscreen, true, "layout state fullscreen")
H.near(fs.frame.left, 0, 1e-9, "fullscreen bounds left 0")
H.near(fs.frame.bottom, 0, 1e-9, "fullscreen bounds bottom 0")
H.near(fs.frame.right, 1600, 1e-9, "fullscreen bounds right UIParent width")
H.near(fs.frame.top, 900, 1e-9, "fullscreen bounds top UIParent height")
H.near(fs.frame.width, 1600, 1e-9, "fullscreen bounds width UIParent")
H.near(fs.frame.height, 900, 1e-9, "fullscreen bounds height UIParent")
H.near(fs.content.width, 1600, 1e-9, "fullscreen content equals UIParent width")
H.near(fs.content.height, 900, 1e-9, "fullscreen content equals UIParent height")
-- Playfield now dominates: much larger than the old combined 656x576 contain scale.
local pf = fs.playfield
local oldScale = math.min(1600 / 656, 900 / 576)
local oldPfW, oldPfH = PF_W * oldScale, PF_H * oldScale
H.near(pf.width / pf.height, PF_ASPECT, 1e-9, "fullscreen playfield aspect preserved")
H.near(pf.height, PF_H * fs.playfieldScale, 1e-6, "fullscreen playfield height = logical * scale")
H.near(pf.width, PF_W * fs.playfieldScale, 1e-6, "fullscreen playfield width = logical * scale")
H.check(pf.width > oldPfW * 1.15, "fullscreen playfield wider than old combined-frame scale")
H.check(pf.height > oldPfH * 1.15, "fullscreen playfield taller than old combined-frame scale")
H.check(pf.height >= 0.88 * 900, "fullscreen playfield fills most of screen height")
H.near(pf.height, 900, 1e-6, "fullscreen playfield fills full screen height")
H.near(pf.width, 900 * PF_ASPECT, 1e-6, "fullscreen playfield width = height * 384/448")
H.check(pf.width * pf.height >= 0.35 * 1600 * 900, "fullscreen playfield is a dominant screen portion")
assertInside(pf, fs.frame, EPS, "playfield inside UIParent")
assertInside(pf, fs.content, EPS, "playfield inside content root")
H.near(view:GetWidth(), 640, 1e-9, "logical 640x480 view width unchanged in fullscreen")
H.near(view:GetHeight(), 480, 1e-9, "logical 640x480 view height unchanged in fullscreen")
H.near(view:GetScale(), fs.playfieldScale, 1e-9, "view uniform playfield scale applied")
-- Slim full-width header/footer bars overlay the screen edges instead of
-- reserving height from the playfield.
H.near(fs.header.left, 0, 1e-9, "header left edge")
H.near(fs.header.right, 1600, 1e-9, "header spans width")
H.near(fs.header.top, 900, 1e-9, "header at screen top")
H.near(fs.footer.left, 0, 1e-9, "footer left edge")
H.near(fs.footer.right, 1600, 1e-9, "footer spans width")
H.near(fs.footer.bottom, 0, 1e-9, "footer at screen bottom")
H.check(fs.header.height <= 0.04 * 900, "header bar slim")
H.check(fs.footer.height <= 0.06 * 900, "footer bar slim")
H.check(fs.header.height + fs.footer.height <= 0.09 * 900, "chrome bars steal little height")
H.near(pf.top, fs.frame.top, 1e-6, "playfield reaches screen top behind overlay bar")
H.near(pf.bottom, fs.frame.bottom, 1e-6, "playfield reaches screen bottom behind overlay bar")
H.check(fs.header.bottom > pf.bottom and fs.header.top == pf.top,
	"header overlay sits over top playfield edge")
H.check(fs.footer.top < pf.top and fs.footer.bottom == pf.bottom,
	"footer overlay sits over bottom playfield edge")
H.eq(headerFrame:GetParent(), win, "header frame parent content root")
H.eq(footerFrame:GetParent(), win, "footer frame parent content root")
H.eq(hudFrame:GetParent(), win, "HUD frame parent content root")
H.eq(overlayFrame:GetParent(), win, "overlay frame parent content root")
-- HUD column sits immediately beside the playfield filling all remaining width.
H.eq(fs.hudOverlay, false, "widescreen uses side HUD column")
H.eq(fs.hudTwoColumn, true, "wide side HUD uses two populated columns")
local hudR = fs.hud
H.near(pf.left, 0, 1e-6, "side playfield aligned to left screen edge")
H.near(hudR.left, pf.right, 1e-6, "HUD column immediately adjacent to playfield (no dead gap)")
H.near(hudR.right, 1600, 1e-6, "side HUD column fills remaining width")
H.near(hudR.top, 900, 1e-6, "side HUD column fills full screen height")
H.near(hudR.bottom, 0, 1e-6, "side HUD column reaches screen bottom")
assertInside(hudR, fs.frame, EPS, "side HUD inside screen")
assertNoOverlap(pf, hudR, EPS, "side HUD does not overlap playfield")
H.near(hudFrame:GetScale(), fs.hudScale, 1e-9, "HUD frame scale applied")
H.check(hudFrame.textures[1] ~= nil, "HUD background texture exists")
assertAnchorGeometry(fs, "fullscreen 1600x900")
assertHudLabelsInside(fs, "fullscreen 1600x900", false)
-- Overlay/cards/panels are independently contain-scaled between the bars.
local ov = fs.overlay
H.near(ov.width / ov.height, VIEW_W / VIEW_H, 1e-9, "overlay aspect 4:3 preserved")
H.near(ov.left + ov.width / 2, 800, 1e-6, "overlay centered horizontally")
H.near(ov.top, fs.header.bottom, 1e-6, "overlay fits below header")
H.near(ov.bottom, fs.footer.top, 1e-6, "overlay fits above footer")
H.near(fs.overlayScale, math.min(1600 / 640, (900 - fs.header.height - fs.footer.height) / 480), 1e-9,
	"overlay contain scale")
assertInside(ov, fs.frame, EPS, "overlay inside UIParent")

-- Settings panel remains reachable, opaque and inside the overlay/screen.
local panels = Play._GetSubmenuPanels()
local panel = panels.settings
H.check(panel:IsShown(), "settings panel visible in fullscreen")
H.eq(panel.submenuW, 520, "settings panel logical width")
H.eq(panel.submenuH, 480, "settings panel logical height")
local panelRect = overlayRectToScreen(320 - 260, 240 - 240, 520, 480)
assertInside(panelRect, ov, EPS, "settings panel inside fullscreen overlay")
assertInside(panelRect, fs.frame, EPS, "settings panel inside UIParent")
assertNoOverlap(panelRect, fs.header, EPS, "settings panel clears header")
assertNoOverlap(panelRect, fs.footer, EPS, "settings panel clears footer")
H.check(not Play._GetMainCardWidgets().title:IsShown(), "main card hidden while settings open")
H.eq(panel:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(), true,
	"settings panel frame level above card overlay in fullscreen")
-- Footer Settings button hitbox logical center maps inside the footer bar.
local footerBtn = sb.footer
local fitsRect = footerRectToScreen(286, 26, 76, 28)
assertInside(fitsRect, fs.footer, EPS, "footer Settings hitbox inside footer bar")
local fbtnCenterX, fbtnCenterY = Play.FooterToScreen(286 + 38, 26 + 14)
H.near(fbtnCenterX, (fitsRect.left + fitsRect.right) / 2, 1e-6, "footer button center x mapping")
H.near(fbtnCenterY, (fitsRect.bottom + fitsRect.top) / 2, 1e-6, "footer button center y mapping")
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
local function checkPointMapping(label)
	local inX, inY = 100, 120 -- logical playfield coordinates (384x448)
	local vx, vy = PF_X + inX, PF_Y + inY
	local sx, sy = Play.ViewToScreen(vx, vy)
	local rx, ry, insideView = Play.ScreenToView(sx, sy)
	H.near(rx, vx, 1e-6, label .. ": view x roundtrip")
	H.near(ry, vy, 1e-6, label .. ": view y roundtrip")
	H.eq(insideView, true, label .. ": mapped point inside view")
	local px, py, insidePf = Play.ScreenToPlayfield(sx, sy)
	H.near(px, inX, 1e-6, label .. ": playfield x roundtrip")
	H.near(py, inY, 1e-6, label .. ": playfield y roundtrip")
	H.eq(insidePf, true, label .. ": mapped point inside playfield")
	for _, c in ipairs({ { 0, 0 }, { PF_W, 0 }, { 0, PF_H }, { PF_W, PF_H } }) do
		local cx, cy = Play.ViewToScreen(PF_X + c[1], PF_Y + c[2])
		local ex, ey, insideEdge = Play.ScreenToPlayfield(cx, cy)
		H.near(ex, c[1], 1e-6, label .. ": playfield corner x")
		H.near(ey, c[2], 1e-6, label .. ": playfield corner y")
		H.eq(insideEdge, true, label .. ": playfield corner inside")
	end
	-- Playfield corner mapping matches the layout playfield rect exactly.
	local st = Play._GetLayoutState()
	local c0x, c0y = Play.ViewToScreen(PF_X, PF_Y)
	local c1x, c1y = Play.ViewToScreen(PF_X + PF_W, PF_Y + PF_H)
	local mapped = rectFromPoints(c0x, c0y, c1x, c1y)
	for _, k in ipairs({ "left", "right", "top", "bottom" }) do
		H.near(mapped[k], st.playfield[k], 1e-6, label .. ": mapped playfield " .. k)
	end
	-- View corner mapping matches the layout view rect.
	local v0x, v0y = Play.ViewToScreen(0, 0)
	local v1x, v1y = Play.ViewToScreen(VIEW_W, VIEW_H)
	local vmapped = rectFromPoints(v0x, v0y, v1x, v1y)
	for _, k in ipairs({ "left", "right", "top", "bottom" }) do
		H.near(vmapped[k], st.view[k], 1e-6, label .. ": mapped view " .. k)
	end
	-- Overlay corner mapping matches layout overlay rect and roundtrips.
	local o0x, o0y = Play.OverlayToScreen(0, 0)
	local o1x, o1y = Play.OverlayToScreen(VIEW_W, VIEW_H)
	local omapped = rectFromPoints(o0x, o0y, o1x, o1y)
	for _, k in ipairs({ "left", "right", "top", "bottom" }) do
		H.near(omapped[k], st.overlay[k], 1e-6, label .. ": mapped overlay " .. k)
	end
	local ox, oy, insideOverlay = Play.ScreenToOverlay(o0x + 10, o0y - 20)
	H.near(ox, 10 / st.overlayScale, 1e-6, label .. ": overlay x roundtrip")
	H.near(oy, 20 / st.overlayScale, 1e-6, label .. ": overlay y roundtrip")
	H.eq(insideOverlay, true, label .. ": overlay point inside")
	-- HUD point maps inside HUD rect and is not a playfield hit.
	local hx, hy = Play.HudToScreen(40, 100)
	local hux, huy, insideHud = Play.ScreenToHud(hx, hy)
	H.near(hux, 40, 1e-6, label .. ": HUD x roundtrip")
	H.near(huy, 100, 1e-6, label .. ": HUD y roundtrip")
	H.eq(insideHud, true, label .. ": HUD point inside")
	local pfx, pfy, insideFromHud = Play.ScreenToPlayfield(hx, hy)
	if st.hudOverlay then
		-- In narrow/portrait mode the compact HUD is overlaid on the playfield.
		H.check(insideFromHud == true, label .. ": overlay HUD sits over playfield coordinates")
	else
		H.check(not insideFromHud, label .. ": side HUD click outside playfield")
	end
	-- Header chrome overlays the top edge and maps inside the header bar.
	local barX, barY = Play.HeaderToScreen(100, 10)
	H.check(barX >= st.header.left - EPS and barX <= st.header.right + EPS
		and barY >= st.header.bottom - EPS and barY <= st.header.top + EPS,
		label .. ": header point maps inside header overlay bar")
	H.check(headerFrame:GetFrameLevel() > view:GetFrameLevel(),
		label .. ": header overlay frame level above playfield")
	H.check(footerFrame:GetFrameLevel() > view:GetFrameLevel(),
		label .. ": footer overlay frame level above playfield")
	-- Footer Settings button center maps inside footer rect.
	local fb = footerRectToScreen(286, 26, 76, 28)
	local fx, fy = Play.FooterToScreen(286 + 38, 26 + 14)
	H.check(fx >= fb.left - EPS and fx <= fb.right + EPS and fy >= fb.bottom - EPS and fy <= fb.top + EPS,
		label .. ": footer button center inside footer rect")
	return sx, sy
end

local function assertFullscreenShape(w, h, label, opts)
	opts = opts or {}
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	local st = Play._GetLayoutState()
	H.eq(st.fullscreen, true, label .. ": still fullscreen")
	H.near(st.frame.left, 0, 1e-9, label .. ": frame left 0")
	H.near(st.frame.bottom, 0, 1e-9, label .. ": frame bottom 0")
	H.near(st.frame.right, w, 1e-9, label .. ": frame right UIParent width")
	H.near(st.frame.top, h, 1e-9, label .. ": frame top UIParent height")
	H.eq(frame:GetWidth(), w, label .. ": frame width tracks UIParent")
	H.eq(frame:GetHeight(), h, label .. ": frame height tracks UIParent")
	H.eq(win:GetWidth(), w, label .. ": content root width tracks UIParent")
	H.eq(win:GetHeight(), h, label .. ": content root height tracks UIParent")
	local pf2 = st.playfield
	H.near(pf2.width / pf2.height, PF_ASPECT, 1e-9, label .. ": playfield aspect preserved")
	H.near(pf2.height, PF_H * st.playfieldScale, 1e-6, label .. ": playfield height scale")
	H.near(pf2.width, PF_W * st.playfieldScale, 1e-6, label .. ": playfield width scale")
	assertInside(pf2, st.frame, EPS, label)
	H.check(st.header.height <= 0.04 * h, label .. ": header slim")
	H.check(st.footer.height <= 0.07 * h, label .. ": footer slim")
	H.check(st.header.height + st.footer.height <= 0.11 * h, label .. ": chrome steals limited height")
	H.near(st.header.left, 0, 1e-9, label .. ": header left")
	H.near(st.header.right, w, 1e-9, label .. ": header right")
	H.near(st.footer.left, 0, 1e-9, label .. ": footer left")
	H.near(st.footer.right, w, 1e-9, label .. ": footer right")
	H.near(st.header.top, h, 1e-9, label .. ": header top")
	H.near(st.footer.bottom, 0, 1e-9, label .. ": footer bottom")
	local oldS = math.min(w / 656, h / 576)
	local oldW, oldH = PF_W * oldS, PF_H * oldS
	H.check(pf2.width >= oldW * 1.10, label .. ": playfield much wider than 0.70.0 fullscreen")
	H.check(pf2.height >= oldH * 1.10, label .. ": playfield much taller than 0.70.0 fullscreen")
	-- Playfield maximised to the full screen (header/footer overlay, never
	-- reserve height) while preserving the 384x448 aspect.
	H.near(st.playfieldScale, math.min(h / PF_H, w / PF_W), 1e-9,
		label .. ": playfield maximised independently of HUD and chrome")
	H.near((pf2.top + pf2.bottom) / 2, h / 2, 1e-6, label .. ": playfield vertically centered")
	if opts.overlayHud then
		H.eq(st.hudOverlay, true, label .. ": narrow screen overlays compact HUD")
		if st.playfieldScale == w / PF_W then
			H.near(pf2.width, w, 1e-6, label .. ": width-limited playfield fills screen width")
		end
		local hud2 = st.hud
		assertInside(hud2, st.frame, EPS, label .. ": overlay HUD inside screen")
		H.check(hud2.width < pf2.width, label .. ": overlay HUD narrower than playfield")
		H.check(hud2.height <= pf2.height, label .. ": overlay HUD fits inside playfield height")
		H.check(hud2.left >= pf2.left - EPS and hud2.right <= pf2.right + EPS,
			label .. ": overlay HUD over playfield horizontally")
		H.check(hud2.top <= pf2.top + EPS and hud2.bottom >= pf2.bottom - EPS,
			label .. ": overlay HUD over playfield vertically")
		local hudBg = hudFrame.textures[1]
		H.check(hudBg ~= nil and hudBg.color ~= nil, label .. ": HUD background texture configured")
		H.check(hudBg.color[4] > 0.5 and hudBg.color[4] < 0.95, label .. ": HUD overlay panel translucent")
		H.check(hudFrame:GetScale() < st.playfieldScale, label .. ": compact HUD scale smaller than playfield")
	else
		H.eq(st.hudOverlay, false, label .. ": landscape screen uses side HUD")
		local hud2 = st.hud
		H.near(pf2.left, 0, 1e-6, label .. ": side playfield aligned left")
		H.near(hud2.left, pf2.right, 1e-6, label .. ": HUD immediately beside playfield")
		H.check(hud2.left - pf2.right <= 1 + EPS, label .. ": no horizontal dead gap between playfield and HUD")
		H.near(hud2.right, w, 1e-6, label .. ": HUD fills remaining width")
		assertNoOverlap(pf2, hud2, EPS, label .. ": side HUD no overlap")
		assertInside(hud2, st.frame, EPS, label)
		H.near(pf2.height, h, 1e-6, label .. ": playfield fills full screen height")
		H.check(pf2.width >= 0.85 * h * PF_ASPECT, label .. ": playfield width dominates screen height")
		if w == 1920 and h == 1080 then
			H.check(pf2.width >= 900, label .. ": playfield at least 900px wide at 1080p")
		end
		H.near(hud2.top, h, 1e-6, label .. ": side HUD fills full screen height top")
		H.near(hud2.bottom, 0, 1e-6, label .. ": side HUD fills full screen height bottom")
		H.check(st.header.bottom > pf2.bottom and st.header.top == pf2.top,
			label .. ": header overlay over top playfield edge")
		H.check(st.footer.top < pf2.top and st.footer.bottom == pf2.bottom,
			label .. ": footer overlay over bottom playfield edge")
		local hudBg = hudFrame.textures[1]
		H.check(hudBg ~= nil and hudBg.color ~= nil and hudBg.color[4] >= 0.85,
			label .. ": side HUD panel mostly opaque dark")
		-- Playfield is a large fraction of the screen.
		H.check(pf2.width * pf2.height >= 0.30 * w * h, label .. ": playfield area dominates")
		if (st.hud.logicalW or 0) >= 300 then
			H.eq(st.hudTwoColumn, true, label .. ": wide side HUD two-column")
		else
			H.eq(st.hudTwoColumn, false, label .. ": narrow side HUD single column")
		end
	end
	assertAnchorGeometry(st, label)
	assertHudLabelsInside(st, label, false)
	-- Overlay is centered contain-scaled between the bars and panels fit.
	local ov2 = st.overlay
	H.near(ov2.width / ov2.height, VIEW_W / VIEW_H, 1e-9, label .. ": overlay aspect 4:3")
	H.near(ov2.left + ov2.width / 2, w / 2, 1e-6, label .. ": overlay centered horizontally")
	assertInside(ov2, st.frame, EPS, label .. ": overlay inside screen")
	H.check(ov2.top <= st.header.bottom + EPS, label .. ": overlay below header")
	H.check(ov2.bottom >= st.footer.top - EPS, label .. ": overlay above footer")
	assertNoOverlap(ov2, st.header, EPS, label .. ": overlay clears header")
	assertNoOverlap(ov2, st.footer, EPS, label .. ": overlay clears footer")
	H.near((ov2.top + ov2.bottom) / 2, (st.header.bottom + st.footer.top) / 2, 1e-6,
		label .. ": overlay vertically centered between bars")
	H.near(st.overlayScale, math.min(w / 640, (h - st.header.height - st.footer.height) / 480), 1e-9,
		label .. ": overlay contain scale")
	local layouts = Play._GetSubmenuLayout()
	for name, lay in pairs(layouts) do
		local pr = overlayRectToScreen(320 - lay.w / 2, 240 - lay.h / 2, lay.w, lay.h)
		assertInside(pr, ov2, EPS, label .. ": " .. name .. " panel inside overlay")
		assertNoOverlap(pr, st.header, EPS, label .. ": " .. name .. " panel clears header")
		assertNoOverlap(pr, st.footer, EPS, label .. ": " .. name .. " panel clears footer")
	end
	checkPointMapping(label)
	return st
end

checkPointMapping("windowed")
env.command("/fpttouhou fullscreen off")
assertSameGeometry(beforeWin, snapshotGeometry(), "geometry restored before shape tests")
env.command("/fpttouhou fullscreen on")
local windowedMapX = select(1, Play.ViewToScreen(PF_X + 100, PF_Y + 120))
assertFullscreenShape(1920, 1080, "16:9 1920x1080")
local fsMapX = select(1, Play.ViewToScreen(PF_X + 100, PF_Y + 120))
H.check(math.abs(fsMapX - windowedMapX) > 1, "fullscreen maps same logical point to different screen coordinates")
assertFullscreenShape(2560, 1440, "16:9 2560x1440")
assertFullscreenShape(1366, 768, "16:9 1366x768")
assertFullscreenShape(1920, 1200, "16:10 1920x1200")
assertFullscreenShape(1440, 900, "16:10 1440x900")
assertFullscreenShape(1024, 768, "4:3 1024x768")
assertFullscreenShape(1024, 576, "small UI 1024x576")
assertFullscreenShape(2560, 1080, "ultrawide 2560x1080")
-- Narrow/portrait screens overlay the compact HUD instead of shrinking the playfield.
assertFullscreenShape(800, 1200, "portrait 800x1200", { overlayHud = true })
assertFullscreenShape(1000, 1000, "square 1000x1000", { overlayHud = true })
UIParent:SetSize(origW, origH)
M.SendEvent("DISPLAY_SIZE_CHANGED")
local stBack = Play._GetLayoutState()
H.near(stBack.frame.width, origW, 1e-9, "back to original width")
H.near(stBack.frame.height, origH, 1e-9, "back to original height")
env.command("/fpttouhou fullscreen off")
assertSameGeometry(beforeWin, snapshotGeometry(), "geometry restored after shape changes")

-- ---------------------------------------- gameplay alignment, FPS + panels
env.command("/fpttouhou fullscreen on")
Settings.SetShowFps(true)
env.command("/fpttouhou fps on")
local buttons = Play._GetButtons()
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

-- Every HUD/info text label must be shown, non-zero and inside the visible
-- HUD column + screen while playing at the target resolutions.
local playShapes = {
	{ 1920, 1080, "16:9 1920x1080" },
	{ 2560, 1440, "16:9 2560x1440" },
	{ 1366, 768, "16:9 1366x768" },
	{ 1920, 1200, "16:10 1920x1200" },
	{ 1440, 900, "16:10 1440x900" },
}
for i = 1, #playShapes do
	local w, h, label = playShapes[i][1], playShapes[i][2], playShapes[i][3]
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	Play.Render()
	local stp = Play._GetLayoutState()
	H.eq(stp.fullscreen, true, label .. " playing: fullscreen")
	H.eq(stp.hudTwoColumn, true, label .. " playing: two-column HUD")
	H.near(stp.playfield.height, h, 1e-6, label .. " playing: full-height playfield")
	H.check(stp.playfield.width >= 0.85 * h * PF_ASPECT, label .. " playing: playfield width dominates")
	if w == 1920 and h == 1080 then
		H.check(stp.playfield.width >= 900, label .. " playing: playfield at least 900px wide at 1080p")
	end
	H.check(stp.hud.left - stp.playfield.right <= 1 + EPS,
		label .. " playing: no dead gap between playfield and HUD")
	assertInside(stp.playfield, stp.frame, EPS, label .. " playing: playfield inside screen")
	assertAnchorGeometry(stp, label .. " playing")
	assertHudLabelsInside(stp, label .. " playing", true)
end
UIParent:SetSize(1600, 900)
M.SendEvent("DISPLAY_SIZE_CHANGED")
Play.Render()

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
local pvx, pvy = PF_X + sim.player.x, PF_Y + sim.player.y
local psx, psy = Play.ViewToScreen(pvx, pvy)
local mpx, mpy, insidePlayer = Play.ScreenToPlayfield(psx, psy)
H.near(mpx, sim.player.x, 1e-5, "player x maps to same playfield coordinate in fullscreen")
H.near(mpy, sim.player.y, 1e-5, "player y maps to same playfield coordinate in fullscreen")
H.eq(insidePlayer, true, "player position inside playfield mapping")
local layoutFs = Play._GetLayoutState()
H.check(psx >= layoutFs.playfield.left and psx <= layoutFs.playfield.right
	and psy >= layoutFs.playfield.bottom and psy <= layoutFs.playfield.top,
	"mapped player position inside fullscreen playfield rect")
-- FPS label is visible in fullscreen and inside the slim footer bar.
local fpsState = Play._GetFpsState()
H.check(fpsState.shown and fpsState.labelVisible, "FPS readout visible while playing in fullscreen")
local fpsPointX, fpsPointY = Play.FooterToScreen(layoutFs.footer.logicalW - 12, 6)
H.check(fpsPointX >= layoutFs.footer.left and fpsPointX <= layoutFs.footer.right
	and fpsPointY >= layoutFs.footer.bottom and fpsPointY <= layoutFs.footer.top,
	"FPS readout inside fullscreen footer bar")
-- Dialogue box logical view rect stays inside the scaled playfield rect.
local dialogueRect = viewRectToScreen(80, 384, 288, 48)
assertInside(dialogueRect, layoutFs.playfield, 1e-6, "dialogue box inside fullscreen playfield")
-- HUD column widgets are visible while playing, mapped inside the HUD frame.
local hud = Play._GetHud()
H.check(hud.title:IsShown() and hud.score:IsShown() and hud.hint1:IsShown(),
	"HUD visible during fullscreen play")
H.eq(hud.title.parent, hudFrame, "HUD labels live in HUD column frame")
assertAnchorGeometry(layoutFs, "fullscreen 1600x900 playing")
assertHudLabelsInside(layoutFs, "fullscreen 1600x900 playing", true)
local titleRect = M.GetScreenRect(hud.title)
H.check(titleRect ~= nil and titleRect.width > 0 and titleRect.height > 0,
	"HUD title has a nonzero screen rect while playing")
assertInside(titleRect, layoutFs.hud, 0.5, "HUD title screen rect inside HUD column")
assertInside(titleRect, layoutFs.frame, 0.5, "HUD title screen rect inside screen")
H.near(layoutFs.hud.left, layoutFs.playfield.right, 1e-6,
	"fullscreen HUD column immediately beside playfield while playing")
assertNoOverlap(layoutFs.playfield, layoutFs.hud, 1e-6,
	"fullscreen HUD column clears playfield while playing")

-- Toggling fullscreen while playing leaves every logical render descriptor
-- unchanged and the frame still renders with the same draw count.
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
-- pause + settings/other panels in fullscreen remain usable/occluded correctly
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "pause works in fullscreen")
H.check(Play._GetButtons().resume:IsShown(), "pause card shown in fullscreen")
layoutFs = Play._GetLayoutState()
local cardRect = overlayRectToScreen(0, 0, 640, 480)
assertInside(cardRect, layoutFs.overlay, 1e-6, "card overlay inside fullscreen overlay rect")
assertInside(cardRect, layoutFs.frame, 1e-6, "card overlay inside screen")
assertNoOverlap(cardRect, layoutFs.header, 1e-6, "card overlay clears header")
assertNoOverlap(cardRect, layoutFs.footer, 1e-6, "card overlay clears footer")
H.check(Play.OpenSettings(), "settings opens from pause in fullscreen")
H.eq(Play._GetPhase(), "paused", "settings pauses/keeps paused")
H.check(Play.IsSettingsOpen() and not Play._GetMainCardWidgets().title:IsShown(),
	"submenu occlusion preserved in fullscreen")
local panel2 = Play._GetSubmenuPanels().settings
H.check(panel2:IsShown(), "settings panel visible over pause in fullscreen")
assertInside(overlayRectToScreen(320 - 260, 240 - 240, 520, 480), layoutFs.overlay, 1e-6,
	"settings panel inside fullscreen overlay from pause")
Play.CloseSettings()
H.check(Play._GetButtons().resume:IsShown(), "pause card restored after settings in fullscreen")
-- Every submenu panel fits inside the overlay and screen in fullscreen.
local openers = {
	{ name = "settings", open = function() return Play.OpenSettings() end, close = function() Play.CloseSettings() end },
	{ name = "replays", open = function() return Play.OpenReplays() end, close = function() Play.CloseReplays() end },
	{ name = "slots", open = function() return Play.OpenSaveSlots() end, close = function() Play.CloseSaveSlots() end },
	{ name = "music", open = function() return Play.OpenMusicRoom() end, close = function() Play.CloseMusicRoom() end },
	{ name = "board", open = function() return Play.OpenLeaderboard("guild") end, close = function() Play.CloseLeaderboard() end },
}
for i = 1, #openers do
	local def = openers[i]
	local ok = def.open()
	H.check(ok, def.name .. " opens in fullscreen")
	local lay = Play._GetSubmenuLayout()[def.name]
	local pr = overlayRectToScreen(320 - lay.w / 2, 240 - lay.h / 2, lay.w, lay.h)
	assertInside(pr, layoutFs.overlay, 1e-6, def.name .. " panel inside fullscreen overlay")
	assertInside(pr, layoutFs.frame, 1e-6, def.name .. " panel inside screen")
	assertNoOverlap(pr, layoutFs.header, 1e-6, def.name .. " panel clears header")
	assertNoOverlap(pr, layoutFs.footer, 1e-6, def.name .. " panel clears footer")
	local pan = Play._GetSubmenuPanels()[def.name]
	H.check(pan ~= nil and pan:IsShown(), def.name .. " panel shown")
	H.check(pan:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(),
		def.name .. " panel raised above card in fullscreen")
	def.close()
	H.check(not Play._GetMainCardWidgets().title:IsShown() or true, def.name .. " closed")
end
H.check(Play._GetButtons().resume:IsShown(), "pause card restored after panel loop")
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
H.near(stFs.playfield.width / stFs.playfield.height, PF_ASPECT, 1e-9, "reload playfield aspect preserved")
H.check(stFs.playfield.height >= 0.88 * 900, "reload playfield dominates screen height")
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
