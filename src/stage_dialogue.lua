-- Flightpath Touhou: dialogue state machine, dialogue rendering, spellcard/bomb name visuals (moved from stage_play.lua).
-- Pure code move: functions keep their bodies and are installed into the
-- existing Play/SU tables by stage_play.lua; mutable stage_play locals are
-- reached through the shared E context so behaviour stays identical.
local T = FlightpathTouhou
local M = {}
T.StageDialogue = M

function M.install(E)
	local Anm = E.Anm
	local PF_X = E.PF_X
	local PF_Y = E.PF_Y
	local SPRITE_SHEET = E.SPRITE_SHEET
	local SU = E.SU
	local characterFaceKeys = E.characterFaceKeys
	local drawRect = E.drawRect
	local drawVM = E.drawVM
	local floor = E.floor
	local max = E.max
	local min = E.min
	local replayUI = E.replayUI
	local setText = E.setText
	local stageSheets = E.stageSheets
	local textSheetForCell = E.textSheetForCell

-- Subtitle translation overlay state (presentation only). The Japanese lines
-- and text atlas are untouched; the localized block is drawn on top of the
-- dialogue box after a short game-tick delay and hides the JP glyphs with a
-- dark near-opaque backing rect. Updated only when the block/layout/locale or
-- visibility changes (no per-frame FontString/API churn or allocations).
if not SU.subtitle then
	SU.subtitle = {
		shown = false,
		renderedKey = nil, renderedBase = nil, renderedScript = nil,
		renderedStage = nil, renderedLocale = nil, renderedEntry = nil,
		dx = nil, dy = nil, dw = nil, dh = nil,
		textX = nil, textY1 = nil, textY2 = nil, maxTextW = nil, shifted = nil,
		panelX = 0, panelY = 0, panelW = 0, panelH = 0,
		jpX = 0, jpY = 0, jpW = 0, jpH = 0,
		text = "", speaker = "",
	}
end
local function newNameSubState()
	return {
		shown = false,
		lookupId = nil, lookupName = nil, lookupLocale = nil, lookupTr = nil,
		lookupEntry = nil, lookupText = nil,
		renderedId = nil, renderedName = nil, renderedEntry = nil, renderedLocale = nil,
		ux = nil, uy = nil, uw = nil, ub = nil,
		panelX = 0, panelY = 0, panelW = 0, panelH = 0,
		jpX = 0, jpY = 0, jpW = 0, jpH = 0,
		text = "", speaker = "", id = nil, locale = nil,
		age = 0, delay = 0.4, delayTicks = 24,
	}
end
if not SU.spellSubtitle then SU.spellSubtitle = newNameSubState() end
if not SU.bombSubtitle then SU.bombSubtitle = newNameSubState() end

local function hideSubtitleOverlay()
	local st = SU.subtitle
	if st then
		st.shown = false
		st.renderedKey = nil
		st.renderedBase = nil
		st.renderedEntry = nil
		st.renderedLocale = nil
		st.text = ""
		st.speaker = ""
	end
	if E.subtitleFrame and E.subtitleFrame:IsShown() then E.subtitleFrame:Hide() end
	if E.subtitleBg and E.subtitleBg:IsShown() then E.subtitleBg:Hide() end
	if E.subtitleSpeaker and E.subtitleSpeaker:IsShown() then E.subtitleSpeaker:Hide() end
	if E.subtitleText and E.subtitleText:IsShown() then E.subtitleText:Hide() end
end
SU.hideSubtitleOverlay = hideSubtitleOverlay

local function hideNameOverlay(kind)
	local st = kind == "spell" and SU.spellSubtitle or SU.bombSubtitle
	if st then
		st.shown = false
		st.renderedId = nil
		st.renderedName = nil
		st.renderedEntry = nil
		st.renderedLocale = nil
		st.ux, st.uy, st.uw, st.ub = nil, nil, nil, nil
		st.text = ""
		st.speaker = ""
	end
	local frame, bg, sp, txt
	if kind == "spell" then
		frame, bg, sp, txt = E.spellSubFrame, E.spellSubBg, E.spellSubSpeaker, E.spellSubText
	else
		frame, bg, sp, txt = E.bombSubFrame, E.bombSubBg, E.bombSubSpeaker, E.bombSubText
	end
	if frame and frame:IsShown() then frame:Hide() end
	if bg and bg:IsShown() then bg:Hide() end
	if sp and sp:IsShown() then sp:Hide() end
	if txt and txt:IsShown() then txt:Hide() end
end
SU.hideNameSubtitleOverlays = function()
	hideNameOverlay("spell")
	hideNameOverlay("bomb")
