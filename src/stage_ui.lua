-- Flightpath Touhou: menu/footer buttons, cards, overlay panels, HUD/label helpers and menu layout (moved from stage_play.lua).
-- Pure code move: functions keep their bodies and are installed into the
-- existing Play/SU tables by stage_play.lua; mutable stage_play locals are
-- reached through the shared E context so behaviour stays identical.
local T = FlightpathTouhou
local M = {}
T.StageUI = M

function M.install(E)
	local COLORS = E.COLORS
	local DIFFICULTY_NAMES = E.DIFFICULTY_NAMES
	local FRAME_H = E.FRAME_H
	local FRAME_W = E.FRAME_W
	local HUD_X = E.HUD_X
	local PF_H = E.PF_H
	local PF_W = E.PF_W
	local PF_X = E.PF_X
	local PF_Y = E.PF_Y
	local Play = E.Play
	local SU = E.SU
	local VIEW_H = E.VIEW_H
	local VIEW_W = E.VIEW_W
	local difficultyName = E.difficultyName
	local ensureData = E.ensureData
	local floor = E.floor
	local formatScore = E.formatScore
	local hud = E.hud
	local layers = E.layers
	local persistSelection = E.persistSelection
	local replayUI = E.replayUI
	local saveState = E.saveState
	local selectedDifficultyFor = E.selectedDifficultyFor
	local setText = E.setText
	local settingsUI = E.settingsUI
	local setupTag = E.setupTag
	local shotName = E.shotName
	local stageInfo = E.stageInfo
	local stopMusicNow = E.stopMusicNow
	local summaryText = E.summaryText
	local updateMusic = E.updateMusic

function SU.startLabel(sid)
	sid = sid or E.activeStageId or 1
	local practice = SU.practiceMenuActive() and " (Practice)" or ""
	if SU.campaignMenuActive() then return "Start Campaign" .. practice end
	return "Start Stage " .. sid .. practice
end
function SU.hudTag(sid)
	local base = difficultyName(sid) .. "  -  " .. shotName()
	local activeRun = E.sim ~= nil and (E.phase == "playing" or E.phase == "paused" or E.phase == "gameover" or E.phase == "clear")
	local campaign = activeRun and saveState.campaign == true or ((not activeRun) and SU.campaignMenuActive())
	local practice = SU.practiceRunActive()
	if campaign then base = "Stage " .. tostring(sid) .. "  -  " .. base end
	if SU.isReplayActive() then
		local prefix = "Replay"
		if campaign then prefix = prefix .. "  -  Campaign" end
		if practice then prefix = prefix .. "  -  Practice" end
		if SU.runContinued() then prefix = prefix .. "  -  Continued" end
		return prefix .. "  -  " .. base
	end
	if practice then
		if campaign then
			local out = "Campaign  -  " .. base .. "  -  Practice"
			if SU.runContinued() then out = out .. "  -  Continued" end
			return out
		end
		if SU.runContinued() then return "Practice  -  Continued  -  " .. base end
		return "Practice  -  " .. base
	end
	if campaign then
		if SU.runContinued() then return "Campaign  -  Continued  -  " .. base end
		return "Campaign  -  " .. base
	end
	if SU.runContinued() then return "Continued  -  " .. base end
	return base
end
-- Score records (0.28.0): high scores per shot x difficulty and the stage
-- practice best table (pscr), persisted by T.Scores in SavedVariables.
function SU.diffKeyFor(sid)
	sid = tonumber(sid) or (E.stageData and E.stageData.id) or E.activeStageId or 1
	return DIFFICULTY_NAMES[selectedDifficultyFor(sid)] or "Normal"
end

function SU.highScoreForSelection(sid, shot, diff)
	local Scores = T.Scores
	if not Scores then return 0 end
	sid = tonumber(sid) or (E.stageData and E.stageData.id) or E.activeStageId or 1
	shot = shot or shotName()
	diff = diff or SU.diffKeyFor(sid)
	local practice = SU.practiceMenuActive and SU.practiceMenuActive() or false
	local campaign = SU.campaignMenuActive and SU.campaignMenuActive() or false
	return Scores.HighScoreForRun(shot, diff, sid, practice, campaign) or 0
end

function SU.updateHudHigh()
	if not hud or not hud.high then return end
	local value
	if E.sim then
		value = E.sim.highScore or 0
	else
		value = SU.highScoreForSelection()
	end
	setText(hud.high, "High " .. formatScore(value))
end
function SU.scoreSummaryLines(sid, shot, diff)
	local Scores = T.Scores
	if not Scores then return "" end
	sid = tonumber(sid) or (E.stageData and E.stageData.id) or E.activeStageId or 1
	shot = shot or shotName()
	diff = diff or SU.diffKeyFor(sid)
	if SU.campaignMenuActive and SU.campaignMenuActive() then
		local campHigh = Scores.GetCampaignHighScore(shot, diff) or 0
		local text = "\nCampaign high score (" .. diff .. " - " .. shot .. "): " .. formatScore(campHigh)
		if SU.practiceMenuActive and SU.practiceMenuActive() and sid >= 1 and sid <= 6 and diff ~= "Extra" then
			local best = Scores.GetPscr(shot, sid, diff)
			text = text .. "\nPractice best Stage " .. sid .. " (" .. diff .. " - " .. shot .. "): " ..
				(best > 0 and formatScore(best) or "none")
		end
		return text
	end
	local high = Scores.GetHighScore(shot, diff)
	local text = "\nHigh score (" .. diff .. " - " .. shot .. "): " .. formatScore(high)
	if sid >= 1 and sid <= 6 and diff ~= "Extra" then
		local best = Scores.GetPscr(shot, sid, diff)
		text = text .. "\nPractice best Stage " .. sid .. " (" .. diff .. " - " .. shot .. "): " ..
			(best > 0 and formatScore(best) or "none")
	end
	return text
end
function SU.scoreResultLines(result)
	if not result or not T.Scores then return "" end
	if result.continued or result.disqualified then
		return "\n\nContinued - score does not count."
	end
	local shot = result.shot or shotName(E.activeCharacter, E.activeShotType)
	local diff = result.difficulty or SU.diffKeyFor(E.activeStageId)
	local text = ""
	if result.practice then
		if result.stage >= 1 and result.stage <= 6 and diff ~= "Extra" then
			text = "\n\nPractice best Stage " .. tostring(result.stage) .. " (" .. diff .. " - " .. shot .. "): " ..
				formatScore(result.pscrScore or 0)
			if result.pscrUpdated then text = text .. "  (new practice best!)" end
		end
		return text
	end
	if result.campaign then
		text = "\n\nCampaign high score (" .. diff .. " - " .. shot .. "): " .. formatScore(result.highScore or 0)
		if result.highRank and result.highEntry then
			text = text .. "\nNew campaign high score!  Rank #" .. tostring(result.highRank) .. " - " ..
				formatScore(result.highEntry.score) .. " (" .. tostring(result.highEntry.name) .. ")"
		end
		return text
	end
	do
		text = text .. "\n\nHigh score (" .. diff .. " - " .. shot .. "): " .. formatScore(result.highScore or 0)
		if result.highRank and result.highEntry then
			text = text .. "\nNew high score!  Rank #" .. tostring(result.highRank) .. " - " ..
				formatScore(result.highEntry.score) .. " (" .. tostring(result.highEntry.name) .. ")"
		end
		if result.pscrScore ~= nil and result.pscrScore > 0 and result.stage >= 1 and result.stage <= 6 and diff ~= "Extra" then
			text = text .. "\nStage best Stage " .. tostring(result.stage) .. " (" .. diff .. " - " .. shot .. "): " .. formatScore(result.pscrScore)
		end
	end
	return text
