-- Flightpath Touhou: save-slot UI, summaries, selection and save/resume helpers (moved from stage_play.lua).
-- Pure code move: functions keep their bodies and are installed into the
-- existing Play/SU tables by stage_play.lua; mutable stage_play locals are
-- reached through the shared E context so behaviour stays identical.
local T = FlightpathTouhou
local M = {}
T.StageSaves = M

function M.install(E)
	local COLORS = E.COLORS
	local DIFFICULTY_NAMES = E.DIFFICULTY_NAMES
	local Play = E.Play
	local SU = E.SU
	local buildUI = E.buildUI
	local ensureData = E.ensureData
	local floor = E.floor
	local formatScore = E.formatScore
	local hideDialogue = E.hideDialogue
	local label = E.label
	local makeButton = E.makeButton
	local menuDescription = E.menuDescription
	local newSimulation = E.newSimulation
	local persistSelection = E.persistSelection
	local preloadStageTextures = E.preloadStageTextures
	local prewarmPools = E.prewarmPools
	local refreshFooter = E.refreshFooter
	local refreshStageData = E.refreshStageData
	local refreshStageLabels = E.refreshStageLabels
	local replayUI = E.replayUI
	local resolveStage = E.resolveStage
	local saveState = E.saveState
	local setText = E.setText
	local settingsUI = E.settingsUI
	local shotName = E.shotName
	local showCard = E.showCard
	local stageInfo = E.stageInfo

function SU.saveStageExists(id)
	local d = ensureData()
	return d ~= nil and resolveStage(d, id) ~= nil
end

function SU.currentSave()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.Read) then return nil end
	return T.Save.Read(db, SU.saveStageExists)
end

local function saveDifficultyName(save)
	if (tonumber(save.stage) or 1) >= 7 then return "Extra" end
	return DIFFICULTY_NAMES[tonumber(save.difficulty) or 1] or "Normal"
end

local function saveShotName(save)
	return shotName(save.character, save.shot)
end

function SU.saveSummaryLine(save)
	local extra = ""
	if save.state then extra = string.format("  -  Tick %d (mid-stage checkpoint)", floor(save.tick or 0)) end
	local cont = floor(tonumber(save.continues) or 0)
	if cont > 0 then
		extra = extra .. "  -  Continued  -  Continues used: " .. cont
	end
	local campaign = save.campaign == true and "Campaign  -  " or ""
	return string.format("%sStage %d  -  %s  -  %s  -  Score %s  Lives %d  Bombs %d  Power %d%s",
		campaign, save.stage, saveDifficultyName(save), saveShotName(save), formatScore(save.score),
		save.lives, save.bombs, save.power, extra)
end

function SU.saveSummary(save)
	local extra = ""
	if save.state then extra = string.format("   Tick %d", floor(save.tick or 0)) end
	local cont = floor(tonumber(save.continues) or 0)
	if cont > 0 then extra = extra .. "   Continues used: " .. cont end
	return string.format("Saved run: %s\nScore %s   Lives %d   Bombs %d   Power %d%s",
		string.format("Stage %d  -  %s  -  %s", save.stage, saveDifficultyName(save), saveShotName(save)),
		formatScore(save.score), save.lives, save.bombs, save.power, extra)
