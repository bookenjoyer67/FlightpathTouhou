-- Manual save-slot selection: multiple named run-save slots stored under
-- FlightpathTouhouDB.play.saveSlots with the active slot snapshot at
-- play.save, create/select/rename/clear/delete API, save-slots panel,
-- commands and per-slot run saves.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: save_slots (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
local Save = T.Save
H.eq(T.VERSION, "0.100.0", "addon version")
H.check(Save ~= nil, "save module loaded")
H.eq(Save.VERSION, 2, "save schema stays version 2")
H.eq(Save.SLOTS_VERSION, 1, "slot schema version 1")
H.eq(Save.MAX_SLOTS, 8, "slot cap 8")
H.eq(Save.MAX_NAME, 24, "slot name cap 24")
for _, fn in ipairs({ "EnsureSlots", "ListSlots", "GetSlot", "ActiveSlot", "CreateSlot",
	"SelectSlot", "RenameSlot", "ClearSlot", "DeleteSlot", "NormalizeSlotName" }) do
	H.check(type(Save[fn]) == "function", "Save." .. fn .. " exists")
end

local function stageExists(id) return id >= 1 and id <= 7 end
local pack = T.Stage1.LoadPack()
local Sim, Combat = T.StageSim, T.Combat
local function makeSave(seed, score, stage, tick)
	stage = stage or 1
	tick = tick or 10
	local sd = pack.stages[stage]
	local s = Sim.New(sd.ecl, {
		difficulty = 1, seed = seed, stageId = stage, dialogue = sd.dialogue,
		playerPower = 64, character = 0, shotType = 0,
	})
	Combat.Attach(s, { lives = 3, bombs = 2, character = 0, shotType = 0, score = score, power = 64 })
	s.tick = tick
	s.score = score
	s.guiScore = score
	s.power = 64
	s.playerPower = 64
	s.player.lives = 3
	s.player.bombs = 2
	local out = Save.Capture(s, {
		stage = stage, difficulty = 1, character = 0, shot = 0, seed = seed,
		reason = "pause", savedAt = 1000 + seed,
	})
	assert(out ~= nil, "makeSave captured a valid v2 save")
	return out
end

-- ---------------------------------------------------------- name normalization
do
	H.eq(Save.NormalizeSlotName("  Boss Run  "), "Boss Run", "trim slot name")
	H.eq(Save.NormalizeSlotName("A\tB\nC"), "A B C", "control chars -> spaces + collapse")
	H.eq(Save.NormalizeSlotName("   "), "", "blank name empty")
	H.eq(Save.NormalizeSlotName(nil), "", "nil name empty")
	H.eq(Save.NormalizeSlotName(123), "", "numeric name empty")
	local long = Save.NormalizeSlotName(string.rep("x", 40))
	H.eq(#long, Save.MAX_NAME, "long slot name capped")
	H.eq(Save.NormalizeSlotName("Reimu " .. string.rep("!", 40)), "Reimu " .. string.rep("!", 18),
		"prefix kept at slot name cap")
end

-- ---------------------------------------------------------- slot API
do
	-- A bare play.save without slot metadata is not migrated; slots reset clean.
	local bare = { play = { save = makeSave(1, 111) } }
	Save.EnsureSlots(bare, stageExists)
	H.eq(bare.play.save, nil, "bare play.save without slot metadata dropped")
	H.eq(#bare.play.saveSlots.slots, 1, "one fresh slot after reset")

	local scratch = { play = { saveSlots = {
		version = 1, active = 1, nextId = 2, slots = { { id = 1, name = "Slot 1" } },
	}, save = makeSave(1, 111) } }
	local meta = Save.EnsureSlots(scratch, stageExists)
	H.check(meta ~= nil, "EnsureSlots returns meta")
	H.eq(scratch.play.save.score, 111, "current play.save preserved")
	H.eq(scratch.play.saveSlots.version, 1, "saveSlots version 1")
	H.eq(scratch.play.saveSlots.active, 1, "active slot 1")
	H.eq(#scratch.play.saveSlots.slots, 1, "one slot after ensure")
	H.eq(scratch.play.saveSlots.slots[1].name, "Slot 1", "default slot name")
	H.eq(scratch.play.saveSlots.slots[1].save, nil, "active snapshot not duplicated in slot")
	H.assertSerializable(scratch, "ensured slots plain")

	local list = Save.ListSlots(scratch, stageExists)
	H.eq(#list, 1, "ListSlots length 1")
	H.eq(list[1].active, true, "slot 1 active")
	H.eq(list[1].hasSave, true, "slot 1 has save")
	H.eq(list[1].save.score, 111, "slot 1 active save score")
	local sum = Save.SlotSummary(scratch)
	H.eq(sum.name, "Slot 1", "SlotSummary name")
	H.eq(sum.count, 1, "SlotSummary count")
	H.eq(sum.activeIndex, 1, "SlotSummary active index")

	-- Fresh DB with no save gets one empty active slot.
	local empty = { play = {} }
	Save.EnsureSlots(empty, stageExists)
	H.eq(#Save.ListSlots(empty, stageExists), 1, "empty DB gets default slot")
	H.eq(Save.ListSlots(empty, stageExists)[1].hasSave, false, "default slot empty")
	H.eq(empty.play.save, nil, "empty DB no play.save")

	-- CreateSlot switches active to a new empty slot and stashes old active save.
	local info, err = Save.CreateSlot(scratch, "  Boss Run  ", stageExists)
	H.check(info ~= nil, "CreateSlot returns info")
	H.eq(info.index, 2, "new slot index 2")
	H.eq(info.name, "Boss Run", "new slot name normalized")
	H.eq(info.active, true, "new slot active")
	H.eq(info.hasSave, false, "new slot empty")
	H.eq(scratch.play.save, nil, "new active slot play.save empty")
	H.eq(scratch.play.saveSlots.active, 2, "active id updated")
	H.eq(scratch.play.saveSlots.slots[1].save.score, 111, "old active save stashed in slot 1")
	H.assertSerializable(scratch, "after CreateSlot plain")
	list = Save.ListSlots(scratch, stageExists)
	H.eq(list[1].active, false, "slot 1 inactive")
	H.eq(list[1].save.score, 111, "slot 1 keeps old save")
	H.eq(list[2].active, true, "slot 2 active")
	H.eq(list[2].hasSave, false, "slot 2 empty")

	-- Write a save into new active slot, then switch back/forth.
	Save.Write(scratch, makeSave(2, 222, 2))
	H.eq(scratch.play.save.score, 222, "Write writes active slot")
	local sel, changed = Save.SelectSlot(scratch, 1, stageExists)
	H.check(sel ~= nil and changed == true, "SelectSlot slot 1 changed")
	H.eq(sel.active, true, "slot 1 active after select")
	H.eq(scratch.play.save.score, 111, "slot 1 save loaded into play.save")
	H.eq(scratch.play.saveSlots.slots[2].save.score, 222, "slot 2 save stashed")
	H.eq(scratch.play.saveSlots.slots[1].save, nil, "active slot entry holds no duplicate")
	local same, sameChanged = Save.SelectSlot(scratch, 1, stageExists)
	H.check(same ~= nil and sameChanged == false, "SelectSlot same slot reports unchanged")
	H.eq(scratch.play.save.score, 111, "same select keeps active save")
	Save.SelectSlot(scratch, 2, stageExists)
	H.eq(scratch.play.save.score, 222, "slot 2 save restored")
	H.eq(scratch.play.saveSlots.slots[1].save.score, 111, "slot 1 saved again")
	H.eq(Save.SelectSlot(scratch, 9, stageExists), nil, "SelectSlot out of range nil")
	H.eq(Save.SelectSlot(scratch, 0, stageExists), nil, "SelectSlot zero nil")
	H.eq(Save.SelectSlot(scratch, "x", stageExists), nil, "SelectSlot non-number nil")

	-- RenameSlot normalization/default/invalid.
	local ren = Save.RenameSlot(scratch, 1, "  My Main Run  ", stageExists)
	H.eq(ren.name, "My Main Run", "RenameSlot normalizes")
	H.eq(scratch.play.saveSlots.slots[1].name, "My Main Run", "RenameSlot persists")
	ren = Save.RenameSlot(scratch, 1, "   ", stageExists)
	H.eq(ren.name, "Slot 1", "blank rename resets to default slot name")
	ren = Save.RenameSlot(scratch, 1, string.rep("y", 40), stageExists)
	H.eq(#ren.name, Save.MAX_NAME, "RenameSlot caps length")
	H.eq(Save.RenameSlot(scratch, 5, "x", stageExists), nil, "RenameSlot out of range nil")
	H.assertSerializable(scratch, "after rename plain")

	-- SlotSummary reflects active name/index.
	ren = Save.RenameSlot(scratch, 2, "Active Two", stageExists)
	H.eq(Save.SlotSummary(scratch).name, "Active Two", "summary active slot name")
	H.eq(Save.SlotSummary(scratch).activeIndex, 2, "summary active slot index")
	H.eq(Save.SlotSummary(scratch).count, 2, "summary count")

	-- ClearSlot inactive then active.
	H.eq(Save.ClearSlot(scratch, 1, stageExists), true, "ClearSlot inactive true")
	H.eq(scratch.play.save.score, 222, "clearing inactive keeps active save")
	H.eq(scratch.play.saveSlots.slots[1].save, nil, "inactive slot cleared")
	Save.ClearSlot(scratch, 2, stageExists)
	H.eq(scratch.play.save, nil, "clearing active removes play.save")
	H.eq(#Save.ListSlots(scratch, stageExists), 2, "clear keeps slot names/entries")
	H.eq(Save.ClearSlot(scratch, 9, stageExists), nil, "ClearSlot out of range nil")

	-- DeleteSlot refuses the last slot.
	local single = { play = {} }
	local removed, derr = Save.DeleteSlot(single, 1, stageExists)
	H.eq(removed, nil, "deleting last slot refused")
	H.check(type(derr) == "string" and derr:find("last", 1, true), "last-slot error message")

	-- Delete inactive preserves active save; delete active promotes neighbor.
	local dbs = { play = {
		saveSlots = { version = 1, active = 1, nextId = 2, slots = { { id = 1, name = "Slot 1" } } },
		save = makeSave(10, 101),
	} }
	Save.EnsureSlots(dbs, stageExists)
	Save.CreateSlot(dbs, "Second", stageExists)
	Save.Write(dbs, makeSave(20, 202, 2))
	Save.CreateSlot(dbs, "Third", stageExists)
	Save.Write(dbs, makeSave(30, 303, 3))
	H.eq(#Save.ListSlots(dbs, stageExists), 3, "three slots")
	removed = Save.DeleteSlot(dbs, 2, stageExists)
	H.check(removed ~= nil and removed.name == "Second", "delete inactive returns removed slot")
	H.eq(#Save.ListSlots(dbs, stageExists), 2, "two slots after inactive delete")
	H.eq(dbs.play.save.score, 303, "active save untouched by inactive delete")
	H.eq(Save.ListSlots(dbs, stageExists)[1].save.score, 101, "slot 1 save kept")
	-- Delete active (slot 3 is index 2 after removal); promotes previous slot.
	removed = Save.DeleteSlot(dbs, 2, stageExists)
	H.check(removed ~= nil and removed.active == true and removed.name == "Third", "delete active returns removed active slot")
	H.eq(#Save.ListSlots(dbs, stageExists), 1, "one slot remains")
	H.eq(dbs.play.save.score, 101, "promoted slot 1 save loaded")
	H.eq(dbs.play.saveSlots.active, 1, "slot 1 active after promote")
	H.assertSerializable(dbs, "after delete plain")

	-- Create default names, cap, and max slots refusal.
	local capDb = { play = {} }
	Save.EnsureSlots(capDb, stageExists)
	for i = 2, Save.MAX_SLOTS do
		local s = Save.CreateSlot(capDb, nil, stageExists)
		H.check(s ~= nil, "create slot " .. i)
		H.eq(s.name, "Slot " .. i, "default slot name " .. i)
	end
	H.eq(#Save.ListSlots(capDb, stageExists), Save.MAX_SLOTS, "MAX_SLOTS slots created")
	local over, oerr = Save.CreateSlot(capDb, "Too Many", stageExists)
	H.eq(over, nil, "creating beyond MAX_SLOTS refused")
	H.check(type(oerr) == "string" and oerr:find("all save slots", 1, true), "max-slot error")
	H.assertSerializable(capDb, "full slots plain")
end

-- ---------------------------------------------------------- sanitization
do
	local valid = makeSave(5, 555)
	-- Corrupt saveSlots with function/metatable/cycle/future resets to fresh
	-- slot 1 and drops the unmatched play.save snapshot.
	local cases = {
		{ "function", { version = 1, slots = { function() end } } },
		{ "metatable", setmetatable({ version = 1, slots = {} }, { __index = {} }) },
		{ "future version", { version = 99, slots = { { id = 1, name = "Future" } } } },
	}
	local cyc = { version = 1, slots = {} }
	cyc.slots[1] = cyc
	cases[#cases + 1] = { "cycle", cyc }
	for _, case in ipairs(cases) do
		local db = { play = { save = T.CopyPlain(valid), saveSlots = case[2] } }
		Save.EnsureSlots(db, stageExists)
		H.eq(#db.play.saveSlots.slots, 1, "corrupt slots (" .. case[1] .. ") reset to one slot")
		H.eq(db.play.saveSlots.slots[1].name, "Slot 1", "reset slot named Slot 1")
		H.eq(db.play.save, nil, "corrupt slots drop unmatched play.save")
		H.assertSerializable(db, "sanitized corrupt slots (" .. case[1] .. ") plain")
	end

	-- Mixed valid/corrupt slot entries sanitized; inactive corrupt saves dropped,
	-- blank/overlong names defaulted/capped, duplicate ids and extras dropped,
	-- missing active falls back to first slot, active duplicate save dropped.
	local raw = { play = {
		save = T.CopyPlain(valid),
		saveSlots = {
			version = 1, active = 77, nextId = 2,
			slots = {
				{ id = 1, name = "   ", save = makeSave(1, 1) },
				{ id = 2, name = "  Good  ", save = makeSave(2, 222) },
				{ id = 2, name = "Duplicate", save = makeSave(3, 333) },
				{ id = 3, name = string.rep("z", 40), save = { version = 1, stage = 99 } },
				{ id = "bad", name = "Bad" },
				{ id = 4, name = { evil = true }, save = { version = 1 } },
			},
		},
	} }
	local meta = Save.EnsureSlots(raw, stageExists)
	H.eq(meta.active, 1, "missing active falls back to first slot")
	H.eq(#meta.slots, 4, "duplicate/invalid slots dropped, 4 kept")
	H.eq(meta.slots[1].name, "Slot 1", "blank slot name defaulted")
	H.eq(meta.slots[1].save, nil, "active entry save dropped (play.save canonical)")
	H.eq(meta.slots[2].name, "Good", "inactive name normalized")
	H.eq(meta.slots[2].save.score, 222, "valid inactive save kept")
	H.eq(#meta.slots[3].name, Save.MAX_NAME, "overlong inactive name capped")
	H.eq(meta.slots[3].save, nil, "invalid inactive save dropped")
	H.eq(meta.slots[4].name, "Slot 4", "non-string inactive name defaulted")
	H.eq(meta.slots[4].save, nil, "non-plain inactive save dropped")
	H.check(meta.nextId >= 5, "nextId advanced past max id")
	H.eq(#Save.ListSlots(raw, stageExists), 4, "sanitized list length")
	H.assertSerializable(raw, "sanitized mixed slots plain")

	-- More than MAX_SLOTS entries truncated.
	local many = { version = 1, active = 1, nextId = 20, slots = {} }
	for i = 1, 12 do many.slots[i] = { id = i, name = "Slot " .. i } end
	local dbm = { play = { saveSlots = many } }
	Save.EnsureSlots(dbm, stageExists)
	H.eq(#dbm.play.saveSlots.slots, Save.MAX_SLOTS, "extra slots truncated to MAX_SLOTS")

	-- Active entry snapshot promoted if play.save is nil (manual edit).
	local promoted = { play = { saveSlots = {
		version = 1, active = 1, nextId = 2,
		slots = { { id = 1, name = "Promoted", save = makeSave(9, 909) } },
	} } }
	Save.EnsureSlots(promoted, stageExists)
	H.eq(promoted.play.save.score, 909, "active entry snapshot promoted to play.save")
	H.eq(promoted.play.saveSlots.slots[1].save, nil, "promoted entry duplicate dropped")
	H.assertSerializable(promoted, "promoted slots plain")


-- ---------------------------------------------------------- slot panel UI
local db = rawget(_G, "FlightpathTouhouDB")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "menu at login")
-- Reset to a clean single slot for panel tests.
db.play.save = nil
db.play.saveSlots = nil
T.Settings.Ensure()
Save.EnsureSlots(db, stageExists)
Play.RefreshMenu()
H.assertSerializable(db, "clean slot DB plain")

local sb = Play._GetSaveSlotButtons()
H.check(sb.footer ~= nil, "Slots footer button exists")
H.eq(sb.footer.label:GetText(), "Slots", "footer Slots label")
H.check(sb.panel ~= nil, "save-slots panel exists")
H.check(not Play.IsSaveSlotsOpen(), "slots panel hidden initially")
H.eq(sb.nameInput.maxLetters, Save.MAX_NAME, "slot name edit box max letters")

-- Panel layout/opaque/raised + main card hidden while open.
H.check(Play.OpenSaveSlots(), "OpenSaveSlots opens panel")
H.check(Play.IsSaveSlotsOpen(), "IsSaveSlotsOpen true")
local layout = Play._GetSubmenuLayout().slots
H.check(layout ~= nil, "slots submenu layout exists")
H.eq(sb.panel.submenuW, layout.w, "slots panel width matches layout")
H.eq(sb.panel.submenuH, layout.h, "slots panel height matches layout")
local overlay = Play._GetOverlayBackdrop().parent
H.eq(sb.panel.parent, overlay, "slots panel parented to overlay")
H.check(sb.panel:GetFrameLevel() > overlay:GetFrameLevel(), "slots panel raised above card")
H.check(sb.panel.bg.color[4] >= 0.999, "slots panel background opaque")
local main = Play._GetMainCardWidgets()
for key, w in pairs(main) do
	if w then H.check(not w:IsShown(), "main card hidden while slots open: " .. tostring(key)) end
end
local function centered(w, h)
	local p = w.points and w.points[#w.points]
	local x, y = (p and p.x or 0), (p and p.y or 0)
	local ww = w.w or 0
	local hh = h or w.h or 0
	return { left = x - ww / 2, right = x + ww / 2, top = y + hh / 2, bottom = y - hh / 2 }
end
local function overlaps(a, b)
	return a.left < b.right and b.left < a.right and a.top > b.bottom and b.top > a.bottom
end
local widgets = { sb.prev, sb.next, sb.switch, sb.new, sb.clear, sb.delete, sb.rename, sb.back, sb.nameInput }
local rects = {}
for i = 1, #widgets do
	local r = centered(widgets[i], widgets[i].h or 24)
	H.check(r.left >= -layout.w / 2 and r.right <= layout.w / 2, "slot widget fits width " .. i)
	H.check(r.top <= layout.h / 2 and r.bottom >= -layout.h / 2, "slot widget fits height " .. i)
	rects[#rects + 1] = r
end
for i = 1, #rects do
	for j = i + 1, #rects do
		H.check(not overlaps(rects[i], rects[j]), "slot panel widgets do not overlap (" .. i .. "/" .. j .. ")")
	end
end

-- Initial state: one active empty slot.
H.eq(sb.count:GetText(), "Slot 1 of 1", "initial count label")
H.eq(sb.nameInput:GetText(), "Slot 1", "initial edit box slot 1 name")
H.contains(sb.desc:GetText(), "Slot 1  (active)", "desc marks active slot")
H.contains(sb.desc:GetText(), "Empty slot", "desc marks empty slot")
H.check(not sb.switch.enabled, "switch disabled on active slot")
H.check(not sb.delete.enabled, "delete disabled for last slot")
H.check(not sb.clear.enabled, "clear disabled for empty slot")
H.check(sb.new.enabled and sb.rename.enabled, "new/rename enabled")

-- Rename via edit box button and Enter key.
sb.nameInput:SetText("  Main Slot  ")
sb.rename:Click()
H.eq(db.play.saveSlots.slots[1].name, "Main Slot", "panel rename persists normalized name")
H.eq(sb.nameInput:GetText(), "Main Slot", "panel edit box refreshed normalized name")
H.contains(sb.desc:GetText(), "Main Slot", "desc shows renamed slot")
H.check(H.findMessage(env, "Save slot 1 renamed to [Main Slot].") ~= nil, "rename panel message")
sb.nameInput:SetText(string.rep("q", 30))
local enter = sb.nameInput.scripts.OnEnterPressed
H.check(enter ~= nil, "edit box Enter applies rename")
enter(sb.nameInput)
H.eq(#db.play.saveSlots.slots[1].name, Save.MAX_NAME, "Enter rename respects cap")
sb.nameInput:SetText("   ")
sb.rename:Click()
H.eq(db.play.saveSlots.slots[1].name, "Slot 1", "blank rename resets default name")

-- New Slot creates an empty active slot 2, keeps slot 1.
sb.new:Click()
H.eq(#Save.ListSlots(db, stageExists), 2, "New Slot adds slot")
H.eq(db.play.saveSlots.active, 2, "New Slot becomes active")
H.eq(sb.count:GetText(), "Slot 2 of 2", "panel selects new slot")
H.eq(sb.nameInput:GetText(), "Slot 2", "edit box shows new default name")
H.check(sb.delete.enabled, "delete enabled with two slots")
H.check(not sb.switch.enabled, "switch disabled when new slot active")
H.check(H.findMessage(env, "Created save slot 2") ~= nil, "new slot message")
sb.nameInput:SetText("Boss Attempts")
sb.rename:Click()
H.eq(db.play.saveSlots.slots[2].name, "Boss Attempts", "rename new slot")

-- Cycle prev/next and switch back to slot 1.
sb.prev:Click()
H.eq(sb.count:GetText(), "Slot 1 of 2", "prev selects slot 1")
H.eq(sb.nameInput:GetText(), "Slot 1", "prev refreshes edit box")
H.check(sb.switch.enabled, "switch enabled on inactive slot")
sb.next:Click()
H.eq(sb.count:GetText(), "Slot 2 of 2", "next selects slot 2")
sb.prev:Click()
sb.switch:Click()
H.eq(db.play.saveSlots.active, 1, "Switch Slot makes slot 1 active")
H.eq(sb.count:GetText(), "Slot 1 of 2", "panel stays on slot 1")
H.check(not sb.switch.enabled, "switch disabled after activating")
H.check(H.findMessage(env, "Active save slot: 1 [Slot 1]") ~= nil, "switch message")
H.assertSerializable(db, "after panel switch plain")

-- Back closes panel and restores menu card.
sb.back:Click()
H.check(not Play.IsSaveSlotsOpen(), "Back closes slots panel")
H.check(Play._GetMainCardWidgets().title:IsShown(), "main card restored after closing slots")
H.check(Play._GetButtons().resume:IsShown(), "Start button restored after closing slots")

-- Footer toggle opens/closes the panel.
Play._GetButtons().slotsFooter:Click()
H.check(Play.IsSaveSlotsOpen(), "footer Slots opens panel")
Play._GetButtons().slotsFooter:Click()
H.check(not Play.IsSaveSlotsOpen(), "footer Slots toggles panel closed")

-- Last-slot delete refusal via command.
db.play.save = nil
db.play.saveSlots = nil
T.Settings.Ensure()
Save.EnsureSlots(db, stageExists)
Play.RefreshMenu()
env.command("/fpttouhou slots delete 1")
H.check(H.findMessage(env, "cannot delete the last save slot") ~= nil, "delete last slot command message")
H.eq(#Save.ListSlots(db, stageExists), 1, "last slot kept after refused delete")

-- Rebuild clean two-slot state for command assertions.
db.play.save = nil
db.play.saveSlots = nil
T.Settings.Ensure()
Save.EnsureSlots(db, stageExists)
db.play.save = makeSave(1, 1000, 1, 12)
Save.EnsureSlots(db, stageExists)
Play.RefreshMenu()
env.command("/fpttouhou slots new Boss Run")
H.eq(#Save.ListSlots(db, stageExists), 2, "slots new command adds slot")
H.eq(db.play.saveSlots.active, 2, "slots new becomes active")
H.eq(db.play.saveSlots.slots[2].name, "Boss Run", "slots new name")
H.check(H.findMessage(env, "Created save slot 2 [Boss Run]") ~= nil, "slots new message")
env.command("/fpttouhou slots rename 2  Speedrun  ")
H.eq(db.play.saveSlots.slots[2].name, "Speedrun", "slots rename command trims/normalizes")
H.check(H.findMessage(env, "Save slot 2 renamed to [Speedrun].") ~= nil, "slots rename message")
env.command("/fpttouhou slots rename Boss Name")
H.eq(db.play.saveSlots.slots[2].name, "Boss Name", "slots rename without index targets active")
env.command("/fpttouhou slots list")
H.check(H.findMessage(env, "Save slots (2, max 8)") ~= nil, "slots list header")
H.check(H.findMessage(env, "1. [inactive] Slot 1 - Stage 1") ~= nil, "slots list shows inactive save summary")
H.check(H.findMessage(env, "2. [active] Boss Name - empty") ~= nil, "slots list shows active empty slot")
env.command("/fpttouhou saves list")
H.check(H.findMessage(env, "Save slots (2, max 8)") ~= nil, "saves alias lists slots")
env.command("/fpttouhou slots select 1")
H.eq(db.play.saveSlots.active, 1, "slots select switches active")
H.eq(db.play.save.score, 1000, "slots select restores slot 1 save")
H.check(H.findMessage(env, "Active save slot: 1 [Slot 1] - Stage 1") ~= nil, "slots select message")
env.command("/fpttouhou slots clear 1")
H.eq(db.play.save, nil, "slots clear active clears save")
H.check(H.findMessage(env, "Save slot 1 [Slot 1] cleared.") ~= nil, "slots clear message")
H.eq(#Save.ListSlots(db, stageExists), 2, "clear keeps slots")
env.command("/fpttouhou slots delete 2")
H.eq(#Save.ListSlots(db, stageExists), 1, "slots delete removes inactive slot")
H.check(H.findMessage(env, "Save slot 2 [Boss Name] deleted") ~= nil, "slots delete message")
env.command("/fpttouhou slots delete 1")
H.check(H.findMessage(env, "Could not delete save slot 1: cannot delete the last save slot") ~= nil,
	"deleting last slot rejected with message")
env.command("/fpttouhou slots bogus")
H.check(H.findMessage(env, "usage: /fpttouhou slots") ~= nil, "slots usage")
env.command("/fpttouhou slots panel")
H.check(Play.IsSaveSlotsOpen(), "slots panel command opens panel")
H.check(H.findMessage(env, "Save slots panel opened.") ~= nil, "slots panel command message")
Play.CloseSaveSlots()
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou slots") ~= nil, "help mentions slots command")

-- ---------------------------------------------------------- Play run-save flow per slot
db.play.save = nil
db.play.saveSlots = nil
T.Settings.Ensure()
Save.EnsureSlots(db, stageExists)
Play.RefreshMenu()
Play.Close()
Play.Open()
H.check(Play.SetStage(1), "select stage 1")
Play.RefreshMenu()
H.eq(Play._GetButtons().continue:IsShown(), false, "no Resume Run initially")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "slot1 run playing")
local sim, combat = Play._GetSim(), Play._GetCombat()
combat.godMode = true
for _ = 1, 12 do env.step(1 / 60) end
sim.score = 5000
sim.guiScore = 5000
Play.Pause("paused")
H.eq(Play._GetPhase(), "paused", "slot1 paused")
local slot1Tick = db.play.save.tick
local slot1Score = db.play.save.score
H.check(slot1Tick > 0, "slot1 saved tick > 0")
H.eq(db.play.save.version, 2, "slot1 save is v2 checkpoint")
Play.Close()
H.eq(db.play.saveSlots.active, 1, "slot1 save recorded under active slot 1")

-- Create slot 2: active becomes empty slot, Resume Run hidden, slot1 save kept.
local info = Play.CreateSaveSlot("Second Run")
H.check(info ~= nil and info.active, "create slot 2")
H.eq(db.play.saveSlots.active, 2, "slot 2 active")
H.eq(db.play.save, nil, "new active slot empty")
H.eq(db.play.saveSlots.slots[1].save.stage, 1, "slot 1 snapshot stashed")
H.eq(db.play.saveSlots.slots[1].save.tick, slot1Tick, "slot 1 tick preserved")
H.check(Play.Open(), "open menu after creating slot while hidden")
H.eq(Play._GetButtons().continue:IsShown(), false, "Resume Run hidden for empty active slot")
H.contains(Play._GetOverlayDesc(), "Active save slot: Second Run (2 of 2)", "menu shows multi-slot active summary")

-- Start a Stage 2 run in slot 2 and save it.
Play.SetStage(2)
Play.Open()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "slot2 run playing")
sim = Play._GetSim()
H.eq(sim.stageId, 2, "slot2 run stage 2")
combat = Play._GetCombat()
combat.godMode = true
for _ = 1, 6 do env.step(1 / 60) end
sim.score = 7777
sim.guiScore = 7777
Play.Pause("paused")
local slot2Tick = db.play.save.tick
H.eq(db.play.save.stage, 2, "slot2 save stage 2")
H.check(slot2Tick > 0, "slot2 save has tick")
Play.Close()

-- Switch back to slot 1; Resume Run restores exact slot 1 checkpoint state.
local sel = Play.SelectSaveSlot(1)
H.check(sel ~= nil and sel.hasSave == true, "select slot 1 returns saved slot info")
H.eq(db.play.saveSlots.active, 1, "slot 1 active again")
H.eq(db.play.save.stage, 1, "slot 1 save active")
H.eq(db.play.save.tick, slot1Tick, "slot 1 tick round-tripped")
H.eq(db.play.save.score, slot1Score, "slot 1 score round-tripped")
H.check(Play.Open(), "open menu after hidden select slot 1")
H.check(Play._GetButtons().continue:IsShown(), "Resume Run shown for slot 1 save")
H.contains(Play._GetOverlayDesc(), "Slot 1", "menu names active slot in resume line")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "resumed slot 1 run playing")
H.eq(Play._GetSim().stageId, 1, "resumed slot 1 stage 1")
H.eq(Play._GetSim().tick, slot1Tick, "resumed slot 1 exact tick")
H.eq(Play._GetSim().score, slot1Score, "resumed slot 1 score")
Play.Pause("paused")
Play.Close()

-- Select slot 2 restores stage 2 save; exact state too.
local sel2, changed2 = Play.SelectSaveSlot(2)
H.check(sel2 ~= nil and changed2 == true, "select slot 2 changed")
H.eq(db.play.saveSlots.active, 2, "slot 2 active")
H.eq(db.play.save.stage, 2, "slot 2 save active")
H.check(Play.Open(), "open menu after hidden select slot 2")
H.contains(Play._GetOverlayDesc(), "Saved run: Stage 2", "menu shows slot 2 saved run")
Play._GetButtons().continue:Click()
H.eq(Play._GetPhase(), "playing", "resumed slot 2 playing")
H.eq(Play._GetSim().stageId, 2, "resumed slot 2 stage 2")
H.eq(Play._GetSim().tick, slot2Tick, "resumed slot 2 exact tick")
Play.Pause("paused")
-- Abandoning a paused run when switching slots saves current progress to old active slot.
Play.SelectSaveSlot(1)
H.eq(Play._GetPhase(), "menu", "switch from paused returns to menu")
H.eq(db.play.saveSlots.active, 1, "slot 1 active after paused switch")
H.eq(db.play.saveSlots.slots[2].save.stage, 2, "slot 2 keeps its save after paused switch")
H.assertSerializable(db, "DB after multi-slot play flow plain")

-- Practice run must not alter active slot or any slot save.
local beforeSlot1 = T.CopyPlain(db.play.save)
local beforeSlots = T.CopyPlain(db.play.saveSlots)
T.Settings.SetPractice(true)
Play.RefreshMenu()
Play.SetStage(1)
Play.RefreshMenu()
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "practice run playing")
for _ = 1, 4 do env.step(1 / 60) end
Play.Pause("paused")
Play.Close()
H.eq(db.play.save.tick, beforeSlot1.tick, "practice run did not change active save")
H.eq(db.play.saveSlots.active, beforeSlots.active, "practice run did not change active slot")
H.eq(db.play.saveSlots.slots[2].save.stage, beforeSlots.slots[2].save.stage, "practice run kept slot 2 save")
T.Settings.SetPractice(false)
Play.SetStage(1)
Play.Open()
Play.RefreshMenu()

-- Game over clears only the active slot save, not other slots.
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "live run for game over")
sim = Play._GetSim()
combat = Play._GetCombat()
combat.godMode = true
sim.player.gameOver = true
env.step(1 / 60)
H.eq(Play._GetPhase(), "gameover", "game over phase")
H.eq(db.play.save, nil, "game over clears active slot save")
H.eq(db.play.saveSlots.slots[2].save.stage, 2, "game over kept inactive slot 2 save")
Play.Close()

-- Panel delete active slot promotes remaining slot and its save.
Play.Open()
Play.RefreshMenu()
H.check(Play.OpenSaveSlots(), "open slots panel for delete active")
sb = Play._GetSaveSlotButtons()
H.eq(db.play.saveSlots.active, 1, "slot 1 active before delete")
sb.next:Click() -- select slot 2
H.eq(sb.count:GetText(), "Slot 2 of 2", "panel selects slot 2")
sb.delete:Click()
H.eq(#Save.ListSlots(db, stageExists), 1, "delete slot 2 from panel")
H.eq(db.play.saveSlots.active, 1, "remaining slot 1 active")
H.eq(db.play.save, nil, "active slot 1 was empty (game over cleared)")
Play.CloseSaveSlots()

-- Clear Save via command only clears the target slot.
db.play.save = makeSave(4, 444, 1, 44)
Save.EnsureSlots(db, stageExists)
Play.CreateSaveSlot("Keep Me")
Save.Write(db, makeSave(5, 555, 2, 55))
env.command("/fpttouhou slots clear 1")
H.eq(db.play.save.score, 555, "clear inactive slot keeps active save")
H.eq(db.play.saveSlots.slots[1].save, nil, "inactive slot 1 cleared")
env.command("/fpttouhou save")
H.check(H.findMessage(env, "[Keep Me] Stage 2") ~= nil, "save command shows active slot tag and summary")
env.command("/fpttouhou slots clear 2")
H.eq(db.play.save, nil, "clear active slot clears play.save")
H.eq(db.play.saveSlots.slots[1].save, nil, "other slot still empty")
env.command("/fpttouhou slots rename 1 Final")
H.eq(db.play.saveSlots.slots[1].name, "Final", "rename slot 1")
env.command("/fpttouhou save")
H.check(H.findMessage(env, "No saved run") ~= nil, "save command reports empty active slot")
H.assertSerializable(db, "DB at end plain")

end

-- A bare play.save seed without saveSlots is legacy and is not migrated.
local envLegacy = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = {
	play = { save = makeSave(0x1234, 43210, 2, 20) },
} })
local dbL = rawget(_G, "FlightpathTouhouDB")
H.check(dbL.play.saveSlots ~= nil, "boot creates saveSlots")
H.eq(dbL.play.saveSlots.active, 1, "boot slot 1 active")
H.eq(dbL.play.saveSlots.slots[1].name, "Slot 1", "boot default slot name")
H.eq(dbL.play.save, nil, "bare play.save seed dropped")
H.check(not envLegacy.T.Play._GetButtons().continue:IsShown(), "dropped save shows no Resume Run")
H.assertSerializable(dbL, "boot DB plain")

M.messages = {}
H.finish("save_slots")