end
local function stageChoiceText()
	local sid, shortName = stageInfo()
	local list = SU.selectableStages()
	if #list == 0 then list = { sid } end
	local idx = 1
	for i = 1, #list do
		if list[i] == sid then idx = i; break end
	end
	return string.format("Stage %d of %d  -  %s", sid, #list, shortName), idx, list
end

-- Selectors are locked while a run is actively playing or paused so the
-- menu/panel selection and visuals can never diverge from the live sim.
-- Pausing/playing keeps the active run's character/shot/difficulty frozen;
-- menu/clear/game-over selections apply to the next run.
function SU.selectorLocked()
	local ph = E.phase
	return E.sim ~= nil and (ph == "playing" or ph == "paused")
end

local function cycleStage(dir)
	if SU.selectorLocked() then return end
	local list = SU.selectableStages()
	if #list <= 1 then return end
	local cur = Play.GetStage and Play.GetStage() or E.activeStageId
	local idx = 1
	for i = 1, #list do
		if list[i] == cur then idx = i; break end
	end
	local nxt = ((idx - 1 + dir) % #list) + 1
	Play.SetStage(list[nxt])
end

-- Deterministic approximate text metrics for fitting the card/selector labels
-- to their available space without relying on WoW's async font measurement
-- (and so mock tests can assert non-overlapping layout).
function SU.measureText(text, template)
	local size = 11
	if template == "GameFontNormalLarge" then size = 15
	elseif template == "GameFontNormalSmall" then size = 10 end
	text = tostring(text or "")
	local total = 0
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local b = string.byte(ch, 1) or 0
		if b < 128 then
			if ch == " " then total = total + size * 0.30
			elseif ch == "i" or ch == "l" or ch == "I" or ch == "." or ch == ","
				or ch == ":" or ch == "'" or ch == "!" or ch == ";" or ch == "|" then
				total = total + size * 0.28
			elseif ch == "m" or ch == "w" or ch == "M" or ch == "W" then
				total = total + size * 0.86
			elseif ch:match("%u") then
				total = total + size * 0.68
			else
				total = total + size * 0.54
			end
		else
			total = total + size * 1.0
		end
	end
	return total
end

function SU.fitText(text, maxWidth, template)
	text = tostring(text or "")
	if SU.measureText(text, template) <= maxWidth then return text end
	local ellipsis = "..."
	local maxBody = maxWidth - SU.measureText(ellipsis, template)
	if maxBody <= 0 then return ellipsis end
	local out = ""
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		if SU.measureText(out .. ch, template) > maxBody then break end
		out = out .. ch
	end
	out = out:gsub("%s+$", "")
	if out == "" then return ellipsis end
	return out .. ellipsis
end

function SU.wrapLineCount(text, maxWidth, template)
	text = tostring(text or "")
	local total = 0
	for rawLine in (text .. "\n"):gmatch("(.-)\n") do
		if rawLine == "" then
			total = total + 1
		else
			local lines = 1
			local cur = ""
			for word in rawLine:gmatch("%S+") do
				local candidate = (cur == "") and word or (cur .. " " .. word)
				if SU.measureText(candidate, template) <= maxWidth then
					cur = candidate
				else
					if cur ~= "" then lines = lines + 1 end
					local piece = ""
					for ch in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
						if SU.measureText(piece .. ch, template) > maxWidth and piece ~= "" then
							lines = lines + 1
							piece = ch
						else
							piece = piece .. ch
						end
					end
					cur = piece
				end
			end
			total = total + lines
		end
	end
	return total
end

local function menuDescription(sid, shortName)
	local move, shoot, bomb, focus, pause = SU.keyHelpParts()
	local mode = SU.modeName()
	local text = mode .. "  -  " .. difficultyName(sid) .. " difficulty  -  " .. shotName() ..
		"  -  Stage " .. sid .. " (" .. tostring(shortName or "") .. ")"
	local modeMarker
	if SU.campaignMenuActive() then
		modeMarker = "[Campaign mode: Stages 1-6 in sequence; state carries across stages]"
	else
		modeMarker = "[Arcade mode: single ranked stage run]"
	end
	if SU.practiceMenuActive() then
		modeMarker = modeMarker .. "  [Practice ON: unranked]"
	end
	text = text .. "\n" .. modeMarker
	text = text .. "\n" .. move .. " move  -  " .. shoot .. " shoot (LMB)  -  " ..
		bomb .. " bomb (RMB)  -  " .. focus .. " focus  -  Esc/" .. pause .. " pause"
	text = text .. "\n< Prev / Next > stage  -  < Shot >  -  < Diff >  -  Mode / Practice toggle  -  /fpttouhou practice on|off"
	if (tonumber(sid) or 1) >= 7 then
		if SU.extraUnlocked() then
			text = text .. "\nExtra unlocked: Stage 7 always runs Extra difficulty."
		else
			text = text .. "\nExtra: locked - clear Stage 6 in Arcade on Normal, Hard or Lunatic (or Campaign) or /fpttouhou extra unlock."
		end
	elseif not SU.extraUnlocked() then
		text = text .. "\nExtra: locked (clear Stage 6 in Arcade on Normal, Hard or Lunatic (or Campaign), or /fpttouhou extra unlock)."
	else
		text = text .. "\nExtra: unlocked (Stage 7 available; always Extra difficulty)."
	end
	local s6 = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("stage6")
	local ex = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("extra")
	if T.Settings and T.Settings.GetEndingUnlocked then
		text = text .. "\nEndings: Stage 6 " .. (s6 and "unlocked" or "locked") ..
			", Extra " .. (ex and "unlocked" or "locked") ..
			"  -  Music room (14 tracks)  -  /fpttouhou ending / musicroom"
	end
	text = text .. SU.scoreSummaryLines(sid)
	local save = SU.currentSave()
	local slotInfo = T.Save and T.Save.SlotSummary and T.Save.SlotSummary(rawget(_G, "FlightpathTouhouDB")) or nil
	if save then
		local slotNote = slotInfo and (" (slot: " .. slotInfo.name .. ")") or ""
		text = text .. "\n" .. SU.saveSummary(save) ..
			"\nClick Resume Run to continue" .. slotNote .. ", or Start Stage " .. sid .. " for a new run."
	elseif slotInfo and slotInfo.count > 1 then
		text = text .. "\nActive save slot: " .. slotInfo.name .. " (" ..
			tostring(slotInfo.activeIndex or slotInfo.active or 1) .. " of " .. tostring(slotInfo.count) ..
			") - /fpttouhou slots"
	end
	return text
end

local function refreshSetupChoice()
	if not E.shotSelectLabel then return end
	setText(E.shotSelectLabel, shotName())
	local diffLabel = difficultyName()
	setText(E.diffSelectLabel, diffLabel)
	local sid = (E.stageData and E.stageData.id) or E.activeStageId
	local extra = sid >= 7
	local locked = SU.selectorLocked()
	if E.diffPrevBtn then E.diffPrevBtn:SetEnabled(not locked and not extra) end
	if E.diffNextBtn then E.diffNextBtn:SetEnabled(not locked and not extra) end
	if E.shotPrevBtn then E.shotPrevBtn:SetEnabled(not locked) end
	if E.shotNextBtn then E.shotNextBtn:SetEnabled(not locked) end
	if SU.practiceBtn then
		local allowed = SU.practiceAllowedFor(sid)
		if allowed then
			SU.practiceBtn:SetLabel("Practice: " .. (SU.practiceMenuActive() and "On" or "Off"))
		else
			SU.practiceBtn:SetLabel("Practice: N/A")
		end
		SU.practiceBtn:SetEnabled(allowed and E.phase == "menu")
	end
	if SU.modeBtn then
		if SU.campaignAllowedFor(sid) then
			SU.modeBtn:SetLabel("Mode: " .. SU.modeName())
			SU.modeBtn:SetEnabled(E.phase == "menu")
		else
			SU.modeBtn:SetLabel("Mode: N/A")
			SU.modeBtn:SetEnabled(false)
		end
	end
end

local function refreshStageChoice()
	if not E.stageSelectLabel then return end
	local text, _, list = stageChoiceText()
	local L = SU.OVERLAY_LAYOUT
	setText(E.stageSelectLabel, SU.fitText(text, L and L.stageLabelWidth or 420, "GameFontNormal"))
	local enabled = #list > 1 and not SU.selectorLocked()
	if E.stagePrevBtn then E.stagePrevBtn:SetEnabled(enabled) end
	if E.stageNextBtn then E.stageNextBtn:SetEnabled(enabled) end
	refreshSetupChoice()
end

local function refreshSetupLabels()
	if not E.frame then return end
	local sid = stageInfo()
	if hud and hud.sub then setText(hud.sub, SU.hudTag(sid)) end
	refreshSetupChoice()
	if E.overlay and E.overlay:IsShown() and E.phase == "menu" and E.overlayDesc then
		E.overlayDesc:SetText(menuDescription(sid, select(2, stageInfo())))
	end
	if E.overlay and E.overlay:IsShown() and (E.phase == "paused" or E.phase == "gameover" or E.phase == "clear") then
		local old = E.overlayDesc:GetText() or ""
		local tag = setupTag()
		-- Keep the card description's setup tag in sync with the selector.
		local updated = old:gsub("Easy  %-  %w+", tag, 1)
			:gsub("Normal  %-  %w+", tag, 1)
			:gsub("Hard  %-  %w+", tag, 1)
			:gsub("Lunatic  %-  %w+", tag, 1)
			:gsub("Extra  %-  %w+", tag, 1)
		if updated == old then
			updated = old:gsub("Easy difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Normal difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Hard difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Lunatic difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
				:gsub("Extra difficulty  %-  %w+", difficultyName() .. " difficulty  -  " .. shotName(), 1)
		end
		if updated ~= old then E.overlayDesc:SetText(updated) end
	end
	SU.updateHudHigh()
	if SU.refreshCharPanel then SU.refreshCharPanel() end
end

local function cycleShot(dir)
	if SU.selectorLocked() then return end
	local idx = E.activeCharacter * 2 + E.activeShotType
	idx = ((idx + dir) % 4 + 4) % 4
	E.activeCharacter, E.activeShotType = floor(idx / 2), idx % 2
	persistSelection("character", E.activeCharacter)
	persistSelection("shot", E.activeShotType)
	refreshSetupLabels()
end

local function cycleDifficulty(dir)
	if SU.selectorLocked() then return end
	if ((E.stageData and E.stageData.id) or E.activeStageId) >= 7 then return end
	E.activeDifficulty = ((E.activeDifficulty + dir) % 4 + 4) % 4
	persistSelection("difficulty", E.activeDifficulty)
	refreshSetupLabels()
end
------------------------------------------------------------------------ widgets
local function makeButton(parent, text, width, height, styleName, onClick)
	local style = COLORS[styleName] or COLORS.secondary
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	b:EnableMouse(true)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	local label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("CENTER", b, "CENTER", 0, 0)
	label:SetText(text)
	label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
	b.label, b.bg, b.style = label, bg, style
	b.enabled = true
	local function paint(c) bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
	function b:SetLabel(t)
		if self._label ~= t then self._label = t; label:SetText(t) end
	end
	function b:SetEnabled(enabled)
		enabled = enabled and true or false
		if self.enabled == enabled then return end
		self.enabled = enabled
		self:SetAlpha(enabled and 1 or 0.42)
		paint(enabled and self.style.normal or self.style.pressed)
	end
	b:SetScript("OnEnter", function(self) if self.enabled then paint(self.style.hover) end end)
	b:SetScript("OnLeave", function(self) if self.enabled then paint(self.style.normal) end end)
	b:SetScript("OnMouseDown", function(self) if self.enabled then paint(self.style.pressed) end end)
	b:SetScript("OnMouseUp", function(self) if self.enabled then paint(self.style.hover) end end)
	b:SetScript("OnClick", function(self) if self.enabled and onClick then onClick(self) end end)
	paint(style.normal)
	return b
end

local function label(parent, template, point, x, y, text, color, width)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormal")
	fs:SetPoint(point, parent, point, x, y)
	if width then fs:SetWidth(width) end
	fs:SetText(text or "")
	fs._text = text or ""
	fs:SetTextColor(color[1], color[2], color[3])
	return fs
end
-- Shared card geometry (center-relative logical view coordinates, y up). The
-- help/description block sits strictly above the Start button; buttons and
-- selectors never overlap, and Prev/Next sit far enough apart that a fitted
-- stage label between them cannot collide.
SU.OVERLAY_LAYOUT = {
	headerY = 224,
	badgeY = 206,
	titleY = 182,
	titleWidth = 600,
	descTopOffset = 80,
	descWidth = 600,
	descHeight = 138,
	descMaxLines = 11,
	startY = -8, startH = 32, startW = 230,
	secondY = -48, secondH = 30, secondW = 230,
	closeY = -80, closeH = 28, closeW = 230,
	stageY = -109, stageRowH = 26,
	stageBtnX = 250, stageBtnW = 74,
	stageLabelWidth = 420,
	shotY = -137, shotRowH = 24, selectorBtnX = 250, selectorBtnW = 74,
	diffY = -163, diffRowH = 24,
	practiceY = -188, practiceH = 22, practiceW = 150,
	practiceX = -88, modeX = 88, modeW = 150,
	overlayBgAlpha = 1.0,
}

SU.HUD_WIDGETS = {
	"title", "sub", "scoreCaption", "score", "high", "lives", "power",
	"graze", "continues", "boss", "spell", "hint1", "hint2", "hint3",
	"hint4", "hintMouse",
}

function SU.setHudVisible(visible)
	local wanted = visible and true or false
	SU.hudVisibleWanted = wanted
	if SU.hudVisibleApplied == wanted then
		if SU.syncCharVisibility then SU.syncCharVisibility() end
		return
	end
	SU.hudVisibleApplied = wanted
	for i = 1, #SU.HUD_WIDGETS do
		local w = hud[SU.HUD_WIDGETS[i]]
		if w then
			if visible then w:Show() else w:Hide() end
		end
	end
	if SU.charVisibleApplied ~= nil then SU.charVisibleApplied = nil end
	SU.syncHudDecor()
	if not visible then
		if SU.bossTrackShown then SU.bossTrackShown = false; if E.bossTrack then E.bossTrack:Hide() end end
		if SU.bossFillShown then SU.bossFillShown = false; if E.bossFill then E.bossFill:Hide() end end
		if SU.hitboxShown then SU.hitboxShown = false; if E.hitboxDot then E.hitboxDot:Hide() end end
	end
	if SU.syncFps then SU.syncFps() end
end

-- Submenu panels (Settings, Replays, Music, Ending) are opaque panels sized to
-- their content and raised above the main card. While any submenu is open the
-- main card widgets are hidden so the menu title/help/buttons/selectors can
-- never bleed through or collide with the submenu; Back/Close (or a footer
-- toggle) restores the main card in its previous state.
SU.SUBMENU_LAYOUT = {
	settings = { w = 520, h = 480 },
	replays = { w = 620, h = 478 },
	slots = { w = 620, h = 478 },
	music = { w = 620, h = 456 },
	ending = { w = 620, h = 468 },
	board = { w = 620, h = 478 },
	export = { w = 600, h = 420 },
}

function SU.mainCardWidgets()
	return {
		menuHeader = SU.menuHeader,
		menuBadge = SU.menuBadge,
		title = E.overlayTitle,
		desc = E.overlayDesc,
		resume = E.cardResume,
		restart = E.cardRestart,
		continue = E.cardContinue,
		continueRun = SU.continueRunBtn,
		endingCard = SU.endingUI.cardBtn,
		close = E.cardClose,
		stageLabel = E.stageSelectLabel,
		stagePrev = E.stagePrevBtn,
		stageNext = E.stageNextBtn,
		shotLabel = E.shotSelectLabel,
		shotPrev = E.shotPrevBtn,
		shotNext = E.shotNextBtn,
		diffLabel = E.diffSelectLabel,
		diffPrev = E.diffPrevBtn,
		diffNext = E.diffNextBtn,
		practice = SU.practiceBtn,
		mode = SU.modeBtn,
	}
end

function SU.anySubmenuOpen()
	return (settingsUI.panel ~= nil and settingsUI.panel:IsShown())
		or (replayUI.panel ~= nil and replayUI.panel:IsShown())
		or (SU.slotUI.panel ~= nil and SU.slotUI.panel:IsShown())
		or (SU.musicUI.panel ~= nil and SU.musicUI.panel:IsShown())
		or (SU.endingUI.panel ~= nil and SU.endingUI.panel:IsShown())
		or (SU.boardUI.panel ~= nil and SU.boardUI.panel:IsShown())
		or (SU.exportUI ~= nil and SU.exportUI.panel ~= nil and SU.exportUI.panel:IsShown())
end

function SU.setMainCardState(key, widget, shown)
	SU.mainCardWanted = SU.mainCardWanted or {}
	SU.mainCardWanted[key] = shown and true or false
	if widget then
		if shown and not SU.anySubmenuOpen() then widget:Show() else widget:Hide() end
	end
end

function SU.syncMainCardVisibility()
	local sub = SU.anySubmenuOpen()
	local widgets = SU.mainCardWidgets()
	SU.mainCardWanted = SU.mainCardWanted or {}
	for key, widget in pairs(widgets) do
		if widget then
			local wanted = SU.mainCardWanted[key]
			if wanted == nil then wanted = true end
			if sub then
				widget:Hide()
			elseif wanted then
				widget:Show()
			else
				widget:Hide()
			end
		end
	end
	if SU.syncFps then SU.syncFps() end
end

function SU.configureSubmenuPanel(panel, bg, w, h, parent)
	panel:EnableMouse(true)
	panel:SetSize(w, h)
	panel:ClearAllPoints()
	panel:SetPoint("CENTER", parent, "CENTER", 0, 0)
	if panel.SetFrameLevel then
		-- Raised above the card overlay AND above the fullscreen chrome
		-- panel so narrow-screen panels never sit under the compact chrome
		-- card when their rects overlap.
		panel:SetFrameLevel(parent:GetFrameLevel() + 3)
	end
	bg:SetAllPoints(panel)
	bg:SetColorTexture(0.015, 0.018, 0.030, 1.0)
	panel.bg = bg
	panel.submenuW = w
	panel.submenuH = h
end

local function buildOverlayWidgets(ov)
	local overlay = ov
	local sid = stageInfo()
	local L = SU.OVERLAY_LAYOUT
	-- Title/extra-start menu styling: a series header and mode badge above the
	-- stage card; hidden on pause/game-over/clear cards (showCard toggles them).
	SU.menuHeader = label(overlay, "GameFontNormalLarge", "CENTER", 0, L.headerY,
		"TOUHOU 6  -  THE EMBODIMENT OF SCARLET DEVIL", COLORS.gold, L.titleWidth)
	SU.menuBadge = label(overlay, "GameFontNormalSmall", "CENTER", 0, L.badgeY, "STAGE SELECT", COLORS.dim, L.titleWidth)
	E.overlayTitle = label(overlay, "GameFontNormalLarge", "CENTER", 0, L.titleY, "", COLORS.gold, L.titleWidth)
	E.overlayDesc = label(overlay, "GameFontNormalSmall", "TOP", 0, -L.descTopOffset, "", COLORS.text, L.descWidth)
	E.overlayDesc:SetHeight(L.descHeight)
	E.overlayDesc:SetJustifyH("CENTER")
	if E.overlayDesc.SetJustifyV then E.overlayDesc:SetJustifyV("TOP") end
	if E.overlayDesc.SetWordWrap then pcall(E.overlayDesc.SetWordWrap, E.overlayDesc, true) end
	if E.overlayDesc.SetMaxLines then pcall(E.overlayDesc.SetMaxLines, E.overlayDesc, L.descMaxLines) end
	E.cardResume = makeButton(overlay, "Start Stage " .. sid, L.startW, L.startH, "primary", function()
		if saveState.campaignTransition then
			SU.advanceCampaignStage()
		elseif E.phase == "menu" or E.phase == "paused" then
			Play.Resume()
		else
			Play.Restart()
		end
	end)
	E.cardResume:SetPoint("CENTER", overlay, "CENTER", 0, L.startY)
	E.cardRestart = makeButton(overlay, "Restart Stage " .. sid, L.secondW, L.secondH, "secondary", function()
		Play.Restart()
	end)
	E.cardRestart:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	E.cardContinue = makeButton(overlay, "Resume Run", L.secondW, L.secondH, "primary", function()
		Play.ResumeSavedRun()
	end)
	E.cardContinue:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	E.cardContinue:Hide()
	-- Game Over card Continue button (revives in place with 3 lives; the
	-- continued run is disqualified from ranking).
	SU.continueRunBtn = makeButton(overlay, "Continue (3 lives)", L.secondW, L.secondH, "primary", function()
		Play.Continue()
	end)
	SU.continueRunBtn:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	SU.continueRunBtn:Hide()
	SU.endingUI.cardBtn = makeButton(overlay, "View Ending", L.secondW, L.secondH, "primary", function()
		local kind = SU.endingUI.availableKind or "stage6"
		Play.OpenEnding(kind)
	end)
	SU.endingUI.cardBtn:SetPoint("CENTER", overlay, "CENTER", 0, L.secondY)
	SU.endingUI.cardBtn:Hide()
	E.cardClose = makeButton(overlay, "Close", L.closeW, L.closeH, "secondary", function()
		Play.Close()
	end)
	E.cardClose:SetPoint("CENTER", overlay, "CENTER", 0, L.closeY)
	-- Stage selector row (mouse): cycle through the imported stages.
	E.stageSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.stageY, "", COLORS.dim, L.stageLabelWidth)
	E.stageSelectLabel:SetHeight(L.stageRowH - 2)
	E.stagePrevBtn = makeButton(overlay, "< Prev", L.stageBtnW, L.stageRowH, "secondary", function() cycleStage(-1) end)
	E.stagePrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.stageBtnX, L.stageY)
	E.stageNextBtn = makeButton(overlay, "Next >", L.stageBtnW, L.stageRowH, "secondary", function() cycleStage(1) end)
	E.stageNextBtn:SetPoint("CENTER", overlay, "CENTER", L.stageBtnX, L.stageY)
	-- Character/shot selector (ReimuA/ReimuB/MarisaA/MarisaB) and difficulty selector.
	E.shotSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.shotY, "", COLORS.text, 260)
	E.shotSelectLabel:SetHeight(L.shotRowH - 2)
	E.shotPrevBtn = makeButton(overlay, "< Shot", L.selectorBtnW, L.shotRowH, "secondary", function() cycleShot(-1) end)
	E.shotPrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.selectorBtnX, L.shotY)
	E.shotNextBtn = makeButton(overlay, "Shot >", L.selectorBtnW, L.shotRowH, "secondary", function() cycleShot(1) end)
	E.shotNextBtn:SetPoint("CENTER", overlay, "CENTER", L.selectorBtnX, L.shotY)
	E.diffSelectLabel = label(overlay, "GameFontNormal", "CENTER", 0, L.diffY, "", COLORS.text, 260)
	E.diffSelectLabel:SetHeight(L.diffRowH - 2)
	E.diffPrevBtn = makeButton(overlay, "< Diff", L.selectorBtnW, L.diffRowH, "secondary", function() cycleDifficulty(-1) end)
	E.diffPrevBtn:SetPoint("CENTER", overlay, "CENTER", -L.selectorBtnX, L.diffY)
	E.diffNextBtn = makeButton(overlay, "Diff >", L.selectorBtnW, L.diffRowH, "secondary", function() cycleDifficulty(1) end)
	E.diffNextBtn:SetPoint("CENTER", overlay, "CENTER", L.selectorBtnX, L.diffY)
	-- Independent practice toggle (Stages 1-6; disabled on Stage 7/Extra).
	SU.practiceBtn = makeButton(overlay, "Practice: Off", L.practiceW, L.practiceH, "secondary", function()
		local sid = (E.stageData and E.stageData.id) or E.activeStageId
		if not SU.practiceAllowedFor(sid) then return end
		if T.Settings and T.Settings.SetPractice then
			T.Settings.SetPractice(not SU.practiceMenuActive())
		end
		if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
	end)
	SU.practiceBtn:SetPoint("CENTER", overlay, "CENTER", L.practiceX or -88, L.practiceY)
	SU.modeBtn = makeButton(overlay, "Mode: Arcade", L.modeW or L.practiceW, L.practiceH, "secondary", function()
		if E.phase ~= "menu" then return end
		local order = { "arcade", "campaign" }
		local cur = SU.modeKey()
		local idx = 1
		for i = 1, #order do if order[i] == cur then idx = i; break end end
		for _ = 1, #order do
			idx = (idx % #order) + 1
			local target = order[idx]
			if target == "campaign" and not SU.campaignAllowedFor((E.stageData and E.stageData.id) or E.activeStageId) then
				-- skip campaign on Stage 7
			else
				Play.SetMode(target)
				break
			end
		end
	end)
	SU.modeBtn:SetPoint("CENTER", overlay, "CENTER", L.modeX or 88, L.practiceY)
	overlay:Hide()
end
-- Settings panel: persisted music/SFX/auto-open/auto-close toggles and key
-- remapping. Opened from the menu/pause card (going through Pause if playing,
-- so keyboard capture is always released before it appears).
SU.SETTING_TOGGLES = {
	{ key = "music", label = "Music" },
	{ key = "sfx", label = "SFX" },
	{ key = "autoOpen", label = "Auto-open" },
	{ key = "autoClose", label = "Auto-close" },
	{ key = "openOnLogin", label = "Open on login" },
	{ key = "showFps", label = "FPS counter", flag = true },
	{ key = "autoLowGfx", label = "Auto-low graphics", flag = true },
	{ key = "playFullscreen", label = "Fullscreen", flag = true },
	{ key = "frameLock", label = "Frame lock 60 Hz", flag = true },
	{ key = "showChatFullscreen", label = "Show chat in fullscreen" },
	{ key = "gamepad", label = "Gamepad" },
	{ key = "gamepadRumble", label = "Rumble" },
	{ key = "subtitles", label = "Subtitles", special = "locale" },
	{ key = "saveWarn", label = "Save warnings" },
	{ key = "shareLeaderboard", label = "Share leaderboard" },
}

function SU.settingToggleValue(def)
	if not T.Settings then return false end
	if def.special == "locale" then return T.Settings.GetLocale() ~= "off" end
	if def.flag then return T.Settings.GetFlag(def.key) end
	return T.Settings.GetBool(def.key)
end

function SU.fpsClock()
	local fn = rawget(_G, "GetTime")
	if type(fn) == "function" then
		local t = fn()
		if type(t) == "number" and t == t then return t end
	end
	fn = rawget(_G, "debugprofilestop")
	if type(fn) == "function" then
		local t = fn()
		if type(t) == "number" and t == t then return t * 0.001 end
	end
	return nil
end

function SU.setFpsText(text)
	local label = SU.fps.label
	if label and SU.fps.lastText ~= text then
		SU.fps.lastText = text
		setText(label, text)
	end
end

function SU.resetFpsWindow()
	local now = SU.fpsClock()
	SU.fps.frames = 0
	SU.fps.timer = 0
	SU.fps.windowStart = now or 0
	SU.fps.raw = 0
	SU.fps.lastRounded = nil
end

function SU.syncFps()
	local enabled = T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps() or false
	local want = enabled and E.frame ~= nil and E.phase ~= "hidden"
		and (E.phase == "playing" or E.phase == "menu") and not SU.anySubmenuOpen()
	local phaseKey = want and E.phase or nil
	if want == SU.fps.shown and want == SU.fps.tickerShown and phaseKey == SU.fps.phaseKey then return end
	local label, ticker = SU.fps.label, SU.fps.ticker
	if want then
		if label and not label:IsShown() then label:Show() end
		if ticker and not ticker:IsShown() then ticker:Show() end
		SU.fps.shown, SU.fps.tickerShown = true, true
		SU.fps.phaseKey = phaseKey
		SU.resetFpsWindow()
		SU.setFpsText("FPS --")
	else
		if label and label:IsShown() then label:Hide() end
		if ticker and ticker:IsShown() then ticker:Hide() end
		SU.fps.shown, SU.fps.tickerShown = false, false
		SU.fps.phaseKey = nil
		SU.resetFpsWindow()
		SU.setFpsText("FPS --")
	end
end

function SU.fpsTick(elapsed)
	if not SU.fps.ticker or not SU.fps.ticker:IsShown() then return end
	if not (T.Settings and T.Settings.GetShowFps and T.Settings.GetShowFps()) then
		SU.syncFps()
		return
	end
	local now = SU.fpsClock()
	if now then
		local e = now - (SU.fps.windowStart or now)
		if e < 0 then e = 0 end
		SU.fps.timer = e
	else
		elapsed = tonumber(elapsed) or 0
		if elapsed < 0 then elapsed = 0 end
		SU.fps.timer = SU.fps.timer + elapsed
	end
	if SU.fps.timer >= SU.fps.interval then
		local windowTime = SU.fps.timer
		local frames = SU.fps.frames
		SU.fps.frames = 0
		SU.fps.windowStart = now or 0
		SU.fps.timer = 0
		if E.phase == "playing" then
			local fps = windowTime > 0 and (frames / windowTime) or 0
			SU.fps.raw = fps
			local rounded = floor(fps + 0.5)
			if SU.fps.lastRounded ~= rounded then
				SU.fps.lastRounded = rounded
				SU.setFpsText("FPS " .. rounded)
			end
		else
			SU.fps.raw = 0
			SU.fps.lastRounded = nil
			SU.setFpsText("FPS --")
		end
	end
end

-- Fullscreen chat toast (1.1.0): in fullscreen the addon's DIALOG frame
-- covers normal WoW chat. Listen to public chat events while the play window
-- is open, refresh one compact fading text line (speaker + text, colored by
-- channel), auto-hide after ~10 s, and show only in fullscreen when the
-- persisted Show chat in fullscreen toggle is on. Never mouse-enabled or
-- focused, and never touched by Play.Render.
SU.CHAT_TOAST_DURATION = 10
SU.CHAT_TOAST_FADE = 1
SU.CHAT_TOAST_MAX_CHARS = 240
SU.CHAT_TOAST_MAX_LINES = 2
SU.CHAT_EVENT_STYLES = {
	CHAT_MSG_SAY = { color = { 0.96, 0.96, 0.96 } },
	CHAT_MSG_YELL = { color = { 0.96, 0.36, 0.30 } },
	CHAT_MSG_EMOTE = { color = { 0.86, 0.72, 0.96 } },
	CHAT_MSG_PARTY = { color = { 0.55, 0.78, 1.00 } },
	CHAT_MSG_PARTY_LEADER = { color = { 0.55, 0.78, 1.00 } },
	CHAT_MSG_RAID = { color = { 1.00, 0.56, 0.20 } },
	CHAT_MSG_RAID_LEADER = { color = { 1.00, 0.56, 0.20 } },
	CHAT_MSG_RAID_WARNING = { color = { 1.00, 0.56, 0.20 } },
	CHAT_MSG_GUILD = { color = { 0.38, 0.95, 0.48 } },
	CHAT_MSG_OFFICER = { color = { 0.48, 0.88, 0.56 } },
	CHAT_MSG_WHISPER = { color = { 1.00, 0.58, 0.95 } },
	CHAT_MSG_WHISPER_INFORM = { color = { 1.00, 0.58, 0.95 } },
	CHAT_MSG_CHANNEL = { color = { 0.92, 0.78, 0.46 } },
	CHAT_MSG_SYSTEM = { color = { 0.96, 0.86, 0.46 } },
	CHAT_MSG_MONSTER_SAY = { color = { 0.85, 0.66, 1.00 } },
	CHAT_MSG_MONSTER_YELL = { color = { 0.85, 0.66, 1.00 } },
	CHAT_MSG_MONSTER_EMOTE = { color = { 0.85, 0.66, 1.00 } },
	CHAT_MSG_MONSTER_WHISPER = { color = { 0.85, 0.66, 1.00 } },
	CHAT_MSG_BATTLEGROUND = { color = { 0.55, 0.78, 1.00 } },
	CHAT_MSG_INSTANCE_CHAT = { color = { 0.55, 0.78, 1.00 } },
}
SU.CHAT_EVENTS = {
	"CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE",
	"CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
	"CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
	"CHAT_MSG_GUILD", "CHAT_MSG_OFFICER",
	"CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM",
	"CHAT_MSG_CHANNEL", "CHAT_MSG_SYSTEM",
	"CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_YELL",
	"CHAT_MSG_MONSTER_EMOTE", "CHAT_MSG_MONSTER_WHISPER",
	"CHAT_MSG_BATTLEGROUND", "CHAT_MSG_INSTANCE_CHAT",
}
SU.chatToast = {
	frame = nil, bg = nil, text = nil,
	active = false, timer = 0, alpha = 1,
	duration = SU.CHAT_TOAST_DURATION, fade = SU.CHAT_TOAST_FADE,
	event = nil, line = "", color = nil,
}

function SU.chatSanitize(raw)
	local s = tostring(raw or "")
	s = s:gsub("[%c]", " ")
	s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return s
end

function SU.buildChatToast(win, base)
	local t = SU.chatToast
	if t.frame then return t.frame end
	local f = CreateFrame("Frame", nil, win)
	f:SetSize(420, 36)
	f:SetFrameLevel(base + 13)
	f:EnableMouse(false)
	f:EnableKeyboard(false)
	f:Hide()
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(f)
	bg:SetColorTexture(0.01, 0.012, 0.02, 0.78)
	local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -5)
	fs:SetSize(404, 26)
	if fs.SetJustifyH then fs:SetJustifyH("LEFT") end
	if fs.SetJustifyV then fs:SetJustifyV("MIDDLE") end
	if fs.SetWordWrap then pcall(fs.SetWordWrap, fs, true) end
	if fs.SetMaxLines then pcall(fs.SetMaxLines, fs, SU.CHAT_TOAST_MAX_LINES) end
	fs:SetText("")
	t.frame, t.bg, t.text = f, bg, fs
	f:SetScript("OnUpdate", function(_, elapsed) SU.chatToastTick(elapsed) end)
	return f
