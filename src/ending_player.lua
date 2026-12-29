-- Flightpath Touhou: real ending playback presentation + delayed translation
-- subtitle overlay + ending list panel (replaces the earlier approximate
-- fan-written ending cards).
--
-- Everything drawn here comes from the private data pack's endings section
-- (scripts parsed from the user's own 紅魔郷ED.DAT, converted background/staff
-- sheets and ending BGM) plus the shared text atlas. The ending playback VM
-- lives in src/ending.lua; this module installs the UI/frame/music/subtitle
-- integration onto Play/SU and exposes test hooks.
local T = FlightpathTouhou
local M = {}
T.EndingPlayer = M

function M.install(E)
	local Play = E.Play
	local SU = E.SU
	local Anm = E.Anm
	local floor = E.floor or math.floor
	local min = E.min or math.min
	local max = E.max or math.max
	local VIEW_W = E.VIEW_W or 640
	local VIEW_H = E.VIEW_H or 480
	local STEP = 1 / 60

	local EP = {
		root = nil, canvas = nil, backdrop = nil,
		bgTex = nil, fadeTex = nil, slotTex = {},
		subFrame = nil, subBg = nil, subSpeaker = nil, subText = nil,
		closeBtn = nil,
		active = false, state = nil, fileId = nil, opts = nil,
		accumulator = 0, input = { selectHeld = false, selectPressed = false, skipHeld = false },
		keyHeld = {},
		advanceQueued = false,
		endingKeyboard = false,
		musicPath = nil, musicPlaying = false, musicFadeRemaining = nil,
		lastBgSeq = 0, lastMusicSeq = 0, lastMusicFadeSeq = 0,
		lastBgY = nil, lastBgSheet = nil, lastBgX = nil,
		texState = {},
		sub = {
			shown = false, lineSeq = nil, key = nil, blockLine = nil,
			blockLines = nil, locale = nil, entry = nil, delayTicks = 0,
			panelX = 0, panelY = 0, panelW = 0, panelH = 0,
			jpX = 0, jpY = 0, jpW = 0, jpH = 0,
			text = "", speaker = "",
			lookupLineSeq = nil, lookupLocale = nil, lookupEntry = nil,
		},
		layout = nil,
		returnPanel = false,
	}
	SU.endingPlay = EP

	local function endingsData()
		local d = E.ensureData and E.ensureData() or E.data
		if not d then
			local gd = rawget(_G, "FlightpathTouhouData")
			if type(gd) == "table" then d = gd end
		end
		return d and d.endings or nil
	end

	local function endCapDetail()
		local kind = EP.fileId or "ending"
		return "Ending: " .. tostring(kind)
	end

	---------------------------------------------------------------- widget creation
	local function hideSubOverlay()
		local sub = EP.sub
		sub.shown = false
		sub.lineSeq = nil
		sub.key = nil
		sub.blockLine = nil
		sub.blockLines = nil
		sub.locale = nil
		sub.entry = nil
		sub.lookupLineSeq = nil
		sub.lookupLocale = nil
		sub.lookupEntry = nil
		sub.text = ""
		sub.speaker = ""
		if EP.subFrame and EP.subFrame:IsShown() then EP.subFrame:Hide() end
		if EP.subBg and EP.subBg:IsShown() then EP.subBg:Hide() end
		if EP.subSpeaker and EP.subSpeaker:IsShown() then EP.subSpeaker:Hide() end
		if EP.subText and EP.subText:IsShown() then EP.subText:Hide() end
	end
	SU.hideEndingSubtitle = hideSubOverlay

	local function ensureFrame()
		if EP.root then return true end
		local win = SU.layout and SU.layout.window
		local view = E.view
		if not win or not view then return false end
		local root = CreateFrame("Frame", nil, win)
		EP.root = root
		root:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
		root:SetSize(656, 576)
		root:SetFrameLevel(view:GetFrameLevel() + 60)
		root:EnableMouse(true)
		root:EnableKeyboard(false)
		local backdrop = root:CreateTexture(nil, "BACKGROUND")
		backdrop:SetAllPoints(root)
		backdrop:SetColorTexture(0, 0, 0, 1)
		EP.backdrop = backdrop

		local canvas = CreateFrame("Frame", nil, root)
		EP.canvas = canvas
		canvas:SetSize(VIEW_W, VIEW_H)
		canvas:SetFrameLevel(root:GetFrameLevel() + 1)
		if canvas.EnableMouse then canvas:EnableMouse(false) end
		if canvas.SetClipsChildren then pcall(canvas.SetClipsChildren, canvas, true) end
		if canvas.EnableKeyboard then canvas:EnableKeyboard(false) end

		local bgTex = canvas:CreateTexture(nil, "BACKGROUND")
		bgTex:SetSize(VIEW_W, VIEW_H)
		bgTex:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, 0)
		bgTex:Hide()
		EP.bgTex = bgTex

		for i = 1, 16 do
			local tex = canvas:CreateTexture(nil, "ARTWORK")
			tex:SetSize(1, 1)
			tex:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, 0)
			tex:Hide()
			EP.slotTex[i] = tex
		end

		local fadeTex = canvas:CreateTexture(nil, "OVERLAY")
		fadeTex:SetSize(VIEW_W, VIEW_H)
		fadeTex:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, 0)
		fadeTex:SetColorTexture(0, 0, 0, 0)
		fadeTex:Hide()
		EP.fadeTex = fadeTex

		local subFrame = CreateFrame("Frame", nil, canvas)
		EP.subFrame = subFrame
		subFrame:SetAllPoints(canvas)
		subFrame:SetFrameLevel(canvas:GetFrameLevel() + 1)
		if subFrame.EnableMouse then subFrame:EnableMouse(false) end
		if subFrame.EnableKeyboard then subFrame:EnableKeyboard(false) end
		local subBg = subFrame:CreateTexture(nil, "BACKGROUND")
		subBg:SetColorTexture(0.02, 0.02, 0.04, 0.98)
		subBg:Hide()
		EP.subBg = subBg
		local sp = subFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		sp:SetJustifyH("LEFT")
		if sp.SetWordWrap then pcall(sp.SetWordWrap, sp, false) end
		sp:SetTextColor(1.0, 0.86, 0.48)
		sp:Hide()
		EP.subSpeaker = sp
		local txt = subFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		txt:SetJustifyH("LEFT")
		if txt.SetJustifyV then txt:SetJustifyV("TOP") end
		if txt.SetWordWrap then pcall(txt.SetWordWrap, txt, true) end
		txt:SetTextColor(1.0, 0.96, 0.82)
		txt:Hide()
		EP.subText = txt
		subFrame:Hide()

		local btn
		if E.makeButton then
			btn = E.makeButton(canvas, "Close (Esc)", 92, 22, "secondary", function()
				Play.CloseEnding()
			end)
		else
			btn = CreateFrame("Button", nil, canvas)
			btn:SetSize(92, 22)
			btn:EnableMouse(true)
			btn:SetScript("OnClick", function() Play.CloseEnding() end)
		end
		btn:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -6, -6)
		if btn.SetFrameLevel then btn:SetFrameLevel(canvas:GetFrameLevel() + 3) end
		btn:Hide()
		EP.closeBtn = btn

		root:Hide()
		return true
	end

	local function updateLayout(m)
		if not EP.root then return end
		m = m or SU.layoutMetrics()
		if not m then return end
		local canvas = EP.canvas
		local win = SU.layout and SU.layout.window
		if win and EP.root then
			EP.root:ClearAllPoints()
			EP.root:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
			EP.root:SetSize((win.GetWidth and win:GetWidth()) or 656,
				(win.GetHeight and win:GetHeight()) or 576)
		end
		local scale, left, top, inWinLeft, inWinTop
		if m.fullscreen then
			scale = min(m.uiW / VIEW_W, m.uiH / VIEW_H)
			if scale <= 0 then scale = 0.0001 end
			left = (m.uiW - VIEW_W * scale) / 2
			top = (m.uiH - VIEW_H * scale) / 2
		else
			scale = 1
			left = 8
			top = 34
		end
		inWinLeft = left
		inWinTop = top
		canvas:ClearAllPoints()
		canvas:SetPoint("TOPLEFT", EP.root, "TOPLEFT", left / scale, -(top / scale))
		canvas:SetSize(VIEW_W, VIEW_H)
		canvas:SetScale(scale)
		EP.layout = {
			left = left, top = top, scale = scale,
			width = VIEW_W * scale, height = VIEW_H * scale,
			logicalW = VIEW_W, logicalH = VIEW_H,
			fullscreen = m.fullscreen == true,
			uiW = m.uiW, uiH = m.uiH,
		}
	end
	SU.applyEndingLayout = updateLayout

	---------------------------------------------------------------- visual update
	local function slotTextureKey(cell, sheetKey)
		return sheetKey or "text"
	end

	local function applyVisuals(state, data)
		local endings = data and data.endings
		if not endings then return end
		-- Background crop (CopySurfaceToBackBuffer 7-arg overload: copy a
		-- 640x480 window from the loaded surface at srcX/srcY to 0,0).
		local bgTex = EP.bgTex
		local sheetKey = state.backgroundArg and endings.backgrounds[state.backgroundArg] or nil
		if sheetKey then
			local sh = endings.sheets[sheetKey]
			if sh then
				if EP.lastBgSheet ~= sheetKey then
					EP.lastBgSheet = sheetKey
					bgTex:SetTexture(sh.path)
				end
				local srcX = state.backgroundPosX or 0
				local srcY = state.backgroundPosY or 0
				local tw, th = sh.width, sh.height
				local sw, shh = sh.srcW or VIEW_W, sh.srcH or VIEW_H
				local u0 = srcX / tw
				local u1 = (srcX + min(VIEW_W, sw)) / tw
				local v0 = srcY / th
				local v1 = (srcY + min(VIEW_H, shh)) / th
				if EP.lastBgX ~= srcX or EP.lastBgY ~= srcY or EP.lastBgSheetPath ~= sh.path then
					EP.lastBgX, EP.lastBgY = srcX, srcY
					EP.lastBgSheetPath = sh.path
					bgTex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
				end
				if not bgTex:IsShown() then bgTex:Show() end
			end
		elseif bgTex:IsShown() then
			bgTex:Hide()
		end

		-- VM slot textures (text cells and staff ANM sprites).
		local textCells = data.textCells
		local sheets = data.shared and data.shared.sheets or {}
		local slots = state.slots
		local ts = EP.texState
		for i = 1, 16 do
			local tex = EP.slotTex[i]
			local slot = slots[i]
			local cache = ts[i]
			if not cache then cache = {}; ts[i] = cache end
			local drew = false
			local path, px, py, pw, ph, u0, v0, u1, v1, r, g, b, a, rot
			if slot.kind == "text" and slot.cell and slot.alpha and slot.alpha > 0 then
				local cell = textCells and textCells[slot.cell]
				if cell then
					local page = tonumber(cell.page) or 1
					local tkey = (page == 1) and "text" or ("text" .. tostring(page))
					local sh = sheets[tkey] or sheets.text
					local pos = endings.textSlots and endings.textSlots[i]
					if sh and pos then
						path = sh.path
						px = pos.x
						py = pos.y
						pw = cell.w
						ph = cell.h
						local tw, th = sh.width or 1024, sh.height or 1024
						u0 = cell.x / tw
						u1 = (cell.x + cell.w) / tw
						v0 = cell.y / th
						v1 = (cell.y + cell.h) / th
						r, g, b = 1, 1, 1
						a = slot.alpha / 255
						rot = 0
						drew = true
					end
				end
			elseif slot.kind == "staff" and slot.vm and slot.vm.visible and slot.vm.sprite then
				local vm = slot.vm
				local sh = slot.fileKey and endings.sheets[slot.fileKey] or nil
				local sp = vm.sprite
				if sh and sp then
					path = sh.path
					local tw, th = sh.width or 256, sh.height or 256
					local rx = sp.x % tw
					local ry = sp.y % th
					u0 = rx / tw
					u1 = (rx + sp.w) / tw
					v0 = ry / th
					v1 = (ry + sp.h) / th
					local sx, sy = vm.scaleX or 1, vm.scaleY or 1
					local aw = math.abs(sp.w * sx)
					local ah = math.abs(sp.h * sy)
					if sx < 0 then u0, u1 = u1, u0 end
					if sy < 0 then v0, v1 = v1, v0 end
					if vm.anchorLeft then px = vm.posX + min(0, sp.w * sx) else px = vm.posX - aw / 2 end
					if vm.anchorTop then py = vm.posY + min(0, sp.h * sy) else py = vm.posY - ah / 2 end
					pw, ph = aw, ah
					r, g, b = (vm.r or 255) / 255, (vm.g or 255) / 255, (vm.b or 255) / 255
					a = (vm.a or 255) / 255
					rot = vm.rotationZ or 0
					if a > 0.001 and aw > 0.01 and ah > 0.01 then drew = true end
				end
			end
			if drew then
				if cache.path ~= path then
					cache.path = path
					tex:SetTexture(path)
				end
				if cache.x ~= px or cache.y ~= py then
					cache.x, cache.y = px, py
					tex:SetPoint("TOPLEFT", EP.canvas, "TOPLEFT", px, -py)
				end
				if cache.w ~= pw or cache.h ~= ph then
					cache.w, cache.h = pw, ph
					tex:SetSize(pw, ph)
				end
				if cache.u0 ~= u0 or cache.v0 ~= v0 or cache.u1 ~= u1 or cache.v1 ~= v1 then
					cache.u0, cache.v0, cache.u1, cache.v1 = u0, v0, u1, v1
					tex:SetTexCoord(u0, v0, u0, v1, u1, v0, u1, v1)
				end
				if cache.r ~= r or cache.g ~= g or cache.b ~= b or cache.a ~= a then
					cache.r, cache.g, cache.b, cache.a = r, g, b, a
					tex:SetVertexColor(r, g, b, a)
				end
				if cache.rot ~= rot then
					cache.rot = rot
					if tex.SetRotation then pcall(tex.SetRotation, tex, rot) end
				end
				if not cache.shown then
					cache.shown = true
					tex:Show()
				end
			else
				if cache.shown then
					cache.shown = false
					tex:Hide()
				end
				cache.path = nil
				cache.x, cache.y, cache.w, cache.h = nil, nil, nil, nil
				cache.u0, cache.v0, cache.u1, cache.v1 = nil, nil, nil, nil
				cache.r, cache.g, cache.b, cache.a, cache.rot = nil, nil, nil, nil, nil
			end
		end

		-- Fade overlay (drawn above VMs, below subtitles).
		local fadeTex = EP.fadeTex
		local fa = state.fadeAlpha or 0
		if fa > 0 then
			local fr, fg, fb = state.fadeR or 0, state.fadeG or 0, state.fadeB or 0
			local alpha = fa / 255
			if EP.lastFadeR ~= fr or EP.lastFadeG ~= fg or EP.lastFadeB ~= fb or EP.lastFadeA ~= alpha then
				EP.lastFadeR, EP.lastFadeG, EP.lastFadeB, EP.lastFadeA = fr, fg, fb, alpha
				fadeTex:SetColorTexture(fr, fg, fb, alpha)
			end
			if not fadeTex:IsShown() then fadeTex:Show() end
		elseif fadeTex:IsShown() then
			fadeTex:Hide()
		end
	end

	---------------------------------------------------------------- subtitle overlay
	local function updateSubtitle(state, data)
		local sub = EP.sub
		local tr = data and data.translations
		if not tr then
			local gd = rawget(_G, "FlightpathTouhouData")
			if type(gd) == "table" then tr = gd.translations end
		end
		local locale = "off"
		if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
		local line = state.currentLine
		if locale == "off" or not tr or not line or not state.lineActive or state.fileId == "staff00" then
			if sub.shown or sub.lineSeq ~= nil then hideSubOverlay() end
			return
		end
		local delayTicks = T.Subtitles.DelayTicks()
		local age = state.lineAge or 0
		if not T.Subtitles.IsDue(age, delayTicks) then
			if sub.shown or sub.lineSeq ~= nil then hideSubOverlay() end
			return
		end
		-- Look the translation block up once per displayed line + locale so
		-- steady frames do no table allocation or lookup work.
		if sub.lookupLineSeq ~= state.lineSeq or sub.lookupLocale ~= locale then
			sub.lookupLineSeq = state.lineSeq
			sub.lookupLocale = locale
			if T.Subtitles and T.Subtitles.GetEndingEntry then
				sub.lookupEntry = T.Subtitles.GetEndingEntry(tr, locale, state.fileId,
					line.key, line.blockLine, line.blockLines)
			else
				sub.lookupEntry = nil
			end
		end
		local entry = sub.lookupEntry
		if type(entry) ~= "table" or type(entry.lines) ~= "table" then
			if sub.shown or sub.lineSeq ~= nil then hideSubOverlay() end
			return
		end
		-- Compute union rect of the visible Japanese text cells for this line.
		local jpX, jpY, jpR, jpB = 72, 384, 72, 402
		local anyCell = false
		local cells = data.textCells
		local textSlots = data.endings and data.endings.textSlots
		if line.cells and cells and textSlots then
			for ci = 1, #line.cells do
				local cell = cells[line.cells[ci]]
				local row = state.textLine - 1
				local slotIdx = row * 2 + (ci - 1) + 1
				local pos = textSlots[slotIdx]
				if cell and pos then
					local x = pos.x
					local y = pos.y
					local r = x + cell.w
					local b = y + cell.h
					if not anyCell then
						jpX, jpY, jpR, jpB = x, y, r, b
						anyCell = true
					else
						if x < jpX then jpX = x end
						if y < jpY then jpY = y end
						if r > jpR then jpR = r end
						if b > jpB then jpB = b end
					end
				end
			end
		end
		if not anyCell then
			jpX, jpY, jpR, jpB = 72, 384, 360, 402
		end
		local lines = entry.lines
		local speaker = entry.speaker
		local colorToken = entry.color
		local text = table.concat(lines, "\n")
		if speaker == nil then speaker = "" end
		local changed = not sub.shown
			or sub.lineSeq ~= state.lineSeq
			or sub.locale ~= locale
			or sub.entry ~= entry
			or sub.jpX ~= jpX or sub.jpY ~= jpY or sub.jpW ~= (jpR - jpX) or sub.jpH ~= (jpB - jpY)
		if not changed then return end
		local bg = EP.subBg
		local sp = EP.subSpeaker
		local txt = EP.subText
		local frame = EP.subFrame
		if not (bg and sp and txt and frame) then return end
		local pad = 4
		local x = max(0, jpX - 3)
		local y = max(0, jpY - 2)
		local maxW = 636 - x
		local width = max(jpR - jpX + 6, min(560, maxW))
		if width > maxW then width = maxW end
		if width < 32 then width = 32 end
		local innerW = width - pad * 2
		if innerW < 16 then innerW = 16 end
		sp:ClearAllPoints()
		sp:SetPoint("TOPLEFT", frame, "TOPLEFT", x + pad, -(y + pad))
		sp:SetWidth(innerW)
		local spVisible = speaker ~= ""
		if spVisible then
			sp:SetText(speaker)
			local col = T.Subtitles and T.Subtitles.DEFAULT_SPEAKER_COLOR or { 1, 0.86, 0.48 }
			sp:SetTextColor(col[1], col[2], col[3])
		end
		local sh = 0
		if spVisible then
			sh = (sp.GetStringHeight and sp:GetStringHeight()) or 13
			if sh <= 0 then sh = 13 end
		end
		local textY = y + pad + sh + (spVisible and 2 or 0)
		txt:ClearAllPoints()
		txt:SetPoint("TOPLEFT", frame, "TOPLEFT", x + pad, -textY)
		txt:SetWidth(innerW)
		txt:SetText(text)
		local textColor = T.Subtitles and T.Subtitles.ColorFromMarkup(colorToken) or nil
		if not textColor then textColor = T.Subtitles and T.Subtitles.DEFAULT_TEXT_COLOR or { 1, 0.96, 0.82 } end
		txt:SetTextColor(textColor[1], textColor[2], textColor[3])
		local th = (txt.GetStringHeight and txt:GetStringHeight()) or 13
		if th <= 0 then th = 13 end
		local neededH = pad * 2 + sh + (spVisible and 2 or 0) + th
		local jpNeeded = (jpB - y) + pad
		local panelH = neededH
		if jpNeeded > panelH then panelH = jpNeeded end
		local maxH = VIEW_H - y - 1
		if panelH > maxH then panelH = maxH end
		if panelH < 20 then panelH = 20 end
		bg:ClearAllPoints()
		bg:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
		bg:SetSize(width, panelH)

		sub.shown = true
		sub.lineSeq = state.lineSeq
		sub.key = line.key
		sub.blockLine = line.blockLine
		sub.blockLines = line.blockLines
		sub.locale = locale
		sub.entry = entry
		sub.delayTicks = delayTicks
		sub.panelX, sub.panelY, sub.panelW, sub.panelH = x, y, width, panelH
		sub.jpX, sub.jpY, sub.jpW, sub.jpH = jpX, jpY, jpR - jpX, jpB - jpY
		sub.text = text
		sub.speaker = speaker
		if not frame:IsShown() then frame:Show() end
		if not bg:IsShown() then bg:Show() end
		if spVisible then
			if not sp:IsShown() then sp:Show() end
		elseif sp:IsShown() then
			sp:Hide()
		end
		if not txt:IsShown() then txt:Show() end
	end

	---------------------------------------------------------------- audio cues
	local function stopEndingMusic()
		if EP.musicPlaying then
			EP.musicPlaying = false
			if type(StopMusic) == "function" then pcall(StopMusic) end
		end
		EP.musicPath = nil
		EP.musicFadeRemaining = nil
	end
	EP.stopMusic = stopEndingMusic

	local function processCues(state, endings, stepDt)
		if not endings then return end
		if state.musicSeq ~= EP.lastMusicSeq then
			EP.lastMusicSeq = state.musicSeq
			local info = state.musicArg and endings.audio and endings.audio[state.musicArg] or nil
			if info and info.path and SU.musicEnabled() then
				if EP.musicPath ~= info.path then
					EP.musicPath = info.path
					if type(PlayMusic) == "function" then
						pcall(PlayMusic, info.path)
					end
				end
				EP.musicPlaying = true
			else
				if EP.musicPlaying then
					EP.musicPlaying = false
					if type(StopMusic) == "function" then pcall(StopMusic) end
				end
				EP.musicPath = nil
			end
			EP.musicFadeRemaining = nil
		end
		if state.musicFadeSeq ~= EP.lastMusicFadeSeq then
			EP.lastMusicFadeSeq = state.musicFadeSeq
			EP.musicFadeRemaining = tonumber(state.musicFadeSeconds) or 0
			if EP.musicFadeRemaining <= 0 then
				stopEndingMusic()
			end
		end
		if EP.musicFadeRemaining then
			EP.musicFadeRemaining = EP.musicFadeRemaining - stepDt
			if EP.musicFadeRemaining <= 0 then
				stopEndingMusic()
			end
		end
	end

	---------------------------------------------------------------- playback API
	local function stopPlayback()
		if not EP.active then return false end
		EP.active = false
		EP.state = nil
		EP.fileId = nil
		EP.opts = nil
		EP.accumulator = 0
		EP.advanceQueued = false
		EP.keyHeld = {}
		EP.input.selectHeld = false
		EP.input.selectPressed = false
		EP.input.skipHeld = false
		hideSubOverlay()
		stopEndingMusic()
		if EP.root and EP.root:IsShown() then EP.root:Hide() end
		if EP.endingKeyboard then
			EP.endingKeyboard = false
			if E.frame and E.frame.EnableKeyboard then pcall(E.frame.EnableKeyboard, E.frame, false) end
		end
		EP.lastBgSheet = nil
		EP.lastBgSheetPath = nil
		EP.lastBgX, EP.lastBgY = nil, nil
		EP.lastFadeR, EP.lastFadeG, EP.lastFadeB, EP.lastFadeA = nil, nil, nil, nil
		for i = 1, 16 do
			local cache = EP.texState[i]
			if cache then
				cache.path = nil; cache.x = nil; cache.y = nil; cache.w = nil; cache.h = nil
				cache.u0 = nil; cache.v0 = nil; cache.u1 = nil; cache.v1 = nil
				cache.r = nil; cache.g = nil; cache.b = nil; cache.a = nil; cache.rot = nil
				if cache.shown then cache.shown = false; if EP.slotTex[i] then EP.slotTex[i]:Hide() end end
			end
		end
		if EP.bgTex then EP.bgTex:Hide() end
		if EP.fadeTex then EP.fadeTex:Hide() end
		if EP.closeBtn then EP.closeBtn:Hide() end
		local ret = EP.returnPanel
		EP.returnPanel = false
		if ret and SU.endingUI and SU.endingUI.panel then
			SU.endingUI.panel:Show()
			if SU.syncMainCardVisibility then SU.syncMainCardVisibility() end
			if SU.refreshEndingPanel then SU.refreshEndingPanel() end
		end
		if E.refreshFooter then E.refreshFooter() end
		return true
	end
	EP.stopPlayback = stopPlayback
	SU.stopEndingPlayback = stopPlayback

	local function startPlayback(fileId, opts)
		opts = opts or {}
		local data = E.ensureData and E.ensureData() or E.data
		local endings = data and data.endings
		if not endings or not endings.files or not endings.files[fileId] then
			return false, "no ending data in pack"
		end
		if not ensureFrame() then return false, "play window not built" end
		if E.phase == "playing" then Play.Pause("paused") end
		-- Close other panels/music room so the ending owns the screen.
		if E.settingsUI and E.settingsUI.panel then E.settingsUI.panel:Hide() end
		if E.replayUI and E.replayUI.panel then E.replayUI.panel:Hide() end
		if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
		if SU.slotUI and SU.slotUI.panel then SU.slotUI.panel:Hide() end
		if SU.musicUI and SU.musicUI.panel then SU.musicUI.panel:Hide() end
		if SU.boardUI and SU.boardUI.panel then SU.boardUI.panel:Hide() end
		if SU.musicUI then SU.musicUI.playing = false; SU.musicUI.currentPath = nil end
		if E.stopMusicNow then E.stopMusicNow() end
		if SU.endingUI and SU.endingUI.panel then SU.endingUI.panel:Hide() end
		local state = T.Ending.NewState(data, fileId, opts)
		if not state then return false, "invalid ending script" end
		EP.state = state
		EP.fileId = fileId
		EP.opts = opts
		EP.active = true
		EP.accumulator = 0
		EP.advanceQueued = false
		EP.keyHeld = {}
		EP.input.selectHeld = false
		EP.input.selectPressed = false
		EP.input.skipHeld = false
		EP.lastBgSeq = 0
		EP.lastMusicSeq = 0
		EP.lastMusicFadeSeq = 0
		EP.lastBgSheet = nil
		EP.lastBgSheetPath = nil
		EP.lastBgX, EP.lastBgY = nil, nil
		EP.lastFadeR, EP.lastFadeG, EP.lastFadeB, EP.lastFadeA = nil, nil, nil, nil
		stopEndingMusic()
		hideSubOverlay()
		for i = 1, 16 do
			local cache = EP.texState[i]
			if cache then
				if cache.shown then cache.shown = false; EP.slotTex[i]:Hide() end
				cache.path = nil; cache.x = nil; cache.y = nil; cache.w = nil; cache.h = nil
				cache.u0 = nil; cache.v0 = nil; cache.u1 = nil; cache.v1 = nil
				cache.r = nil; cache.g = nil; cache.b = nil; cache.a = nil; cache.rot = nil
			end
		end
		if EP.bgTex then EP.bgTex:Hide() end
		if EP.fadeTex then EP.fadeTex:Hide() end
		updateLayout()
		EP.root:Show()
		EP.closeBtn:Show()
		if EP.subFrame and EP.subFrame:IsShown() then EP.subFrame:Hide() end
		-- Enable keyboard for Esc/advance even when the window was in menu
		-- (never captures gameplay; keyboard is released on close).
		local frame = E.frame
		if frame and frame.EnableKeyboard then
			local isEnabled = false
			if frame.IsKeyboardEnabled then
				local ok, res = pcall(frame.IsKeyboardEnabled, frame)
				if ok then isEnabled = res == true end
			end
			if not isEnabled then
				if frame.SetPropagateKeyboardInput then pcall(frame.SetPropagateKeyboardInput, frame, false) end
				frame:EnableKeyboard(true)
				EP.endingKeyboard = true
			end
		end
		if EP.closeBtn and EP.closeBtn.Show then EP.closeBtn:Show() end
		return true
	end
	EP.startPlayback = startPlayback

	function Play.StartEnding(fileId, opts)
		if not (E.buildUI and E.buildUI()) then return false end
		if E.phase == "hidden" then
			if not Play.Open() then return false end
		end
		return startPlayback(fileId, opts)
	end

	function Play._GetEndingPlayerState()
		local st = EP.state
		if not st then
			return {
				active = false, playing = false, layout = EP.layout,
				subtitle = { visible = false },
				file = nil,
			}
		end
		local slots = {}
		for i = 1, 16 do
			local s = st.slots[i]
			slots[i] = {
				kind = s.kind, cell = s.cell, alpha = s.alpha, age = s.age,
				key = s.key, blockLine = s.blockLine, blockLines = s.blockLines,
				scriptId = s.scriptId, spriteId = s.spriteId,
			}
		end
		local sub = EP.sub
		return {
			active = EP.active, playing = EP.active,
			file = EP.fileId, fileId = EP.fileId,
			ptr = st.ptr, lineCount = #st.ops,
			textLine = st.textLine, textColor = st.textColor,
			longDelay = st.longDelay, shortDelay = st.shortDelay,
			pauseTimer = st.pauseTimer, minWaitPauseFrames = st.minWaitPauseFrames,
			clearTimer = st.clearTimer, minWaitClearFrames = st.minWaitClearFrames,
			backgroundArg = st.backgroundArg, backgroundPosY = st.backgroundPosY,
			backgroundPosX = st.backgroundPosX,
			backgroundScrollSpeed = st.backgroundScrollSpeed,
			backgroundSheet = st.backgroundArg and EP.lastBgSheet or nil,
			musicArg = st.musicArg, musicPath = EP.musicPath,
			musicPlaying = EP.musicPlaying, musicFadeRemaining = EP.musicFadeRemaining,
			fadeType = st.fadeType, fadeTimer = st.fadeTimer, fadeDuration = st.fadeDuration,
			fadeAlpha = st.fadeAlpha,
			scriptTime = st.scriptTime, stepCount = st.stepCount,
			finished = st.finished,
			lineActive = st.lineActive, lineSeq = st.lineSeq, lineAge = st.lineAge,
			currentKey = st.currentLine and st.currentLine.key or nil,
			currentBlockLine = st.currentLine and st.currentLine.blockLine or nil,
			currentBlockLines = st.currentLine and st.currentLine.blockLines or nil,
			currentText = st.currentLine and st.currentLine.text or nil,
			slots = slots,
			layout = EP.layout,
			subtitle = {
				visible = sub.shown == true,
				key = sub.key, blockLine = sub.blockLine, blockLines = sub.blockLines,
				locale = sub.locale, text = sub.text, speaker = sub.speaker,
				delayTicks = T.Subtitles and T.Subtitles.DelayTicks and T.Subtitles.DelayTicks() or sub.delayTicks,
			lineAge = st.lineAge,
				panelX = sub.panelX, panelY = sub.panelY, panelW = sub.panelW, panelH = sub.panelH,
				jpX = sub.jpX, jpY = sub.jpY, jpW = sub.jpW, jpH = sub.jpH,
			},
		}
	end

	function Play._GetEndingPlayerWidgets()
		local tex = {}
		for i = 1, 16 do tex[i] = EP.slotTex[i] end
		return {
			root = EP.root, canvas = EP.canvas, backdrop = EP.backdrop,
			bgTex = EP.bgTex, fadeTex = EP.fadeTex, slotTextures = tex,
			subFrame = EP.subFrame, subBg = EP.subBg,
			subSpeaker = EP.subSpeaker, subText = EP.subText,
			closeBtn = EP.closeBtn,
		}
	end

	function Play.IsEndingPlaying()
		return EP.active == true
	end
	SU.endingActive = function() return EP.active == true end

	---------------------------------------------------------------- playback tick
	function SU.endingKeyDown(key)
		if not EP.active then return false end
		if key == "ESCAPE" then
			Play.CloseEnding()
			return true
		end
		local advance = (key == "Z" or key == "ENTER" or key == "SPACE")
		if not advance and T.Settings and T.Settings.KeyIs then
			advance = T.Settings.KeyIs("shoot", key)
		end
		local skip = (key == "LCTRL" or key == "RCTRL")
		if advance then
			if not EP.keyHeld[key] then
				EP.keyHeld[key] = true
				EP.advanceQueued = true
			end
			return true
		elseif skip then
			EP.keyHeld[key] = true
			return true
		end
		return false
	end

	function SU.endingKeyUp(key)
		if EP.keyHeld[key] then EP.keyHeld[key] = nil end
	end

	local function computeInput()
		local held = EP.keyHeld
		local selectHeld = false
		for k, v in pairs(held) do
			if v then
				if k == "Z" or k == "ENTER" or k == "SPACE" then
					selectHeld = true
				elseif T.Settings and T.Settings.KeyIs and T.Settings.KeyIs("shoot", k) then
					selectHeld = true
				end
			end
		end
		local skipHeld = (held.LCTRL == true or held.RCTRL == true)
		EP.input.selectHeld = selectHeld
		EP.input.selectPressed = EP.advanceQueued == true
		EP.input.skipHeld = skipHeld
		EP.advanceQueued = false
	end

	function SU.endingTick(elapsed)
		if not EP.active or not EP.state then return end
		elapsed = tonumber(elapsed) or 0
		if elapsed < 0 then elapsed = 0 end
		if elapsed > 0.25 then elapsed = 0.25 end
		EP.accumulator = EP.accumulator + elapsed
		local steps = 0
		local state = EP.state
		local data = E.ensureData and E.ensureData() or E.data
		local endings = data and data.endings
		while EP.accumulator + 1e-9 >= STEP and steps < 8 do
			EP.accumulator = EP.accumulator - STEP
			steps = steps + 1
			computeInput()
			local finished = T.Ending.Step(state, EP.input)
			processCues(state, endings, STEP)
			if finished then
				stopPlayback()
				if E.refreshFooter then E.refreshFooter() end
				if E.frame and E.view then Play.Render() end
				return
			end
		end
		if steps >= 8 then EP.accumulator = 0 end
		updateSubtitle(state, data)
		applyVisuals(state, data)
	end

	function SU.endingRender()
		if not EP.active or not EP.state then return end
		local data = E.ensureData and E.ensureData() or E.data
		applyVisuals(EP.state, data)
	end

	---------------------------------------------------------------- ending list panel
	function SU.refreshEndingPanel()
		local ui = SU.endingUI
		if not ui.panel then return end
		local data = E.ensureData and E.ensureData() or E.data
		local endings = data and data.endings
		local EndingMod = T.Ending
		local list = {}
		if EndingMod and EndingMod.PLAYABLE then
			for i = 1, #EndingMod.PLAYABLE do list[#list + 1] = EndingMod.PLAYABLE[i] end
			list[#list + 1] = EndingMod.ROLL_FILE
		end
		if not endings or #list == 0 then
			if ui.title then ui.title:SetText("ENDINGS") end
			if ui.pageTitle then ui.pageTitle:SetText("No ending data in pack") end
			if ui.body then ui.body:SetText("") end
			if ui.counter then ui.counter:SetText("Ending 0 of 0") end
			if ui.note then ui.note:SetText("") end
			if ui.buttons.play then ui.buttons.play:SetEnabled(false) end
			if ui.buttons.prev then ui.buttons.prev:SetEnabled(false) end
			if ui.buttons.next then ui.buttons.next:SetEnabled(false) end
			return
		end
		local selected = ui.selected or ui.kind or "end00"
		local idx = 1
		for i = 1, #list do
			if list[i] == selected then idx = i break end
		end
		selected = list[idx]
		ui.selected = selected
		ui.files = list
		local info = EndingMod.FILE_INFO[selected] or { label = selected, route = "" }
		ui.title:SetText("ENDINGS")
		ui.pageTitle:SetText(tostring(info.label) .. "  (" .. selected .. ")")
		local lines = {}
		lines[#lines + 1] = tostring(info.route or "")
		lines[#lines + 1] = ""
		for i = 1, #list do
			local f = list[i]
			local fi = EndingMod.FILE_INFO[f] or { label = f }
			local marker = (i == idx) and "> " or "   "
			lines[#lines + 1] = string.format("%s%d. %s  -  %s", marker, i, f, tostring(fi.label or f))
		end
		ui.body:SetText(table.concat(lines, "\n"))
		ui.counter:SetText(string.format("Ending %d of %d", idx, #list))
		local unlocked = true
		if T.Settings and T.Settings.GetEndingUnlocked then
			unlocked = T.Settings.GetEndingUnlocked("stage6")
		end
		local noteText = ""
		if info.kind ~= "staff" and not unlocked then
			noteText = "Preview (not yet unlocked).  "
		end
		if ui.extraNote and ui.extraNote ~= "" then
			noteText = noteText .. ui.extraNote
		else
			noteText = noteText .. "Real ending scripts/art from your game copy; translation overlay follows Subtitles locale/delay."
		end
		ui.note:SetText(noteText)
		if ui.buttons.prev then ui.buttons.prev:SetEnabled(idx > 1) end
		if ui.buttons.next then ui.buttons.next:SetEnabled(idx < #list) end
		if ui.buttons.play then ui.buttons.play:SetEnabled(true) end
	end

	function SU.buildEndingWidgets(parent)
		local ui = SU.endingUI
		ui.panel = CreateFrame("Frame", nil, parent)
		local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
		SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.ending.w, SU.SUBMENU_LAYOUT.ending.h, parent)
		ui.title = E.label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 198, "ENDINGS", E.COLORS.gold)
		ui.pageTitle = E.label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 154, "", E.COLORS.gold)
		ui.body = E.label(ui.panel, "GameFontNormal", "CENTER", 0, 30, "", E.COLORS.text, 580)
		ui.body:SetJustifyH("CENTER")
		if ui.body.SetJustifyV then ui.body:SetJustifyV("TOP") end
		ui.body:SetHeight(168)
		ui.counter = E.label(ui.panel, "GameFontNormal", "CENTER", 0, -82, "Ending 1 of 7", E.COLORS.dim)
		local prev = E.makeButton(ui.panel, "< Prev", 92, 26, "secondary", function()
			Play.PrevEndingPage()
		end)
		prev:SetPoint("CENTER", ui.panel, "CENTER", -72, -116)
		local nextBtn = E.makeButton(ui.panel, "Next >", 92, 26, "secondary", function()
			Play.NextEndingPage()
		end)
		nextBtn:SetPoint("CENTER", ui.panel, "CENTER", 72, -116)
		local playBtn = E.makeButton(ui.panel, "Play Ending", 150, 28, "primary", function()
			Play.PlaySelectedEnding()
		end)
		playBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -152)
		local backBtn = E.makeButton(ui.panel, "Back", 130, 26, "primary", function()
			Play.CloseEnding()
		end)
		backBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -186)
		ui.note = E.label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -210, "", E.COLORS.dim, 580)
		ui.note:SetHeight(30)
		if ui.note.SetWordWrap then pcall(ui.note.SetWordWrap, ui.note, true) end
		ui.buttons = { prev = prev, next = nextBtn, play = playBtn, back = backBtn }
		ui.panel:Hide()
	end

	local function endingList()
		local list = {}
		if T.Ending and T.Ending.PLAYABLE then
			for i = 1, #T.Ending.PLAYABLE do list[#list + 1] = T.Ending.PLAYABLE[i] end
			list[#list + 1] = T.Ending.ROLL_FILE
		end
		return list
	end

	local function openPanel(extraNote, selected)
		local ui = SU.endingUI
		if not ui.panel then return false end
		ui.extraNote = extraNote
		if selected then ui.selected = selected end
		ui.kind = nil
		if E.settingsUI and E.settingsUI.panel then E.settingsUI.panel:Hide() end
		if E.replayUI and E.replayUI.panel then E.replayUI.panel:Hide() end
		if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
		if SU.slotUI and SU.slotUI.panel then SU.slotUI.panel:Hide() end
		if SU.musicUI and SU.musicUI.panel then SU.musicUI.panel:Hide() end
		if SU.boardUI and SU.boardUI.panel then SU.boardUI.panel:Hide() end
		if SU.musicUI then SU.musicUI.playing = false; SU.musicUI.currentPath = nil end
		if E.updateMusic then E.updateMusic() end
		ui.panel:Show()
		SU.syncMainCardVisibility()
		SU.refreshEndingPanel()
		SU.refreshFooterSafe()
		return true
	end
	EP.openPanel = openPanel

	local function currentRoute()
		local ui = SU.endingUI
		local route = ui.availableRoute
		if type(route) == "table" and route.character ~= nil and route.difficulty ~= nil then
			return route
		end
		local sim = E.sim
		local character = sim and sim.character
		if character == nil then character = E.activeCharacter or 0 end
		local shot = sim and sim.shotType
		if shot == nil then shot = E.activeShotType or 0 end
		local difficulty = sim and sim.difficulty
		if difficulty == nil then
			difficulty = E.selectedDifficultyFor and E.selectedDifficultyFor(E.activeStageId or 1) or (E.activeDifficulty or 0)
		end
		local continues = sim and sim.continues or 0
		return { character = character, shot = shot, difficulty = difficulty, continues = continues }
	end

	-- Replace the StageUI placeholder ending API with the real ending
	-- playback/panel API.
	function Play.OpenEnding(kind, opts)
		if not (E.buildUI and E.buildUI()) then return false end
		if E.phase == "hidden" then
			if not Play.Open() then return false end
		end
		if E.phase == "playing" then Play.Pause("paused") end
		local data = E.ensureData and E.ensureData() or E.data
		if not (data and data.endings) then return false end
		local ui = SU.endingUI
		if kind == nil then
			local selected = ui.selected or "end00"
			local route = currentRoute()
			local file = T.Ending.SelectFile(route)
			if file then selected = file end
			return openPanel(nil, selected)
		end
		if type(kind) == "table" then
			opts = kind
			kind = opts.kind or opts.file
		end
		kind = tostring(kind or "")
		if data.endings.files[kind] then
			local ropts = type(opts) == "table" and opts or {}
			if ropts.returnPanel == nil then ropts.returnPanel = false end
			EP.returnPanel = ropts.returnPanel == true
			return startPlayback(kind, ropts)
		end
		local normalized = T.Ending.NormalizeKind(kind)
		if normalized == "stage6" then
			local route = currentRoute()
			local file, why = T.Ending.SelectFile(route)
			if not file then
				return openPanel("Extra clears return to the result screen in the original game (no ending file).", "end00")
			end
			EP.returnPanel = false
			ui.availableKind = nil
			ui.availableRoute = nil
			return startPlayback(file, { kind = "stage6" })
		elseif normalized == "extra" then
			ui.availableKind = nil
			ui.availableRoute = nil
			return openPanel("Extra clear in the original game returns to the result screen and has no ending file. Select an ending below to preview it.", "end00")
		end
		-- Allow explicit file ids / "play <file>" style aliases.
		if data.endings.files[kind] then
			EP.returnPanel = false
			return startPlayback(kind, type(opts) == "table" and opts or {})
		end
		return false
	end

	function Play.PlayEndingFile(fileId, opts)
		if not (E.buildUI and E.buildUI()) then return false end
		if E.phase == "hidden" then
			if not Play.Open() then return false end
		end
		if E.phase == "playing" then Play.Pause("paused") end
		opts = opts or {}
		EP.returnPanel = opts.returnPanel == true
		return startPlayback(fileId, opts)
	end

	function Play.PlaySelectedEnding()
		local ui = SU.endingUI
		local file = ui.selected or "end00"
		ui.kind = nil
		return Play.PlayEndingFile(file, { returnPanel = true })
	end

	function Play.CloseEnding()
		if EP.active then
			stopPlayback()
			SU.syncMainCardVisibility()
			SU.refreshFooterSafe()
			if E.frame and E.view then Play.Render() end
			return true
		end
		local ui = SU.endingUI
		if ui.panel then ui.panel:Hide() end
		ui.kind = nil
		ui.extraNote = nil
		if SU.boardUI and SU.boardUI.panel then SU.boardUI.panel:Hide() end
		SU.syncMainCardVisibility()
		SU.refreshFooterSafe()
		return true
	end

	function Play.IsEndingOpen()
		local ui = SU.endingUI
		return ui.panel ~= nil and ui.panel:IsShown()
	end

	function Play.RefreshEnding()
		if Play.IsEndingOpen() then SU.refreshEndingPanel() end
	end

	function Play.NextEndingPage()
		local ui = SU.endingUI
		local list = endingList()
		if #list == 0 then return false end
		local idx = 1
		for i = 1, #list do
			if list[i] == (ui.selected or "end00") then idx = i break end
		end
		if idx < #list then
			ui.selected = list[idx + 1]
			SU.refreshEndingPanel()
			return true
		end
		return false
	end

	function Play.PrevEndingPage()
		local ui = SU.endingUI
		local list = endingList()
		if #list == 0 then return false end
		local idx = 1
		for i = 1, #list do
			if list[i] == (ui.selected or "end00") then idx = i break end
		end
		if idx > 1 then
			ui.selected = list[idx - 1]
			SU.refreshEndingPanel()
			return true
		end
		return false
	end

	function Play._GetEndingButtons()
		return {
			footer = SU.endingUI.footerBtn,
			card = SU.endingUI.cardBtn,
			panel = SU.endingUI.panel,
			title = SU.endingUI.title,
			pageTitle = SU.endingUI.pageTitle,
			body = SU.endingUI.body,
			counter = SU.endingUI.counter,
			note = SU.endingUI.note,
			prev = SU.endingUI.buttons.prev,
			next = SU.endingUI.buttons.next,
			play = SU.endingUI.buttons.play,
			back = SU.endingUI.buttons.back,
		}
	end

	function Play._GetEndingState()
		local ui = SU.endingUI
		local list = endingList()
		local selected = ui.selected or "end00"
		local idx = 1
		for i = 1, #list do
			if list[i] == selected then idx = i break end
		end
		local player = Play._GetEndingPlayerState()
		return {
			open = Play.IsEndingOpen(),
			playing = EP.active == true,
			kind = ui.kind,
			file = selected,
			selected = selected,
			index = idx,
			page = idx,
			pageCount = #list,
			files = list,
			availableKind = ui.availableKind,
			availableRoute = ui.availableRoute,
			title = "ENDINGS",
			player = player,
		}
	end

	return {
		ensureFrame = ensureFrame,
		updateLayout = updateLayout,
	}
end

return M