end

-- Delayed translation overlay for the enemy spellcard and player bomb name
-- declarations (presentation only). Uses the shared Subtitles lookup +
-- PlaceTextPanel helper and the banner layout stored by the renderer (already
-- rebased inside the compact fullscreen uncovered strip). Timing uses the
-- paused-aware per-declaration visual tick age maintained in stepVisualTick.
local function updateNameSubtitle(v, kind)
	if not v then return end
	local isSpell = kind == "spell"
	local st = isSpell and SU.spellSubtitle or SU.bombSubtitle
	local active, id, jpName, age, layout
	if isSpell then
		active = v.spellDeclActive == true and v.spellNameVM ~= nil
			and not v.spellNameVM.finished and v.spellNameVM.visible ~= false and not v.spellEnded
		id = v.spellNameId
		jpName = v.spellNameJp
		age = v.spellDeclAge or 0
		layout = v.spellBannerLayout
	else
		active = v.bombDeclActive == true and v.bombNameVM ~= nil
			and not v.bombNameVM.finished and v.bombNameVM.visible ~= false
		id = v.bombNameId
		jpName = v.bombNameJp
		age = v.bombDeclAge or 0
		layout = v.bombBannerLayout
	end
	if not active or not layout or not layout.valid or not layout.union or (layout.union.w or 0) <= 0 then
		if st.shown or st.renderedId ~= nil then hideNameOverlay(kind) end
		return
	end
	local tr = E.data and E.data.translations
	if not tr then
		local gd = rawget(_G, "FlightpathTouhouData")
		if type(gd) == "table" then tr = gd.translations end
	end
	local locale = "off"
	if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
	if locale == "off" or not tr then
		if st.shown or st.renderedId ~= nil then hideNameOverlay(kind) end
		return
	end
	if st.lookupId ~= id or st.lookupName ~= jpName or st.lookupLocale ~= locale
		or st.lookupTr ~= tr then
		st.lookupId, st.lookupName, st.lookupLocale, st.lookupTr = id, jpName, locale, tr
		local entry = nil
		if T.Subtitles then
			if isSpell and T.Subtitles.GetSpellEntry then
				entry = T.Subtitles.GetSpellEntry(tr, locale, id, jpName)
			elseif (not isSpell) and T.Subtitles.GetBombEntry then
				entry = T.Subtitles.GetBombEntry(tr, locale, id, jpName)
			end
		end
		local text = nil
		if type(entry) == "table" and type(entry.lines) == "table" and #entry.lines > 0 then
			text = table.concat(entry.lines, "\n")
		else
			entry = nil
		end
		st.lookupEntry = entry
		st.lookupText = text
	end
	local entry = st.lookupEntry
	if not entry then
		if st.shown or st.renderedId ~= nil then hideNameOverlay(kind) end
		return
	end
	local delay = T.Settings and T.Settings.GetSubtitleDelay and T.Settings.GetSubtitleDelay() or 0.4
	local delayTicks = T.Subtitles.DelayTicks()
	if not T.Subtitles.IsDue(age, delayTicks) then
		if st.shown or st.renderedId ~= nil then hideNameOverlay(kind) end
		return
	end
	local u = layout.union
	local x = floor(u.x)
	local y = floor(u.y)
	if x < 0 then x = 0 end
	if y < 0 then y = 0 end
	local width = math.ceil(u.x + u.w) - x
	if width < 1 then width = 1 end
	local jpBottom = math.ceil(u.y + u.h)
	local text = st.lookupText or ""
	local speaker = entry.speaker or ""
	local colorToken = entry.color
	local changed = not st.shown
		or st.renderedId ~= id
		or st.renderedName ~= jpName
		or st.renderedEntry ~= entry
		or st.renderedLocale ~= locale
		or st.ux ~= x or st.uy ~= y or st.uw ~= width or st.ub ~= jpBottom
	if not changed then return end
	local frame, bg, sp, txt
	if isSpell then
		frame, bg, sp, txt = E.spellSubFrame, E.spellSubBg, E.spellSubSpeaker, E.spellSubText
	else
		frame, bg, sp, txt = E.bombSubFrame, E.bombSubBg, E.bombSubSpeaker, E.bombSubText
	end
	local viewH = E.VIEW_H or 480
	local panelH = T.Subtitles.PlaceTextPanel({
		frame = frame, bg = bg, speaker = sp, text = txt,
	}, {
		x = x, y = y, width = width, text = text, speaker = speaker,
		colorToken = colorToken, pad = 3, jpBottom = jpBottom,
		viewH = viewH, maxH = viewH - y - 1,
	})
	if not panelH then return end
	st.shown = true
	st.renderedId = id
	st.renderedName = jpName
	st.renderedEntry = entry
	st.renderedLocale = locale
	st.ux, st.uy, st.uw, st.ub = x, y, width, jpBottom
	st.panelX, st.panelY, st.panelW, st.panelH = x, y, width, panelH
	st.jpX, st.jpY, st.jpW, st.jpH = u.x, u.y, u.w, u.h
	st.text = text
	st.speaker = speaker
	st.id = id
	st.locale = locale
	st.age = age
	st.delay = delay
	st.delayTicks = delayTicks