end

function SU.applyChatToastLayout(m)
	local t = SU.chatToast
	if not t or not t.frame then return end
	if not (m and m.fullscreen) then
		if t.frame:IsShown() then t.frame:Hide() end
		return
	end
	local pf = m.playfield
	local win = SU.layout and SU.layout.window
	if not win or not pf then return end
	local w = floor(pf.width * 0.86)
	if w > 640 then w = 640 end
	if w < 160 then w = 160 end
	if w > pf.width - 16 then w = pf.width - 16 end
	if w < 80 then w = 80 end
	local h = 36
	local inset = 12
	local x = pf.left + (pf.width - w) / 2
	local topY = pf.bottom + inset + h
	t.frame:ClearAllPoints()
	t.frame:SetPoint("TOPLEFT", win, "TOPLEFT", x, -(m.uiH - topY))
	t.frame:SetSize(w, h)
	if t.text then
		t.text:ClearAllPoints()
		t.text:SetPoint("TOPLEFT", t.frame, "TOPLEFT", 8, -5)
		t.text:SetSize(w - 16, h - 10)
	end
end

function SU.syncChatToast()
	local t = SU.chatToast
	if not t or not t.frame then return end
	local allowed = t.active == true and (t.timer or 0) > 0
		and SU.layout and SU.layout.fullscreen == true
		and E.frame ~= nil and E.frame:IsShown() and E.phase ~= "hidden"
		and T.Settings and T.Settings.GetShowChatFullscreen and T.Settings.GetShowChatFullscreen()
	if allowed then
		if t.frame.SetAlpha then t.frame:SetAlpha(t.alpha or 1) end
		if not t.frame:IsShown() then t.frame:Show() end
	else
		if t.frame:IsShown() then t.frame:Hide() end
	end
end

function SU.resetChatToast()
	local t = SU.chatToast
	if not t then return end
	t.active = false
	t.timer = 0
	t.alpha = 1
	t.event = nil
	t.line = ""
	t.color = nil
	t.lastText = nil
	if t.frame then
		if t.frame.SetAlpha then t.frame:SetAlpha(1) end
		if t.frame:IsShown() then t.frame:Hide() end
	end
	if t.text and t.text.SetText and t.text.GetText and t.text:GetText() ~= "" then
		t.text:SetText("")
	end
end

function SU.chatToastTick(elapsed)
	local t = SU.chatToast
	if not t or not t.frame or not t.active then return end
	if not t.frame:IsShown() then return end
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	if elapsed > 60 then elapsed = 60 end
	t.timer = (t.timer or 0) - elapsed
	if t.timer <= 0 then
		t.timer = 0
		t.active = false
		t.alpha = 0
		if t.frame.SetAlpha then t.frame:SetAlpha(0) end
		if t.frame:IsShown() then t.frame:Hide() end
		return
	end
	local alpha = 1
	if t.timer < SU.CHAT_TOAST_FADE then alpha = t.timer / SU.CHAT_TOAST_FADE end
	if alpha < 0 then alpha = 0 elseif alpha > 1 then alpha = 1 end
	if t.alpha ~= alpha then
		t.alpha = alpha
		if t.frame.SetAlpha then t.frame:SetAlpha(alpha) end
	end
end

function SU.onChatEvent(event, ...)
	if not (E.frame and E.frame:IsShown() and E.phase ~= "hidden") then return end
	if not (SU.layout and SU.layout.fullscreen == true) then return end
	if not (T.Settings and T.Settings.GetShowChatFullscreen and T.Settings.GetShowChatFullscreen()) then return end
	local style = SU.CHAT_EVENT_STYLES[event]
	if not style then return end
	local t = SU.chatToast
	if not t or not t.frame then return end
	local textRaw, speakerRaw, _, channelRaw = ...
	local text = SU.chatSanitize(textRaw)
	if text == "" then return end
	local speaker = SU.chatSanitize(speakerRaw)
	if speaker == "" then
		if event == "CHAT_MSG_SYSTEM" then speaker = "System"
		elseif tostring(event):find("MONSTER", 1, true) then speaker = "Monster"
		else speaker = "Unknown" end
	end
	local channel = ""
	if event == "CHAT_MSG_CHANNEL" then channel = SU.chatSanitize(channelRaw) end
	local line
	if event == "CHAT_MSG_SYSTEM" then
		line = speaker .. ": " .. text
	elseif channel ~= "" then
		line = "[" .. channel .. "] " .. speaker .. ": " .. text
	else
		line = speaker .. ": " .. text
	end
	if #line > SU.CHAT_TOAST_MAX_CHARS then
		line = line:sub(1, SU.CHAT_TOAST_MAX_CHARS - 3) .. "..."
	end
	local c = style.color or { 1, 1, 1 }
	t.event = event
	t.line = line
	t.color = c
	t.timer = SU.CHAT_TOAST_DURATION
	t.active = true
	t.alpha = 1
	if t.text then
		if t.text.SetTextColor then t.text:SetTextColor(c[1], c[2], c[3], 1) end
		if t.lastText ~= line then
			t.lastText = line
			if t.text.SetText then t.text:SetText(line) end
		end
	end
	if t.frame.SetAlpha then t.frame:SetAlpha(1) end
	SU.syncChatToast()
end

function Play.SyncChatToast()
	SU.syncChatToast()
	return true
end

function Play._GetChatToast()
	local t = SU.chatToast
	if not t then return nil end
	return {
		frame = t.frame, textWidget = t.text, bg = t.bg,
		shown = t.frame ~= nil and t.frame:IsShown() or false,
		active = t.active == true,
		timer = t.timer or 0,
		duration = t.duration,
		fade = t.fade,
		event = t.event,
		line = t.line or "",
		color = t.color,
		alpha = t.alpha or 1,
		mouseEnabled = t.frame ~= nil and t.frame.mouseEnabled == true or false,
		keyboardEnabled = t.frame ~= nil and t.frame.keyboardEnabled == true or false,
		focused = t.frame ~= nil and t.frame.focused == true or false,
	}
end
Play._GetChatToastState = Play._GetChatToast

function SU.refreshKeyHints()
	if not hud or not hud.hint1 then return end
	local move, shoot, bomb, focus, pause, keys = SU.keyHelpParts()
	local isDefaultMove = keys.up == "UP" and keys.down == "DOWN"
		and keys.left == "LEFT" and keys.right == "RIGHT"
	setText(hud.hint1, isDefaultMove and "Arrows / WASD  move"
		or (SU.keyLabel(keys.up) .. "/" .. SU.keyLabel(keys.left) .. "/" .. SU.keyLabel(keys.down) .. "/" .. SU.keyLabel(keys.right) .. "  move"))
	setText(hud.hint2, shoot .. "  shoot    " .. bomb .. "  bomb")
	setText(hud.hint3, focus .. "  focus")
	setText(hud.hint4, "Esc / " .. pause .. "  pause")
	if hud.hintMouse then setText(hud.hintMouse, "LMB  shoot    RMB  bomb") end
	if hud.hint5 then setText(hud.hint5, "Z / Enter  dialogue") end
	if hud.hint6 then setText(hud.hint6, "Footer  panels") end
end

function SU.applyToggleSetting(name)
	if not T.Settings then return end
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		if def.key == name then
			if def.special == "locale" then
				local ok, err = T.Settings.ToggleSubtitles()
				if not ok and err and E.statusText then setText(E.statusText, err) end
				if SU.hideSubtitleOverlay then
					-- Re-evaluate on the next dialogue frame so turning off hides
					-- the overlay immediately and turning on re-applies delay.
					if T.Settings.GetLocale() == "off" then SU.hideSubtitleOverlay() end
				end
			elseif def.flag then
				T.Settings.SetFlag(def.key, not T.Settings.GetFlag(def.key))
			elseif def.key == "gamepadRumble" and T.Settings.ToggleGamepadRumble then
				T.Settings.ToggleGamepadRumble()
			else
				T.Settings.ToggleBool(def.key)
			end
			break
		end
	end
	if name == "playFullscreen" and Play.RefreshLayoutScale then
		Play.RefreshLayoutScale()
	end
	if name == "shareLeaderboard" and T.Leaderboard and T.Leaderboard.OnShareChanged then
		T.Leaderboard.OnShareChanged()
	end
	SU.refreshSettingsLabels()
	SU.refreshFooterSafe()
	SU.syncFps()
	if SU.syncChatToast then SU.syncChatToast() end
	if T.Settings and T.Settings.SyncLowGraphics then
		T.Settings.SyncLowGraphics(E.frame ~= nil and E.frame:IsShown() and E.phase ~= "hidden")
	end
end

function SU.refreshSettingsLabels()
	if not T.Settings then return end
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		local btn = settingsUI.buttons[def.key]
		if btn then
			btn:SetLabel(def.label .. ": " .. (SU.settingToggleValue(def) and "On" or "Off"))
		end
	end
	for action, row in pairs(settingsUI.keyRows) do
		if row.value then
			setText(row.value, T.Settings.KeyLabel(T.Settings.GetKey(action)))
		end
	end
	SU.refreshKeyHints()
	if E.phase == "menu" and E.overlay and E.overlay:IsShown() and E.overlayDesc then
		E.overlayDesc:SetText(menuDescription(select(1, stageInfo()), select(2, stageInfo())))
	end
	if SU.musicUI and SU.musicUI.panel and SU.musicUI.panel:IsShown() then
		SU.refreshMusicRoom()
	end
end

function SU.buildSettingsWidgets(parent)
	settingsUI.panel = CreateFrame("Frame", nil, parent)
	local sbg = settingsUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(settingsUI.panel, sbg, SU.SUBMENU_LAYOUT.settings.w, SU.SUBMENU_LAYOUT.settings.h, parent)
	settingsUI.title = label(settingsUI.panel, "GameFontNormalLarge", "CENTER", 0, 208, "SETTINGS", COLORS.gold)

	-- Fifteen setting toggles (15 px high, 17 px pitch) and eight key rows
	-- (16 px high, 17 px pitch) plus Reset Keys/Back fit the 520x480 panel
	-- without overlaps or clipping (title 197..219, toggles 191.5..-61.5,
	-- keys -64..-199, buttons -208..-232 inside +/-240).
	local y = 184
	for i = 1, #SU.SETTING_TOGGLES do
		local def = SU.SETTING_TOGGLES[i]
		local initLabel = def.label .. ": " .. (SU.settingToggleValue(def) and "On" or "Off")
		local btn = makeButton(settingsUI.panel, initLabel, 260, 15, "secondary", function()
			SU.applyToggleSetting(def.key)
		end)
		btn:SetPoint("CENTER", settingsUI.panel, "CENTER", 0, y)
		settingsUI.buttons[def.key] = btn
		y = y - 17
	end

	local keyOrder = { "up", "down", "left", "right", "shoot", "bomb", "focus", "pause" }
	y = -72
	for i = 1, #keyOrder do
		local action = keyOrder[i]
		local title = (T.Settings and T.Settings.KEY_TITLES and T.Settings.KEY_TITLES[action]) or action
		local fs = label(settingsUI.panel, "GameFontNormal", "CENTER", -116, y, title, COLORS.text, 140)
		fs:SetJustifyH("RIGHT")
		local prev = makeButton(settingsUI.panel, "<", 26, 16, "secondary", function()
			if T.Settings then T.Settings.CycleKey(action, -1) end
			SU.refreshSettingsLabels()
			SU.refreshFooterSafe()
		end)
		prev:SetPoint("CENTER", settingsUI.panel, "CENTER", -14, y)
		local value = label(settingsUI.panel, "GameFontNormal", "CENTER", 34, y,
			T.Settings and T.Settings.KeyLabel(T.Settings.GetKey(action)) or action, COLORS.gold, 86)
		local nextBtn = makeButton(settingsUI.panel, ">", 26, 16, "secondary", function()
			if T.Settings then T.Settings.CycleKey(action, 1) end
			SU.refreshSettingsLabels()
			SU.refreshFooterSafe()
		end)
		nextBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", 82, y)
		settingsUI.keyRows[action] = { prev = prev, next = nextBtn, value = value, title = title }
		y = y - 17
	end

	settingsUI.resetBtn = makeButton(settingsUI.panel, "Reset Keys", 140, 24, "secondary", function()
		if T.Settings then T.Settings.ResetKeys() end
		SU.refreshSettingsLabels()
		SU.refreshFooterSafe()
	end)
	settingsUI.resetBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", 82, -220)
	settingsUI.backBtn = makeButton(settingsUI.panel, "Back", 130, 24, "primary", function()
		Play.CloseSettings()
	end)
	settingsUI.backBtn:SetPoint("CENTER", settingsUI.panel, "CENTER", -82, -220)
	settingsUI.panel:Hide()
end

-- Replay panel: browse recent recorded runs, rename/delete slots and start
-- deterministic playback.
function SU.refreshReplayPanel()
	if not replayUI.panel then return end
	if SU.hideReplayExportDialog then SU.hideReplayExportDialog() end
	if T.Replay and T.Replay.Ensure then T.Replay.Ensure(rawget(_G, "FlightpathTouhouDB")) end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = (T.Replay and T.Replay.List and T.Replay.List(db)) or {}
	local count = #list
	if count == 0 then replayUI.index = 0 else
		replayUI.index = floor(tonumber(replayUI.index) or 1)
		if replayUI.index < 1 then replayUI.index = 1 end
		if replayUI.index > count then replayUI.index = count end
	end
	local rec = count > 0 and T.Replay.Get(db, replayUI.index) or nil
	setText(replayUI.title, "REPLAYS")
	local slotName = rec and T.Replay.NormalizeName(rec.name) or ""
	if rec then
		local contLine = ""
		local cont = floor(tonumber(rec.continues) or 0)
		if cont > 0 then contLine = "\nContinues used: " .. cont end
		setText(replayUI.desc, "Replay " .. replayUI.index .. " of " .. count ..
			"  -  " .. (slotName ~= "" and slotName or "(unnamed)") .. "\n" ..
			T.Replay.Describe(rec) .. contLine ..
			"\nInput runs: " .. #rec.runs .. "   Dialogue advances: " .. #rec.advances ..
			"\nSeed " .. tostring(rec.seed) .. "   Saved " .. T.FormatTimestamp(rec.savedAt) ..
			"\nRename / Export or /fpttouhou replay export N")
		setText(replayUI.countLabel, "Replay " .. replayUI.index .. " of " .. count)
	else
		setText(replayUI.desc, "No replays recorded yet.\nFinish or close a stage run to record one.")
		setText(replayUI.countLabel, "0 replays")
	end
	if replayUI.nameInput and replayUI.nameInput.SetText then
		replayUI.nameInput:SetText(rec and slotName or "")
	end
	if replayUI.exportInput and replayUI.exportInput.SetText then
		replayUI.exportInput:SetText("")
		if replayUI.exportInput.ClearFocus then replayUI.exportInput:ClearFocus() end
		if replayUI.exportInput.HighlightText then
			pcall(replayUI.exportInput.HighlightText, replayUI.exportInput, 0, 0)
		end
	end
	local b = replayUI.buttons
	if b.play then b.play:SetEnabled(count > 0) end
	if b.export then b.export:SetEnabled(count > 0) end
	if b.clear then b.clear:SetEnabled(count > 0) end
	if b.delete then b.delete:SetEnabled(count > 0) end
	if b.rename then b.rename:SetEnabled(count > 0) end
	if b.prev then b.prev:SetEnabled(count > 1) end
	if b.next then b.next:SetEnabled(count > 1) end
end

-- Dedicated replay export copy dialog: an opaque modal popup raised above the
-- Replays panel hosting a multiline, scrollable EditBox with the full FPTR1
-- line so Ctrl+A / Ctrl+C copies the whole export. Focus + highlight are
-- applied last on open and re-applied on the next frame (chat/slash-command
-- focus closes after the command handler returns), and the dialog never
-- enables keyboard capture or installs OnKeyDown handlers that would swallow
-- Ctrl+A/C. Escape or Close clears focus and hides the dialog.
SU.EXPORT_LAYOUT = { w = 600, h = 420, editW = 560, editH = 232, rowH = 15, charsPerLine = 78 }

local function focusReplayExportInput(highlight)
	local ui = SU.exportUI
	local input = ui and ui.input
	if not input then return false end
	if replayUI.nameInput and replayUI.nameInput.ClearFocus then replayUI.nameInput:ClearFocus() end
	if input.SetFocus then input:SetFocus() end
	if highlight and input.HighlightText then input:HighlightText() end
	return true
end
SU.focusReplayExportInput = focusReplayExportInput

local function updateReplayExportHeight()
	local ui = SU.exportUI
	local input = ui and ui.input
	if not input then return end
	local L = SU.EXPORT_LAYOUT
	local len = #(ui.line or "")
	local lines = 1
	if len > 0 then lines = math.ceil(len / L.charsPerLine) end
	if lines < 1 then lines = 1 end
	local contentH = lines * L.rowH + 16
	if contentH < L.editH then contentH = L.editH end
	ui.lines = lines
	ui.contentHeight = contentH
	if input.SetSize then input:SetSize(L.editW, contentH) end
	if ui.scroll and ui.scroll.SetVerticalScroll then ui.scroll:SetVerticalScroll(0) end
	ui.scrollOffset = 0
end

function SU.scrollReplayExport(delta)
	local ui = SU.exportUI
	local sf = ui and ui.scroll
	if not sf then return false end
	local cur = (sf.GetVerticalScroll and sf:GetVerticalScroll()) or 0
	local range = (sf.GetVerticalScrollRange and sf:GetVerticalScrollRange()) or 0
	local nv = cur - (tonumber(delta) or 0) * 48
	if nv < 0 then nv = 0 end
	if range > 0 and nv > range then nv = range end
	if sf.SetVerticalScroll then sf:SetVerticalScroll(nv) end
	ui.scrollOffset = nv
	return true
