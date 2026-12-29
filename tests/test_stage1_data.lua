-- Verifies the locally generated Stage 1 data pack (skipped when it has not been built).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local packDir = H.DATA_DIR
local dataFile = io.open(packDir .. "/data.lua", "rb")
if not dataFile then
	print("ALL OK: stage1_data (skipped: local data pack not generated)")
	return
end
dataFile:close()

-- The pack sets the global FlightpathTouhouData; load it into the real global table.
dofile(packDir .. "/data.lua")
local data = assert(FlightpathTouhouData, "data.lua did not define FlightpathTouhouData")
local function countKeys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

H.eq(type(data), "table", "pack table")
H.eq(data.schema, 2, "pack schema")
H.eq(data.packVersion, "0.8.7", "pack version")
H.check(type(data.stages) == "table" and countKeys(data.stages) == 7, "seven stages imported (1..7)")
H.check(data.stage1 == data.stages[1], "stage1 alias")
H.check(data.stage2 == data.stages[2], "stage2 alias")
H.check(data.stage3 == data.stages[3], "stage3 alias")
H.check(data.stage4 == data.stages[4], "stage4 alias")
H.check(data.stage5 == data.stages[5], "stage5 alias")
H.check(data.stage6 == data.stages[6], "stage6 alias")
H.check(data.stage7 == data.stages[7], "stage7 alias")
H.eq(data.font, "msgothic.ttc", "text font recorded")
H.eq(data.source.release, "Japanese 1.02h", "source release")
H.eq(data.source.exeSha256, "9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245", "source exe hash")
H.eq(data.source.private, true, "pack marked private")
H.check(tostring(data.source.note):find("Do not redistribute", 1, true) ~= nil, "pack carries a private-use notice")

local s = data.stage1
H.check(s ~= nil, "stage1 table")
local ecl, std, dlg = s.ecl, s.std, s.dialogue

