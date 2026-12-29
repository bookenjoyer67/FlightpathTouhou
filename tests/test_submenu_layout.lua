-- 0.34.0 submenu layout/visibility: while Settings, Replays, Music or Ending is
-- open the main menu card widgets are hidden, the submenu panel is opaque,
-- raised above the card and sized to its content; closing via Back/Close or
-- the footer toggle restores the main card exactly. Scores/name are chat
-- commands only (no overlay panel).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: submenu_layout (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local T, Play = env.T, env.T.Play
H.eq(T.VERSION, "1.6.0", "addon version")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu auto-shows at login")

local MAIN_KEYS = {
	"menuHeader", "menuBadge", "title", "desc", "resume", "restart", "continue",
	"endingCard", "close", "stageLabel", "stagePrev", "stageNext",
	"shotLabel", "shotPrev", "shotNext", "diffLabel", "diffPrev", "diffNext",
	"practice",
}

local function snapshotMain()
	local out = {}
	local main = Play._GetMainCardWidgets()
	for _, key in ipairs(MAIN_KEYS) do
		local w = main[key]
		H.check(w ~= nil, "main card widget exists: " .. key)
		out[key] = w ~= nil and w:IsShown() or false
	end
	return out
end

local function assertMainHidden(label)
	local main = Play._GetMainCardWidgets()
	for _, key in ipairs(MAIN_KEYS) do
		local w = main[key]
		H.check(w ~= nil and not w:IsShown(), label .. ": main card widget hidden: " .. key)
	end
end

local function assertRestored(before, label)
	local main = Play._GetMainCardWidgets()
	for _, key in ipairs(MAIN_KEYS) do
		local w = main[key]
		H.check(w:IsShown() == before[key], label .. ": main card widget restored: " .. key)
	end
end

local function overlaps(a, b)
	return a.left < b.right and b.left < a.right and a.top > b.bottom and b.top > a.bottom
end

-- Rect of a centered widget relative to its panel center (mock points).
local function centeredRect(w, h)
	local p = w.points and w.points[#w.points]
	local x, y = (p and p.x or 0), (p and p.y or 0)
	local ww = w.w or w:GetWidth()
	local hh = h or w.h or 0
	return { left = x - ww / 2, right = x + ww / 2, top = y + hh / 2, bottom = y - hh / 2 }
end

local function checkPanel(name, panel, extraWidgets, extraRects)
	H.check(panel ~= nil and panel:IsShown(), name .. ": panel shown")
	local layout = Play._GetSubmenuLayout()[name]
	H.check(layout ~= nil, name .. ": layout entry exists")
	H.eq(panel.submenuW, layout.w, name .. ": panel width matches layout")
	H.eq(panel.submenuH, layout.h, name .. ": panel height matches layout")
	H.eq(panel:GetWidth(), layout.w, name .. ": panel frame width set")
	H.eq(panel:GetHeight(), layout.h, name .. ": panel frame height set")
	local overlay = Play._GetOverlayBackdrop().parent
	H.eq(panel.parent, overlay, name .. ": panel parented to card overlay")
	H.check(panel:GetFrameLevel() > overlay:GetFrameLevel(),
		name .. ": panel frame level is above the main card")
	local bg = panel.bg
	H.check(bg ~= nil, name .. ": panel has a background")
	H.check(bg.allPoints == panel, name .. ": background fills panel")
	H.check(bg.color ~= nil and bg.color[4] >= 0.999, name .. ": panel background is opaque")
	-- Panel is centered on the overlay and fits inside the 640x480 view.
	H.check(layout.w <= 640 and layout.h <= 480, name .. ": panel fits inside the view")
	local p = panel.points[#panel.points]
	H.eq(p.point, "CENTER", name .. ": panel centered")
	H.eq(p.x, 0, name .. ": panel center x")
	H.eq(p.y, 0, name .. ": panel center y")
	-- Every panel widget fits inside the opaque background bounds.
	local halfW, halfH = layout.w / 2, layout.h / 2
	local rects = {}
	for i = 1, #extraWidgets do
		local w = extraWidgets[i]
		H.check(w ~= nil, name .. ": widget exists")
		local r = centeredRect(w, w.h or 18)
		H.check(r.left >= -halfW and r.right <= halfW, name .. ": widget fits panel width")
		H.check(r.top <= halfH and r.bottom >= -halfH, name .. ": widget fits panel height")
		rects[#rects + 1] = r
	end
	for i = 1, #(extraRects or {}) do
		local r = extraRects[i]()
		H.check(r.left >= -halfW and r.right <= halfW, name .. ": extra widget fits panel width")
		H.check(r.top <= halfH and r.bottom >= -halfH, name .. ": extra widget fits panel height")
	end
	for i = 1, #rects do
		for j = i + 1, #rects do
			H.check(not overlaps(rects[i], rects[j]),
				name .. ": panel buttons do not overlap (" .. i .. "/" .. j .. ")")
		end
	end
end

-- ------------------------------------------------------------ menu -> each submenu
local before = snapshotMain()
H.check(before.title and before.desc and before.resume and before.stageLabel
	and before.stagePrev and before.shotLabel and before.diffLabel and before.practice,
	"main menu card widgets visible in menu")
H.check(not before.endingCard, "View Ending hidden on stage menu")

-- Settings
H.check(Play.OpenSettings(), "open settings")
local sb = Play._GetSettingsButtons()
local panels = Play._GetSubmenuPanels()
H.check(sb.gamepadRumble ~= nil, "settings has Rumble toggle row")
H.eq(sb.gamepadRumble.label:GetText(), "Rumble: On", "Rumble toggle label default On")
H.check(sb.saveWarn ~= nil, "settings has Save warnings toggle row")
H.eq(sb.saveWarn.label:GetText(), "Save warnings: On", "Save warnings toggle label default On")
H.check(sb.frameLock ~= nil, "settings has Frame lock 60 Hz toggle row")
H.eq(sb.frameLock.label:GetText(), "Frame lock 60 Hz: Off", "Frame lock toggle label default Off")
assertMainHidden("settings")
H.check(not Play.IsReplaysOpen() and not Play.IsMusicRoomOpen() and not Play.IsEndingOpen(),
	"opening settings closes other submenus")
checkPanel("settings", panels.settings,
	{ sb.music, sb.sfx, sb.autoOpen, sb.autoClose, sb.openOnLogin, sb.showFps, sb.autoLowGfx, sb.playFullscreen, sb.frameLock, sb.showChatFullscreen, sb.gamepad, sb.gamepadRumble, sb.subtitles, sb.saveWarn, sb.shareLeaderboard, sb.resetKeys, sb.back },
	{
		function() return centeredRect(sb.keyPrev("up"), 16) end,
		function() return centeredRect(sb.keyNext("pause"), 16) end,
		function() return centeredRect({ points = sb.keyValue("left").points, w = 86, h = 16 }) end,
		function() return centeredRect(sb.title, 22) end,
	})
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "Back closes settings")
assertRestored(before, "after closing settings with Back")

-- Replays
H.check(Play.OpenReplays(), "open replays")
local rb = Play._GetReplayButtons()
assertMainHidden("replays")
checkPanel("replays", panels.replays,
	{ rb.prev, rb.next, rb.play, rb.clear, rb.delete, rb.rename, rb.back, rb.nameInput },
	{
		function() return centeredRect(rb.title, 22) end,
		function() return centeredRect(rb.nameLabel, 18) end,
		function() return centeredRect(rb.desc, 110) end,
		function() return centeredRect(rb.count, 18) end,
	})
Play.CloseReplays()
assertRestored(before, "after CloseReplays")

-- Music
H.check(Play.OpenMusicRoom(), "open music room")
local mb = Play._GetMusicButtons()
assertMainHidden("music")
checkPanel("music", panels.music,
	{ mb.prev, mb.next, mb.play, mb.back },
	{
		function() return centeredRect(mb.title, 22) end,
		function() return centeredRect(mb.desc, 110) end,
		function() return centeredRect(mb.count, 18) end,
	})
mb.back:Click()
H.check(not Play.IsMusicRoomOpen(), "Back closes music room")
assertRestored(before, "after closing music room with Back")

-- Ending
H.check(Play.OpenEnding(), "open ending list")
local eb = Play._GetEndingButtons()
assertMainHidden("ending")
checkPanel("ending", panels.ending,
	{ eb.prev, eb.next, eb.play, eb.back },
	{
		function() return centeredRect(eb.title, 22) end,
		function() return centeredRect(eb.pageTitle, 22) end,
		function() return centeredRect(eb.body, 120) end,
		function() return centeredRect(eb.counter, 18) end,
		function() return centeredRect(eb.note, 30) end,
	})
eb.back:Click()
H.check(not Play.IsEndingOpen(), "Back closes ending")
assertRestored(before, "after closing ending with Back")

-- Leaderboard (0.71.0): opaque raised panel with Guild/Server tabs, cached
-- peer rows and status line; the main card is hidden while it is open.
H.check(Play.OpenLeaderboard("guild"), "open leaderboard")
local bb = Play._GetLeaderboardButtons()
assertMainHidden("board")
local boardWidgets = {
	bb.tabGuild, bb.tabServer, bb.stagePrev, bb.stageNext, bb.stageLabel,
	bb.diffPrev, bb.diffNext, bb.diffLabel, bb.pagePrev, bb.pageNext,
	bb.pageLabel, bb.watch, bb.refresh, bb.share, bb.back, bb.status, bb.note,
}
for i = 1, #bb.rows do boardWidgets[#boardWidgets + 1] = bb.rows[i] end
checkPanel("board", panels.board, boardWidgets, {
	function() return centeredRect(bb.title, 22) end,
})
bb.back:Click()
H.check(not Play.IsLeaderboardOpen(), "Back closes leaderboard")
assertRestored(before, "after closing leaderboard with Back")

-- Switching submenus with the footer toggles keeps the main card hidden and
-- closes the previous panel; toggling the same footer button closes it.
local main = Play._GetMainCardWidgets()
local footer = {
	settings = sb.footer,
	replays = rb.footer,
	music = mb.footer,
	ending = eb.footer,
	board = bb.footer,
}
local openCheck = {
	settings = Play.IsSettingsOpen,
	replays = Play.IsReplaysOpen,
	music = Play.IsMusicRoomOpen,
	ending = Play.IsEndingOpen,
	board = Play.IsLeaderboardOpen,
}
local submenuNames = { "settings", "replays", "music", "ending", "board" }
for _, name1 in ipairs(submenuNames) do
	footer[name1]:Click()
	H.check(openCheck[name1](), "footer opens " .. name1)
	assertMainHidden("footer-open " .. name1)
	for _, name2 in ipairs(submenuNames) do
		if name2 ~= name1 then
			H.check(not openCheck[name2](), "only " .. name1 .. " open (not " .. name2 .. ")")
		end
	end
	footer[name1]:Click()
	H.check(not openCheck[name1](), "footer toggles " .. name1 .. " closed")
	assertRestored(before, "after footer close " .. name1)
end

-- Pause card: opening a submenu hides the pause-card widgets; Back restores
-- the pause card (Start/Resume still labelled correctly).
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "start run")
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "paused")
local beforePause = snapshotMain()
H.check(beforePause.title and beforePause.resume and beforePause.restart and beforePause.close,
	"pause card widgets visible")
H.check(Play.OpenSettings(), "open settings from pause card")
assertMainHidden("pause+settings")
H.check(Play.IsSettingsOpen(), "settings open over pause")
Play.CloseSettings()
assertRestored(beforePause, "pause card restored after settings")
Play.Resume()
H.eq(Play._GetPhase(), "playing", "resumed")
H.check(not Play._GetOverlayBackdrop().parent:IsShown(), "card overlay hidden while playing")

-- Clear card with View Ending: closing the ending restores the clear card
-- including the View Ending button.
Play.Close()
H.check(Play.Open(), "reopen menu")
H.eq(Play._GetPhase(), "menu", "menu phase")
H.check(Play.SetStage(6), "select Stage 6")
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "start Stage 6")
local sim, combat = Play._GetSim(), Play._GetCombat()
H.check(sim ~= nil and combat ~= nil, "simulation active")
combat.godMode = true
sim.timeline = {}
sim.enemies = {}
sim.bossPresent = false
sim.bosses = {}
sim.player.invulnerable = 100000
env.runUntil(function() return Play._GetPhase() ~= "playing" end, 2)
H.eq(Play._GetPhase(), "clear", "clear phase")
local beforeClear = snapshotMain()
H.check(beforeClear.endingCard, "View Ending shown on Stage 6 clear card")
H.check(Play.OpenEnding(), "open ending list from clear card")
assertMainHidden("clear+ending")
Play.CloseEnding()
assertRestored(beforeClear, "clear card restored after ending")
H.check(Play._GetMainCardWidgets().endingCard:IsShown(), "View Ending restored on clear card")

H.finish("submenu_layout")
