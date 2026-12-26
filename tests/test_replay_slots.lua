-- 0.43.0 optional extra slice: replay naming / slot editor (plain-data slot
-- name metadata, rename/delete API, Replays panel edit box + buttons, and
-- /fpttouhou replay rename|name|slot|delete commands) without changing the
-- simulation/oracle core or the data pack.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: replay_slots (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00001 })
local M, T, Play, Replay = env.M, env.T, env.T.Play, env.T.Replay
H.eq(T.VERSION, "0.43.0", "addon version")
H.check(Replay ~= nil, "replay module loaded")
H.check(type(Replay.NormalizeName) == "function", "Replay.NormalizeName exists")
H.check(type(Replay.Rename) == "function", "Replay.Rename exists")
H.check(type(Replay.Remove) == "function", "Replay.Remove exists")
H.eq(Replay.MAX_NAME, 24, "replay slot name cap")

-- ---------------------------------------------------------- name normalization
do
	H.eq(Replay.NormalizeName("  My Run  "), "My Run", "trim whitespace")
	H.eq(Replay.NormalizeName("A\tB\nC"), "A B C", "control chars to spaces + collapse")
	H.eq(Replay.NormalizeName("   "), "", "whitespace-only name is empty")
	H.eq(Replay.NormalizeName(nil), "", "nil name is empty")
	H.eq(Replay.NormalizeName(123), "", "numeric name is empty")
	H.eq(Replay.NormalizeName({}), "", "table name is empty")
	local long = string.rep("x", 30)
	local trimmed = Replay.NormalizeName(long)
	H.eq(#trimmed, Replay.MAX_NAME, "long name truncated to MAX_NAME")
	H.eq(trimmed, string.rep("x", Replay.MAX_NAME), "long name content kept")
	local spaced = Replay.NormalizeName("abcdefghijklmnopqrstuvwxy zzz")
	H.eq(#spaced <= Replay.MAX_NAME, true, "spaced truncation bounded")
	H.eq(spaced, "abcdefghijklmnopqrstuvwx", "truncation trims trailing space")
	H.eq(Replay.NormalizeName("Reimu " .. string.rep("!", 40)), "Reimu " .. string.rep("!", 18), "prefix kept at cap")
end

-- ---------------------------------------------------------- validation + metadata
do
	local function stageExists(id) return id >= 1 and id <= 7 end
	local base = {
		version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
		seed = 4660, practice = false, ticks = 10,
		runs = { { t = 0, m = 0 }, { t = 5, m = 32 } },
		advances = {}, score = 5000, reason = "clear", savedAt = 100,
		name = "  Boss Run  ",
	}
	local ok = Replay.Validate(base, stageExists)
	H.check(ok ~= nil, "named replay validates")
	H.eq(ok.name, "Boss Run", "validated name normalized")
	H.contains(Replay.Describe(ok), "[Boss Run] Stage 1 - Normal - ReimuA", "describe prefixes slot name")
	H.assertSerializable(ok, "named replay plain")

	local old = T.CopyPlain(base)
	old.name = nil
	local oldOk = Replay.Validate(old, stageExists)
	H.check(oldOk ~= nil, "old record without name still validates")
	H.eq(oldOk.name, "", "missing name becomes empty string")
	H.eq(Replay.Describe(oldOk), "Stage 1 - Normal - ReimuA - seed 4660 - 10 ticks - Clear - score 5,000",
		"unnamed describe unchanged")

	local badName = T.CopyPlain(base)
	badName.name = { evil = true }
	local badOk = Replay.Validate(badName, stageExists)
	H.check(badOk ~= nil, "non-string name record stays playable")
	H.eq(badOk.name, "", "non-string name sanitized to empty")
	local numName = T.CopyPlain(base)
	numName.name = 42
	H.eq(Replay.Validate(numName, stageExists).name, "", "numeric name sanitized to empty")
	local longName = T.CopyPlain(base)
	longName.name = string.rep("n", 80)
	H.eq(#Replay.Validate(longName, stageExists).name, Replay.MAX_NAME, "overlong name truncated")
	local extra = T.CopyPlain(base)
	extra.note = "drop me"
	extra.name = "Keep"
	local ex = Replay.Validate(extra, stageExists)
	H.eq(ex.note, nil, "unknown fields still dropped")
	H.eq(ex.name, "Keep", "name kept with unknown field dropped")

	-- Recorder/Finish carry optional names through.
	local rec = Replay.NewRecorder({ stage = 1, difficulty = 1, seed = 1, name = "  Rec Name " })
	Replay.RecordInput(rec, 0, 0)
	Replay.RecordInput(rec, 1, 32)
	H.eq(rec.name, "Rec Name", "recorder normalizes name")
	local fin = Replay.Finish(rec, 4, { score = 10, reason = "closed" })
	H.check(fin ~= nil, "named recorder finishes")
	H.eq(fin.name, "Rec Name", "finish preserves recorder name")
	local rec2 = Replay.NewRecorder({ stage = 1, difficulty = 1, seed = 1, name = "Old" })
	Replay.RecordInput(rec2, 0, 0)
	local fin2 = Replay.Finish(rec2, 2, { score = 0, reason = "stopped", name = "  Meta Name " })
	H.eq(fin2.name, "Meta Name", "finish meta.name overrides")
end

-- ---------------------------------------------------------- scratch DB rename/remove/ensure
do
	local scratch = { play = { replays = { version = 1, records = {} } } }
	local function mk(i, name)
		local r = {
			version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
			seed = i, ticks = 3, runs = { { t = 0, m = 0 } },
			score = i * 100, reason = "clear", savedAt = 1000 + i,
		}
		if name ~= nil then r.name = name end
		return r
	end
	Replay.Add(scratch, mk(1, "First"), function() return true end)
	Replay.Add(scratch, mk(2), function() return true end)
	Replay.Add(scratch, mk(3, "  Third  "), function() return true end)
	H.eq(Replay.Get(scratch, 1).seed, 3, "newest is index 1")
	H.eq(Replay.Get(scratch, 1).name, "Third", "added name normalized")
	H.eq(Replay.Get(scratch, 2).name, "", "missing name stored empty")
	H.eq(Replay.Get(scratch, 3).name, "First", "oldest name kept")

	local renamed = Replay.Rename(scratch, 1, "  Renamed Slot  ")
	H.check(renamed ~= nil, "Rename returns record")
	H.eq(renamed.name, "Renamed Slot", "Rename normalizes")
	H.eq(Replay.Get(scratch, 1).name, "Renamed Slot", "Rename persists")
	H.contains(Replay.Describe(Replay.Get(scratch, 1)), "[Renamed Slot]", "describe shows renamed slot")
	local midRenamed = Replay.Rename(scratch, 2, "")
	H.eq(midRenamed.name, "", "empty rename clears name")
	H.eq(Replay.Rename(scratch, 0, "x"), nil, "Rename index 0 rejected")
	H.eq(Replay.Rename(scratch, 99, "x"), nil, "Rename out-of-range rejected")
	H.assertSerializable(scratch, "scratch after rename plain")

	local removed = Replay.Remove(scratch, 2)
	H.check(removed ~= nil, "Remove returns removed record")
	H.eq(#Replay.List(scratch), 2, "Remove shrinks list")
	H.eq(Replay.Get(scratch, 1).seed, 3, "newest kept after middle remove")
	H.eq(Replay.Get(scratch, 1).name, "Renamed Slot", "newest name kept after middle remove")
	H.eq(Replay.Get(scratch, 2).seed, 1, "oldest becomes index 2")
	H.eq(Replay.Get(scratch, 2).name, "First", "oldest name kept after middle remove")
	H.eq(Replay.Remove(scratch, 5), nil, "Remove out-of-range rejected")
	H.eq(Replay.Remove(scratch, 0), nil, "Remove index 0 rejected")

	-- Ensure/sanitization keeps named records, cleans corrupt names, keeps old ones.
	local raw = { play = { replays = { version = 1, records = {
		mk(1, "  Good One  "),
		mk(2, { bad = true }),
		mk(3),
		mk(4, string.rep("z", 40)),
	} } } }
	local st = Replay.Ensure(raw)
	H.eq(#st.records, 4, "all name variants kept as playable records")
	H.eq(st.records[1].name, "Good One", "Ensure normalizes names")
	H.eq(st.records[2].name, "", "Ensure sanitizes corrupt name")
	H.eq(st.records[3].name, "", "Ensure adds empty name to old record")
	H.eq(#st.records[4].name, Replay.MAX_NAME, "Ensure caps overlong names")
	H.assertSerializable(raw, "ensure named replays plain")
end

-- ---------------------------------------------------------- panel + commands
do
	local db = rawget(_G, "FlightpathTouhouDB")
	H.check(Play.Open(), "open play window")
	local rb = Play._GetReplayButtons()
	H.check(rb.nameInput ~= nil and rb.rename ~= nil and rb.delete ~= nil, "replay slot widgets exist")
	H.eq(rb.nameInput.maxLetters, Replay.MAX_NAME, "name edit box max letters set")
	env.command("/fpttouhou replay clear")
	H.eq(#Replay.List(db), 0, "cleared before recording")

	-- Live run -> close commits an unnamed record.
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", "live run started")
	for _ = 1, 4 do env.step(1 / 60) end
	Play._GetButtons().closeFooter:Click()
	H.eq(Play._GetPhase(), "hidden", "live run closed")
	H.eq(#Replay.List(db), 1, "one replay committed")

	-- Panel: edit box blank for unnamed slot, rename via button.
	H.check(Play.OpenReplays(), "open replay panel")
	rb = Play._GetReplayButtons()
	H.eq(rb.nameInput:GetText(), "", "unnamed slot shows empty edit box")
	H.contains(rb.desc:GetText(), "(unnamed)", "panel labels unnamed slot")
	H.check(rb.rename.enabled and rb.delete.enabled, "rename/delete enabled with record")
	rb.nameInput:SetText("  My Best Run  ")
	rb.rename:Click()
	H.eq(Replay.Get(db, 1).name, "My Best Run", "panel Rename updates record")
	H.eq(rb.nameInput:GetText(), "My Best Run", "panel refreshes edit box with normalized name")
	H.contains(rb.desc:GetText(), "My Best Run", "panel description shows slot name")
	H.contains(rb.desc:GetText(), "[My Best Run]", "panel description shows tagged record")
	H.check(H.findMessage(env, "Replay 1 renamed to [My Best Run].") ~= nil, "panel rename message")
	H.assertSerializable(db, "DB after panel rename plain")

	-- Overlong panel rename truncates and trims.
	rb.nameInput:SetText(string.rep("q", 30))
	rb.rename:Click()
	H.eq(#Replay.Get(db, 1).name, Replay.MAX_NAME, "panel rename respects cap")
	H.eq(rb.nameInput:GetText(), string.rep("q", Replay.MAX_NAME), "panel shows capped name")
	-- Blank input clears the custom name.
	rb.nameInput:SetText("   ")
	rb.rename:Click()
	H.eq(Replay.Get(db, 1).name, "", "blank panel rename clears name")
	H.contains(rb.desc:GetText(), "(unnamed)", "panel returns to unnamed label")

	-- Commands: rename/name/slot, info, list, delete.
	env.command("/fpttouhou replay rename 1 Command Name")
	H.eq(Replay.Get(db, 1).name, "Command Name", "rename command updates record")
	H.check(H.findMessage(env, "Replay 1 renamed to [Command Name].") ~= nil, "rename command message")
	H.check(Play.IsReplaysOpen(), "panel stays open after rename command")
	H.contains(rb.desc:GetText(), "Command Name", "open panel refreshed after command rename")
	env.command("/fpttouhou replay info 1")
	H.check(H.findMessage(env, "Slot name: Command Name") ~= nil, "info shows slot name")
	env.command("/fpttouhou replay list")
	H.check(H.findMessage(env, "[Command Name] Stage 1") ~= nil, "list shows tagged slot name")
	env.command("/fpttouhou replay slot 1 Slot Alias")
	H.eq(Replay.Get(db, 1).name, "Slot Alias", "slot alias renames")
	env.command("/fpttouhou replay name 1")
	H.eq(Replay.Get(db, 1).name, "", "rename with no name clears")
	H.check(H.findMessage(env, "Replay 1 slot name cleared.") ~= nil, "clear name message")
	env.command("/fpttouhou replay rename 9 Missing")
	H.check(H.findMessage(env, "No replay #9.") ~= nil, "rename missing index message")
	env.command("/fpttouhou replay delete 9")
	H.check(H.findMessage(env, "No replay #9.") ~= nil, "delete missing index message")

	-- Seed additional named records to test slot selection/delete/order.
	local liveSeed = Replay.Get(db, 1).seed
	local function stageExists(id) return id >= 1 and id <= 7 end
	local function addRec(seed, name)
		return Replay.Add(db, {
			version = 1, stage = 1, difficulty = 1, character = 0, shot = 0,
			seed = seed, ticks = 5, runs = { { t = 0, m = 0 } },
			score = seed * 10, reason = "clear", savedAt = 1000 + seed,
			name = name,
		}, stageExists)
	end
	H.check(addRec(51, "Middle Run") ~= nil, "add named middle record")
	H.check(addRec(52, "Newest Run") ~= nil, "add named newest record")
	Play.RefreshReplays()
	H.eq(#Replay.List(db), 3, "three slots present")
	-- Reopen panel so index starts at newest.
	Play.CloseReplays()
	H.check(Play.OpenReplays(), "reopen panel with 3 slots")
	rb = Play._GetReplayButtons()
	H.eq(rb.count:GetText(), "Replay 1 of 3", "panel starts at newest of 3")
	H.eq(rb.nameInput:GetText(), "Newest Run", "newest slot name in edit box")
	H.check(rb.prev.enabled and rb.next.enabled, "cycling enabled with 3 slots")
	rb.next:Click()
	H.eq(rb.count:GetText(), "Replay 2 of 3", "next selects middle slot")
	H.eq(rb.nameInput:GetText(), "Middle Run", "middle slot name in edit box")
	H.contains(rb.desc:GetText(), "[Middle Run]", "middle slot described")
	rb.prev:Click()
	H.eq(rb.count:GetText(), "Replay 1 of 3", "prev returns to newest")
	rb.next:Click()
	rb.next:Click()
	H.eq(rb.count:GetText(), "Replay 3 of 3", "cycles to oldest slot")
	H.eq(rb.nameInput:GetText(), "", "oldest unnamed slot blank edit box")
	rb.prev:Click()
	rb.prev:Click()
	H.eq(rb.count:GetText(), "Replay 1 of 3", "wraps back to newest")
	rb.next:Click() -- middle slot
	rb.delete:Click()
	H.eq(#Replay.List(db), 2, "Delete Slot removes selected record")
	H.eq(Replay.Get(db, 1).name, "Newest Run", "newest survives middle delete")
	H.eq(Replay.Get(db, 2).seed, liveSeed, "oldest slot survives middle delete")
	H.eq(Replay.Get(db, 2).name, "", "oldest slot name survives")
	H.check(H.findMessage(env, "Replay 2 deleted.") ~= nil, "panel delete message")
	H.eq(rb.count:GetText(), "Replay 1 of 2", "panel index adjusted after delete")
	H.assertSerializable(db, "DB after slot delete plain")

	-- Command delete newest slot keeps remaining slot and its name.
	env.command("/fpttouhou replay delete 1")
	H.eq(#Replay.List(db), 1, "delete command removes newest slot")
	H.eq(Replay.Get(db, 1).seed, liveSeed, "remaining slot is the former oldest")
	H.check(H.findMessage(env, "Replay 1 deleted") ~= nil, "delete command message")
	H.eq(rb.count:GetText(), "Replay 1 of 1", "panel reflects command delete")

	-- Playback still works for a named record and describes the name in result/card.
	H.check(Replay.Rename(db, 1, "Named Clear") ~= nil, "rename remaining record")
	Play.CloseReplays()
	H.check(Play.StartReplay(Replay.Get(db, 1)), "play named replay")
	H.check(Play.IsReplay(), "named replay playing")
	H.eq(Play._GetPhase(), "playing", "named replay phase playing")
	Play.StopReplay()
	H.eq(Play._GetPhase(), "menu", "named replay stopped")
	H.contains(Play._GetOverlayDesc(), "[Named Clear]", "replay finished card shows slot name")

	-- Delete the last slot through the panel to reach the empty state.
	H.check(Play.OpenReplays(), "reopen panel for last delete")
	rb = Play._GetReplayButtons()
	rb.delete:Click()
	H.eq(#Replay.List(db), 0, "last slot deleted")
	H.eq(rb.desc:GetText(), "No replays recorded yet.\nFinish or close a stage run to record one.",
		"empty panel text restored")
	H.eq(rb.count:GetText(), "0 replays", "empty panel count")
	H.eq(rb.nameInput:GetText(), "", "empty panel edit box cleared")
	H.check(not rb.rename.enabled, "rename disabled when empty")
	H.check(not rb.delete.enabled, "delete disabled when empty")
	H.check(not rb.play.enabled, "play disabled when empty")
	H.check(not rb.clear.enabled, "clear disabled when empty")
	Play.CloseReplays()

	env.command("/fpttouhou help")
	local foundHelp = false
	for _, msg in ipairs(M.messages) do
		if type(msg) == "string" and msg:find("rename N", 1, true) and msg:find("delete N", 1, true) then
			foundHelp = true
		end
	end
	H.check(foundHelp, "help mentions replay rename/delete")
	env.command("/fpttouhou replay bogus")
	H.check(H.findMessage(env, "usage: /fpttouhou replay") ~= nil, "usage lists slot commands")
	H.assertSerializable(db, "DB serializable at end")
end

M.messages = {}
H.finish("replay_slots")