end

function SU.scheduleReplayExportFocus()
	local ui = SU.exportUI
	local f = ui and ui.panel
	if not f or not f.SetScript then return end
	ui.pendingFocus = true
	f:SetScript("OnUpdate", function(self)
		if not ui.pendingFocus then return end
		if not self:IsShown() then return end
		ui.pendingFocus = false
		if self.SetScript then self:SetScript("OnUpdate", nil) end
		local input = ui.input
		if not input then return end
		if input.SetFocus then input:SetFocus() end
		if input.HighlightText then input:HighlightText() end
	end)
end

function SU.hideReplayExportDialog()
	local ui = SU.exportUI
	if not ui then return false end
	ui.pendingFocus = false
	if ui.panel and ui.panel.SetScript then pcall(ui.panel.SetScript, ui.panel, "OnUpdate", nil) end
	if ui.input then
		if ui.input.ClearFocus then ui.input:ClearFocus() end
		if ui.input.HighlightText then pcall(ui.input.HighlightText, ui.input, 0, 0) end
		if ui.input.SetText then ui.input:SetText("") end
	end
	if ui.panel then ui.panel:Hide() end
	if ui.modal then ui.modal:Hide() end
	ui.line = nil
	ui.charCount = 0
	ui.lines = 1
	ui.contentHeight = 0
	ui.index = nil
	ui.scrollOffset = 0
	if ui.scroll and ui.scroll.SetVerticalScroll then ui.scroll:SetVerticalScroll(0) end
	return true
end

function SU.closeReplayExportDialog(noSync)
	SU.hideReplayExportDialog()
	if not noSync then
		if SU.syncMainCardVisibility then SU.syncMainCardVisibility() end
		if SU.refreshFooterSafe then SU.refreshFooterSafe() end
	end
	return true
end

function SU.openReplayExportDialog(line, meta)
	if not (E.buildUI and E.buildUI()) then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	local ui = SU.exportUI
	if not ui or not ui.panel then return false end
	meta = meta or {}
	line = tostring(line or "")
	if settingsUI.panel then settingsUI.panel:Hide() end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	if meta.index ~= nil then
		replayUI.index = tonumber(meta.index) or replayUI.index
	end
	SU.refreshReplayPanel()
	if replayUI.panel then replayUI.panel:Show() end
	ui.index = tonumber(meta.index) or replayUI.index or 1
	ui.line = line
	ui.charCount = #line
	if ui.title then setText(ui.title, "EXPORT REPLAY") end
	if ui.info then
		setText(ui.info, "Replay " .. tostring(ui.index) .. "  -  " .. tostring(#line) ..
			" chars  -  full portable FPTR1 line\nImport with /fpttouhou replay import <line>")
	end
	if ui.hint then
		setText(ui.hint, "Press Ctrl+C to copy, Escape to close  -  Mouse wheel scrolls")
	end
	if ui.input then
		if ui.input.SetText then ui.input:SetText(line) end
		if ui.input.SetCursorPosition then ui.input:SetCursorPosition(0) end
	end
	updateReplayExportHeight()
	if ui.modal then ui.modal:Show() end
	ui.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	-- Focus and highlight strictly last, then re-apply on the next frame once
	-- any closing chat edit box / slash command has fully released focus.
	focusReplayExportInput(true)
	SU.scheduleReplayExportFocus()
	return true
end

function SU.setReplayExportText(line, meta)
	return SU.openReplayExportDialog(line, meta)
end

function Play.SetReplayExportText(line, meta)
	return SU.setReplayExportText(line, meta)
end
function Play.OpenReplayExportDialog(line, meta)
	return SU.openReplayExportDialog(line, meta)
end
function Play.CloseReplayExportDialog()
	return SU.closeReplayExportDialog()
end
function Play.IsReplayExportOpen()
	return SU.exportUI ~= nil and SU.exportUI.panel ~= nil and SU.exportUI.panel:IsShown()
end
function Play.ExportReplay(index, opts)
	if not (T.Replay and T.Replay.EncodeExport) then return nil, "replay module unavailable" end
	local db = rawget(_G, "FlightpathTouhouDB")
	local idx = tonumber(index) or 1
	local rec = T.Replay.Get(db, idx)
	if not rec then return nil, "no replay" end
	local function stageExists(id)
		if Play.HasStage then return Play.HasStage(id) end
		return id >= 1 and id <= 7
	end
	local line, err = T.Replay.EncodeExport(rec, stageExists)
	if not line then return nil, err or "invalid replay" end
	opts = opts or {}
	if opts.print ~= false then
		T.Print("Replay " .. tostring(idx) .. " export (" .. #line .. " chars):")
		T.Print(line)
	end
	SU.openReplayExportDialog(line, { index = idx })
	return line
end

function SU.buildReplayWidgets(parent)
	local function renameReplaySlot()
		if not (T.Replay and replayUI.nameInput) then return end
		local db = rawget(_G, "FlightpathTouhouDB")
		local rec = T.Replay.Get(db, replayUI.index)
		if not rec then return end
		local text = replayUI.nameInput.GetText and replayUI.nameInput:GetText() or ""
		local renamed = T.Replay.Rename(db, replayUI.index, text)
		SU.refreshReplayPanel()
		if renamed then
			local clean = T.Replay.NormalizeName(renamed.name)
			if clean == "" then
				T.Print("Replay " .. replayUI.index .. " slot name cleared.")
			else
				T.Print("Replay " .. replayUI.index .. " renamed to [" .. clean .. "].")
			end
		end
	end
	local function deleteReplaySlot()
		if not T.Replay then return end
		local db = rawget(_G, "FlightpathTouhouDB")
		local idx = replayUI.index
		local removed = T.Replay.Remove(db, idx)
		if not removed then return end
		if replayUI.index > 1 then replayUI.index = replayUI.index - 1 end
		SU.refreshReplayPanel()
		T.Print("Replay " .. idx .. " deleted.")
	end
	replayUI.panel = CreateFrame("Frame", nil, parent)
	local bg = replayUI.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(replayUI.panel, bg, SU.SUBMENU_LAYOUT.replays.w, SU.SUBMENU_LAYOUT.replays.h, parent)
	replayUI.title = label(replayUI.panel, "GameFontNormalLarge", "CENTER", 0, 212, "REPLAYS", COLORS.gold)
	replayUI.nameLabel = label(replayUI.panel, "GameFontNormal", "CENTER", -210, 168, "Slot name", COLORS.dim, 70)
	local input = CreateFrame("EditBox", nil, replayUI.panel)
	input:SetSize(200, 26)
	input:SetPoint("CENTER", replayUI.panel, "CENTER", -35, 168)
	if input.SetAutoFocus then input:SetAutoFocus(false) end
	if input.SetMaxLetters and T.Replay then input:SetMaxLetters(T.Replay.MAX_NAME or 24) end
	if input.SetFont then pcall(input.SetFont, input, "GameFontNormal") end
	if input.SetTextInsets then pcall(input.SetTextInsets, input, 6, 4, 6, 4) end
	if input.EnableMouse then input:EnableMouse(true) end
	if input.SetText then input:SetText("") end
	replayUI.nameInput = input
	replayUI.desc = label(replayUI.panel, "GameFontNormal", "CENTER", 0, 86, "", COLORS.text, 540)
	replayUI.desc:SetJustifyH("CENTER")
	replayUI.countLabel = label(replayUI.panel, "GameFontNormal", "CENTER", 0, -82, "0 replays", COLORS.gold)

	local prev = makeButton(replayUI.panel, "<", 40, 24, "secondary", function()
		local count = T.Replay and #T.Replay.List(rawget(_G, "FlightpathTouhouDB")) or 0
		if count <= 0 then return end
		replayUI.index = ((replayUI.index - 2) % count) + 1
		SU.refreshReplayPanel()
	end)
	prev:SetPoint("CENTER", replayUI.panel, "CENTER", -150, -82)
	local nextBtn = makeButton(replayUI.panel, ">", 40, 24, "secondary", function()
		local count = T.Replay and #T.Replay.List(rawget(_G, "FlightpathTouhouDB")) or 0
		if count <= 0 then return end
		replayUI.index = (replayUI.index % count) + 1
		SU.refreshReplayPanel()
	end)
	nextBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 150, -82)

	local renameBtn = makeButton(replayUI.panel, "Rename", 100, 26, "secondary", renameReplaySlot)
	renameBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 125, 168)
	if input.SetScript then
		input:SetScript("OnEnterPressed", function() renameReplaySlot() end)
		input:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	end

	local playBtn = makeButton(replayUI.panel, "Play Replay", 150, 30, "primary", function()
		local db = rawget(_G, "FlightpathTouhouDB")
		local rec = T.Replay and T.Replay.Get(db, replayUI.index)
		if not rec then return end
		if not Play.StartReplay(rec) then
			T.Print("Could not start replay.")
		end
	end)
	playBtn:SetPoint("CENTER", replayUI.panel, "CENTER", -70, -120)
	-- Export selected replay as one portable FPTR1 line into the dedicated
	-- copy dialog (multiline scrollable EditBox, focused + highlighted for
	-- Ctrl+C) and chat (same as /fpttouhou replay export [N]).
	local exportBtn = makeButton(replayUI.panel, "Export", 110, 30, "secondary", function()
		local db = rawget(_G, "FlightpathTouhouDB")
		local idx = replayUI.index
		local rec = T.Replay and T.Replay.Get(db, idx)
		if not rec then return end
		local line, err = Play.ExportReplay(idx)
		if not line then
			T.Print("Could not export replay " .. tostring(idx or 1) .. ": " .. tostring(err or "invalid replay") .. ".")
		end
	end)
	exportBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 85, -120)
	local clearBtn = makeButton(replayUI.panel, "Clear All", 130, 24, "secondary", function()
		T.Replay.Clear(rawget(_G, "FlightpathTouhouDB"))
		replayUI.index = 0
		SU.refreshReplayPanel()
		SU.refreshFooterSafe()
	end)
	clearBtn:SetPoint("CENTER", replayUI.panel, "CENTER", -110, -164)
	local deleteBtn = makeButton(replayUI.panel, "Delete Slot", 130, 24, "secondary", deleteReplaySlot)
	deleteBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 110, -164)
	local backBtn = makeButton(replayUI.panel, "Back", 130, 26, "primary", function()
		Play.CloseReplays()
	end)
	backBtn:SetPoint("CENTER", replayUI.panel, "CENTER", 0, -208)
	replayUI.buttons = {
		play = playBtn, export = exportBtn, clear = clearBtn, delete = deleteBtn, rename = renameBtn,
		prev = prev, next = nextBtn, back = backBtn,
	}
	replayUI.panel:Hide()
end

-- Dedicated replay export copy dialog widgets. Built once on the card overlay
-- above the Replays panel: full-overlay modal blocker + opaque 600x420 dialog
-- with a multiline scrollable EditBox, hint label and Close button.
function SU.buildReplayExportWidgets(parent)
	local ui = SU.exportUI
	if not ui then
		ui = { buttons = {} }
		SU.exportUI = ui
	end
	local L = SU.EXPORT_LAYOUT
	ui.editW, ui.editH = L.editW, L.editH
	local modal = CreateFrame("Frame", nil, parent)
	ui.modal = modal
	modal:SetSize(VIEW_W, VIEW_H)
	modal:SetPoint("CENTER", parent, "CENTER", 0, 0)
	if modal.SetFrameLevel then modal:SetFrameLevel(parent:GetFrameLevel() + 5) end
	modal:EnableMouse(true)
	local dim = modal:CreateTexture(nil, "BACKGROUND")
	ui.dim = dim
	dim:SetAllPoints(modal)
	dim:SetColorTexture(0, 0, 0, 0.62)
	local panel = CreateFrame("Frame", nil, parent)
	ui.panel = panel
	ui.frame = panel
	panel:SetSize(L.w, L.h)
	panel:SetPoint("CENTER", parent, "CENTER", 0, 0)
	panel:EnableMouse(true)
	if panel.SetFrameLevel then panel:SetFrameLevel(parent:GetFrameLevel() + 7) end
	local bg = panel:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(panel)
	bg:SetColorTexture(0.015, 0.018, 0.030, 1.0)
	panel.bg = bg
	panel.submenuW, panel.submenuH = L.w, L.h
	ui.bg = bg
	ui.title = label(panel, "GameFontNormalLarge", "CENTER", 0, 184, "EXPORT REPLAY", COLORS.gold, 560)
	ui.info = label(panel, "GameFontNormalSmall", "CENTER", 0, 146, "", COLORS.text, 550)
	if ui.info.SetHeight then ui.info:SetHeight(32) end
	ui.info:SetJustifyH("CENTER")
	local sbg = panel:CreateTexture(nil, "BACKGROUND")
	ui.scrollBg = sbg
	sbg:SetColorTexture(0.03, 0.034, 0.052, 1)
	sbg:SetSize(L.editW, L.editH)
	sbg:SetPoint("CENTER", panel, "CENTER", 0, -6)
	local sf = CreateFrame("ScrollFrame", nil, panel)
	ui.scroll = sf
	sf:SetSize(L.editW, L.editH)
	sf:SetPoint("CENTER", panel, "CENTER", 0, -6)
	sf:EnableMouse(true)
	if sf.EnableMouseWheel then pcall(sf.EnableMouseWheel, sf, true) end
	if sf.SetClipsChildren then sf:SetClipsChildren(true) end
	if sf.SetScript then
		sf:SetScript("OnMouseWheel", function(_, delta) return SU.scrollReplayExport(delta) end)
	end
	local input = CreateFrame("EditBox", nil, sf)
	ui.input = input
	input:SetSize(L.editW, L.editH)
	input:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
	if input.SetMultiLine then input:SetMultiLine(true) end
	if input.SetAutoFocus then input:SetAutoFocus(false) end
	if input.SetMaxLetters and T.Replay then input:SetMaxLetters(T.Replay.MAX_EXPORT_LENGTH or 65535) end
	if input.SetFont then pcall(input.SetFont, input, "GameFontNormal") end
	if input.SetTextInsets then pcall(input.SetTextInsets, input, 8, 8, 8, 8) end
	if input.EnableMouse then input:EnableMouse(true) end
	if input.SetDrawsBackground then input:SetDrawsBackground(true) end
	if input.EnableMouseWheel then pcall(input.EnableMouseWheel, input, true) end
	if input.SetText then input:SetText("") end
	if input.SetScript then
		input:SetScript("OnMouseWheel", function(_, delta) return SU.scrollReplayExport(delta) end)
		input:SetScript("OnEscapePressed", function(self)
			if self.ClearFocus then self:ClearFocus() end
			SU.closeReplayExportDialog()
		end)
	end
	if sf.SetScrollChild then sf:SetScrollChild(input) end
	replayUI.exportInput = input
	ui.hint = label(panel, "GameFontNormalSmall", "CENTER", 0, -138,
		"Press Ctrl+C to copy, Escape to close  -  Mouse wheel scrolls", COLORS.gold, 560)
	local closeBtn = makeButton(panel, "Close", 130, 28, "primary", function()
		SU.closeReplayExportDialog()
	end)
	closeBtn:SetPoint("CENTER", panel, "CENTER", 0, -178)
	ui.buttons.close = closeBtn
	if panel.SetScript then
		panel:SetScript("OnKeyDown", function(_, key)
			if key == "ESCAPE" then SU.closeReplayExportDialog() end
		end)
		panel:SetScript("OnHide", function()
			local u = SU.exportUI
			u.pendingFocus = false
			if u.input and u.input.ClearFocus then u.input:ClearFocus() end
			if u.modal then u.modal:Hide() end
		end)
	end
	panel:Hide()
	modal:Hide()
end
-- Music room: browse and play the 14 stage/boss themes derived from the
-- data pack. Labels are marked approximated in the panel.
function SU.musicTracks()
	local MR = T.MusicRoom
	if not MR or not MR.BuildTracks then return {} end
	local d = ensureData()
	local tracks = MR.BuildTracks(d)
	SU.musicUI.tracks = tracks
	return tracks
end

function SU.musicTrackIndex(count)
	local ui = SU.musicUI
	local idx = ui.index
	if T.Settings and T.Settings.GetMusicRoomIndex then idx = T.Settings.GetMusicRoomIndex() end
	idx = floor(tonumber(idx) or 1)
	if count and count > 0 then
		if idx < 1 then idx = 1 end
		if idx > count then idx = count end
	end
	ui.index = idx
	return idx
end

function SU.refreshMusicRoom()
	local ui = SU.musicUI
	if not ui.panel then return end
	local MR = T.MusicRoom
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local count = #tracks
	local index = SU.musicTrackIndex(count)
	local track = tracks[index]
	setText(ui.title, "MUSIC ROOM")
	if track then
		local status
		if not SU.musicEnabled() then
			status = "Music is Off (enable it in Settings)"
		elseif ui.playing then
			status = "Playing"
		else
			status = "Stopped"
		end
		local text = MR and MR.DescribeTrack and MR.DescribeTrack(track, count) or (track.label or track.title or "")
		setText(ui.desc, text .. "\nStatus: " .. status)
		setText(ui.countLabel, "Track " .. index .. " of " .. count .. "  -  " .. tostring(track.title or ""))
		if ui.buttons.play then
			ui.buttons.play:SetLabel(ui.playing and "Stop" or "Play Track")
			ui.buttons.play:SetEnabled(SU.musicEnabled())
		end
	else
		setText(ui.desc, "No stage/boss music was found in the data pack.")
		setText(ui.countLabel, "0 tracks")
		if ui.buttons.play then ui.buttons.play:SetEnabled(false) end
	end
	if ui.buttons.prev then ui.buttons.prev:SetEnabled(count > 1) end
	if ui.buttons.next then ui.buttons.next:SetEnabled(count > 1) end
end

function SU.selectMusicTrack(delta)
	local ui = SU.musicUI
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local count = #tracks
	if count <= 0 then return end
	local idx = SU.musicTrackIndex(count)
	delta = tonumber(delta) or 1
	idx = ((idx - 1 + delta) % count) + 1
	ui.index = idx
	if T.Settings and T.Settings.SetMusicRoomIndex then T.Settings.SetMusicRoomIndex(idx) else persistSelection("musicRoom", idx) end
	if ui.playing then
		if Play.StartMusicRoomTrack then Play.StartMusicRoomTrack() end
	else
		SU.refreshMusicRoom()
	end
end

function SU.buildMusicWidgets(parent)
	local ui = SU.musicUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.music.w, SU.SUBMENU_LAYOUT.music.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 195, "MUSIC ROOM", COLORS.gold)
	ui.desc = label(ui.panel, "GameFontNormal", "CENTER", 0, 48, "", COLORS.text, 570)
	ui.desc:SetJustifyH("CENTER")
	ui.countLabel = label(ui.panel, "GameFontNormal", "CENTER", 0, -98, "Track 1 of 14", COLORS.gold)

	local prev = makeButton(ui.panel, "<", 44, 24, "secondary", function()
		SU.selectMusicTrack(-1)
	end)
	prev:SetPoint("CENTER", ui.panel, "CENTER", -150, -98)
	local nextBtn = makeButton(ui.panel, ">", 44, 24, "secondary", function()
		SU.selectMusicTrack(1)
	end)
	nextBtn:SetPoint("CENTER", ui.panel, "CENTER", 150, -98)

	local playBtn = makeButton(ui.panel, "Play Track", 170, 30, "primary", function()
		Play.ToggleMusicRoomPlayback()
	end)
	playBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -140)
	local backBtn = makeButton(ui.panel, "Back", 130, 26, "primary", function()
		Play.CloseMusicRoom()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -184)
	ui.buttons = { prev = prev, next = nextBtn, play = playBtn, back = backBtn }
	ui.panel:Hide()
