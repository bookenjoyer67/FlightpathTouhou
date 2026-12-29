-- Flightpath Touhou: windowed/fullscreen layout metrics and coordinate helpers (moved from stage_play.lua).
-- Pure code move: functions keep their bodies and are installed into the
-- existing Play/SU tables by stage_play.lua; mutable stage_play locals are
-- reached through the shared E context so behaviour stays identical.
local T = FlightpathTouhou
local M = {}
T.StageLayout = M

function M.install(E)
	local FRAME_H = E.FRAME_H
	local FRAME_W = E.FRAME_W
	local HUD_X = E.HUD_X
	local LAYOUT_MARGIN = E.LAYOUT_MARGIN
	local PF_H = E.PF_H
	local PF_W = E.PF_W
	local PF_X = E.PF_X
	local PF_Y = E.PF_Y
	local Play = E.Play
	local SPRITE_SHEET = E.SPRITE_SHEET
	local SU = E.SU
	local VIEW_H = E.VIEW_H
	local VIEW_W = E.VIEW_W
	local characterFaceKeys = E.characterFaceKeys
	local difficultyName = E.difficultyName
	local floor = E.floor
	local hud = E.hud
	local max = E.max
	local min = E.min
	local saveState = E.saveState
	local setText = E.setText
	local shotName = E.shotName
	local stageSheets = E.stageSheets

------------------------------------------------------------------------ UI construction
-- The play window keeps its original 640x480 logical layout (and 656x576
-- frame) and scales the whole frame to fill most of UIParent at the default
-- UI scale. WoW scales child frames, textures, hitboxes and fonts together.
function SU.uiSize()
	local pw, ph
	if UIParent and UIParent.GetWidth and UIParent.GetHeight then
		local okW, w = pcall(UIParent.GetWidth, UIParent)
		local okH, h = pcall(UIParent.GetHeight, UIParent)
		if okW and type(w) == "number" and w > 0 then pw = w end
		if okH and type(h) == "number" and h > 0 then ph = h end
	end
	if (not pw or not ph) and type(GetScreenWidth) == "function" and type(GetScreenHeight) == "function" then
		local okW, w = pcall(GetScreenWidth)
		local okH, h = pcall(GetScreenHeight)
		if (not pw) and okW and type(w) == "number" and w > 0 then pw = w end
		if (not ph) and okH and type(h) == "number" and h > 0 then ph = h end
	end
	if not pw or not ph or pw <= 0 or ph <= 0 then return nil, nil end
	return pw, ph
end

local function computeLayoutScale()
	local pw, ph = SU.uiSize()
	if not pw or not ph then return 1 end
	local s = min(pw * LAYOUT_MARGIN / FRAME_W, ph * LAYOUT_MARGIN / FRAME_H)
	if s < 0.25 then s = 0.25 end
	if s > 8 then s = 8 end
	return floor(s * 1000 + 0.5) / 1000
end

if not SU.textAreaLayout then
	SU.textAreaLayout = {
		active = false, x = PF_X, y = PF_Y, w = PF_W, h = PF_H,
		right = PF_X + PF_W, bottom = PF_Y + PF_H,
		stripX = PF_X, stripW = PF_W, stripRight = PF_X + PF_W,
		belowY = PF_Y, belowH = PF_H,
	}
end

-- Shared playfield text area (view-space coordinates, origin top-left of the
-- 640x480 view, y down). Windowed mode and wide fullscreen side-column
-- layouts leave the whole 384x448 playfield uncovered (active=false, source
-- coordinates unchanged). In the compact fullscreen overlay layout the
-- character card overlays the left part of the playfield, so in-game text
-- (dialogue box/lines, enemy spellcard and player bomb declaration banners +
-- translations, declaration portraits) must be rebased into the uncovered
-- right strip of the playfield (with a below-card fallback for the dialogue
-- box on extremely narrow strips).
local TEXT_AREA_GAP = 2
local function computeTextArea(m)
	local pfRight = PF_X + PF_W
	local pfBottom = PF_Y + PF_H
	local area = {
		active = false,
		x = PF_X, y = PF_Y, w = PF_W, h = PF_H,
		right = pfRight, bottom = pfBottom,
		playfieldX = PF_X, playfieldY = PF_Y, playfieldW = PF_W, playfieldH = PF_H,
		playfieldRight = pfRight, playfieldBottom = pfBottom,
		stripX = PF_X, stripW = PF_W, stripRight = pfRight,
		belowY = PF_Y, belowH = PF_H,
		gap = TEXT_AREA_GAP,
	}
	if m.fullscreen and m.view and m.char then
		local vs = m.view.scale > 0 and m.view.scale or 1
		local charLeft = (m.char.left - m.view.left) / vs
		local charRight = (m.char.right - m.view.left) / vs
		local charTop = (m.view.top - m.char.top) / vs
		local charBottom = (m.view.top - m.char.bottom) / vs
		local overlaps = charLeft < pfRight and charRight > PF_X
			and charTop < pfBottom and charBottom > PF_Y
		if overlaps then
			area.active = true
			area.char = {
				x = charLeft, y = charTop,
				right = charRight, bottom = charBottom,
				w = charRight - charLeft, h = charBottom - charTop,
			}
			local stripX = math.ceil(charRight + TEXT_AREA_GAP)
			if stripX < PF_X then stripX = PF_X end
			if stripX > pfRight then stripX = pfRight end
			area.stripX = stripX
			area.stripW = pfRight - stripX
			area.stripRight = pfRight
			area.x = stripX
			area.w = pfRight - stripX
			area.right = pfRight
			local belowY = math.ceil(charBottom + TEXT_AREA_GAP)
			if belowY < PF_Y then belowY = PF_Y end
			if belowY > pfBottom then belowY = pfBottom end
			area.belowY = belowY
			area.belowH = pfBottom - belowY
		end
	end
	return area
end

-- Dialogue box/text layout in the fixed 640x480 view. Windowed mode and wide
-- fullscreen layouts with side columns keep the source coordinates exactly
-- (box view 80..368 x 384..432, text origin x=96, rows y=388/412). In the
-- compact fullscreen overlay layout the character card overlays the left part
-- of the playfield, so the dialogue box and both text rows are rebased into
-- the uncovered right strip of the playfield (clamped inside the playfield
-- bounds) instead of disappearing under the card.
local DIALOGUE_BASE_X, DIALOGUE_BASE_Y = 80, 384
local DIALOGUE_BASE_W, DIALOGUE_BASE_H = 288, 48
local DIALOGUE_TEXT_INSET = 16
local function computeDialogueLayout(m, area)
	local d = {
		x = DIALOGUE_BASE_X, y = DIALOGUE_BASE_Y,
		w = DIALOGUE_BASE_W, h = DIALOGUE_BASE_H,
		textX = DIALOGUE_BASE_X + DIALOGUE_TEXT_INSET,
		textY1 = 388, textY2 = 412,
		maxTextW = DIALOGUE_BASE_W - DIALOGUE_TEXT_INSET * 2,
		shifted = false,
	}
	area = area or computeTextArea(m)
	if area.active then
		local charRightView = area.char and area.char.right or PF_X
		local pfRight = area.playfieldRight
		if charRightView > d.x + 0.5 then
			local minWidth = 96
			if area.stripW >= minWidth then
				d.x = area.stripX
				d.w = area.stripW
				d.shifted = true
			else
				-- Extremely narrow fallback: place the box below the compact
				-- card rather than under it, still inside the playfield.
				local newY = area.belowY
				if newY > d.y and newY + d.h <= PF_Y + PF_H then
					d.y = newY
					d.shifted = true
				end
			end
		end
	end
	d.textX = d.x + DIALOGUE_TEXT_INSET
	d.textY1 = d.y + 4
	d.textY2 = d.y + 28
	d.maxTextW = d.w - DIALOGUE_TEXT_INSET * 2
	if d.maxTextW < 16 then d.maxTextW = 16 end
	return d
end

