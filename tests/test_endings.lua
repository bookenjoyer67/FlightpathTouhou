-- 1.5.0 real endings from the original game data (紅魔郷ED.DAT):
-- extractor-parsed .end scripts on all real files (Lua tokenizer/parser parity),
-- instruction semantics/timings against Ending.cpp, ending selection matrix,
-- playback (background/text/staff/music/fade/skip/close), delayed translation
-- subtitle overlay, unlock flags/persistence/panel entry, fullscreen layout,
-- and no simulation/replay state change.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: endings (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.5.4", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
local Ending = T.Ending
local Subtitles = T.Subtitles
H.check(Ending ~= nil, "T.Ending module loaded")
H.check(Play.Open(), "open play window")
local data = T.Stage1.LoadPack()
H.check(data ~= nil, "local data pack loaded")
H.eq(data.packVersion, "0.8.7", "data pack 0.8.7")
H.eq(data.endings.version, 1, "endings schema version")

-- ------------------------------------------------------------ pack shape
local endings = data.endings
H.eq(#endings.order, 7, "seven ending scripts in order")
local expectedOrder = { "end00", "end00b", "end01", "end10", "end10b", "end11", "staff00" }
for i = 1, 7 do H.eq(endings.order[i], expectedOrder[i], "ending order " .. i) end
H.check(type(endings.files) == "table", "ending scripts table")
H.eq(endings.selection.source, "Ending::Ending_AddedCallback", "selection rule source recorded")
H.eq(endings.selection.extra, nil, "Extra clear has no ending file (source returns to result screen)")
H.check(endings.sheets.end00 ~= nil and endings.sheets.end13 ~= nil, "ending backgrounds declared")
H.check(endings.sheets.staff00 ~= nil, "staff background declared")
H.check(endings.sheets.staff01 ~= nil and endings.sheets.staff02 ~= nil
	and endings.sheets.staff03 ~= nil, "staff sprite sheets declared")
H.check(endings.audio["bgm/th06_16.mid"] ~= nil, "ending BGM th06_16 mapped")
H.check(endings.audio["bgm/th06_17.mid"] ~= nil, "staff BGM th06_17 mapped")
H.contains(endings.audio["bgm/th06_16.mid"].path, "snd\\th06_16.ogg", "ending BGM path")
H.contains(endings.audio["bgm/th06_17.mid"].path, "snd\\th06_17.ogg", "staff BGM path")

for _, stem in ipairs({ "end00", "end13", "staff00", "staff01", "staff02", "staff03" }) do
	local sh = endings.sheets[stem]
	H.check(sh ~= nil, "ending sheet exists: " .. stem)
	local rel = sh.path:match("tex\\([^\\]+)$")
	H.check(rel ~= nil, "ending sheet tga path: " .. stem)
	local f = io.open(H.DATA_DIR .. "/tex/" .. rel, "rb")
	H.check(f ~= nil, "ending sheet file exists: " .. rel)
	local hdr = f:read(18)
	f:close()
	local w = hdr:byte(13) + hdr:byte(14) * 256
	local h = hdr:byte(15) + hdr:byte(16) * 256
	H.eq(hdr:byte(3), 2, "uncompressed TGA: " .. stem)
	H.eq(w, sh.width, "TGA width matches metadata: " .. stem)
	H.eq(h, sh.height, "TGA height matches metadata: " .. stem)
end
H.eq(endings.sheets.end00.width, 1024, "ending background padded width")
H.eq(endings.sheets.end00.height, 512, "ending background padded height")
H.eq(endings.sheets.end00.srcW, 640, "ending background source width")
H.eq(endings.sheets.end00.srcH, 480, "ending background source height")
H.eq(endings.sheets.staff00.height, 1024, "staff background tall padded height")
H.eq(endings.sheets.staff00.srcH, 780, "staff background source height")
for _, key in ipairs({ "bgm/th06_16.mid", "bgm/th06_17.mid" }) do
	local info = endings.audio[key]
	local rel = info.path:match("snd\\([^\\]+)$")
	local f = assert(io.open(H.DATA_DIR .. "/snd/" .. rel, "rb"), "ending ogg exists: " .. rel)
	local magic = f:read(4)
	local sz = f:seek("end")
	f:close()
	H.eq(magic, "OggS", "ending BGM is Ogg Vorbis: " .. rel)
	H.eq(sz, info.bytes, "ending BGM byte count: " .. rel)
end

-- Text atlas cells for endings (Japanese rasterised with source @c colours).
local function countKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
H.eq(countKeys(data.textCells), 797, "shared text atlas includes 226 ending cells")
H.eq(data.textCells[568].page, 3, "bomb name cells unchanged (568 on page 3)")
H.eq(data.textCells[571].page, 3, "bomb name cells unchanged (571 on page 3)")
H.check(data.textCells[572] ~= nil and data.textCells[572].page >= 3, "first ending cell after bomb names")
local colors = endings.colors
H.eq(colors["4210752"].r, 64, "narration @c 4210752 COLORREF r")
H.eq(colors["4210752"].g, 64, "narration @c 4210752 COLORREF g")
H.eq(colors["4210752"].b, 64, "narration @c 4210752 COLORREF b")
H.eq(colors["2138144"].r, 32, "Reimu @c 2138144 r")
H.eq(colors["2138144"].g, 160, "Reimu @c 2138144 g")
H.eq(colors["2138144"].b, 32, "Reimu @c 2138144 b")
H.eq(colors["10493984"].r, 32, "Remilia @c 10493984 r")
H.eq(colors["10493984"].b, 160, "Remilia @c 10493984 b")
H.eq(colors["2105504"].r, 160, "Sakuya @c 2105504 r")
H.eq(colors["2105504"].g, 32, "Sakuya @c 2105504 g")

-- ------------------------------------------------------------ tokenizer/parser on all real files
local expectedCounts = {
	end00 = { ops = 83, text = 32, lines = 85 },
	end00b = { ops = 28, text = 9, lines = 29 },
	end01 = { ops = 87, text = 30, lines = 89 },
	end10 = { ops = 103, text = 37, lines = 105 },
	end10b = { ops = 29, text = 9, lines = 31 },
	end11 = { ops = 107, text = 40, lines = 109 },
	staff00 = { ops = 48, text = 0, lines = 50 },
}
local allOpsSeen = {}
for _, fid in ipairs(endings.order) do
	local sc = endings.files[fid]
	H.check(sc ~= nil, "script parsed: " .. fid)
	H.eq(sc.id, fid, "script id: " .. fid)
	H.eq(sc.source, "data/end/" .. fid .. ".end", "script source path: " .. fid)
	H.eq(sc.lineCount, expectedCounts[fid].lines, "physical line count: " .. fid)
	H.eq(sc.textLineCount, expectedCounts[fid].text, "text line count: " .. fid)
	H.eq(#sc.ops, expectedCounts[fid].ops, "instruction count: " .. fid)
	H.check(type(sc.rawBytes) == "table" and #sc.rawBytes > 400, "raw bytes kept for audit: " .. fid)
	-- Lua tokenizer/parser parity on the raw bytes of every real file.
	local parsed = Ending.ParseRaw(sc.rawBytes)
	H.eq(#parsed.ops, #sc.ops, "Lua parser op count matches pack: " .. fid)
	for i = 1, #sc.ops do
		local a, b = sc.ops[i], parsed.ops[i]
		H.eq(b.op, a.op, "Lua parser op " .. i .. " in " .. fid)
		H.eq(b.line, a.line, "Lua parser line " .. i .. " in " .. fid)
		allOpsSeen[a.op] = true
		if a.op == "text" then
			H.eq(b.key, a.key, "Lua parser text key " .. i .. " in " .. fid)
			H.eq(b.blockLine, a.blockLine, "Lua parser blockLine " .. i .. " in " .. fid)
			H.eq(b.blockLines, a.blockLines, "Lua parser blockLines " .. i .. " in " .. fid)
			H.eq(b.color, a.color, "Lua parser text color " .. i .. " in " .. fid)
			H.eq(#b.chunks, #a.chunks, "Lua parser chunk count " .. i .. " in " .. fid)
			for ci = 1, #a.chunks do
				H.eq(#b.chunks[ci], a.chunkBytes[ci], "Lua parser chunk bytes " .. i .. "." .. ci .. " in " .. fid)
			end
		elseif a.op == "b" or a.op == "m" or a.op == "F" then
			H.eq(b.arg, a.arg, "Lua parser arg " .. i .. " in " .. fid)
		else
			H.eq(#b.args, #a.args, "Lua parser arg count " .. i .. " in " .. fid)
			for ai = 1, #a.args do
				H.eq(b.args[ai], a.args[ai], "Lua parser arg " .. i .. "." .. ai .. " in " .. fid)
			end
		end
	end
end
for _, op in ipairs({ "m", "s", "b", "0", "1", "2", "3", "w", "c", "r", "M", "z", "F", "R", "a", "V", "v", "text" }) do
	if op == "0" or op == "1" then
		H.check(Ending.ParseRaw("@" .. op .. "10\0") ~= nil, "opcode @" .. op .. " supported by parser")
	else
		H.check(allOpsSeen[op] == true, "opcode @" .. op .. " covered by real ending files")
	end
end

-- Spot-check real text and opcode/timing sequences.
local e00 = endings.files.end00
H.eq(e00.ops[1].op, "m", "end00 starts with @m music")
H.eq(e00.ops[1].arg, "bgm/th06_16.mid", "end00 music path")
H.eq(e00.ops[2].op, "s", "end00 setdelay")
H.eq(e00.ops[2].args[1], 70, "end00 longDelay 70")
H.eq(e00.ops[2].args[2], 12, "end00 shortDelay 12")
H.eq(e00.ops[3].op, "b", "end00 background op")
H.eq(e00.ops[3].arg, "data/end/end00.jpg", "end00 background path")
H.eq(e00.ops[4].op, "2", "end00 fade in white")
H.eq(e00.ops[4].args[1], 30000, "end00 initial fade duration 30000")
H.eq(e00.ops[5].op, "w", "end00 wait op")
H.eq(e00.ops[5].args[1], 120, "end00 wait max 120")
H.eq(e00.ops[5].args[2], 120, "end00 wait min 120")
H.eq(e00.ops[6].op, "2", "end00 second fade in white")
H.eq(e00.ops[6].args[1], 180, "end00 second fade duration 180")
local firstText
for i = 1, #e00.ops do
	if e00.ops[i].op == "text" then firstText = e00.ops[i] break end
end
H.check(firstText ~= nil, "end00 first text instruction")
H.eq(firstText.text, "　　人気の無い、夏の日の神社", "real Japanese ending text decoded")
H.eq(firstText.key, "8", "first text block key is physical line 8")
H.eq(firstText.blockLine, 0, "first text block line 0")
H.eq(firstText.blockLines, 4, "first text block has 4 lines")
H.eq(firstText.color, 4210752, "source @c colour recorded")
H.eq(firstText.colorKey, "end_404040", "colour key")
H.eq(#firstText.chunks, 1, "short first line is one chunk")
H.check(firstText.cells[1] ~= nil and data.textCells[firstText.cells[1]].page >= 3, "first text cell on atlas page")
-- Long line (54 bytes) splits into two 32/22-byte chunks like ParseEndFile.
local line9
for i = 1, #e00.ops do
	if e00.ops[i].op == "text" and e00.ops[i].line == 9 then line9 = e00.ops[i] break end
end
H.check(line9 ~= nil, "end00 line 9 text instruction")
H.eq(#line9.chunks, 2, "54-byte line split into two chunks")
H.eq(line9.chunkBytes[1], 32, "chunk 1 is 32 bytes")
H.eq(line9.chunkBytes[2], 22, "chunk 2 is 22 bytes")
H.eq(#line9.cells, 2, "two atlas cells for split line")
local bad = endings.files.end00b
local badEndingLine
for i = 1, #bad.ops do
	local ins = bad.ops[i]
	if ins.op == "text" and ins.text:find("ＢＡＤ　ＥＮＤＩＮＧ　Ｎｏ．１", 1, true) then badEndingLine = ins break end
end
H.check(badEndingLine ~= nil, "bad ending #1 text present in end00b")
H.eq(bad.ops[#bad.ops].op, "F", "end00b ends by switching to staff roll")
local staff = endings.files.staff00
H.eq(staff.ops[1].op, "R", "staff00 starts with clear op")
H.eq(staff.ops[#staff.ops].op, "z", "staff00 ends with end delete")
H.eq(staff.ops[1].op, "R", "staff00 first line @R")
local sawV, sawv, sawA = false, false, 0
for i = 1, #staff.ops do
	local op = staff.ops[i].op
	if op == "V" then
		sawV = true
		H.eq(staff.ops[i].args[1], 300, "staff scroll distance 300")
		H.eq(staff.ops[i].args[2], 4500, "staff scroll duration 4500")
	elseif op == "v" then
		sawv = true
		H.eq(staff.ops[i].args[1], 300, "staff setscroll 300")
	elseif op == "a" then
		sawA = sawA + 1
	end
end
H.check(sawV and sawv and sawA == 17, "staff00 scroll and 17 @a sprite placements")
H.eq(endings.textSlots[1].x, 72, "ending text slot 1 x")
H.eq(endings.textSlots[1].y, 384, "ending text slot 1 y")
H.eq(endings.textSlots[2].x, 320, "ending text slot 2 (chunk 2) x")
H.eq(endings.textSlots[16].y, 496, "ending text slot 16 y")

-- ------------------------------------------------------------ translation key mapping
local tr = data.translations
H.check(tr and tr.en and tr.en["end"], "thcrap ending translations present")
local baseKeyCount = 0
for fid, entries in pairs(tr.en["end"]) do
	local sc = endings.files[fid]
	H.check(sc ~= nil, "translation file parsed as ending: " .. fid)
	local blockKeys = {}
	for i = 1, #sc.ops do
		local ins = sc.ops[i]
		if ins.op == "text" and ins.blockLine == 0 then blockKeys[ins.key] = true end
	end
	for key, entry in pairs(entries) do
		local base = key:sub(1, 1) == "#" and key:sub(2) or key
		H.check(blockKeys[base] == true, "jdiff key matches parsed text block: " .. fid .. ":" .. key)
		H.check(type(entry.lines) == "table" and #entry.lines >= 1, "translation entry has lines: " .. fid .. ":" .. key)
		baseKeyCount = baseKeyCount + 1
	end
end
H.eq(baseKeyCount, 107, "all 107 ending translation keys verified against real blocks")
local mf = io.open(H.DATA_DIR .. "/manifest.json", "rb")
local manifest = mf:read("*a")
mf:close()
H.contains(manifest, '"endUnmatched": 0', "extractor reports zero unmatched ending keys")
H.contains(manifest, '"endFiles": 6', "manifest ending files 6")
H.contains(manifest, '"endEntries": 107', "manifest ending entries 107")
H.contains(manifest, '"textLines": 157', "manifest ending text lines 157")
-- Line/block translation selection helper.
local e8 = Subtitles.GetEndingEntry(tr, "en", "end00", "8", 0, 4)
H.check(e8 and #e8.lines == 1, "block 8 line 0 selects one English line")
H.contains(e8.lines[1], "deserted shrine", "block 8 line 0 translation")
local e9 = Subtitles.GetEndingEntry(tr, "en", "end00", "8", 1, 4)
H.contains(e9.lines[1], "sun had come back", "block 8 line 1 translation")
local e42 = Subtitles.GetEndingEntry(tr, "en", "end00", "42", 0, 1)
H.eq(#e42.lines, 2, "single JP line split into two English lines keeps both")
local e15 = Subtitles.GetEndingEntry(tr, "en", "end00", "15", 0, 2)
H.eq(e15.speaker, "Reimu", "block 15 speaker Remilia/Reimu normalized")
H.contains(e15.lines[1], "how summer should be", "block 15 line 1")
local e63 = Subtitles.GetEndingEntry(tr, "en", "end00", "63", 0, 1)
H.eq(#e63.lines, 2, "extra #63 line merged with base 63 block")
H.eq(e63.lines[2], "Right?", "extra continuation line")
H.eq(Subtitles.GetEndingEntry(tr, "en", "end00", "72", 2, 3), nil, "unmapped trailing blank line returns nil")

-- ------------------------------------------------------------ ending selection matrix (Ending.cpp)
local function expectFile(diff, char, shot, cont, expected)
	local f, why = Ending.SelectFile({ difficulty = diff, character = char, shot = shot, continues = cont })
	H.eq(f, expected, string.format("select diff=%d char=%d shot=%d cont=%d", diff, char, shot, cont))
end
for _, diff in ipairs({ 1, 2, 3 }) do
	expectFile(diff, 0, 0, 0, "end00")
	expectFile(diff, 0, 1, 0, "end01")
	expectFile(diff, 1, 0, 0, "end10")
	expectFile(diff, 1, 1, 0, "end11")
	expectFile(diff, 0, 0, 1, "end00b")
	expectFile(diff, 1, 1, 2, "end10b")
end
for _, cont in ipairs({ 0, 1, 5 }) do
	expectFile(0, 0, 0, cont, "end00b")
	expectFile(0, 0, 1, cont, "end00b")
	expectFile(0, 1, 0, cont, "end10b")
	expectFile(0, 1, 1, cont, "end10b")
end
for _, char in ipairs({ 0, 1 }) do
	for _, shot in ipairs({ 0, 1 }) do
		local f, why = Ending.SelectFile({ difficulty = 4, character = char, shot = shot, continues = 0 })
		H.eq(f, nil, "Extra clear has no ending file")
		H.eq(why, "extra", "Extra selection reason")
	end
end
-- shotType alias accepted too.
H.eq(Ending.SelectFile({ difficulty = 2, character = 1, shotType = 1, continuesUsed = 0 }), "end11",
	"shotType/continuesUsed aliases accepted")
H.check(Ending.IsPlayableFile("end00") and Ending.IsPlayableFile("end11"), "playable ending files")
H.check(not Ending.IsPlayableFile("staff00"), "staff roll is not a standalone ending selection")
H.eq(Ending.NormalizeKind("stage7"), "extra", "legacy kind alias kept for unlock flags")
H.check(Ending.IsKind("stage6") and Ending.IsKind("extra"), "ending unlock kinds validate")
H.contains(Ending.DescribeFile("end00"), "Ending No. 3", "ending file description")

-- ------------------------------------------------------------ VM semantics on real end00
local function newPlayer(fid, opts)
	local st = Ending.NewState(data, fid, opts)
	H.check(st ~= nil, "ending state created: " .. fid)
	return st
end
local st = newPlayer("end00")
local input = { selectHeld = false, selectPressed = false, skipHeld = false }
Ending.Step(st, input)
H.eq(st.fileId, "end00", "end00 active")
H.eq(st.backgroundArg, "data/end/end00.jpg", "first frame loads background")
H.eq(st.musicArg, "bgm/th06_16.mid", "first frame cues music")
H.eq(st.longDelay, 70, "@s sets longDelay 70")
H.eq(st.shortDelay, 12, "@s sets shortDelay 12")
H.eq(st.pauseTimer, 120, "@w120 120 starts pauseTimer 120")
H.eq(st.minWaitPauseFrames, 120, "@w min wait 120")
H.eq(st.scriptTime, 1, "first parse frame increments scriptTime")
H.eq(st.fadeType, Ending.FADE_IN_WHITE, "@2 starts fade in white")
H.eq(st.fadeDuration, 30000, "initial fade duration 30000")
H.eq(st.fadeAlpha, 255, "fade in starts white opaque")
H.eq(st.ptr, 6, "parser stopped after @w (next op @2)")

-- @w120 120 min 120 cannot be skipped early even while select is pressed.
for i = 2, 121 do
	input.selectPressed = true
	Ending.Step(st, input)
end
H.eq(st.pauseTimer, 0, "@w120 pause reaches 0 after 120 frames")
H.eq(st.ptr, 6, "parser stayed paused through the full @w")
H.eq(st.scriptTime, 121, "scriptTime advanced every paused frame")
input.selectPressed = false
-- Next frame parses @2180 and @w180 180.
Ending.Step(st, input)
H.eq(st.fadeDuration, 180, "@2180 resets fade duration")
H.eq(st.fadeTimer, 1, "fade timer ticks on parse/draw frame")
H.eq(st.pauseTimer, 180, "@w180 180 started")
H.eq(st.ptr, 8, "next op is @c after @w180")
-- 180 more pause frames, then frame parses @c and first text line.
for i = 1, 180 do Ending.Step(st, input) end
H.eq(st.pauseTimer, 0, "@w180 done")
Ending.Step(st, input)
H.eq(st.ptr, 10, "first text line drawn, next op is next text line")
H.eq(st.textColor, 4210752, "@c sets textColor")
H.eq(st.textLine, 1, "textLine increments after a line")
H.eq(st.pauseTimer, 70, "default line delay uses longDelay 70")
H.eq(st.minWaitPauseFrames, 70, "line pause min equals longDelay")
H.eq(st.lineActive, true, "line active for subtitles")
H.eq(st.currentLine.key, "8", "current line block key 8")
H.eq(st.currentLine.blockLine, 0, "current line blockLine 0")
H.eq(st.slots[1].kind, "text", "text VM slot 1 active")
H.eq(st.slots[1].cell, firstText.cells[1], "text slot 1 shows first cell")
H.eq(st.slots[1].alpha, 25, "text fade-in alpha frame 1")
H.eq(st.slots[2].kind, "none", "short line leaves chunk-2 slot empty")
-- Continue one more frame and check fade-in progression alpha values.
local expectAlpha = { 51, 76, 102, 127, 153, 178, 204, 229, 255 }
for i = 1, 9 do
	Ending.Step(st, input)
	H.eq(st.slots[1].alpha, expectAlpha[i], "text fade alpha step " .. i)
end
-- Advance 62 more frames to finish the 70-frame line pause and draw line 9
-- (54 bytes -> two chunks at slots 3/4 on row 1).
for i = 1, 62 do Ending.Step(st, input) end
H.eq(st.ptr, 11, "second text line drawn")
H.eq(st.textLine, 2, "textLine 2")
H.eq(st.slots[3].kind, "text", "long-line first chunk on slot 3")
H.eq(st.slots[4].kind, "text", "long-line second chunk on slot 4")
H.eq(st.slots[3].cell, line9.cells[1], "long-line chunk 1 cell")
H.eq(st.slots[4].cell, line9.cells[2], "long-line chunk 2 cell")
H.eq(st.slots[1].alpha, 255, "previous line stays fully visible")
-- Holding select at line break uses shortDelay 12 (IS_PRESSED SELECTMENU).
input.selectHeld = true
for i = 1, 71 do Ending.Step(st, input) end
H.eq(st.ptr, 12, "third text line drawn after previous pause")
H.eq(st.pauseTimer, 12, "select held uses shortDelay 12 for next line")
input.selectHeld = false

-- ------------------------------------------------------------ @r waitreset + background/color swap
-- Advance through block 8's four lines (8..11); after the last line pause the
-- next op is @r1200 4 (clears text VMs and resets textLine=0).
local guard = 0
while st.ptr <= 12 and guard < 500 do Ending.Step(st, input); guard = guard + 1 end
-- Let the last text line's 70-frame pause elapse and parse @r.
for i = 1, 71 do Ending.Step(st, input) end
H.eq(st.ptr, 14, "waitreset @r parsed after first 4-line block")
if st.ptr == 14 then
	H.eq(st.clearTimer, 1200, "@r1200 sets clearTimer 1200")
	H.eq(st.minWaitClearFrames, 4, "@r1300 min wait 4")
	H.eq(st.scriptTime % 1, 0, "scriptTime integer")
	-- Minimum clear wait (4 frames) cannot be skipped; after it select can
	-- end the wait and the clear happens in the same frame as the next parse.
	local guard2 = 0
	while st.clearTimer > 0 and guard2 < 1500 do
		input.selectPressed = true
		Ending.Step(st, input)
		guard2 = guard2 + 1
	end
	H.check(guard2 <= 8, "@r wait skipped after minWaitClearFrames, got " .. guard2 .. " frames")
	input.selectPressed = false
	H.eq(st.textLine, 1, "textLine reset then immediately parses new line 15")
	H.eq(st.currentLine.key, "15", "line 15 active after waitreset")
	H.eq(st.backgroundArg, "data/end/end01.jpg", "@b swapped background to end01 after @r")
	H.eq(st.textColor, 2138144, "@c switched colour after @r")
	H.eq(st.slots[1].kind, "text", "new block text in slot 1 after clear")
	H.eq(st.slots[2].kind, "text", "line 15 long line spans slots 1/2 at row 0")
	H.eq(st.slots[3].kind, "none", "old row-1 slots cleared by @r")
	H.eq(st.slots[1].alpha, 25, "new text line restarts fade-in")
end

-- ------------------------------------------------------------ fade timing (source FadingEffect)
local fstate = newPlayer("end00b")
Ending.Step(fstate, input)
-- end00b starts with @230000 (fade in white), @w120.
H.eq(fstate.fadeType, Ending.FADE_IN_WHITE, "fade in white started")
H.eq(fstate.fadeDuration, 30000, "fade in duration")
H.eq(fstate.fadeAlpha, 255, "fade in alpha starts 255")
H.eq(fstate.fadeTimer, 1, "fade timer starts counting")
-- Direct opcode checks with synthetic micro scripts (all four fade ops,
-- waits with minimum, setdelay, clear, end delete, music fade).
local function microState(ops)
	local pack = { endings = { files = { test = { id = "test", ops = ops } } } }
	local st2 = Ending.NewState(pack, "test")
	H.check(st2 ~= nil, "micro state created")
	return st2
end
local minput = { selectHeld = false, selectPressed = false, skipHeld = false }
local ms = microState({
	{ op = "w", line = 0, args = { 2, 1 } },
	{ op = "0", line = 1, args = { 4 } },
	{ op = "w", line = 2, args = { 4, 4 } },
	{ op = "1", line = 3, args = { 2 } },
	{ op = "w", line = 4, args = { 4, 4 } },
	{ op = "3", line = 5, args = { 2 } },
	{ op = "w", line = 6, args = { 4, 4 } },
	{ op = "M", line = 7, args = { 3 } },
	{ op = "R", line = 8, args = {} },
	{ op = "z", line = 9, args = {} },
})
Ending.Step(ms, minput)
H.eq(ms.pauseTimer, 2, "micro @w max 2")
H.eq(ms.minWaitPauseFrames, 1, "micro @w min 1")
minput.selectPressed = true
Ending.Step(ms, minput)
H.eq(ms.pauseTimer, 1, "min wait still holds after 1 frame")
H.eq(ms.minWaitPauseFrames, 0, "min wait consumed")
Ending.Step(ms, minput)
H.eq(ms.pauseTimer, 0, "pressed select ends remaining @w after min wait")
Ending.Step(ms, minput)
H.eq(ms.fadeType, Ending.FADE_IN_BLACK, "opcode 0 fade in black")
H.eq(ms.fadeDuration, 4, "fade in black duration 4")
H.eq(ms.fadeAlpha, 255, "fade in black starts opaque black")
H.eq(ms.fadeR, 0, "black fade R=0")
H.eq(ms.pauseTimer, 4, "micro wait after fade op")
-- During the 4 wait frames the fade timer increments (opaque -> transparent).
Ending.Step(ms, minput) -- pauseTimer 3, fade timer 1 -> alpha 255 - floor(255/4) = 192
H.eq(ms.fadeAlpha, 192, "fade in alpha steps down")
Ending.Step(ms, minput) -- timer 2 -> 128
H.eq(ms.fadeAlpha, 128, "fade in alpha mid")
Ending.Step(ms, minput) -- timer 3 -> 64
H.eq(ms.fadeAlpha, 64, "fade in alpha later")
Ending.Step(ms, minput) -- timer 4 -> >= duration -> transparent none
H.eq(ms.fadeType, Ending.FADE_NONE, "fade in finishes to NO_FADE")
H.eq(ms.fadeAlpha, 0, "fade in ends transparent")
minput.selectPressed = false
-- pauseTimer is now 0; the next frame parses @1 (fade out black) and @w4.
Ending.Step(ms, minput)
H.eq(ms.fadeType, Ending.FADE_OUT_BLACK, "opcode 1 fade out black")
H.eq(ms.fadeDuration, 2, "fade out black duration 2")
H.eq(ms.fadeAlpha, 0, "fade out starts transparent")
for i = 1, 4 do Ending.Step(ms, minput) end
H.eq(ms.fadeAlpha, 255, "fade out black reaches opaque black and stays")
H.eq(ms.fadeR, 0, "fade out black colour black")
-- pauseTimer 0 now; parse @3 (fade out white) and its @w4.
Ending.Step(ms, minput)
H.eq(ms.fadeType, Ending.FADE_OUT_WHITE, "opcode 3 fade out white")
H.eq(ms.fadeDuration, 2, "fade out white duration 2")
H.eq(ms.fadeAlpha, 0, "fade out white starts transparent")
H.eq(ms.fadeR, 1, "white fade colour white")
for i = 1, 4 do Ending.Step(ms, minput) end
H.eq(ms.fadeAlpha, 255, "fade out white reaches opaque white")
H.eq(Ending.Step(ms, minput), true, "@z finishes ending after @M/@R")
H.eq(ms.musicFadeSeconds, 3, "@M3 sets music fade seconds")
-- Synthetic micro @F: source skips the target file's first physical line.
local microPack = { endings = { files = {
	src = { id = "src", ops = {
		{ op = "a", line = 0, args = { 0, 0, 0 } },
		{ op = "F", line = 1, arg = "data/end/dst.end" },
		{ op = "text", line = 2, text = "never", chunks = { "never" }, cells = { 572 }, color = 1, key = "2", blockLine = 0, blockLines = 1 },
		{ op = "z", line = 3, args = {} },
	} },
	dst = { id = "dst", ops = {
		{ op = "b", line = 0, arg = "data/end/end01.jpg" },
		{ op = "c", line = 1, args = { 2138144 } },
		{ op = "w", line = 2, args = { 2, 2 } },
		{ op = "z", line = 3, args = {} },
	} },
} } }
local fms = Ending.NewState(microPack, "src")
local function stepFrame(st3, inp, n)
	for _ = 1, n or 1 do Ending.Step(st3, inp or minput) end
end
stepFrame(fms, minput, 1)
H.eq(fms.fileId, "dst", "@F switched to dst script")
H.eq(fms.longDelay, 8, "@F resets longDelay to 8")
H.eq(fms.backgroundArg, nil, "@F skipped dst first physical line (@b)")
H.eq(fms.textColor, 2138144, "dst line 1 @c executed after @F in the same frame")
H.eq(fms.pauseTimer, 2, "dst line 2 @w executed after @F")
H.eq(fms.ptr, 4, "@F parser continues to next op after @w")
stepFrame(fms, minput, 2)
H.eq(fms.pauseTimer, 0, "dst wait done")
H.eq(Ending.Step(fms, minput), true, "@F dst reaches @z")

-- ------------------------------------------------------------ real playback in windowed UI
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "gameplay starts")
local simBefore = Play._GetSim()
simBefore.timeline = {}
simBefore.enemies = {}
simBefore.bossPresent = false
simBefore.bosses = {}
simBefore.player.invulnerable = 100000
for i = 1, 20 do env.step(1 / 60) end
local tickBefore = simBefore.tick
-- Open ending from gameplay: pauses the run, releases capture, freezes sim.
H.check(Play.PlayEndingFile("end00", {}), "ending playback starts from gameplay")
H.eq(Play._GetPhase(), "paused", "opening an ending pauses gameplay")
H.check(not Play._IsCapturing(), "ending playback releases keyboard capture")
H.check(Play.IsEndingPlaying(), "ending player active")
H.eq(Play._GetSim().tick, tickBefore, "sim tick frozen while ending plays")
local ps = Play._GetEndingPlayerState()
H.eq(ps.active, true, "player state active")
H.eq(ps.file, "end00", "player state file end00")
local widgets = Play._GetEndingPlayerWidgets()
H.check(widgets.root ~= nil and widgets.canvas ~= nil, "ending widgets created")
H.check(widgets.root:IsShown(), "ending root shown")
H.check(widgets.closeBtn:IsShown(), "Close button visible")
local m = M.GetScreenRect(widgets.canvas)
local lay = ps.layout
H.eq(lay.fullscreen, false, "windowed layout")
H.near(lay.scale, 1, 1e-9, "windowed canvas scale 1")
H.near(lay.left, 8, 1e-9, "windowed canvas left 8")
H.near(lay.top, 34, 1e-9, "windowed canvas top 34")
local ws = Play._GetLayoutScale()
H.near(m.width, 640 * ws, 1e-4, "canvas physical width scales with playfield frame")
H.near(m.height, 480 * ws, 1e-4, "canvas physical height scales with playfield frame")
-- Step one ending frame: music cue, background texture shown, fade white.
env.step(1 / 60)
ps = Play._GetEndingPlayerState()
H.eq(ps.backgroundArg, "data/end/end00.jpg", "background op applied")
H.eq(ps.backgroundSheet, "end00", "background sheet resolved")
H.eq(ps.musicArg, "bgm/th06_16.mid", "music cue recorded")
H.eq(ps.musicPlaying, true, "ending music playing")
H.eq(M.music.playing, endings.audio["bgm/th06_16.mid"].path, "PlayMusic called with ending ogg")
H.check(widgets.bgTex:IsShown(), "background texture shown")
H.contains(widgets.bgTex.path, "tex\\ending_end00.tga", "background texture path")
H.check(widgets.fadeTex:IsShown(), "fade overlay shown")
H.check(widgets.fadeTex.color ~= nil and widgets.fadeTex.color[4] > 0.9, "initial white fade nearly opaque")
H.eq(ps.fadeType, Ending.FADE_IN_WHITE, "fade in white active")
H.eq(Play._GetSim().tick, tickBefore, "sim still frozen after ending tick")

-- Advance to first text line (frame 303 of end00) and verify text sprite draw.
local steps = 1
while Play._GetEndingPlayerState().textLine == 0 and steps < 400 do
	env.step(1 / 60)
	steps = steps + 1
end
H.eq(Play._GetEndingPlayerState().textLine, 1, "first text line reached")
H.eq(steps, 303, "first end00 text line appears at source frame 303")
ps = Play._GetEndingPlayerState()
H.eq(ps.slots[1].kind, "text", "text slot active in playback")
H.check(widgets.slotTextures[1]:IsShown(), "text slot texture shown")
H.contains(widgets.slotTextures[1].path, "tex\\text", "text slot uses text atlas")
H.near(widgets.slotTextures[1]:GetWidth(), data.textCells[ps.slots[1].cell].w, 1e-6, "text slot cell width")
H.near(widgets.slotTextures[1]:GetHeight(), 18, 1e-6, "text slot cell height")
local pnt = widgets.slotTextures[1]:GetPoint(1)
H.eq(pnt, "TOPLEFT", "text slot top-left anchor")
local _, _, _, sx, sy = widgets.slotTextures[1]:GetPoint(1)
H.near(sx, 72, 1e-6, "text slot 1 x=72 (script 8)")
H.near(sy, -384, 1e-6, "text slot 1 y=384")

-- ------------------------------------------------------------ ending subtitle overlay
-- Default delay 0.4s = 24 ticks; hidden until age 24, then covers the JP rect.
H.eq(Settings.GetLocale(), "en", "subtitle locale en")
local subState = ps.subtitle
H.eq(subState.visible, false, "subtitle hidden at line age 0")
H.eq(Play._GetEndingPlayerState().lineAge, 0, "ending line starts at age 0")
for i = 1, 23 do env.step(1 / 60) end
H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "subtitle still hidden at age 23")
env.step(1 / 60)
ps = Play._GetEndingPlayerState()
H.eq(ps.subtitle.visible, true, "subtitle visible after 24-tick delay")
H.eq(ps.subtitle.key, "8", "subtitle block key")
H.eq(ps.subtitle.blockLine, 0, "subtitle block line")
H.eq(ps.subtitle.locale, "en", "subtitle locale")
H.contains(ps.subtitle.text, "The deserted shrine on a summer day.", "English ending line shown")
H.check(widgets.subFrame:IsShown() and widgets.subBg:IsShown() and widgets.subText:IsShown(),
	"subtitle widgets shown")
H.contains(widgets.subText:GetText(), "The deserted shrine", "subtitle FontString text")
H.check(widgets.subBg.color ~= nil and widgets.subBg.color[4] >= 0.97, "subtitle near-opaque dark backing")
local sp = ps.subtitle
H.check(sp.panelX <= sp.jpX + 1e-6 and sp.panelY <= sp.jpY + 1e-6, "subtitle panel starts at/above JP rect")
H.check(sp.panelX + sp.panelW >= sp.jpX + sp.jpW - 1e-6, "subtitle panel covers JP rect width")
H.check(sp.panelY + sp.panelH >= sp.jpY + sp.jpH - 1e-6, "subtitle panel covers JP rect height")
H.near(sp.jpX, 72, 1e-6, "JP rect x from slot 1")
H.near(sp.jpY, 384, 1e-6, "JP rect y from slot 1")
H.near(sp.jpW, data.textCells[ps.slots[1].cell].w, 1e-6, "JP rect width from atlas cell")
-- No per-frame text churn once the subtitle is already rendered.
local textCalls = M.textCalls
for i = 1, 10 do env.step(1 / 60) end
H.eq(M.textCalls, textCalls, "no FontString text updates on steady subtitle frames")
-- Locale off hides immediately; restoring en shows again after new line.
Settings.SetLocale("off")
env.step(1 / 60)
H.eq(Play._GetEndingPlayerState().subtitle.visible, false, "locale off hides ending subtitle")
H.check(not widgets.subFrame:IsShown(), "subtitle frame hidden when locale off")
Settings.SetLocale("en")
env.step(1 / 60)
H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "restoring locale shows subtitle again")
-- Delay 0 shows on the same line draw (no hidden frames).
Settings.SetSubtitleDelay(0)
env.step(1 / 60)
H.eq(Settings.GetSubtitleDelay(), 0, "subtitle delay 0 accepted")
H.eq(Play._GetEndingPlayerState().subtitle.visible, true, "delay 0 keeps subtitle visible")
Settings.SetSubtitleDelay(0.4)

-- Advance with select held/pressed to reach Reimu's two-chunk line 15 and check
-- speaker overlay + two-chunk JP rect coverage after the @r clear/background swap.
-- Use delay 0 here so the overlay is visible on the first line frame (the
-- 24-tick delay timing is verified above); holding Z shortens line pauses to
-- 12 frames, shorter than the 24-tick default delay.
Settings.SetSubtitleDelay(0)
env.keyDown(Play._GetFrame(), "Z")
for i = 1, 2200 do
	if Play._GetEndingPlayerState().currentKey == "15" then break end
	env.step(1 / 60)
end
env.keyUp(Play._GetFrame(), "Z")
ps = Play._GetEndingPlayerState()
H.eq(ps.file, "end00", "still in end00")
H.eq(ps.backgroundArg, "data/end/end01.jpg", "second background swapped in playback")
H.contains(widgets.bgTex.path, "tex\\ending_end01.tga", "background texture switched to end01")
H.eq(ps.currentKey, "15", "Reached Reimu line block 15 via @r")
H.eq(ps.currentBlockLine, 0, "line 15 is first line of block 15")
H.eq(ps.textLine, 1, "@r reset textLine to 0 before line 15")
H.eq(ps.slots[1].kind, "text", "line 15 chunk 1 slot active")
H.eq(ps.slots[2].kind, "text", "line 15 chunk 2 slot active")
H.eq(ps.subtitle.visible, true, "line 15 subtitle visible immediately with delay 0")
Settings.SetSubtitleDelay(0.4)
H.eq(ps.subtitle.speaker, "Reimu", "speaker extracted from thcrap markup")
H.contains(ps.subtitle.text, "how summer should be", "line 15 English text")
H.check(widgets.subSpeaker:IsShown(), "speaker FontString shown")
H.eq(widgets.subSpeaker:GetText(), "Reimu", "speaker FontString text")
H.eq(ps.subtitle.jpX, 72, "two-chunk JP rect union starts x=72")
H.check(ps.subtitle.jpX + ps.subtitle.jpW >= 320 + data.textCells[ps.slots[2].cell].w - 1e-6,
	"subtitle backing covers both chunks through x=320+width")
H.check(ps.subtitle.panelX <= ps.subtitle.jpX and ps.subtitle.panelX + ps.subtitle.panelW >= ps.subtitle.jpX + ps.subtitle.jpW,
	"subtitle panel covers the full two-chunk line")
-- Close via Esc restores paused gameplay and the exact sim state.
local tickPaused = Play._GetSim().tick
env.keyDown(Play._GetFrame(), "ESCAPE")
H.check(not Play.IsEndingPlaying(), "Esc closes ending playback")
H.check(not widgets.root:IsShown(), "ending root hidden after close")
H.check(not widgets.subFrame:IsShown(), "ending subtitle hidden after close")
H.eq(Play._GetPhase(), "paused", "returns to paused gameplay")
H.eq(Play._GetSim().tick, tickPaused, "sim tick unchanged after ending close")
H.check(M.music.playing == nil, "ending music stopped on close")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "gameplay resumes after ending")
Play._GetButtons().closeFooter:Click()
H.eq(Play._GetPhase(), "hidden", "window closed")
Play.Open()

-- ------------------------------------------------------------ staff roll + @F + completion
local sst = newPlayer("staff00", { hasSeenEnding = true })
local sinput = { selectHeld = false, selectPressed = false, skipHeld = false }
Ending.Step(sst, sinput)
H.eq(sst.backgroundArg, "data/end/staff00.jpg", "staff background loaded")
H.eq(sst.backgroundPosY, 300, "@v300 sets scroll start")
H.eq(sst.musicArg, "bgm/th06_17.mid", "staff music")
local staffFrames = 1
local sawStaffSlot = false
local sawScrollSpeed = false
local sawScrollMove = false
while not sst.finished and staffFrames < 12000 do
	Ending.Step(sst, sinput)
	staffFrames = staffFrames + 1
	if not sawStaffSlot and sst.slots[1].kind == "staff" then
		sawStaffSlot = true
	end
	if math.abs((sst.backgroundScrollSpeed or 0) - 300 / 4500) < 1e-9 then
		sawScrollSpeed = true
	end
	if sst.backgroundPosY > 0 and sst.backgroundPosY < 300 then sawScrollMove = true end
	if staffFrames > 1300 then
		sinput.selectPressed = true
	end
end
H.check(sst.finished, "staff00 reaches @z")
H.check(sawStaffSlot, "staff00 @a created a staff ANM VM in a slot")
H.check(sawScrollSpeed, "@V300 4500 sets scroll speed 300/4500")
H.check(sawScrollMove, "@V scroll moves backgroundPos.y down from 300")
H.eq(sst.backgroundPosY, 0, "staff background scroll clamps at 0")
H.eq(sst.backgroundScrollSpeed, 0, "scroll speed cleared at 0")
H.eq(sst.musicFadeSeconds, 5, "@M5 music fade seconds")
-- Full end00 playback (fast-forward with skip held, hasSeenEnding) switches
-- to staff00 via @F and finishes at staff00's @z.
local fst = newPlayer("end00", { hasSeenEnding = true })
local finput = { selectHeld = false, selectPressed = true, skipHeld = true }
local fframes = 0
local switched = false
while not fst.finished and fframes < 20000 do
	Ending.Step(fst, finput)
	fframes = fframes + 1
	if fst.fileId == "staff00" then switched = true end
end
H.check(fst.finished, "end00 finishes through @F staff roll")
H.check(switched, "end00 @F switches to staff00 script")
H.eq(fst.longDelay, 8, "@F resets longDelay to 8")
H.check(fframes > 100 and fframes < 20000, "full ending fast-forward frame count plausible: " .. fframes)

-- ------------------------------------------------------------ ending panel + commands
M.messages = {}
env.command("/fpttouhou ending list")
H.check(H.findMessage(env, "Endings: Stage 6 locked") ~= nil, "ending list status locked")
H.check(H.findMessage(env, "no ending file") ~= nil, "status notes Extra has no ending file")
H.check(Play.OpenEnding(), "OpenEnding() opens the ending list panel")
H.check(Play.IsEndingOpen(), "ending panel open")
local es = Play._GetEndingState()
H.eq(es.open, true, "ending state open")
H.eq(es.playing, false, "not playing while panel open")
H.eq(es.file, "end00", "default selected end00")
H.eq(es.pageCount, 7, "seven real ending-list entries")
local eb = Play._GetEndingButtons()
H.eq(eb.title:GetText(), "ENDINGS", "panel title")
H.contains(eb.pageTitle:GetText(), "Ending No. 3", "panel shows selected ending label")
H.contains(eb.body:GetText(), "end00", "panel lists end00")
H.contains(eb.body:GetText(), "end11", "panel lists end11")
H.contains(eb.body:GetText(), "staff00", "panel lists staff roll")
H.contains(eb.note:GetText(), "Preview", "locked ending marked Preview")
H.check(not eb.prev.enabled, "Prev disabled on first ending")
H.check(eb.next.enabled, "Next enabled on first ending")
H.check(eb.play.enabled, "Play button enabled")
eb.next:Click()
H.eq(Play._GetEndingState().file, "end00b", "Next selects end00b")
H.check(eb.prev.enabled, "Prev enabled after moving")
Play.NextEndingPage()
H.eq(Play._GetEndingState().file, "end01", "NextEndingPage selects end01")
Play.PrevEndingPage()
H.eq(Play._GetEndingState().file, "end00b", "PrevEndingPage goes back")
env.command("/fpttouhou ending next")
H.eq(Play._GetEndingState().file, "end01", "ending next command cycles list")
H.check(H.findMessage(env, "Ending selected: end01") ~= nil, "ending next command message")
-- Play selected ending from panel; closing returns to the panel.
eb = Play._GetEndingButtons()
eb.play:Click()
H.check(Play.IsEndingPlaying(), "Play Ending starts selected file")
H.eq(Play._GetEndingPlayerState().file, "end01", "played selected end01")
H.check(not Play.IsEndingOpen(), "panel hidden during playback")
env.step(1 / 60)
H.eq(M.music.playing, endings.audio["bgm/th06_16.mid"].path, "ending playlist cue works")
Play._GetEndingPlayerWidgets().closeBtn:Click()
H.check(not Play.IsEndingPlaying(), "Close button stops playback")
H.check(Play.IsEndingOpen(), "closing playback from panel returns to panel")
H.eq(Play._GetEndingState().file, "end01", "panel selection kept")
Play._GetEndingButtons().back:Click()
H.check(not Play.IsEndingOpen(), "Back closes ending panel")
H.check(not Play.IsEndingPlaying(), "no playback remains")
-- Commands: play <file>, stage6, extra, close.
M.messages = {}
env.command("/fpttouhou ending play end10")
H.check(Play.IsEndingPlaying(), "ending play command starts end10")
H.eq(Play._GetEndingPlayerState().file, "end10", "end10 playing")
H.check(H.findMessage(env, "Ending started: end10") ~= nil, "ending play message")
env.command("/fpttouhou ending close")
H.check(not Play.IsEndingPlaying(), "ending close stops playback")
H.check(H.findMessage(env, "Ending closed") ~= nil, "ending close message")
env.command("/fpttouhou ending extra")
H.check(Play.IsEndingOpen() and not Play.IsEndingPlaying(), "ending extra opens list only")
H.contains(Play._GetEndingButtons().note:GetText(), "no ending file", "Extra note explains no ending file")
env.command("/fpttouhou ending close")
env.command("/fpttouhou ending stage6")
H.check(Play.IsEndingPlaying(), "ending stage6 command plays real chosen ending")
H.check(H.findMessage(env, "Ending started: end00") ~= nil, "stage6 route selection message")
Play.CloseEnding()
-- Footer Ending toggles the ending list panel.
Play._GetButtons().endingFooter:Click()
H.check(Play.IsEndingOpen(), "footer Ending opens real ending list")
Play._GetButtons().endingFooter:Click()
H.check(not Play.IsEndingOpen(), "footer Ending closes ending list")

-- ------------------------------------------------------------ unlock flags, clear routes, persistence
local env2 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = {
		play = {
			stage = 6, difficulty = 1, character = 0, shot = 0,
			endingStage6 = false, endingExtra = false, extraUnlocked = true,
		},
	},
})
local T2, Play2, Settings2 = env2.T, env2.T.Play, env2.T.Settings
local db2 = rawget(_G, "FlightpathTouhouDB")
Play2._GetButtons().resume:Click()
H.eq(Play2._GetPhase(), "playing", "stage 6 run starts")
local sim2, combat2 = Play2._GetSim(), Play2._GetCombat()
combat2.godMode = true
sim2.timeline = {}
sim2.enemies = {}
sim2.bossPresent = false
sim2.bosses = {}
sim2.player.invulnerable = 100000
env2.runUntil(function() return Play2._GetPhase() ~= "playing" end, 2)
H.eq(Play2._GetPhase(), "clear", "Stage 6 cleared")
H.eq(Settings2.GetEndingUnlocked("stage6"), true, "Stage 6 clear unlocks stage6 ending")
H.eq(db2.play.endingStage6, true, "endingStage6 persisted true")
H.contains(Play2._GetOverlayDesc(), "Ending unlocked", "clear card announces ending")
local cardEnding = Play2._GetButtons().ending
H.check(cardEnding:IsShown(), "View Ending shown on Stage 6 clear card")
-- Selected route ReimuA Normal no continues -> real end00 playback.
cardEnding:Click()
H.check(Play2.IsEndingPlaying(), "View Ending plays real ending")
H.eq(Play2._GetEndingPlayerState().file, "end00", "Stage 6 clear plays end00 for ReimuA Normal")
H.check(not Play2._GetEndingButtons().panel:IsShown(), "ending panel hidden during card playback")
Play2.CloseEnding()
H.eq(Play2._GetPhase(), "clear", "closing ending returns to clear card")
H.check(Play2._GetButtons().ending:IsShown(), "View Ending still available")
-- Different selection route (MarisaB Hard) selects end11 from the menu route.
Play2._GetButtons().closeFooter:Click()
H.eq(Play2._GetPhase(), "hidden", "closed after Stage 6 clear")
H.assertSerializable(db2, "DB after Stage 6 clear ending")
H.check(Play2.Open(), "reopen menu")
Play2.SetShotName("MarisaB")
Play2.SetDifficulty(2)
H.check(Play2.OpenEnding("stage6"), "OpenEnding stage6 from selection")
H.eq(Play2._GetEndingPlayerState().file, "end11", "MarisaB Hard selects end11")
Play2.CloseEnding()
Play2.SetShotName("ReimuB")
Play2.SetDifficulty(0)
H.check(Play2.OpenEnding("stage6"), "OpenEnding stage6 Easy")
H.eq(Play2._GetEndingPlayerState().file, "end00b", "Easy selects bad ending end00b")
Play2.CloseEnding()
Play2.Close()

-- Reload persistence keeps endingStage6 flag and ending list selection.
local env3 = H.boot({
	dataPack = true, apiCostMs = 0.00005,
	seed = { play = { endingStage6 = true, endingExtra = false } },
})
local Play3 = env3.T.Play
local db3 = rawget(_G, "FlightpathTouhouDB")
H.eq(env3.T.Settings.GetEndingUnlocked("stage6"), true, "boot restores endingStage6")
Play3._GetButtons().endingFooter:Click()
H.check(Play3.IsEndingOpen(), "restored session opens ending list")
H.check(not Play3._GetEndingButtons().note:GetText():find("Preview", 1, true),
	"unlocked ending has no Preview prefix")
Play3._GetEndingButtons().back:Click()
H.assertSerializable(db3, "DB after ending reload")

-- ------------------------------------------------------------ fullscreen ending layout
-- Fresh boot so this env's frame stepping is not affected by earlier
-- multi-boot tests (mock_wow's UpdateFrames is a global function).
local envFS = H.boot({ dataPack = true, apiCostMs = 0.00005 })
Play = envFS.T.Play
Settings = envFS.T.Settings
M = envFS.M
env = envFS
data = envFS.T.Stage1.LoadPack()
endings = data.endings
local origW, origH = UIParent:GetWidth(), UIParent:GetHeight()
Play.Open()
Settings.SetPlayFullscreen(true)
Play.RefreshLayoutScale()
H.check(Play.IsFullscreen(), "fullscreen enabled")
for _, dim in ipairs({ { 1920, 1080 }, { 2560, 1440 }, { 1366, 768 }, { 1920, 1200 } }) do
	UIParent:SetSize(dim[1], dim[2])
	Play.RefreshLayoutScale()
	Play.PlayEndingFile("end00b", {})
	env.frames(2)
	local ps = Play._GetEndingPlayerState()
	local lay = ps.layout
	local scale = math.min(dim[1] / 640, dim[2] / 480)
	H.near(lay.scale, scale, 1e-6, "ending canvas contain scale fullscreen " .. dim[1] .. "x" .. dim[2])
	H.near(lay.left, (dim[1] - 640 * scale) / 2, 1e-6, "ending canvas centered x")
	H.near(lay.top, (dim[2] - 480 * scale) / 2, 1e-6, "ending canvas centered y")
	local w = Play._GetEndingPlayerWidgets()
	local rect = M.GetScreenRect(w.canvas)
	H.near(rect.left, lay.left, 1e-4, "fullscreen canvas screen left")
	H.near(rect.top, dim[2] - lay.top, 1e-4, "fullscreen canvas screen top")
	H.near(rect.width, 640 * scale, 1e-3, "fullscreen canvas screen width")
	H.near(rect.height, 480 * scale, 1e-3, "fullscreen canvas screen height")
	H.check(w.root:IsShown(), "ending root covers fullscreen")
	-- Subtitle overlay rect scales with the canvas/playfield (same logical cover).
	if ps.subtitle.visible then
		local sp = ps.subtitle
		local sx0 = rect.left + sp.panelX * scale
		local sy0 = rect.top - sp.panelY * scale
		H.check(sx0 <= rect.left + sp.jpX * scale + 1e-3, "fullscreen subtitle starts at JP rect")
		H.check(sy0 >= rect.top - (sp.jpY + sp.jpH) * scale - 1e-3, "fullscreen subtitle top covers JP rect")
	end
	Play.CloseEnding()
end
-- Fullscreen ending subtitle + text cell scaling: the same logical overlay
-- covers the JP rect in physical screen coordinates at the canvas scale.
UIParent:SetSize(1920, 1080)
Play.RefreshLayoutScale()
Play.PlayEndingFile("end00", {})
env.frames(330)
ps = Play._GetEndingPlayerState()
H.eq(ps.textLine, 1, "fullscreen first ending text line reached")
H.eq(ps.subtitle.visible, true, "fullscreen ending subtitle visible after delay")
H.check(ps.subtitle.speaker ~= nil or ps.subtitle.text ~= "", "fullscreen subtitle text present")
local fsScale = ps.layout.scale
local fsW = Play._GetEndingPlayerWidgets()
local fsRect = M.GetScreenRect(fsW.canvas)
local fsp = ps.subtitle
H.check(fsp.panelX <= fsp.jpX + 1e-6 and fsp.panelX + fsp.panelW >= fsp.jpX + fsp.jpW - 1e-6,
	"fullscreen subtitle covers JP rect width in logical coords")
local panelLeftScreen = fsRect.left + fsp.panelX * fsScale
local panelRightScreen = fsRect.left + (fsp.panelX + fsp.panelW) * fsScale
local jpLeftScreen = fsRect.left + fsp.jpX * fsScale
local jpRightScreen = fsRect.left + (fsp.jpX + fsp.jpW) * fsScale
H.check(panelLeftScreen <= jpLeftScreen + 1e-3 and panelRightScreen >= jpRightScreen - 1e-3,
	"fullscreen subtitle covers JP rect in screen coordinates")
local cell = data.textCells[ps.slots[1].cell]
local slotRect = M.GetScreenRect(fsW.slotTextures[1])
H.near(slotRect.width, cell.w * fsScale, 1e-3, "fullscreen ending text scales with field")
H.near(slotRect.height, 18 * fsScale, 1e-3, "fullscreen ending text height scales with field")
Play.CloseEnding()
-- Windowed restore.
UIParent:SetSize(origW, origH)
Settings.SetPlayFullscreen(false)
Play.RefreshLayoutScale()
Play.PlayEndingFile("end00b", {})
env.frames(1)
local layW = Play._GetEndingPlayerState().layout
H.eq(layW.fullscreen, false, "fullscreen toggle off restores windowed ending layout")
H.near(layW.scale, 1, 1e-9, "windowed ending scale restored")
H.near(layW.left, 8, 1e-9, "windowed ending left restored")
H.near(layW.top, 34, 1e-9, "windowed ending top restored")
Play.CloseEnding()
Play.Close()

-- ------------------------------------------------------------ sim/replay parity (ending playback is presentation only)
local envA = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0 } } })
local envB = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0 } } })
local function startRun(env)
	local P = env.T.Play
	P.Open()
	P._GetButtons().resume:Click()
	local sim = P._GetSim()
	return P, sim
end
local PA, simA = startRun(envA)
local PB, simB = startRun(envB)
envA.keyDown(PA._GetFrame(), "Z")
envB.keyDown(PB._GetFrame(), "Z")
for i = 1, 40 do envA.step(1 / 60); envB.step(1 / 60) end
-- In B open a real ending for 150 frames, close it, then resume the same run.
H.check(PB.PlayEndingFile("end00", {}), "B ending opens mid-run")
for i = 1, 150 do envB.step(1 / 60) end
PB.CloseEnding()
PB._GetButtons().resume:Click() -- pause card Resume
for i = 1, 30 do envA.step(1 / 60); envB.step(1 / 60) end
local sA, sB = PA._GetSim(), PB._GetSim()
H.eq(sB.tick, sA.tick, "sim tick parity after ending pause/resume")
H.eq(sB.score, sA.score, "sim score parity after ending pause/resume")
H.eq(sB.graze, sA.graze, "sim graze parity after ending pause/resume")
H.eq(sB.rngSeed, sA.rngSeed, "sim RNG seed parity after ending pause/resume")
H.eq(sB.rngGeneration, sA.rngGeneration, "sim RNG generation parity after ending pause/resume")
H.eq(sB.player.x, sA.player.x, "sim player x parity")
H.eq(sB.player.y, sA.player.y, "sim player y parity")
H.eq(PA._GetCombat().shotsFired, PB._GetCombat().shotsFired, "shots fired parity")
envA.keyUp(PA._GetFrame(), "Z")
envB.keyUp(PB._GetFrame(), "Z")
PA.Close()
PB.Close()
-- Short replay record: playback with ending opened/closed mid-way finishes
-- with the exact same final state as plain playback.
local envR = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = { play = { stage = 1, difficulty = 1, character = 0, shot = 0 } } })
local PR = envR.T.Play
PR.Open()
PR._GetButtons().resume:Click()
envR.keyDown(PR._GetFrame(), "Z")
for i = 1, 45 do envR.step(1 / 60) end
envR.keyUp(PR._GetFrame(), "Z")
PR.Close() -- commits a short closed replay
local recs = rawget(_G, "FlightpathTouhouDB").play.replays
local rec = envR.T.Replay.Get(rawget(_G, "FlightpathTouhouDB"), 1)
H.check(rec ~= nil, "short replay recorded")
H.check(PR.StartReplay(rec), "replay playback starts")
for i = 1, 60 do envR.step(1 / 60) end
local plainResult = PR._GetReplayResult()
H.check(plainResult ~= nil, "plain replay result captured")
H.eq(plainResult.reason, "End of replay", "plain replay finished at end")
PR.Close()
-- Play the same record again; open/close an ending mid-playback and resume.
H.check(PR.StartReplay(rec), "replay playback restarts for ending parity")
for i = 1, 15 do envR.step(1 / 60) end
H.check(PR.PlayEndingFile("end00b", {}), "ending opens during replay playback")
H.eq(PR._GetPhase(), "paused", "replay playback paused by ending")
for i = 1, 90 do envR.step(1 / 60) end
PR.CloseEnding()
H.eq(PR._GetPhase(), "paused", "replay remains paused after ending close")
PR._GetButtons().resume:Click()
H.eq(PR._GetPhase(), "playing", "replay resumes after ending close")
for i = 1, 120 do envR.step(1 / 60) end
local pausedResult = PR._GetReplayResult()
H.check(pausedResult ~= nil, "paused replay result captured")
H.eq(pausedResult.reason, plainResult.reason, "replay finish reason unchanged")
H.eq(pausedResult.score, plainResult.score, "replay final score unchanged")
H.eq(pausedResult.ticks, plainResult.ticks, "replay final tick unchanged")
H.eq(pausedResult.playerX, plainResult.playerX, "replay final player x unchanged")
H.eq(pausedResult.playerY, plainResult.playerY, "replay final player y unchanged")
H.eq(pausedResult.shotsFired, plainResult.shotsFired, "replay shots fired unchanged")
H.eq(pausedResult.rngSeed, plainResult.rngSeed, "replay RNG seed unchanged")
PR.Close()

H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "DB after endings suite")
H.finish("endings")