end
-- Save-slot panel: list/select/create/rename/delete manual save slots and
-- their named run snapshots (the active slot's save stays at play.save).
function SU.refreshSlotPanel()
	if not SU.slotUI.panel then return end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = {}
	if T.Save and T.Save.ListSlots then
		list = T.Save.ListSlots(db, SU.saveStageExists)
	elseif T.Save and T.Save.EnsureSlots then
		T.Save.EnsureSlots(db, SU.saveStageExists)
	end
	local count = #list
	if count == 0 then
		SU.slotUI.index = 0
	else
		SU.slotUI.index = floor(tonumber(SU.slotUI.index) or 1)
		if SU.slotUI.index < 1 then SU.slotUI.index = 1 end
		if SU.slotUI.index > count then SU.slotUI.index = count end
	end
	local sel = count > 0 and list[SU.slotUI.index] or nil
	setText(SU.slotUI.title, "SAVE SLOTS")
	if sel then
		local status = sel.active and "active" or "inactive"
		local saveLine
		if sel.save then
			saveLine = SU.saveSummaryLine(sel.save)
		else
			saveLine = "Empty slot - no saved run."
		end
		setText(SU.slotUI.desc, "Slot " .. SU.slotUI.index .. " of " .. count ..
			"  -  " .. sel.name .. "  (" .. status .. ")\n" ..
			saveLine .. "\n" ..
			"Switch selects the slot used by run saves; New creates and selects one.\n" ..
			"Rename above or /fpttouhou slots new|select|rename|delete|clear")
		setText(SU.slotUI.countLabel, "Slot " .. SU.slotUI.index .. " of " .. count)
		if SU.slotUI.nameInput and SU.slotUI.nameInput.SetText then
			SU.slotUI.nameInput:SetText(sel.name)
		end
	else
		setText(SU.slotUI.desc, "No save slots.")
		setText(SU.slotUI.countLabel, "0 slots")
		if SU.slotUI.nameInput and SU.slotUI.nameInput.SetText then
			SU.slotUI.nameInput:SetText("")
		end
	end
	local b = SU.slotUI.buttons
	if b.rename then b.rename:SetEnabled(sel ~= nil) end
	if b.switch then b.switch:SetEnabled(sel ~= nil and not sel.active) end
	if b.new then b.new:SetEnabled(count < (T.Save and T.Save.MAX_SLOTS or 8)) end
	if b.clear then b.clear:SetEnabled(sel ~= nil and sel.hasSave) end
	if b.delete then b.delete:SetEnabled(count > 1) end
	if b.prev then b.prev:SetEnabled(count > 1) end
	if b.next then b.next:SetEnabled(count > 1) end
end

function SU.buildSlotWidgets(parent)
	local function renameSlot()
		if not (T.Save and SU.slotUI.nameInput) then return end
		local text = SU.slotUI.nameInput.GetText and SU.slotUI.nameInput:GetText() or ""
		local info = Play.RenameSaveSlot(SU.slotUI.index, text)
		if info then
			T.Print("Save slot " .. info.index .. " renamed to [" .. info.name .. "].")
		end
	end
	local function switchSlot()
		local info = Play.SelectSaveSlot(SU.slotUI.index)
		if info then
			T.Print("Active save slot: " .. info.index .. " [" .. info.name .. "]" ..
				(info.hasSave and " - Resume Run available." or " - empty."))
		end
	end
	local function newSlot()
		local info, err = Play.CreateSaveSlot("")
		if info then
			T.Print("Created save slot " .. info.index .. " (" .. info.name .. ") and made it active.")
		elseif err then
			T.Print("Could not create a save slot: " .. tostring(err) .. ".")
		end
	end
	local function clearSlot()
		local info = Play.ClearSaveSlot(SU.slotUI.index)
		if info then
			T.Print("Save slot " .. info.index .. " (" .. info.name .. ") cleared.")
		end
	end
	local function deleteSlot()
		local removed, err = Play.DeleteSaveSlot(SU.slotUI.index)
		if removed then
			T.Print("Save slot " .. removed.index .. " (" .. removed.name .. ") deleted.")
		elseif err then
			T.Print("Could not delete save slot: " .. tostring(err) .. ".")
		end
	end
	SU.slotUI.panel = CreateFrame("Frame", nil, parent)
	local bg = SU.slotUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(SU.slotUI.panel, bg, SU.SUBMENU_LAYOUT.slots.w, SU.SUBMENU_LAYOUT.slots.h, parent)
	SU.slotUI.title = label(SU.slotUI.panel, "GameFontNormalLarge", "CENTER", 0, 212, "SAVE SLOTS", COLORS.gold)
	SU.slotUI.nameLabel = label(SU.slotUI.panel, "GameFontNormal", "CENTER", -210, 168, "Slot name", COLORS.dim, 70)
	local input = CreateFrame("EditBox", nil, SU.slotUI.panel)
	input:SetSize(200, 26)
	input:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -35, 168)
	if input.SetAutoFocus then input:SetAutoFocus(false) end
	if input.SetMaxLetters then input:SetMaxLetters((T.Save and T.Save.MAX_NAME) or 24) end
	if input.SetFont then pcall(input.SetFont, input, "GameFontNormal") end
	if input.SetTextInsets then pcall(input.SetTextInsets, input, 6, 4, 6, 4) end
	if input.EnableMouse then input:EnableMouse(true) end
	if input.SetText then input:SetText("") end
	SU.slotUI.nameInput = input
	SU.slotUI.desc = label(SU.slotUI.panel, "GameFontNormal", "CENTER", 0, 86, "", COLORS.text, 540)
	SU.slotUI.desc:SetJustifyH("CENTER")
	SU.slotUI.countLabel = label(SU.slotUI.panel, "GameFontNormal", "CENTER", 0, -82, "Slot 1 of 1", COLORS.gold)

	local prev = makeButton(SU.slotUI.panel, "<", 40, 24, "secondary", function()
		local count = T.Save and #T.Save.ListSlots(rawget(_G, "FlightpathTouhouDB"), SU.saveStageExists) or 0
		if count <= 0 then return end
		SU.slotUI.index = ((SU.slotUI.index - 2) % count) + 1
		SU.refreshSlotPanel()
	end)
	prev:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -150, -82)
	local nextBtn = makeButton(SU.slotUI.panel, ">", 40, 24, "secondary", function()
		local count = T.Save and #T.Save.ListSlots(rawget(_G, "FlightpathTouhouDB"), SU.saveStageExists) or 0
		if count <= 0 then return end
		SU.slotUI.index = (SU.slotUI.index % count) + 1
		SU.refreshSlotPanel()
	end)
	nextBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 150, -82)

	local renameBtn = makeButton(SU.slotUI.panel, "Rename", 100, 26, "secondary", renameSlot)
	renameBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 125, 168)
	if input.SetScript then
		input:SetScript("OnEnterPressed", function() renameSlot() end)
		input:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	end

	local switchBtn = makeButton(SU.slotUI.panel, "Switch Slot", 160, 30, "primary", switchSlot)
	switchBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -85, -120)
	local newBtn = makeButton(SU.slotUI.panel, "New Slot", 130, 30, "secondary", newSlot)
	newBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 90, -120)
	local clearBtn = makeButton(SU.slotUI.panel, "Clear Save", 130, 24, "secondary", clearSlot)
	clearBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", -110, -164)
	local deleteBtn = makeButton(SU.slotUI.panel, "Delete Slot", 130, 24, "secondary", deleteSlot)
	deleteBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 110, -164)
	local backBtn = makeButton(SU.slotUI.panel, "Back", 130, 26, "primary", function()
		Play.CloseSaveSlots()
	end)
	backBtn:SetPoint("CENTER", SU.slotUI.panel, "CENTER", 0, -208)
	SU.slotUI.buttons = {
		switch = switchBtn, new = newBtn, clear = clearBtn, delete = deleteBtn,
		rename = renameBtn, prev = prev, next = nextBtn, back = backBtn,
	}
	SU.slotUI.panel:Hide()
