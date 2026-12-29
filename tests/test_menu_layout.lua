-- 0.32.0 menu card layout/z-order and English stage display titles.
-- Mock render checks: opaque card panel over hidden HUD/help, non-overlapping
-- description/buttons/selectors, fitted long stage labels between Prev/Next.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: menu_layout (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local T, Play, Settings = env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.5.4", "addon version")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu auto-shows at login")

local function overlaps(a, b)
	return a.left < b.right and b.left < a.right and a.top > b.bottom and b.top > a.bottom
end

local function inventory()
	local names = {
		"title", "sub", "scoreCaption", "score", "high", "lives", "power",
		"graze", "boss", "spell", "hint1", "hint2", "hint3", "hint4",
	}
	return names
end

-- ------------------------------------------------------------ menu visibility/z-order
local hud = Play._GetHud()
for _, key in ipairs(inventory()) do
	H.check(hud[key] ~= nil, "HUD widget exists: " .. key)
	H.check(not hud[key]:IsShown(), "HUD/help widget hidden behind menu card: " .. key)
end
local backdrop = Play._GetOverlayBackdrop()
H.check(backdrop ~= nil and backdrop:IsShown(), "card backdrop shown")
H.check(backdrop.color ~= nil and backdrop.color[4] >= 0.999, "card backdrop is opaque")
H.check(backdrop.parent ~= nil and backdrop.parent:IsShown(), "overlay frame shown")
H.check(backdrop.parent:GetFrameLevel() > hud.title.parent:GetFrameLevel(),
	"card overlay level is above the playfield/HUD layer")
H.check(hud.hint1._text ~= nil and hud.hint1._text ~= "", "HUD hints still populated (just hidden)")

-- ------------------------------------------------------------ layout geometry
local layout = Play._GetOverlayLayout()
H.check(layout.desc.bottom > layout.buttons.resume.top,
	"help/description block sits above Start button with a gap")
local buttonRects = layout.buttons
for name, rect in pairs(buttonRects) do
	H.check(not overlaps(layout.desc, rect), "description block does not overlap button: " .. name)