end

-- Endings: original approximated pages shown after Stage 6 / Extra clears (and
-- available from the footer Ending button or /fpttouhou ending).
function SU.refreshEndingPanel()
	local ui = SU.endingUI
	if not ui.panel then return end
	local data = ui.data
	if type(data) ~= "table" or type(data.pages) ~= "table" or #data.pages == 0 then
		setText(ui.title, "ENDING")
		setText(ui.pageTitle, "No ending available")
		setText(ui.body, "")
		setText(ui.counter, "Page 0 of 0")
		setText(ui.note, "")
		return
	end
	local count = #data.pages
	if ui.page < 1 then ui.page = 1 end
	if ui.page > count then ui.page = count end
	local page = data.pages[ui.page]
	setText(ui.title, data.title or "ENDING")
	setText(ui.pageTitle, tostring(page.heading or ""))
	local lines = page.lines or {}
	setText(ui.body, table.concat(lines, "\n"))
	setText(ui.counter, "Page " .. ui.page .. " of " .. count .. "  -  " .. tostring(data.subtitle or ""))
	local unlocked = true
	if T.Settings and T.Settings.GetEndingUnlocked then
		unlocked = T.Settings.GetEndingUnlocked(data.kind)
	end
	setText(ui.note, (unlocked and "" or "Preview (not yet unlocked).  ") .. tostring(data.note or ""))
	if ui.buttons.prev then ui.buttons.prev:SetEnabled(ui.page > 1) end
	if ui.buttons.next then ui.buttons.next:SetEnabled(ui.page < count) end
end

function SU.buildEndingWidgets(parent)
	local ui = SU.endingUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.ending.w, SU.SUBMENU_LAYOUT.ending.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 198, "ENDING", COLORS.gold)
	ui.pageTitle = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 146, "", COLORS.gold)
	ui.body = label(ui.panel, "GameFontNormal", "CENTER", 0, 28, "", COLORS.text, 580)
	ui.body:SetJustifyH("CENTER")
	ui.counter = label(ui.panel, "GameFontNormal", "CENTER", 0, -108, "Page 1 of 1", COLORS.dim)
	local prev = makeButton(ui.panel, "< Prev", 92, 26, "secondary", function()
		Play.PrevEndingPage()
	end)
	prev:SetPoint("CENTER", ui.panel, "CENTER", -72, -144)
	local nextBtn = makeButton(ui.panel, "Next >", 92, 26, "secondary", function()
		Play.NextEndingPage()
	end)
	nextBtn:SetPoint("CENTER", ui.panel, "CENTER", 72, -144)
	local backBtn = makeButton(ui.panel, "Back", 130, 26, "primary", function()
		Play.CloseEnding()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -182)
	ui.note = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -212, "", COLORS.dim, 580)
	ui.buttons = { prev = prev, next = nextBtn, back = backBtn }
	ui.panel:Hide()
end

-- In-game leaderboard panel: Guild/Server tabs over cached peer bests from
-- WoW addon messages (no external backend). Own best rows are derived from
-- the local score files and highlighted; stage/difficulty selectors and
-- paging browse the top 10 rows.
function SU.boardQuery()
	local ui = SU.boardUI
	if not (T.Leaderboard and T.Leaderboard.Query) then return nil end
	local q = T.Leaderboard.Query({
		board = ui.board, stage = ui.stage, difficulty = ui.diff,
		page = ui.page, perPage = 10,
	})
	ui.lastQuery = q
	if q then
		ui.page = q.page
		ui.stage = q.stage
		ui.diff = q.difficulty
	end
	return q
end

function SU.boardVerifyKey(board, key, stage, diff)
	return tostring(board) .. "|" .. tostring(key) .. "|" .. tostring(stage) .. ":" .. tostring(diff)
end

function SU.boardReplayMarker(state, vr)
	if vr and vr.status then
		if vr.status == "verified" then return "[verified]"
		elseif vr.status == "score mismatch" then return "[score mismatch]"
		elseif vr.status == "checksum failed" then return "[checksum failed]"
		elseif vr.status == "replay invalid" then return "[replay invalid]"
		elseif vr.status == "unavailable" then return "[replay too large]"
		elseif vr.status == "unverified" then return "[unverified]"
		end
	end
	if state == "checksum failed" then return "[checksum failed]"
	elseif state == "replay invalid" then return "[replay invalid]"
	end
	if state == "available" then return "[replay unverified]"
	elseif state == "remote" then return "[replay remote]"
	elseif state == "unavailable" then return "[replay too large]"
	end
	return "[no replay]"
end

function SU.boardFetchState()
	if T.Leaderboard and T.Leaderboard.GetReplayFetchState then
		return T.Leaderboard.GetReplayFetchState() or { active = false }
	end
	return { active = false }
end

function SU.boardFetchFailure(board, key, stage, diff)
	if T.Leaderboard and T.Leaderboard.GetReplayFailure then
		return T.Leaderboard.GetReplayFailure(board, key, stage, diff)
	end
	return nil
end

function SU.boardWatchStatus(q)
	local ui = SU.boardUI
	if not q then return "No Replay", false, nil, nil, nil end
	local idx = floor(tonumber(ui.selected) or 1)
	local row = q.rows and q.rows[idx] or nil
	if not row then return "No Replay", false, nil, nil, nil end
	local state = row.replayState or "none"
	local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
	local vr = ui.verifyResults[key]
	if vr and vr.status then
		if vr.status == "checksum failed" then return "Checksum Failed", false, row, key, state end
		if vr.status == "replay invalid" then return "Replay Invalid", false, row, key, state end
		if vr.status == "unavailable" then return "Replay Too Large", false, row, key, state end
	end
	if state == "checksum failed" then return "Checksum Failed", false, row, key, state end
	if state == "replay invalid" then return "Replay Invalid", false, row, key, state end
	if state == "available" then return "Watch Replay", true, row, key, state end
	if state == "remote" then
		local fetch = SU.boardFetchState()
		if fetch.active then
			if fetch.board == ui.board and fetch.stage == q.stage and fetch.diff == q.difficulty
				and fetch.key == row.key then
				return "Fetching...", false, row, key, state
			end
			return "Fetch Busy", false, row, key, state
		end
		if SU.boardFetchFailure(ui.board, row.key, q.stage, q.difficulty) then
			return "Retry Replay", true, row, key, state
		end
		return "Fetch Replay", true, row, key, state
	end
	if state == "unavailable" then return "Replay Too Large", false, row, key, state end
	return "No Replay", false, row, key, state
end

function SU.refreshBoardPanel()
	local ui = SU.boardUI
	if not ui.panel then return end
	local q = SU.boardQuery()
	if not q then return end
	local rowCount = #q.rows
	if rowCount <= 0 then
		ui.selected = 1
	else
		ui.selected = floor(tonumber(ui.selected) or 1)
		if ui.selected < 1 then ui.selected = 1 end
		if ui.selected > rowCount then ui.selected = rowCount end
	end
	setText(ui.title, "LEADERBOARD")
	setText(ui.tabsGuild, ui.board == "guild" and "Guild [on]" or "Guild")
	setText(ui.tabsServer, ui.board == "server" and "Server [on]" or "Server")
	if ui.stage == 0 then
		setText(ui.stageLabel, "Campaign")
	else
		setText(ui.stageLabel, "Stage " .. tostring(ui.stage))
	end
	setText(ui.diffLabel, q.difficultyName or "Normal")
	if ui.diffPrev then ui.diffPrev:SetEnabled(ui.stage < 7) end
	if ui.diffNext then ui.diffNext:SetEnabled(ui.stage < 7) end
	if ui.campaignBtn then ui.campaignBtn:SetLabel(ui.stage == 0 and "Campaign [on]" or "Campaign") end
	for i = 1, #ui.rows do
		local line = ui.rows[i]
		local hl = ui.highlights[i]
		local row = q.rows[i]
		if row then
			local name = tostring(row.displayName or row.name or "?")
			if #name > 20 then name = name:sub(1, 20) end
			local scoreText = (T.Scores and T.Scores.FormatScore) and T.Scores.FormatScore(row.score) or tostring(row.score)
			local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
			local vr = ui.verifyResults[key]
			local marker = SU.boardReplayMarker(row.replayState, vr)
			local suffix = (row.isOwn and "  [you]" or "") .. "  " .. marker
			setText(line, string.format("%2d. %-20s %-7s %12s%s", row.rank or i, name,
				tostring(row.shotName or "?"), scoreText, suffix))
			local bad = vr and (vr.status == "score mismatch" or vr.status == "checksum failed"
				or vr.status == "replay invalid")
			if row.isOwn then
				line:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
			elseif bad then
				line:SetTextColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
			else
				line:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
			end
			if hl then
				if row.isOwn then hl:Show() else hl:Hide() end
			end
		else
			if i == 1 and (q.total or 0) == 0 then
				setText(line, "No entries cached for this stage and difficulty yet.")
				line:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
			else
				setText(line, "")
			end
			if hl then hl:Hide() end
		end
	end
	if ui.selectHighlight then
		local row = q.rows[ui.selected]
		if row then
			ui.selectHighlight:ClearAllPoints()
			ui.selectHighlight:SetPoint("CENTER", ui.panel, "CENTER", 0, 116 - (ui.selected - 1) * 20)
			ui.selectHighlight:Show()
		else
			ui.selectHighlight:Hide()
		end
	end
	local last = q.lastSync or 0
	local lastText = last > 0 and T.FormatTimestamp(last) or "never"
	local status = string.format("%d players cached, %d records  -  last sync: %s  -  Share: %s",
		q.entryCount or 0, q.recordCount or 0, lastText, q.share and "On" or "Off")
	if not q.share then status = status .. " (cached only)" end
	local fetch = SU.boardFetchState()
	if fetch.active then
		if fetch.count and fetch.count > 0 then
			status = status .. string.format("  -  Fetching %d/%d from %s",
				fetch.got or 0, fetch.count, tostring(fetch.name or "?"))
		else
			status = status .. "  -  Waiting for replay from " .. tostring(fetch.name or "?") .. "..."
		end
	end
	local selRow = q.rows and q.rows[ui.selected] or nil
	local selFailure = selRow and SU.boardFetchFailure(ui.board, selRow.key, q.stage, q.difficulty) or nil
	if selFailure and not fetch.active then
		status = status .. "  -  Fetch failed: " .. tostring(selFailure) .. " (Retry available)"
	end
	if ui.flash and ui.flash ~= "" then status = status .. "  -  " .. ui.flash end
	setText(ui.status, status)
	setText(ui.pageLabel, "Page " .. tostring(q.page) .. " of " .. tostring(q.pageCount) ..
		" (" .. tostring(q.total or 0) .. ")")
	if ui.pagePrev then ui.pagePrev:SetEnabled((q.pageCount or 1) > 1) end
	if ui.pageNext then ui.pageNext:SetEnabled((q.pageCount or 1) > 1) end
	if ui.shareBtn then ui.shareBtn:SetLabel("Share: " .. (q.share and "On" or "Off")) end
	local label, enabled = SU.boardWatchStatus(q)
	if ui.watch then
		ui.watch:SetLabel(label)
		ui.watch:SetEnabled(enabled)
	end
	if ui.cancel then ui.cancel:SetEnabled(fetch.active == true) end
	if ui.retry then ui.retry:SetEnabled((selFailure ~= nil) and not fetch.active) end
end

function SU.boardSelectRow(index)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or not q.rows then return false end
	index = floor(tonumber(index) or 0)
	if index < 1 or index > #q.rows then return false end
	ui.selected = index
	local row = q.rows[index]
	local key = SU.boardVerifyKey(ui.board, row.key, q.stage, q.difficulty)
	ui.flash = "Selected #" .. tostring(row.rank or index) .. " " ..
		tostring(row.displayName or row.name or "?") .. "  " ..
		SU.boardReplayMarker(row.replayState, ui.verifyResults[key])
	SU.refreshBoardPanel()
	return true
end

function SU.boardWatchSelected(forceRetry)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q then
		ui.flash = "No leaderboard query"
		SU.refreshBoardPanel()
		return false, "no query"
	end
	local label, enabled, row, cacheKey, state = SU.boardWatchStatus(q)
	if not row then
		ui.flash = "No row selected"
		SU.refreshBoardPanel()
		return false, "no row"
	end
	local stage, diff = q.stage, q.difficulty
	if state == "remote" then
		local fetch = SU.boardFetchState()
		if fetch.active then
			ui.flash = "Replay fetch already in progress - cancel it first"
			SU.refreshBoardPanel()
			return false, "fetch busy"
		end
		local failure = SU.boardFetchFailure(ui.board, row.key, stage, diff)
		local force = forceRetry == true or failure ~= nil
		local ok, err = T.Leaderboard.RequestReplay(ui.board, row.name, row.realm, stage, diff, force)
		if ok then
			ui.flash = (force and "Retrying replay from " or "Replay requested from ")
				.. tostring(row.name) .. "...  (Cancel available)"
		elseif err == "sharing off" then
			ui.flash = "Sharing is off - cannot request replay"
		elseif err == "already pending" then
			ui.flash = "Replay request already pending"
		elseif err == "fetch busy" then
			ui.flash = "Replay fetch already in progress - cancel it first"
		else
			ui.flash = "Replay request throttled - try again shortly"
		end
		SU.refreshBoardPanel()
		return ok, err or "request"
	end
	-- Non-remote rows never start a fetch; cancel any stale fetch state is separate.
	local rec, rstate, checksum
	if row.isOwn then
		rec, rstate, checksum = T.Leaderboard.GetOwnReplayFor(stage, diff)
	else
		rec, rstate, checksum = T.Leaderboard.GetPeerReplayFor(ui.board, row.key, stage, diff)
	end
	if not rec then
		rstate = rstate or state
		if rstate == "unavailable" then
			ui.verifyResults[cacheKey] = {
				status = "unavailable", reportedScore = row.score,
				replayScore = nil, checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay is too large/unsupported and marked unavailable"
		elseif rstate == "checksum failed" then
			ui.verifyResults[cacheKey] = {
				status = "checksum failed", reportedScore = row.score,
				checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay checksum/integrity failure - replay rejected"
		elseif rstate == "replay invalid" then
			ui.verifyResults[cacheKey] = {
				status = "replay invalid", reportedScore = row.score,
				checksum = checksum, metaOnly = true,
			}
			ui.flash = "Replay integrity failure - replay invalid"
		else
			ui.flash = "No replay available for this entry"
		end
		SU.refreshBoardPanel()
		return false, rstate
	end
	local metaMatch = rec.score == row.score
	local metaStatus = metaMatch and "verified" or "score mismatch"
	local vr = {
		status = metaStatus, reportedScore = row.score, replayScore = rec.score,
		actualScore = nil, checksum = checksum, metaOnly = true,
		board = ui.board, key = row.key, name = row.name, realm = row.realm,
		stage = stage, diff = diff,
	}
	ui.verifyResults[cacheKey] = vr
	if metaMatch then
		ui.flash = "Replay ready - meta score matches reported " .. formatScore(row.score)
	else
		ui.flash = "Score mismatch: reported " .. formatScore(row.score) ..
			", replay meta " .. formatScore(rec.score)
	end
	local verify = {
		board = ui.board, key = row.key, name = row.name, realm = row.realm,
		stage = stage, diff = diff, shot = row.shot,
		reportedScore = row.score, replayScore = rec.score,
		checksum = checksum, cacheKey = cacheKey, metaMatch = metaMatch,
		isOwn = row.isOwn == true,
	}
	if not Play.StartReplay(rec, { verify = verify }) then
		ui.flash = "Could not start replay playback"
		SU.refreshBoardPanel()
		return false, "start failed"
	end
	return true, metaStatus
end

function SU.boardRetrySelected()
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or not q.rows then return false, "no query" end
	local row = q.rows[ui.selected]
	if not row then return false, "no row" end
	if (row.replayState or "none") ~= "remote" then return false, "no retry" end
	return SU.boardWatchSelected(true)
end

function SU.boardCancelFetch()
	if not (T.Leaderboard and T.Leaderboard.CancelReplayFetch) then return false end
	local ok = T.Leaderboard.CancelReplayFetch()
	if ok then
		SU.boardUI.flash = "Replay fetch cancelled"
	else
		SU.boardUI.flash = "No replay fetch active"
	end
	SU.refreshBoardPanel()
	return ok
end

function SU.boardSetTab(board)
	local ui = SU.boardUI
	if board ~= "guild" and board ~= "server" then return end
	ui.board = board
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	if board == "server" and T.Leaderboard and T.Leaderboard.ShareEnabled and T.Leaderboard.ShareEnabled()
		and T.Leaderboard.JoinServerChannel then
		T.Leaderboard.JoinServerChannel()
	end
	SU.refreshBoardPanel()
end

function SU.boardCycleStage(delta)
	local ui = SU.boardUI
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	local stage
	if (ui.stage or 1) == 0 then
		stage = delta > 0 and 1 or 7
	else
		stage = ((ui.stage or 1) - 1 + delta) % 7 + 1
	end
	ui.stage = stage
	if stage == 7 then ui.diff = 4 elseif ui.diff == 4 then ui.diff = 1 end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardToggleCampaign()
	local ui = SU.boardUI
	if (ui.stage or 1) == 0 then
		local st = ui.lastStage or 1
		if st < 1 or st > 7 then st = 1 end
		ui.stage = st
		ui.diff = st == 7 and 4 or (ui.diff == 4 and 1 or ui.diff or 1)
	else
		ui.lastStage = ui.stage or 1
		ui.stage = 0
		if ui.diff == 4 or ui.diff == nil then ui.diff = 1 end
	end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardCycleDiff(delta)
	local ui = SU.boardUI
	if (ui.stage or 1) >= 7 then return end
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	ui.diff = ((ui.diff or 1) + delta) % 4
	if ui.diff < 0 then ui.diff = 0 end
	ui.page = 1
	ui.selected = 1
	ui.flash = nil
	SU.refreshBoardPanel()
end

function SU.boardSetPage(delta)
	local ui = SU.boardUI
	local q = ui.lastQuery or SU.boardQuery()
	if not q or (q.pageCount or 1) <= 1 then return end
	delta = tonumber(delta) or 1
	if delta < 0 then delta = -1 else delta = 1 end
	local page = ((q.page or 1) - 1 + delta) % q.pageCount + 1
	ui.page = page
	ui.selected = 1
	SU.refreshBoardPanel()
end

function SU.boardToggleShare()
	if not T.Settings then return end
	if T.Settings.ToggleShareLeaderboard then T.Settings.ToggleShareLeaderboard() end
	if T.Leaderboard and T.Leaderboard.OnShareChanged then T.Leaderboard.OnShareChanged() end
	SU.boardUI.flash = T.Settings.GetShareLeaderboard() and "Sharing on" or "Sharing off"
	Play.RefreshSettings()
	SU.refreshBoardPanel()
end

function SU.buildBoardWidgets(parent)
	local ui = SU.boardUI
	ui.panel = CreateFrame("Frame", nil, parent)
	local bg = ui.panel:CreateTexture(nil, "BACKGROUND")
	SU.configureSubmenuPanel(ui.panel, bg, SU.SUBMENU_LAYOUT.board.w, SU.SUBMENU_LAYOUT.board.h, parent)
	ui.title = label(ui.panel, "GameFontNormalLarge", "CENTER", 0, 212, "LEADERBOARD", COLORS.gold)

	local tabsGuild = makeButton(ui.panel, "Guild [on]", 120, 24, "secondary", function()
		SU.boardSetTab("guild")
	end)
	tabsGuild:SetPoint("CENTER", ui.panel, "CENTER", -150, 176)
	local tabsServer = makeButton(ui.panel, "Server", 120, 24, "secondary", function()
		SU.boardSetTab("server")
	end)
	tabsServer:SetPoint("CENTER", ui.panel, "CENTER", -20, 176)
	ui.tabsGuild, ui.tabsServer = tabsGuild, tabsServer
	local campaignBtn = makeButton(ui.panel, "Campaign", 110, 24, "secondary", function()
		SU.boardToggleCampaign()
	end)
	campaignBtn:SetPoint("CENTER", ui.panel, "CENTER", 110, 176)
	ui.campaignBtn = campaignBtn

	local stagePrev = makeButton(ui.panel, "<", 36, 24, "secondary", function() SU.boardCycleStage(-1) end)
	stagePrev:SetPoint("CENTER", ui.panel, "CENTER", -250, 144)
	ui.stageLabel = label(ui.panel, "GameFontNormal", "CENTER", -150, 144, "Stage 1", COLORS.text, 160)
	local stageNext = makeButton(ui.panel, ">", 36, 24, "secondary", function() SU.boardCycleStage(1) end)
	stageNext:SetPoint("CENTER", ui.panel, "CENTER", -50, 144)
	local diffPrev = makeButton(ui.panel, "<", 36, 24, "secondary", function() SU.boardCycleDiff(-1) end)
	diffPrev:SetPoint("CENTER", ui.panel, "CENTER", 30, 144)
	ui.diffLabel = label(ui.panel, "GameFontNormal", "CENTER", 130, 144, "Normal", COLORS.text, 140)
	local diffNext = makeButton(ui.panel, ">", 36, 24, "secondary", function() SU.boardCycleDiff(1) end)
	diffNext:SetPoint("CENTER", ui.panel, "CENTER", 230, 144)
	ui.stagePrev, ui.stageNext = stagePrev, stageNext
	ui.diffPrev, ui.diffNext = diffPrev, diffNext

	ui.selectHighlight = ui.panel:CreateTexture(nil, "BACKGROUND")
	ui.selectHighlight:SetColorTexture(0.20, 0.34, 0.52, 0.40)
	ui.selectHighlight:SetSize(578, 19)
	ui.selectHighlight:SetPoint("CENTER", ui.panel, "CENTER", 0, 116)
	ui.selectHighlight:Hide()
	for i = 1, 10 do
		local y = 116 - (i - 1) * 20
		local hl = ui.panel:CreateTexture(nil, "BACKGROUND")
		hl:SetColorTexture(0.42, 0.34, 0.12, 0.55)
		hl:SetSize(574, 18)
		hl:SetPoint("CENTER", ui.panel, "CENTER", 0, y)
		hl:Hide()
		ui.highlights[i] = hl
		local line = label(ui.panel, "GameFontNormal", "CENTER", 0, y, "", COLORS.text, 574)
		line:SetJustifyH("LEFT")
		ui.rows[i] = line
		local rowBtn = CreateFrame("Button", nil, ui.panel)
		rowBtn:SetSize(574, 18)
		rowBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, y)
		rowBtn:EnableMouse(true)
		rowBtn:SetScript("OnClick", function()
			SU.boardSelectRow(i)
		end)
		ui.rowButtons[i] = rowBtn
	end

	ui.status = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -92, "", COLORS.dim, 590)
	ui.pageLabel = label(ui.panel, "GameFontNormal", "CENTER", -196, -120, "Page 1 of 1", COLORS.gold, 112)
	local pagePrev = makeButton(ui.panel, "<", 32, 24, "secondary", function() SU.boardSetPage(-1) end)
	pagePrev:SetPoint("CENTER", ui.panel, "CENTER", -272, -120)
	local pageNext = makeButton(ui.panel, ">", 32, 24, "secondary", function() SU.boardSetPage(1) end)
	pageNext:SetPoint("CENTER", ui.panel, "CENTER", -124, -120)
	local watchBtn = makeButton(ui.panel, "Watch Replay", 132, 24, "secondary", function()
		SU.boardWatchSelected()
	end)
	watchBtn:SetPoint("CENTER", ui.panel, "CENTER", -32, -120)
	watchBtn:SetEnabled(false)
	ui.watch = watchBtn
	local cancelBtn = makeButton(ui.panel, "Cancel", 76, 24, "secondary", function()
		SU.boardCancelFetch()
	end)
	cancelBtn:SetPoint("CENTER", ui.panel, "CENTER", 74, -120)
	cancelBtn:SetEnabled(false)
	ui.cancel = cancelBtn
	local retryBtn = makeButton(ui.panel, "Retry Replay", 112, 24, "secondary", function()
		SU.boardRetrySelected()
	end)
	retryBtn:SetPoint("CENTER", ui.panel, "CENTER", 172, -120)
	retryBtn:SetEnabled(false)
	ui.retry = retryBtn

	local refreshBtn = makeButton(ui.panel, "Refresh", 120, 26, "primary", function()
		Play.RequestLeaderboardRefresh()
	end)
	refreshBtn:SetPoint("CENTER", ui.panel, "CENTER", -145, -164)
	local shareBtn = makeButton(ui.panel, "Share: On", 130, 26, "secondary", function()
		SU.boardToggleShare()
	end)
	shareBtn:SetPoint("CENTER", ui.panel, "CENTER", 0, -164)
	local backBtn = makeButton(ui.panel, "Back", 110, 26, "primary", function()
		Play.CloseLeaderboard()
	end)
	backBtn:SetPoint("CENTER", ui.panel, "CENTER", 145, -164)
	ui.note = label(ui.panel, "GameFontNormalSmall", "CENTER", 0, -204,
		"No backend: only players using the addon in this guild/custom channel appear; scores are client-reported and unverifiable.",
		COLORS.dim, 590)
	ui.buttons = {
		tabGuild = tabsGuild, tabServer = tabsServer, campaign = campaignBtn,
		stagePrev = stagePrev, stageNext = stageNext,
		diffPrev = diffPrev, diffNext = diffNext,
		pagePrev = pagePrev, pageNext = pageNext,
		watch = watchBtn, cancel = cancelBtn, retry = retryBtn,
		refresh = refreshBtn, share = shareBtn, back = backBtn,
	}
	ui.panel:SetScript("OnKeyDown", function(_, key)
		if key == "ESCAPE" then
			Play.CloseLeaderboard()
		elseif key == "UP" then
			local q = ui.lastQuery
			local n = q and q.rows and #q.rows or 0
			if n > 0 then SU.boardSelectRow(((ui.selected or 1) - 2) % n + 1) end
		elseif key == "DOWN" then
			local q = ui.lastQuery
			local n = q and q.rows and #q.rows or 0
			if n > 0 then SU.boardSelectRow(((ui.selected or 1) % n) + 1) end
		elseif key == "ENTER" or key == "SPACE" then
			if ui.watch and ui.watch.enabled then SU.boardWatchSelected() end
		end
	end)
	ui.panel:SetScript("OnHide", function(self)
		if self.EnableKeyboard then self:EnableKeyboard(false) end
	end)
	ui.panel:Hide()