end
SU.captureProgress = function(reason)
	if not E.sim or not E.combat then return nil end
	if saveState.practice or saveState.replay then return nil end
	if saveState.continued or (tonumber(E.sim.continues) or 0) > 0 then return nil end
	if not (T.Save and T.Save.Capture) then return nil end
	refreshStageData()
	local snapshot = T.Save.Capture(E.sim, {
		stage = (E.stageData and E.stageData.id) or E.activeStageId,
		difficulty = E.activeDifficulty,
		character = E.activeCharacter,
		shot = E.activeShotType,
		seed = saveState.seed,
		campaign = saveState.campaign == true,
		reason = reason or "checkpoint",
	})
	if snapshot then
		local db = rawget(_G, "FlightpathTouhouDB")
		if type(db) == "table" then
			if type(db.play) ~= "table" then db.play = {} end
			if T.Save and T.Save.Write then
				T.Save.Write(db, snapshot)
			else
				db.play.save = snapshot
				if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("checkpoint", "checkpoint") end
			end
		end
	end
	return snapshot
end

function Play.CaptureProgress(reason)
	return SU.captureProgress(reason)
end
function Play.ResumeSavedRun()
	if not buildUI() then return false end
	SU.flushPendingBroadcast()
	SU.flushStageLoad()
	local save = SU.currentSave()
	if not save then return false end
	if not SU.stageAllowed(save.stage) then return false end
	if T.Settings and T.Settings.SetCampaign then T.Settings.SetCampaign(save.campaign == true) end
	-- Practice runs never write run saves, so resuming a save always turns
	-- the independent practice toggle off.
	if T.Settings and T.Settings.SetPractice then T.Settings.SetPractice(false) end
	E.activeStageId = save.stage
	E.activeDifficulty = save.difficulty
	E.activeCharacter = save.character
	E.activeShotType = save.shot
	persistSelection("stage", E.activeStageId)
	persistSelection("difficulty", E.activeDifficulty)
	persistSelection("character", E.activeCharacter)
	persistSelection("shot", E.activeShotType)
	refreshStageData()
	if not E.stageData then
		if T.Save then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
		return false
	end
	refreshStageLabels()
	preloadStageTextures()
	prewarmPools()
	if not newSimulation({ seed = save.seed, restore = save, practice = false, campaign = save.campaign == true }) then
		if T.Save then T.Save.Clear(rawget(_G, "FlightpathTouhouDB")) end
		return false
	end
	refreshStageLabels()
	SU.captureProgress("resume")
	E.phase = "playing"
	E.overlay:Hide()
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	hideDialogue()
	if not Play.StartCapture() then
		E.phase = "paused"
		showCard("PAUSED", "Could not capture the keyboard (are you in combat?).\n\nClick Resume when ready.", "Resume", true, true)
		refreshFooter()
		return true
	end
	refreshFooter()
	Play.Render()
	return true
