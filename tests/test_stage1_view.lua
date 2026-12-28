-- Stage 1 import-check window with the locally generated data pack loaded.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: stage1_view (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true })
local M, T, UI, S1, Bench, Play = env.M, env.T, env.UI, env.T.Stage1, env.Bench, env.T.Play

H.eq(T.VERSION, "0.100.0", "addon version")
H.check(S1 ~= nil, "stage1 module loaded")
H.eq(S1.MIN_PACK_SCHEMA, 2, "minimum data pack schema")
H.eq(S1.MIN_PACK_VERSION, "0.8.4", "minimum data pack version")
H.check(S1.CheckPack({ schema = 2, packVersion = "0.8.4", stages = {} }), "current pack schema/version accepted")
H.check(S1.CheckPack({ schema = 2, packVersion = "0.9.0", stages = {} }), "newer pack version accepted")
H.check(not S1.CheckPack({ schema = 1, packVersion = "0.8.4", stages = {} }), "old pack schema rejected")
local oldPackOk, oldPackWhy = S1.CheckPack({ schema = 2, packVersion = "0.8.3", stages = {} })
H.check(not oldPackOk and oldPackWhy:find("too old", 1, true), "old pack version rejected")
H.check(not S1.CheckPack({ schema = 2, packVersion = "0.8.4" }), "pack without stages rejected")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "level-select menu auto-shows when the data pack is present")
H.check(not S1.IsShown(), "Stage 1 import check is not auto-shown at login")
H.check(not UI.IsShown(), "benchmark window is not auto-shown when the data pack is present")
H.check(rawget(_G, "FlightpathTouhouData") ~= nil, "load-on-demand data pack executed data.lua")
Play.Close()
H.check(S1.Show(false), "import check window can be opened with /fpttouhou")
H.check(S1.IsShown(), "import check window shown")

local frame = S1._GetFrame()
H.check(frame ~= nil, "stage1 frame created")
H.eq(frame.name, "FlightpathTouhouStage1Frame", "frame name")
H.near(frame:GetWidth(), 700, 0.01, "frame width")
H.near(frame:GetHeight(), 490, 0.01, "frame height")