end

-- Declaration translation overlay frame (spellcard / bomb name overlays):
-- near-opaque dark backing + speaker/body FontStrings on a view-sized frame
-- above all playfield text layers (base + 10) and below card/panel overlays
-- (base + 12). One frame per declaration kind so a bomb declaration during
-- an enemy spellcard can show both translations at once.
local function createNameOverlayFrame(E, base)
	local f = CreateFrame("Frame", nil, E.view)
	f:SetPoint("TOPLEFT", E.view, "TOPLEFT", 0, 0)
	f:SetSize(VIEW_W, VIEW_H)
	f:SetFrameLevel(base + 10)
	if f.EnableMouse then f:EnableMouse(false) end
	if f.EnableKeyboard then f:EnableKeyboard(false) end
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetColorTexture(0.02, 0.02, 0.04, 0.98)
	bg:Hide()
	local sp = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	sp:SetJustifyH("LEFT")
	if sp.SetWordWrap then pcall(sp.SetWordWrap, sp, false) end
	sp:SetTextColor(1.0, 0.86, 0.48)
	sp:Hide()
	local txt = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	txt:SetJustifyH("LEFT")
	if txt.SetJustifyV then txt:SetJustifyV("TOP") end
	if txt.SetWordWrap then pcall(txt.SetWordWrap, txt, true) end
	txt:SetTextColor(1.0, 0.96, 0.82)
	txt:Hide()
	f:Hide()
	return f, bg, sp, txt
end