end

function Play.GetSavedRun()
	return SU.currentSave()
end

function Play.DescribeSave(save)
	local db = rawget(_G, "FlightpathTouhouDB")
	local summary = T.Save and T.Save.SlotSummary and T.Save.SlotSummary(db) or { name = "Slot 1" }
	if not save then save = SU.currentSave() end
	if not save then return "No saved run (slot: " .. tostring(summary.name) .. ")." end
	return "[" .. tostring(summary.name) .. "] " .. SU.saveSummaryLine(save)
end

function Play.SummarizeSave(save)
	if not save then return "empty" end
	return SU.saveSummaryLine(save)
end

function Play.DescribeSaveSlot(slot)
	if type(slot) ~= "table" then return "No save slot." end
	if not slot.save then return "Empty slot (no saved run)" end
	return SU.saveSummaryLine(slot.save)
end

function Play.ListSaveSlots()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.ListSlots) then return {} end
	return T.Save.ListSlots(db, SU.saveStageExists)
end

function Play.GetSaveSlot(index)
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.GetSlot) then return nil end
	return T.Save.GetSlot(db, index, SU.saveStageExists)
end

function Play.GetActiveSaveSlot()
	local db = rawget(_G, "FlightpathTouhouDB")
	if not (T.Save and T.Save.ActiveSlot) then return nil end
	return T.Save.ActiveSlot(db, SU.saveStageExists)
end

-- Drop an in-memory run/card when switching, creating or deleting slots.
-- saveFirst captures the current paused run into the old active slot before
-- abandoning it (unless the active slot itself is being deleted/cleared).
SU.abandonRunForSlotChange = function(saveFirst)
	if E.phase == "hidden" or E.phase == "menu" then return false end
	if E.sim and (E.phase == "playing" or E.phase == "paused") then
		if saveFirst then
			if E.phase == "playing" then
				Play.Pause("paused")
			else
				SU.captureProgress("pause")
			end
		end
		if replayUI.mode == "record" then SU.commitReplay("closed") end
	end
	Play.StopCapture()
	hideDialogue()
	SU.abandonVerification("unverified")
	SU.flushPendingBroadcast()
	E.sim, E.combat, E.visual = nil, nil, nil
	E.held = {}
	E.accumulator, E.clearTicks = 0, 0
	replayUI.mode = nil
	replayUI.recorder = nil
	replayUI.player = nil
	replayUI.record = nil
	replayUI.committed = false
	replayUI.verify = nil
	saveState.replay = false
	E.phase = "menu"
	return true
