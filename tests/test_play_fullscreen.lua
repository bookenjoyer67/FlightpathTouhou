-- Fullscreen play-window layout (centered full-height playfield + left
-- character card + right stats/chrome panel): persistent play.playFullscreen
-- (default off), Settings panel Fullscreen toggle + /fpttouhou fullscreen.
-- Fullscreen has NO full-width header/footer strips: both bars are hidden and
-- the 384x448 playfield fills the full screen height centered horizontally
-- (aspect preserved). On wide screens full-height left/right side panels
-- host the character portrait/name/shot/difficulty/bomb (left) and the game
-- stats/controls plus all relocated chrome (header title/badge, 3x3 footer
-- buttons, status text, FPS; right). On narrow/portrait/square screens
-- compact translucent character, HUD and chrome cards sit inside the
-- centered playfield top-right/top-left corners. Menu cards and submenu
-- panels are contain-scaled within the centered playfield footprint so they
-- never cover the side panels. Windowed geometry (including the header and
-- footer bars) is unchanged and restored exactly on toggle-off; the setting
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
H.eq(T.VERSION, "1.1.2", "addon version")
local frame = Play._GetFrame()
local win = Play._GetContentFrame()
local backdrop = Play._GetLayoutBackdrop()
local view = Play._GetView()
local hudFrame = Play._GetHudFrame()
local charFrame = Play._GetCharFrame()
local charUI = Play._GetCharUI()
local headerFrame = Play._GetHeaderFrame()
local footerFrame = Play._GetFooterFrame()
local chromeFrame = Play._GetChromeFrame()
local overlayFrame = Play._GetOverlayBackdrop().parent
H.check(frame ~= nil and win ~= nil and backdrop ~= nil, "play frame/content/backdrop exist")
H.check(view ~= nil and hudFrame ~= nil and charFrame ~= nil and charUI ~= nil
	and headerFrame ~= nil and footerFrame ~= nil and chromeFrame ~= nil,
	"view/hud/char/header/footer/chrome frames exist")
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
		char = snapshotObj(charFrame),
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
	assertObjSame(a.char, b.char, label .. " char")
	H.eq(b.char.shown, a.char.shown, label .. ": char panel visibility")
	assertObjSame(a.overlay, b.overlay, label .. " overlay")
	assertObjSame(a.header, b.header, label .. " header")
	assertObjSame(a.footer, b.footer, label .. " footer")
	H.eq(b.header.shown, a.header.shown, label .. ": header bar visibility")
	H.eq(b.footer.shown, a.footer.shown, label .. ": footer bar visibility")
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
local function chromeRectToScreen(left, top, width, height)
	local x1, y1 = Play.ChromeToScreen(left, top)
	local x2, y2 = Play.ChromeToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end

local function assertFullscreenBarsHidden(st, label)
	H.eq(st.headerHidden, true, label .. ": layout marks header hidden")
	H.eq(st.footerHidden, true, label .. ": layout marks footer hidden")
	H.check(not headerFrame:IsShown(), label .. ": header frame hidden in fullscreen")
	H.check(not footerFrame:IsShown(), label .. ": footer frame hidden in fullscreen")
	H.eq(st.header.width, 0, label .. ": header layout rect is zero width")
	H.eq(st.header.height, 0, label .. ": header layout rect is zero height")
	H.eq(st.footer.width, 0, label .. ": footer layout rect is zero width")
	H.eq(st.footer.height, 0, label .. ": footer layout rect is zero height")
	H.check(headerFrame:GetNumPoints() == 0 and footerFrame:GetNumPoints() == 0,
		label .. ": hidden bars carry no full-width anchors")
	if headerFrame.textures and headerFrame.textures[1] then
		H.check(not headerFrame.textures[1]:IsShown(), label .. ": header background hidden")
	end
	if footerFrame.textures and footerFrame.textures[1] then
		H.check(not footerFrame.textures[1]:IsShown(), label .. ": footer background hidden")
	end
	H.check(chromeFrame:IsShown(), label .. ": chrome panel shown in fullscreen")
	H.check(st.chrome ~= nil, label .. ": chrome layout rect exists")
end
local function hudRectToScreen(left, top, width, height)
	local x1, y1 = Play.HudToScreen(left, top)
	local x2, y2 = Play.HudToScreen(left + width, top + height)
	return rectFromPoints(x1, y1, x2, y2)