local function buildUI()
	if E.frame then return true end
	E.data = ensureData()
	if not E.data then return false end
	local d = E.data

	E.frame = CreateFrame("Frame", "FlightpathTouhouPlayFrame", UIParent)
	E.frame:SetFrameStrata("DIALOG")
	E.frame:SetToplevel(true)
	E.frame:SetClampedToScreen(true)
	E.frame:SetSize(FRAME_W, FRAME_H)
	E.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	E.frame:EnableMouse(true)
	local frameLevel = E.frame:GetFrameLevel()
	-- Fullscreen backdrop (hidden in windowed mode): the outer frame fills
	-- UIParent and this dark texture sits behind the screen-filling content
	-- root in fullscreen.
	SU.layout.frameBg = E.frame:CreateTexture(nil, "BACKGROUND")
	SU.layout.frameBg:SetAllPoints(E.frame)
	SU.layout.frameBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	SU.layout.frameBg:Hide()
	-- Logical content root. Windowed mode is the original fixed 656x576 frame
	-- (scale 1 inside the scaled outer frame). Fullscreen mode fills UIParent
	-- at scale 1 and independently lays out the playfield view, side HUD,
	-- header/footer chrome and card/panel overlay in screen space.
	local win = CreateFrame("Frame", nil, E.frame)
	SU.layout.window = win
	win:SetPoint("TOPLEFT", E.frame, "TOPLEFT", 0, 0)
	win:SetSize(FRAME_W, FRAME_H)
	Play.RefreshLayoutScale()

	local bg = win:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(win)
	bg:SetColorTexture(0.052, 0.055, 0.074, 0.975)
	-- Header chrome frame (top bar across the window/fullscreen width).
	local headerBar = CreateFrame("Frame", nil, win)
	SU.layout.header = headerBar
	headerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
	headerBar:SetSize(FRAME_W, 34)
	headerBar:SetFrameLevel(frameLevel + 22)
	local header = headerBar:CreateTexture(nil, "BORDER")
	SU.layout.headerBg = header
	header:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	header:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 0, 0)
	header:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", 0, 0)
	header:SetHeight(34)
	local accent = headerBar:CreateTexture(nil, "BORDER")
	SU.layout.headerAccent = accent
	accent:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
	accent:SetPoint("TOPLEFT", headerBar, "TOPLEFT", 0, 0)
	accent:SetPoint("TOPRIGHT", headerBar, "TOPRIGHT", 0, 0)
	accent:SetHeight(3)
	local sid, shortName = stageInfo()
	SU.headerTitleFull = "STAGE " .. sid .. "  -  " .. string.upper(shortName)
	E.headerTitle = label(headerBar, "GameFontNormalLarge", "TOPLEFT", 12, -10,
		SU.headerTitleFull, COLORS.text)
	E.headerBadge = label(headerBar, "GameFontNormal", "TOPRIGHT", -12, -11, "PLAYABLE PREVIEW  -  v" .. T.VERSION, COLORS.dim)

	E.view = CreateFrame("Frame", nil, win)
	E.view:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
	E.view:SetSize(VIEW_W, VIEW_H)
	E.view:SetFrameLevel(frameLevel + 2)
	local viewBg = E.view:CreateTexture(nil, "BACKGROUND")
	viewBg:SetAllPoints(E.view)
	viewBg:SetColorTexture(0.015, 0.016, 0.025, 1)

	local base = E.view:GetFrameLevel()
	local function layer(level)
		local f = CreateFrame("Frame", nil, E.view)
		f:SetAllPoints(E.view)
		f:SetFrameLevel(base + level)
		return f
	end
	E.bgLayer = layer(1)
	E.entityLayer = layer(2)
	E.fxLayer = layer(3)
	E.bulletLayer = layer(4)
	E.maskLayer = layer(5)
	E.uiLayer = layer(6)
	-- Declaration text layer above all playfield sprites/portrait VMs (uiLayer)
	-- and below the dialogue layer: spellcard/bomb front.anm bars and name
	-- text draw here so bars/names are never hidden behind portraits.
	E.textLayer = layer(8)
	-- Dialogue layer above the declaration text layer: the dialogue box and
	-- atlas text lines draw here so dialogue text stays readable over the
	-- character/dialogue portrait VMs and declaration banners.
	E.dialogueLayer = layer(9)
	-- HUD/info column frame (separate from the playfield view so fullscreen
	-- can place it beside or over the playfield at a responsive scale).
	local hudCol = CreateFrame("Frame", nil, win)
	SU.layout.hud = hudCol
	hudCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
	hudCol:SetSize(208, 480)
	hudCol:SetFrameLevel(base + 7)
	hudCol:EnableMouse(true)
	SU.layout.hudBg = hudCol:CreateTexture(nil, "BACKGROUND")
	SU.layout.hudBg:SetAllPoints(hudCol)
	SU.layout.hudBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	-- Left character panel frame (fullscreen centered-playfield layout): shows
	-- the selected character portrait/name/shot/difficulty/bomb in the left
	-- side region (or a compact overlay card on narrow screens). Hidden in
	-- windowed mode, where the original layout is unchanged.
	local charCol = CreateFrame("Frame", nil, win)
	SU.layout.char = charCol
	charCol:SetPoint("TOPLEFT", win, "TOPLEFT", 8 + HUD_X, -34)
	charCol:SetSize(208, 480)
	charCol:SetFrameLevel(base + 7)
	charCol:EnableMouse(true)
	SU.layout.charBg = charCol:CreateTexture(nil, "BACKGROUND")
	SU.layout.charBg:SetAllPoints(charCol)
	SU.layout.charBg:SetColorTexture(0.015, 0.016, 0.025, 1)
	-- Card/panel overlay frame: independent of the playfield scale so menu
	-- cards and submenu panels always fit the screen in fullscreen, while
	-- windowed mode keeps the exact original 640x480 placement in the view.
	E.overlay = CreateFrame("Frame", nil, win)
	E.overlay:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -34)
	E.overlay:SetSize(VIEW_W, VIEW_H)
	E.overlay:SetFrameLevel(base + 12)
	E.overlay:EnableMouse(true)
	layers.bg, layers.entity, layers.bullet = E.bgLayer, E.entityLayer, E.bulletLayer
	layers.fx, layers.mask, layers.ui = E.fxLayer, E.maskLayer, E.uiLayer
	layers.text = E.textLayer
	layers.dlg = E.dialogueLayer
	-- Playfield mouse surface: exactly the 384x448 playfield rect inside the
	-- scaled view. Below HUD/char/overlay/chrome and submenu panels (which
	-- swallow their own clicks) but above the playfield texture layers.
	SU.mouseZone = CreateFrame("Frame", nil, E.view)
	SU.mouseZone:SetPoint("TOPLEFT", E.view, "TOPLEFT", PF_X, -PF_Y)
	SU.mouseZone:SetSize(PF_W, PF_H)
	SU.mouseZone:SetFrameLevel(base + 6)
	SU.mouseZone:EnableMouse(true)
	SU.mouseZone:SetScript("OnMouseDown", function(_, button) SU.playfieldMouseDown(button) end)
	SU.mouseZone:SetScript("OnMouseUp", function(_, button) SU.playfieldMouseUp(button) end)
	SU.mouseZone:SetScript("OnLeave", function() SU.releaseMouseInput() end)
	SU.mouseZone:SetScript("OnHide", function() SU.releaseMouseInput() end)

	-- Playfield background: dark view fill on BACKGROUND plus a fallback tile
	-- when the pack has no decoded ANM/STD data.
	E.bgFill = E.bgLayer:CreateTexture(nil, "BACKGROUND")
	E.bgFill:SetColorTexture(0.015, 0.016, 0.025, 1)
	E.bgFill:SetSize(VIEW_W, VIEW_H)
	E.bgFill:SetPoint("TOPLEFT", E.bgLayer, "TOPLEFT", 0, 0)
	E.bgFill._fog = -1
	E.bombDark = E.fxLayer:CreateTexture(nil, "BACKGROUND")
	E.bombDark:SetColorTexture(0, 0, 0, 1)
	E.bombDark:SetPoint("TOPLEFT", E.fxLayer, "TOPLEFT", PF_X, -PF_Y)
	E.bombDark:SetSize(PF_W, PF_H)
	E.bombDark:Hide()
	local stageBg = E.bgLayer:CreateTexture(nil, "ARTWORK")
	stageBg:SetTexture(T.ADDON_PATH .. "tex\\backdrop.tga")
	stageBg:SetTexCoord(0, 1, 0, 1)
	stageBg:SetSize(PF_W, PF_H)
	stageBg:SetPoint("TOPLEFT", E.bgLayer, "TOPLEFT", PF_X, -PF_Y)
	stageBg:SetVertexColor(0.72, 0.78, 0.98, 1)
	if E.stageData and E.stageData.anmFiles then stageBg:Hide() else stageBg:Show() end

	-- Mask around the playfield so sprites crossing the edge do not bleed onto
	-- the header or HUD panel (WoW frames do not clip child textures).
	local function maskTex(x, y, w, h)
		local t = E.maskLayer:CreateTexture(nil, "BACKGROUND")
		t:SetColorTexture(0.015, 0.016, 0.025, 1)
		t:SetPoint("TOPLEFT", E.maskLayer, "TOPLEFT", x, -y)
		t:SetSize(w, h)
		return t
	end
	maskTex(0, 0, VIEW_W, PF_Y)
	maskTex(0, PF_Y + PF_H, VIEW_W, VIEW_H - PF_Y - PF_H)
	maskTex(0, PF_Y, PF_X, PF_H)
	maskTex(PF_X + PF_W, PF_Y, VIEW_W - PF_X - PF_W, PF_H)

	-- HUD text in the separate info/HUD column frame (logical x=0 maps to the
	-- same screen position as the old view x=HUD_X in windowed mode).
	hud.title = label(hudCol, "GameFontNormalLarge", "TOPLEFT", 0, -24, "STAGE " .. sid, COLORS.gold)
	hud.sub = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -50, difficultyName(sid) .. "  -  " .. shotName(), COLORS.dim)
	hud.scoreCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -86, "SCORE", COLORS.dim)
	hud.score = label(hudCol, "GameFontHighlightLarge", "TOPLEFT", 0, -102, "0", COLORS.text)
	hud.high = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -124, "High 1,000,000", COLORS.dim)
	hud.lives = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -142, "Lives 3   Bombs 3", COLORS.text)
	hud.power = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -164, "Power 0 / 128", COLORS.text)
	hud.graze = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -186, "Graze 0   Items 0", COLORS.text)
	hud.continues = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -204, "", COLORS.gold)
	hud.boss = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -224, "", COLORS.gold)
	hud.spell = label(hudCol, "GameFontNormal", "TOPLEFT", 0, -246, "", COLORS.text)
	hud.hint1 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -330, "Arrows / WASD  move", COLORS.dim)
	hud.hint2 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -348, "Z  shoot    X  bomb", COLORS.dim)
	hud.hint3 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -366, "Shift  focus", COLORS.dim)
	hud.hint4 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -384, "Esc / P  pause", COLORS.dim)
	hud.hintMouse = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -402, "LMB  shoot    RMB  bomb", COLORS.dim)
	-- Fullscreen side-panel extras (hidden in windowed/overlay layouts).
	hud.controlsCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -136, "CONTROLS", COLORS.gold)
	hud.statusCaption = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -210, "STATUS", COLORS.gold)
	hud.hint5 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -278, "Z / Enter  dialogue", COLORS.dim)
	hud.hint6 = label(hudCol, "GameFontNormalSmall", "TOPLEFT", 0, -306, "Footer  panels", COLORS.dim)
	hud.controlsCaption:Hide(); hud.statusCaption:Hide(); hud.hint5:Hide(); hud.hint6:Hide()
	SU.hudDecor = {
		rule = hudCol:CreateTexture(nil, "BORDER"),
		divider = hudCol:CreateTexture(nil, "BORDER"),
	}
	SU.hudDecor.rule:SetColorTexture(0.24, 0.27, 0.36, 0.85)
	SU.hudDecor.divider:SetColorTexture(0.24, 0.27, 0.36, 0.85)
	SU.hudDecor.rule:Hide(); SU.hudDecor.divider:Hide()

	-- Left character card widgets (portrait from the shared character face
	-- sheet + identity labels). Positioned by SU.applyCharLayout and made
	-- visible only while the fullscreen playfield HUD is shown.
	local charUI = {
		caption = label(charCol, "GameFontNormalSmall", "TOP", 0, -12, "CHARACTER", COLORS.gold),
		name = label(charCol, "GameFontHighlightLarge", "TOP", 0, -40, "REIMU", COLORS.gold),
		fullName = label(charCol, "GameFontNormalSmall", "TOP", 0, -66, "Reimu Hakurei", COLORS.dim),
		shot = label(charCol, "GameFontNormal", "TOP", 0, -88, "ReimuA", COLORS.text),
		shotDesc = label(charCol, "GameFontNormalSmall", "TOP", 0, -106, "Homing Amulets", COLORS.text),
		diff = label(charCol, "GameFontNormalSmall", "TOP", 0, -124, "Normal difficulty", COLORS.dim),
		bomb = label(charCol, "GameFontNormalSmall", "TOP", 0, -140, "BOMB  -  Fantasy Seal", COLORS.dim),
		portraitBg = charCol:CreateTexture(nil, "BACKGROUND"),
		portrait = charCol:CreateTexture(nil, "ARTWORK"),
	}
	charUI.portraitBg:SetColorTexture(0.055, 0.062, 0.088, 0.95)
	charUI.portrait:SetTexCoord(0, 0, 0, 1, 1, 0, 1, 1)
	charUI.portrait:SetVertexColor(1, 1, 1, 1)
	SU.charUI = charUI

	-- Boss health bar across the top of the playfield.
	E.bossTrack = E.uiLayer:CreateTexture(nil, "ARTWORK")
	E.bossTrack:SetColorTexture(0.06, 0.06, 0.09, 0.85)
	E.bossTrack:SetPoint("TOPLEFT", E.uiLayer, "TOPLEFT", PF_X + 36, -(PF_Y + 8))
	E.bossTrack:SetSize(PF_W - 72, 6)
	E.bossTrack:Hide()
	E.bossFill = E.uiLayer:CreateTexture(nil, "OVERLAY")
	E.bossFill:SetColorTexture(0.95, 0.35, 0.40, 1)
	E.bossFill:SetPoint("TOPLEFT", E.uiLayer, "TOPLEFT", PF_X + 36, -(PF_Y + 8))
	E.bossFill:SetSize(1, 6)
	E.bossFill:Hide()

	-- Red hitbox dot above the playfield art.
	E.hitboxDot = E.uiLayer:CreateTexture(nil, "OVERLAY")
	E.hitboxDot:SetColorTexture(1.0, 0.25, 0.28, 0.95)
	E.hitboxDot:SetSize(4, 4)
	E.hitboxDot:Hide()

	-- Dialogue box in the source 640x480 coordinates: x=80..368, y=384..432
	-- (GuiImpl::DrawDialogue; the height animates in over the first 60 ticks).
	-- Lives on the dedicated dialogue layer above uiLayer portraits so the box
	-- and text lines stay above portrait VMs; layout refresh rebases it in the
	-- compact fullscreen overlay layout.
	E.dialogueBox = E.dialogueLayer:CreateTexture(nil, "BACKGROUND")
	E.dialogueBox:SetColorTexture(0.02, 0.02, 0.04, 0.80)
	E.dialogueBox:SetPoint("TOPLEFT", E.dialogueLayer, "TOPLEFT", 80, -384)
	E.dialogueBox:SetSize(288, 48)
	E.dialogueBox:Hide()
	E.dialogueText = E.dialogueLayer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	E.dialogueText:SetPoint("CENTER", E.dialogueBox, "CENTER", 0, 0)
	E.dialogueText:SetText("DIALOGUE  -  press Z or Enter to continue")
	E.dialogueText:SetTextColor(1.0, 0.92, 0.70)
	E.dialogueText:Hide()

	-- Localized subtitle overlay (presentation only): a near-opaque dark
	-- backing rect + speaker/body FontStrings on a frame above all playfield
	-- text layers (frame level base+10, above dialogueLayer base+9 and the
	-- declaration text layer base+8) so English/other-locale text covers the
	-- Japanese atlas lines after the configured subtitle delay. Updated only
	-- when the block/layout/locale/visibility changes (no per-frame churn).
	E.subtitleFrame = CreateFrame("Frame", nil, E.view)
	E.subtitleFrame:SetPoint("TOPLEFT", E.view, "TOPLEFT", 0, 0)
	E.subtitleFrame:SetSize(VIEW_W, VIEW_H)
	E.subtitleFrame:SetFrameLevel(base + 10)
	if E.subtitleFrame.EnableMouse then E.subtitleFrame:EnableMouse(false) end
	E.subtitleBg = E.subtitleFrame:CreateTexture(nil, "BACKGROUND")
	E.subtitleBg:SetColorTexture(0.02, 0.02, 0.04, 0.98)
	E.subtitleBg:Hide()
	E.subtitleSpeaker = E.subtitleFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	E.subtitleSpeaker:SetJustifyH("LEFT")
	if E.subtitleSpeaker.SetWordWrap then pcall(E.subtitleSpeaker.SetWordWrap, E.subtitleSpeaker, false) end
	E.subtitleSpeaker:SetTextColor(1.0, 0.86, 0.48)
	E.subtitleSpeaker:Hide()
	E.subtitleText = E.subtitleFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	E.subtitleText:SetJustifyH("LEFT")
	if E.subtitleText.SetJustifyV then E.subtitleText:SetJustifyV("TOP") end
	if E.subtitleText.SetWordWrap then pcall(E.subtitleText.SetWordWrap, E.subtitleText, true) end
	E.subtitleText:SetTextColor(1.0, 0.96, 0.82)
	E.subtitleText:Hide()
	E.subtitleFrame:Hide()
	SU.subtitleFrame = E.subtitleFrame
	SU.subtitleBg = E.subtitleBg
	SU.subtitleSpeaker = E.subtitleSpeaker
	SU.subtitleText = E.subtitleText

	-- Declaration (enemy spellcard / player bomb name) translation overlays.
	E.spellSubFrame, E.spellSubBg, E.spellSubSpeaker, E.spellSubText =
		createNameOverlayFrame(E, base)
	E.bombSubFrame, E.bombSubBg, E.bombSubSpeaker, E.bombSubText =
		createNameOverlayFrame(E, base)
	SU.spellSubFrame, SU.spellSubBg = E.spellSubFrame, E.spellSubBg
	SU.spellSubSpeaker, SU.spellSubText = E.spellSubSpeaker, E.spellSubText
	SU.bombSubFrame, SU.bombSubBg = E.bombSubFrame, E.bombSubBg
	SU.bombSubSpeaker, SU.bombSubText = E.bombSubSpeaker, E.bombSubText

	-- Card overlay (menu, pause, game over, stage clear): opaque solid panel
	-- above the playfield/HUD so gameplay text never shows through the card.
	SU.overlayBackdrop = E.overlay:CreateTexture(nil, "BACKGROUND")
	SU.overlayBackdrop:SetAllPoints(E.overlay)
	SU.overlayBackdrop:SetColorTexture(0.015, 0.018, 0.030, SU.OVERLAY_LAYOUT.overlayBgAlpha)
	buildOverlayWidgets(E.overlay)
	SU.buildSettingsWidgets(E.overlay)
	SU.buildReplayWidgets(E.overlay)
	SU.buildReplayExportWidgets(E.overlay)
	SU.buildSlotWidgets(E.overlay)
	SU.buildMusicWidgets(E.overlay)
	SU.buildEndingWidgets(E.overlay)
	SU.buildBoardWidgets(E.overlay)
	if T.Leaderboard then
		T.Leaderboard.OnChanged = function()
			if SU.boardUI.panel and SU.boardUI.panel:IsShown() then SU.refreshBoardPanel() end
		end
	end

	-- Footer chrome frame (bottom bar; logical 656x62 matches the original
	-- windowed footer region win y=514..576).
	local footerBar = CreateFrame("Frame", nil, win)
	SU.layout.footer = footerBar
	footerBar:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -514)
	footerBar:SetSize(FRAME_W, 62)
	footerBar:SetFrameLevel(E.view:GetFrameLevel() + 20)
	SU.layout.footerBg = footerBar:CreateTexture(nil, "BACKGROUND")
	SU.layout.footerBg:SetAllPoints(footerBar)
	SU.layout.footerBg:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	SU.layout.footerBg:Hide()
	E.statusText = label(footerBar, "GameFontNormal", "TOPLEFT", 9, -5, "Ready.", COLORS.text)
	E.pauseBtn = makeButton(footerBar, "Pause", 70, 28, "primary", function()
		if E.phase == "playing" then
			Play.Pause("paused")
		elseif E.phase == "paused" then
			Play.Resume()
		end
	end)
	E.pauseBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 8, -26)
	E.restartBtn = makeButton(footerBar, "Restart", 76, 28, "secondary", function()
		if E.phase ~= "menu" and E.phase ~= "hidden" then Play.Restart() end
	end)
	E.restartBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 80, -26)
	E.closeBtn = makeButton(footerBar, "Close", 62, 28, "secondary", function()
		Play.Close()
	end)
	E.closeBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 158, -26)
	SU.slotUI.footerBtn = makeButton(footerBar, "Slots", 62, 28, "secondary", function()
		if Play.IsSaveSlotsOpen() then Play.CloseSaveSlots() else Play.OpenSaveSlots() end
	end)
	SU.slotUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 222, -26)
	settingsUI.footerBtn = makeButton(footerBar, "Settings", 76, 28, "secondary", function()
		if Play.IsSettingsOpen() then Play.CloseSettings() else Play.OpenSettings() end
	end)
	settingsUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 286, -26)
	replayUI.footerBtn = makeButton(footerBar, "Replays", 72, 28, "secondary", function()
		if Play.IsReplaysOpen() then Play.CloseReplays() else Play.OpenReplays() end
	end)
	replayUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 364, -26)
	SU.musicUI.footerBtn = makeButton(footerBar, "Music", 64, 28, "secondary", function()
		if Play.IsMusicRoomOpen() then Play.CloseMusicRoom() else Play.OpenMusicRoom() end
	end)
	SU.musicUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 438, -26)
	SU.endingUI.footerBtn = makeButton(footerBar, "Ending", 64, 28, "secondary", function()
		if Play.IsEndingOpen() then Play.CloseEnding() else Play.OpenEnding() end
	end)
	SU.endingUI.footerBtn:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 504, -26)
	SU.boardUI.buttons.footer = makeButton(footerBar, "Board", 56, 28, "secondary", function()
		if Play.IsLeaderboardOpen() then Play.CloseLeaderboard() else Play.OpenLeaderboard() end
	end)
	SU.boardUI.buttons.footer:SetPoint("TOPLEFT", footerBar, "TOPLEFT", 572, -26)
	-- Optional FPS readout (hidden until enabled). Windowed position matches
	-- the original above-footer right edge; fullscreen reparents it into the
	-- right side panel / compact chrome card in applyChromeLayout.
	SU.fps.label = label(footerBar, "GameFontNormalSmall", "TOPRIGHT", -12, 8, "", COLORS.dim)
	SU.fps.label:Hide()
	-- Fullscreen chrome container: hosts the header/footer content relocated
	-- into the right stats side panel (or the compact top-right card on narrow
	-- screens). Hidden in windowed mode, where headerBar/footerBar keep the
	-- original widgets.
	local chromeFrame = CreateFrame("Frame", nil, win)
	SU.layout.chrome = chromeFrame
	chromeFrame:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
	chromeFrame:SetSize(208, 164)
	chromeFrame:SetFrameLevel(frameLevel + 15)
	chromeFrame:EnableMouse(true)
	SU.layout.chromeBg = chromeFrame:CreateTexture(nil, "BACKGROUND")
	SU.layout.chromeBg:SetAllPoints(chromeFrame)
	SU.layout.chromeBg:SetColorTexture(0.015, 0.016, 0.025, 0.78)
	SU.layout.chromeBg:Hide()
	chromeFrame:Hide()
	SU.chrome.title = E.headerTitle
	SU.chrome.badge = E.headerBadge
	SU.chrome.status = E.statusText
	SU.chrome.fps = SU.fps.label
	SU.chrome.buttons = {
		pause = E.pauseBtn, restart = E.restartBtn, close = E.closeBtn,
		slots = SU.slotUI.footerBtn, settings = settingsUI.footerBtn,
		replays = replayUI.footerBtn, music = SU.musicUI.footerBtn,
		ending = SU.endingUI.footerBtn, board = SU.boardUI.buttons.footer,
	}
	SU.fps.ticker = CreateFrame("Frame")
	SU.fps.ticker:SetScript("OnUpdate", function(_, elapsed) SU.fpsTick(elapsed) end)
	SU.fps.ticker:Hide()
	SU.buildChatToast(win, base)

	-- Texture pools are created lazily per layer/sheet by getPool().
	E.pools = {}
	Play.RefreshLayoutScale()

	E.frame:SetScript("OnUpdate", function(_, elapsed) Play.OnUpdate(elapsed) end)
	E.frame:SetScript("OnKeyDown", function(_, key) Play.OnKeyDown(key) end)
	E.frame:SetScript("OnKeyUp", function(_, key) Play.OnKeyUp(key) end)
	E.frame:SetScript("OnEvent", function(_, event, ...)
		if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
			Play.RefreshLayoutScale()
		elseif event == "GAME_PAD_ACTIVE_CHANGED" or event == "GAME_PAD_CONNECTED"
			or event == "GAME_PAD_DISCONNECTED" or event == "GAME_PAD_CONFIGS_CHANGED"
			or event == "GAME_PAD_POWER_CHANGED" then
			if Play.OnGamepadEvent then Play.OnGamepadEvent(event, ...) end
		elseif SU.CHAT_EVENT_STYLES[event] then
			SU.onChatEvent(event, ...)
		end
	end)
	if E.frame.RegisterEvent then
		pcall(E.frame.RegisterEvent, E.frame, "UI_SCALE_CHANGED")
		pcall(E.frame.RegisterEvent, E.frame, "DISPLAY_SIZE_CHANGED")
		for i = 1, #SU.CHAT_EVENTS do
			pcall(E.frame.RegisterEvent, E.frame, SU.CHAT_EVENTS[i])
		end
		for _, ge in ipairs({ "GAME_PAD_ACTIVE_CHANGED", "GAME_PAD_CONNECTED", "GAME_PAD_DISCONNECTED", "GAME_PAD_CONFIGS_CHANGED", "GAME_PAD_POWER_CHANGED" }) do
			pcall(E.frame.RegisterEvent, E.frame, ge)
		end
	end
	E.frame:SetScript("OnShow", function()
		if T.Settings and T.Settings.LowGraphicsWindowShown then
			T.Settings.LowGraphicsWindowShown()
		elseif T.Settings and T.Settings.SyncLowGraphics then
			T.Settings.SyncLowGraphics(true)
		end
		if SU.syncChatToast then SU.syncChatToast() end
	end)
	E.frame:SetScript("OnHide", function()
		Play.StopCapture()
		stopMusicNow()
		if E.phase ~= "hidden" then E.phase = "hidden" end
		if SU.resetChatToast then SU.resetChatToast() end
		-- Debounce transient hide/show pairs (stage/menu/fullscreen
		-- transitions); only a sustained hide restores graphics CVars.
		if T.Settings and T.Settings.LowGraphicsWindowHidden then
			T.Settings.LowGraphicsWindowHidden()
		elseif T.Settings and T.Settings.SyncLowGraphics then
			T.Settings.SyncLowGraphics(false)
		end
	end)
	-- Closed-window GC ticker: a tiny root frame shown only while the play
	-- window is hidden with a pending delayed GC (hidden after GC runs or when
	-- the play window reopens).
	SU.gcFrame = CreateFrame("Frame")
	SU.gcFrame:SetScript("OnUpdate", function(_, elapsed) SU.gcTick(elapsed) end)
	SU.gcFrame:Hide()
	SU.refreshKeyHints()
	SU.refreshSettingsLabels()
	SU.refreshCharPanel()
	SU.syncFps()
	return true
end
local function refreshStageLabels()
	if not E.frame then return end
	local sid, shortName = stageInfo()
	if E.headerTitle then
		SU.headerTitleFull = "STAGE " .. sid .. "  -  " .. string.upper(shortName)
		if SU.updateHeaderTitle then SU.updateHeaderTitle() else setText(E.headerTitle, SU.headerTitleFull) end
	end
	if hud.title then setText(hud.title, "STAGE " .. sid) end
	if hud.sub then setText(hud.sub, SU.hudTag(sid)) end
	SU.updateHudContinues()
	refreshStageChoice()
	refreshSetupChoice()
	SU.updateHudHigh()
	if SU.refreshCharPanel then SU.refreshCharPanel() end