end

SU.refreshMenuAfterSlotChange = function()
	if E.frame and E.overlay and E.phase == "menu" then
		refreshStageData()
		local sid, shortName = stageInfo()
		E.overlay:Show()
		showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
			menuDescription(sid, shortName), SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
		refreshStageLabels()
	end
	if SU.slotUI.panel and SU.slotUI.panel:IsShown() then SU.refreshSlotPanel() end
	SU.refreshFooterSafe()
end

function Play.CreateSaveSlot(name)
	if not (T.Save and T.Save.CreateSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	SU.abandonRunForSlotChange(true)
	local info, err = T.Save.CreateSlot(db, name, SU.saveStageExists)
	if not info then return nil, err end
	SU.slotUI.index = info.index
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.SelectSaveSlot(index)
	if not (T.Save and T.Save.SelectSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if target.active then
		SU.slotUI.index = n
		SU.refreshSlotPanel()
		return target, false
	end
	SU.abandonRunForSlotChange(true)
	local info, changed = T.Save.SelectSlot(db, n, SU.saveStageExists)
	if not info then return nil, changed end
	SU.slotUI.index = n
	SU.refreshMenuAfterSlotChange()
	return info, true
end

function Play.DeleteSaveSlot(index)
	if not (T.Save and T.Save.DeleteSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if #list <= 1 then return nil, "cannot delete the last save slot" end
	if target.active then SU.abandonRunForSlotChange(false) end
	local removed, err = T.Save.DeleteSlot(db, n, SU.saveStageExists)
	if not removed then return nil, err end
	local newList = T.Save.ListSlots(db, SU.saveStageExists)
	local oldSel = SU.slotUI.index
	local newSel = oldSel
	if n < oldSel then newSel = oldSel - 1
	elseif n == oldSel then newSel = n end
	if newSel > #newList then newSel = #newList end
	if newSel < 1 then newSel = 1 end
	SU.slotUI.index = newSel
	SU.refreshMenuAfterSlotChange()
	return removed
end

function Play.ClearSaveSlot(index)
	if not (T.Save and T.Save.ClearSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local n = tonumber(index)
	if not n or n ~= floor(n) then return nil, "slot index out of range" end
	local list = T.Save.ListSlots(db, SU.saveStageExists)
	local target = list[n]
	if not target then return nil, "slot index out of range" end
	if target.active then SU.abandonRunForSlotChange(false) end
	T.Save.ClearSlot(db, n, SU.saveStageExists)
	SU.slotUI.index = n
	local info = T.Save.GetSlot(db, n, SU.saveStageExists)
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.RenameSaveSlot(index, name)
	if not (T.Save and T.Save.RenameSlot) then return nil, "Save module is not loaded." end
	local db = rawget(_G, "FlightpathTouhouDB")
	local info, err = T.Save.RenameSlot(db, index, name, SU.saveStageExists)
	if not info then return nil, err end
	SU.slotUI.index = info.index
	SU.refreshMenuAfterSlotChange()
	return info
end

function Play.OpenSaveSlots()
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	if not SU.slotUI.panel then return false end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = {}
	if T.Save and T.Save.ListSlots then
		list = T.Save.ListSlots(db, SU.saveStageExists)
	end
	for i = 1, #list do
		if list[i].active then SU.slotUI.index = i; break end
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	SU.refreshSlotPanel()
	SU.slotUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseSaveSlots()
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsSaveSlotsOpen()
	return SU.slotUI.panel ~= nil and SU.slotUI.panel:IsShown()
end

function Play.RefreshSaveSlots()
	if Play.IsSaveSlotsOpen() then SU.refreshSlotPanel() end
end

function Play.ToggleSaveSlots()
	if Play.IsSaveSlotsOpen() then return Play.CloseSaveSlots() end
	return Play.OpenSaveSlots()
end
end

return M