-- Shared compact-overlay text/banner placement helper. Given the source
-- view-space bounds of a text group (e.g. spell/bomb bar+name union), fits it
-- inside the uncovered playfield strip when active (scale down only when it
-- cannot fit at source width/height, never clip), preserves the horizontal
-- animation offset relative to refX, keeps source vertical motion, and
-- clamps the whole group inside the strip. Windowed/wide layouts return an
-- inactive identity transform (exact source coordinates).
function SU.fitTextGroup(area, left, top, right, bottom, refX, out)
	out = out or {}
	local w, h = right - left, bottom - top
	local srcCX, srcCY = (left + right) / 2, (top + bottom) / 2
	out.srcCX, out.srcCY = srcCX, srcCY
	if not area or not area.active then
		out.active = false
		out.scale = 1
		out.cx, out.cy = srcCX, srcCY
		out.left, out.top, out.right, out.bottom = left, top, right, bottom
		out.clamped = false
		return out
	end
	local k = 1
	if w > area.w and w > 0 then k = area.w / w end
	if h > area.h and h > 0 then
		local kh = area.h / h
		if kh < k then k = kh end
	end
	local minCX = area.x + (w * k) / 2
	local maxCX = area.right - (w * k) / 2
	if maxCX < minCX then
		minCX = (area.x + area.right) / 2
		maxCX = minCX
	end
	local minCY = area.y + (h * k) / 2
	local maxCY = area.bottom - (h * k) / 2
	if maxCY < minCY then
		minCY = (area.y + area.bottom) / 2
		maxCY = minCY
	end
	local targetCX
	if refX then
		targetCX = area.x + area.w / 2 + k * (srcCX - refX)
	else
		targetCX = area.x + area.w / 2
	end
	if targetCX < minCX then targetCX = minCX
	elseif targetCX > maxCX then targetCX = maxCX end
	local targetCY = srcCY
	if targetCY < minCY then targetCY = minCY
	elseif targetCY > maxCY then targetCY = maxCY end
	out.active = true
	out.scale = k
	out.cx, out.cy = targetCX, targetCY
	out.left = targetCX - (w * k) / 2
	out.top = targetCY - (h * k) / 2
	out.right = targetCX + (w * k) / 2
	out.bottom = targetCY + (h * k) / 2
	out.clamped = true
	return out
end

-- Compute the current frame/playfield/HUD/overlay/chrome rectangles in
-- UIParent coordinates (origin bottom-left, y up). Windowed mode fits the
-- 656x576 logical frame at 96% of UIParent unchanged. Fullscreen mode makes
-- the 4:3 main game area (the 384x448 playfield) dominate the display: its
-- uniform scale fills the height/width available between slim header/footer
-- bars, the HUD column is laid out beside it in the remaining horizontal
-- area (or overlaid as a translucent compact panel when the screen is too
-- narrow), and the menu/panel overlay is independently contain-scaled and
-- centered between the bars. All transforms preserve aspect (no stretching).
function SU.layoutMetrics()
	local pw, ph = SU.uiSize()
	local fs = T.Settings and T.Settings.GetPlayFullscreen and T.Settings.GetPlayFullscreen() and true or false
	if not pw or not ph then pw, ph = FRAME_W, FRAME_H end
	local winScale = min(pw * LAYOUT_MARGIN / FRAME_W, ph * LAYOUT_MARGIN / FRAME_H)
	if winScale < 0.25 then winScale = 0.25 end
	if winScale > 8 then winScale = 8 end
	winScale = floor(winScale * 1000 + 0.5) / 1000
	local function makeRect(left, topFromTop, width, height, scale, logicalW, logicalH)
		return {
			left = left, bottom = ph - (topFromTop + height),
			width = width, height = height,
			right = left + width, top = ph - topFromTop,
			scale = scale or 1,
			logicalW = logicalW, logicalH = logicalH,
		}
	end
	if not fs then
		local fw, fh = FRAME_W * winScale, FRAME_H * winScale
		local fl, fb = (pw - fw) / 2, (ph - fh) / 2
		local ftop = ph - (fb + fh)
		local frameRect = {
			left = fl, bottom = fb, width = fw, height = fh,
			right = fl + fw, top = fb + fh, scale = winScale,
			logicalW = FRAME_W, logicalH = FRAME_H,
		}
		local contentRect = {
			left = fl, bottom = fb, width = fw, height = fh,
			right = fl + fw, top = fb + fh, scale = winScale,
			logicalW = FRAME_W, logicalH = FRAME_H,
		}
		local viewRect = makeRect(fl + 8 * winScale, ftop + 34 * winScale,
			VIEW_W * winScale, VIEW_H * winScale, winScale, VIEW_W, VIEW_H)
		local playfieldRect = makeRect(fl + (8 + PF_X) * winScale, ftop + (34 + PF_Y) * winScale,
			PF_W * winScale, PF_H * winScale, winScale, PF_W, PF_H)
		local hudRect = makeRect(fl + (8 + HUD_X) * winScale, ftop + 34 * winScale,
			208 * winScale, 480 * winScale, winScale, 208, 480)
		local charRect = makeRect(fl + (8 + HUD_X) * winScale, ftop + 34 * winScale,
			208 * winScale, 480 * winScale, winScale, 208, 480)
		local overlayRect = makeRect(fl + 8 * winScale, ftop + 34 * winScale,
			VIEW_W * winScale, VIEW_H * winScale, winScale, VIEW_W, VIEW_H)
		local headerRect = makeRect(fl, ftop, FRAME_W * winScale, 34 * winScale, winScale, FRAME_W, 34)
		local footerRect = makeRect(fl, ftop + 514 * winScale, FRAME_W * winScale, 62 * winScale, winScale, FRAME_W, 62)
		local result = {
			fullscreen = false,
			uiW = pw, uiH = ph,
			windowScale = winScale,
			contentScale = winScale,
			chromeScale = winScale,
			playfieldScale = winScale,
			overlayScale = winScale,
			hudScale = winScale,
			charScale = winScale,
			hudOverlay = false,
			charOverlay = false,
			sideColumns = false,
			hudTwoColumn = false,
			frame = frameRect, content = contentRect, view = viewRect,
			playfield = playfieldRect, hud = hudRect, char = charRect,
			overlay = overlayRect, header = headerRect, footer = footerRect,
			bars = { left = 0, right = 0, bottom = 0, top = 0 },
		}
		result.textArea = computeTextArea(result)
		result.dialogue = computeDialogueLayout(result, result.textArea)
		return result
	end
	-- Fullscreen: NO full-width header/footer bars. The 384x448 playfield
	-- fills the full screen height (width-limited screens center it both
	-- ways) and is centered horizontally. The leftover left/right regions
	-- are full-height side panels: left character identity card and right
	-- stats/controls/chrome panel. On narrow/portrait/square screens compact
	-- translucent character, HUD and chrome cards sit inside the playfield.
	local chromeScale = ph / 1080 * 0.78
	if chromeScale < 0.62 then chromeScale = 0.62 end
	if chromeScale > 1.25 then chromeScale = 1.25 end
	chromeScale = floor(chromeScale * 1000 + 0.5) / 1000
	local availH = ph
	if availH < 1 then availH = 1 end
	local pfScale = min(availH / PF_H, pw / PF_W)
	if pfScale <= 0 then pfScale = 0.0001 end
	local pfW, pfH = PF_W * pfScale, PF_H * pfScale
	local pfLeft = (pw - pfW) / 2
	local pfTop = (availH - pfH) / 2
	local pfRight = pfLeft + pfW
	local sideW = pfLeft
	local sideThreshold = max(120, 0.70 * 208 * pfScale)
	local side = sideW >= sideThreshold
	local margin = max(2, floor(6 * chromeScale))
	local hudLeft, hudTop, hudW, hudH, hudScale, hudOverlay, hudLogicalW, hudLogicalH
	local charLeft, charTop, charW, charH, charScale, charOverlay, charLogicalW, charLogicalH
	local chromeLeft, chromeTop, chromeW, chromeH, chromeScaleVal, chromeOverlay, chromeLogicalW, chromeLogicalH
	local hudTwoColumn = false
	if side then
		hudOverlay = false
		charOverlay = false
		if sideW < 1 then sideW = 1 end
		local colScale = min(pfScale, sideW / 208)
		if colScale <= 0 then colScale = 0.01 end
		hudScale = colScale
		charScale = colScale
		-- Side panels span the full screen height with no chrome bars.
		hudLeft = pw - sideW
		hudTop = 0
		hudW = sideW
		hudH = availH
		hudLogicalW = sideW / colScale
		hudLogicalH = availH / colScale
		charLeft = 0
		charTop = 0
		charW = sideW
		charH = availH
		charLogicalW = sideW / colScale
		charLogicalH = availH / colScale
		-- Chrome widgets live directly inside the right side panel area.
		chromeOverlay = false
		chromeScaleVal = colScale
		chromeLeft, chromeTop, chromeW, chromeH = hudLeft, hudTop, hudW, hudH
		chromeLogicalW, chromeLogicalH = hudLogicalW, hudLogicalH
	else
		hudOverlay = true
		charOverlay = true
		hudScale = min(pfScale * 0.72, (pfW * 0.55) / 208, (pfH * 0.62) / 448)
		if hudScale < 0.2 then hudScale = 0.2 end
		hudLogicalW = 208
		hudLogicalH = 448
		hudW = 208 * hudScale
		hudH = 448 * hudScale
		hudLeft = pfLeft + pfW - margin - hudW
		local cardTop = pfTop + margin
		hudTop = cardTop
		charScale = hudScale
		charLogicalW = 208
		charLogicalH = 272
		charW = 208 * charScale
		charH = 272 * charScale
		charLeft = pfLeft + margin
		charTop = cardTop
		-- Compact chrome card docked below the HUD card in the top-right
		-- column (never a full-width strip, clear of the bottom player area).
		chromeOverlay = true
		chromeLogicalW, chromeLogicalH = 208, 168
		chromeScaleVal = hudScale
		local availBelow = (pfTop + pfH - margin) - (hudTop + hudH + margin)
		if availBelow > 0 then
			local fitH = availBelow / chromeLogicalH
			if fitH < chromeScaleVal then chromeScaleVal = fitH end
		end
		if chromeScaleVal < 0.15 then chromeScaleVal = 0.15 end
		chromeW = chromeLogicalW * chromeScaleVal
		chromeH = chromeLogicalH * chromeScaleVal
		chromeLeft = hudLeft + hudW - chromeW
		chromeTop = hudTop + hudH + margin
	end
	-- Card/panel overlay is keep within the centered playfield footprint so
	-- menus/panels never cover the full-height side panels or chrome.
	local overlayScale = min(pfW / VIEW_W, availH / VIEW_H)
	if overlayScale <= 0 then overlayScale = 0.0001 end
	local ovW, ovH = VIEW_W * overlayScale, VIEW_H * overlayScale
	local ovLeft = pfLeft + (pfW - ovW) / 2
	local ovTop = pfTop + (pfH - ovH) / 2
	local viewX = pfLeft - PF_X * pfScale
	local viewY = pfTop - PF_Y * pfScale
	local frameRect = {
		left = 0, bottom = 0, width = pw, height = ph,
		right = pw, top = ph, scale = 1, logicalW = pw, logicalH = ph,
	}
	local contentRect = {
		left = 0, bottom = 0, width = pw, height = ph,
		right = pw, top = ph, scale = 1, logicalW = pw, logicalH = ph,
	}
	local function zeroRect()
		return {
			left = 0, bottom = 0, width = 0, height = 0,
			right = 0, top = 0, scale = 1, logicalW = 0, logicalH = 0,
			hidden = true,
		}
	end
	local result = {
		fullscreen = true,
		uiW = pw, uiH = ph,
		windowScale = winScale,
		contentScale = pfScale,
		playfieldScale = pfScale,
		overlayScale = overlayScale,
		hudScale = hudScale,
		charScale = charScale,
		chromeScale = chromeScaleVal,
		chromeOverlay = chromeOverlay,
		chromeLogicalW = chromeLogicalW,
		chromeLogicalH = chromeLogicalH,
		hudOverlay = hudOverlay,
		charOverlay = charOverlay,
		sideColumns = side,
		hudTwoColumn = hudTwoColumn,
		frame = frameRect, content = contentRect,
		view = makeRect(viewX, viewY, VIEW_W * pfScale, VIEW_H * pfScale, pfScale, VIEW_W, VIEW_H),
		playfield = makeRect(pfLeft, pfTop, pfW, pfH, pfScale, PF_W, PF_H),
		hud = makeRect(hudLeft, hudTop, hudW, hudH, hudScale, hudLogicalW, hudLogicalH),
		char = makeRect(charLeft, charTop, charW, charH, charScale, charLogicalW, charLogicalH),
		chrome = makeRect(chromeLeft, chromeTop, chromeW, chromeH, chromeScaleVal, chromeLogicalW, chromeLogicalH),
		overlay = makeRect(ovLeft, ovTop, ovW, ovH, overlayScale, VIEW_W, VIEW_H),
		header = zeroRect(),
		footer = zeroRect(),
		bars = { left = 0, right = 0, bottom = 0, top = 0 },
	}
	result.textArea = computeTextArea(result)
	result.dialogue = computeDialogueLayout(result, result.textArea)
	return result