end
local order = {}
for name in pairs(buttonRects) do order[#order + 1] = name end
table.sort(order)
for i = 1, #order do
	for j = i + 1, #order do
		local a, b = buttonRects[order[i]], buttonRects[order[j]]
		-- Restart/Continue/View Ending intentionally share the second slot.
		local sameSlot = (order[i] == "restart" or order[i] == "continue" or order[i] == "continueRun" or order[i] == "ending")
			and (order[j] == "restart" or order[j] == "continue" or order[j] == "continueRun" or order[j] == "ending")
		if not sameSlot then
			H.check(not overlaps(a, b), "card buttons do not overlap: " .. order[i] .. "/" .. order[j])
		end
	end
end
H.check(not overlaps(layout.stageLabel, buttonRects.stagePrev), "stage label clears Prev button")
H.check(not overlaps(layout.stageLabel, buttonRects.stageNext), "stage label clears Next button")
H.check(layout.stageLabelWidthUsed <= layout.stageLabelWidth, "stage label fits its box")
H.check(layout.titleWidthUsed <= 600, "title fits card width")
H.check(layout.descLines <= layout.descMaxLines,
	"menu description wraps within its fixed box (" .. tostring(layout.descLines) .. "/" .. tostring(layout.descMaxLines) .. ")")

-- Actual widget points/sizes match the tested layout rectangles.
local buttons = Play._GetButtons()
local function widgetRect(btn)
	local p = btn.points[#btn.points]
	return { left = p.x - btn.w / 2, right = p.x + btn.w / 2, top = p.y + btn.h / 2, bottom = p.y - btn.h / 2 }
end
local startRect = widgetRect(buttons.resume)
for _, k in ipairs({ "left", "right", "top", "bottom" }) do
	H.near(startRect[k], layout.buttons.resume[k], 0.01, "Start button matches layout " .. k)
end
-- Desc font-string is anchored TOP with fixed width/height; check via overlay layout hook.
local descRaw = layout.desc
H.near(descRaw.top - descRaw.bottom, layout.descHeight, 0.01, "description box has fixed height")
H.near(descRaw.right - descRaw.left, layout.descWidth, 0.01, "description box has fixed width")

-- Starting play brings the HUD back and hides the card; pausing hides it again.
buttons.resume:Click()
H.eq(Play._GetPhase(), "playing", "Start begins play")
for _, key in ipairs(inventory()) do
	H.check(hud[key]:IsShown(), "HUD/help visible during play: " .. key)
end
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused")
for _, key in ipairs(inventory()) do
	H.check(not hud[key]:IsShown(), "HUD/help hidden behind pause card: " .. key)
end
Play.Resume()
H.eq(Play._GetPhase(), "playing", "resumed")
H.check(hud.score:IsShown() and hud.hint1:IsShown(), "HUD/help restored after resume")
Play.Close()
H.check(Play.Open(), "reopen menu")
H.eq(Play._GetPhase(), "menu", "menu phase after reopen")

-- ------------------------------------------------------------ long English stage titles
H.check(Play.SetStage(5), "select Stage 5")
H.eq(Play._GetOverlayTitle(), "STAGE 5  -  AN ELEGANT SERVANT FOR THE SCARLET MOON", "Stage 5 English menu title")
H.eq(Play._GetStageLabel(), "Stage 5 of 6  -  An Elegant Servant for the Scarlet Moon", "Stage 5 English selector label")
local stage5Desc = Play._GetOverlayDesc()
H.contains(stage5Desc, "An Elegant Servant for the Scarlet Moon", "Stage 5 menu description uses English title")
H.check(not stage5Desc:find("紅い月", 1, true), "Stage 5 description has no Japanese title")
layout = Play._GetOverlayLayout()
H.check(layout.stageLabelWidthUsed <= layout.stageLabelWidth, "Stage 5 label fits between Prev/Next")
H.check(not overlaps(layout.stageLabel, layout.buttons.stagePrev), "Stage 5 label clears Prev")
H.check(not overlaps(layout.stageLabel, layout.buttons.stageNext), "Stage 5 label clears Next")
H.check(layout.descLines <= layout.descMaxLines, "Stage 5 description fits its box")

H.check(Play.SetStage(6), "select Stage 6")
H.eq(Play._GetOverlayTitle(), "STAGE 6  -  RAIN OF BLOOD OVER ELYSIUM", "Stage 6 English menu title")
H.eq(Play._GetStageLabel(), "Stage 6 of 6  -  Rain of Blood over Elysium", "Stage 6 English selector label")
local stage6Desc = Play._GetOverlayDesc()
H.contains(stage6Desc, "Rain of Blood over Elysium", "Stage 6 menu description uses English title")
H.check(not stage6Desc:find("エリュシオン", 1, true), "Stage 6 description has no Japanese title")

-- Other stages keep the short English display style.
H.check(Play.SetStage(1), "select Stage 1")
H.eq(Play._GetStageLabel(), "Stage 1 of 6  -  Mystic Flier", "Stage 1 short title preserved")
H.check(Play.SetStage(4), "select Stage 4")
H.eq(Play._GetStageLabel(), "Stage 4 of 6  -  Save the mind.", "Stage 4 short title preserved")
H.check(Play.SetStage(2), "select Stage 2")
H.eq(Play._GetStageLabel(), "Stage 2 of 6  -  Water Magus", "Stage 2 short title preserved")
H.check(Play.SetStage(3), "select Stage 3")
H.eq(Play._GetStageLabel(), "Stage 3 of 6  -  Scarlet Land", "Stage 3 short title preserved")
Play.SetExtraUnlocked(true)
H.check(Play.SetStage(7), "select Stage 7")
H.eq(Play._GetOverlayTitle(), "STAGE 7  -  SISTER OF SCARLET", "Stage 7 short title preserved")

-- Extra clear opens the real ending list with the no-ending-file note
-- (original Extra clears return to the result screen).
H.check(Play.OpenEnding("extra"), "open extra ending list")
local eb = Play._GetEndingButtons()
H.contains(eb.note:GetText(), "no ending file", "extra ending list notes result-screen-only route")
H.contains(eb.body:GetText(), "end00", "ending list lists real ending scripts")
H.check(not eb.body:GetText():find("Approximated", 1, true), "ending list is not the old approximate card")
Play.CloseEnding()

-- ------------------------------------------------------------ fitting + worst-case wrap
local long = "Stage 5 of 6  -  An Elegant Servant for the Scarlet Moon with an extremely long suffix"
local fitted = Play._FitText(long, 200, "GameFontNormal")
H.check(#fitted < #long and fitted:sub(-3) == "...", "long text is ellipsized")
H.check(Play._MeasureText(fitted, "GameFontNormal") <= 200, "ellipsized text fits width")
H.eq(Play._FitText("Short", 200, "GameFontNormal"), "Short", "short text is unchanged")

-- Menu with practice toggle + saved run + Extra unlocked uses the full text set
-- and still wraps within the fixed description box.
Settings.SetPractice(true)
Play.SetStage(1)
Play.RefreshMenu()
H.contains(Play._GetOverlayDesc(), "[Practice ON", "practice line present")
H.contains(Play._GetOverlayDesc(), "[Arcade mode", "arcade mode line still present with practice")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "start practice run for save test")
Play.Pause("paused")
Play.Close()
H.check(Play.Open(), "reopen menu with save")
H.eq(Play._GetPhase(), "menu", "menu with save")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 1", "saved run line present")
layout = Play._GetOverlayLayout()
H.check(layout.descLines <= layout.descMaxLines,
	"full menu description wraps within box (" .. tostring(layout.descLines) .. "/" .. tostring(layout.descMaxLines) .. ")")
H.check(layout.desc.bottom > layout.buttons.resume.top, "full description still above Start")
for _, key in ipairs(inventory()) do
	H.check(not hud[key]:IsShown(), "HUD hidden in full menu: " .. key)
end

H.finish("menu_layout")
