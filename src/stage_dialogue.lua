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

function SU.advanceDialogue()
	if not E.sim or not E.sim.msgActive then return end
	if replayUI.mode == "record" and replayUI.recorder and T.Replay then
		T.Replay.RecordAdvance(replayUI.recorder, SU.runTick())
	end
	E.sim.msgActive = false
	E.sim.msgAdvances = (E.sim.msgAdvances or 0) + 1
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
	if entry then
		local dlg = E.stageData and E.stageData.dialogue
		local cells = dlg and dlg.textCells or (E.data and E.data.textCells)
		v.bombNameCell = cells and entry.cell and cells[entry.cell] or nil
		v.bombNameCellId = entry.cell or nil
		v.bombNameBytes = entry.bytes
		v.bombNameBarLength = (#(entry.bytes or {}) * 15 / 2) + 16
		v.bombNameVM = Anm.NewVM("text", 6)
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
	local d = {
		active = true, script = scriptId, sim = E.sim, timer = 0, pause = 0,
		ignoreWait = 0, skippable = true, cursor = 1,
		faceAKey = v.faceAKey or "face_stage_a",
		faceKeys = v.faceCharKeys or characterFaceKeys(),
		lines = {}, portraits = {}, instrs = nil, fallback = true,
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
	end
end

local function stepDialogueState(v)
	local d = v.dialogue
	if not d or not d.active then return end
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
end
local function hideDialogue()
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