-- Executable and archive identity.
H.eq(ecl.subCount, 24, "ECL subroutines")
H.eq(#ecl.subs, 24, "parsed subroutines")
H.eq(ecl.instructionCount, 644, "ECL instruction count")
H.eq(ecl.timelineCount, 231, "timeline entry count")
H.eq(#ecl.timeline, 231, "parsed timeline entries")
H.eq(ecl.distinctOpcodes, 64, "distinct opcodes used by Stage 1")
local opSum = 0
for _, n in pairs(ecl.opcodeCounts) do opSum = opSum + n end
H.eq(opSum, 644, "opcode histogram sums to instruction count")

-- First subroutine: sanity-check decoding and raw-word preservation.
local sub0 = ecl.subs[1]
H.eq(#sub0, 12, "Sub0 instruction count")
H.eq(sub0[1].frame, 0, "Sub0 first frame")
H.eq(sub0[1].op, 97, "Sub0 starts with anm_at (op 97)")
H.eq(sub0[1].rank, 255, "Sub0 first instruction runs on every difficulty")
H.eq(#sub0[1].args, 1, "anm_at argument count")
H.eq(sub0[1].args[1], 0, "anm_at argument 0")
H.eq(sub0[1].offset, 112, "first instruction byte offset for jump/call resolution")
H.eq(sub0[1].size, 16, "first instruction byte size")
H.eq(sub0[2].offset, 128, "second instruction byte offset")
H.eq(sub0[2].op, 103, "second instruction is hitbox set")
H.eq(sub0[12].offset, 320, "last Sub0 instruction offset")
H.eq(sub0[12].op, 1, "last Sub0 instruction deletes")
-- A rank-gated instruction exists in Sub2 (op 67, !E is not the same as rank 255).
local rankGated = 0
for _, instr in ipairs(ecl.subs[3]) do
	if instr.op == 67 and instr.rank ~= 255 then rankGated = rankGated + 1 end
end
H.check(rankGated >= 1, "rank-gated bullet instructions preserved")

-- Timeline entries and counts.
local tl = ecl.timeline
H.eq(tl[1].time, 128, "first timeline time")
H.eq(tl[1].arg, 0, "first timeline arg (sub 0)")
H.eq(tl[1].op, 0, "first timeline op (enemy create)")
H.eq(#tl[1].args, 5, "enemy create has five raw words")
-- Raw floats 60.0, -32.0, 0.0; packed life=8/item=-1; score=300.
H.eq(tl[1].args[1], 0x42700000, "timeline x raw word is 60.0f")
H.eq(tl[1].args[2], 0xC2000000, "timeline y raw word is -32.0f")
H.eq(tl[1].args[3], 0, "timeline z raw word is 0.0f")
H.eq(tl[1].args[4], 0xFFFF0008, "life 8, itemDrop -1")
H.eq(tl[1].args[5], 300, "score 300")
for i = 2, #tl do
	H.check(tl[i].time >= tl[i - 1].time, "timeline is non-decreasing at " .. i)
end
H.eq(s.timelineOpCounts["0"], 103, "timeline normal enemy waves")
H.eq(s.timelineOpCounts["2"], 102, "timeline mirrored enemy waves")
H.eq(s.timelineOpCounts["4"], 10, "timeline random waves")
H.eq(s.timelineOpCounts["6"], 9, "timeline mirrored random waves")
H.eq(s.timelineOpCounts["8"], 2, "timeline dialogue cues")
H.eq(s.timelineOpCounts["9"], 3, "timeline dialogue waits")
H.eq((s.timelineOpCounts["0"] + s.timelineOpCounts["2"] + s.timelineOpCounts["4"] + s.timelineOpCounts["6"]), 224, "enemy wave total")
H.eq(tl[#tl].time, 5283, "last timeline time")

-- Stage metadata and dialogue.
H.eq(std.objects, 13, "STD background object count")
H.eq(std.faces, 343, "STD face count")
H.eq(#std.objectList, 13, "decoded STD object list")
H.eq(std.quadCount, 343, "decoded STD quad count")
H.eq(#std.instances, 90, "decoded STD instance list")
H.eq(#std.script, 21, "decoded STD stage script entries")
H.eq(std.objectList[1].zLevel, 0, "first STD object z level")
H.eq(#std.objectList[1].quads, 56, "first STD object quad count")
H.eq(std.script[1].op, 1, "STD script starts with fog op")
H.near(std.script[1].args[2], 310.0, 1e-4, "STD initial fog near plane")
H.near(std.script[1].args[3], 900.0, 1e-4, "STD initial fog far plane")
H.eq(std.script[2].op, 2, "STD second op is camera facing")
H.eq(std.script[#std.script].frame, -1, "STD script final camera key frame -1")
H.near(std.script[#std.script].args[2], -2050.0, 1e-4, "STD final camera y")
H.near(std.script[#std.script].args[3], 300.0, 1e-4, "STD final camera z")
H.contains(std.stageName, "Mystic Flier", "stage name")
H.eq(std.songNames[1], "ほおずきみたいに紅い魂", "stage theme")
H.eq(std.songNames[2], "妖魔夜行", "boss theme")
H.eq(std.songPaths[1], "bgm/th06_02.mid", "stage theme path")
H.eq(std.songPaths[2], "bgm/th06_03.mid", "boss theme path")
H.eq(dlg.entries, 4, "dialogue entries")
H.eq(dlg.lineCount, 43, "dialogue text lines")
H.eq(#dlg.lines, 43, "stored dialogue lines")
H.check(dlg.lines[1]:find("久々のお仕事だわ", 1, true) ~= nil, "first Reimu dialogue line decoded from Shift-JIS")
H.check(dlg.lines[2]:find("気持ちいいわね", 1, true) ~= nil, "second dialogue line decoded")
H.eq(type(dlg.lines[1]), "string", "dialogue stored as UTF-8 text")
-- Structured message VM scripts (0.6.0): 12 raw entries, 4 unique scripts.
H.eq(dlg.entryCount, 12, "12 raw msg1 scripts")
H.eq(countKeys(dlg.scripts), 12, "all msg scripts decoded")
H.eq(dlg.scripts[0][1].o, 1, "msg script 0 starts with portrait script")
H.eq(dlg.scripts[0][1].a[1], 0, "portrait idx 0")
local textOps, cellOps = 0, 0
for _, ins in ipairs(dlg.scripts[0]) do
	if ins.o == 3 then
		textOps = textOps + 1
		if ins.cell then cellOps = cellOps + 1 end
	end
end
H.eq(textOps, 26, "dialogue script 0 has 26 TEXTDIALOGUE ops")
H.eq(cellOps, 26, "every dialogue text op has an atlas cell")
H.eq(dlg.scripts[0][1 + 3].o, 3, "first op at time 60 is dialogue text")
H.check(dlg.scripts[0][4].text:find("久々", 1, true) ~= nil, "script instruction text keeps UTF-8")
H.check(type(dlg.textCells) == "table" and countKeys(dlg.textCells) == 797, "797 shared text atlas cells (stages 1-7 + bomb names + real endings)")
H.check(dlg.font ~= nil and #dlg.font > 0, "text font recorded")
-- Text-atlas pagination: cells 1..259 on text.tga, 260..534 on text2.tga,
-- 535..765 on text3.tga (568..571 are the four bomb names; ending text
-- cells start at 572) and 766..797 on text4.tga.
H.eq(dlg.textCells[259].page, 1, "page 1 last cell")
H.eq(dlg.textCells[260].page, 2, "page 2 first cell")
H.eq(dlg.textCells[534].page, 2, "page 2 last cell")
H.eq(dlg.textCells[535].page, 3, "page 3 first cell")
H.eq(dlg.textCells[571].page, 3, "bomb name last cell on page 3")
H.eq(dlg.textCells[765].page, 3, "page 3 last cell")
H.eq(dlg.textCells[766].page, 4, "page 4 first cell")
H.eq(dlg.textCells[797].page, 4, "page 4 last cell")
local pageCounts = { 0, 0, 0, 0 }
for _, cell in pairs(dlg.textCells) do
	local p = cell.page or 1
	pageCounts[p] = (pageCounts[p] or 0) + 1
end
H.eq(pageCounts[1], 259, "259 cells on text page 1")
H.eq(pageCounts[2], 275, "275 cells on text page 2")
H.eq(pageCounts[3], 231, "231 cells on text page 3")
H.eq(pageCounts[4], 32, "32 cells on text page 4")
-- Player bomb names (0.8.2): four shared entries in shotKey order.
H.check(type(data.bombNames) == "table" and #data.bombNames == 4, "four shared bomb names")
H.eq(data.stage1.bombNames, data.bombNames, "stage 1 bomb names alias")
H.eq(data.stage7.bombNames, data.bombNames, "stage 7 bomb names alias")
for i = 1, 4 do
	local b = data.bombNames[i]
	H.eq(b.id, i - 1, "bomb name id " .. i)
	H.check(type(b.name) == "string" and b.name:find("「", 1, true) ~= nil, "bomb name decoded " .. i)
	H.eq(b.cell, 567 + i, "bomb name cell id " .. i)
	H.eq(dlg.textCells[b.cell].page, 3, "bomb name cell on page 3 " .. i)
	H.eq(b.sprite, 1, "bomb portrait sprite " .. i)
	H.eq(b.face, (i == 2 or i == 3) and "b" or "a", "bomb portrait face " .. i)
end
H.check(s.sheets.text ~= nil and s.sheets.text2 ~= nil and s.sheets.text3 ~= nil and s.sheets.text4 ~= nil, "stage 1 sees all four text atlas pages")
H.eq(s.sheets.text.width, 1024, "text page 1 width")
H.eq(s.sheets.text.height, 1024, "text page 1 height")
H.eq(s.sheets.text2.width, 1024, "text page 2 width")
H.eq(s.sheets.text2.height, 1024, "text page 2 height")
H.eq(s.sheets.text3.width, 1024, "text page 3 width")
H.eq(s.sheets.text3.height, 1024, "text page 3 height")
H.eq(s.sheets.text4.width, 1024, "text page 4 width")
H.eq(s.sheets.text4.height, 512, "text page 4 height")
-- Stage 2 data (same tables merged from shared + stage-specific assets).
local s2 = data.stages[2]
H.check(s2 ~= nil, "stage 2 table")
H.eq(s2.ecl.subCount, 33, "Stage 2 ECL subroutines")
H.eq(s2.ecl.instructionCount, 565, "Stage 2 ECL instruction count")
H.eq(s2.ecl.timelineCount, 473, "Stage 2 timeline entries")
H.eq(s2.ecl.distinctOpcodes, 74, "Stage 2 distinct opcodes")
H.eq(s2.dialogue.entries, 4, "Stage 2 dialogue entries")
H.eq(s2.dialogue.lineCount, 30, "Stage 2 dialogue lines")
H.eq(s2.dialogue.entryCount, 12, "Stage 2 raw msg scripts")
H.eq(countKeys(s2.spellcardNames), 4, "Stage 2 spellcard names")
H.check(s2.spellcardNames[1].name:find("アイシクルフォール", 1, true) ~= nil, "Stage 2 spellcard 3 name")
H.eq(s2.spellcardNames[4].id, 6, "Stage 2 last spellcard id")
H.eq(s2.std.objects, 1, "Stage 2 STD object count")
H.eq(s2.std.quadCount, 4, "Stage 2 STD quad count")
H.eq(#s2.std.instances, 29, "Stage 2 STD instances")
H.eq(#s2.std.script, 34, "Stage 2 STD script entries")
H.contains(s2.std.stageName, "Water Magus", "Stage 2 stage name")
H.eq(s2.std.songNames[1], "ルーネイトエルフ", "Stage 2 theme")
H.eq(s2.audio.stage.source, "bgm/th06_04.wav", "Stage 2 stage BGM source")
H.eq(s2.audio.boss.source, "bgm/th06_05.wav", "Stage 2 boss BGM source")
H.check(s2.sheets.face_stage_a ~= nil and s2.sheets.face_stage_b == nil, "Stage 2 only has the face05a portrait sheet")
H.check(s2.anmFiles.enemies ~= nil and s2.anmFiles.enemies2 ~= nil, "Stage 2 enemy ANMs present")
H.check(s2.anmFiles.effects ~= nil and s2.anmFiles.effects.source == "eff02.anm", "Stage 2 uses eff02")
H.eq(countKeys(s2.anmFiles), 20, "Stage 2 merged ANM count (15 shared incl. staff + 5 own)")
H.eq(countKeys(s2.sheets), 20, "Stage 2 merged sheet count (15 shared incl. 4 text pages + 5 own)")
-- Stage 3 data (ECL/STD/msg3/stage-specific assets/BGM).
local s3 = data.stages[3]
H.check(s3 ~= nil, "stage 3 table")
H.eq(s3.ecl.subCount, 35, "Stage 3 ECL subroutines")
H.eq(s3.ecl.instructionCount, 838, "Stage 3 ECL instruction count")
H.eq(s3.ecl.timelineCount, 418, "Stage 3 timeline entries")
H.eq(s3.ecl.distinctOpcodes, 80, "Stage 3 distinct opcodes")
H.eq(s3.dialogue.entries, 6, "Stage 3 dialogue entries")
H.eq(s3.dialogue.lineCount, 43, "Stage 3 dialogue lines")
H.eq(countKeys(s3.spellcardNames), 7, "Stage 3 spellcard names")
H.check(s3.spellcardNames[1].name:find("芳華絢爛", 1, true) ~= nil, "Stage 3 spellcard 7 name")
H.eq(s3.std.objects, 9, "Stage 3 STD object count")
H.eq(s3.std.quadCount, 220, "Stage 3 STD quad count")
H.eq(#s3.std.instances, 98, "Stage 3 STD instances")
H.eq(#s3.std.script, 36, "Stage 3 STD script entries")
H.contains(s3.std.stageName, "Scarlet Land", "Stage 3 stage name")
H.eq(s3.audio.stage.source, "bgm/th06_06.wav", "Stage 3 stage BGM source")
H.eq(s3.audio.boss.source, "bgm/th06_07.wav", "Stage 3 boss BGM source")
H.check(s3.sheets.face_stage_a ~= nil and s3.sheets.face_stage_b ~= nil, "Stage 3 face06a/b sheets")
H.check(s3.anmFiles.effects ~= nil and s3.anmFiles.effects.source == "eff03.anm", "Stage 3 uses eff03")
H.eq(countKeys(s3.anmFiles), 20, "Stage 3 merged ANM count (no enemies2)")
H.eq(countKeys(s3.sheets), 20, "Stage 3 merged sheet count")
-- Stage 4 data.
local s4 = data.stages[4]
H.check(s4 ~= nil, "stage 4 table")
H.eq(s4.ecl.subCount, 61, "Stage 4 ECL subroutines")
H.eq(s4.ecl.instructionCount, 1969, "Stage 4 ECL instruction count")
H.eq(s4.ecl.timelineCount, 404, "Stage 4 timeline entries")
H.eq(s4.ecl.distinctOpcodes, 89, "Stage 4 distinct opcodes")
H.eq(s4.dialogue.entries, 4, "Stage 4 dialogue entries")
H.eq(s4.dialogue.lineCount, 49, "Stage 4 dialogue lines")
H.eq(countKeys(s4.spellcardNames), 18, "Stage 4 spellcard names")
H.check(s4.spellcardNames[1].name:find("アグニシャイン", 1, true) ~= nil, "Stage 4 spellcard 14 name")
H.eq(s4.std.objects, 5, "Stage 4 STD object count")
H.eq(s4.std.quadCount, 82, "Stage 4 STD quad count")
H.eq(#s4.std.instances, 54, "Stage 4 STD instances")
H.eq(#s4.std.script, 35, "Stage 4 STD script entries")
H.contains(s4.std.stageName, "Save the mind.", "Stage 4 stage name")
H.eq(s4.audio.stage.source, "bgm/th06_08.wav", "Stage 4 stage BGM source")
H.eq(s4.audio.boss.source, "bgm/th06_09.wav", "Stage 4 boss BGM source")
H.check(s4.sheets.face_stage_a ~= nil and s4.sheets.face_stage_b ~= nil, "Stage 4 face08a/b sheets")
H.check(s4.anmFiles.effects ~= nil and s4.anmFiles.effects.source == "eff04.anm", "Stage 4 uses eff04")
H.eq(s4.anmFiles.effects.width, 512, "eff04 padded width")
H.eq(s4.anmFiles.effects.height, 512, "eff04 padded height")
H.check(s4.sheets.fx_cloud.width == 512 and s4.sheets.fx_cloud.height == 512, "eff04 sheet padded to 512x512")
H.eq(countKeys(s4.anmFiles), 20, "Stage 4 merged ANM count")
H.eq(countKeys(s4.sheets), 20, "Stage 4 merged sheet count")
-- Stage 5 data (ECL/STD/msg5/stage-specific assets/BGM; uses text page 2).
local s5 = data.stages[5]
H.check(s5 ~= nil, "stage 5 table")
H.eq(s5.ecl.subCount, 52, "Stage 5 ECL subroutines")
H.eq(s5.ecl.instructionCount, 972, "Stage 5 ECL instruction count")
H.eq(s5.ecl.timelineCount, 238, "Stage 5 timeline entries")
H.eq(s5.ecl.distinctOpcodes, 71, "Stage 5 distinct opcodes")
H.eq(s5.dialogue.entries, 8, "Stage 5 dialogue entries")
H.eq(s5.dialogue.lineCount, 84, "Stage 5 dialogue lines")
H.eq(s5.dialogue.entryCount, 14, "Stage 5 raw msg scripts")
H.eq(countKeys(s5.dialogue.scripts), 14, "Stage 5 all msg scripts decoded")
H.check(s5.dialogue.lines[1]:find("お掃除の邪魔", 1, true) ~= nil, "Stage 5 first dialogue line decoded")
H.eq(countKeys(s5.spellcardNames), 8, "Stage 5 spellcard names")
H.eq(s5.spellcardNames[1].name, "奇術「ミスディレクション」", "Stage 5 spellcard 1 name")
H.eq(s5.spellcardNames[8].name, "メイド秘技「殺人ドール」", "Stage 5 spellcard 8 name")
for i, entry in ipairs(s5.spellcardNames) do
	H.eq(s5.dialogue.textCells[entry.cell].page, 2, "Stage 5 spellcard " .. i .. " cell on text page 2")
end
local stage5Page2TextOps = 0
for _, instrs in pairs(s5.dialogue.scripts) do
	for _, ins in ipairs(instrs) do
		if ins.cell and s5.dialogue.textCells[ins.cell].page == 2 then
			stage5Page2TextOps = stage5Page2TextOps + 1
		end
	end
end
H.eq(stage5Page2TextOps, 30, "Stage 5 dialogue ops using page-2 text cells")
H.eq(s5.std.objects, 4, "Stage 5 STD object count")
H.eq(s5.std.quadCount, 49, "Stage 5 STD quad count")
H.eq(#s5.std.instances, 145, "Stage 5 STD instances")
H.eq(#s5.std.script, 97, "Stage 5 STD script entries")
H.eq(s5.std.stageName, "紅い月に瀟洒な従者を", "Stage 5 stage name")
H.eq(s5.std.songNames[1], "メイドと血の懐中時計", "Stage 5 theme")
H.eq(s5.std.songNames[2], "月時計　～ ルナ・ダイアル", "Stage 5 boss theme")
H.eq(s5.audio.stage.source, "bgm/th06_10.wav", "Stage 5 stage BGM source")
H.eq(s5.audio.boss.source, "bgm/th06_11.wav", "Stage 5 boss BGM source")
H.check(s5.sheets.face_stage_a ~= nil and s5.sheets.face_stage_b ~= nil, "Stage 5 face09a/b sheets")
H.check(s5.anmFiles.enemies ~= nil and s5.anmFiles.enemies2 ~= nil, "Stage 5 enemy ANMs present")
H.check(s5.anmFiles.effects ~= nil and s5.anmFiles.effects.source == "eff05.anm", "Stage 5 uses eff05")
H.eq(s5.anmFiles.effects.width, 256, "eff05 width")
H.eq(s5.anmFiles.effects.height, 256, "eff05 height")
H.eq(countKeys(s5.anmFiles), 21, "Stage 5 merged ANM count")
H.eq(countKeys(s5.sheets), 21, "Stage 5 merged sheet count (15 shared + 6 own)")
H.eq(s5.timelineOpCounts["0"], 133, "Stage 5 normal timeline waves")
H.eq(s5.timelineOpCounts["2"], 96, "Stage 5 mirrored timeline waves")
H.eq(s5.timelineOpCounts["8"], 3, "Stage 5 dialogue cues")
H.eq(s5.timelineOpCounts["9"], 3, "Stage 5 dialogue waits")
H.check(s.spellcardNames ~= nil and #s.spellcardNames == 3, "three spellcard names extracted")
H.eq(s.spellcardNames[2].id, 1, "spellcard id 1")
H.check(s.spellcardNames[2].name:find("ナイトバード", 1, true) ~= nil, "spellcard 1 UTF-8 name")
H.check(#s.spellcardNames[2].bytes > 0, "spellcard raw Shift-JIS bytes stored for lookup")
H.eq(s.spellcardNames[2].cell, 47, "spellcard 1 text cell")

-- Stage 6 data (ECL/STD/msg6/stage-specific assets/BGM; three face sheets,
-- page-2 text cells, EX ids 4/6/7/8/9/10/11).
local s6 = data.stages[6]
H.check(s6 ~= nil, "stage 6 table")
H.eq(s6.ecl.subCount, 46, "Stage 6 ECL subroutines")
H.eq(s6.ecl.instructionCount, 1158, "Stage 6 ECL instruction count")
H.eq(s6.ecl.timelineCount, 139, "Stage 6 timeline entries")
H.eq(s6.ecl.distinctOpcodes, 75, "Stage 6 distinct opcodes")
H.eq(s6.dialogue.entries, 6, "Stage 6 dialogue entries")
H.eq(s6.dialogue.lineCount, 81, "Stage 6 dialogue lines")
H.eq(s6.dialogue.entryCount, 13, "Stage 6 raw msg scripts")
H.eq(countKeys(s6.dialogue.scripts), 13, "Stage 6 all msg scripts decoded")
H.check(s6.dialogue.lines[1]:find("そろそろ姿", 1, true) ~= nil, "Stage 6 first dialogue line decoded")
H.eq(countKeys(s6.spellcardNames), 11, "Stage 6 spellcard names")
H.eq(s6.spellcardNames[1].name, "奇術「エターナルミーク」", "Stage 6 spellcard 1 name")
H.eq(s6.spellcardNames[11].name, "「紅色の幻想郷」", "Stage 6 spellcard 11 name")
H.eq(s6.spellcardNames[1].id, 40, "Stage 6 first spellcard id")
H.eq(s6.spellcardNames[11].id, 50, "Stage 6 last spellcard id")
for i, entry in ipairs(s6.spellcardNames) do
	H.eq(s6.dialogue.textCells[entry.cell].page, 2, "Stage 6 spellcard " .. i .. " cell on text page 2")
end
local stage6Page2TextOps = 0
for _, instrs in pairs(s6.dialogue.scripts) do
	for _, ins in ipairs(instrs) do
		if ins.cell and s6.dialogue.textCells[ins.cell].page == 2 then
			stage6Page2TextOps = stage6Page2TextOps + 1
		end
	end
end
H.eq(stage6Page2TextOps, 343, "Stage 6 dialogue ops using page-2 text cells")
H.eq(s6.std.objects, 3, "Stage 6 STD object count")
H.eq(s6.std.quadCount, 18, "Stage 6 STD quad count")
H.eq(#s6.std.instances, 19, "Stage 6 STD instances")
H.eq(#s6.std.script, 15, "Stage 6 STD script entries")
H.eq(s6.std.stageName, "エリュシオンに血の雨", "Stage 6 stage name")
H.eq(s6.std.songNames[1], "ツェペシュの幼き末裔", "Stage 6 theme")
H.eq(s6.std.songNames[2], "亡き王女の為のセプテット", "Stage 6 boss theme")
H.eq(s6.audio.stage.source, "bgm/th06_12.wav", "Stage 6 stage BGM source")
H.eq(s6.audio.boss.source, "bgm/th06_13.wav", "Stage 6 boss BGM source")
H.check(s6.sheets.face_stage_a ~= nil and s6.sheets.face_stage_b ~= nil and s6.sheets.face_stage_c ~= nil, "Stage 6 face09b/face10a/face10b sheets")
H.check(s6.anmFiles.face_stage_a.source == "face09b.anm", "Stage 6 face_stage_a uses face09b")
H.check(s6.anmFiles.face_stage_b.source == "face10a.anm", "Stage 6 face_stage_b uses face10a")
H.check(s6.anmFiles.face_stage_c.source == "face10b.anm", "Stage 6 face_stage_c uses face10b")
H.check(s6.anmFiles.enemies ~= nil and s6.anmFiles.enemies2 ~= nil, "Stage 6 enemy ANMs present")
H.check(s6.anmFiles.effects ~= nil and s6.anmFiles.effects.source == "eff05.anm", "Stage 6 uses eff05")
H.eq(s6.anmFiles.effects.width, 256, "Stage 6 eff05 width")
H.eq(s6.anmFiles.effects.height, 256, "Stage 6 eff05 height")
H.eq(countKeys(s6.anmFiles), 22, "Stage 6 merged ANM count")
H.eq(countKeys(s6.sheets), 22, "Stage 6 merged sheet count (15 shared + 7 own)")
H.eq(s6.timelineOpCounts["0"], 67, "Stage 6 normal timeline waves")
H.eq(s6.timelineOpCounts["2"], 59, "Stage 6 mirrored timeline waves")
H.eq(s6.timelineOpCounts["8"], 3, "Stage 6 dialogue cues")
H.eq(s6.timelineOpCounts["9"], 5, "Stage 6 dialogue waits")
H.eq(s6.timelineOpCounts["10"], 3, "Stage 6 boss interrupts")
H.eq(s6.timelineOpCounts["12"], 2, "Stage 6 boss waits")
local stage6Tex = 0
for _, sheet in pairs(s6.sheets) do
	stage6Tex = stage6Tex + 1
end
H.eq(stage6Tex, 22, "Stage 6 sheet table complete")

-- Stage 7 / Extra data (ECL/STD/msg7/stage-specific assets/BGM; 3rd text page,
-- face12c/eff07 msg 0/10 reload assets, EX ids 13/14/15/16).
local s7 = data.stages[7]
H.check(s7 ~= nil, "stage 7 table")
H.eq(s7.ecl.subCount, 70, "Stage 7 ECL subroutines")
H.eq(s7.ecl.instructionCount, 2238, "Stage 7 ECL instruction count")
H.eq(s7.ecl.timelineCount, 351, "Stage 7 timeline entries")
H.eq(s7.ecl.distinctOpcodes, 91, "Stage 7 distinct opcodes")
H.eq(s7.dialogue.entries, 6, "Stage 7 dialogue entries")
H.eq(s7.dialogue.lineCount, 167, "Stage 7 dialogue lines")
H.eq(s7.dialogue.entryCount, 13, "Stage 7 raw msg scripts")
H.eq(countKeys(s7.dialogue.scripts), 13, "Stage 7 all msg scripts decoded")
H.check(s7.dialogue.lines[1]:find("今日はいつにもまして", 1, true) ~= nil, "Stage 7 first dialogue line decoded")
H.eq(countKeys(s7.spellcardNames), 13, "Stage 7 spellcard names")
H.eq(s7.spellcardNames[1].name, "月符「サイレントセレナ」", "Stage 7 spellcard 1 name")
H.eq(s7.spellcardNames[13].name, "ＱＥＤ「４９５年の波紋」", "Stage 7 spellcard 13 name")
H.eq(s7.spellcardNames[1].id, 51, "Stage 7 first spellcard id")
H.eq(s7.spellcardNames[13].id, 63, "Stage 7 last spellcard id")
H.eq(s7.spellcardNames[1].sprite, 0, "Stage 7 spellcard 1 sprite")
H.eq(s7.spellcardNames[13].sprite, 3, "Stage 7 spellcard 13 sprite")
for i, entry in ipairs(s7.spellcardNames) do
	H.eq(s7.dialogue.textCells[entry.cell].page, 3, "Stage 7 spellcard " .. i .. " cell on text page 3")
end
local stage7PageOps = {}
for _, instrs in pairs(s7.dialogue.scripts) do
	for _, ins in ipairs(instrs) do
		if ins.cell then
			local pg = s7.dialogue.textCells[ins.cell].page or 1
			stage7PageOps[pg] = (stage7PageOps[pg] or 0) + 1
		end
	end
end
H.eq(stage7PageOps[1] or 0, 1, "Stage 7 dialogue ops on page 1")
H.eq(stage7PageOps[2] or 0, 542, "Stage 7 dialogue ops on page 2")
H.eq(stage7PageOps[3] or 0, 20, "Stage 7 dialogue ops on page 3")
H.eq(s7.std.objects, 4, "Stage 7 STD object count")
H.eq(s7.std.quadCount, 49, "Stage 7 STD quad count")
H.eq(#s7.std.instances, 145, "Stage 7 STD instances")
H.eq(#s7.std.script, 97, "Stage 7 STD script entries")
H.eq(s7.std.stageName, "東方紅魔狂　～ Sister of Scarlet", "Stage 7 stage name")
H.eq(s7.std.songNames[1], "魔法少女達の百年祭", "Stage 7 theme")
H.eq(s7.std.songNames[2], "U.N.オーエンは彼女なのか？", "Stage 7 boss theme")
H.eq(s7.std.songPaths[1], "bgm/th06_14.mid", "Stage 7 theme path")
H.eq(s7.std.songPaths[2], "bgm/th06_15.mid", "Stage 7 boss theme path")
H.eq(s7.audio.stage.source, "bgm/th06_14.wav", "Stage 7 stage BGM source")
H.eq(s7.audio.boss.source, "bgm/th06_15.wav", "Stage 7 boss BGM source")
H.contains(s7.audio.stage.path, "stage7.ogg", "Stage 7 stage BGM path")
H.contains(s7.audio.boss.path, "boss7.ogg", "Stage 7 boss BGM path")
H.check(s7.sheets.face_stage_a ~= nil and s7.sheets.face_stage_b ~= nil
	and s7.sheets.face_stage_c ~= nil and s7.sheets.face_stage_alt_a ~= nil,
	"Stage 7 face08a/face12a/face12b plus face12c reload sheets")
H.check(s7.sheets.fx_cloud_alt ~= nil, "Stage 7 eff07 reload sheet present")
H.check(s7.anmFiles.face_stage_a.source == "face08a.anm", "Stage 7 face_stage_a uses face08a")
H.check(s7.anmFiles.face_stage_b.source == "face12a.anm", "Stage 7 face_stage_b uses face12a")
H.check(s7.anmFiles.face_stage_c.source == "face12b.anm", "Stage 7 face_stage_c uses face12b")
H.check(s7.anmFiles.face_stage_alt_a.source == "face12c.anm", "Stage 7 face_stage_alt_a uses face12c")
H.check(s7.anmFiles.face_stage_alt_a.sheet == "face_stage_alt_a", "Stage 7 alt face sheet mapping")
H.check(s7.anmFiles.enemies ~= nil and s7.anmFiles.enemies2 ~= nil and s7.anmFiles.bg_objects ~= nil,
	"Stage 7 enemy/bg ANMs present")
H.check(s7.anmFiles.effects ~= nil and s7.anmFiles.effects.source == "eff04.anm", "Stage 7 uses eff04")
H.eq(s7.anmFiles.effects.width, 512, "Stage 7 eff04 padded width")
H.eq(s7.anmFiles.effects.height, 512, "Stage 7 eff04 padded height")
H.check(s7.anmFiles.effects_alt ~= nil and s7.anmFiles.effects_alt.source == "eff07.anm", "Stage 7 eff07 reload ANM present")
H.eq(s7.anmFiles.effects_alt.width, 256, "Stage 7 eff07 width")
H.eq(s7.anmFiles.effects_alt.height, 256, "Stage 7 eff07 height")
H.eq(countKeys(s7.anmFiles), 24, "Stage 7 merged ANM count (15 shared + 9 own)")
H.eq(countKeys(s7.sheets), 24, "Stage 7 merged sheet count (15 shared + 9 own)")
H.eq(s7.timelineOpCounts["0"], 186, "Stage 7 normal timeline waves")
H.eq(s7.timelineOpCounts["2"], 123, "Stage 7 mirrored timeline waves")
H.eq(s7.timelineOpCounts["4"], 31, "Stage 7 random timeline waves")
H.eq(s7.timelineOpCounts["8"], 3, "Stage 7 dialogue cues")
H.eq(s7.timelineOpCounts["9"], 4, "Stage 7 dialogue waits")
H.eq(s7.timelineOpCounts["10"], 2, "Stage 7 boss interrupts")
H.eq(s7.timelineOpCounts["12"], 2, "Stage 7 boss waits")

-- ANM metadata and decoded runtime scripts.
H.check(s.anm.player.sprites >= 5, "player ANM has sprites")
H.check(s.anm.bullets.sprites >= 20, "bullet ANM has sprites")
H.check(s.anm.enemies.sprites >= 5, "enemy ANM has sprites")
H.check(s.anm.bg_objects.sprites >= 5, "background ANM has sprites")
local af = assert(s.anmFiles, "decoded ANM files table")
local function countKeys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end
H.eq(countKeys(af), 21, "twenty-one decoded ANM files (incl. 3 staff roll ANMs)")
local expectAnm = {
	player = { 28, 24, "player" }, player_marisa = { 27, 27, "player_marisa" },
	bullets = { 154, 28, "bullets" },
	bullet_fx = { 25, 21, "bullet_fx" }, enemies = { 24, 8, "enemies" },
	enemies2 = { 11, 9, "enemies2" }, bg_objects = { 28, 34, "bg_objects" },
	effects = { 1, 1, "fx_cloud" }, text = { 24, 24, "text" },
	face_chara_a = { 2, 4, "face_chara_a" }, face_chara_b = { 2, 0, "face_chara_b" },
	face_chara_c = { 2, 0, "face_chara_c" },
	face_chara_m_a = { 2, 4, "face_chara_m_a" }, face_chara_m_b = { 2, 0, "face_chara_m_b" },
	face_chara_m_c = { 2, 0, "face_chara_m_c" },
	face_stage_a = { 2, 0, "face_stage_a" },
	face_stage_b = { 2, 0, "face_stage_b" },
	front = { 24, 25, "front" },
	staff01 = { 7, 7, "staff01" }, staff02 = { 7, 2, "staff02" },
	staff03 = { 3, 0, "staff03" },
}
for key, e in pairs(expectAnm) do
	local file = assert(af[key], "missing ANM file " .. key)
	H.eq(countKeys(file.sprites), e[1], key .. " sprite count")
	H.eq(countKeys(file.scripts), e[2], key .. " script count")
	H.eq(file.sheet, e[3], key .. " sheet mapping")
	H.eq(file.width, 256, key .. " texture width")
	H.eq(file.height, 256, key .. " texture height")
	for sid, instrs in pairs(file.scripts) do
		H.check(#instrs > 0, key .. " script " .. sid .. " has instructions")
		for _, ins in ipairs(instrs) do
			if ins.o == 5 then
				H.check(ins.a[1] >= 1 and ins.a[1] <= #instrs, key .. " jump target in range")
			end
		end
	end
end
H.eq(af.player.scripts[0][1].o, 1, "player idle script sets sprite")
H.eq(af.player.scripts[0][1].a[1], 0, "player idle initial sprite 0")
H.eq(af.player.scripts[0][5].o, 5, "player idle script loops with jump")
H.eq(af.player.scripts[0][5].a[1], 1, "player idle jump points to first instruction")
H.eq(af.bullets.scripts[0][1].a[1], 14, "pellet bullet initial sprite 14")
H.eq(af.enemies2.sprites[136].x, 256, "boss sheet wrap sprites keep raw coordinates")
H.eq(af.effects.scripts[0][6].o, 28, "spellcard cloud script UV-scrolls vertically")
H.eq(s.anm.player.scripts, 24, "player summary script count")
H.eq(af.face_chara_a.scripts[0][1].o, 1, "face portrait script 0 sets a sprite")
H.eq(af.text.scripts[7][1].a[1], 7, "spellcard name script 7 uses text sprite 7")
-- Front ANM (0.8.4): 24 sprites / 25 scripts; scripts 23/24 select the two
-- 14x16 declaration name-bar sprites (21 bomb, 22 enemy spellcard) and halt
-- statically (op 15 = ANM_STATIC) so the engine draws them at pos/scaleX.
H.eq(countKeys(af.front.sprites), 24, "front ANM sprite count")
H.eq(countKeys(af.front.scripts), 25, "front ANM script count")
H.eq(af.front.scripts[23][1].o, 1, "front bomb bar script sets sprite")
H.eq(af.front.scripts[23][1].a[1], 21, "front bomb bar uses sprite 21")
H.eq(af.front.scripts[23][2].o, 15, "front bomb bar script ends static")
H.eq(af.front.scripts[24][1].o, 1, "front spellcard bar script sets sprite")
H.eq(af.front.scripts[24][1].a[1], 22, "front spellcard bar uses sprite 22")
H.eq(af.front.scripts[24][2].o, 15, "front spellcard bar script ends static")
H.eq(af.front.sprites[21].w, 14, "front bomb bar sprite width 14")
H.eq(af.front.sprites[21].h, 16, "front bomb bar sprite height 16")
H.eq(af.front.sprites[22].w, 14, "front spellcard bar sprite width 14")
H.eq(af.front.sprites[22].h, 16, "front spellcard bar sprite height 16")
H.eq(af.front.sprites[21].x, 81, "front bomb bar sprite atlas x")
H.eq(af.front.sprites[22].x, 97, "front spellcard bar sprite atlas x")
H.check(s.sheets.front ~= nil and s.sheets.front.width == 256 and s.sheets.front.height == 256,
	"front sheet registered (stage 1 shared)")
H.check(data.stages[7].sheets.front == s.sheets.front, "front sheet shared into stage 7")

-- Texture sheets: all registered files exist, 32-bit uncompressed TGAs.
local count = 0
for id, sheet in pairs(data.sheets) do
	count = count + 1
	local rel = sheet.path:match("tex\\([^\\]+)$")
	H.check(rel ~= nil, id .. " texture path ends in tex\\file")
	local f = assert(io.open(packDir .. "/tex/" .. rel, "rb"), "missing " .. rel)
	local hdr = f:read(18)
	f:close()
	H.eq(#hdr, 18, id .. " TGA header length")
	local imgType = hdr:byte(3)
	local w = hdr:byte(13) + hdr:byte(14) * 256
	local h = hdr:byte(15) + hdr:byte(16) * 256
	local bpp = hdr:byte(17)
	H.eq(imgType, 2, id .. " uncompressed true-colour TGA")
	H.eq(w, sheet.width, id .. " width matches metadata")
	H.eq(h, sheet.height, id .. " height matches metadata")
	local function isPow2(n)
		if n < 1 then return false end
		while n % 2 == 0 do n = n / 2 end
		return n == 1
	end
	H.check(isPow2(w) and isPow2(h), id .. " power-of-two TGA")
	if id == "text" then
		H.eq(w, 1024, "text atlas page 1 width")
		H.eq(h, 1024, "text atlas page 1 height")
	elseif id == "text2" then
		H.eq(w, 1024, "text atlas page 2 width")
		H.eq(h, 1024, "text atlas page 2 height")
	elseif id == "text3" then
		H.eq(w, 1024, "text atlas page 3 width")
		H.eq(h, 1024, "text atlas page 3 height")
	elseif id == "text4" then
		H.eq(w, 1024, "text atlas page 4 width")
		H.eq(h, 512, "text atlas page 4 height")
	else
		H.eq(w, 256, id .. " width")
		H.eq(h, 256, id .. " height")
	end
	H.eq(bpp, 32, id .. " 32-bit TGA")
	H.check(type(sheet.caption) == "string" and #sheet.caption > 0, id .. " caption")
end
H.eq(count, 21, "twenty-one RGBA sheets in Stage 1 (11 shared sprites + 4 text pages + 6 own/face)")

-- Music: stage and boss themes converted to Ogg Vorbis from the loose WAVs.
H.check(type(data.audio) == "table", "audio table present")
for _, id in ipairs({ "stage", "boss" }) do
	local track = assert(data.audio[id], "audio." .. id .. " entry")
	H.contains(track.path, "Interface\\AddOns\\FlightpathTouhou_Data\\snd\\", id .. " audio path prefix")
	H.check(track.bytes > 500000 and track.bytes < 5000000, id .. " OGG size plausible: " .. tostring(track.bytes))
	local rel = track.path:match("snd\\([^\\]+)$")
	local f = assert(io.open(packDir .. "/snd/" .. rel, "rb"), "missing snd/" .. tostring(rel))
	local magic = f:read(4)
	f:close()
	H.eq(magic, "OggS", id .. " track is Ogg Vorbis")
	H.eq(io.open(packDir .. "/snd/" .. rel, "rb"):seek("end"), track.bytes, id .. " OGG byte count matches")
end
H.eq(data.audio.stage.source, "bgm/th06_02.wav", "stage audio source")
H.eq(data.audio.boss.source, "bgm/th06_03.wav", "boss audio source")

-- Colour and alpha mask were combined: transparent pixels must exist in the
-- player sheet (the raw thtk PNGs have no alpha channel of their own).
local pfile = assert(io.open(packDir .. "/tex/player.tga", "rb"))
local pdata = pfile:read("*a")
pfile:close()
H.eq(#pdata, 18 + 256 * 256 * 4 + 26, "player TGA is raw 32-bit RGBA with TGA 2.0 footer")
local transparent, opaque = 0, 0
for i = 0, 256 * 256 - 1 do
	-- Lua strings are 1-based: pixel i's BGRA bytes start at 19 + i*4.
	local alpha = pdata:byte(19 + i * 4 + 3)
	if alpha == 0 then transparent = transparent + 1 elseif alpha == 255 then opaque = opaque + 1 end
end
H.check(transparent > 20000, "player sheet has transparent background pixels, got " .. transparent)
H.check(opaque > 5000, "player sheet has opaque sprite pixels, got " .. opaque)

-- SFX: 32 sound slots share 26 OGG files converted from the IN archive.
H.check(type(data.audio.sfx) == "table", "audio.sfx slot table present")
H.eq(countKeys(data.audio.sfx), 32, "32 SoundIdx slots")
H.eq(countKeys(data.audio.sfxFiles), 26, "26 unique SFX files")
H.contains(data.audio.sfx[0].path, "Interface\\AddOns\\FlightpathTouhou_Data\\snd\\sfx\\", "SFX path prefix")
H.contains(data.audio.sfx[0].path, "plst00.ogg", "shoot sound maps to plst00")
H.eq(data.audio.sfx[0].volume, -1500, "shoot sound source volume")
H.contains(data.audio.sfx[14].path, "cat00.ogg", "bomb/spellcard cue maps to cat00")
H.contains(data.audio.sfx[30].path, "graze.ogg", "graze cue maps to graze")
H.contains(data.audio.sfx[31].path, "powerup.ogg", "powerup cue maps to powerup")
H.contains(data.audio.sfxFiles.graze.source, "wav/graze.wav", "SFX source provenance")
for name, info in pairs(data.audio.sfxFiles) do
	local rel = info.path:match("snd\\sfx\\([^\\]+)$")
	H.check(rel ~= nil, "sfx path ends in snd\\sfx\\file for " .. name)
	local f = assert(io.open(packDir .. "/snd/sfx/" .. rel, "rb"), "missing snd/sfx/" .. rel)
	local magic = f:read(4)
	local size = f:seek("end")
	f:close()
	H.eq(magic, "OggS", name .. " SFX is Ogg Vorbis")
	H.eq(size, info.bytes, name .. " SFX byte count matches")
	H.check(info.bytes > 500 and info.bytes < 200000, name .. " SFX size plausible")
end

-- The manifest agrees with the pack's headline numbers.
local mf = assert(io.open(packDir .. "/manifest.json", "rb"))
local manifest = mf:read("*a")
mf:close()
H.contains(manifest, '"subCount": 24', "manifest sub count")
H.contains(manifest, '"instructionCount": 644', "manifest instruction count")
H.contains(manifest, '"timelineCount": 231', "manifest timeline count")
H.contains(manifest, '"packVersion": "0.8.7"', "manifest pack version")
H.contains(manifest, '"textCells": 797', "manifest text cell count")
H.contains(manifest, '"bombNames": 4', "manifest bomb name count")
H.contains(manifest, '"spellcardNames": 3', "manifest stage1 spellcard name count")
H.contains(manifest, '"spellcardNames": 4', "manifest stage2 spellcard name count")
H.contains(manifest, '"subCount": 33', "manifest stage2 sub count")
H.contains(manifest, '"subCount": 35', "manifest stage3 sub count")
H.contains(manifest, '"subCount": 61', "manifest stage4 sub count")
H.contains(manifest, '"subCount": 52', "manifest stage5 sub count")
H.contains(manifest, '"dialogueLines": 84', "manifest stage5 dialogue lines")
H.contains(manifest, '"subCount": 46', "manifest stage6 sub count")
H.contains(manifest, '"instructionCount": 1158', "manifest stage6 instruction count")
H.contains(manifest, '"timelineCount": 139', "manifest stage6 timeline count")
H.contains(manifest, '"dialogueLines": 81', "manifest stage6 dialogue lines")
H.contains(manifest, '"subCount": 70', "manifest stage7 sub count")
H.contains(manifest, '"instructionCount": 2238', "manifest stage7 instruction count")
H.contains(manifest, '"timelineCount": 351', "manifest stage7 timeline count")
H.contains(manifest, '"dialogueLines": 167', "manifest stage7 dialogue lines")
H.contains(manifest, '"spellcardNames": 13', "manifest stage7 spellcard name count")
H.contains(manifest, '"text2.tga"', "manifest lists the second text atlas page")
H.contains(manifest, '"text3.tga"', "manifest lists the third text atlas page")
H.contains(manifest, '"text4.tga"', "manifest lists the fourth text atlas page")
H.contains(manifest, 'snd/sfx/graze.ogg', "manifest lists SFX files")
H.contains(manifest, "9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245", "manifest exe hash")

H.finish("stage1_data")