end

-- HUD column label layout. Windowed positions are the original 0.22/0.70
-- logical coordinates and never change. Fullscreen side mode lays out the
-- right stats/help panel as a single column spread across the full panel
-- height (the left side is the character card), and the compact overlay HUD
-- uses a padded single column inside its 208x448 logical box on narrow
-- screens.
SU.HUD_WINDOWED_POS = {
	title = { 0, -24 }, sub = { 0, -50 }, scoreCaption = { 0, -86 },
	score = { 0, -102 }, high = { 0, -124 }, lives = { 0, -142 },
	power = { 0, -164 }, graze = { 0, -186 }, continues = { 0, -204 },
	boss = { 0, -224 }, spell = { 0, -246 }, hint1 = { 0, -330 },
	hint2 = { 0, -348 }, hint3 = { 0, -366 }, hint4 = { 0, -384 },
	hintMouse = { 0, -402 },
}
SU.HUD_EXTRA_WIDGETS = { "controlsCaption", "statusCaption", "hint5", "hint6" }
SU.hudVisibleWanted = false

-- Fullscreen right side panel layout (single shared coordinate system for
-- the HUD stats/controls labels and the chrome widgets that moved out of the
-- removed header/footer bars: title, badge, 3x3 footer buttons, status and
-- FPS). Minimum logical height is 448; taller 16:10 panels absorb spare
-- height in the gap above the bottom-anchored button/status/FPS block.
SU.sidePanelMetrics = function(m)
	local logicalW = (m and m.hud and m.hud.logicalW) or 208
	local logicalH = (m and m.hud and m.hud.logicalH) or 448
	local safeTop = 8
	local safeBottom = logicalH - 8
	if safeBottom < safeTop + 200 then safeBottom = safeTop + 200 end
	local pad = logicalW >= 300 and 30 or 14
	local contentW = logicalW - pad * 2
	local top = safeTop
	local y = {
		headerTitle = top,
		headerBadge = top + 18,
		title = top + 31,
		sub = top + 49,
		rule = top + 64,
		scoreCaption = top + 67,
		score = top + 79,
		high = top + 100,
		lives = top + 112,
		power = top + 126,
		graze = top + 140,
		sep = top + 153.5,
		statusCaption = top + 157,
		boss = top + 169,
		spell = top + 183,
		controlsCaption = top + 199,
		hint1 = top + 212,
	}
	local hintStep = 12
	local fpsTop = safeBottom - 11
	local statusH = 44
	local statusTop = fpsTop - 4 - statusH
	local btnGap = 3
	local btnH = 22
	local btnRows = 3
	local btnTop = statusTop - 5 - (btnH * btnRows + btnGap * (btnRows - 1))
	return {
		logicalW = logicalW, logicalH = logicalH,
		safeTop = safeTop, safeBottom = safeBottom,
		pad = pad, contentW = contentW, y = y, hintStep = hintStep,
		fpsTop = fpsTop, statusTop = statusTop, statusH = statusH,
		btnTop = btnTop, btnH = btnH, btnGap = btnGap, btnRows = btnRows,
	}