end

SU.syncNameSubtitles = function(v)
	-- The first rendered frame a declaration name VM is active/drawn is the
	-- age reference tick (age 0); clear the fresh flag after evaluating the
	-- overlay so later 60 Hz visual ticks advance it exactly once each.
	updateNameSubtitle(v, "spell")
	updateNameSubtitle(v, "bomb")
	if v.spellDeclFresh then v.spellDeclFresh = false end
	if v.bombDeclFresh then v.bombDeclFresh = false end
end

local function subtitleLookupLocale(tr, locale)
	if type(tr) ~= "table" or locale == nil or locale == "off" then return nil end
	local loc = tr[locale]
	if type(loc) ~= "table" then return nil end
	return loc
end

-- Compute the union rect of the visible Japanese text cells in view coords
-- and refresh the overlay widgets when the rendered state changes.
local function updateSubtitleOverlay(v, d, dl)
	local st = SU.subtitle
	local tr = E.data and E.data.translations
	if not tr then
		local gd = rawget(_G, "FlightpathTouhouData")
		if type(gd) == "table" then tr = gd.translations end
	end
	local locale = "off"
	if T.Settings and T.Settings.GetLocale then locale = T.Settings.GetLocale() end
	local loc = subtitleLookupLocale(tr, locale)
	if locale == "off" or not loc or not d or not d.subKey or d.subStageKey == nil or d.subScriptKey == nil then
		if st.shown or st.renderedKey ~= nil then hideSubtitleOverlay() end
		return
	end
	local msg = loc.msg
	local stage = type(msg) == "table" and msg[d.subStageKey] or nil
	local script = type(stage) == "table" and stage[d.subScriptKey] or nil
	local entry = type(script) == "table" and script[d.subKey] or nil
	if type(entry) ~= "table" or type(entry.lines) ~= "table" then
		if st.shown or st.renderedKey ~= nil then hideSubtitleOverlay() end
		return
	end
	-- Two same-time slot-0 blocks are shown together in the two-row layout;
	-- merge their translations (base key <time>_0 + suffix <time>_N).
	local baseEntry = nil
	if d.subBaseKey then
		local be = type(script) == "table" and script[d.subBaseKey] or nil
		if type(be) == "table" and type(be.lines) == "table" then baseEntry = be end
	end
	local delayTicks = T.Subtitles.DelayTicks()
	local age = tonumber(d.subAge) or 0
	local want = T.Subtitles.IsDue(age, delayTicks)
	if not want then
		if st.shown or st.renderedKey ~= nil then hideSubtitleOverlay() end
		return
	end
	local x = (dl and dl.x or 80) + 1
	local y = (dl and dl.y or 384) + 1
	local width = (dl and dl.w or 288) - 2
	if width < 16 then width = 16 end
	local textX = (dl and dl.textX) or 96
	local textY1 = (dl and dl.textY1) or 388
	local textY2 = (dl and dl.textY2) or 412
	local maxTextW = (dl and dl.maxTextW) or 256
	local shifted = dl and dl.shifted == true
	local dx, dy, dw, dh = dl and dl.x or 80, dl and dl.y or 384, dl and dl.w or 288, dl and dl.h or 48
	local changed = not st.shown
		or st.renderedKey ~= d.subKey
		or st.renderedBase ~= baseEntry
		or st.renderedScript ~= d.script
		or st.renderedStage ~= d.subStageKey
		or st.renderedLocale ~= locale
		or st.renderedEntry ~= entry
		or st.dx ~= dx or st.dy ~= dy or st.dw ~= dw or st.dh ~= dh
		or st.textX ~= textX or st.textY1 ~= textY1 or st.textY2 ~= textY2
		or st.maxTextW ~= maxTextW or st.shifted ~= shifted
	if not changed then return end

	-- Compute the Japanese text rect (visible cells in the two rows).
	local cells = E.stageData and E.stageData.dialogue and E.stageData.dialogue.textCells
	local jpX, jpY, jpR, jpB = textX, textY1, textX, textY1 + 18
	local anyLine = false
	if cells then
		for i = 1, 2 do
			local ln = d.lines and d.lines[i]
			local cell = ln and ln.cell and cells[ln.cell]
			if cell then
				local rowY = (i == 1) and textY1 or textY2
				local cw = cell.w
				if shifted and cw > maxTextW then cw = maxTextW end
				local r = textX + cw
				local b = rowY + (cell.h or 18)
				if not anyLine then
					jpX, jpY, jpR, jpB = textX, rowY, r, b
					anyLine = true
				else
					if textX < jpX then jpX = textX end
					if rowY < jpY then jpY = rowY end
					if r > jpR then jpR = r end
					if b > jpB then jpB = b end
				end
			end
		end
	end
	if not anyLine then
		jpR = textX + maxTextW
		jpB = textY2 + 18
	end

	local lines = entry.lines
	local speaker = entry.speaker
	local colorToken = entry.color
	if baseEntry then
		local merged = {}
		local bl = baseEntry.lines
		for i = 1, #bl do merged[#merged + 1] = tostring(bl[i]) end
		for i = 1, #lines do merged[#merged + 1] = tostring(lines[i]) end
		lines = merged
		speaker = speaker or baseEntry.speaker
		colorToken = colorToken or baseEntry.color
	end
	local text = table.concat(lines, "\n")
	if speaker == nil then speaker = "" end

	local bg = E.subtitleBg
	local sp = E.subtitleSpeaker
	local txt = E.subtitleText
	local frame = E.subtitleFrame
	if not (bg and sp and txt and frame) then return end
	local viewH = E.VIEW_H or 480
	local panelH = T.Subtitles.PlaceTextPanel({
		frame = frame, bg = bg, speaker = sp, text = txt,
	}, {
		x = x, y = y, width = width, text = text, speaker = speaker,
		colorToken = colorToken, pad = 3, jpBottom = jpB,
		viewH = viewH, maxH = viewH - y - 1,
	})
	if not panelH then return end

	st.shown = true
	st.renderedKey = d.subKey
	st.renderedBase = baseEntry
	st.renderedScript = d.script
	st.renderedStage = d.subStageKey
	st.renderedLocale = locale
	st.renderedEntry = entry
	st.dx, st.dy, st.dw, st.dh = dx, dy, dw, dh
	st.textX, st.textY1, st.textY2, st.maxTextW, st.shifted = textX, textY1, textY2, maxTextW, shifted
	st.panelX, st.panelY, st.panelW, st.panelH = x, y, width, panelH
	st.jpX, st.jpY, st.jpW, st.jpH = jpX, jpY, jpR - jpX, jpB - jpY
	st.text = text
	st.speaker = speaker