-- Summary lines come from the real imported counts.
local lines = S1._GetStatLines()
H.eq(#lines, 4, "four summary lines")
H.contains(lines[1].text, "24 subroutines", "summary subs")
H.contains(lines[1].text, "644 instructions", "summary instructions")
H.contains(lines[1].text, "64 opcodes in use", "summary opcode count")
H.contains(lines[2].text, "231 events", "summary timeline events")
H.contains(lines[2].text, "224 enemy waves", "summary enemy waves")
H.contains(lines[2].text, "2 dialogue cues", "summary dialogue cues")
H.contains(lines[2].text, "2 music cues", "summary music cues")
H.contains(lines[3].text, "20 local TGA sheets", "summary sheet count (3 text-atlas pages + front)")
H.contains(lines[3].text, "dialogue 4 entries / 43 lines", "summary dialogue")
H.contains(lines[3].text, "background 13 objects / 343 faces", "summary background")
H.contains(lines[4].text, "Japanese 1.02h", "summary source version")
H.contains(lines[4].text, "9f76483c46256804", "summary source hash prefix")
H.contains(lines[4].text, "verified", "summary source verification")

-- All seven sheets are displayed with captions and paths that exist on disk.
local texs = S1._GetSheetTextures()
local caps = S1._GetSheetCaptions()
H.eq(#texs, 7, "seven preview textures")
H.eq(#caps, 7, "seven preview captions")
local seenPath, seenCaption = {}, {}
for i = 1, #texs do
	local tex = texs[i]
	H.check(not seenPath[tex.path], "unique texture path " .. tostring(tex.path))
	seenPath[tex.path] = true
	H.contains(tex.path, "Interface\\AddOns\\FlightpathTouhou_Data\\tex\\", "texture path prefix")
	H.near(tex:GetWidth(), 112, 0.01, "preview width")
	H.near(tex:GetHeight(), 112, 0.01, "preview height")
	local file = tex.path:match("tex\\([^\\]+)$")
	local f = assert(io.open(H.DATA_DIR .. "/tex/" .. file, "rb"), "texture file missing for " .. tostring(tex.path))
	f:close()
	H.check(caps[i].text and #caps[i].text > 0, "caption present for " .. file)
	seenCaption[caps[i].text] = true
end
H.check(seenCaption["Reimu sprites"] ~= nil, "Reimu caption")
H.check(seenCaption["Stage 1 enemies"] ~= nil, "enemies caption")
H.check(seenCaption["Stage 1 boss"] ~= nil, "boss caption")
H.check(seenCaption["Bullets & items"] ~= nil, "bullets caption")
H.check(seenCaption["Large effect orbs"] ~= nil, "large orbs caption")
H.check(seenCaption["Background objects"] ~= nil, "background objects caption")
H.check(seenCaption["Cloud effect"] ~= nil, "cloud caption")

local stats = S1.GetStats()
H.check(stats ~= nil, "stats available")
H.eq(stats.sheetCount, 7, "stats sheet count")
H.eq(stats.registeredSheetCount, 20, "registered sheet count")
H.contains(stats.stageName, "Mystic Flier", "stats stage name")
H.check(stats.ecl.subCount == 24 and stats.ecl.instructionCount == 644, "stats ECL counts")

-- Status and toggle commands.
env.command("/fpttouhou status")
local line = H.findMessage(env, "data pack: loaded; Stage 1 subs=24 instructions=644 timeline=231 dialogue=4 sheets=20")
H.check(line ~= nil, "status reports imported counts")
H.check(H.findMessage(env, "Stage 1 data-check window: shown") ~= nil, "status reports window shown")

env.command("/fpttouhou close")
H.check(not S1.IsShown(), "close hides Stage 1 window")
env.command("/fpttouhou")
H.check(S1.IsShown(), "empty command toggles Stage 1 window on")
env.command("/fptt")
H.check(not S1.IsShown(), "/fptt alias toggles off")
env.command("/fptt open")
H.check(S1.IsShown(), "open shows window")
env.command("/fptt hide")
H.check(not S1.IsShown(), "hide hides window")
env.command("/fpttouhou show")
H.check(S1.IsShown(), "show shows window")

-- The ECL self-test button runs real Stage 1 bytecode in the mock (LuaJIT) runtime.
H.check(S1._testButton ~= nil, "self-test button exists")
S1._testButton:Click()
local passMsg = H.findMessage(env, "ECL VM self-test passed: Sub0 Lunatic fired at tick 143")
H.check(passMsg ~= nil, "self-test button prints passing result")
H.contains(passMsg, "Sub4 CALL/RET produced color 6, count 14, angle 0.50, sound 9", "self-test detail")
env.command("/fpttouhou selftest")
H.check(H.findMessage(env, "ECL VM self-test passed: Sub0 Lunatic fired at tick 143") ~= nil, "selftest subcommand passes")

-- The Stage 1 simulation button runs the full timeline + enemy manager.
H.check(S1._simButton ~= nil, "Stage 1 simulation button exists")
S1._simButton:Click()
local simMsg = H.findMessage(env, "Stage 1 simulation test passed: Normal Stage 1: 187 spawns, 889 bullet patterns")
H.check(simMsg ~= nil, "Stage 1 simulation button prints passing result")
H.contains(simMsg, "spellcards at 7381/10681, final boss leaves at 15241, 0 errors", "Stage 1 simulation detail")
env.command("/fpttouhou simtest")
H.check(H.findMessage(env, "Stage 1 simulation test passed: Normal Stage 1: 187 spawns") ~= nil, "simtest subcommand passes")

-- Combat core button and command.
H.check(S1._combatButton ~= nil, "combat test button exists")
S1._combatButton:Click()
local combatMsg = H.findMessage(env, "Combat core test passed: fan/circle formulas OK, cap 640, hit test OK, ReimuA tables OK, bomb/death OK, power-128 volley 4 shots, shot types OK")
H.check(combatMsg ~= nil, "combat button prints passing result")
env.command("/fpttouhou combattest")
H.check(H.findMessage(env, "Combat core test passed: fan/circle formulas OK") ~= nil, "combattest subcommand passes")
env.command("/fpttouhou combat")
H.check(H.findMessage(env, "Combat core test passed: fan/circle formulas OK") ~= nil, "combat alias works")

env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou open|close|status") ~= nil, "help text")
H.check(H.findMessage(env, "/fpttouhou selftest") ~= nil, "help mentions selftest")
H.check(H.findMessage(env, "/fpttouhou simtest") ~= nil, "help mentions simtest")
H.check(H.findMessage(env, "/fpttouhou combattest") ~= nil, "help mentions combattest")
env.command("/fpttouhou nonsense")
H.check(H.findMessage(env, "Unknown command 'nonsense'") ~= nil, "unknown subcommand")

-- The benchmark remains available alongside the import check.
env.command("/fptbench")
H.check(UI.IsShown(), "benchmark window can still be opened")
H.eq(Bench.GetState(), "idle", "benchmark ready")
env.command("/fptbench close")
H.check(not UI.IsShown(), "benchmark window still closes")
H.check(S1.IsShown(), "Stage 1 window unaffected by benchmark close")

H.finish("stage1_view")