end

SU.applyHudLayout = function(m)
	local H = SU.layout.hud
	if not H or not hud or not hud.title then return end
	local pos = {}
	local pad, ruleY, sepY
	if not m.fullscreen then
		for name, p in pairs(SU.HUD_WINDOWED_POS) do pos[name] = { p[1], p[2] } end
		SU.layout.hudTwoColumn = false
	elseif m.hudOverlay then
		pad = 8
		pos = {
			title = { pad, -28 }, sub = { pad, -54 }, scoreCaption = { pad, -90 },
			score = { pad, -106 }, high = { pad, -128 }, lives = { pad, -146 },
			power = { pad, -168 }, graze = { pad, -190 }, continues = { pad, -208 },
			boss = { pad, -226 }, spell = { pad, -248 }, hint1 = { pad, -326 },
			hint2 = { pad, -344 }, hint3 = { pad, -362 }, hint4 = { pad, -380 },
			hintMouse = { pad, -398 },
		}
		SU.layout.hudTwoColumn = false
	else
		-- Fullscreen side stats/controls column sharing the panel with the
		-- moved chrome widgets (title/badge/buttons/status/FPS).
		local sp = SU.sidePanelMetrics(m)
		local y = sp.y
		pad = sp.pad
		ruleY = y.rule
		sepY = y.sep
		local hintStep = sp.hintStep
		pos = {
			title = { pad, -y.title }, sub = { pad, -y.sub },
			scoreCaption = { pad, -y.scoreCaption }, score = { pad, -y.score },
			high = { pad, -y.high }, lives = { pad, -y.lives },
			power = { pad, -y.power }, graze = { pad, -y.graze },
			statusCaption = { pad, -y.statusCaption },
			boss = { pad, -y.boss }, spell = { pad, -y.spell },
			controlsCaption = { pad, -y.controlsCaption },
			hint1 = { pad, -y.hint1 },
			hint2 = { pad, -(y.hint1 + hintStep) },
			hint3 = { pad, -(y.hint1 + hintStep * 2) },
			hint4 = { pad, -(y.hint1 + hintStep * 3) },
			hint5 = { pad, -(y.hint1 + hintStep * 4) },
			hint6 = { pad, -(y.hint1 + hintStep * 5) },
			hintMouse = { pad, -(y.hint1 + hintStep * 6) },
		}
		SU.layout.hudTwoColumn = false
	end
	for name, p in pairs(pos) do
		local fs = hud[name]
		if fs then
			fs:ClearAllPoints()
			fs:SetPoint("TOPLEFT", H, "TOPLEFT", p[1], p[2])
		end
	end
	-- Fullscreen side panel is vertically packed; place the continues counter
	-- right-aligned on the STATUS caption row so it never overlaps any HUD or
	-- chrome widget. Windowed/overlay use the dedicated row between graze and
	-- boss (already anchored above).
	if hud.continues and m.fullscreen and not m.hudOverlay then
		local sp = SU.sidePanelMetrics(m)
		hud.continues:ClearAllPoints()
		hud.continues:SetPoint("TOPRIGHT", H, "TOPRIGHT", -sp.pad, -sp.y.statusCaption)
	end
	local decor = SU.hudDecor
	if decor and m.fullscreen and not m.hudOverlay then
		local contentW = max(40, (m.hud.logicalW or 208) - pad * 2)
		if decor.rule then
			decor.rule:ClearAllPoints()
			decor.rule:SetPoint("TOPLEFT", H, "TOPLEFT", pad, -(ruleY or 0))
			decor.rule:SetSize(contentW, 1.5)
		end
		if decor.divider then
			decor.divider:ClearAllPoints()
			decor.divider:SetPoint("TOPLEFT", H, "TOPLEFT", pad, -(sepY or 0))
			decor.divider:SetSize(contentW, 1.5)
		end
	end
end

-- Chrome widgets moved from the removed fullscreen header/footer bars into
-- the right side panel (or a compact card below the HUD card on narrow
-- screens). Kept in SU.chrome so no new top-level locals are added.
SU.chrome = {
	mode = "windowed",
	title = nil, badge = nil, status = nil, fps = nil,
	buttons = {}, layout = nil, contentW = nil,
}
SU.CHROME_BUTTON_KEYS = {
	"pause", "restart", "close", "slots", "settings",
	"replays", "music", "ending", "board",
}
SU.CHROME_BUTTON_WINDOWED = {
	pause = { x = 8, top = 26, w = 70, h = 28 },
	restart = { x = 80, top = 26, w = 76, h = 28 },
	close = { x = 158, top = 26, w = 62, h = 28 },
	slots = { x = 222, top = 26, w = 62, h = 28 },
	settings = { x = 286, top = 26, w = 76, h = 28 },
	replays = { x = 364, top = 26, w = 72, h = 28 },
	music = { x = 438, top = 26, w = 64, h = 28 },
	ending = { x = 504, top = 26, w = 64, h = 28 },
	board = { x = 572, top = 26, w = 56, h = 28 },
}

SU.updateHeaderTitle = function()
	if not E.headerTitle then return end
	local full = SU.headerTitleFull or E.headerTitle:GetText() or ""
	local C = SU.chrome
	if C and C.mode and C.mode ~= "windowed" and C.contentW then
		setText(E.headerTitle, SU.fitText(full, C.contentW, "GameFontNormalLarge"))
	else
		setText(E.headerTitle, full)
	end
end