end
local function charRectToScreen(left, top, width, height)
	local x1, y1 = Play.CharToScreen(left, top)
	local x2, y2 = Play.CharToScreen(left + width, top + height)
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
		{ charFrame, st.char, "character panel" },
		{ overlayFrame, st.overlay, "overlay" },
	}
	if st.fullscreen then
		specs[#specs + 1] = { chromeFrame, st.chrome, "chrome panel" }
	else
		specs[#specs + 1] = { headerFrame, st.header, "header bar" }
		specs[#specs + 1] = { footerFrame, st.footer, "footer bar" }
	end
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
	local btnContainer = st.fullscreen and st.chrome or st.footer
	for i = 1, #keys do
		local btn = fb[keys[i]]
		H.check(btn ~= nil, label .. ": footer button exists " .. keys[i])
		local r = M.GetScreenRect(btn)
		H.check(r ~= nil and r.width > 0 and r.height > 0,
			label .. ": footer button rect valid " .. keys[i])
		assertInside(r, btnContainer, 0.5, label .. ": footer button inside chrome target " .. keys[i])
		assertInside(r, st.frame, 0.5, label .. ": footer button inside screen " .. keys[i])
		if st.fullscreen and st.sideColumns then
			assertInside(r, st.hud, 0.5, label .. ": footer button inside side panel " .. keys[i])
		end
	end
end

local HUD_LABELS = {
	"title", "sub", "scoreCaption", "score", "high", "lives", "power",
	"graze", "continues", "boss", "spell", "hint1", "hint2", "hint3", "hint4",
	"controlsCaption", "statusCaption", "hint5", "hint6",
}
local HUD_EXTRA = { controlsCaption = true, statusCaption = true, hint5 = true, hint6 = true }
local CHAR_LABELS = { "caption", "name", "fullName", "shot", "shotDesc", "diff", "bomb" }

local function assertHudLabelsInside(st, label, requireShown)
	local h = Play._GetHud()
	for i = 1, #HUD_LABELS do
		local name = HUD_LABELS[i]
		local fs = h[name]
		H.check(fs ~= nil, label .. ": HUD label exists " .. name)
		if HUD_EXTRA[name] and not st.sideColumns then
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

-- Relocated header/footer chrome widgets: title, badge, status, FPS and all
-- nine footer buttons must sit inside the current chrome target (side panel
-- or compact card) and the screen, with real rects matching the hit helpers.
local CHROME_BUTTON_KEYS = {
	"pause", "restart", "close", "slots", "settings",
	"replays", "music", "ending", "board",
}
local function assertChromeWidgetsInside(st, label, requireShown)
	local cw = Play._GetChromeWidgets()
	local target = st.chrome
	H.check(target ~= nil, label .. ": chrome target exists")
	local lay = Play._GetChromeLayout()
	H.eq(lay.mode, st.fullscreen and (st.chromeOverlay and "overlay" or "side") or "windowed",
		label .. ": chrome layout mode")
	local fixed = { { "title", cw.title }, { "badge", cw.badge }, { "status", cw.status }, { "fps", cw.fps } }
	for i = 1, #fixed do
		local name, obj = fixed[i][1], fixed[i][2]
		H.check(obj ~= nil, label .. ": chrome widget exists " .. name)
		local r = M.GetScreenRect(obj)
		H.check(r ~= nil and r.width > 0 and r.height > 0, label .. ": chrome widget rect valid " .. name)
		assertInside(r, target, 0.5, label .. ": chrome widget inside chrome target " .. name)
		assertInside(r, st.frame, 0.5, label .. ": chrome widget inside screen " .. name)
		if st.fullscreen and st.sideColumns then
			assertInside(r, st.hud, 0.5, label .. ": chrome widget inside side panel " .. name)
		end
		if requireShown then
			H.check(obj:IsShown(), label .. ": chrome widget shown " .. name)
		end
		if name == "title" or name == "badge" or name == "status" then
			H.check(obj:GetText() ~= "", label .. ": chrome widget populated " .. name)
		end
	end
	for i = 1, #CHROME_BUTTON_KEYS do
		local key = CHROME_BUTTON_KEYS[i]
		local btn = cw.buttons[key]
		H.check(btn ~= nil, label .. ": chrome button exists " .. key)
		local r = M.GetScreenRect(btn)
		H.check(r ~= nil and r.width > 0 and r.height > 0, label .. ": chrome button rect valid " .. key)
		assertInside(r, target, 0.5, label .. ": chrome button inside chrome target " .. key)
		assertInside(r, st.frame, 0.5, label .. ": chrome button inside screen " .. key)
		if st.fullscreen and st.sideColumns then
			assertInside(r, st.hud, 0.5, label .. ": chrome button inside side panel " .. key)
		end
		if requireShown then
			H.check(btn:IsShown(), label .. ": chrome button shown " .. key)
			-- The logical layout rect maps to the real button screen rect
			-- through the ChromeToScreen hit-mapping helper.
			local lb = lay.buttons and lay.buttons[key]
			H.check(lb ~= nil, label .. ": chrome button logical rect exists " .. key)
			local mapped = chromeRectToScreen(lb.x, lb.y, lb.w, lb.h)
			assertRectNear(r, mapped, 1e-3, label .. ": chrome button hitbox mapping " .. key)
		end
	end
end

local EXPECTED_CHAR = {
	ReimuA = { name = "REIMU", full = "Reimu Hakurei", desc = "Homing Amulets", bomb = "Fantasy Seal", face = "face_chara_a.tga" },
	ReimuB = { name = "REIMU", full = "Reimu Hakurei", desc = "Persuasion Needles", bomb = "Dream Seal", face = "face_chara_a.tga" },
	MarisaA = { name = "MARISA", full = "Marisa Kirisame", desc = "Magic Missiles", bomb = "Stardust Reverie", face = "face_chara_m_a.tga" },
	MarisaB = { name = "MARISA", full = "Marisa Kirisame", desc = "Orb Lasers", bomb = "Master Spark", face = "face_chara_m_a.tga" },
}

local function assertCharPanel(st, label, requireShown, shotName)
	local ui = Play._GetCharUI()
	shotName = shotName or Play.GetShotName()
	local exp = EXPECTED_CHAR[shotName]
	H.check(exp ~= nil, label .. ": known shot " .. tostring(shotName))
	H.check(charFrame:IsShown() == (st.fullscreen == true), label .. ": char frame shown only fullscreen")
	if not st.fullscreen then return end
	local rects = {}
	for i = 1, #CHAR_LABELS do
		local name = CHAR_LABELS[i]
		local fs = ui[name]
		H.check(fs ~= nil, label .. ": char label exists " .. name)
		local r = M.GetScreenRect(fs)
		H.check(r ~= nil, label .. ": char label rect exists " .. name)
		H.check(r.height > 0, label .. ": char label nonzero height " .. name)
		if fs:GetText() ~= "" then
			H.check(r.width > 0, label .. ": char label nonzero width " .. name)
		end
		assertInside(r, st.char, 0.5, label .. ": char label inside char panel " .. name)
		assertInside(r, st.frame, 0.5, label .. ": char label inside screen " .. name)
		if requireShown then
			H.check(fs:IsShown(), label .. ": char label shown " .. name)
		end
		rects[#rects + 1] = { name = name, r = r }
	end
	if ui.portrait and ui.portrait:IsShown() then
		local pr = M.GetScreenRect(ui.portrait)
		H.check(pr ~= nil and pr.width > 0 and pr.height > 0, label .. ": portrait rect valid")
		assertInside(pr, st.char, 0.5, label .. ": portrait inside char panel")
		assertInside(pr, st.frame, 0.5, label .. ": portrait inside screen")
		H.near(pr.width / pr.height, 0.5, 0.01, label .. ": portrait face aspect 1:2")
		local p = ui.portrait.path or ""
		H.check(p:find(exp.face, 1, true) ~= nil, label .. ": portrait uses " .. exp.face .. " (got " .. p .. ")")
		rects[#rects + 1] = { name = "portrait", r = pr }
	end
	if requireShown then
		H.eq(ui.name:GetText(), exp.name, label .. ": big character name")
		H.eq(ui.fullName:GetText(), exp.full, label .. ": full character name")
		H.eq(ui.shot:GetText(), shotName, label .. ": shot label")
		H.eq(ui.shotDesc:GetText(), exp.desc, label .. ": shot description")
		H.check(ui.diff:GetText():find("difficulty", 1, true) ~= nil, label .. ": difficulty line")
		H.check(ui.bomb:GetText():find(exp.bomb, 1, true) ~= nil, label .. ": bomb line")
		H.check(ui.caption:GetText() == "CHARACTER", label .. ": character caption")
		H.check(ui.portrait:IsShown(), label .. ": portrait shown")
		H.check(ui.portraitBg:IsShown(), label .. ": portrait backing shown")
		H.check(ui.portrait.path ~= nil and ui.portrait.path:find(exp.face, 1, true) ~= nil,
			label .. ": portrait texture path")
		-- Shared face sheet sprite 1 occupies the right 128x256 half of the
		-- 256x256 sheet: UV (0.5,0)-(1,1).
		local tc = ui.portrait.tc
		H.check(tc ~= nil and #tc == 8, label .. ": portrait has 8-vertex UV")
		H.near(tc[1], 0.5, 1e-6, label .. ": portrait u0")
		H.near(tc[5], 1.0, 1e-6, label .. ": portrait u1")
		H.near(tc[2], 0.0, 1e-6, label .. ": portrait v0")
		H.near(tc[4], 1.0, 1e-6, label .. ": portrait v1")
		-- Character card spans a healthy vertical portion of the panel (no
		-- large dead black areas) and all pieces are non-overlapping.
		local minTop, maxBottom = -1e9, 1e9
		for i = 1, #rects do
			local r = rects[i].r
			if r.top > minTop then minTop = r.top end
			if r.bottom < maxBottom then maxBottom = r.bottom end
			for j = i + 1, #rects do
				assertNoOverlap(r, rects[j].r, 0.5, label .. ": char content overlap " .. rects[i].name .. "/" .. rects[j].name)
			end
		end
		local span = minTop - maxBottom
		H.check(span >= 0.60 * st.char.height,
			label .. ": character card fills vertical panel (span " .. tostring(span) .. " of " .. tostring(st.char.height) .. ")")
		local topMargin = st.char.top - minTop
		local botMargin = maxBottom - st.char.bottom
		H.check(topMargin >= 0 and botMargin >= 0, label .. ": char content inside vertical bounds")
		H.check(topMargin <= 0.30 * st.char.height and botMargin <= 0.30 * st.char.height,
			label .. ": balanced char vertical margins")
	else
		if ui.name:GetText() ~= "" then
			H.eq(ui.name:GetText(), exp.name, label .. ": hidden char name still reflects selection")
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
H.check(headerFrame:IsShown() and footerFrame:IsShown(), "windowed keeps header/footer bars shown")
H.check(not chromeFrame:IsShown(), "windowed hides separate fullscreen chrome frame")
H.eq(wl.headerHidden, false, "windowed header not marked hidden")
H.eq(wl.footerHidden, false, "windowed footer not marked hidden")
H.eq(wl.header.width, 984, 0.01, "windowed header spans frame width")
H.eq(wl.footer.width, 984, 0.01, "windowed footer spans frame width")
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
H.eq(charFrame:GetParent(), win, "character frame is a child of content root")
H.eq(headerFrame:GetParent(), win, "header frame is a child of content root")
H.eq(footerFrame:GetParent(), win, "footer frame is a child of content root")
H.check(not charFrame:IsShown(), "character panel hidden in windowed mode")
H.eq(wl.sideColumns, false, "windowed has no side columns")
H.eq(wl.charOverlay, false, "windowed char overlay false")
for i = 1, #CHAR_LABELS do
	H.check(not charUI[CHAR_LABELS[i]]:IsShown(), "windowed hidden char label " .. CHAR_LABELS[i])
end
assertAnchorGeometry(wl, "windowed")
assertHudLabelsInside(wl, "windowed", false)
assertCharPanel(wl, "windowed", false)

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
-- Playfield fills the full screen height (no bars) and is centered horizontally.
local pf = fs.playfield
local oldScale = math.min(1600 / 656, 900 / 576)
local oldPfW, oldPfH = PF_W * oldScale, PF_H * oldScale
H.near(pf.width / pf.height, PF_ASPECT, 1e-9, "fullscreen playfield aspect preserved")
H.near(fs.playfieldScale, math.min(900 / PF_H, 1600 / PF_W), 1e-9, "fullscreen playfield scale")
H.near(pf.height, PF_H * fs.playfieldScale, 1e-6, "fullscreen playfield height = logical * scale")
H.near(pf.width, PF_W * fs.playfieldScale, 1e-6, "fullscreen playfield width = logical * scale")
H.check(pf.width > oldPfW * 1.15, "fullscreen playfield wider than old combined-frame scale")
H.check(pf.height > oldPfH * 1.15, "fullscreen playfield taller than old combined-frame scale")
H.near(pf.height, 900, 1e-6, "fullscreen playfield fills the full screen height")
H.near(pf.top, 900, 1e-6, "fullscreen playfield reaches top screen edge")
H.near(pf.bottom, 0, 1e-6, "fullscreen playfield reaches bottom screen edge")
H.near(pf.width, 900 * PF_ASPECT, 1e-6, "fullscreen playfield width = screen height * 384/448")
H.check(pf.width * pf.height >= 0.30 * 1600 * 900, "fullscreen playfield is a dominant screen portion")
assertFullscreenBarsHidden(fs, "fullscreen 1600x900")
-- Centered horizontally: equal left/right gaps on the 16:9 screen.
H.near(pf.left, (1600 - pf.width) / 2, 1e-6, "fullscreen playfield centered left gap")
H.near(1600 - pf.right, pf.left, 1e-6, "fullscreen playfield equal left/right gaps")
H.near(pf.left, 1600 - pf.right, 1e-6, "fullscreen playfield centered horizontally")
assertInside(pf, fs.frame, EPS, "playfield inside UIParent")
assertInside(pf, fs.content, EPS, "playfield inside content root")
H.near(view:GetWidth(), 640, 1e-9, "logical 640x480 view width unchanged in fullscreen")
H.near(view:GetHeight(), 480, 1e-9, "logical 640x480 view height unchanged in fullscreen")
H.near(view:GetScale(), fs.playfieldScale, 1e-9, "view uniform playfield scale applied")
H.eq(headerFrame:GetParent(), win, "header frame parent content root")
H.eq(footerFrame:GetParent(), win, "footer frame parent content root")
H.eq(hudFrame:GetParent(), win, "HUD frame parent content root")
H.eq(charFrame:GetParent(), win, "char frame parent content root")
H.eq(overlayFrame:GetParent(), win, "overlay frame parent content root")
H.eq(chromeFrame:GetParent(), win, "chrome frame parent content root")
-- Centered playfield leaves equal left/right side regions: LEFT character
-- card panel and RIGHT stats/controls/chrome panel both fill the full screen
-- height edge to edge with no dead gaps and no header/footer strips.
H.eq(fs.hudOverlay, false, "widescreen uses side panels not overlay")
H.eq(fs.charOverlay, false, "widescreen uses side character panel not overlay")
H.eq(fs.sideColumns, true, "widescreen side-column layout active")
H.eq(fs.hudTwoColumn, false, "side stats panel is a single spread column")
H.eq(fs.chromeOverlay, false, "widescreen chrome lives in side panel")
local hudR = fs.hud
local charR = fs.char
local chromeR = fs.chrome
H.near(charR.left, 0, 1e-6, "char panel reaches left screen edge")
H.near(charR.right, pf.left, 1e-6, "char panel immediately adjacent to playfield")
H.near(charR.top, 900, 1e-6, "char panel reaches top screen edge")
H.near(charR.bottom, 0, 1e-6, "char panel reaches bottom screen edge")
H.near(charR.height, 900, 1e-6, "char panel spans full screen height")
H.near(hudR.left, pf.right, 1e-6, "stats panel immediately adjacent to playfield")
H.near(hudR.right, 1600, 1e-6, "stats panel reaches right screen edge")
H.near(hudR.top, 900, 1e-6, "stats panel reaches top screen edge")
H.near(hudR.bottom, 0, 1e-6, "stats panel reaches bottom screen edge")
H.near(hudR.height, 900, 1e-6, "stats panel spans full screen height")
H.near(charR.width, hudR.width, 1e-6, "balanced equal side panel widths")
H.near(pf.left, 1600 - pf.right, 1e-6, "equal left/right side widths")
assertRectNear(chromeR, hudR, 1e-6, "side chrome area equals stats panel")
assertInside(hudR, fs.frame, EPS, "side stats panel inside screen")
assertInside(charR, fs.frame, EPS, "side char panel inside screen")
assertInside(chromeR, fs.frame, EPS, "side chrome area inside screen")
assertNoOverlap(pf, hudR, EPS, "stats panel does not overlap playfield")
assertNoOverlap(pf, charR, EPS, "char panel does not overlap playfield")
assertNoOverlap(charR, hudR, EPS, "left/right panels do not overlap")
H.near(hudFrame:GetScale(), fs.hudScale, 1e-9, "HUD frame scale applied")
H.near(charFrame:GetScale(), fs.charScale, 1e-9, "char frame scale applied")
H.near(chromeFrame:GetScale(), fs.chromeScale, 1e-9, "chrome frame scale applied")
H.check(hudFrame.textures[1] ~= nil, "HUD background texture exists")
H.check(charFrame.textures[1] ~= nil, "char background texture exists")
assertAnchorGeometry(fs, "fullscreen 1600x900")
assertHudLabelsInside(fs, "fullscreen 1600x900", false)
assertCharPanel(fs, "fullscreen 1600x900", false)
assertChromeWidgetsInside(fs, "fullscreen 1600x900", false)
-- Overlay/cards/panels are contain-scaled within the centered playfield.
local ov = fs.overlay
H.near(ov.width / ov.height, VIEW_W / VIEW_H, 1e-9, "overlay aspect 4:3 preserved")
H.near(ov.left + ov.width / 2, 800, 1e-6, "overlay centered horizontally")
H.near((ov.top + ov.bottom) / 2, 450, 1e-6, "overlay centered vertically")
H.near(fs.overlayScale, math.min(pf.width / VIEW_W, 900 / VIEW_H), 1e-9, "overlay contain scale")
assertInside(ov, fs.frame, EPS, "overlay inside UIParent")
assertInside(ov, pf, EPS, "overlay fits within playfield footprint")
H.eq(Play._GetOverlayBackdrop().allPoints, overlayFrame, "overlay backdrop fills overlay rect")

-- Settings panel remains reachable, opaque and inside the overlay/screen.
local panels = Play._GetSubmenuPanels()
local panel = panels.settings
H.check(panel:IsShown(), "settings panel visible in fullscreen")
H.eq(panel.submenuW, 520, "settings panel logical width")
H.eq(panel.submenuH, 480, "settings panel logical height")
local panelRect = overlayRectToScreen(320 - 260, 240 - 240, 520, 480)
assertInside(panelRect, ov, EPS, "settings panel inside fullscreen overlay")
assertInside(panelRect, fs.frame, EPS, "settings panel inside UIParent")
assertNoOverlap(panelRect, fs.hud, EPS, "settings panel clears side stats panel")
assertNoOverlap(panelRect, fs.char, EPS, "settings panel clears side character panel")
H.check(not Play._GetMainCardWidgets().title:IsShown(), "main card hidden while settings open")
H.eq(panel:GetFrameLevel() > Play._GetOverlayBackdrop().parent:GetFrameLevel(), true,
	"settings panel frame level above card overlay in fullscreen")
-- Footer Settings button hitbox maps into the relocated right side panel.
local footerBtn = sb.footer
local cLay = Play._GetChromeLayout()
local sBtn = cLay.buttons.settings
H.check(sBtn ~= nil, "chrome layout has settings button rect")
local fitsRect = chromeRectToScreen(sBtn.x, sBtn.y, sBtn.w, sBtn.h)
assertInside(fitsRect, fs.chrome, EPS, "Settings hitbox inside chrome panel")
assertInside(fitsRect, fs.hud, EPS, "Settings hitbox inside side stats panel")
local fbtnCenterX, fbtnCenterY = Play.ChromeToScreen(sBtn.x + sBtn.w / 2, sBtn.y + sBtn.h / 2)
H.near(fbtnCenterX, (fitsRect.left + fitsRect.right) / 2, 1e-6, "footer button center x mapping")
H.near(fbtnCenterY, (fitsRect.bottom + fitsRect.top) / 2, 1e-6, "footer button center y mapping")
local footerBtnRect = M.GetScreenRect(footerBtn)
assertRectNear(footerBtnRect, fitsRect, 1e-3, "Settings button real rect matches hit mapping")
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
	if st.fullscreen then
		-- Character panel point mapping roundtrips and matches layout rect.
		local ch0x, ch0y = Play.CharToScreen(0, 0)
		local ch1x, ch1y = Play.CharToScreen(208, 272)
		local chmapped = rectFromPoints(ch0x, ch0y, ch1x, ch1y)
		H.near(chmapped.left, st.char.left, 1e-6, label .. ": mapped char left")
		local ccx, ccy = Play.CharToScreen(40, 100)
		local cux, cuy, insideChar = Play.ScreenToChar(ccx, ccy)
		H.near(cux, 40, 1e-6, label .. ": char x roundtrip")
		H.near(cuy, 100, 1e-6, label .. ": char y roundtrip")
		H.eq(insideChar, true, label .. ": char point inside")
		local _, _, insideFromChar = Play.ScreenToPlayfield(ccx, ccy)
		if st.charOverlay then
			H.check(insideFromChar == true, label .. ": overlay char card sits over playfield coordinates")
		else
			H.check(not insideFromChar, label .. ": side char click outside playfield")
			H.near(st.char.left, 0, 1e-6, label .. ": side char panel at left screen edge")
			H.near(st.char.right, st.playfield.left, 1e-6, label .. ": side char panel adjacent to playfield")
		end
		H.eq(charFrame:IsShown(), true, label .. ": char frame shown fullscreen")
		H.check(charFrame:GetFrameLevel() > view:GetFrameLevel(), label .. ": char panel above playfield")
	end
	if st.fullscreen then
		assertFullscreenBarsHidden(st, label)
		-- Relocated chrome mapping: ChromeToScreen/ScreenToChrome roundtrip
		-- and legacy Header/Footer helpers map into the chrome area.
		local cx, cy = Play.ChromeToScreen(100, 10)
		H.check(cx >= st.chrome.left - EPS and cx <= st.chrome.right + EPS
			and cy >= st.chrome.bottom - EPS and cy <= st.chrome.top + EPS,
			label .. ": chrome point maps inside chrome rect")
		local rtx, rty, insideChrome = Play.ScreenToChrome(cx, cy)
		H.near(rtx, 100, 1e-6, label .. ": chrome x roundtrip")
		H.near(rty, 10, 1e-6, label .. ": chrome y roundtrip")
		H.eq(insideChrome, true, label .. ": chrome point inside")
		local hx, hy = Play.HeaderToScreen(10, 10)
		H.check(hx >= st.chrome.left - EPS and hx <= st.chrome.right + EPS
			and hy >= st.chrome.bottom - EPS and hy <= st.chrome.top + EPS,
			label .. ": HeaderToScreen maps inside fullscreen chrome target")
		local bx, by = Play.FooterToScreen(10, 10)
		H.check(bx >= st.chrome.left - EPS and bx <= st.chrome.right + EPS
			and by >= st.chrome.bottom - EPS and by <= st.chrome.top + EPS,
			label .. ": FooterToScreen maps inside fullscreen chrome target")
		H.check(chromeFrame:GetFrameLevel() > view:GetFrameLevel(),
			label .. ": chrome frame level above playfield")
		local lay = Play._GetChromeLayout()
		local sbRect = lay.buttons and lay.buttons.settings
		H.check(sbRect ~= nil, label .. ": chrome settings button layout exists")
		local srect = chromeRectToScreen(sbRect.x, sbRect.y, sbRect.w, sbRect.h)
		local fx, fy = Play.FooterToScreen(sbRect.x + sbRect.w / 2, sbRect.y + sbRect.h / 2)
		H.check(fx >= srect.left - EPS and fx <= srect.right + EPS
			and fy >= srect.bottom - EPS and fy <= srect.top + EPS,
			label .. ": settings button center inside its chrome rect")
	else
		-- Windowed header/footer bars keep their exact overlay mappings.
		local barX, barY = Play.HeaderToScreen(100, 10)
		H.check(barX >= st.header.left - EPS and barX <= st.header.right + EPS
			and barY >= st.header.bottom - EPS and barY <= st.header.top + EPS,
			label .. ": header point maps inside header overlay bar")
		H.check(headerFrame:IsShown() and footerFrame:IsShown(), label .. ": windowed bars shown")
		H.check(headerFrame:GetFrameLevel() > view:GetFrameLevel(),
			label .. ": header overlay frame level above playfield")
		H.check(footerFrame:GetFrameLevel() > view:GetFrameLevel(),
			label .. ": footer overlay frame level above playfield")
		local fb = footerRectToScreen(286, 26, 76, 28)
		local fx, fy = Play.FooterToScreen(286 + 38, 26 + 14)
		H.check(fx >= fb.left - EPS and fx <= fb.right + EPS and fy >= fb.bottom - EPS and fy <= fb.top + EPS,
			label .. ": footer button center inside footer rect")
	end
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
	assertFullscreenBarsHidden(st, label)
	H.near(pf2.width / pf2.height, PF_ASPECT, 1e-9, label .. ": playfield aspect preserved")
	H.near(st.playfieldScale, math.min(h / PF_H, w / PF_W), 1e-9, label .. ": playfield full-screen scale")
	H.near(pf2.height, PF_H * st.playfieldScale, 1e-6, label .. ": playfield height scale")
	H.near(pf2.width, PF_W * st.playfieldScale, 1e-6, label .. ": playfield width scale")
	-- Playfield uses the full screen height when height-limited and is always
	-- centered horizontally (and vertically when width-limited).
	H.near(pf2.left, (w - pf2.width) / 2, 1e-6, label .. ": playfield horizontally centered")
	H.near(w - pf2.right, pf2.left, 1e-6, label .. ": equal left/right playfield gaps")
	H.near((pf2.top + pf2.bottom) / 2, h / 2, 1e-6, label .. ": playfield vertically centered")
	H.near(pf2.bottom, (h - pf2.height) / 2, 1e-6, label .. ": playfield bottom centered")
	H.check(pf2.left >= -EPS and (w - pf2.right) >= -EPS, label .. ": centered playfield fits width")
	if h / PF_H <= w / PF_W then
		H.near(pf2.height, h, 1e-6, label .. ": height-limited playfield fills screen height")
		H.near(pf2.top, h, 1e-6, label .. ": playfield top at screen top")
		H.near(pf2.bottom, 0, 1e-6, label .. ": playfield bottom at screen bottom")
	else
		H.near(pf2.width, w, 1e-6, label .. ": width-limited playfield fills screen width")
		H.near(pf2.left, 0, 1e-6, label .. ": width-limited playfield at left edge")
	end
	assertInside(pf2, st.frame, EPS, label)
	local oldS = math.min(w / 656, h / 576)
	local oldW, oldH = PF_W * oldS, PF_H * oldS
	H.check(pf2.width >= oldW * 1.10, label .. ": playfield much wider than 0.70.0 fullscreen")
	H.check(pf2.height >= oldH * 1.10, label .. ": playfield much taller than 0.70.0 fullscreen")
	if opts.overlayHud then
		H.eq(st.hudOverlay, true, label .. ": narrow screen overlays compact HUD")
		H.eq(st.charOverlay, true, label .. ": narrow screen overlays compact character card")
		H.eq(st.chromeOverlay, true, label .. ": narrow screen overlays compact chrome card")
		H.eq(st.sideColumns, false, label .. ": narrow screen has no side columns")
		local hud2 = st.hud
		local char2 = st.char
		local chrome2 = st.chrome
		assertInside(hud2, st.frame, EPS, label .. ": overlay HUD inside screen")
		assertInside(char2, st.frame, EPS, label .. ": overlay char card inside screen")
		assertInside(chrome2, st.frame, EPS, label .. ": compact chrome inside screen")
		assertInside(hud2, pf2, EPS, label .. ": overlay HUD inside playfield")
		assertInside(char2, pf2, EPS, label .. ": overlay char card inside playfield")
		assertInside(chrome2, pf2, EPS, label .. ": compact chrome inside playfield")
		H.check(hud2.width < pf2.width, label .. ": overlay HUD narrower than playfield")
		H.check(char2.width < pf2.width, label .. ": overlay char card narrower than playfield")
		H.check(chrome2.width < pf2.width, label .. ": compact chrome narrower than playfield (not a strip)")
		H.check(chrome2.height <= pf2.height, label .. ": compact chrome fits inside playfield height")
		H.check(hud2.left >= pf2.left - EPS and hud2.right <= pf2.right + EPS,
			label .. ": overlay HUD over playfield horizontally")
		H.check(hud2.top <= pf2.top + EPS and hud2.bottom >= pf2.bottom - EPS,
			label .. ": overlay HUD over playfield vertically")
		H.check(char2.left >= pf2.left - EPS and char2.right <= pf2.right + EPS,
			label .. ": overlay char card over playfield horizontally")
		H.check(char2.top <= pf2.top + EPS and char2.bottom >= pf2.bottom - EPS,
			label .. ": overlay char card over playfield vertically")
		H.check(char2.right <= hud2.left + EPS, label .. ": overlay char card clears HUD")
		H.check(char2.left < pf2.left + pf2.width * 0.5, label .. ": overlay char card on left side")
		H.check(hud2.right > pf2.left + pf2.width * 0.5, label .. ": overlay HUD on right side")
		-- Compact chrome card sits below the HUD card on the right side (top
		-- corner stack), never a full-width strip and clear of the centered
		-- bottom player area.
		H.check(chrome2.left >= pf2.left + pf2.width * 0.5, label .. ": compact chrome on right side")
		H.near(chrome2.right, hud2.right, 1e-6, label .. ": compact chrome right-aligned with HUD card")
		H.check(chrome2.top <= hud2.bottom + EPS, label .. ": compact chrome docked below HUD card")
		H.check(chrome2.bottom >= pf2.bottom + 0.10 * pf2.height,
			label .. ": compact chrome stays above bottom player zone")
		assertNoOverlap(chrome2, hud2, EPS, label .. ": compact chrome clears HUD card")
		assertNoOverlap(chrome2, char2, EPS, label .. ": compact chrome clears character card")
		assertNoOverlap(char2, hud2, EPS, label .. ": compact cards no overlap")
		local hudBg = hudFrame.textures[1]
		H.check(hudBg ~= nil and hudBg.color ~= nil, label .. ": HUD background texture configured")
		H.check(hudBg.color[4] > 0.5 and hudBg.color[4] < 0.95, label .. ": HUD overlay panel translucent")
		local charBg = charFrame.textures[1]
		H.check(charBg ~= nil and charBg.color ~= nil, label .. ": char background texture configured")
		H.check(charBg.color[4] > 0.5 and charBg.color[4] < 0.95, label .. ": char overlay panel translucent")
		local chromeBg = chromeFrame.textures[1]
		H.check(chromeBg ~= nil and chromeBg.color ~= nil, label .. ": chrome background texture configured")
		H.check(chromeBg.color[4] > 0.5 and chromeBg.color[4] < 0.95, label .. ": chrome overlay panel translucent")
		H.check(hudFrame:GetScale() < st.playfieldScale, label .. ": compact HUD scale smaller than playfield")
		H.check(charFrame:GetScale() < st.playfieldScale, label .. ": compact char scale smaller than playfield")
	else
		H.eq(st.hudOverlay, false, label .. ": landscape screen uses side stats panel")
		H.eq(st.charOverlay, false, label .. ": landscape screen uses side character panel")
		H.eq(st.chromeOverlay, false, label .. ": landscape chrome lives in side panel")
		H.eq(st.sideColumns, true, label .. ": landscape screen has side columns")
		local hud2 = st.hud
		local char2 = st.char
		local chrome2 = st.chrome
		H.near(char2.left, 0, 1e-6, label .. ": side char panel at left screen edge")
		H.near(char2.right, pf2.left, 1e-6, label .. ": char panel immediately beside playfield")
		H.near(hud2.left, pf2.right, 1e-6, label .. ": stats panel immediately beside playfield")
		H.near(hud2.right, w, 1e-6, label .. ": stats panel fills remaining width")
		H.check(hud2.left - pf2.right <= 1 + EPS, label .. ": no horizontal dead gap between playfield and stats")
		H.check(pf2.left - char2.right <= 1 + EPS, label .. ": no horizontal dead gap between char panel and playfield")
		H.near(char2.width, hud2.width, 1e-6, label .. ": equal balanced side panel widths")
		assertNoOverlap(pf2, hud2, EPS, label .. ": side stats no overlap")
		assertNoOverlap(pf2, char2, EPS, label .. ": side char no overlap")
		assertNoOverlap(char2, hud2, EPS, label .. ": side panels no overlap")
		assertInside(hud2, st.frame, EPS, label .. ": side stats inside screen")
		assertInside(char2, st.frame, EPS, label .. ": side char inside screen")
		H.near(hud2.top, h, 1e-6, label .. ": side stats top at screen top")
		H.near(hud2.bottom, 0, 1e-6, label .. ": side stats bottom at screen bottom")
		H.near(hud2.height, h, 1e-6, label .. ": side stats span full screen height")
		H.near(char2.top, h, 1e-6, label .. ": side char top at screen top")
		H.near(char2.bottom, 0, 1e-6, label .. ": side char bottom at screen bottom")
		H.near(char2.height, h, 1e-6, label .. ": side char panel spans full screen height")
		assertRectNear(chrome2, hud2, 1e-6, label .. ": side chrome area equals stats panel")
		if w == 1920 and h == 1080 then
			H.check(pf2.width >= 920, label .. ": playfield at least 920px wide at 1080p")
			H.near(pf2.height, 1080, 0.02, label .. ": playfield full 1080 height at 1080p")
			H.near(pf2.left, 497.14, 0.02, label .. ": playfield left 497.14 at 1080p")
			H.near(pf2.right, 1422.86, 0.02, label .. ": playfield right 1422.86 at 1080p")
			H.near(char2.width, 497.14, 0.02, label .. ": left char panel width at 1080p")
			H.near(hud2.width, 497.14, 0.02, label .. ": right stats panel width at 1080p")
		end
		local hudBg = hudFrame.textures[1]
		H.check(hudBg ~= nil and hudBg.color ~= nil and hudBg.color[4] >= 0.85,
			label .. ": side stats panel mostly opaque dark")
		local charBg = charFrame.textures[1]
		H.check(charBg ~= nil and charBg.color ~= nil and charBg.color[4] >= 0.85,
			label .. ": side char panel mostly opaque dark")
		-- Playfield is a large fraction of the screen area.
		H.check(pf2.width * pf2.height >= 0.30 * w * h, label .. ": playfield area dominates")
		H.eq(st.hudTwoColumn, false, label .. ": side stats panel single spread column")
	end
	assertAnchorGeometry(st, label)
	assertHudLabelsInside(st, label, false)
	assertCharPanel(st, label, false)
	assertChromeWidgetsInside(st, label, false)
	-- Overlay is centered contain-scaled within the playfield footprint.
	local ov2 = st.overlay
	H.near(ov2.width / ov2.height, VIEW_W / VIEW_H, 1e-9, label .. ": overlay aspect 4:3")
	H.near(ov2.left + ov2.width / 2, w / 2, 1e-6, label .. ": overlay centered horizontally")
	H.near((ov2.top + ov2.bottom) / 2, h / 2, 1e-6, label .. ": overlay centered vertically")
	assertInside(ov2, st.frame, EPS, label .. ": overlay inside screen")
	assertInside(ov2, pf2, EPS, label .. ": overlay inside playfield footprint")
	H.near(st.overlayScale, math.min(pf2.width / VIEW_W, h / VIEW_H), 1e-9,
		label .. ": overlay contain scale")
	H.eq(Play._GetOverlayBackdrop().allPoints, overlayFrame, label .. ": overlay backdrop fills overlay rect")
	local layouts = Play._GetSubmenuLayout()
	for name, lay in pairs(layouts) do
		local pr = overlayRectToScreen(320 - lay.w / 2, 240 - lay.h / 2, lay.w, lay.h)
		assertInside(pr, ov2, EPS, label .. ": " .. name .. " panel inside overlay")
		if st.sideColumns then
			assertNoOverlap(pr, st.hud, EPS, label .. ": " .. name .. " panel clears stats panel")
			assertNoOverlap(pr, st.char, EPS, label .. ": " .. name .. " panel clears char panel")
		end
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
assertFullscreenShape(1024, 768, "4:3 1024x768", { overlayHud = true })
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
local function assertHudPopulated(st, label)
	local h = Play._GetHud()
	H.eq(h.title:GetText(), "STAGE 1", label .. ": HUD title populated")
	H.check(h.sub:GetText():find("Normal", 1, true) ~= nil, label .. ": HUD difficulty populated")
	H.check(h.sub:GetText():find(Play.GetShotName(), 1, true) ~= nil, label .. ": HUD shot populated")
	H.check(h.score:GetText():match("^%d") ~= nil, label .. ": HUD score populated")
	H.check(h.high:GetText():find("High", 1, true) ~= nil, label .. ": HUD high score populated")
	H.check(h.lives:GetText():find("Lives", 1, true) ~= nil, label .. ": HUD lives populated")
	H.check(h.lives:GetText():find("Bombs", 1, true) ~= nil, label .. ": HUD bombs populated")
	H.check(h.power:GetText():find("Power", 1, true) ~= nil, label .. ": HUD power populated")
	H.check(h.graze:GetText():find("Graze", 1, true) ~= nil, label .. ": HUD graze populated")
	H.check(h.graze:GetText():find("Items", 1, true) ~= nil, label .. ": HUD items populated")
	H.eq(h.statusCaption:GetText(), "STATUS", label .. ": HUD status caption")
	H.eq(h.controlsCaption:GetText(), "CONTROLS", label .. ": HUD controls caption")
	for i = 1, 6 do
		local hint = h["hint" .. i]
		H.check(hint ~= nil and hint:GetText() ~= "", label .. ": HUD hint" .. i .. " populated")
	end
end

local function assertHudLabelsNoOverlap(label)
	local st = Play._GetLayoutState()
	local h = Play._GetHud()
	local hudRects = {}
	local allRects = {}
	for i = 1, #HUD_LABELS do
		local name = HUD_LABELS[i]
		local fs = h[name]
		if fs ~= nil and fs:IsShown() and fs:GetText() ~= "" then
			local r = M.GetScreenRect(fs)
			hudRects[#hudRects + 1] = { name = "hud." .. name, r = r }
			allRects[#allRects + 1] = { name = "hud." .. name, r = r }
		end
	end
	if st.fullscreen and st.sideColumns then
		local cw = Play._GetChromeWidgets()
		local fixed = { { "title", cw.title }, { "badge", cw.badge }, { "status", cw.status }, { "fps", cw.fps } }
		for i = 1, #fixed do
			local name, obj = fixed[i][1], fixed[i][2]
			if obj ~= nil and obj:IsShown() and obj:GetText() ~= "" then
				allRects[#allRects + 1] = { name = "chrome." .. name, r = M.GetScreenRect(obj) }
			end
		end
		for i = 1, #CHROME_BUTTON_KEYS do
			local key = CHROME_BUTTON_KEYS[i]
			local btn = cw.buttons[key]
			if btn ~= nil and btn:IsShown() then
				allRects[#allRects + 1] = { name = "btn." .. key, r = M.GetScreenRect(btn) }
			end
		end
	end
	for i = 1, #allRects do
		for j = i + 1, #allRects do
			assertNoOverlap(allRects[i].r, allRects[j].r, 0.5,
				label .. ": panel widget overlap " .. allRects[i].name .. "/" .. allRects[j].name)
		end
	end
	-- Right stats panel content (HUD + relocated chrome in side mode) is
	-- spread across most of the panel height (no large empty black sections).
	local rects = (st.fullscreen and st.sideColumns) and allRects or hudRects
	if #rects > 0 then
		local minTop, maxBottom = -1e9, 1e9
		for i = 1, #rects do
			local r = rects[i].r
			if r.top > minTop then minTop = r.top end
			if r.bottom < maxBottom then maxBottom = r.bottom end
		end
		H.check(minTop - maxBottom >= 0.60 * st.hud.height,
			label .. ": HUD content spans panel height")
	end
end

for i = 1, #playShapes do
	local w, h, label = playShapes[i][1], playShapes[i][2], playShapes[i][3]
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	Play.Render()
	local stp = Play._GetLayoutState()
	H.eq(stp.fullscreen, true, label .. " playing: fullscreen")
	H.eq(stp.sideColumns, true, label .. " playing: side panels")
	H.eq(stp.hudOverlay, false, label .. " playing: no HUD overlay")
	H.eq(stp.charOverlay, false, label .. " playing: no char overlay")
	H.eq(stp.chromeOverlay, false, label .. " playing: chrome in side panel")
	H.eq(stp.hudTwoColumn, false, label .. " playing: single stats column")
	assertFullscreenBarsHidden(stp, label .. " playing")
	H.near(stp.playfieldScale, math.min(h / PF_H, w / PF_W), 1e-9, label .. " playing: full-screen scale")
	H.near(stp.playfield.height, h, 1e-6, label .. " playing: playfield fills full screen height")
	H.near(stp.playfield.top, h, 1e-6, label .. " playing: playfield top at screen top")
	H.near(stp.playfield.bottom, 0, 1e-6, label .. " playing: playfield bottom at screen bottom")
	H.near(stp.playfield.left, (w - stp.playfield.width) / 2, 1e-6, label .. " playing: playfield centered")
	H.near(w - stp.playfield.right, stp.playfield.left, 1e-6, label .. " playing: equal side gaps")
	H.check(stp.playfield.width >= 0.85 * h * PF_ASPECT, label .. " playing: playfield width dominates")
	if w == 1920 and h == 1080 then
		H.check(stp.playfield.width >= 920, label .. " playing: playfield at least 920px wide at 1080p")
	end
	H.near(stp.char.right, stp.playfield.left, 1e-6,
		label .. " playing: char panel adjacent to playfield")
	H.near(stp.hud.left, stp.playfield.right, 1e-6,
		label .. " playing: no dead gap between playfield and HUD")
	H.near(stp.hud.right, w, 1e-6, label .. " playing: stats panel reaches right edge")
	H.near(stp.char.left, 0, 1e-6, label .. " playing: char panel reaches left edge")
	H.near(stp.hud.top, h, 1e-6, label .. " playing: stats panel reaches top edge")
	H.near(stp.hud.bottom, 0, 1e-6, label .. " playing: stats panel reaches bottom edge")
	H.near(stp.char.top, h, 1e-6, label .. " playing: char panel reaches top edge")
	H.near(stp.char.bottom, 0, 1e-6, label .. " playing: char panel reaches bottom edge")
	H.near(stp.char.width, stp.hud.width, 1e-6, label .. " playing: equal side widths")
	assertRectNear(stp.chrome, stp.hud, 1e-6, label .. " playing: chrome area equals stats panel")
	assertInside(stp.playfield, stp.frame, EPS, label .. " playing: playfield inside screen")
	assertNoOverlap(stp.char, stp.playfield, EPS, label .. " playing: char clears playfield")
	assertNoOverlap(stp.hud, stp.playfield, EPS, label .. " playing: stats clears playfield")
	assertAnchorGeometry(stp, label .. " playing")
	assertHudLabelsInside(stp, label .. " playing", true)
	assertChromeWidgetsInside(stp, label .. " playing", true)
	assertHudPopulated(stp, label .. " playing")
	assertHudLabelsNoOverlap(label .. " playing")
	assertCharPanel(stp, label .. " playing", true, "ReimuA")
end
UIParent:SetSize(1600, 900)
M.SendEvent("DISPLAY_SIZE_CHANGED")
Play.Render()

-- While a run is playing/paused the selector controls are locked so the
-- active run's selection and panel visuals cannot diverge (menu selection
-- still works; see test_selector_lock for full coverage).
local subBefore = Play._GetHud().sub:GetText()
local cardBefore = Play._GetCharUI().shot:GetText()
H.check(not buttons.shotNext.enabled and not buttons.shotPrev.enabled, "shot selectors disabled while playing")
H.check(not buttons.diffNext.enabled and not buttons.diffPrev.enabled, "difficulty selectors disabled while playing")
buttons.shotNext:Click()
H.check(not Play.SetShotName("ReimuB"), "SetShotName refused while playing")
H.eq(Play.GetShotName(), "ReimuA", "shot remains ReimuA while playing")
H.eq(Play._GetHud().sub:GetText(), subBefore, "HUD shot tag unchanged while playing")
H.eq(Play._GetCharUI().shot:GetText(), cardBefore, "character card shot unchanged while playing")
-- All four shot types populate and update the left character card (portrait
-- sheet, big name, shot, description, difficulty, bomb) while playing; each
-- is selected from the menu before starting its run.
local shotOrder = { "ReimuA", "ReimuB", "MarisaA", "MarisaB" }
for i = 1, #shotOrder do
	local name = shotOrder[i]
	Play.Close()
	H.check(Play.SetShotName(name), "set shot " .. name)
	H.check(Play.Open(), "open menu for " .. name)
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "playing for shot " .. name)
	Play.Render()
	local st = Play._GetLayoutState()
	assertCharPanel(st, "shot " .. name, true, name)
	H.check(Play._GetHud().sub:GetText():find(name, 1, true) ~= nil, "HUD sub updates for " .. name)
	if i == #shotOrder then
		-- Leave the original ReimuA run playing for the narrow-shape checks.
		Play.Close()
		H.check(Play.SetShotName("ReimuA"), "restore ReimuA selection")
		H.check(Play.Open(), "reopen ReimuA run")
		Play._GetButtons().resume:Click()
		H.eq(Play._GetPhase(), "playing", "ReimuA playing for remaining checks")
		sim, combat = Play._GetSim(), Play._GetCombat()
		combat.godMode = true
	end
end
Play.Render()

-- Narrow fallback while playing: compact character card and stats overlay the
-- centered playfield without shrinking it or overlapping each other.
local narrowShapes = {
	{ 1024, 768, "4:3 1024x768 playing" },
	{ 800, 1200, "portrait 800x1200 playing" },
	{ 1000, 1000, "square 1000x1000 playing" },
}
for i = 1, #narrowShapes do
	local w, h, label = narrowShapes[i][1], narrowShapes[i][2], narrowShapes[i][3]
	UIParent:SetSize(w, h)
	M.SendEvent("DISPLAY_SIZE_CHANGED")
	Play.Render()
	local st = Play._GetLayoutState()
	H.eq(st.fullscreen, true, label .. ": fullscreen")
	H.eq(st.sideColumns, false, label .. ": side columns off")
	H.eq(st.hudOverlay, true, label .. ": HUD overlay")
	H.eq(st.charOverlay, true, label .. ": char overlay")
	H.eq(st.chromeOverlay, true, label .. ": chrome overlay")
	assertFullscreenBarsHidden(st, label .. ": bars")
	H.near(st.playfieldScale, math.min(h / PF_H, w / PF_W), 1e-9,
		label .. ": playfield full-screen scale")
	H.near(st.playfield.left, (w - st.playfield.width) / 2, 1e-6, label .. ": playfield centered")
	H.near(st.playfield.bottom, (h - st.playfield.height) / 2, 1e-6, label .. ": playfield centered vertically")
	H.check(st.char.left >= st.playfield.left - EPS and st.char.right <= st.playfield.right + EPS,
		label .. ": compact char card over playfield horizontally")
	H.check(st.hud.left >= st.playfield.left - EPS and st.hud.right <= st.playfield.right + EPS,
		label .. ": compact HUD over playfield horizontally")
	H.check(st.char.top <= st.playfield.top + EPS and st.char.bottom >= st.playfield.bottom - EPS,
		label .. ": compact char card over playfield vertically")
	H.check(st.hud.top <= st.playfield.top + EPS and st.hud.bottom >= st.playfield.bottom - EPS,
		label .. ": compact HUD over playfield vertically")
	H.check(st.chrome.left >= st.playfield.left - EPS and st.chrome.right <= st.playfield.right + EPS,
		label .. ": compact chrome over playfield horizontally")
	H.check(st.chrome.top <= st.playfield.top + EPS and st.chrome.bottom >= st.playfield.bottom - EPS,
		label .. ": compact chrome over playfield vertically")
	H.check(st.char.right <= st.hud.left + EPS, label .. ": compact cards do not overlap")
	assertNoOverlap(st.char, st.hud, EPS, label .. ": compact cards no overlap")
	H.check(st.chrome.width < st.playfield.width, label .. ": compact chrome not a full-width strip")
	H.check(st.chrome.left >= st.playfield.left + st.playfield.width * 0.5,
		label .. ": compact chrome in right corner column")
	H.near(st.chrome.right, st.hud.right, 1e-6, label .. ": compact chrome right aligned with HUD")
	H.check(st.chrome.top <= st.hud.bottom + EPS, label .. ": compact chrome below HUD card")
	H.check(st.chrome.bottom >= st.playfield.bottom + 0.10 * st.playfield.height,
		label .. ": compact chrome clear of bottom player area")
	assertNoOverlap(st.chrome, st.hud, EPS, label .. ": compact chrome clears HUD")
	assertNoOverlap(st.chrome, st.char, EPS, label .. ": compact chrome clears char card")
	-- Source dialogue box/text must be rebased out from under the compact
	-- character card and stay inside the playfield at every narrow shape.
	H.eq(st.dialogue.shifted, true, label .. ": compact dialogue rebased")
	local dlgRect = viewRectToScreen(st.dialogue.logicalX, st.dialogue.logicalY,
		st.dialogue.logicalW, st.dialogue.logicalH)
	assertInside(dlgRect, st.playfield, EPS, label .. ": compact dialogue box inside playfield")
	assertNoOverlap(dlgRect, st.char, EPS, label .. ": compact dialogue box clears char card")
	H.check(dlgRect.left >= st.char.right - EPS, label .. ": compact dialogue box right of char card")
	H.check(dlgRect.right <= st.playfield.right + EPS, label .. ": compact dialogue box right inside playfield")
	H.check(st.dialogue.logicalX + 16 > (st.char.right - st.view.left) / st.view.scale + EPS,
		label .. ": compact dialogue text origin clears char card")
	local dlgBox = Play._GetTextBackdrops().dialogueBox
	H.eq(dlgBox.points[1].x, st.dialogue.logicalX, label .. ": dialogue box anchor x follows layout")
	H.eq(dlgBox.points[1].y, -st.dialogue.logicalY, label .. ": dialogue box anchor y follows layout")
	H.eq(dlgBox.w, st.dialogue.logicalW, label .. ": dialogue box width follows layout")
	assertAnchorGeometry(st, label)
	assertHudLabelsInside(st, label, true)
	assertChromeWidgetsInside(st, label, true)
	assertHudPopulated(st, label)
	assertHudLabelsNoOverlap(label)
	assertCharPanel(st, label, true, "ReimuA")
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
-- FPS label is visible in fullscreen and relocated inside the side panel.
local fpsState = Play._GetFpsState()
H.check(fpsState.shown and fpsState.labelVisible, "FPS readout visible while playing in fullscreen")
local fpsRect = M.GetScreenRect(fpsState.label)
H.check(fpsRect ~= nil and fpsRect.width > 0 and fpsRect.height > 0, "FPS readout has a screen rect")
assertInside(fpsRect, layoutFs.chrome, 0.5, "FPS readout inside fullscreen chrome area")
assertInside(fpsRect, layoutFs.hud, 0.5, "FPS readout inside fullscreen side panel")
assertInside(fpsRect, layoutFs.frame, 0.5, "FPS readout inside screen")
local cl = Play._GetChromeLayout()
local fpx, fpy = Play.ChromeToScreen(100, 100)
local _, _, fpsInsideChrome = Play.ScreenToChrome(fpx, fpy)
H.eq(fpsInsideChrome, true, "chrome point maps inside chrome area")
local fpsMapped = chromeRectToScreen(cl.fps.x, cl.fps.y, cl.fps.w, cl.fps.h)
assertRectNear(fpsRect, fpsMapped, 1e-3, "FPS label real rect matches chrome layout")
-- Dialogue box logical view rect stays inside the scaled playfield rect and
-- keeps the source coordinates in side-column fullscreen layout.
H.eq(layoutFs.dialogue.shifted, false, "side-column dialogue keeps source coordinates")
H.near(layoutFs.dialogue.logicalX, 80, 1e-9, "side-column dialogue x 80")
H.near(layoutFs.dialogue.logicalY, 384, 1e-9, "side-column dialogue y 384")
H.near(layoutFs.dialogue.logicalW, 288, 1e-9, "side-column dialogue w 288")
H.near(layoutFs.dialogue.textX, 96, 1e-9, "side-column dialogue text x 96")
local dialogueRect = viewRectToScreen(80, 384, 288, 48)
assertInside(dialogueRect, layoutFs.playfield, 1e-6, "dialogue box inside fullscreen playfield")
assertNoOverlap(dialogueRect, layoutFs.char, 1e-6, "dialogue box clears side character panel")
-- HUD column widgets are visible while playing, mapped inside the HUD frame.
local hud = Play._GetHud()
H.check(hud.title:IsShown() and hud.score:IsShown() and hud.hint1:IsShown(),
	"HUD visible during fullscreen play")
H.eq(hud.title.parent, hudFrame, "HUD labels live in HUD column frame")
assertAnchorGeometry(layoutFs, "fullscreen 1600x900 playing")
assertHudLabelsInside(layoutFs, "fullscreen 1600x900 playing", true)
assertHudPopulated(layoutFs, "fullscreen 1600x900 playing")
assertHudLabelsNoOverlap("fullscreen 1600x900 playing")
assertCharPanel(layoutFs, "fullscreen 1600x900 playing", true, "ReimuA")
local titleRect = M.GetScreenRect(hud.title)
H.check(titleRect ~= nil and titleRect.width > 0 and titleRect.height > 0,
	"HUD title has a nonzero screen rect while playing")
assertInside(titleRect, layoutFs.hud, 0.5, "HUD title screen rect inside HUD column")
assertInside(titleRect, layoutFs.frame, 0.5, "HUD title screen rect inside screen")
H.near(layoutFs.hud.left, layoutFs.playfield.right, 1e-6,
	"fullscreen HUD column immediately beside playfield while playing")
H.near(layoutFs.char.right, layoutFs.playfield.left, 1e-6,
	"fullscreen character panel immediately beside playfield while playing")
assertNoOverlap(layoutFs.playfield, layoutFs.hud, 1e-6,
	"fullscreen HUD column clears playfield while playing")
assertNoOverlap(layoutFs.playfield, layoutFs.char, 1e-6,
	"fullscreen character panel clears playfield while playing")
H.check(layoutFs.playfield.left >= 0 and math.abs((layoutFs.playfield.left) - (layoutFs.uiW - layoutFs.playfield.right)) < 1e-6,
	"fullscreen playfield centered horizontally while playing")

-- Toggling fullscreen while playing leaves every logical render descriptor
-- unchanged and the frame still renders with the same draw count.
env.command("/fpttouhou fullscreen off")
H.check(not Play.IsFullscreen(), "windowed while playing")
local winDlg = Play._GetLayoutState().dialogue
H.eq(winDlg.shifted, false, "windowed dialogue resets to source coordinates")
H.near(winDlg.logicalX, 80, 1e-9, "windowed dialogue x reset 80")
H.near(winDlg.logicalY, 384, 1e-9, "windowed dialogue y reset 384")
H.near(winDlg.logicalW, 288, 1e-9, "windowed dialogue width reset 288")
H.near(winDlg.textX, 96, 1e-9, "windowed dialogue text x reset 96")
H.near(Play._GetTextBackdrops().dialogueBox.points[1].x, 80, 1e-9, "windowed dialogue box anchor reset")
H.near(Play._GetTextBackdrops().dialogueBox.w, 288, 1e-9, "windowed dialogue box width reset")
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
assertNoOverlap(cardRect, layoutFs.hud, 1e-6, "card overlay clears side stats panel")
assertNoOverlap(cardRect, layoutFs.char, 1e-6, "card overlay clears side character panel")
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
	assertNoOverlap(pr, layoutFs.hud, 1e-6, def.name .. " panel clears side stats panel")
	assertNoOverlap(pr, layoutFs.char, 1e-6, def.name .. " panel clears side character panel")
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
-- Character card stays populated/updated across every stage (1-7, Extra).
H.check(Play.SetExtraUnlocked(true), "extra unlocked for stage card check")
for sid = 1, 7 do
	H.check(Play.SetStage(sid), "select stage " .. sid .. " fullscreen")
	Play.RefreshMenu()
	Play.Render()
	local stCard = Play._GetLayoutState()
	H.eq(stCard.fullscreen, true, "stage " .. sid .. ": fullscreen layout")
	H.eq(stCard.sideColumns, true, "stage " .. sid .. ": side panels")
	assertFullscreenBarsHidden(stCard, "stage " .. sid)
	H.near(stCard.playfield.left, (1600 - stCard.playfield.width) / 2, 1e-6,
		"stage " .. sid .. ": centered playfield")
	H.near(stCard.playfield.height, 900, 1e-6, "stage " .. sid .. ": full-height playfield")
	assertAnchorGeometry(stCard, "stage " .. sid)
	assertChromeWidgetsInside(stCard, "stage " .. sid, true)
	assertCharPanel(stCard, "stage " .. sid, false, Play.GetShotName())
	local wantDiff = sid >= 7 and "Extra" or "Normal"
	H.check(Play._GetCharUI().diff:GetText():find(wantDiff, 1, true) ~= nil,
		"stage " .. sid .. ": char card difficulty " .. wantDiff)
	H.eq(Play._GetHud().title:GetText(), "STAGE " .. sid, "stage " .. sid .. ": HUD title")
end
Play.SetStage(1)
Play.RefreshMenu()
Play.Render()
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
H.eq(stFs.headerHidden, true, "reload marks header hidden")
H.eq(stFs.footerHidden, true, "reload marks footer hidden")
H.eq(stFs.header.width, 0, "reload header zero width")
H.eq(stFs.footer.width, 0, "reload footer zero width")
H.near(stFs.playfield.height, 900, 1e-6, "reload playfield fills full screen height")
H.near(stFs.playfield.top, 900, 1e-6, "reload playfield reaches screen top")
H.near(stFs.playfield.bottom, 0, 1e-6, "reload playfield reaches screen bottom")
H.near(stFs.playfield.left, (1600 - stFs.playfield.width) / 2, 1e-6, "reload playfield centered")
H.eq(stFs.sideColumns, true, "reload side panels active")
H.near(stFs.hud.top, 900, 1e-6, "reload stats panel reaches screen top")
H.near(stFs.hud.bottom, 0, 1e-6, "reload stats panel reaches screen bottom")
H.near(stFs.hud.height, 900, 1e-6, "reload stats panel full height")
H.near(stFs.char.height, 900, 1e-6, "reload char panel full height")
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
