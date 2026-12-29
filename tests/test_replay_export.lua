-- 1.1.0: portable replay export/import (FPTR1 single-line compact payload +
-- checksum, CLI /fpttouhou replay export [N] / import <line>, replay panel
-- Export button + selectable EditBox, malformed/tampered/size-cap rejection).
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
H.eq(T.VERSION, "1.1.0", "addon version")
H.check(Replay ~= nil, "replay module loaded")
local db = rawget(_G, "FlightpathTouhouDB")
H.eq(Replay.EXPORT_PREFIX, "FPTR1:", "export prefix")
H.check(Replay.MAX_EXPORT_LENGTH > 1000, "export length cap defined")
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

-- Campaign, continues and practice metadata round-trip through compact v2.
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

H.assertSerializable(db, "final DB plain")
H.finish("replay_export")