SU.applyChromeLayout = function(m)
	local C = SU.chrome
	local chromeFrame = SU.layout.chrome
	local headerBar, footerBar = SU.layout.header, SU.layout.footer
	local title, badge, status, fps = C.title, C.badge, C.status, C.fps
	local buttons = C.buttons or {}
	if not chromeFrame or not title then return end
	local function attach(w, parent)
		if not w or not parent then return end
		local shown = true
		if fps and w == fps then shown = SU.fps.shown == true end
		w:ClearAllPoints()
		if w.SetParent then w:SetParent(parent) end
		if w.SetFrameLevel then w:SetFrameLevel(parent:GetFrameLevel() + 1) end
		if shown then w:Show() else w:Hide() end
	end
	if not m.fullscreen then
		C.mode = "windowed"
		C.contentW = nil
		C.layout = { mode = "windowed" }
		chromeFrame:Hide()
		if SU.layout.chromeBg then SU.layout.chromeBg:Hide() end
		attach(title, headerBar)
		attach(badge, headerBar)
		attach(status, footerBar)
		attach(fps, footerBar)
		if title and headerBar then
			title:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 12, -10)
			title:SetWidth(0)
			title:SetHeight(0)
		end
		if badge and headerBar then
			badge:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", -12, -11)
			badge:SetWidth(0)
			badge:SetHeight(0)
		end
		if status and footerBar then
			status:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 9, -5)
			status:SetWidth(0)
			status:SetHeight(0)
			if status.SetWordWrap then pcall(status.SetWordWrap, status, false) end
		end
		if fps and footerBar then
			fps:SetPoint("TOPRIGHT", footerBar, "TOPRIGHT", -12, 8)
			fps:SetWidth(0)
			fps:SetHeight(0)
		end
		for i = 1, #SU.CHROME_BUTTON_KEYS do
			local key = SU.CHROME_BUTTON_KEYS[i]
			local b = buttons[key]
			local spec = SU.CHROME_BUTTON_WINDOWED[key]
			attach(b, footerBar)
			if b and spec and footerBar then
				b:SetSize(spec.w, spec.h)
				b:SetPoint("TOPLEFT", footerBar, "TOPLEFT", spec.x, -spec.top)
			end
		end
		SU.updateHeaderTitle()
		return
	end
	local overlayMode = m.chromeOverlay == true
	local logicalW, logicalH, pad, contentW
	local yTitle, yBadge, yStatus, yFps, statusH
	local btnTop, btnH, btnGap, btnRows
	if overlayMode then
		C.mode = "overlay"
		logicalW = m.chromeLogicalW or 208
		logicalH = m.chromeLogicalH or 164
		pad = 12
		contentW = logicalW - pad * 2
		yTitle, yBadge = 5, 23
		btnTop, btnH, btnGap, btnRows = 37, 20, 2, 3
		yStatus, statusH = 103, 44
		yFps = 150
	else
		C.mode = "side"
		local sp = SU.sidePanelMetrics(m)
		logicalW, logicalH = sp.logicalW, sp.logicalH
		pad, contentW = sp.pad, sp.contentW
		yTitle = sp.y.headerTitle
		yBadge = sp.y.headerBadge
		btnTop, btnH, btnGap, btnRows = sp.btnTop, sp.btnH, sp.btnGap, sp.btnRows
		yStatus, statusH = sp.statusTop, sp.statusH
		yFps = sp.fpsTop
	end
	C.contentW = contentW
	chromeFrame:Show()
	if SU.layout.chromeBg then
		if overlayMode then
			SU.layout.chromeBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			SU.layout.chromeBg:Show()
		else
			SU.layout.chromeBg:Hide()
		end
	end
	attach(title, chromeFrame)
	attach(badge, chromeFrame)
	attach(status, chromeFrame)
	attach(fps, chromeFrame)
	if title then
		title:SetWidth(contentW)
		title:SetHeight(0)
		title:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yTitle)
	end
	if badge then
		badge:SetWidth(contentW)
		badge:SetHeight(0)
		badge:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yBadge)
	end
	if status then
		status:SetWidth(contentW)
		status:SetHeight(statusH)
		if status.SetWordWrap then pcall(status.SetWordWrap, status, true) end
		status:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yStatus)
	end
	if fps then
		fps:SetWidth(contentW)
		fps:SetHeight(0)
		fps:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", pad, -yFps)
	end
	local layout = {
		mode = C.mode, logicalW = logicalW, logicalH = logicalH,
		pad = pad, contentW = contentW, buttons = {},
		title = { x = pad, y = yTitle, w = contentW, h = 17 },
		badge = { x = pad, y = yBadge, w = contentW, h = 11 },
		status = { x = pad, y = yStatus, w = contentW, h = statusH },
		fps = { x = pad, y = yFps, w = contentW, h = 11 },
	}
	local colW = (contentW - btnGap * 2) / 3
	for i = 1, #SU.CHROME_BUTTON_KEYS do
		local key = SU.CHROME_BUTTON_KEYS[i]
		local b = buttons[key]
		local col = (i - 1) % 3
		local row = floor((i - 1) / 3)
		local x = pad + col * (colW + btnGap)
		local y = btnTop + row * (btnH + btnGap)
		attach(b, chromeFrame)
		if b then
			b:SetSize(colW, btnH)
			b:SetPoint("TOPLEFT", chromeFrame, "TOPLEFT", x, -y)
		end
		layout.buttons[key] = { x = x, y = y, w = colW, h = btnH }
	end
	C.layout = layout
	SU.updateHeaderTitle()
end

-- Left character card layout. Side mode centers a group (caption, face
-- portrait from the shared Reimu/Marisa face sheet, big character name,
-- shot type/description, difficulty and bomb) vertically inside the full
-- left panel; narrow overlay mode uses a compact 208x272 card at the top
-- left of the centered playfield.
SU.applyCharLayout = function(m)
	local C = SU.layout.char
	local ui = SU.charUI
	if not C or not ui or not ui.name then return end
	if not m.fullscreen then return end
	local scale = m.char.scale > 0 and m.char.scale or 1
	local logicalW = m.char.logicalW or 208
	local logicalH = m.char.logicalH or 448
	local safeTop, safeBottom
	if m.charOverlay then
		safeTop, safeBottom = 8, logicalH - 8
	else
		-- Side panel already spans the safe area between the chrome bars.
		safeTop = 8
		safeBottom = logicalH - 8
	end
	if safeBottom < safeTop + 160 then safeBottom = safeTop + 160 end
	local usable = safeBottom - safeTop
	local pad = logicalW >= 300 and 30 or 12
	local contentW = logicalW - pad * 2
	local portraitH
	if m.charOverlay then
		portraitH = 128
	else
		portraitH = min(usable * 0.58, contentW * 1.6)
	end
	if portraitH < 96 then portraitH = 96 end
	local portraitW = portraitH / 2
	if portraitW > contentW * 0.82 then
		portraitW = contentW * 0.82
		portraitH = portraitW * 2
	end
	local gap1 = m.charOverlay and 5 or 8
	local gap2 = m.charOverlay and 6 or 10
	local captionH = 11
	local textH = 103
	local totalH = captionH + gap1 + portraitH + gap2 + textH
	local top = safeTop + (usable - totalH) / 2
	local captionY = top
	local portraitTop = captionY + captionH + gap1
	local nameY = portraitTop + portraitH + gap2
	local fullY = nameY + 22
	local shotY = fullY + 21
	local descY = shotY + 15
	local diffY = descY + 19
	local bombY = diffY + 15
	local function place(fs, y)
		if not fs then return end
		fs:ClearAllPoints()
		fs:SetPoint("TOP", C, "TOP", 0, -y)
	end
	place(ui.caption, captionY)
	place(ui.name, nameY)
	place(ui.fullName, fullY)
	place(ui.shot, shotY)
	place(ui.shotDesc, descY)
	place(ui.diff, diffY)
	place(ui.bomb, bombY)
	if ui.portraitBg then
		ui.portraitBg:ClearAllPoints()
		ui.portraitBg:SetPoint("TOP", C, "TOP", 0, -(portraitTop - 4))
		ui.portraitBg:SetSize(portraitW + 8, portraitH + 8)
	end
	if ui.portrait then
		ui.portrait:ClearAllPoints()
		ui.portrait:SetPoint("TOP", C, "TOP", 0, -portraitTop)
		ui.portrait:SetSize(portraitW, portraitH)
	end
	SU.layout.charPortrait = {
		top = portraitTop, width = portraitW, height = portraitH,
	}
end

-- Apply the computed dialogue box/text layout to the actual box texture and
-- publish it for the dialogue renderer. Windowed/side layouts use the source
-- coordinates; compact fullscreen overlays rebase the box right of the
-- character card into the uncovered playfield strip.
SU.applyDialogueLayout = function(m)
	local d = (m and m.dialogue) or {
		x = DIALOGUE_BASE_X, y = DIALOGUE_BASE_Y,
		w = DIALOGUE_BASE_W, h = DIALOGUE_BASE_H,
		textX = DIALOGUE_BASE_X + DIALOGUE_TEXT_INSET,
		textY1 = 388, textY2 = 412,
		maxTextW = DIALOGUE_BASE_W - DIALOGUE_TEXT_INSET * 2,
		shifted = false,
	}
	SU.dialogueLayout = {
		x = d.x, y = d.y, w = d.w, h = d.h,
		textX = d.textX, textY1 = d.textY1, textY2 = d.textY2,
		maxTextW = d.maxTextW, shifted = d.shifted == true,
	}
	local box = E.dialogueBox
	if box then
		local parent = E.dialogueLayer or E.uiLayer
		local boxH = d.h
		if SU.dialogueBoxShown and SU.dialogueBoxH then
			boxH = SU.dialogueBoxH
			if boxH > d.h then boxH = d.h end
		end
		box:ClearAllPoints()
		box:SetPoint("TOPLEFT", parent, "TOPLEFT", d.x, -d.y)
		box:SetSize(d.w, boxH)
		SU.dialogueBoxW = d.w
		if SU.dialogueBoxShown then SU.dialogueBoxH = boxH end
	end
	if E.dialogueText then
		E.dialogueText:ClearAllPoints()
		E.dialogueText:SetPoint("CENTER", box or E.uiLayer, "CENTER", 0, 0)
	end