end

function SU.advanceDialogue()
	if not E.sim or not E.sim.msgActive then return end
	if replayUI.mode == "record" and replayUI.recorder and T.Replay then
		T.Replay.RecordAdvance(replayUI.recorder, SU.runTick())
	end
	E.sim.msgActive = false
	E.sim.msgAdvances = (E.sim.msgAdvances or 0) + 1
	if SU then SU.dialogueAccum = 0 end
	hideSubtitleOverlay()
end
------------------------------------------------------------------------ dialogue / spellcard VM
-- Gui loads stage-face sheets at ANM sprite offsets A=+0, B=+2, C=+3.
-- Stage 6's face09b has two sprites (A0/A1), face10a one (B0) and face10b
-- one (C0); requests beyond loaded sprites fail like SetActiveSprite and
-- leave the portrait VM's current sprite unchanged. Stage 7 reloads the A
-- offset with face12c (one sprite) for msg 0 / 10 (GuiImpl::MsgRead), so
-- faceAKey switches to face_stage_alt_a for the rest of the stage.
local function stageFaceSprite(spriteArg, faceAKey)
	spriteArg = floor(tonumber(spriteArg) or 0)
	if spriteArg < 0 then return nil end
	if spriteArg < 2 then return faceAKey or "face_stage_a", spriteArg end
	if spriteArg == 2 then return "face_stage_b", 0 end
	local fb = Anm.GetFile("face_stage_b")
	if spriteArg == 3 and fb and fb.sprites[1] then return "face_stage_b", 1 end
	local fc = Anm.GetFile("face_stage_c")
	if fc and fc.sprites[spriteArg - 3] then return "face_stage_c", spriteArg - 3 end
	return nil
end

local function resolveFaceSprite(fileKey, localId)
	if not fileKey or localId == nil then return nil end
	local f = Anm.GetFile(fileKey)
	if not (f and f.sprites[localId]) then return nil end
	return fileKey, localId
end

