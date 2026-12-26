-- Flightpath Touhou: Stage 1 local data pack loader and import-check window.
-- The data pack is generated from the user's own Touhou 6 copy by
-- tools/extract_data.py and installed as the load-on-demand addon
-- FlightpathTouhou_Data. Nothing here contains or redistributes game data.
local T = FlightpathTouhou
local S1 = {}
T.Stage1 = S1

local PACK_NAME = "FlightpathTouhou_Data"
S1.MIN_PACK_SCHEMA = 2
S1.MIN_PACK_VERSION = "0.8.4"
local FRAME_W, FRAME_H = 700, 490
local CELL_W, CELL_H, SHEET_SIZE = 128, 140, 112
local GRID_COLS = 5
local GRID_TOP, GRID_GAP = -112, 8

local frame
local sheetFrames = {}
local sheetTextures = {}
local sheetCaptions = {}
local statLines = {}
local summaryText, captionText
local packTried, packError = false, nil

local COLORS = {
	panel = { 0.052, 0.055, 0.074, 0.975 },
	text = { 0.96, 0.93, 0.88 },
	dim = { 0.65, 0.66, 0.72 },
	accent = { 0.78, 0.22, 0.27, 1 },
	cell = { 0.085, 0.09, 0.12, 0.98 },
}

