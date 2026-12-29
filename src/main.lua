-- Flightpath Touhou: addon bootstrap, benchmark window, commands and saved data.
local T = FlightpathTouhou
local Bench = T.Bench
local Stage1 = T.Stage1

local ADDON_NAME = T.ADDON_NAME
local LABEL = T.LABEL
local VIEW_W, VIEW_H = T.NATIVE_WIDTH, T.NATIVE_HEIGHT
local FRAME_W, FRAME_H = 656, 581
local PROGRESS_W = VIEW_W

local UI = {}
T.UI = UI

local frame, view, statusText, progressFill, progressTrack
local buttons = {}
local initialized, shownOnce = false, false
local uiTimer = 0
local lastOutcome, lastBarRatio = nil, 0
local lastRunning = false
local lastButtonState = {}

local COLORS = {
	panel = { 0.052, 0.055, 0.074, 0.975 },
	header = { 0.085, 0.075, 0.095, 0.98 },
	accent = { 0.78, 0.22, 0.27, 1 },
	text = { 0.96, 0.93, 0.88 },
	dim = { 0.65, 0.66, 0.72 },
	primary = {
		normal = { 0.54, 0.15, 0.19, 0.96 },
		hover = { 0.71, 0.23, 0.28, 1 },
		pressed = { 0.40, 0.10, 0.13, 1 },
	},
	secondary = {
		normal = { 0.12, 0.14, 0.19, 0.96 },
		hover = { 0.20, 0.23, 0.31, 1 },
		pressed = { 0.08, 0.09, 0.13, 1 },
	},
}

local function color(texture, c)
	texture:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
end

local function makeButton(parent, text, width, height, styleName, onClick)
	local style = COLORS[styleName] or COLORS.secondary
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	b:EnableMouse(true)

	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	local stripe = b:CreateTexture(nil, "BORDER")
	stripe:SetColorTexture(1, 1, 1, 0.14)
	stripe:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	stripe:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
	stripe:SetHeight(1)

	local label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("CENTER", b, "CENTER", 0, 0)
	label:SetText(text)
	label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])

	b.label = label
	b.bg = bg
	b.style = style
	b.enabled = true

	local function paint(c)
		color(bg, c)
	end
	function b:SetEnabled(enabled)
		enabled = enabled and true or false
		if self.enabled == enabled then return end
		self.enabled = enabled
		self:SetAlpha(enabled and 1 or 0.42)
		paint(enabled and self.style.normal or self.style.pressed)
	end
	b:SetScript("OnEnter", function(self)
		if self.enabled then paint(self.style.hover) end
	end)
	b:SetScript("OnLeave", function(self)
		if self.enabled then paint(self.style.normal) end
	end)
	b:SetScript("OnMouseDown", function(self)
		if self.enabled then paint(self.style.pressed) end
	end)
	b:SetScript("OnMouseUp", function(self)
		if self.enabled then paint(self.style.hover) end
	end)
	b:SetScript("OnClick", function(self)
		if self.enabled and onClick then onClick(self) end
	end)
	paint(style.normal)
	return b
end

local function ensureDB()
	local db = FlightpathTouhouDB
	if type(db) ~= "table" then db = {} end
	if type(db.bench) ~= "table" then db.bench = {} end
	if type(db.bench.history) ~= "table" then db.bench.history = {} end
	-- Drop anything that is not a report table (for example after a bad manual edit).
	for i = #db.bench.history, 1, -1 do
		if type(db.bench.history[i]) ~= "table" then table.remove(db.bench.history, i) end
	end
	FlightpathTouhouDB = db
	T.DB = db
	if T.Settings and T.Settings.Ensure then T.Settings.Ensure() end
	if T.Scores and T.Scores.Ensure then T.Scores.Ensure() end
	if T.Leaderboard and T.Leaderboard.Ensure then T.Leaderboard.Ensure(db) end
	if T.Replay and T.Replay.Ensure then T.Replay.Ensure() end
	if T.Save and T.Save.EnsureSlots then T.Save.EnsureSlots(db) end
	return db
end

local function lastSavedReport()
	local db = ensureDB()
	return db.bench.last or Bench.GetReport()
end

local function setOutcome(rep, reason)
	local n = #(rep.scenarios or {})
	if rep.interrupted then
		lastOutcome = string.format("Stopped (%s). %d scenario(s) kept; see chat or /fptbench export.",
			tostring(reason or rep.reason or "interrupted"), n)
		lastBarRatio = 0
	else
		lastOutcome = string.format("Finished: %d scenarios. See chat, SavedVariables, or /fptbench export.", n)
		lastBarRatio = 1
	end
end

Bench.OnFinished = function(rep, reason)
	local db = ensureDB()
	db.bench.last = rep
	local history = db.bench.history
	history[#history + 1] = T.CopyPlain(rep)
	while #history > 5 do table.remove(history, 1) end
	setOutcome(rep, reason)

	local n = #(rep.scenarios or {})
	if rep.interrupted then
		T.Print(string.format("Benchmark stopped (%s). Keeping %d completed scenario(s).", tostring(reason or rep.reason or "interrupted"), n))
	else
		T.Print(string.format("Benchmark complete: %d scenarios. Saved to FlightpathTouhouDB.bench.last.", n))
	end
	Bench.PrintReport(rep)
end

local function refreshLabels(force)
	if not frame then return end
	local p = Bench.GetProgress()
	local running = p.running
	local text
	if running then
		if p.phase == "delay" then
			text = string.format("Starting %s (%d/%d)...", p.label, p.index, p.total)
		elseif p.phase == "warmup" then
			text = string.format("Warming up %s (%d/%d)...", p.label, p.index, p.total)
		else
			local remaining = math.max(0, (p.phaseDuration or 0) - (p.phaseTime or 0))
			text = string.format("Measuring %s (%d/%d) - %.1fs left", p.label, p.index, p.total, remaining)
		end
	elseif Bench.GetState() == "done" then
		text = lastOutcome or "Finished. Use /fptbench report or /fptbench export."
	else
		text = "Ready. Click Run suite, or use /fptbench run."
	end
	if force or statusText:GetText() ~= text then statusText:SetText(text) end

	local ratio = 0
	if running then
		ratio = p.ratio or 0
	elseif Bench.GetState() == "done" then
		ratio = lastBarRatio or 0
	end
	local width = PROGRESS_W * T.Clamp(ratio, 0, 1)
	if width > 0.5 then
		progressFill:SetWidth(width)
		progressFill:Show()
	else
		progressFill:Hide()
	end

	local want = {
		run = not running,
		quick = not running,
		stop = running,
		report = true,
		close = true,
	}
	for key, b in pairs(buttons) do
		if lastButtonState[key] ~= want[key] then
			lastButtonState[key] = want[key]
			b:SetEnabled(want[key])
		end
	end
end

local function hideWindow()
	if not frame then return end
	if Bench.IsRunning() then
		Bench.Shutdown("window closed")
		refreshLabels(true)
	end
	frame:Hide()
end

local function startSuite(kind, opts)
	ensureDB()
	local ok, err = Bench.StartSuite(kind, opts)
	if not ok then
		T.Print(err or "could not start benchmark")
		refreshLabels(true)
		return false
	end
	lastOutcome, lastBarRatio = nil, 0
	refreshLabels(true)
	return true
end

local function showWindow()
	ensureDB()
	if not frame then return end
	frame:Show()
	refreshLabels(true)
end

function UI.Show()
	ensureDB()
	if not frame then return end
	showWindow()
end

function UI.Hide()
	hideWindow()
end

function UI.IsShown()
	return frame ~= nil and frame:IsShown()
end

function UI.Layout()
	ensureDB()
	if frame then return frame end

	frame = CreateFrame("Frame", "FlightpathTouhouBenchFrame", UIParent)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame:EnableMouse(true)

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(frame)
	color(bg, COLORS.panel)

	local header = frame:CreateTexture(nil, "BORDER")
	header:SetColorTexture(0.085, 0.075, 0.095, 0.99)
	header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	header:SetHeight(34)

	local accent = frame:CreateTexture(nil, "BORDER")
	accent:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
	accent:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	accent:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	accent:SetHeight(3)

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10)
	title:SetText("FLIGHTPATH TOUHOU")
	title:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])

	local badge = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	badge:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -11)
	badge:SetText("Rendering benchmark  -  v" .. T.VERSION)
	badge:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

	view = CreateFrame("Frame", nil, frame)
	view:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -34)
	view:SetSize(VIEW_W, VIEW_H)
	view:SetFrameLevel(frame:GetFrameLevel() + 2)
	local viewBg = view:CreateTexture(nil, "BACKGROUND")
	viewBg:SetAllPoints(view)
	viewBg:SetColorTexture(0.01, 0.01, 0.02, 1)

	Bench.Create(view)

	statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	statusText:SetPoint("TOPLEFT", frame, "TOPLEFT", 9, -520)
	statusText:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
	statusText:SetText("Ready. Click Run suite, or use /fptbench run.")

	progressTrack = frame:CreateTexture(nil, "ARTWORK")
	progressTrack:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -538)
	progressTrack:SetSize(PROGRESS_W, 3)
	progressTrack:SetColorTexture(0.14, 0.15, 0.20, 1)

	progressFill = frame:CreateTexture(nil, "OVERLAY")
	progressFill:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -538)
	progressFill:SetSize(1, 3)
	progressFill:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
	progressFill:Hide()

	buttons.run = makeButton(frame, "Run suite", 116, 28, "primary", function()
		startSuite("full")
	end)
	buttons.quick = makeButton(frame, "Quick", 82, 28, "secondary", function()
		startSuite("quick")
	end)
	buttons.stop = makeButton(frame, "Stop", 74, 28, "secondary", function()
		if Bench.Stop("stopped by user") then refreshLabels(true) end
	end)
	buttons.report = makeButton(frame, "Report", 92, 28, "secondary", function()
		local rep = lastSavedReport()
		if rep then Bench.PrintReport(rep) else T.Print("No benchmark result yet.") end
	end)
	buttons.close = makeButton(frame, "Close", 76, 28, "secondary", function()
		hideWindow()
	end)

	local x = 8
	local order = { "run", "quick", "stop", "report", "close" }
	for i = 1, #order do
		local b = buttons[order[i]]
		b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -546)
		x = x + b:GetWidth() + 7
	end

	lastButtonState = {}
	refreshLabels(true)

	frame:SetScript("OnUpdate", function(_, elapsed)
		elapsed = tonumber(elapsed) or 0
		local wasRunning = lastRunning
		local stillRunning = Bench.Update(elapsed)
		lastRunning = stillRunning
		uiTimer = uiTimer + elapsed
		if stillRunning ~= wasRunning or not stillRunning or uiTimer >= 0.1 then
			uiTimer = 0
			refreshLabels(false)
		end
	end)
	-- A freshly created frame must start hidden so callers can explicitly Show
	-- it and the slash-command toggle is deterministic on first use.
	frame:Hide()
	return frame