end

SU.syncHudDecor = function()
	local fs = SU.layout.fullscreen == true
	local side = fs and SU.layout.sideColumns == true
	local wanted = SU.hudVisibleWanted == true
	local decor = SU.hudDecor
	if decor then
		if decor.rule then
			if fs and side and wanted then decor.rule:Show() else decor.rule:Hide() end
		end
		if decor.divider then
			if fs and side and wanted then decor.divider:Show() else decor.divider:Hide() end
		end
	end
	if hud then
		for i = 1, #SU.HUD_EXTRA_WIDGETS do
			local w = hud[SU.HUD_EXTRA_WIDGETS[i]]
			if w then
				if side and wanted then w:Show() else w:Hide() end
			end
		end
	end
	if SU.syncCharVisibility then SU.syncCharVisibility() end
end

SU.applyLayout = function()
	if not E.frame then return E.layoutScale end
	local m = SU.layoutMetrics()
	local L = SU.layout
	L.fullscreen = m.fullscreen
	L.windowScale = m.windowScale
	L.contentScale = m.contentScale
	L.chromeScale = m.chromeScale
	L.playfieldScale = m.playfieldScale
	L.overlayScale = m.overlayScale
	L.hudScale = m.hudScale
	L.charScale = m.charScale
	L.hudOverlay = m.hudOverlay
	L.charOverlay = m.charOverlay
	L.sideColumns = m.sideColumns == true
	L.hudTwoColumn = m.hudTwoColumn == true
	local ta = m.textArea or { active = false, x = PF_X, y = PF_Y, w = PF_W, h = PF_H,
		right = PF_X + PF_W, bottom = PF_Y + PF_H, stripX = PF_X, stripW = PF_W,
		stripRight = PF_X + PF_W, belowY = PF_Y, belowH = PF_H }
	SU.textAreaLayout = {
		active = ta.active == true,
		x = ta.x, y = ta.y, w = ta.w, h = ta.h,
		right = ta.right, bottom = ta.bottom,
		stripX = ta.stripX, stripW = ta.stripW, stripRight = ta.stripRight,
		belowY = ta.belowY, belowH = ta.belowH,
		char = ta.char and {
			x = ta.char.x, y = ta.char.y, right = ta.char.right,
			bottom = ta.char.bottom, w = ta.char.w, h = ta.char.h,
		} or nil,
	}
	local win = L.window
	local headerBar, footerBar, hudCol, charCol, chromeFrame = L.header, L.footer, L.hud, L.char, L.chrome
	if m.fullscreen then
		E.layoutScale = m.playfieldScale
		if E.frame.SetClampedToScreen then E.frame:SetClampedToScreen(false) end
		E.frame:ClearAllPoints()
		E.frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
		E.frame:SetSize(m.uiW, m.uiH)
		E.frame:SetScale(1)
		if win then
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", E.frame, "TOPLEFT", 0, 0)
			win:SetSize(m.uiW, m.uiH)
			win:SetScale(1)
		end
		if E.view and win then
			local v = m.view
			-- WoW multiplies SetPoint offsets by the frame's own effective
			-- scale, so divide the physical UIParent offset by that scale to
			-- land the scaled container at the exact layout rect.
			local vs = v.scale > 0 and v.scale or 1
			E.view:ClearAllPoints()
			E.view:SetPoint("TOPLEFT", win, "TOPLEFT", v.left / vs, -(m.uiH - v.top) / vs)
			E.view:SetSize(VIEW_W, VIEW_H)
			E.view:SetScale(vs)
		end
		if hudCol and win then
			local h = m.hud
			local hs = h.scale > 0 and h.scale or 1
			hudCol:ClearAllPoints()
			hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", h.left / hs, -(m.uiH - h.top) / hs)
			hudCol:SetSize(h.logicalW, h.logicalH)
			hudCol:SetScale(hs)
		end
		if charCol and win then
			local ch = m.char
			local cs = ch.scale > 0 and ch.scale or 1
			charCol:ClearAllPoints()
			charCol:SetPoint("TOPLEFT", win, "TOPLEFT", ch.left / cs, -(m.uiH - ch.top) / cs)
			charCol:SetSize(ch.logicalW, ch.logicalH)
			charCol:SetScale(cs)
			charCol:Show()
		end
		if L.hudBg then
			if m.hudOverlay then
				L.hudBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			else
				L.hudBg:SetColorTexture(0.023, 0.026, 0.039, 0.96)
			end
		end
		if L.charBg then
			if m.charOverlay then
				L.charBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
			else
				L.charBg:SetColorTexture(0.023, 0.026, 0.039, 0.96)
			end
		end
		if E.overlay and win then
			local o = m.overlay
			local os = o.scale > 0 and o.scale or 1
			E.overlay:ClearAllPoints()
			E.overlay:SetPoint("TOPLEFT", win, "TOPLEFT", o.left / os, -(m.uiH - o.top) / os)
			E.overlay:SetSize(VIEW_W, VIEW_H)
			E.overlay:SetScale(os)
		end
		if chromeFrame and win then
			local ch = m.chrome
			local cs = ch.scale > 0 and ch.scale or 1
			chromeFrame:ClearAllPoints()
			chromeFrame:SetPoint("TOPLEFT", win, "TOPLEFT", ch.left / cs, -(m.uiH - ch.top) / cs)
			chromeFrame:SetSize(ch.logicalW, ch.logicalH)
			chromeFrame:SetScale(cs)
			chromeFrame:Show()
		end
		-- No full-width header/footer bars in fullscreen: hide the frames
		-- and their backgrounds, remove their anchors/sizes, and move every
		-- child widget into the right side panel or compact overlay card.
		if headerBar then
			headerBar:ClearAllPoints()
			headerBar:SetSize(0, 0)
			headerBar:Hide()
		end
		if footerBar then
			footerBar:ClearAllPoints()
			footerBar:SetSize(0, 0)
			footerBar:Hide()
		end
		if L.headerBg then L.headerBg:Hide() end
		if L.headerAccent then L.headerAccent:Hide() end
		if L.footerBg then L.footerBg:Hide() end
		if SU.overlayBackdrop then
			SU.overlayBackdrop:ClearAllPoints()
			SU.overlayBackdrop:SetAllPoints(E.overlay)
		end
		SU.applyHudLayout(m)
		SU.applyCharLayout(m)
		SU.applyDialogueLayout(m)
		SU.applyChromeLayout(m)
		if SU.applyChatToastLayout then SU.applyChatToastLayout(m) end
		SU.syncHudDecor()
		if L.frameBg then L.frameBg:Show() end
	else
		E.layoutScale = m.windowScale
		if E.frame.SetClampedToScreen then E.frame:SetClampedToScreen(true) end
		E.frame:ClearAllPoints()
		E.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		E.frame:SetSize(FRAME_W, FRAME_H)
		E.frame:SetScale(m.windowScale)
		if win then
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", E.frame, "TOPLEFT", 0, 0)
			win:SetSize(FRAME_W, FRAME_H)
			win:SetScale(1)
		end
		if E.view and win then
			E.view:ClearAllPoints()
			E.view:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
			E.view:SetSize(VIEW_W, VIEW_H)
			E.view:SetScale(1)
		end
		if hudCol and win then
			hudCol:ClearAllPoints()
			hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
			hudCol:SetSize(208, 480)
			hudCol:SetScale(1)
		end
		if charCol and win then
			charCol:ClearAllPoints()
			charCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
			charCol:SetSize(208, 480)
			charCol:SetScale(1)
			charCol:Hide()
		end
		if L.hudBg then L.hudBg:SetColorTexture(0.015, 0.016, 0.025, 1) end
		if L.charBg then L.charBg:SetColorTexture(0.015, 0.016, 0.025, 1) end
		if E.overlay and win then
			E.overlay:ClearAllPoints()
			E.overlay:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
			E.overlay:SetSize(VIEW_W, VIEW_H)
			E.overlay:SetScale(1)
		end
		if chromeFrame then
			chromeFrame:ClearAllPoints()
			chromeFrame:Hide()
		end
		if headerBar then
			headerBar:ClearAllPoints()
			headerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
			headerBar:SetSize(FRAME_W, 34)
			headerBar:SetScale(1)
			headerBar:Show()
		end
		if footerBar then
			footerBar:ClearAllPoints()
			footerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -514)
			footerBar:SetSize(FRAME_W, 62)
			footerBar:SetScale(1)
			footerBar:Show()
		end
		if L.headerBg then
			L.headerBg:SetColorTexture(0.085, 0.075, 0.095, 0.99)
			L.headerBg:Show()
		end
		if L.headerAccent then L.headerAccent:Show() end
		if L.footerBg then L.footerBg:Hide() end
		if SU.overlayBackdrop and E.overlay then
			SU.overlayBackdrop:ClearAllPoints()
			SU.overlayBackdrop:SetAllPoints(E.overlay)
		end
		SU.applyHudLayout(m)
		SU.applyCharLayout(m)
		SU.applyDialogueLayout(m)
		SU.applyChromeLayout(m)
		if SU.applyChatToastLayout then SU.applyChatToastLayout(m) end
		SU.syncHudDecor()
		if L.frameBg then L.frameBg:Hide() end
	end
	return E.layoutScale