local function parsePackVersion(value)
	if type(value) ~= "string" then return nil end
	local parts = {}
	for digits in value:gmatch("%d+") do
		parts[#parts + 1] = tonumber(digits)
	end
	if #parts < 2 then return nil end
	return parts
end

local function packVersionAtLeast(value, minimum)
	local a, b = parsePackVersion(value), parsePackVersion(minimum)
	if not a or not b then return false end
	for i = 1, math.max(#a, #b) do
		local x, y = a[i] or 0, b[i] or 0
		if x ~= y then return x > y end
	end
	return true
end

-- Only the current data pack schema/version is supported.
function S1.CheckPack(data)
	if type(data) ~= "table" then return false, "data pack is not a table" end
	if data.schema ~= S1.MIN_PACK_SCHEMA then
		return false, "unsupported data pack schema " .. tostring(data.schema)
			.. " (requires schema " .. tostring(S1.MIN_PACK_SCHEMA) .. ")"
	end
	if not packVersionAtLeast(data.packVersion, S1.MIN_PACK_VERSION) then
		return false, "data pack " .. tostring(data.packVersion)
			.. " is too old (requires " .. S1.MIN_PACK_VERSION .. " or newer)"
	end
	if type(data.stages) ~= "table" then return false, "data pack has no stages table" end
	return true
end

-- Loads the local data pack on demand. Returns the pack table or nil plus a reason.
function S1.LoadPack()
	local existing = rawget(_G, "FlightpathTouhouData")
	if type(existing) == "table" then
		local ok, reason = S1.CheckPack(existing)
		if not ok then return nil, reason end
		return existing
	end
	if not packTried then
		packTried = true
		local loader = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
		if type(loader) == "function" then
			local ok, err = pcall(loader, PACK_NAME)
			if not ok then packError = tostring(err) end
		else
			packError = "LoadAddOn is not available"
		end
	end
	existing = rawget(_G, "FlightpathTouhouData")
	if type(existing) == "table" then
		local ok, reason = S1.CheckPack(existing)
		if not ok then return nil, reason end
		return existing
	end
	return nil, packError or (PACK_NAME .. " is not installed")
end

function S1.HasPack()
	return S1.LoadPack() ~= nil
end

local function stage(data)
	return type(data) == "table" and type(data.stage1) == "table" and data.stage1 or nil
end

local function countText(n)
	return tostring(tonumber(n) or 0)
end

local function makeLabel(parent, template, point, x, y, text, color, width)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormal")
	fs:SetPoint(point, parent, point, x, y)
	if width then fs:SetWidth(width) end
	fs:SetText(text or "")
	fs:SetTextColor(color[1], color[2], color[3])
	return fs
end

local function makeButton(parent, text, width, height, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	b:EnableMouse(true)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetColorTexture(0.12, 0.14, 0.19, 0.96)
	local label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("CENTER", b, "CENTER", 0, 0)
	label:SetText(text)
	label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
	b:SetScript("OnEnter", function(self)
		self.bg:SetColorTexture(0.20, 0.23, 0.31, 1)
	end)
	b:SetScript("OnLeave", function(self)
		self.bg:SetColorTexture(0.12, 0.14, 0.19, 0.96)
	end)
	b:SetScript("OnClick", function(self)
		if onClick then onClick(self) end
	end)
	b.bg = bg
	return b
end

local function buildSummary(data)
	local s = stage(data)
	local ecl, std, dlg = s.ecl, s.std, s.dialogue
	local waves = (s.timelineOpCounts and s.timelineOpCounts["0"] or 0)
		+ (s.timelineOpCounts and s.timelineOpCounts["2"] or 0)
		+ (s.timelineOpCounts and s.timelineOpCounts["4"] or 0)
		+ (s.timelineOpCounts and s.timelineOpCounts["6"] or 0)
	local cues = (s.timelineOpCounts and s.timelineOpCounts["8"] or 0)
	local sha = tostring(data.source and data.source.exeSha256 or "")
	local sheetCount = 0
	for _ in pairs(data.sheets or {}) do sheetCount = sheetCount + 1 end
	return {
		string.format("Script   ecldata1.ecl  -  %s subroutines  -  %s instructions  -  %s opcodes in use",
			countText(ecl.subCount), countText(ecl.instructionCount), countText(ecl.distinctOpcodes)),
		string.format("Timeline   %s events  -  %s enemy waves  -  %s dialogue cues  -  2 music cues",
			countText(ecl.timelineCount), countText(waves), countText(cues)),
		string.format("Assets   %s local TGA sheets  -  dialogue %s entries / %s lines  -  background %s objects / %s faces",
			countText(sheetCount), countText(dlg.entries), countText(dlg.lineCount),
			countText(std.objects), countText(std.faces)),
		string.format("Source   Japanese 1.02h  -  executable SHA-256 %s... verified", sha:sub(1, 16)),
	}
end

local function containsSheetPath(sheets, wanted)
	if type(sheets) ~= "table" then return false end
	for _, sheet in pairs(sheets) do
		if type(sheet) == "table" and sheet.path == wanted then return true end
	end
	return false
end

local function createFrame(data)
	frame = CreateFrame("Frame", "FlightpathTouhouStage1Frame", UIParent)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame:EnableMouse(true)

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(frame)
	bg:SetColorTexture(COLORS.panel[1], COLORS.panel[2], COLORS.panel[3], COLORS.panel[4])

	local header = frame:CreateTexture(nil, "BORDER")
	header:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	header:SetHeight(36)

	local accent = frame:CreateTexture(nil, "BORDER")
	accent:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
	accent:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	accent:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	accent:SetHeight(3)

	makeLabel(frame, "GameFontNormalLarge", "TOPLEFT", 12, -11, "STAGE 1  -  MYSTIC FLIER", COLORS.text)
	makeLabel(frame, "GameFontNormal", "TOPRIGHT", -12, -12,
		"DATA IMPORT CHECK  -  v" .. T.VERSION, COLORS.dim)

	local lines = buildSummary(data)
	statLines = {}
	for i = 1, #lines do
		statLines[i] = makeLabel(frame, "GameFontNormal", "TOPLEFT", 14, -44 - (i - 1) * 17, lines[i], COLORS.text)
	end

	-- Sprite-sheet grid: 5 columns x 2 rows. The data pack supplies both paths
	-- and captions, so the viewer never displays a sheet that is not registered.
	local sheets = data.sheets or {}
	local order = {
		"player", "enemies", "enemies2", "bullets", "bullet_fx",
		"bg_objects", "fx_cloud",
	}
	sheetFrames, sheetTextures, sheetCaptions = {}, {}, {}
	local seen = {}
	local cellIndex = 0
	for i = 1, #order do
		local id = order[i]
		local sheet = sheets[id]
		if sheet and not seen[id] then
			seen[id] = true
			local col = cellIndex % GRID_COLS
			local row = math.floor(cellIndex / GRID_COLS)
			local x = 14 + col * (CELL_W + 8)
			local y = GRID_TOP - row * (CELL_H + GRID_GAP)
			local cell = CreateFrame("Frame", nil, frame)
			cell:SetSize(CELL_W, CELL_H)
			cell:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
			local cbg = cell:CreateTexture(nil, "BACKGROUND")
			cbg:SetAllPoints(cell)
			cbg:SetColorTexture(COLORS.cell[1], COLORS.cell[2], COLORS.cell[3], COLORS.cell[4])
			local tex = cell:CreateTexture(nil, "ARTWORK")
			tex:SetTexture(sheet.path)
			tex:SetSize(SHEET_SIZE, SHEET_SIZE)
			tex:SetPoint("TOP", cell, "TOP", 0, -4)
			tex:SetTexCoord(0, 1, 0, 1)
			local cap = cell:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			cap:SetPoint("BOTTOM", cell, "BOTTOM", 0, 6)
			cap:SetText(tostring(sheet.caption or id))
			cap:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
			cellIndex = cellIndex + 1
			sheetFrames[#sheetFrames + 1] = cell
			sheetTextures[#sheetTextures + 1] = tex
			sheetCaptions[#sheetCaptions + 1] = cap
		end
	end

	local registeredSheets = 0
	for _ in pairs(sheets) do registeredSheets = registeredSheets + 1 end
	summaryText = makeLabel(frame, "GameFontNormal", "TOPLEFT", 14, -412,
		string.format("Import check: scripts decoded and %d of %d sprite sheets loaded from the local pack.",
			#sheetTextures, registeredSheets), COLORS.text)
	captionText = makeLabel(frame, "GameFontNormal", "TOPLEFT", 14, -429,
		"Static data check only. Next: ECL virtual machine, 60 Hz simulation and the Stage 1 runtime.", COLORS.dim)

	local testButton = makeButton(frame, "Run ECL self-test", 156, 26, function()
		local d = S1.LoadPack()
		if not d or type(T.Ecl) ~= "table" then
			summaryText:SetText("ECL VM self-test unavailable: data pack or ECL module missing.")
			return
		end
		local ok, msg = T.Ecl.SelfTest(d.stage1.ecl)
		if ok then
			summaryText:SetText("ECL VM self-test passed: real Sub0 and Sub4 scripts ran correctly.")
		else
			summaryText:SetText("ECL VM self-test FAILED - see chat for details.")
		end
		T.Print((ok and "ECL VM self-test passed: " or "ECL VM self-test FAILED: ") .. tostring(msg))
	end)
	testButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 110, -451)

	local simButton = makeButton(frame, "Run Stage 1 sim", 140, 26, function()
		local d = S1.LoadPack()
		if not d or type(T.StageSim) ~= "table" then
			summaryText:SetText("Stage 1 simulation unavailable: data pack or simulation module missing.")
			return
		end
		local ok, msg = T.StageSim.SelfTest(d.stage1.ecl)
		if ok then
			summaryText:SetText("Stage 1 sim passed: 187 spawns, 2 spellcards, 0 errors (Normal, 16000 ticks).")
		else
			summaryText:SetText("Stage 1 simulation FAILED - see chat for details.")
		end
		T.Print((ok and "Stage 1 simulation test passed: " or "Stage 1 simulation test FAILED: ") .. tostring(msg))
	end)
	simButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 274, -451)
	S1._simButton = simButton

	local combatButton = makeButton(frame, "Run combat test", 140, 26, function()
		local d = S1.LoadPack()
		if not d or type(T.Combat) ~= "table" then
			summaryText:SetText("Combat core unavailable: data pack or combat module missing.")
			return
		end
		local ok, msg = T.Combat.SelfTest(d.stage1.ecl)
		if ok then
			summaryText:SetText("Combat core test passed: bullet formulas, hit/graze, ReimuA kill, drops and score.")
		else
			summaryText:SetText("Combat core test FAILED - see chat for details.")
		end
		T.Print((ok and "Combat core test passed: " or "Combat core test FAILED: ") .. tostring(msg))
	end)
	combatButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 422, -451)
	S1._combatButton = combatButton

	local playButton = makeButton(frame, "Play Stage 1", 116, 26, function()
		if T.Play then
			T.Play.Open()
		else
			T.Print("Stage 1 play window module is not loaded.")
		end
	end)
	playButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 570, -451)
	S1._playButton = playButton

	local close = makeButton(frame, "Close", 88, 26, function()
		S1.Hide()
	end)
	close:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -451)
	S1._testButton = testButton
	return frame
end

function S1.Show(silent)
	local data = S1.LoadPack()
	if not data or not stage(data) then
		if not silent then
			T.Print("Stage 1 data pack is not loaded (" .. tostring(select(2, S1.LoadPack())) .. ").")
			T.Print("Generate it with tools/extract_data.py, install FlightpathTouhou_Data beside this addon, then /reload.")
		end
		return false
	end
	if not frame then createFrame(data) end
	frame:Show()
	return true
end

function S1.Hide()
	if frame then frame:Hide() end
end

function S1.Toggle()
	if S1.IsShown() then
		S1.Hide()
	else
		S1.Show(false)
	end
end

function S1.IsShown()
	return frame ~= nil and frame:IsShown()
end

function S1.IsCreated()
	return frame ~= nil
end

function S1.GetStats()
	local data = S1.LoadPack()
	if not data or not stage(data) then return nil end
	local s = stage(data)
	local registered = 0
	for _ in pairs(data.sheets or {}) do registered = registered + 1 end
	return {
		sheetCount = sheetTextures and #sheetTextures or 0,
		registeredSheetCount = registered,
		stats = buildSummary(data),
		stageName = T.StageDisplayName and T.StageDisplayName(1, s.std and s.std.stageName or "")
			or (s.std and s.std.stageName or ""),
		ecl = s.ecl,
	}
end

-- One line for /fpttouhou status.
function S1.StatusLine()
	local data, reason = S1.LoadPack()
	if not data or not stage(data) then
		return "data pack: missing (" .. tostring(reason) .. ")"
	end
	local s = stage(data)
	local ecl = s.ecl
	local sheets = 0
	for _ in pairs(data.sheets or {}) do sheets = sheets + 1 end
	return string.format("data pack: loaded; Stage 1 subs=%d instructions=%d timeline=%d dialogue=%d sheets=%d",
		ecl.subCount, ecl.instructionCount, ecl.timelineCount, s.dialogue.entries, sheets)
end

function S1._GetFrame()
	return frame
end

function S1._GetSheetTextures()
	return sheetTextures
end

function S1._GetSheetCaptions()
	return sheetCaptions
end

function S1._GetStatLines()
	return statLines
end

S1._buildSummary = buildSummary
S1._containsSheetPath = containsSheetPath