end

local function printHelp()
	T.Print("/fptbench - show or hide the benchmark window")
	T.Print("/fptbench run - full suite: bare-0, base-0, 100/250/400/640 add, 640 alpha, base-0-end (about 45s)")
	T.Print("/fptbench quick - bare-0, base-0, 250/640 add, 640 alpha (shorter warmup and runs)")
	T.Print("/fptbench custom <count 0-640> [seconds 0.5-20] [add|alpha|blend|mod] - one scenario (0 = baseline)")
	T.Print("/fptbench stop - stop a running suite and keep completed scenarios")
	T.Print("/fptbench status - current state, view and texture counts")
	T.Print("/fptbench report - print the last saved result")
	T.Print("/fptbench export - print a compact pasteable copy of the last result")
	T.Print("Use /reload or log out after a run so WoW writes SavedVariables to disk.")
end

local function printStatus()
	local p = Bench.GetProgress()
	local total, pool, bg = Bench.TextureCounts()
	T.Print(string.format("phase=%s running=%s scenario=%s (%d/%d) view=%dx%d",
		tostring(p.phase), tostring(p.running), tostring(p.label), p.index or 0, p.total or 0, VIEW_W, VIEW_H))
	T.Print(string.format("textures: %d total, %d pooled sprites, %d background quads; target sprite counts 100/250/400/640",
		total, pool, bg))
	local rep = ensureDB().bench.last
	if rep then
		T.Print(string.format("last saved: %s, %d scenario(s), interrupted=%s",
			T.FormatTimestamp(rep.finishedAt), #(rep.scenarios or {}), tostring(rep.interrupted == true)))
	else
		T.Print("last saved: none")
	end
end

local function parseCustom(arg)
	local tokens = {}
	for token in tostring(arg or ""):gmatch("%S+") do tokens[#tokens + 1] = token end
	if #tokens < 1 then return nil, "usage: /fptbench custom <count 0-640> [seconds 0.5-20] [add|alpha|blend|mod]" end
	local count = tonumber(tokens[1])
	if not count then return nil, "count must be a number from 0 to " .. Bench.MAX_SPRITES end
	local seconds = 4.0
	local blend = "ADD"
	if tokens[2] then
		if tonumber(tokens[2]) then
			seconds = tonumber(tokens[2])
			if tokens[3] then blend = tokens[3] end
		else
			blend = tokens[2]
		end
	end
	local normalized = tostring(blend):upper()
	if normalized == "ALPHA" then normalized = "BLEND" end
	if normalized ~= "ADD" and normalized ~= "BLEND" and normalized ~= "MOD" then
		return nil, "blend must be add, alpha, blend or mod"
	end
	return { count = count, seconds = seconds, blend = normalized }
end

local function handleCommand(message)
	ensureDB()
	message = tostring(message or "")
	local cmd, arg = message:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()

	if cmd == "" then
		UI.Layout()
		if UI.IsShown() then UI.Hide() else UI.Show() end
	elseif cmd == "help" then
		printHelp()
	elseif cmd == "run" or cmd == "quick" or cmd == "full" then
		UI.Layout()
		UI.Show()
		startSuite((cmd == "quick") and "quick" or "full")
	elseif cmd == "custom" then
		local opts, err = parseCustom(arg)
		if not opts then
			T.Print(err)
			return
		end
		UI.Layout()
		UI.Show()
		startSuite("custom", opts)
	elseif cmd == "stop" then
		if Bench.Stop("stopped by user") then
			refreshLabels(true)
		else
			T.Print("No benchmark is running.")
		end
	elseif cmd == "status" then
		printStatus()
	elseif cmd == "report" then
		local rep = lastSavedReport()
		if rep then Bench.PrintReport(rep) else T.Print("No benchmark result yet.") end
	elseif cmd == "export" then
		local lines = Bench.ExportReport(lastSavedReport())
		if #lines == 0 then
			T.Print("No benchmark result yet.")
		else
			for i = 1, #lines do T.Print(lines[i]) end
		end
	elseif cmd == "close" or cmd == "hide" then
		hideWindow()
	else
		T.Print("Unknown command '" .. cmd .. "'. Use /fptbench help.")
	end
end

UI.Command = handleCommand
UI._GetFrame = function() return frame end
UI._GetView = function() return view end
UI._GetButtons = function() return buttons end

local function stage1Command(message)
	local cmd, arg = tostring(message or ""):match("^%s*(%S*)%s*(.-)%s*$")
	local rawArg = arg or ""
	cmd = (cmd or ""):lower()
	arg = (arg or ""):lower()
	if cmd == "" or cmd == "toggle" then
		Stage1.Toggle()
	elseif cmd == "open" or cmd == "show" then
		Stage1.Show(false)
	elseif cmd == "close" or cmd == "hide" then
		local closedPlay = false
		if T.Play and T.Play.IsShown and T.Play.IsShown() and T.Play.Close then
			T.Play.Close()
			closedPlay = true
		end
		if Stage1.IsShown() then Stage1.Hide() end
		if closedPlay then
			T.Print("Play window closed; SavedVariables updated; pooled textures released and GC run.")
		end
	elseif cmd == "status" then
		T.Print(Stage1.StatusLine())
		if Stage1.IsShown() then T.Print("Stage 1 data-check window: shown") else T.Print("Stage 1 data-check window: hidden") end
	elseif cmd == "selftest" or cmd == "test" then
		local data = Stage1.LoadPack()
		if not data or not T.Ecl then
			T.Print("ECL VM self-test unavailable: data pack or ECL module is not loaded.")
			return
		end
		local ok, msg = T.Ecl.SelfTest(data.stage1.ecl)
		T.Print((ok and "ECL VM self-test passed: " or "ECL VM self-test FAILED: ") .. tostring(msg))
	elseif cmd == "simtest" or cmd == "sim" then
		local data = Stage1.LoadPack()
		if not data or not T.StageSim then
			T.Print("Stage 1 simulation unavailable: data pack or simulation module is not loaded.")
			return
		end
		local ok, msg = T.StageSim.SelfTest(data.stage1.ecl)
		T.Print((ok and "Stage 1 simulation test passed: " or "Stage 1 simulation test FAILED: ") .. tostring(msg))
	elseif cmd == "combattest" or cmd == "combat" then
		local data = Stage1.LoadPack()
		if not data or not T.Combat then
			T.Print("Combat core unavailable: data pack or combat module is not loaded.")
			return
		end
		local ok, msg = T.Combat.SelfTest(data.stage1.ecl)
		T.Print((ok and "Combat core test passed: " or "Combat core test FAILED: ") .. tostring(msg))
	elseif cmd == "stage" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		local id = tonumber(arg)
		if id then
			if T.Play.SetStage(id) then
				T.Print("Active stage: " .. id)
			elseif id >= 7 and T.Play.HasStage and T.Play.HasStage(id)
				and T.Play.IsExtraUnlocked and not T.Play.IsExtraUnlocked() then
				T.Print("Stage " .. id .. " (Extra) is locked. Clear Stage 6 in Arcade on Normal, Hard or Lunatic without continues, or use /fpttouhou extra unlock.")
			else
				local list = T.Play.ListStages()
				T.Print("Stage " .. id .. " is not in the local data pack. Available: " .. table.concat(list, ", "))
			end
		else
			local list = T.Play.ListStages()
			T.Print("Available stages: " .. table.concat(list, ", ") .. " (current: " .. tostring(T.Play.GetStage()) .. ")")
			T.Print("usage: /fpttouhou stage N  (then /fpttouhou play or /fptplay)")
		end
	elseif cmd == "play" then
		if T.Play then
			local id = tonumber(arg)
			if id and not T.Play.SetStage(id) then
				if id >= 7 and T.Play.HasStage and T.Play.HasStage(id)
					and T.Play.IsExtraUnlocked and not T.Play.IsExtraUnlocked() then
					T.Print("Stage " .. id .. " (Extra) is locked. Clear Stage 6 in Arcade on Normal, Hard or Lunatic without continues, or use /fpttouhou extra unlock.")
				else
					T.Print("Stage " .. id .. " is not in the local data pack.")
				end
				return
			end
			T.Play.Open()
		else
			T.Print("Play window module is not loaded.")
		end
	elseif cmd == "mode" or cmd == "runmode" then
		if not T.Play or not T.Play.GetMode then T.Print("Play window module is not loaded.") return end
		local sub = (arg:lower():match("^%s*(%S*)") or "")
		if sub == "" or sub == "status" then
			T.Print("mode: " .. T.Play.GetMode() .. " (use arcade|campaign)")
		elseif sub == "arcade" or sub == "campaign" then
			if T.Play.SetMode(sub) then
				T.Print("mode: " .. T.Play.GetMode())
			else
				T.Print("mode '" .. sub .. "' is not available for the current stage.")
			end
		else
			T.Print("usage: /fpttouhou mode [arcade|campaign]")
		end
	elseif cmd == "practice" then
		if not T.Play or not T.Settings then T.Print("Play window module is not loaded.") return end
		if arg == "on" or arg == "off" then
			if arg == "on" and not T.Play.IsPracticeAvailable() then
				T.Print("Practice toggle is not available for Stage 7 (Extra); choose Stages 1-6.")
				return
			end
			T.Settings.SetPractice(arg == "on")
			if T.Play.RefreshMenu then T.Play.RefreshMenu() end
			T.Print("practice: " .. arg)
		elseif arg == "" or arg == "status" then
			local state = T.Settings.GetPractice() and "on" or "off"
			local note = T.Play.IsPracticeAvailable and not T.Play.IsPracticeAvailable() and " (not available on Stage 7)" or ""
			T.Print("practice: " .. state .. note)
		else
			T.Print("usage: /fpttouhou practice on|off")
		end
	elseif cmd == "extra" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if arg == "unlock" then
			T.Play.SetExtraUnlocked(true)
			T.Print("Extra stage unlocked: Stage 7 is available (always Extra difficulty).")
		elseif arg == "lock" then
			T.Play.SetExtraUnlocked(false)
			T.Print("Extra stage locked.")
		elseif arg == "" or arg == "status" then
			T.Print("extra: " .. (T.Play.IsExtraUnlocked() and "unlocked" or "locked") ..
				" (Stage 7; clear Stage 6 in Arcade on Normal/Hard/Lunatic without continues to unlock)")
		else
			T.Print("usage: /fpttouhou extra unlock|lock|status")
		end
	elseif cmd == "shot" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		local name = arg:match("^%s*(%S+)")
		local ok
		if not name or name == "" then
			T.Print("Shot: " .. T.Play.GetShotName() .. " (use /fpttouhou shot reimua|reimub|marisaa|marisab, or a|b)")
			return
		elseif name == "a" then
			ok = T.Play.SetShotType(0)
		elseif name == "b" then
			ok = T.Play.SetShotType(1)
		else
			ok = T.Play.SetShotName(name)
		end
		if ok then
			T.Print("Shot: " .. T.Play.GetShotName())
		else
			T.Print("Unknown shot '" .. name .. "'. Use reimua, reimub, marisaa or marisab.")
		end
	elseif cmd == "character" or cmd == "chara" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		local name = arg:match("^%s*(%S+)")
		if not name or name == "" then
			T.Print("Character: " .. (T.Play.GetCharacter() == 1 and "Marisa" or "Reimu") .. " (use reimu|marisa)")
			return
		end
		local ch
		if name == "reimu" then ch = 0 elseif name == "marisa" then ch = 1 end
		if ch and T.Play.SetCharacter(ch) then
			T.Print("Character: " .. (ch == 1 and "Marisa" or "Reimu") .. "  -  shot " .. T.Play.GetShotName())
		else
			T.Print("Unknown character '" .. name .. "'. Use reimu or marisa.")
		end
	elseif cmd == "difficulty" or cmd == "diff" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		local name = arg:match("^%s*(%S+)")
		if not name or name == "" then
			T.Print("Difficulty: " .. T.Play.GetDifficultyName() .. " (use easy|normal|hard|lunatic)")
			return
		end
		if T.Play.SetDifficulty(name) then
			T.Print("Difficulty: " .. T.Play.GetDifficultyName())
		else
			T.Print("Unknown difficulty '" .. name .. "'. Use easy, normal, hard or lunatic.")
		end
	elseif cmd == "scores" or cmd == "score" then
		if not T.Scores then T.Print("Scores module is not loaded.") return end
		local a1, a2 = rawArg:match("^%s*(%S*)%s*(%S*)")
		a1 = (a1 or ""):lower()
		a2 = (a2 or ""):lower()
		if a1 == "clear" or a1 == "reset" then
			T.Scores.Clear()
			if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
			T.Print("High scores and practice bests cleared.")
		else
			local shot
			if a1 ~= "" then
				shot = T.Scores.NormalizeShot(a1)
				if not shot then
					T.Print("Unknown shot '" .. a1 .. "'. Use reimua, reimub, marisaa or marisab.")
					return
				end
			else
				shot = (T.Play and T.Play.GetShotName and T.Play.GetShotName()) or "ReimuA"
			end
			local diff
			if a2 ~= "" then
				diff = T.Scores.NormalizeDifficulty(a2)
				if not diff then
					T.Print("Unknown difficulty '" .. a2 .. "'. Use easy, normal, hard, lunatic or extra.")
					return
				end
			else
				diff = (T.Play and T.Play.GetDifficultyName and T.Play.GetDifficultyName()) or "Normal"
			end
			T.Print("High scores - " .. diff .. " - " .. shot)
			local list = T.Scores.GetHighScores(shot, diff)
			for i = 1, #list do
				local e = list[i]
				T.Print(string.format("%2d. %s  Stage %s  %s", i, T.Scores.FormatScore(e.score),
					tostring(e.stage), tostring(e.name)))
			end
			local stage = (T.Play and T.Play.GetStage and T.Play.GetStage()) or 1
			if stage >= 1 and stage <= 6 and diff ~= "Extra" then
				local best = T.Scores.GetPscr(shot, stage, diff)
				T.Print(string.format("Practice best Stage %d (%s - %s): %s", stage, diff, shot, T.Scores.FormatScore(best)))
			end
		end
	elseif cmd == "name" then
		if not T.Scores then T.Print("Scores module is not loaded.") return end
		local rawName = rawArg:match("^%s*(.-)%s*$")
		if rawName == "" then
			T.Print("Player name: " .. T.Scores.GetPlayerName() .. " (use /fpttouhou name <name>, max 8 chars)")
		else
			local stored = T.Scores.SetPlayerName(rawName)
			if stored then
				if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
				T.Print("Player name: " .. stored)
			else
				T.Print("Invalid player name; use 1-8 visible characters.")
			end
		end
	elseif cmd == "replay" or cmd == "replays" then
		if not T.Replay then T.Print("Replay module is not loaded.") return end
		if cmd == "replays" or arg == "panel" then
			if T.Play and T.Play.OpenReplays and T.Play.OpenReplays() then
				T.Print("Replay panel opened.")
			else
				T.Print("Could not open the replay panel.")
			end
			return
		end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		local db = rawget(_G, "FlightpathTouhouDB")
		local function replayStageExists(id)
			if T.Play and T.Play.HasStage then return T.Play.HasStage(id) end
			return id >= 1 and id <= 7
		end
		local function replayIndex(default)
			local n = tonumber(rest:match("^%s*(%S+)"))
			if n == nil then return default end
			n = math.floor(n)
			if n < 1 then return nil end
			return n
		end
		if sub == "" or sub == "list" then
			local list = T.Replay.List(db)
			if #list == 0 then
				T.Print("No replays recorded yet. Finish or close a stage run to record one.")
			else
				T.Print("Replays (" .. #list .. ", newest first) - /fpttouhou replay play [N]")
				for i = #list, 1, -1 do
					local rec = list[i]
					T.Print(string.format("%d. %s", #list - i + 1, T.Replay.Describe(rec)))
				end
			end
		elseif sub == "info" then
			local idx = replayIndex(1)
			local rec = idx and T.Replay.Get(db, idx)
			if not rec then
				T.Print("No replay #" .. tostring(idx or 1) .. ".")
			else
				T.Print("Replay " .. idx .. ": " .. T.Replay.Describe(rec))
				local slotName = T.Replay.NormalizeName(rec.name)
				T.Print("Slot name: " .. (slotName ~= "" and slotName or "(unnamed)") ..
					"   Saved: " .. T.FormatTimestamp(rec.savedAt))
				T.Print("Input runs: " .. #rec.runs .. "   Dialogue advances: " .. #rec.advances ..
					"   Seed: " .. tostring(rec.seed))
			end
		elseif sub == "rename" or sub == "name" or sub == "label" or sub == "slot" then
			local first, tail = rest:match("^%s*(%S+)%s*(.-)%s*$")
			local idx, newName
			local numeric = tonumber(first)
			if numeric ~= nil then
				idx = math.floor(numeric)
				newName = tail or ""
			else
				idx = 1
				newName = rest or ""
			end
			local rec = idx and idx >= 1 and T.Replay.Get(db, idx) or nil
			if not rec then
				T.Print("No replay #" .. tostring(idx or 1) .. ".")
			else
				local renamed = T.Replay.Rename(db, idx, newName)
				if T.Play and T.Play.RefreshReplays then T.Play.RefreshReplays() end
				local clean = renamed and T.Replay.NormalizeName(renamed.name) or ""
				if clean == "" then
					T.Print("Replay " .. idx .. " slot name cleared.")
				else
					T.Print("Replay " .. idx .. " renamed to [" .. clean .. "].")
				end
			end
		elseif sub == "delete" or sub == "remove" or sub == "del" then
			local idx = replayIndex(1)
			local removed = idx and T.Replay.Remove(db, idx) or nil
			if not removed then
				T.Print("No replay #" .. tostring(idx or 1) .. ".")
			else
				if T.Play and T.Play.RefreshReplays then T.Play.RefreshReplays() end
				T.Print("Replay " .. idx .. " deleted (" .. T.Replay.Describe(removed) .. ").")
			end
		elseif sub == "export" then
			local idx = replayIndex(1)
			local rec = idx and T.Replay.Get(db, idx)
			if not rec then
				T.Print("No replay #" .. tostring(idx or 1) .. ".")
			elseif T.Play and T.Play.ExportReplay then
				-- Shared path with the Replays panel Export button: opens the
				-- replay panel (if needed) and the copy dialog, prints the
				-- line to chat as a secondary fallback, and applies focus last.
				local line, err = T.Play.ExportReplay(idx)
				if not line then
					T.Print("Could not export replay " .. idx .. ": " .. tostring(err or "invalid replay") .. ".")
				end
			else
				local line, err = T.Replay.EncodeExport(rec, replayStageExists)
				if not line then
					T.Print("Could not export replay " .. idx .. ": " .. tostring(err or "invalid replay") .. ".")
				else
					T.Print("Replay " .. idx .. " export (" .. #line .. " chars):")
					T.Print(line)
				end
			end
		elseif sub == "import" or sub == "importreplay" then
			local payload = rest:match("^%s*(.-)%s*$") or ""
			if payload == "" then
				T.Print("usage: /fpttouhou replay import FPTR1:<checksum>:<savedAt>:<payload>")
				return
			end
			local rec, err = T.Replay.DecodeExport(payload, replayStageExists)
			if not rec then
				T.Print("Replay import failed: " .. tostring(err or "invalid export data") .. ".")
				return
			end
			local added = T.Replay.Add(db, rec, replayStageExists)
			if not added then
				T.Print("Replay import failed: replay did not validate.")
				return
			end
			if T.Play and T.Play.RefreshReplays then T.Play.RefreshReplays() end
			if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
			T.Print("Replay imported: " .. T.Replay.Describe(added))
		elseif sub == "play" then
			if not T.Play then T.Print("Play window module is not loaded.") return end
			local idx = replayIndex(1)
			local rec = idx and T.Replay.Get(db, idx)
			if not rec then
				T.Print("No replay #" .. tostring(idx or 1) .. ".")
			elseif T.Play.StartReplay(rec) then
				T.Print("Playing replay " .. idx .. ": " .. T.Replay.Describe(rec))
			else
				T.Print("Could not start replay " .. idx .. ".")
			end
		elseif sub == "stop" then
			if T.Play and T.Play.StopReplay and T.Play.StopReplay() then
				T.Print("Replay stopped.")
			else
				T.Print("No replay is playing.")
			end
		elseif sub == "clear" or sub == "reset" then
			T.Replay.Clear(db)
			if T.Play and T.Play.RefreshReplays then T.Play.RefreshReplays() end
			T.Print("Saved replays cleared.")
		else
			T.Print("usage: /fpttouhou replay [list|play [N]|info [N]|export [N]|import <FPTR1:...>|rename N [name]|delete N|stop|clear]  (also /fpttouhou replays for the panel)")
		end
	elseif cmd == "musicroom" then
		if not T.Play or not T.Play.OpenMusicRoom then T.Print("Play window module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		if sub == "" then
			if T.Play.OpenMusicRoom() then
				T.Print("Music room opened (14 stage/boss tracks).")
			else
				T.Print("Could not open the music room.")
			end
		elseif sub == "list" then
			local tracks = T.Play.GetMusicRoomTracks()
			T.Print("Music room tracks (" .. #tracks .. "):")
			for i = 1, #tracks do
				T.Print(string.format("%2d. %s", i, tostring(tracks[i].label or tracks[i].title or "?")))
			end
		elseif sub == "play" then
			local n = tonumber(rest:match("^%s*(%S+)"))
			if not n then
				T.Print("usage: /fpttouhou musicroom [list|play N|stop]")
				return
			end
			n = math.floor(n)
			if T.Play.OpenMusicRoom(n) then
				T.Print(string.format("Music room: playing track %d - %s", n, tostring(T.Play.DescribeMusicTrack(n) or "")))
			else
				T.Print("Could not play music room track " .. tostring(n) .. ". Use /fpttouhou musicroom list.")
			end
		elseif sub == "stop" then
			T.Play.StopMusicRoom()
			T.Print("Music room stopped.")
		else
			T.Print("usage: /fpttouhou musicroom [list|play N|stop]")
		end
	elseif cmd == "ending" or cmd == "endings" then
		if not T.Play or not T.Play.OpenEnding then T.Print("Play window module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = (rest or ""):match("^%s*(.-)%s*$")
		local function endingStatus()
			local s6 = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("stage6")
			local ex = T.Settings and T.Settings.GetEndingUnlocked and T.Settings.GetEndingUnlocked("extra")
			T.Print("Endings: Stage 6 " .. (s6 and "unlocked" or "locked") ..
				" (clear Stage 6)  -  Extra " .. (ex and "unlocked" or "locked") ..
				" (clear Stage 7/Extra; original Extra clear has no ending file)")
		end
		if sub == "" then
			endingStatus()
			if T.Play.OpenEnding() then
				local st = T.Play._GetEndingState()
				T.Print("Ending list opened: " .. tostring(st.file) .. " (" .. tostring(st.index) .. " of " .. tostring(st.pageCount) .. ").")
			else
				T.Print("Could not open the ending list.")
			end
		elseif sub == "list" then
			endingStatus()
		elseif sub == "stage6" then
			if T.Play.OpenEnding("stage6") then
				local st = T.Play._GetEndingState()
				local pl = st.player or {}
				T.Print("Ending started: " .. tostring(pl.file or "?") .. ".")
			else
				T.Print("Could not start the Stage 6 ending.")
			end
		elseif sub == "extra" then
			if T.Play.OpenEnding("extra") then
				T.Print("Extra clear has no ending file in the original game (result screen only); opened the ending list.")
			else
				T.Print("Could not open the ending list.")
			end
		elseif sub == "play" or sub == "start" then
			local fid = rest:lower()
			if T.Play.PlayEndingFile(fid, { returnPanel = false }) then
				T.Print("Ending started: " .. fid .. ".")
			else
				T.Print("Could not play ending '" .. fid .. "' (use end00, end00b, end01, end10, end10b, end11 or staff00).")
			end
		elseif sub == "next" then
			if T.Play.NextEndingPage() then
				local st = T.Play._GetEndingState()
				T.Print("Ending selected: " .. tostring(st.file) .. " (" .. tostring(st.index) .. " of " .. tostring(st.pageCount) .. ").")
			else
				T.Print("Already on the last ending (or the ending list is not open).")
			end
		elseif sub == "prev" or sub == "previous" then
			if T.Play.PrevEndingPage() then
				local st = T.Play._GetEndingState()
				T.Print("Ending selected: " .. tostring(st.file) .. " (" .. tostring(st.index) .. " of " .. tostring(st.pageCount) .. ").")
			else
				T.Print("Already on the first ending (or the ending list is not open).")
			end
		elseif sub == "close" or sub == "back" or sub == "stop" then
			T.Play.CloseEnding()
			T.Print("Ending closed.")
		elseif T.Ending and T.Ending.FILE_INFO and T.Ending.FILE_INFO[sub] then
			if T.Play.PlayEndingFile(sub, { returnPanel = false }) then
				T.Print("Ending started: " .. sub .. ".")
			else
				T.Print("Could not play ending '" .. sub .. "'.")
			end
		else
			T.Print("usage: /fpttouhou ending [list|stage6|extra|play <end00..end11|staff00>|next|prev|close]")
		end
	elseif cmd == "autoopen" or cmd == "autoclose" then
		if not T.Flight then T.Print("Flight integration module is not loaded.") return end
		local key = cmd == "autoopen" and "autoOpen" or "autoClose"
		local current = T.Flight.Settings()[key]
		if arg == "on" or arg == "off" then
			T.Flight.Set(key, arg == "on")
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print(cmd .. ": " .. arg)
		elseif arg == "" or arg == "status" then
			T.Print(cmd .. ": " .. (current and "on" or "off"))
		else
			T.Print("usage: /fpttouhou " .. cmd .. " on|off")
		end
	elseif cmd == "music" or cmd == "sfx" then
		if cmd == "music" and arg == "room" then
			if not T.Play or not T.Play.OpenMusicRoom then T.Print("Play window module is not loaded.") return end
			if T.Play.OpenMusicRoom() then
				T.Print("Music room opened (14 stage/boss tracks).")
			else
				T.Print("Could not open the music room.")
			end
			return
		end
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local current = T.Settings.GetBool(cmd)
		if arg == "on" or arg == "off" then
			T.Settings.SetBool(cmd, arg == "on")
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print(cmd .. ": " .. arg)
		elseif arg == "" or arg == "status" then
			T.Print(cmd .. ": " .. (current and "on" or "off"))
		else
			T.Print("usage: /fpttouhou " .. cmd .. " on|off")
		end
	elseif cmd == "gamepad" or cmd == "pad" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		local function printGamepadStatus()
			T.Print("gamepad: " .. (T.Settings.GetGamepad() and "on" or "off") ..
				string.format("  deadzone: %.2f", T.Settings.GetGamepadDeadzone()) ..
				"  rumble: " .. (T.Settings.GetGamepadRumble() and "on" or "off") ..
				string.format(" (%.2f, Low)", T.Settings.GetGamepadRumbleIntensity()))
			local lines = (T.Gamepad and T.Gamepad.FormatStatus
				and T.Gamepad.FormatStatus(T.Settings.GetGamepadDeadzone()))
				or { "gamepad status: C_GamePad=unknown (gamepad module not loaded)" }
			for i = 1, #lines do T.Print(lines[i]) end
		end
		if sub == "" or sub == "status" then
			printGamepadStatus()
		elseif sub == "rumble" then
			local rsub, rrest = rest:lower():match("^%s*(%S*)%s*(.-)%s*$")
			rsub = rsub or ""
			if rsub == "" or rsub == "status" then
				T.Print("gamepad rumble: " .. (T.Settings.GetGamepadRumble() and "on" or "off") ..
					string.format("  intensity: %.2f  channel: Low  interval: %.1fs",
						T.Settings.GetGamepadRumbleIntensity(), T.Gamepad.RUMBLE_INTERVAL or 0.6))
			elseif rsub == "on" or rsub == "off" or rsub == "toggle" then
				local value
				if rsub == "toggle" then value = T.Settings.ToggleGamepadRumble()
				else value = T.Settings.SetGamepadRumble(rsub == "on") end
				if not value and T.Play and T.Play.StopRumble then T.Play.StopRumble() end
				if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
				T.Print("gamepad rumble: " .. (value and "on" or "off"))
			elseif rsub == "intensity" or rsub == "level" then
				local v = tonumber(rrest)
				local set = v and T.Settings.SetGamepadRumbleIntensity(v)
				if not set then
					T.Print("usage: /fpttouhou gamepad rumble intensity <0.05-1.0>")
					return
				end
				if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
				T.Print(string.format("gamepad rumble intensity: %.2f", set))
			else
				T.Print("usage: /fpttouhou gamepad rumble [on|off|toggle|status|intensity <0.05-1.0>]")
			end
		elseif sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleGamepad() else value = T.Settings.SetGamepad(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("gamepad: " .. (value and "on" or "off"))
		elseif sub == "deadzone" or sub == "dz" then
			local v = tonumber(rest)
			local set = v and T.Settings.SetGamepadDeadzone(v)
			if not set then
				T.Print("usage: /fpttouhou gamepad deadzone <0.10-0.80>")
				return
			end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print(string.format("gamepad deadzone: %.2f", set))
		elseif sub == "enable" then
			local ok = false
			local cvar = rawget(_G, "C_CVar")
			local fn = cvar and cvar.SetCVar
			if type(fn) == "function" then
				local okCall, res = pcall(fn, "GamePadEnable", "1")
				ok = okCall and res ~= false
			end
			if not ok then
				local gfn = rawget(_G, "SetCVar")
				if type(gfn) == "function" and gfn ~= fn then
					local okCall, res = pcall(gfn, "GamePadEnable", "1")
					ok = okCall and res ~= false
				end
			end
			if ok then
				T.Print("gamepad enable: set GamePadEnable=1. WoW: Forever may need a UI reload (or client restart) before C_GamePad reports enabled.")
			else
				T.Print("gamepad enable: could not set GamePadEnable cvar; enable Gamepad in WoW's Options and reload the UI if needed.")
			end
		else
			T.Print("usage: /fpttouhou gamepad [on|off|toggle|status|deadzone <0.10-0.80>|rumble ...|enable]")
		end
	elseif cmd == "locale" or cmd == "subtitles" or cmd == "subtitle" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local data = T.Stage1 and T.Stage1.LoadPack and T.Stage1.LoadPack() or nil
		local tr = data and data.translations
		local avail = (T.Subtitles and T.Subtitles.AvailableLocales(tr)) or {}
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		local function localesText()
			if #avail == 0 then return "none (data pack has no translations)" end
			return table.concat(avail, ", ")
		end
		local function currentLocale()
			if #avail == 0 then return "off" end
			return T.Settings.GetLocale()
		end
		local function printSubtitleStatus()
			local cur = currentLocale()
			T.Print("subtitles: " .. (cur ~= "off" and "on" or "off") ..
				"  locale: " .. cur ..
				string.format("  delay: %.2fs", T.Settings.GetSubtitleDelay()) ..
				"  available: " .. localesText())
		end
		local function setSubtitleEnabled(mode)
			local ok, err
			if mode == "toggle" then
				ok, err = T.Settings.ToggleSubtitles()
			else
				ok, err = T.Settings.SetSubtitlesEnabled(mode == "on")
			end
			if not ok then
				T.Print("subtitles: " .. tostring(err or "unavailable"))
				return
			end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			local cur = currentLocale()
			T.Print("subtitles: " .. (cur ~= "off" and "on" or "off") .. "  locale: " .. cur)
		end
		local function setSubtitleDelayValue(text)
			local v = tonumber(text)
			local set = v and T.Settings.SetSubtitleDelay(v)
			if not set and set ~= 0 then
				T.Print("usage: /fpttouhou subtitle delay <0.0-3.0>")
				return
			end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print(string.format("subtitle delay: %.2fs", set))
		end
		local function selectLocale(code)
			if code == "off" then
				T.Settings.SetLocale("off")
				if T.Settings.Ensure then T.Settings.Ensure() end
				if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
				T.Print("locale: off (subtitles disabled)")
				return
			end
			if #avail == 0 then
				T.Print("locale: no translations in pack (available: " .. localesText() .. ")")
				return
			end
			local ok, res = T.Settings.SetLocale(code)
			if not ok then
				local msg = res or ("locale not available in pack: " .. code)
				T.Print("locale: " .. msg .. "  (available: " .. localesText() .. ")")
				return
			end
			T.Print("locale: " .. tostring(res))
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
		end
		if cmd == "locale" then
			if sub == "" or sub == "list" then
				T.Print("locales in pack: " .. localesText() .. "  current: " .. currentLocale())
			else
				selectLocale(sub)
			end
		elseif cmd == "subtitles" then
			if sub == "" or sub == "status" then
				printSubtitleStatus()
			elseif sub == "on" or sub == "off" or sub == "toggle" then
				setSubtitleEnabled(sub)
			elseif sub == "delay" then
				setSubtitleDelayValue(rest)
			else
				T.Print("usage: /fpttouhou subtitle [on|off|toggle|status|delay <0.0-3.0>]")
			end
		else
			-- Singular "subtitle" alias: status/toggle/delay plus locale shortcuts.
			if sub == "" or sub == "status" then
				printSubtitleStatus()
			elseif sub == "on" or sub == "off" or sub == "toggle" then
				setSubtitleEnabled(sub)
			elseif sub == "delay" then
				setSubtitleDelayValue(rest)
			elseif sub == "list" then
				T.Print("locales in pack: " .. localesText() .. "  current: " .. currentLocale())
			else
				selectLocale(sub)
			end
		end
	elseif cmd == "fps" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local arg = (arg or ""):lower()
		if arg == "on" or arg == "off" or arg == "toggle" then
			local value
			if arg == "toggle" then value = T.Settings.ToggleShowFps() else value = T.Settings.SetShowFps(arg == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("fps: " .. (value and "on" or "off"))
		elseif arg == "" or arg == "status" then
			T.Print("fps: " .. (T.Settings.GetShowFps() and "on" or "off"))
		else
			T.Print("usage: /fpttouhou fps [on|off|toggle]")
		end
	elseif cmd == "loginopen" or cmd == "openonlogin" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (arg or ""):lower()
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleOpenOnLogin() else value = T.Settings.SetOpenOnLogin(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("loginopen: " .. (value and "on" or "off"))
		elseif sub == "" or sub == "status" then
			T.Print("loginopen: " .. (T.Settings.GetOpenOnLogin() and "on" or "off"))
		else
			T.Print("usage: /fpttouhou loginopen [on|off|toggle]")
		end
	elseif cmd == "lowgfx" or cmd == "lowgraphics" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (arg or ""):lower()
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleAutoLowGfx() else value = T.Settings.SetAutoLowGfx(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("lowgfx: " .. (value and "on" or "off"))
		elseif sub == "probe" or sub == "diag" or sub == "diagnostics" then
			if not T.Settings.FormatLowGraphicsProbe then
				T.Print("lowgfx probe: unavailable")
			else
				local lines = T.Settings.FormatLowGraphicsProbe()
				for i = 1, #lines do T.Print(lines[i]) end
			end
		elseif sub == "" or sub == "status" then
			local active = T.Settings.IsLowGraphicsActive and T.Settings.IsLowGraphicsActive()
			T.Print("lowgfx: " .. (T.Settings.GetAutoLowGfx() and "on" or "off")
				.. (active and " (active)" or ""))
		else
			T.Print("usage: /fpttouhou lowgfx [on|off|toggle|status|probe]")
		end
	elseif cmd == "chatfullscreen" or cmd == "chatinfullscreen" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (arg or ""):lower()
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleShowChatFullscreen()
			else value = T.Settings.SetShowChatFullscreen(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("chatfullscreen: " .. (value and "on" or "off"))
		elseif sub == "" or sub == "status" then
			T.Print("chatfullscreen: " .. (T.Settings.GetShowChatFullscreen() and "on" or "off"))
		else
			T.Print("usage: /fpttouhou chatfullscreen [on|off|toggle|status]")
		end
	elseif cmd == "fullscreen" or cmd == "fs" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (arg or ""):lower()
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.TogglePlayFullscreen() else value = T.Settings.SetPlayFullscreen(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("fullscreen: " .. (value and "on" or "off"))
		elseif sub == "" or sub == "status" then
			T.Print("fullscreen: " .. (T.Settings.GetPlayFullscreen() and "on" or "off"))
		else
			T.Print("usage: /fpttouhou fullscreen [on|off|toggle|status]")
		end
	elseif cmd == "board" or cmd == "leaderboard" or cmd == "lb" then
		if not T.Leaderboard then T.Print("Leaderboard module is not loaded.") return end
		if not T.Play then T.Print("Play window module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		if sub == "status" then
			T.Print(T.Leaderboard.StatusLine("guild"))
			T.Print(T.Leaderboard.StatusLine("server"))
			return
		end
		if sub == "cancel" then
			if T.Play.CancelLeaderboardReplayFetch then
				local ok = T.Play.CancelLeaderboardReplayFetch()
				T.Print(ok and "Replay fetch cancelled." or "No active replay fetch.")
			else
				T.Print("Replay fetch cancel unavailable.")
			end
			return
		end
		if sub == "watch" or sub == "verify" or sub == "replay" or sub == "fetch" then
			local rank = 1
			if rest ~= "" then
				local n = tonumber(rest:match("^%s*(%S+)"))
				if not n or n ~= math.floor(n) or n < 1 then
					T.Print("usage: /fpttouhou board " .. sub .. " [row 1-10]")
					return
				end
				rank = math.floor(n)
			end
			local ok, info, msg = T.Play.WatchLeaderboardRow(rank)
			T.Print(tostring(msg or (ok and "Replay playback started." or ("Replay unavailable: " .. tostring(info)))))
			return
		end
		local which = nil
		local campaignBoard = false
		if sub == "guild" then which = "guild"
		elseif sub == "server" or sub == "channel" then which = "server"
		elseif sub == "campaign" or sub == "campaigns" then which = "guild"; campaignBoard = true
		elseif sub ~= "" then
			T.Print("usage: /fpttouhou board [guild|server|campaign|status|watch [row]|fetch [row]|cancel]")
			return
		end
		if T.Play.OpenLeaderboard(which, campaignBoard and { campaign = true } or nil) then
			local st = T.Play._GetLeaderboardState and T.Play._GetLeaderboardState() or {}
			T.Print("Leaderboard opened: " .. tostring(st.board or "guild") ..
				(campaignBoard and " Campaign" or "") ..
				" board (no backend; only players using the addon in your guild/custom channel appear; scores are client-reported; select a row and Watch/Fetch Replay to verify).")
		else
			T.Print("Could not open the leaderboard panel.")
		end
	elseif cmd == "shareboard" or cmd == "shareleaderboard" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (arg:lower():match("^%s*(%S*)") or "")
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleShareLeaderboard()
			else value = T.Settings.SetShareLeaderboard(sub == "on") end
			if T.Leaderboard and T.Leaderboard.OnShareChanged then T.Leaderboard.OnShareChanged() end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("shareboard: " .. (value and "on" or "off"))
		elseif sub == "" or sub == "status" then
			T.Print("shareboard: " .. (T.Settings.GetShareLeaderboard() and "on" or "off") ..
				" (off: no broadcasts, no REQ replies, cached entries still browsable)")
		else
			T.Print("usage: /fpttouhou shareboard [on|off|toggle|status]")
		end
	elseif cmd == "savewarn" then
		if not T.Settings or not T.SaveWarn then T.Print("Settings/save warning module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		if sub == "" or sub == "status" then
			local lines = T.SaveWarn.StatusLines()
			for i = 1, #lines do T.Print(lines[i]) end
		elseif sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleSaveWarn() else value = T.Settings.SetSaveWarn(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			if T.Play and T.Play.RefreshSaveWarnMarker then T.Play.RefreshSaveWarnMarker() end
			T.Print("save warnings: " .. (value and "on" or "off"))
		elseif sub == "limit" then
			local kb = tonumber(rest)
			local set = kb and T.Settings.SetSaveWarnLimitKB(kb)
			if not set then
				T.Print("usage: /fpttouhou savewarn limit <32-4096>")
				return
			end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print(string.format("save warnings limit: %d KB", set))
		else
			T.Print("usage: /fpttouhou savewarn [on|off|toggle|status|limit <32-4096>]")
		end
	elseif cmd == "framelock" or cmd == "fl" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local sub = (rawArg:match("^%s*(%S*)") or ""):lower()
		if sub == "on" or sub == "off" or sub == "toggle" then
			local value
			if sub == "toggle" then value = T.Settings.ToggleFrameLock()
			else value = T.Settings.SetFrameLock(sub == "on") end
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			T.Print("frame lock: " .. (value and "on" or "off"))
		elseif sub == "" or sub == "status" then
			local on = T.Settings.GetFrameLock()
			T.Print("frame lock: " .. (on and "on" or "off") ..
				(on and " (render once per 60 Hz simulation tick; slower displays render at their own frame rate)"
				or " (render every WoW client frame; display frame rate)"))
		else
			T.Print("usage: /fpttouhou framelock [on|off|toggle|status]")
		end
	elseif cmd == "settings" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if T.Play.OpenSettings() then
			T.Print("Settings panel opened (music, SFX, auto-open/close, open on login, FPS counter, frame lock, auto-low graphics, fullscreen, fullscreen chat toast, gamepad, subtitles, save warnings, leaderboard sharing and key remapping).")
		else
			T.Print("Could not open the settings panel.")
		end
	elseif cmd == "key" or cmd == "keys" then
		if not T.Settings then T.Print("Settings module is not loaded.") return end
		local action, key = arg:match("^%s*(%S*)%s*(%S*)")
		action = (action or ""):lower()
		key = key or ""
		if action == "" then
			local lines = {}
			for _, name in ipairs(T.Settings.KEY_ACTIONS) do
				lines[#lines + 1] = name .. "=" .. tostring(T.Settings.GetKey(name))
			end
			T.Print("Keys: " .. table.concat(lines, " "))
			T.Print("usage: /fpttouhou key <up|down|left|right|shoot|bomb|focus|pause> <key>")
		elseif not T.Settings.DEFAULTS[action] then
			T.Print("Unknown key action '" .. action .. "'. Use up, down, left, right, shoot, bomb, focus or pause.")
		elseif key == "" then
			local current = T.Settings.GetKey(action)
			T.Print("Key " .. action .. ": " .. current .. " (" .. T.Settings.KeyLabel(current) .. ")")
		elseif T.Settings.SetKey(action, key) then
			if T.Play and T.Play.RefreshSettings then T.Play.RefreshSettings() end
			local current = T.Settings.GetKey(action)
			T.Print("Key " .. action .. ": " .. current .. " (" .. T.Settings.KeyLabel(current) .. ")")
		else
			T.Print("Invalid key '" .. key .. "' for " .. action .. ". Use an accepted key name such as Z, X, C, V, B, SPACE, ENTER, TAB, LSHIFT, RSHIFT, LCTRL, UP/DOWN/LEFT/RIGHT or W/A/S/D.")
		end
	elseif cmd == "slots" or cmd == "saves" or cmd == "slot" then
		if not T.Save then T.Print("Save module is not loaded.") return end
		local sub, rest = rawArg:match("^%s*(%S*)%s*(.-)%s*$")
		sub = (sub or ""):lower()
		rest = rest or ""
		local db = rawget(_G, "FlightpathTouhouDB")
		local function stageExists(id)
			if T.Play and T.Play.HasStage then return T.Play.HasStage(id) end
			return true
		end
		local function activeIndex()
			local list = T.Save.ListSlots(db, stageExists)
			for i = 1, #list do
				if list[i].active then return i end
			end
			return 1
		end
		local function summaryFor(save)
			if T.Play and T.Play.SummarizeSave then return T.Play.SummarizeSave(save) end
			return save and "saved run" or "empty"
		end
		if sub == "" or sub == "list" or sub == "info" then
			local list = T.Save.ListSlots(db, stageExists)
			T.Print("Save slots (" .. #list .. ", max " .. tostring(T.Save.MAX_SLOTS) ..
				") - /fpttouhou slots select N")
			for i = 1, #list do
				local s = list[i]
				local tag = s.active and "active" or "inactive"
				local desc = s.hasSave and summaryFor(s.save) or "empty"
				T.Print(string.format("%d. [%s] %s - %s", i, tag, s.name, desc))
			end
		elseif sub == "new" or sub == "create" or sub == "add" then
			local info, err
			if T.Play and T.Play.CreateSaveSlot then
				info, err = T.Play.CreateSaveSlot(rest)
			else
				info, err = T.Save.CreateSlot(db, rest, stageExists)
			end
			if info then
				T.Print("Created save slot " .. info.index .. " [" .. info.name .. "] (active).")
			else
				T.Print("Could not create save slot: " .. tostring(err or "unknown error") .. ".")
			end
		elseif sub == "select" or sub == "use" or sub == "switch" then
			local n = tonumber(rest:match("^%s*(%S+)"))
			if not n then T.Print("usage: /fpttouhou slots select N") return end
			n = math.floor(n)
			local info, err
			if T.Play and T.Play.SelectSaveSlot then
				info, err = T.Play.SelectSaveSlot(n)
			else
				info, err = T.Save.SelectSlot(db, n, stageExists)
			end
			if info then
				T.Print("Active save slot: " .. info.index .. " [" .. info.name .. "] - " .. summaryFor(info.save) .. ".")
			else
				T.Print("Could not select save slot " .. tostring(n) .. ": " .. tostring(err) .. ".")
			end
		elseif sub == "rename" or sub == "name" or sub == "label" then
			local first, tail = rest:match("^%s*(%S+)%s*(.-)%s*$")
			local idx, newName
			local numeric = tonumber(first)
			if numeric ~= nil then
				idx = math.floor(numeric)
				newName = tail or ""
			else
				idx = activeIndex()
				newName = rest or ""
			end
			local info, err
			if T.Play and T.Play.RenameSaveSlot then
				info, err = T.Play.RenameSaveSlot(idx, newName)
			else
				info, err = T.Save.RenameSlot(db, idx, newName, stageExists)
			end
			if info then
				T.Print("Save slot " .. info.index .. " renamed to [" .. info.name .. "].")
			else
				T.Print("Could not rename save slot " .. tostring(idx) .. ": " .. tostring(err) .. ".")
			end
		elseif sub == "delete" or sub == "remove" or sub == "del" then
			local n = tonumber(rest:match("^%s*(%S+)")) or activeIndex()
			n = math.floor(n)
			local removed, err
			if T.Play and T.Play.DeleteSaveSlot then
				removed, err = T.Play.DeleteSaveSlot(n)
			else
				removed, err = T.Save.DeleteSlot(db, n, stageExists)
			end
			if removed then
				T.Print("Save slot " .. n .. " [" .. removed.name .. "] deleted" ..
					(removed.active and " (was active)" or "") .. ".")
			else
				T.Print("Could not delete save slot " .. tostring(n) .. ": " .. tostring(err) .. ".")
			end
		elseif sub == "clear" then
			local n = tonumber(rest:match("^%s*(%S+)")) or activeIndex()
			n = math.floor(n)
			local before = T.Save.GetSlot(db, n, stageExists)
			local info, err
			if T.Play and T.Play.ClearSaveSlot then
				info, err = T.Play.ClearSaveSlot(n)
			else
				local ok
				ok, err = T.Save.ClearSlot(db, n, stageExists)
				if ok then info = T.Save.GetSlot(db, n, stageExists) end
			end
			if info then
				T.Print("Save slot " .. n .. " [" .. tostring(before and before.name or info.name) .. "] cleared.")
			else
				T.Print("Could not clear save slot " .. tostring(n) .. ": " .. tostring(err) .. ".")
			end
		elseif sub == "panel" then
			if T.Play and T.Play.OpenSaveSlots and T.Play.OpenSaveSlots() then
				T.Print("Save slots panel opened.")
			else
				T.Print("Could not open the save slots panel.")
			end
		else
			T.Print("usage: /fpttouhou slots [list|panel|new [name]|select N|rename N [name]|delete N|clear [N]]")
		end
	elseif cmd == "save" then
		if not T.Save then T.Print("Save module is not loaded.") return end
		if arg == "clear" or arg == "discard" then
			T.Save.Clear(rawget(_G, "FlightpathTouhouDB"))
			if T.Play and T.Play.RefreshMenu then T.Play.RefreshMenu() end
			if T.Play and T.Play.RefreshSaveSlots then T.Play.RefreshSaveSlots() end
			T.Print("Saved run cleared.")
		else
			if T.Play and T.Play.DescribeSave then
				T.Print(T.Play.DescribeSave())
			else
				T.Print("No saved run.")
			end
		end
	elseif cmd == "resume" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if T.Play.ResumeSavedRun and T.Play.ResumeSavedRun() then
			T.Print("Resumed saved run.")
		else
			T.Print("No compatible saved run.")
		end
	elseif cmd == "continue" then
		if not T.Play or not T.Play.Continue then T.Print("Play window module is not loaded.") return end
		if T.Play.Continue() then
			local n = T.Play.GetContinueCount and T.Play.GetContinueCount() or 0
			T.Print("Continued with 3 lives. Continues used: " .. tostring(n) .. ". Continued - score does not count.")
		else
			T.Print("No practice game over to continue (Continue is only available on practice runs).")
		end
	elseif cmd == "debug" then
		if not T.Flight then T.Print("Flight integration module is not loaded.") return end
		local mode = arg:match("^taxi%s+(%S+)")
		if mode == "on" then
			T.Flight.SetDebugTaxi(true)
			T.Print("debug taxi: on (simulated flight started)")
		elseif mode == "off" then
			T.Flight.SetDebugTaxi(false)
			T.Print("debug taxi: off (simulated flight ended)")
		elseif mode == "auto" then
			T.Flight.SetDebugTaxi(nil)
			T.Print("debug taxi: auto (using UnitOnTaxi)")
		else
			T.Print("usage: /fpttouhou debug taxi on|off|auto")
		end
	elseif cmd == "perf" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if arg:lower() == "reset" then
			if T.Play.ResetPerf then T.Play.ResetPerf() end
			T.Print("Render perf counters reset.")
		elseif T.Play.GetPerfSummary then
			T.Print(T.Play.GetPerfSummary())
		end
	elseif cmd == "mem" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if T.Play.GetMemSummary then
			local collect = arg == "collect" or (T.Play.IsShown and not T.Play.IsShown())
			T.Print(T.Play.GetMemSummary(collect))
		else
			T.Print(T.Play.GetGCSummary())
		end
	elseif cmd == "gc" then
		if not T.Play then T.Print("Play window module is not loaded.") return end
		if arg == "" or arg == "status" then
			T.Print(T.Play.GetGCSummary())
		elseif arg == "now" then
			local ok, msg = T.Play.RunGC("command")
			if ok then
				T.Print("Closed-window GC ran.")
				T.Print(T.Play.GetGCSummary())
			else
				T.Print(msg or "Close the play window before running GC.")
			end
		else
			local seconds = tonumber(arg)
			if not seconds then
				T.Print("usage: /fpttouhou gc [status|now|<seconds>]")
				return
			end
			local set, err = T.Play.SetGCDelay(seconds)
			if not set then T.Print(err or "Invalid GC delay.") return end
			T.Print(string.format("Closed-window GC delay set to %gs.", set))
		end
	elseif cmd == "help" then
		T.Print("/fpttouhou - show or hide the Stage 1 data-check window")
		T.Print("/fpttouhou open|close|status - control or inspect the local data pack (close also closes the play window and saves)")
		T.Print("/fpttouhou play [N] - open the playable preview window for stage N (also /fptplay [N])")
		T.Print("/fpttouhou stage [N] - select an imported stage (e.g. /fpttouhou stage 2)")
		T.Print("/fpttouhou shot [reimua|reimub|marisaa|marisab] - select character/shot type")
		T.Print("/fpttouhou character [reimu|marisa] - select character (keeps shot letter)")
		T.Print("/fpttouhou difficulty [easy|normal|hard|lunatic] - select difficulty for Stages 1-6")
		T.Print("/fpttouhou mode [arcade|campaign] - select run mode (Campaign plays Stages 1-6 in sequence)")
		T.Print("/fpttouhou practice on|off - independent practice toggle (Stages 1-6): unranked runs (no leaderboard/high scores, no saved run, clears do not unlock Extra)")
		T.Print("/fpttouhou extra [unlock|lock|status] - Stage 7 (Extra) unlock state")
		T.Print("/fpttouhou autoopen on|off - open the Stage 1 card automatically when a taxi flight starts")
		T.Print("/fpttouhou autoclose on|off - close on landing (off leaves the paused card open)")
		T.Print("/fpttouhou loginopen [on|off|toggle] - open the play window automatically at game start/login (default on)")
		T.Print("/fpttouhou music on|off - toggle stage/boss BGM (also in the Settings panel)")
		T.Print("/fpttouhou musicroom [list|play N|stop] - open the music room or play one of the 14 stage/boss tracks (also /fpttouhou music room)")
		T.Print("/fpttouhou ending [list|stage6|extra|play <end00..end11|staff00>|next|prev|close] - real ending list/playback (endings from your own game copy)")
		T.Print("/fpttouhou sfx on|off - toggle sound effects (also in the Settings panel)")
		T.Print("/fpttouhou fps [on|off|toggle] - toggle the in-game FPS counter (also in the Settings panel)")
		T.Print("/fpttouhou framelock [on|off|toggle|status] - lock visual rendering to the 60 Hz simulation tick (default off = render every client frame; also in Settings)")
		T.Print("/fpttouhou gamepad [on|off|toggle|status] - native WoW gamepad controls (default on); status dumps C_GamePad/device/button names/sticks")
		T.Print("/fpttouhou gamepad deadzone <0.10-0.80> - left-stick deadzone (default 0.35)")
		T.Print("/fpttouhou gamepad rumble [on|off|toggle|status|intensity <0.05-1.0>] - small Low-channel rumble while shooting (default on, 0.20)")
		T.Print("/fpttouhou gamepad enable - set the client GamePadEnable cvar to 1 (explicit command only; may need a UI reload)")
		T.Print("/fpttouhou locale [list|off|<code>] - list or select the dialogue translation overlay locale from the data pack (also in Settings)")
		T.Print("/fpttouhou subtitle [on|off|toggle|status|delay <0.0-3.0>] - toggle/delay the localized subtitle overlay (default delay 0.40s)")
		T.Print("/fpttouhou fullscreen [on|off|toggle|status] - fullscreen play window filling UIParent with aspect-preserving letterbox bars (also in the Settings panel)")
		T.Print("/fpttouhou chatfullscreen [on|off|toggle|status] - compact fading chat toast while fullscreen (default on)")
		T.Print("/fpttouhou lowgfx [on|off|toggle|probe] - temporarily lower WoW graphics while the play window is open (also in the Settings panel); probe prints candidate CVar state")
		T.Print("/fpttouhou board [guild|server|campaign|status|watch [row]|fetch [row]|cancel] - open the in-game leaderboard panel (Guild/Server tabs incl. Campaign board), watch/fetch/cancel an entry's replay to verify its score, or print status; no backend, cached peers only")
		T.Print("/fpttouhou shareboard [on|off|toggle|status] - opt in/out of broadcasting your best scores and answering leaderboard requests (also in Settings)")
		T.Print("/fpttouhou savewarn [on|off|toggle|status|limit <32-4096>] - SavedVariables data-loss warnings (default on, 256 KB limit; status shows dirty flag, size estimate and counts)")
		T.Print("/fpttouhou settings - open the Settings panel (toggles + FPS counter + frame lock + auto-low graphics + fullscreen + gamepad + subtitles + save warnings + leaderboard sharing + key remap)")
		T.Print("/fpttouhou key [action] [key] - show or remap up/down/left/right/shoot/bomb/focus/pause")
		T.Print("/fpttouhou save [clear] - show or clear the active save slot's mid-stage checkpoint run")
		T.Print("/fpttouhou slots [list|new [name]|select N|rename N [name]|delete N|clear [N]|panel] - manage named run-save slots (also /fpttouhou slots panel)")
		T.Print("/fpttouhou resume - resume the active save slot's saved run from its saved point")
		T.Print("/fpttouhou scores [shot] [difficulty|clear] - show high scores + practice bests, or clear them")
		T.Print("/fpttouhou name [name] - show or set the high-score player name (max 8 chars)")
		T.Print("/fpttouhou replay [list|play [N]|info [N]|export [N]|import <FPTR1:...>|rename N [name]|delete N|stop|clear] - inspect, export/import, name, delete or play recorded replays (also /fpttouhou replays for the panel)")
		T.Print("/fpttouhou perf [reset] - print or reset deterministic render performance counters")
		T.Print("/fpttouhou mem - print retained memory/Lua KB/frame/region/pool counters (closed window also forces GC)")
		T.Print("/fpttouhou gc [status|now|<seconds>] - closed-window release counters (release is immediate on close; <seconds> sets optional follow-up collect grace, default 0s)")
		T.Print("/fpttouhou continue - continue from a practice Game Over card in place with 3 lives (practice continued runs stay unranked)")
		T.Print("/fpttouhou debug taxi on|off|auto - simulate a taxi flight for testing")
		T.Print("/fpttouhou selftest - run real Stage 1 Sub0/Sub4 bytecode through the Lua ECL VM")
		T.Print("/fpttouhou simtest - run the full Stage 1 timeline + enemy simulation headlessly (16000 ticks, Normal)")
		T.Print("/fpttouhou combattest - run enemy bullets, player hit/graze, all four shot types, bombs, drops and score checks")
		T.Print("The data pack is generated locally by tools/extract_data.py; it is never distributed.")
	else
		T.Print("Unknown command '" .. cmd .. "'. Use /fpttouhou help.")
	end
end

local function maybeAutoShow()
	if shownOnce or not initialized then return end
	if T.Settings and T.Settings.GetOpenOnLogin and not T.Settings.GetOpenOnLogin() then
		return
	end
	shownOnce = true
	-- The default window is the play stage-select menu. The Stage 1 data/time
	-- import-check window remains available through /fpttouhou.
	if T.Play and T.Play.Open and T.Play.Open() then
		T.Print("Flightpath Touhou ready - pick a stage below. /fpttouhou opens the data pack check, /fptbench the rendering benchmark.")
		return
	end
	if Stage1 and Stage1.Show(true) then
		T.Print("Stage 1 data pack loaded. This is the import check; type /fptbench for the rendering benchmark.")
		return
	end
	T.UI.Layout()
	T.UI.Show()
	T.Print("Rendering benchmark loaded. Click Run suite in the window, or type /fptbench run. Do not alt-tab during a run.")
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_LOGOUT")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		if name ~= ADDON_NAME then return end
		if T.SaveWarn and T.SaveWarn.BeginBoot then T.SaveWarn.BeginBoot() end
		ensureDB()
		-- A pending auto-low-graphics snapshot can survive a /reload or crash;
		-- restore the saved originals before anything can lower them again.
		if T.Settings and T.Settings.RestorePendingLowGraphics then T.Settings.RestorePendingLowGraphics() end
		-- Persisted data starts clean at boot; subsequent mutations mark dirty.
		if T.SaveWarn and T.SaveWarn.Reset then T.SaveWarn.Reset() end
		initialized = true
		if T.Flight and T.Flight.Init then T.Flight.Init() end
	elseif event == "PLAYER_LOGIN" then
		maybeAutoShow()
	elseif event == "PLAYER_ENTERING_WORLD" then
		if Bench.IsRunning() then
			Bench.Shutdown("entered world / loading screen")
			refreshLabels(true)
		end
		maybeAutoShow()
	elseif event == "PLAYER_LOGOUT" then
		if Bench.IsRunning() then
			Bench.Shutdown("logout")
			refreshLabels(true)
		end
		if T.Settings and T.Settings.RestoreLowGraphics then T.Settings.RestoreLowGraphics() end
		if T.Play and T.Play.StopRumble then T.Play.StopRumble() end
		if T.Leaderboard and T.Leaderboard.OnLogout then T.Leaderboard.OnLogout() end
	elseif event == "PLAYER_REGEN_DISABLED" then
		if Bench.IsRunning() then
			Bench.Shutdown("entered combat")
			refreshLabels(true)
		end
	end
end)

SLASH_FPTBENCH1 = "/fptbench"
SLASH_FPTBENCH2 = "/fptb"
SlashCmdList["FPTBENCH"] = function(message)
	handleCommand(message)
end

SLASH_FPTTOUHOU1 = "/fpttouhou"
SLASH_FPTTOUHOU2 = "/fptt"
SlashCmdList["FPTTOUHOU"] = function(message)
	if not T.Stage1 then
		T.Print("Stage 1 module did not load.")
		return
	end
	stage1Command(message)
end

SLASH_FPTPLAY1 = "/fptplay"
SlashCmdList["FPTPLAY"] = function(message)
	if not T.Play then T.Print("Play window module is not loaded.") return end
	local id = tonumber(tostring(message or ""):match("^%s*(%d+)%s*$"))
	if id then
		if T.Play.SetStage(id) then
			T.Play.Open()
		elseif id >= 7 and T.Play.HasStage and T.Play.HasStage(id)
			and T.Play.IsExtraUnlocked and not T.Play.IsExtraUnlocked() then
			T.Print("Stage " .. id .. " (Extra) is locked. Clear Stage 6 in Arcade on Normal, Hard or Lunatic without continues, or use /fpttouhou extra unlock.")
		else
			T.Print("Stage " .. id .. " is not in the local data pack.")
		end
		return
	end
	T.Play.Toggle()
end