local function lookupSpellcardEntry(name, id)
	local list = E.stageData and E.stageData.spellcardNames
	if not list then return nil end
	local len = name and #name or 0
	for i = 1, #list do
		local e = list[i]
		local bytes = e.bytes
		if bytes and #bytes == len then
			local same = true
			for b = 1, len do
				if string.byte(name, b) ~= bytes[b] then same = false; break end
			end
			if same then return e end
		end
	end
	for i = 1, #list do
		if list[i].id == id then return list[i] end
	end
	return list[1]
end

local function startSpellcardVisuals(v)
	local entry = E.sim and E.sim.spellcards and E.sim.spellcards[#E.sim.spellcards]
	local sprite = entry and entry.sprite or 0
	local name = entry and entry.name or ""
	local id = entry and entry.id or 0
	local sc = lookupSpellcardEntry(name, id)
	local dlg = E.stageData and E.stageData.dialogue
	v.spellNameCell = sc and dlg and dlg.textCells and dlg.textCells[sc.cell] or nil
	v.spellNameCellId = sc and sc.cell or nil
	v.spellNameBarLength = (sc and #(sc.bytes or {}) * 15 / 2 + 16) or 0
	v.spellNameVM = Anm.NewVM("text", 7)
	v.spellEnded = false
	v.spellNameId = sc and sc.id or id
	v.spellNameJp = sc and sc.name or name
	v.spellDeclAge = 0
	v.spellDeclFresh = true
	v.spellDeclActive = true
	v.spellBannerRefX = nil
	if v.spellNameVM and v.spellNameCell then
		local posX = v.spellNameVM.posX or 256
		local cw = v.spellNameCell.w or 0
		local len = v.spellNameBarLength or 0
		local nameLeft = posX + 128 - cw
		local barCX = posX + 128 - len * 16 / 15 / 2
		local minX = math.min(nameLeft, barCX - len / 2)
		local maxX = math.max(posX + 128, barCX + len / 2)
		v.spellBannerRefX = (minX + maxX) / 2
	end
	local fileKey, localId = stageFaceSprite(sprite, v.faceAKey)
	local faceKeys = v.faceCharKeys or characterFaceKeys()
	v.spellPortraitVM = Anm.NewVM(faceKeys[1], 3)
	fileKey, localId = resolveFaceSprite(fileKey, localId)
	if fileKey then Anm.SetStaticSprite(v.spellPortraitVM, fileKey, localId) end
end

-- Player bomb declaration (Gui::ShowBombNamePortrait / EndPlayerSpellcard):
-- face00a/face01a script 1 (FACE_BOMB_PORTRAIT) enters from the left with the
-- source sprite chosen by BombData.cpp (ReimuA/MarisaB = face A sprite 1,
-- ReimuB/MarisaA = face B sprite 1), while the bomb name uses text.anm
-- script 6 (ANM_SCRIPT_TEXT_BOMB_NAME, left banner). The bomb name cell and
-- metadata come from the imported local pack (shared.bombNames, 0.8.2).
local function bombNameEntry(shotKey)
	local list = E.data and E.data.bombNames
	if not list then return nil end
	return list[(floor(tonumber(shotKey) or 0)) + 1] or list[1]
end

local function startBombVisuals(v)
	local entry = bombNameEntry(E.combat and E.combat.shotKey)
	local faceKeys = v.faceCharKeys or characterFaceKeys()
	v.bombNameCell = nil
	v.bombNameCellId = nil
	v.bombNameBytes = nil
	v.bombNameBarLength = 0
	v.bombNameVM = nil
	v.bombPortraitVM = nil
	v.bombNameId = entry and entry.id or nil
	v.bombNameJp = entry and entry.name or nil
	v.bombDeclAge = 0
	v.bombDeclFresh = false
	v.bombDeclActive = false
	v.bombBannerRefX = nil
	if entry then
		local dlg = E.stageData and E.stageData.dialogue
		local cells = dlg and dlg.textCells or (E.data and E.data.textCells)
		v.bombNameCell = cells and entry.cell and cells[entry.cell] or nil
		v.bombNameCellId = entry.cell or nil
		v.bombNameBytes = entry.bytes
		v.bombNameBarLength = (#(entry.bytes or {}) * 15 / 2) + 16
		v.bombNameVM = Anm.NewVM("text", 6)
		v.bombDeclFresh = true
		v.bombDeclActive = true
		if v.bombNameVM and v.bombNameCell then
			local posX = v.bombNameVM.posX or 192
			local cw = v.bombNameCell.w or 0
			local len = v.bombNameBarLength or 0
			local nameLeft = posX - 128
			local nameRight = nameLeft + cw
			local barCX = posX + len * 16 / 15 / 2 - 128 - 16
			local minX = math.min(nameLeft, barCX - len / 2)
			local maxX = math.max(nameRight, barCX + len / 2)
			v.bombBannerRefX = (minX + maxX) / 2
		end
	end
	-- Script 1 lives in the character face A sheet; the source then overrides
	-- the active sprite with face A/B sprite 1 before the first draw.
	local portrait = Anm.NewVM(faceKeys[1], 1)
	if entry then
		local sheetKey = (entry.face == "b") and faceKeys[2] or faceKeys[1]
		local spriteId = floor(tonumber(entry.sprite) or 1)
		if not Anm.SetStaticSprite(portrait, sheetKey, spriteId) then
			Anm.SetStaticSprite(portrait, faceKeys[1], 1)
		end
	end
	v.bombPortraitVM = portrait
end

local function setDialoguePortraitScript(d, idx, scriptArg)
	if idx < 0 or idx > 1 then return end
	local sid = (idx == 0) and scriptArg or (2 + scriptArg)
	local faceKeys = d.faceKeys or characterFaceKeys()
	d.portraits[idx + 1] = Anm.NewVM(faceKeys[1], sid)
end

local function setDialoguePortraitSprite(d, idx, spriteArg)
	if idx < 0 or idx > 1 then return end
	local faceKeys = d.faceKeys or characterFaceKeys()
	local fileKey, localId
	if idx == 0 then
		if spriteArg < 2 then fileKey, localId = faceKeys[1], spriteArg
		elseif spriteArg < 4 then fileKey, localId = faceKeys[2], spriteArg - 2
		else fileKey, localId = faceKeys[3], spriteArg - 4 end
	else
		fileKey, localId = stageFaceSprite(spriteArg, d.faceAKey)
	end
	fileKey, localId = resolveFaceSprite(fileKey, localId)
	local vm = d.portraits[idx + 1]
	if not vm then
		vm = Anm.NewVM(faceKeys[1], idx == 0 and 0 or 2)
		d.portraits[idx + 1] = vm
	end
	if fileKey then Anm.SetStaticSprite(vm, fileKey, localId) end
end

local function startDialogueState(v, scriptId)
	-- GuiImpl::MsgRead on Stage 7 reloads face12c into FACE_STAGE_A and eff07
	-- into ANM_OFFSET_EFFECTS for msg 0 / 10; both persist for the stage.
	if E.sim and (E.sim.stageId or 0) >= 7 and (scriptId == 0 or scriptId == 10) then
		v.faceAKey = "face_stage_alt_a"
		v.effectsKey = "effects_alt"
		v.fxCloudSheet = "fx_cloud_alt"
	end
	local sid = E.activeStageId or (E.stageData and E.stageData.id) or 1
	local d = {
		active = true, script = scriptId, sim = E.sim, timer = 0, pause = 0,
		ignoreWait = 0, skippable = true, cursor = 1,
		faceAKey = v.faceAKey or "face_stage_a",
		faceKeys = v.faceCharKeys or characterFaceKeys(),
		lines = {}, portraits = {}, instrs = nil, fallback = true,
		subStageKey = tostring(sid),
		subScriptKey = scriptId ~= nil and tostring(scriptId) or nil,
		subKey = nil, subBaseKey = nil, subAge = 0, subFresh = false,
	}
	local dlg = E.stageData and E.stageData.dialogue
	if scriptId ~= nil and dlg and dlg.scripts and dlg.scripts[scriptId] then
		d.instrs = dlg.scripts[scriptId]
		d.fallback = false
	end
	v.dialogue = d
	return d
end

local function syncDialogueState(v)
	if not E.sim then return end
	local d = v.dialogue
	if E.sim.msgActive then
		-- Sim stores the raw timeline MSG_READ arg in msgScript and the
		-- character-adjusted msgN.dat script index in msgScriptId (Marisa is
		-- offset by 10 scripts; Stage 5 Easy arg 1 quirk script 3).
		local scriptId = E.sim.msgScriptId
		if scriptId == nil then scriptId = E.sim.msgScript end
		if not d or not d.active or d.script ~= scriptId or d.sim ~= E.sim then
			d = startDialogueState(v, scriptId)
		end
	elseif d and d.active then
		d.active = false
		hideSubtitleOverlay()
	end
end

local function stepDialogueState(v)
	local d = v.dialogue
	if not d or not d.active then return end
	if d.finished then hideSubtitleOverlay() return end
	-- Subtitle delay runs on the fixed 60 Hz dialogue clock (one step per
	-- game tick while playing, frozen on pause); a new text instruction below
	-- resets it to 0 and marks the line fresh so the first drawn frame stays
	-- at age 0 even if several 60 Hz dialogue ticks are processed in one
	-- OnUpdate frame.
	if not d.subFresh then d.subAge = (d.subAge or 0) + 1 end
	for i = 1, 2 do
		local ln = d.lines[i]
		if ln then
			ln.age = (ln.age or 0) + 1
			ln.alpha = min(255, floor(ln.age * 255 / 12))
		end
		local vm = d.portraits[i]
		if vm and not vm.finished then Anm.Step(vm) end
	end
	local instrs = d.instrs
	if not instrs then return end
	local guard = 0
	while d.cursor <= #instrs do
		guard = guard + 1
		if guard > 2000 then break end
		local ins = instrs[d.cursor]
		if d.timer < (ins.t or 0) then break end
		local op = ins.o
		local a = ins.a or {}
		if op == 0 then -- MSGDELETE
			d.active = false
			d.finished = true
			hideSubtitleOverlay()
			if E.sim.msgActive then
				SU.advanceDialogue()
			end
			return
		elseif op == 1 then -- PORTRAITANMSCRIPT
			setDialoguePortraitScript(d, floor(a[1] or 0), floor(a[2] or 0))
			d.cursor = d.cursor + 1
		elseif op == 2 then -- PORTRAITANMSPRITE
			setDialoguePortraitSprite(d, floor(a[1] or 0), floor(a[2] or 0))
			d.cursor = d.cursor + 1
		elseif op == 3 or op == 8 then -- TEXTDIALOGUE / TEXTINTRO
			local lineIdx = floor(a[2] or 0)
			if lineIdx < 0 or lineIdx > 1 then lineIdx = 0 end
			-- Two msg instructions at the same frame both carry textLine 0 in
			-- msg1.dat (e.g. script 0 at t=60). The original sprite overwrite
			-- would lose the first line; show the second line on row 1.
			if op == 3 and lineIdx == 0 and d.lastLineT == ins.t and d.lastLineIdx == 0
				and not d.lines[2] then
				lineIdx = 1
			end
			if op == 3 and lineIdx == 0 then d.lines[2] = nil end
			d.lines[lineIdx + 1] = { cell = ins.cell, text = ins.text, age = 0, alpha = 0, color = a[1] }
			d.lastLineT, d.lastLineIdx = ins.t, lineIdx
			-- Translation block key for this text instruction (presentation
			-- only): every newly visible Japanese line restarts the delay.
			if T.Subtitles and T.Subtitles.BlockKeyAt then
				local key = T.Subtitles.BlockKeyAt(instrs, d.cursor)
				d.subKey = key
				d.subBaseKey = nil
				if type(key) == "string" then
					local tt, ord = key:match("^(%d+)_(%d+)$")
					if tt and tonumber(ord) and tonumber(ord) > 0 then
						d.subBaseKey = tt .. "_0"
					end
				end
				d.subAge = 0
				d.subFresh = true
			end
			d.cursor = d.cursor + 1
		elseif op == 4 then -- WAIT
			local wait = floor(a[1] or 0)
			if d.pause < wait then
				d.pause = d.pause + 1
				return
			end
			d.pause = 0
			d.cursor = d.cursor + 1
		elseif op == 5 then -- ANMINTERRUPT
			local idx = floor(a[1] or 0)
			local id = floor(a[2] or 0)
			if idx < 2 then
				local vm = d.portraits[idx + 1]
				if vm then Anm.Interrupt(vm, id) end
			end
			d.cursor = d.cursor + 1
		elseif op == 6 then -- ECLRESUME
			d.ignoreWait = d.ignoreWait + 1
			d.cursor = d.cursor + 1
		elseif op == 7 then -- MUSIC (stage BGM is driven by sim.bossPresent)
			d.cursor = d.cursor + 1
		elseif op == 9 then -- STAGERESULTS (stage-clear score bonus)
			if E.sim then E.sim.stageResultsFinished = 1 end
			d.cursor = d.cursor + 1
		elseif op == 11 or op == 12 then -- STAGEEND / MUSICFADEOUT
			d.cursor = d.cursor + 1
		elseif op == 10 then -- MSGHALT
			return
		elseif op == 13 then -- WAITSKIPPABLE
			d.skippable = (floor(a[1] or 0) ~= 0)
			d.cursor = d.cursor + 1
		else
			d.cursor = d.cursor + 1
		end
	end
	d.timer = d.timer + 1
end

local function drawDialogueState(v)
	local d = v.dialogue
	local show = E.sim and E.sim.msgActive and d and d.active and not d.finished
	if not show then
		hideSubtitleOverlay()
		if SU.dialogueUiShown then
			if SU.dialogueBoxShown then
				SU.dialogueBoxShown = false
				if E.dialogueBox then E.dialogueBox:Hide() end
			end
			if SU.dialogueTextShown then
				SU.dialogueTextShown = false
				if E.dialogueText then E.dialogueText:Hide() end
			end
			SU.dialogueUiShown = false
		end
		return
	end
	-- Box height slides in over the first 60 ticks (source DrawDialogue).
	local dl = SU.dialogueLayout
	local boxW = (dl and dl.w) or 288
	local h = 48
	if d.instrs and d.timer < 60 then h = max(1, floor(d.timer * 48 / 60)) end
	if E.dialogueBox then
		if SU.dialogueBoxH ~= h or SU.dialogueBoxW ~= boxW then
			SU.dialogueBoxH = h
			SU.dialogueBoxW = boxW
			E.dialogueBox:SetSize(boxW, h)
		end
		if not SU.dialogueBoxShown then
			SU.dialogueBoxShown = true
			SU.dialogueUiShown = true
			E.dialogueBox:Show()
		end
	end
	if d.fallback then
		hideSubtitleOverlay()
		if E.dialogueText then
			if not SU.dialogueTextShown then
				SU.dialogueTextShown = true
				SU.dialogueUiShown = true
				E.dialogueText:Show()
			end
			setText(E.dialogueText, "DIALOGUE  -  press Z or Enter to continue")
		end
		return
	end
	if SU.dialogueTextShown then
		SU.dialogueTextShown = false
		if E.dialogueText then E.dialogueText:Hide() end
		if not SU.dialogueBoxShown then SU.dialogueUiShown = false end
	end
	-- Portraits (face ANM scripts/positions are in 640x480 view coordinates).
	for i = 1, 2 do
		local vm = d.portraits[i]
		if vm and vm.visible then
			drawVM("ui", vm, vm.posX - PF_X, vm.posY - PF_Y, nil)
		end
	end
	-- Two dialogue lines at the text.anm script positions (view 96,388/412),
	-- rebased with the box in the compact fullscreen overlay layout. Drawn on
	-- the dialogue layer above portraits so text is never hidden behind them.
	local dlg = E.stageData and E.stageData.dialogue
	local cells = dlg and dlg.textCells
	local sheets = stageSheets()
	local textX = (dl and dl.textX) or 96
	local textY1 = (dl and dl.textY1) or 388
	local textY2 = (dl and dl.textY2) or 412
	local maxTextW = (dl and dl.maxTextW) or 256
	local shifted = dl and dl.shifted == true
	for i = 1, 2 do
		local ln = d.lines[i]
		local cell = ln and ln.cell and cells and cells[ln.cell]
		if cell then
			local a = (ln.alpha or 0) / 255
			if a > 0.004 then
				local textSheet, sheetKey = textSheetForCell(sheets, cell)
				local texW = textSheet and textSheet.width or SPRITE_SHEET
				local texH = textSheet and textSheet.height or SPRITE_SHEET
				local x = textX - PF_X
				local y = (i == 1 and textY1 or textY2) - PF_Y
				local drawW = cell.w
				if shifted and drawW > maxTextW then drawW = maxTextW end
				drawRect("dlg", sheetKey, x, y, drawW, cell.h,
					cell.x / texW, cell.y / texH, (cell.x + cell.w) / texW, (cell.y + cell.h) / texH,
					1, 1, 1, a)
			end
		end
	end
	updateSubtitleOverlay(v, d, dl)
	-- First drawn frame of a new JP line is the delay reference tick (age 0).
	if d.subFresh then d.subFresh = false end
end
local function hideDialogue()
	hideSubtitleOverlay()
	SU.hideNameSubtitleOverlays()
	if SU.dialogueUiShown then
		if SU.dialogueBoxShown then
			SU.dialogueBoxShown = false
			if E.dialogueBox then E.dialogueBox:Hide() end
		end
		if SU.dialogueTextShown then
			SU.dialogueTextShown = false
			if E.dialogueText then E.dialogueText:Hide() end
		end
		SU.dialogueUiShown = false
	end
	SU.dialogueBoxH = nil
	SU.dialogueBoxW = nil
end
	return { startSpellcardVisuals = startSpellcardVisuals, startBombVisuals = startBombVisuals, syncDialogueState = syncDialogueState, stepDialogueState = stepDialogueState, drawDialogueState = drawDialogueState, hideDialogue = hideDialogue }
end

return M