end
------------------------------------------------------------------------ music room API
function Play.StartMusicRoomTrack()
	local ui = SU.musicUI
	local tracks = ui.tracks
	if not tracks or #tracks == 0 then tracks = SU.musicTracks() end
	local index = SU.musicTrackIndex(#tracks)
	local track = tracks[index]
	if not track then
		ui.playing, ui.currentPath = false, nil
		updateMusic()
		SU.refreshMusicRoom()
		return false
	end
	if not SU.musicEnabled() then
		ui.playing, ui.currentPath = false, nil
		updateMusic()
		SU.refreshMusicRoom()
		return false
	end
	ui.currentPath = track.path
	ui.playing = true
	updateMusic()
	SU.refreshMusicRoom()
	SU.refreshFooterSafe()
	return true
end

function Play.StopMusicRoom()
	local ui = SU.musicUI
	ui.playing, ui.currentPath = false, nil
	updateMusic()
	if ui.panel and ui.panel:IsShown() then SU.refreshMusicRoom() end
	SU.refreshFooterSafe()
	return true
end

function Play.ToggleMusicRoomPlayback()
	if SU.musicUI.playing then return Play.StopMusicRoom() end
	return Play.StartMusicRoomTrack()
end

function Play.OpenMusicRoom(index)
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	local ui = SU.musicUI
	if not ui.panel then return false end
	local tracks = SU.musicTracks()
	local count = #tracks
	if count <= 0 then return false end
	if index ~= nil then
		index = tonumber(index)
		if not index or index ~= floor(index) or index < 1 or index > count then return false end
		ui.index = index
		if T.Settings and T.Settings.SetMusicRoomIndex then T.Settings.SetMusicRoomIndex(index) else persistSelection("musicRoom", index) end
	else
		ui.index = SU.musicTrackIndex(count)
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	ui.playing, ui.currentPath = false, nil
	ui.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshMusicRoom()
	if SU.musicEnabled() then
		Play.StartMusicRoomTrack()
	else
		updateMusic()
		SU.refreshMusicRoom()
	end
	SU.refreshFooterSafe()
	return true
end

function Play.CloseMusicRoom()
	local ui = SU.musicUI
	if ui.panel then ui.panel:Hide() end
	ui.playing, ui.currentPath = false, nil
	updateMusic()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsMusicRoomOpen()
	return SU.musicUI.panel ~= nil and SU.musicUI.panel:IsShown()
end

function Play.RefreshMusicRoom()
	if Play.IsMusicRoomOpen() then SU.refreshMusicRoom() end
end

function Play.GetMusicRoomTracks()
	return SU.musicTracks()
end

function Play.DescribeMusicTrack(index)
	local tracks = SU.musicTracks()
	local track = T.MusicRoom and T.MusicRoom.FindTrack and T.MusicRoom.FindTrack(tracks, index) or nil
	if not track then return nil end
	return track.label or track.title
end

------------------------------------------------------------------------ endings API
function Play.OpenEnding(kind)
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	if not (T.Ending and T.Ending.Pages) then return false end
	local normalized = nil
	if kind ~= nil then
		normalized = T.Ending.NormalizeKind(kind)
		if not normalized then return false end
	end
	local sid = (E.stageData and E.stageData.id) or E.activeStageId or 1
	if not normalized then
		if sid >= 7 then
			normalized = "extra"
		elseif sid == 6 then
			normalized = "stage6"
		elseif T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("extra") then
			normalized = "extra"
		else
			normalized = "stage6"
		end
	end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	if SU.musicUI.playing then
		SU.musicUI.playing, SU.musicUI.currentPath = false, nil
		updateMusic()
	end
	local d = E.data or ensureData()
	local function stageShortNameFor(id)
		if d and type(d.stages) == "table" and d.stages[id] and d.stages[id].std then
			local raw = tostring(d.stages[id].std.stageName or ("Stage " .. tostring(id)))
			return T.StageDisplayName and T.StageDisplayName(id, raw) or raw
		end
		return "Stage " .. tostring(id)
	end
	local opts = {
		characterName = E.activeCharacter == 1 and "Marisa" or "Reimu",
		shotName = shotName(),
		difficulty = normalized == "extra" and "Extra" or difficultyName(sid),
		score = formatScore(E.sim and E.sim.score or 0),
		stage6Name = stageShortNameFor(6),
		stage7Name = stageShortNameFor(7),
	}
	local endingData = T.Ending.Pages(normalized, opts)
	if not endingData then return false end
	local ui = SU.endingUI
	if not ui.panel then return false end
	ui.kind = normalized
	ui.data = endingData
	ui.page = 1
	ui.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshEndingPanel()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseEnding()
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.IsEndingOpen()
	return SU.endingUI.panel ~= nil and SU.endingUI.panel:IsShown()
end

function Play.RefreshEnding()
	if Play.IsEndingOpen() then SU.refreshEndingPanel() end
end

function Play.NextEndingPage()
	local ui = SU.endingUI
	local d = ui.data
	if type(d) ~= "table" or type(d.pages) ~= "table" then return false end
	if ui.page < #d.pages then
		ui.page = ui.page + 1
		SU.refreshEndingPanel()
		return true
	end
	return false
end

function Play.PrevEndingPage()
	local ui = SU.endingUI
	if ui.page > 1 then
		ui.page = ui.page - 1
		SU.refreshEndingPanel()
		return true
	end
	return false
end
local function showCard(title, desc, resumeLabel, showRestart, resumeEnabled, showContinue)
	local sid = stageInfo()
	local L = SU.OVERLAY_LAYOUT
	E.overlayTitle:SetText(SU.fitText(title, L.titleWidth, "GameFontNormalLarge"))
	E.overlayDesc:SetText(desc)
	SU.setHudVisible(false)
	E.cardResume:SetLabel(resumeLabel)
	E.cardRestart:SetLabel("Restart Stage " .. sid)
	E.cardResume:SetEnabled(resumeEnabled ~= false)
	E.cardRestart:SetEnabled(true)
	SU.setMainCardState("restart", E.cardRestart, showRestart and true or false)
	if showContinue then
		E.cardContinue:SetLabel("Resume Run")
	end
	SU.setMainCardState("continue", E.cardContinue, showContinue and true or false)
	SU.setMainCardState("continueRun", SU.continueRunBtn, false)
	SU.setMainCardState("endingCard", SU.endingUI.cardBtn, false)
	SU.endingUI.availableKind = nil
	SU.endingUI.availableRoute = nil
	if SU.menuBadge and E.phase == "menu" then
		if sid >= 7 then
			SU.menuBadge:SetText("EXTRA START  -  STAGE 7")
		elseif SU.campaignMenuActive() then
			SU.menuBadge:SetText("CAMPAIGN  -  STAGES 1-6")
		else
			SU.menuBadge:SetText("STAGE SELECT")
		end
	end
	SU.setMainCardState("menuHeader", SU.menuHeader, E.phase == "menu")
	SU.setMainCardState("menuBadge", SU.menuBadge, E.phase == "menu")
	SU.setMainCardState("title", E.overlayTitle, true)
	SU.setMainCardState("desc", E.overlayDesc, true)
	SU.setMainCardState("resume", E.cardResume, true)
	SU.setMainCardState("close", E.cardClose, true)
	SU.setMainCardState("stageLabel", E.stageSelectLabel, true)
	SU.setMainCardState("stagePrev", E.stagePrevBtn, true)
	SU.setMainCardState("stageNext", E.stageNextBtn, true)
	SU.setMainCardState("shotLabel", E.shotSelectLabel, true)
	SU.setMainCardState("shotPrev", E.shotPrevBtn, true)
	SU.setMainCardState("shotNext", E.shotNextBtn, true)
	SU.setMainCardState("diffLabel", E.diffSelectLabel, true)
	SU.setMainCardState("diffPrev", E.diffPrevBtn, true)
	SU.setMainCardState("diffNext", E.diffNextBtn, true)
	SU.setMainCardState("practice", SU.practiceBtn, true)
	SU.setMainCardState("mode", SU.modeBtn, true)
	refreshStageChoice()
	SU.updateHudHigh()
	E.overlay:Show()
	SU.syncMainCardVisibility()
end

local function refreshFooter()
	if not E.pauseBtn then return end
	local canPause = E.phase == "playing" or E.phase == "paused"
	E.pauseBtn:SetEnabled(canPause)
	E.pauseBtn:SetLabel(E.phase == "paused" and "Resume" or "Pause")
	E.restartBtn:SetEnabled(E.sim ~= nil and E.phase ~= "menu")
	E.closeBtn:SetEnabled(true)
	if settingsUI.footerBtn then
		settingsUI.footerBtn:SetLabel("Settings")
		settingsUI.footerBtn:SetEnabled(E.phase ~= "hidden")
	end
	if SU.slotUI.footerBtn then SU.slotUI.footerBtn:SetEnabled(E.phase ~= "hidden") end
	if SU.musicUI.footerBtn then SU.musicUI.footerBtn:SetEnabled(E.phase ~= "hidden") end
	if SU.endingUI.footerBtn then SU.endingUI.footerBtn:SetEnabled(E.phase ~= "hidden") end
	if SU.boardUI.buttons.footer then SU.boardUI.buttons.footer:SetEnabled(E.phase ~= "hidden") end
	-- Footer status cache (0.36.0): refreshFooter runs every rendered frame;
	-- rebuild the concatenated/format string only when its inputs change.
	local fc = SU.footerCache
	local msgActive = E.sim and E.sim.msgActive and true or false
	local replayMode = replayUI.mode
	local saveWarnMarker = T.SaveWarn ~= nil and T.SaveWarn.markerVisible == true
	local needText = fc.phase ~= E.phase or fc.replayMode ~= replayMode or fc.msgActive ~= msgActive
		or fc.saveWarn ~= saveWarnMarker
	if fc.saveWarn ~= saveWarnMarker then
		needText = true
		fc.saveWarn = saveWarnMarker
	end
	local repTicks
	if E.phase == "playing" then
		if replayMode == "play" then
			repTicks = replayUI.record and (replayUI.record.ticks or 0) or 0
			if fc.repTicks ~= repTicks then needText = true; fc.repTicks = repTicks end
		elseif not msgActive then
			local keys = SU.currentKeys()
			if fc.keyShoot ~= keys.shoot or fc.keyBomb ~= keys.bomb or fc.keyFocus ~= keys.focus then
				needText = true
				fc.keyShoot, fc.keyBomb, fc.keyFocus = keys.shoot, keys.bomb, keys.focus
			end
		end
	elseif E.phase == "menu" then
		local sid = stageInfo()
		local practice = SU.practiceMenuActive() and true or false
		local campaign = SU.campaignMenuActive() and true or false
		local hasSave = SU.currentSave() ~= nil
		local sl = SU.stageLoad
		local loading = sl and sl.active == true
		local loadStage = loading and sl.stage or 0
		local loadDone = loading and sl.poolDone or 0
		local loadTotal = loading and sl.poolTotal or 0
		if fc.sid ~= sid or fc.practice ~= practice or fc.campaign ~= campaign or fc.hasSave ~= hasSave
			or fc.loading ~= loading or fc.loadStage ~= loadStage
			or fc.loadDone ~= loadDone or fc.loadTotal ~= loadTotal then
			needText = true
			fc.sid, fc.practice, fc.campaign, fc.hasSave = sid, practice, campaign, hasSave
			fc.loading, fc.loadStage, fc.loadDone, fc.loadTotal = loading, loadStage, loadDone, loadTotal
		end
	elseif E.phase == "gameover" or E.phase == "clear" then
		local sc = E.sim and (E.sim.score or 0) or 0
		local lives = E.sim and E.sim.player and (E.sim.player.lives or 0) or 0
		local bombs = E.sim and E.sim.player and (E.sim.player.bombs or 0) or 0
		local graze = E.sim and (E.sim.graze or 0) or 0
		if fc.score ~= sc or fc.lives ~= lives or fc.bombs ~= bombs or fc.graze ~= graze then
			needText = true
			fc.score, fc.lives, fc.bombs, fc.graze = sc, lives, bombs, graze
		end
	end
	if needText or fc.phase == nil then
		local text
		if E.phase == "playing" then
			if replayMode == "play" then
				text = "Replay playback  -  " .. tostring(repTicks or 0) ..
					" ticks  -  Esc pause"
			elseif msgActive then
				text = "Dialogue  -  press Z or Enter to continue"
			else
				local _, shoot, bomb, focus = SU.keyHelpParts()
				text = "Playing  -  " .. shoot .. " shoot   " .. bomb .. " bomb   " .. focus .. " focus   Esc pause"
			end
		elseif E.phase == "paused" then
			text = (replayMode == "play" and "Replay paused" or "Paused") .. "  -  keyboard released"
		elseif E.phase == "gameover" then
			text = "Game over  -  " .. summaryText()
		elseif E.phase == "clear" then
			if saveState.campaignTransition then
				text = "Campaign stage clear!  -  next stage starting...  -  " .. summaryText()
			else
				text = "Stage clear!  -  " .. summaryText()
			end
		elseif E.phase == "menu" then
			local sid = fc.sid or stageInfo()
			if fc.loading and fc.loadTotal and fc.loadTotal > 0 then
				local pct = floor(((fc.loadDone or 0) * 100) / fc.loadTotal)
				if pct > 100 then pct = 100 end
				text = "Loading Stage " .. tostring(fc.loadStage or sid) .. "...  " .. pct .. "%"
			elseif SU.campaignMenuActive() then
				text = "Stage " .. sid .. " menu (Campaign)" ..
					(SU.practiceMenuActive() and "  -  Practice" or "") .. "  -  click Start Campaign"
			elseif SU.practiceMenuActive() then
				text = "Stage " .. sid .. " menu (Arcade)  -  Practice  -  click Start Stage " .. sid
			else
				text = "Stage " .. sid .. " menu (Arcade)  -  click Start Stage " .. sid
			end
			if not fc.loading and SU.currentSave() then text = text .. " or Resume Run" end
		elseif E.phase == "hidden" then
			text = "Closed"
		end
		if fc.saveWarn and E.phase ~= "hidden" then
			text = tostring(text or "") .. "  -  " .. T.SaveWarn.MARKER_TEXT
		end
		fc.phase = E.phase
		fc.replayMode = replayMode
		fc.msgActive = msgActive
		setText(E.statusText, text or "")
		SU.perf.footerFormats = SU.perf.footerFormats + 1
	else
		SU.perf.footerSkips = SU.perf.footerSkips + 1
	end
	SU.syncFps()
	updateMusic()
end

SU.refreshFooterSafe = function()
	if E.frame and E.phase ~= "hidden" then refreshFooter() end
end
------------------------------------------------------------------------ settings panel API
function Play.IsSettingsOpen()
	return settingsUI.panel ~= nil and settingsUI.panel:IsShown()
end

function Play.RefreshSettings()
	Play.RefreshLayoutScale()
	SU.refreshSettingsLabels()
	SU.syncFps()
	if SU.syncChatToast then SU.syncChatToast() end
	if T.Settings and T.Settings.SyncLowGraphics then
		T.Settings.SyncLowGraphics(E.frame ~= nil and E.frame:IsShown() and E.phase ~= "hidden")
	end
	SU.refreshFooterSafe()
end

function Play.RefreshMenu()
	if not E.frame then return end
	refreshStageLabels()
	if E.phase == "menu" and E.overlay and E.overlay:IsShown() then
		local sid, shortName = stageInfo()
		showCard("STAGE " .. sid .. "  -  " .. string.upper(shortName),
			menuDescription(sid, shortName),
			SU.startLabel(sid), false, true, SU.currentSave() ~= nil)
		SU.refreshFooterSafe()
	elseif E.phase == "gameover" and SU.continueRunBtn then
		local canContinue = saveState.practice == true and SU.practiceSetting() == true
			and E.sim and E.sim.practice == true and not SU.isReplayActive()
		SU.setMainCardState("continueRun", SU.continueRunBtn, canContinue)
		refreshSetupChoice()
	else
		refreshSetupChoice()
	end
end

function Play.OpenSettings()
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	if not settingsUI.panel then return false end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	SU.refreshSettingsLabels()
	settingsUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseSettings()
	if settingsUI.panel then settingsUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.ToggleSettings()
	if Play.IsSettingsOpen() then return Play.CloseSettings() end
	return Play.OpenSettings()
end

function Play.IsReplaysOpen()
	return replayUI.panel ~= nil and replayUI.panel:IsShown()
end

function Play.OpenReplays()
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	if not replayUI.panel then return false end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	replayUI.index = 1
	SU.refreshReplayPanel()
	replayUI.panel:Show()
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseReplays()
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if replayUI.panel then replayUI.panel:Hide() end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.RefreshReplays()
	if replayUI.panel and replayUI.panel:IsShown() then SU.refreshReplayPanel() end
end

function Play.ToggleReplays()
	if Play.IsReplaysOpen() then return Play.CloseReplays() end
	return Play.OpenReplays()
end

------------------------------------------------------------------------ leaderboard panel API
function Play.IsLeaderboardOpen()
	return SU.boardUI.panel ~= nil and SU.boardUI.panel:IsShown()
end

function Play.OpenLeaderboard(board, opts)
	opts = opts or {}
	if not buildUI() then return false end
	if E.phase == "hidden" then
		if not Play.Open() then return false end
	end
	if E.phase == "playing" then Play.Pause("paused") end
	local ui = SU.boardUI
	if not ui.panel then return false end
	if board == "guild" or board == "server" then
		ui.board = board
		ui.page = 1
		ui.flash = nil
	end
	if opts.campaign then
		if ui.stage and (ui.stage or 0) ~= 0 then ui.lastStage = ui.stage end
		ui.stage = 0
		if ui.diff == 4 or ui.diff == nil then ui.diff = 1 end
	elseif not ui.stage or ui.stage < 0 or ui.stage > 7 then
		local sid = E.activeStageId or 1
		if sid < 1 or sid > 7 then sid = 1 end
		ui.stage = sid
	end
	if not ui.diff or ui.diff < 0 or ui.diff > 4 then
		ui.diff = ui.stage == 7 and 4 or ui.stage == 0 and 1 or (E.activeDifficulty or 1)
	end
	if ui.stage == 7 then ui.diff = 4 elseif ui.diff == 4 then ui.diff = 1 end
	if settingsUI.panel then settingsUI.panel:Hide() end
	if replayUI.panel then replayUI.panel:Hide() end
	if SU.closeReplayExportDialog then SU.closeReplayExportDialog(true) end
	if SU.slotUI.panel then SU.slotUI.panel:Hide() end
	if SU.musicUI.panel then SU.musicUI.panel:Hide() end
	if SU.endingUI.panel then SU.endingUI.panel:Hide() end
	if SU.boardUI.panel then SU.boardUI.panel:Hide() end
	SU.musicUI.playing, SU.musicUI.currentPath = false, nil
	if ui.board == "server" and T.Leaderboard and T.Leaderboard.ShareEnabled and T.Leaderboard.ShareEnabled()
		and T.Leaderboard.JoinServerChannel then
		T.Leaderboard.JoinServerChannel()
	end
	ui.panel:Show()
	if ui.panel.EnableKeyboard then ui.panel:EnableKeyboard(true) end
	SU.syncMainCardVisibility()
	SU.refreshBoardPanel()
	SU.refreshFooterSafe()
	return true
end

function Play.CloseLeaderboard()
	local ui = SU.boardUI
	if ui.panel then
		if ui.panel.EnableKeyboard then ui.panel:EnableKeyboard(false) end
		ui.panel:Hide()
	end
	SU.syncMainCardVisibility()
	SU.refreshFooterSafe()
	return true
end

function Play.RefreshLeaderboard()
	if Play.IsLeaderboardOpen() then SU.refreshBoardPanel() end
end

function Play.ToggleLeaderboard(board)
	if Play.IsLeaderboardOpen() then return Play.CloseLeaderboard() end
	return Play.OpenLeaderboard(board)
end

function Play.RequestLeaderboardRefresh()
	local ui = SU.boardUI
	local board = ui.board or "guild"
	local ok, err = false, nil
	if T.Leaderboard and T.Leaderboard.RequestSync then
		ok, err = T.Leaderboard.RequestSync(board)
	end
	if ok then
		ui.flash = "Request queued (" .. board .. ")"
	elseif err == "sharing off" then
		ui.flash = "Sharing is off - cached entries only"
	else
		ui.flash = "Request throttled - try again shortly"
	end
	SU.refreshBoardPanel()
	return ok, err
end

function Play.SelectLeaderboardRow(index)
	if not Play.IsLeaderboardOpen() then return false end
	return SU.boardSelectRow(index)
end

function Play.CancelLeaderboardReplayFetch()
	return SU.boardCancelFetch()
end

-- Select a row (default current selection / 1) and watch/fetch its replay.
-- Opens the board panel when hidden; prints/returns the resulting status.
function Play.WatchLeaderboardRow(index)
	local ui = SU.boardUI
	if index ~= nil then
		index = tonumber(index)
		if not index or index ~= floor(index) or index < 1 then return false, "invalid row" end
		if not Play.IsLeaderboardOpen() then
			if not Play.OpenLeaderboard() then return false, "open failed" end
		end
		SU.refreshBoardPanel()
		local n = ui.lastQuery and ui.lastQuery.rows and #ui.lastQuery.rows or 0
		if index > n then
			ui.flash = "No row selected"
			SU.refreshBoardPanel()
			return false, "no row", ui.flash
		end
		ui.selected = index
		SU.refreshBoardPanel()
	elseif not Play.IsLeaderboardOpen() then
		if not Play.OpenLeaderboard() then return false, "open failed" end
	end
	local ok, info = SU.boardWatchSelected()
	return ok, info, ui.flash
end
	return { menuDescription = menuDescription, refreshSetupLabels = refreshSetupLabels, buildUI = buildUI, refreshStageLabels = refreshStageLabels, showCard = showCard, refreshFooter = refreshFooter, label = label, makeButton = makeButton }
end

return M