end

-- Character card content (selected character/shot identity) and visibility.
SU.CHAR_PROFILES = {
	[0] = { name = "REIMU", full = "Reimu Hakurei", shotDesc = "Homing Amulets", bomb = "Fantasy Seal" },
	[1] = { name = "REIMU", full = "Reimu Hakurei", shotDesc = "Persuasion Needles", bomb = "Dream Seal" },
	[2] = { name = "MARISA", full = "Marisa Kirisame", shotDesc = "Magic Missiles", bomb = "Stardust Reverie" },
	[3] = { name = "MARISA", full = "Marisa Kirisame", shotDesc = "Orb Lasers", bomb = "Master Spark" },
}

SU.refreshCharPanel = function()
	local ui = SU.charUI
	if not ui then return end
	local char = tonumber(E.activeCharacter) or 0
	local st = tonumber(E.activeShotType) or 0
	local key = char * 2 + st
	local prof = SU.CHAR_PROFILES[key] or SU.CHAR_PROFILES[0]
	local sid = (E.stageData and E.stageData.id) or E.activeStageId or 1
	local modes = {}
	if SU.isReplayActive() then modes[#modes + 1] = "Replay" end
	if saveState.campaign == true or (E.sim == nil and SU.campaignMenuActive()) then modes[#modes + 1] = "Campaign" end
	if SU.practiceRunActive() then modes[#modes + 1] = "Practice" end
	local mode = #modes > 0 and ("  -  " .. table.concat(modes, "  -  ")) or ""
	setText(ui.caption, "CHARACTER")
	setText(ui.name, prof.name)
	setText(ui.fullName, prof.full)
	setText(ui.shot, shotName(char, st))
	setText(ui.shotDesc, prof.shotDesc)
	setText(ui.diff, difficultyName(sid) .. " difficulty" .. mode)
	setText(ui.bomb, "BOMB  -  " .. prof.bomb)
	-- Shared face sheet portrait (Reimu face00a / Marisa face01a, sprite 1,
	-- 128x256): loaded from the private data pack at runtime, never bundled.
	local faceKey = characterFaceKeys(char)[1]
	local path, u0, v0, u1, v1
	local sheets = stageSheets()
	local sheet = sheets and sheets[faceKey]
	local anmFiles = E.stageData and E.stageData.anmFiles
	local file = anmFiles and anmFiles[faceKey]
	if not file and E.data and E.data.shared and E.data.shared.anmFiles then
		file = E.data.shared.anmFiles[faceKey]
	end
	if sheet and file then
		local sp = file.sprites and (file.sprites[1] or file.sprites[0])
		if sp then
			local tw = file.width or SPRITE_SHEET
			local th = file.height or SPRITE_SHEET
			local rx = sp.x % tw
			local ry = sp.y % th
			u0, u1 = rx / tw, (rx + sp.w) / tw
			v0, v1 = ry / th, (ry + sp.h) / th
			if u1 > 1 and sp.w <= tw then u1 = 1 end
			if v1 > 1 and sp.h <= th then v1 = 1 end
			path = sheet.path
		end
	end
	if path then
		if ui.portraitPath ~= path then
			ui.portraitPath = path
			ui.portrait:SetTexture(path)
		end
		local tcKey = string.format("%.6f,%.6f,%.6f,%.6f", u0, v0, u1, v1)
		if ui.portraitTcKey ~= tcKey then
			ui.portraitTcKey = tcKey
			ui.portrait:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
		end
	else
		ui.portraitPath = nil
	end
	SU.charVisibleApplied = nil
	SU.syncCharVisibility()
end

SU.charVisibleApplied = nil
SU.syncCharVisibility = function()
	local ui = SU.charUI
	if not ui then return end
	local show = SU.layout.fullscreen == true and SU.hudVisibleWanted == true
	if SU.charVisibleApplied == show then return end
	SU.charVisibleApplied = show
	local widgets = { ui.caption, ui.name, ui.fullName, ui.shot, ui.shotDesc, ui.diff, ui.bomb }
	for i = 1, #widgets do
		local w = widgets[i]
		if w then
			if show then w:Show() else w:Hide() end
		end
	end
	if ui.portrait then
		if show and ui.portraitPath then ui.portrait:Show() else ui.portrait:Hide() end
	end
	if ui.portraitBg then
		if show and ui.portraitPath then ui.portraitBg:Show() else ui.portraitBg:Hide() end
	end
end

function Play.RefreshLayoutScale()
	if not E.frame then return E.layoutScale end
	local scale = SU.applyLayout()
	if SU.syncChatToast then SU.syncChatToast() end
	if SU.applyEndingLayout then SU.applyEndingLayout() end
	return scale
end

function Play.IsFullscreen()
	return SU.layout.fullscreen == true
end

function Play.SetFullscreen(value)
	if not T.Settings then return false end
	local v = T.Settings.SetPlayFullscreen(value)
	Play.RefreshLayoutScale()
	SU.refreshSettingsLabels()
	SU.refreshFooterSafe()
	return v
end

function Play.ToggleFullscreen()
	if not T.Settings then return false end
	return Play.SetFullscreen(not T.Settings.GetPlayFullscreen())
end

-- UIParent-coordinate <-> logical coordinate mappings. Mouse buttons use
-- native WoW frame hitboxes inside the corresponding scaled containers; these
-- helpers expose the exact same transforms for gameplay/playfield, HUD,
-- card/panel overlay and chrome bars for tests. Screen x/y use UIParent units
-- (bottom-left origin, y up); logical x/y use top-left coordinates (y down).
function Play.ViewToScreen(vx, vy)
	local v = SU.layoutMetrics().view
	return v.left + (vx or 0) * v.scale, v.top - (vy or 0) * v.scale
end

function Play.ScreenToView(sx, sy)
	local v = SU.layoutMetrics().view
	local vx = (sx - v.left) / v.scale
	local vy = (v.top - sy) / v.scale
	local e = 1e-6
	local inside = vx >= -e and vx <= VIEW_W + e and vy >= -e and vy <= VIEW_H + e
	return vx, vy, inside
end

function Play.ScreenToPlayfield(sx, sy)
	local vx, vy, inside = Play.ScreenToView(sx, sy)
	local px, py = vx - PF_X, vy - PF_Y
	local e = 1e-6
	local inPf = inside and vx >= PF_X - e and vx <= PF_X + PF_W + e
		and vy >= PF_Y - e and vy <= PF_Y + PF_H + e
	return px, py, inPf
end

function Play.OverlayToScreen(vx, vy)
	local o = SU.layoutMetrics().overlay
	return o.left + (vx or 0) * o.scale, o.top - (vy or 0) * o.scale
end

function Play.ScreenToOverlay(sx, sy)
	local o = SU.layoutMetrics().overlay
	local vx = (sx - o.left) / o.scale
	local vy = (o.top - sy) / o.scale
	local e = 1e-6
	local inside = vx >= -e and vx <= VIEW_W + e and vy >= -e and vy <= VIEW_H + e
	return vx, vy, inside
end

function Play.HudToScreen(hx, hy)
	local h = SU.layoutMetrics().hud
	return h.left + (hx or 0) * h.scale, h.top - (hy or 0) * h.scale
end

function Play.ScreenToHud(sx, sy)
	local m = SU.layoutMetrics()
	local h = m.hud
	local hx = (sx - h.left) / h.scale
	local hy = (h.top - sy) / h.scale
	local e = 1e-6
	local inside = hx >= -e and hx <= (h.logicalW or 208) + e
		and hy >= -e and hy <= (h.logicalH or 448) + e
	return hx, hy, inside
end

function Play.CharToScreen(cx, cy)
	local c = SU.layoutMetrics().char
	return c.left + (cx or 0) * c.scale, c.top - (cy or 0) * c.scale
end

function Play.ScreenToChar(sx, sy)
	local m = SU.layoutMetrics()
	local c = m.char
	local cx = (sx - c.left) / c.scale
	local cy = (c.top - sy) / c.scale
	local e = 1e-6
	local inside = cx >= -e and cx <= (c.logicalW or 208) + e
		and cy >= -e and cy <= (c.logicalH or 448) + e
	return cx, cy, inside
end

-- Fullscreen legacy helper names map to the relocated chrome panel (header
-- and footer content share the right side panel / compact card there);
-- windowed mode keeps the original header/footer bar mappings.
function Play.ChromeToScreen(cx, cy)
	local m = SU.layoutMetrics()
	local c = m.chrome or m.footer
	return c.left + (cx or 0) * c.scale, c.top - (cy or 0) * c.scale
end

function Play.ScreenToChrome(sx, sy)
	local m = SU.layoutMetrics()
	local c = m.chrome or m.footer
	local cx = (sx - c.left) / c.scale
	local cy = (c.top - sy) / c.scale
	local e = 1e-6
	local inside = cx >= -e and cx <= (c.logicalW or 0) + e
		and cy >= -e and cy <= (c.logicalH or 0) + e
	return cx, cy, inside
end

function Play.FooterToScreen(fx, fy)
	local m = SU.layoutMetrics()
	local f = m.fullscreen and (m.chrome or m.footer) or m.footer
	return f.left + (fx or 0) * f.scale, f.top - (fy or 0) * f.scale
end

function Play.HeaderToScreen(hx, hy)
	local m = SU.layoutMetrics()
	local h = m.fullscreen and (m.chrome or m.header) or m.header
	return h.left + (hx or 0) * h.scale, h.top - (hy or 0) * h.scale
end

SU.copyLayoutRect = function(r)
	return {
		left = r.left, bottom = r.bottom, width = r.width, height = r.height,
		right = r.right, top = r.top, scale = r.scale,
		logicalW = r.logicalW, logicalH = r.logicalH,
	}
end

function Play._GetLayoutState()
	local m = SU.layoutMetrics()
	local f, c = m.frame, m.content
	local dl = m.dialogue or {
		x = 80, y = 384, w = 288, h = 48,
		textX = 96, textY1 = 388, textY2 = 412,
		maxTextW = 256, shifted = false,
	}
	local dv = m.view
	local vs = dv.scale > 0 and dv.scale or 1
	local dlLeft = dv.left + dl.x * vs
	local dlTop = dv.top - dl.y * vs
	local dlW, dlH = dl.w * vs, dl.h * vs
	local dialogueState = {
		left = dlLeft, bottom = dlTop - dlH, right = dlLeft + dlW, top = dlTop,
		width = dlW, height = dlH, scale = vs,
		x = dl.x, y = dl.y, w = dl.w, h = dl.h,
		logicalX = dl.x, logicalY = dl.y, logicalW = dl.w, logicalH = dl.h,
		textX = dl.textX, textY1 = dl.textY1, textY2 = dl.textY2,
		maxTextW = dl.maxTextW, shifted = dl.shifted == true,
	}
	local ta = m.textArea or { active = false, x = PF_X, y = PF_Y, w = PF_W, h = PF_H,
		right = PF_X + PF_W, bottom = PF_Y + PF_H, stripX = PF_X, stripW = PF_W,
		stripRight = PF_X + PF_W, belowY = PF_Y, belowH = PF_H }
	local taLeft = dv.left + ta.x * vs
	local taTop = dv.top - ta.y * vs
	local taW, taH = ta.w * vs, ta.h * vs
	local textAreaState = {
		active = ta.active == true,
		left = taLeft, bottom = taTop - taH, right = taLeft + taW, top = taTop,
		width = taW, height = taH, scale = vs,
		x = ta.x, y = ta.y, w = ta.w, h = ta.h,
		rightView = ta.right, bottomView = ta.bottom,
		logicalX = ta.x, logicalY = ta.y, logicalW = ta.w, logicalH = ta.h,
		stripX = ta.stripX, stripW = ta.stripW, stripRight = ta.stripRight,
		belowY = ta.belowY, belowH = ta.belowH,
		char = ta.char and {
			x = ta.char.x, y = ta.char.y, w = ta.char.w, h = ta.char.h,
			right = ta.char.right, bottom = ta.char.bottom,
		} or nil,
	}
	return {
		fullscreen = m.fullscreen,
		uiW = m.uiW, uiH = m.uiH,
		layoutScale = E.layoutScale,
		windowScale = m.windowScale,
		contentScale = m.contentScale,
		chromeScale = m.chrome and m.chrome.scale or m.chromeScale,
		chromeOverlay = m.chromeOverlay == true,
		chromeLogicalW = m.chromeLogicalW,
		chromeLogicalH = m.chromeLogicalH,
		playfieldScale = m.playfieldScale,
		overlayScale = m.overlayScale,
		hudScale = m.hudScale,
		charScale = m.charScale,
		hudOverlay = m.hudOverlay,
		charOverlay = m.charOverlay,
		sideColumns = m.sideColumns == true,
		hudTwoColumn = m.hudTwoColumn == true,
		headerHidden = m.fullscreen == true,
		footerHidden = m.fullscreen == true,
		frame = SU.copyLayoutRect(f),
		content = SU.copyLayoutRect(c),
		playfield = SU.copyLayoutRect(m.playfield),
		view = SU.copyLayoutRect(m.view),
		hud = SU.copyLayoutRect(m.hud),
		char = SU.copyLayoutRect(m.char),
		dialogue = dialogueState,
		textArea = textAreaState,
		chrome = m.chrome and SU.copyLayoutRect(m.chrome) or nil,
		charPortrait = SU.layout.charPortrait and {
			top = SU.layout.charPortrait.top,
			width = SU.layout.charPortrait.width,
			height = SU.layout.charPortrait.height,
		} or nil,
		overlay = SU.copyLayoutRect(m.overlay),
		header = SU.copyLayoutRect(m.header),
		footer = SU.copyLayoutRect(m.footer),
		bars = {
			left = c.left - f.left, right = f.right - c.right,
			bottom = c.bottom - f.bottom, top = f.top - c.top,
		},
		logical = {
			frameW = FRAME_W, frameH = FRAME_H, viewW = VIEW_W, viewH = VIEW_H,
			viewX = 8, viewY = 34, pfX = PF_X, pfY = PF_Y, pfW = PF_W, pfH = PF_H,
			hudW = 208, hudH = 448, headerW = FRAME_W, headerH = 34,
			footerW = FRAME_W, footerH = 62,
		},
		aspect = FRAME_W / FRAME_H,
		playfieldAspect = PF_W / PF_H,
	}
end
end

return M
