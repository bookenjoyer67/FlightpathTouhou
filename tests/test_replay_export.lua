-- 1.1.0/1.1.1: portable replay export/import (FPTR1 single-line compact
-- payload + checksum, CLI /fpttouhou replay export [N] / import <line>, replay
-- panel Export button, dedicated multiline scrollable copy dialog above the
-- panel with focus/highlight + Ctrl+C hint + Close/Escape, malformed/tampered/
-- size-cap rejection).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: replay_export (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Replay = env.M, env.T, env.T.Play, env.T.Replay
H.eq(T.VERSION, "1.5.4", "addon version")
H.check(Replay ~= nil, "replay module loaded")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(Replay.EXPORT_PREFIX, "FPTR1:", "export prefix")
H.eq(Replay.MAX_EXPORT_LENGTH, 65535, "export line cap raised to 65535")
H.eq(Replay.MAX_EXPORT_PAYLOAD, 49152, "export payload cap raised to 49152")
H.eq(Replay.COMPACT_VERSION, 3, "new exports use compact v3")
H.check(type(Replay.EncodeExport) == "function", "EncodeExport exists")
H.check(type(Replay.DecodeExport) == "function", "DecodeExport exists")
H.check(type(Replay.ExportChecksum) == "function", "ExportChecksum exists")

local function stageExists(id) return id >= 1 and id <= 7 end

local function same(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for k, v in pairs(a) do
		if not same(v, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

local function flipChar(s)
	local last = s:sub(-1)
	local repl = last == "A" and "B" or "A"
	return s:sub(1, -2) .. repl
end

Replay.Clear(db)
H.check(Play.Open(), "open play window")

local base = {
	version = 1, stage = 2, difficulty = 2, character = 1, shot = 1,
	seed = 4660, practice = false, name = "Export Slot",
	ticks = 32, runs = { { t = 0, m = 0 }, { t = 5, m = 32 }, { t = 19, m = 2 } },
	advances = { 7, 24 }, score = 123450, reason = "clear",
	savedAt = 1790000000,
}
local rec = Replay.Validate(base, stageExists)
H.check(rec ~= nil, "fixture replay validates")

-- ---------------------------------------------------------- encode/decode round-trip
local line, err = Replay.EncodeExport(rec, stageExists)
H.check(line ~= nil, "EncodeExport succeeds: " .. tostring(err))
H.eq(line:sub(1, #Replay.EXPORT_PREFIX), "FPTR1:", "export line starts with FPTR1:")
H.check(line:find("\n", 1, true) == nil, "export line is single-line")
H.check(#line <= Replay.MAX_EXPORT_LENGTH, "export line within cap")

local decoded, derr = Replay.DecodeExport(line, stageExists)
H.check(decoded ~= nil, "DecodeExport succeeds: " .. tostring(derr))
H.check(same(decoded, rec), "export -> import round-trip equality")
H.assertSerializable(decoded, "decoded export plain")

-- Checksum is the FNV-1a of savedAt:payload and matches the leaderboard helper
-- on the compact payload itself.
local rest = line:sub(#Replay.EXPORT_PREFIX + 1)
local checksum, savedText, enc = rest:match("^([0-9a-f]+):(%d+):([A-Za-z0-9_%-]+)$")
H.check(checksum ~= nil and savedText ~= nil and enc ~= nil, "export format parses")
H.eq(checksum, Replay.ExportChecksum(savedText .. ":" .. enc), "checksum covers timestamp + payload")
H.eq(Replay.ExportChecksum(enc), T.Leaderboard.ChecksumHex(enc), "export checksum matches leaderboard FNV helper")
H.check(T.Leaderboard.ChecksumHex(enc) == T.Leaderboard.ChecksumHex(enc), "checksum deterministic")
H.eq(Replay.CompactVersion(enc), 3, "new export payload is compact v3")

-- Legacy FPTR1 lines carrying compact v2 payloads still decode and re-export
-- as smaller v3 lines.
local legacyV2Line = "FPTR1:f7a493b9:1790000000:AtEQEjQgusQHC0V4cG9ydCBTbG90AwBAJUERArUm"
local legacyV2 = Replay.DecodeExport(legacyV2Line, stageExists)
H.check(legacyV2 ~= nil, "legacy compact v2 export line decodes")
H.eq(legacyV2.stage, 2, "legacy v2 stage")
H.eq(legacyV2.name, "Export Slot", "legacy v2 name")
H.eq(legacyV2.ticks, 32, "legacy v2 ticks")
H.eq(legacyV2.score, 123450, "legacy v2 score")
H.check(same(legacyV2, rec), "legacy v2 record matches equivalent v3 record")
local legacyV2Payload = legacyV2Line:match("^FPTR1:[^:]+:[^:]+:(.+)$")
H.eq(Replay.CompactVersion(legacyV2Payload), 2, "legacy v2 payload version detected")
local reexportLine = Replay.EncodeExport(legacyV2, stageExists)
H.check(reexportLine ~= nil, "legacy v2 record re-exports")
local reexportPayload = reexportLine:match("^FPTR1:[^:]+:[^:]+:(.+)$")
H.eq(Replay.CompactVersion(reexportPayload), 3, "re-export upgrades to compact v3")
H.check(#reexportLine <= #legacyV2Line, "v3 export is no larger than legacy v2 line")

-- Campaign, continues and practice metadata round-trip through compact v3.
local camp = Replay.Validate({
	version = 1, stage = 1, difficulty = 3, character = 0, shot = 1,
	seed = 111, practice = false, campaign = true, seeds = { 111, 222, 333 },
	name = "Campaign Run", ticks = 50, runs = { { t = 0, m = 64 }, { t = 30, m = 0 } },
	advances = {}, score = 999999, reason = "clear", savedAt = 1790000123,
}, stageExists)
H.check(camp ~= nil, "campaign fixture validates")
local campLine, cerr = Replay.EncodeExport(camp, stageExists)
H.check(campLine ~= nil, "campaign export succeeds: " .. tostring(cerr))
local campDecoded = Replay.DecodeExport(campLine, stageExists)
H.check(same(campDecoded, camp), "campaign export round-trip equality")

local cont = Replay.Validate({
	version = 1, stage = 3, difficulty = 1, character = 1, shot = 0,
	seed = 77, practice = true, continues = 2, name = "",
	ticks = 15, runs = { { t = 0, m = 16 } }, advances = { 3 },
	score = 500, reason = "gameover", savedAt = 1790000456,
}, stageExists)
H.check(cont ~= nil, "practice continued fixture validates")
local contLine = Replay.EncodeExport(cont, stageExists)
H.check(contLine ~= nil, "continued practice export succeeds")
H.check(same(Replay.DecodeExport(contLine, stageExists), cont), "continued export round-trip equality")

-- ---------------------------------------------------------- malformed/tampered rejection
H.eq(Replay.DecodeExport(nil, stageExists), nil, "nil rejected")
H.eq(Replay.DecodeExport({}, stageExists), nil, "non-string rejected")
H.eq(Replay.DecodeExport("", stageExists), nil, "empty rejected")
H.eq(Replay.DecodeExport("not-a-replay", stageExists), nil, "bad prefix rejected")
H.eq(Replay.DecodeExport("FPTR1:xyz", stageExists), nil, "malformed rejected")
local prefix, payload = line:match("^(FPTR1:[0-9a-f]+:%d+:)([A-Za-z0-9_%-]+)$")
H.check(prefix ~= nil and payload ~= nil, "split export line")
local badPayload = Replay.DecodeExport(prefix .. flipChar(payload), stageExists)
H.eq(badPayload, nil, "tampered payload rejected")
local badPayloadLine = prefix .. flipChar(payload)
local _, badPayloadErr = Replay.DecodeExport(badPayloadLine, stageExists)
H.contains(tostring(badPayloadErr), "checksum", "tampered payload reports checksum mismatch")
local badChecksum = line:gsub("^FPTR1:([0-9a-f])", function(c) return "FPTR1:" .. (c == "0" and "1" or "0") end, 1)
H.eq(Replay.DecodeExport(badChecksum, stageExists), nil, "tampered checksum rejected")
local badTime = line:gsub(":1790000000:", ":1790000001:", 1)
H.eq(Replay.DecodeExport(badTime, stageExists), nil, "tampered timestamp rejected")
local _, checksumErr = Replay.DecodeExport(badChecksum, stageExists)
H.contains(tostring(checksumErr), "checksum", "checksum mismatch error message")

-- Well-formed checksum wrapping an undecodable compact payload fails safely.
local fakeEnc = "AAAA"
local fakeLine = "FPTR1:" .. Replay.ExportChecksum("0:" .. fakeEnc) .. ":0:" .. fakeEnc
local fakeRec, fakeErr = Replay.DecodeExport(fakeLine, stageExists)
H.eq(fakeRec, nil, "invalid embedded compact payload rejected")
H.check(type(fakeErr) == "string" and fakeErr ~= "", "invalid embedded payload gives error")

-- Size cap rejects oversized input before touching base64/decoder.
local huge = "FPTR1:" .. string.rep("A", Replay.MAX_EXPORT_LENGTH + 10)
local hugeRec, hugeErr = Replay.DecodeExport(huge, stageExists)
H.eq(hugeRec, nil, "oversized export rejected")
H.contains(tostring(hugeErr), "too long", "oversized export reports length cap")
local hugePayload = "FPTR1:00000000:0:" .. string.rep("A", Replay.MAX_EXPORT_PAYLOAD + 1)
local hugePayloadRec, hugePayloadErr = Replay.DecodeExport(hugePayload, stageExists)
H.eq(hugePayloadRec, nil, "oversized payload rejected")
H.contains(tostring(hugePayloadErr), "too long", "oversized payload reports payload cap")
-- Encoding an oversized record fails cleanly instead of producing a long line.
do
	local bigRuns, t, m, x = {}, 0, 0, 12345
	for i = 1, 30000 do
		x = (x * 1103515245 + 12345) % 2147483648
		t = t + 1 + (x % 17)
		x = (x * 1103515245 + 12345) % 2147483648
		local bit = x % 7
		local bitv = 2 ^ bit
		if (m % (bitv * 2)) >= bitv then m = m - bitv elseif (x % 3) == 0 then m = m + bitv end
		bigRuns[i] = { t = t, m = m }
	end
	local bigRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 1, practice = false, name = "Big", ticks = t + 10,
		runs = bigRuns, advances = {}, score = 1, reason = "clear", savedAt = 1,
	}, stageExists)
	H.check(bigRec ~= nil, "large fixture validates")
	local bigLine, bigErr = Replay.EncodeExport(bigRec, stageExists)
	H.eq(bigLine, nil, "oversized record export rejected")
	H.contains(tostring(bigErr), "too long", "oversized record reports too long")
end

-- Restore snapshots cannot be represented in the compact payload; export
-- fails cleanly instead of crashing.
local fakeRestore = T.CopyPlain(rec)
fakeRestore.restore = { score = 1, lives = 3, bombs = 3, power = 0, state = {} }
local restoreLine, restoreErr = Replay.EncodeExport(fakeRestore, stageExists)
H.eq(restoreLine, nil, "restore snapshot not compact-exportable")
H.check(type(restoreErr) == "string" and restoreErr ~= "", "restore export gives clear error")

-- ---------------------------------------------------------- CLI dispatch
Replay.Clear(db)
Replay.Add(db, rec, stageExists)
Replay.Add(db, camp, stageExists)
H.eq(#Replay.List(db), 2, "two fixtures stored")

M.messages = {}
env.command("/fpttouhou replay export")
local exportMsg
for i = #M.messages, 1, -1 do
	if tostring(M.messages[i]):find("FPTR1:", 1, true) then exportMsg = M.messages[i]; break end
end
H.check(exportMsg ~= nil, "CLI export prints FPTR1 line")
local exported = exportMsg:match("(FPTR1:%S+)")
H.check(exported ~= nil, "CLI export line parseable")
local cliRec = Replay.DecodeExport(exported, stageExists)
H.check(same(cliRec, camp), "CLI default export is newest replay")
env.command("/fpttouhou replay export 2")
local exportMsg2
for i = #M.messages, 1, -1 do
	if tostring(M.messages[i]):find("FPTR1:", 1, true) then exportMsg2 = M.messages[i]; break end
end
H.check(exportMsg2 ~= nil, "CLI export N prints line")
H.check(same(Replay.DecodeExport(exportMsg2:match("(FPTR1:%S+)"), stageExists), rec),
	"CLI export 2 exports replay 2")

-- Import CLI stores a new replay and rejects malformed input without changes.
Replay.Clear(db)
M.messages = {}
env.command("/fpttouhou replay import " .. line)
H.check(H.findMessage(env, "Replay imported:") ~= nil, "CLI import success message")
H.eq(#Replay.List(db), 1, "imported replay stored")
H.check(same(Replay.Get(db, 1), rec), "imported replay equals exported record")
H.assertSerializable(db, "DB after CLI import plain")

local countBefore = #Replay.List(db)
M.messages = {}
env.command("/fpttouhou replay import " .. badPayloadLine)
H.check(H.findMessage(env, "Replay import failed:") ~= nil, "CLI import failure message")
H.contains(tostring(H.findMessage(env, "Replay import failed:")), "checksum", "CLI import reports checksum")
H.eq(#Replay.List(db), countBefore, "tampered import does not store")
env.command("/fpttouhou replay import FPTR1:bad")
H.check(H.findMessage(env, "Replay import failed:") ~= nil, "malformed CLI import rejected")
H.eq(#Replay.List(db), countBefore, "malformed import does not store")
M.messages = {}
env.command("/fpttouhou replay import " .. huge)
H.check(H.findMessage(env, "Replay import failed:") ~= nil, "oversized CLI import rejected")
H.eq(#Replay.List(db), countBefore, "oversized import does not store")
env.command("/fpttouhou replay import")
H.check(H.findMessage(env, "usage: /fpttouhou replay import") ~= nil, "empty import usage")
env.command("/fpttouhou replay export 99")
H.check(H.findMessage(env, "No replay #99.") ~= nil, "missing export index message")

-- Imports refresh an open replay panel and stay plain data.
Replay.Clear(db)
H.check(Play.OpenReplays(), "open replay panel")
H.eq(Play._GetReplayButtons().export.enabled, false, "Export disabled with no replays")
env.command("/fpttouhou replay import " .. campLine)
H.eq(#Replay.List(db), 1, "panel-open import stored")
H.contains(Play._GetReplayButtons().desc:GetText(), "Campaign Stages 1-3", "import refreshes panel")
H.check(Play._GetReplayButtons().export.enabled, "Export enabled after import")

-- ---------------------------------------------------------- panel Export button + EditBox
Replay.Clear(db)
Replay.Add(db, rec, stageExists)
Play.RefreshReplays()
local rb = Play._GetReplayButtons()
H.check(rb.export ~= nil and rb.exportInput ~= nil, "replay panel has Export button + EditBox")
H.eq(rb.export.label:GetText(), "Export", "Export button label")
H.check(rb.export.enabled, "Export enabled with selected replay")
H.eq(rb.exportInput.maxLetters, Replay.MAX_EXPORT_LENGTH, "export EditBox length cap")
M.messages = {}
rb.export:Click()
local panelLine = rb.exportInput:GetText()
H.check(panelLine:find("^FPTR1:") ~= nil, "Export button fills selectable EditBox")
H.check(same(Replay.DecodeExport(panelLine, stageExists), rec), "panel export line imports identically")
H.eq(rb.exportInput.focused, true, "export EditBox focused for copy")
H.eq(rb.exportInput.highlighted, true, "export EditBox text highlighted")
local panelChat
for i = #M.messages, 1, -1 do
	if tostring(M.messages[i]):find("FPTR1:", 1, true) then panelChat = M.messages[i]; break end
end
H.check(panelChat ~= nil, "Export button also prints the line to chat")
H.eq(panelChat:match("(FPTR1:%S+)"), panelLine, "panel chat line matches EditBox")
-- CLI export also fills the box when available.
M.messages = {}
env.command("/fpttouhou replay export 1")
H.eq(rb.exportInput:GetText(), panelLine, "CLI export fills panel EditBox")
-- Selecting another slot clears stale export text.
Play.RefreshReplays()
H.eq(rb.exportInput:GetText(), "", "panel refresh clears stale export body")
-- Empty list disables Export.
env.command("/fpttouhou replay clear")
H.eq(Play._GetReplayButtons().export.enabled, false, "Export disabled after Clear All")
H.eq(Play._GetReplayButtons().exportInput:GetText(), "", "export box cleared")

-- ---------------------------------------------------------- dedicated copy dialog
Replay.Clear(db)
Replay.Add(db, rec, stageExists)
Replay.Add(db, camp, stageExists)
H.check(Play.OpenReplays(), "reopen replay panel for dialog checks")
Play.RefreshReplays()
local rb2 = Play._GetReplayButtons()
local dlg = rb2.exportDialog
local dlgInput = rb2.exportInput
local modal = rb2.exportModal
H.check(dlg ~= nil and rb2.exportPanel == dlg and modal ~= nil, "dedicated export dialog widgets exist")
H.check(not Play.IsReplayExportOpen(), "export dialog closed initially")
H.check(not dlg:IsShown() and not modal:IsShown(), "dialog + modal hidden initially")
H.eq(dlgInput.multiLine, true, "export EditBox is multiline")
H.eq(dlgInput.autoFocus, false, "export EditBox autofocus off")
H.eq(dlgInput.maxLetters, Replay.MAX_EXPORT_LENGTH, "dialog EditBox length cap")
H.eq(dlgInput.font, "GameFontNormal", "dialog EditBox font set")
H.check(dlgInput.textInsets ~= nil, "dialog EditBox text insets set")
H.check(rb2.exportHint ~= nil and rb2.exportHint:GetText():find("Ctrl+C", 1, true) ~= nil, "hint mentions Ctrl+C")
H.check(rb2.exportHint:GetText():find("Escape", 1, true) ~= nil, "hint mentions Escape")
H.contains(rb2.exportClose.label:GetText(), "Close", "close button label")
H.check(rb2.exportScroll ~= nil and rb2.exportScroll.kind == "ScrollFrame", "multiline EditBox in scroll frame")
H.check(dlg.parent == Play._GetOverlayBackdrop().parent, "dialog parented to card overlay")
H.check(dlg:GetFrameLevel() > rb2.panel:GetFrameLevel(), "dialog above replay panel")
H.check(dlg:GetFrameLevel() > dlg.parent:GetFrameLevel(), "dialog above overlay")
H.eq(dlg.bg.color[4], 1, "dialog background opaque")
H.eq(dlg.submenuW, 600, "dialog width layout")
H.eq(dlg.submenuH, 420, "dialog height layout")
local sublayout = Play._GetSubmenuLayout().export
H.check(sublayout ~= nil and sublayout.w == 600 and sublayout.h == 420, "export layout entry")
H.check(Play._GetSubmenuPanels().export == dlg, "export panel exposed in submenu panels")

-- No chat print may occur after the EditBox gains focus/highlight (focus last).
local printSawFocused = false
local origPrint = T.Print
T.Print = function(...)
	if dlgInput.focused then printSawFocused = true end
	return origPrint(...)
end
M.messages = {}
rb2.export:Click()
T.Print = origPrint
H.check(not printSawFocused, "no T.Print after export edit box gains focus")
H.check(Play.IsReplayExportOpen(), "Export button opens copy dialog")
H.check(dlg:IsShown() and modal:IsShown(), "dialog + modal shown")
H.check(same(Replay.DecodeExport(dlgInput:GetText(), stageExists), camp), "dialog holds newest replay export line")
H.eq(dlgInput.focused, true, "dialog EditBox focused on open")
H.eq(dlgInput.highlighted, true, "dialog EditBox text highlighted on open")
H.eq(Play._GetReplayExportState().focusPending, true, "deferred focus pending on open")
H.check(rb2.exportInfo:GetText():find("Replay 1", 1, true) ~= nil, "dialog info shows replay index")
-- Simulate chat closing/stealing focus after the handler; next frame restores focus+selection.
dlgInput:ClearFocus()
dlgInput:HighlightText(0, 0)
env.step(1 / 60)
H.eq(dlgInput.focused, true, "next-frame OnUpdate restores focus")
H.eq(dlgInput.highlighted, true, "next-frame OnUpdate restores highlight")
H.eq(Play._GetReplayExportState().focusPending, false, "deferred focus cleared after update")
-- Modal blocks clicks outside the dialog panel.
local orect = M.GetScreenRect(Play._GetOverlayBackdrop().parent)
local modalTarget = M.MouseTargetAt(orect.left + 4, orect.top - 4)
H.eq(modalTarget, modal, "modal blocker catches clicks behind dialog")
-- Close button clickable via real mouse hit testing at its center.
local closeRect = M.GetScreenRect(rb2.exportClose)
M.ClickAt((closeRect.left + closeRect.right) / 2, (closeRect.bottom + closeRect.top) / 2)
H.check(not Play.IsReplayExportOpen(), "Close button click closes dialog")
H.check(not dlg:IsShown() and not modal:IsShown(), "dialog + modal hidden after Close")
H.eq(dlgInput.focused, false, "Close clears EditBox focus")
H.eq(dlgInput:GetText(), "", "Close clears export text")
H.check(Play.IsReplaysOpen(), "closing dialog leaves Replays panel open")
H.eq(Play._GetReplayExportState().open, false, "dialog state closed")
-- Escape closes and clears focus too.
rb2.export:Click()
H.check(Play.IsReplayExportOpen(), "reopen dialog")
env.keyDown(dlg, "ESCAPE")
H.check(not Play.IsReplayExportOpen(), "Escape closes dialog")
H.eq(dlgInput.focused, false, "Escape clears focus")
H.check(not dlg:IsShown() and not modal:IsShown(), "Escape hides dialog+modal")
-- EditBox OnEscapePressed also closes (real-input path while focused).
rb2.export:Click()
H.check(Play.IsReplayExportOpen(), "reopen dialog for OnEscapePressed")
dlgInput.scripts.OnEscapePressed(dlgInput)
H.check(not Play.IsReplayExportOpen(), "EditBox OnEscapePressed closes dialog")
H.eq(dlgInput.focused, false, "OnEscapePressed clears focus")
-- Escape through the play frame's OnKeyDown also works when dialog is open.
rb2.export:Click()
env.keyDown(Play._GetFrame(), "ESCAPE")
H.check(not Play.IsReplayExportOpen(), "frame ESC closes export dialog")
-- Refresh/selection changes close dialog and clear stale text.
rb2.export:Click()
H.check(Play.IsReplayExportOpen(), "reopen before refresh")
Play.RefreshReplays()
H.check(not Play.IsReplayExportOpen(), "panel refresh closes dialog")
H.eq(dlgInput:GetText(), "", "panel refresh clears export text")

-- Multiline scroll support for long lines.
local longLine = "FPTR1:" .. string.rep("A", 4000)
H.check(Play.OpenReplayExportDialog(longLine), "open dialog with long line")
H.eq(dlgInput:GetText(), longLine, "full long line lives in EditBox")
local st0 = Play._GetReplayExportState()
H.check(st0.scrollRange > 0, "long line produces scrollable range")
H.check(st0.lines > 1, "long line wraps to multiple lines")
dlgInput:MouseWheel(-3)
local st1 = Play._GetReplayExportState()
H.check(st1.scrollOffset > 0, "mouse wheel down scrolls EditBox content")
rb2.exportScroll:MouseWheel(10)
H.eq(Play._GetReplayExportState().scrollOffset, 0, "mouse wheel up returns to top")
Play.CloseReplayExportDialog()
H.check(not Play.IsReplayExportOpen(), "long-line dialog closes")

-- CLI export opens dialog + replay panel even when panel was closed.
Play.CloseReplays()
H.check(not Play.IsReplaysOpen() and not Play.IsReplayExportOpen(), "panel and dialog closed before CLI export")
M.messages = {}
env.command("/fpttouhou replay export 2")
H.check(Play.IsReplaysOpen(), "CLI export opens replay panel behind dialog")
H.check(Play.IsReplayExportOpen(), "CLI export opens copy dialog when panel closed")
H.check(same(Replay.DecodeExport(dlgInput:GetText(), stageExists), rec), "CLI export dialog holds replay 2 line")
H.eq(dlgInput.focused, true, "CLI export dialog focused")
H.eq(dlgInput.highlighted, true, "CLI export dialog highlighted")
local cliPrinted
for i = #M.messages, 1, -1 do
	if tostring(M.messages[i]):find("FPTR1:", 1, true) then cliPrinted = tostring(M.messages[i]); break end
end
H.check(cliPrinted ~= nil, "CLI export still prints line as fallback")
H.eq(cliPrinted:match("(FPTR1:%S+)"), dlgInput:GetText(), "CLI chat fallback matches dialog line")
env.step(1 / 60)
H.eq(dlgInput.focused, true, "CLI next-frame focus survives chat closing")
Play.CloseReplayExportDialog()
H.check(not Play.IsReplayExportOpen() and Play.IsReplaysOpen(), "closing CLI dialog leaves replay panel")
Play.CloseReplays()
H.check(not Play.IsReplaysOpen(), "replay panel closed")
H.check(Play._GetMainCardWidgets().title:IsShown(), "main card restored after closing dialog+panel")

-- Layout in windowed + fullscreen stays inside the overlay/view and screen.
H.check(Play.OpenReplayExportDialog(longLine), "open dialog for layout checks")
local function rectInside(a, b)
	return a.left >= b.left - 1e-6 and a.right <= b.right + 1e-6
		and a.bottom >= b.bottom - 1e-6 and a.top <= b.top + 1e-6
end
local dgRect = M.GetScreenRect(dlg)
local ovRect = M.GetScreenRect(Play._GetOverlayBackdrop().parent)
local frRect = M.GetScreenRect(Play._GetFrame())
H.near(dgRect.width, 600 * ovRect.scale, 1e-3, "windowed dialog logical width scaled")
H.near(dgRect.height, 420 * ovRect.scale, 1e-3, "windowed dialog logical height scaled")
H.check(rectInside(dgRect, ovRect), "windowed dialog inside overlay")
H.check(rectInside(dgRect, frRect), "windowed dialog inside frame")
env.command("/fpttouhou fullscreen on")
H.check(Play.IsFullscreen(), "fullscreen enabled")
local dgFs = M.GetScreenRect(dlg)
local stFs = Play._GetLayoutState()
H.check(rectInside(dgFs, stFs.overlay), "fullscreen dialog inside overlay")
H.check(rectInside(dgFs, stFs.frame), "fullscreen dialog inside screen")
H.check(dgFs.width >= 300, "fullscreen dialog readable width")
H.check(Play.IsReplayExportOpen(), "dialog stays open across fullscreen toggle")
env.command("/fpttouhou fullscreen off")
H.check(not Play.IsFullscreen(), "fullscreen disabled")
Play.CloseReplayExportDialog()
Play.CloseReplays()

-- CLI export also works from a fully closed play window.
Play.Close()
H.check(not Play.IsShown(), "play window closed before CLI export")
env.command("/fpttouhou replay export 1")
H.check(Play.IsShown() and Play.IsReplayExportOpen(), "CLI export opens play window + dialog")
H.eq(dlgInput.focused, true, "closed-window CLI export dialog focused")
Play.Close()

-- Valid restore-snapshot replays export/import through compact v3 when the
-- embedded checkpoint fits the new caps.
do
	H.check(Play.Open(), "open play window for restore export")
	Play.SetStage(1)
	Play.SetDifficulty(1)
	Play.SetShotName("ReimuA")
	Play.Restart()
	env.step(1 / 60)
	env.step(1 / 60)
	local sim = Play._GetSim()
	local checkpoint = T.Checkpoint.Capture(sim)
	local restoreRec = Replay.Validate({
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = false, name = "Restore Export",
		ticks = 2, runs = { { t = 0, m = 0 } }, advances = {},
		score = sim.score, reason = "closed", savedAt = 1790000777,
		restore = { score = sim.score, lives = sim.player.lives,
			bombs = sim.player.bombs, power = sim.power, state = checkpoint },
	}, stageExists)
	H.check(restoreRec ~= nil, "restore replay validates")
	local restoreLine, restoreErr = Replay.EncodeExport(restoreRec, stageExists)
	H.check(restoreLine ~= nil, "restore replay exports: " .. tostring(restoreErr))
	H.check(#restoreLine <= Replay.MAX_EXPORT_LENGTH, "restore export within line cap")
	local restorePayload = restoreLine:match("^FPTR1:[^:]+:[^:]+:(.+)$")
	H.eq(Replay.CompactVersion(restorePayload), 3, "restore export is compact v3")
	local restoreDecoded, restoreDecodeErr = Replay.DecodeExport(restoreLine, stageExists)
	H.check(restoreDecoded ~= nil, "restore export decodes: " .. tostring(restoreDecodeErr))
	H.check(same(restoreDecoded, restoreRec), "restore export round-trip equality")
	H.assertSerializable(restoreDecoded, "decoded restore replay plain")
	env.command("/fpttouhou replay import " .. restoreLine)
	H.check(H.findMessage(env, "Replay imported:") ~= nil, "CLI imports restore export")
	local imported = Replay.Get(db, 1)
	H.check(imported ~= nil and imported.restore ~= nil and same(imported, restoreRec),
		"CLI stores restore replay identically")
	Play.Close()
	Replay.Clear(db)
end

H.assertSerializable(db, "final DB plain")
H.finish("replay_export")
