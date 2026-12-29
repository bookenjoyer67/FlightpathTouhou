-- Flightpath Touhou: plain-data versioned run save with validation and
-- manual save-slot selection. Version 2 stores the
-- stage/difficulty/character/shot selection, the stage-start RNG seed, the
-- run header (score/lives/bombs/power/tick) and the full mid-stage checkpoint
-- state from src/checkpoint.lua (ECL contexts/registers, enemies, bullets,
-- items, lasers, player state, timeline). Only current v2 saves with an
-- embedded checkpoint state are accepted.
--
-- FlightpathTouhouDB.play.save is the active slot's snapshot. Named save slots
-- live beside it in FlightpathTouhouDB.play.saveSlots:
--   { version = 1, active = <slot id>, nextId = <n>,
--     slots = { { id = 1, name = "Slot 1" },
--               { id = 2, name = "Boss run", save = <snapshot> }, ... } }
-- The active slot's snapshot is stored in play.save (not duplicated in its
-- slot entry); inactive slots keep their snapshot in slot.save.
local T = FlightpathTouhou
local Save = {}
T.Save = Save

Save.VERSION = 2
Save.SLOTS_VERSION = 1
Save.MAX_SLOTS = 8
Save.MAX_NAME = 24

-- Identity cache for the normalized save currently stored in SavedVariables.
-- Save.Read is called from UI refresh paths every frame; returning the
-- already-validated table avoids re-validating/copying the mid-stage state
-- on each call. Any externally replaced save table is validated normally.
local lastNormalized = nil

local VALID_REASONS = {
	start = true, checkpoint = true, pause = true, landing = true,
	close = true, resume = true,
}
Save.VALID_REASONS = VALID_REASONS

local function markDirty(reason, eventType)
	if T.SaveWarn and T.SaveWarn.MarkDirty then
		T.SaveWarn.MarkDirty(reason, eventType)
	end
end

local function warnCap(kind, detail)
	if T.SaveWarn and T.SaveWarn.WarnCap then
		return T.SaveWarn.WarnCap(kind, detail)
	end
	return false
end

local function isFiniteNumber(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFiniteNumber(v) and v == math.floor(v)
end

-- SavedVariables are plain data only: reject functions, userdata, threads,
-- metatables, cycles/shared table references and over-deep nesting.
local function isPlainData(root)
	local seen = {}
	local function walk(v, depth)
		-- Checkpoint states can be up to 24 levels deep; allow the save wrapper.
		if depth > 32 then return false end
		local t = type(v)
		if t == "nil" or t == "boolean" or t == "number" or t == "string" then return true end
		if t ~= "table" then return false end
		if getmetatable(v) ~= nil then return false end
		if seen[v] then return false end
		seen[v] = true
		for k, val in pairs(v) do
			local kt = type(k)
			if kt ~= "string" and kt ~= "number" then return false end
			if not walk(val, depth + 1) then return false end
		end
		return true
	end
	return walk(root, 0)
end
Save.IsPlainData = isPlainData

-- User-facing save-slot names are plain metadata: strip control characters,
-- collapse whitespace, trim and cap at MAX_NAME characters.
function Save.NormalizeSlotName(raw)
	if type(raw) ~= "string" then return "" end
	local s = raw:gsub("[%c]", " ")
	s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if #s > Save.MAX_NAME then
		s = s:sub(1, Save.MAX_NAME)
		s = s:gsub("%s+$", "")
	end
	return s
end

local function validateFields(r, stageExists)
	local stage = r.stage
	if not isInt(stage) or stage < 1 then return nil, "invalid stage" end
	if stageExists and not stageExists(stage) then return nil, "stage not in pack" end
	local difficulty = r.difficulty
	if not isInt(difficulty) or difficulty < 0 or difficulty > 3 then return nil, "invalid difficulty" end
	local character = r.character
	if character ~= 0 and character ~= 1 then return nil, "invalid character" end
	local shot = r.shot
	if shot ~= 0 and shot ~= 1 then return nil, "invalid shot" end
	local seed = r.seed
	if not isInt(seed) or seed < 0 or seed > 65535 then return nil, "invalid seed" end
	local score = r.score
	if not isFiniteNumber(score) or score < 0 or score > 1e12 then return nil, "invalid score" end
	local lives = r.lives
	if not isInt(lives) or lives < 1 or lives > 9 then return nil, "invalid lives" end
	local bombs = r.bombs
	if not isInt(bombs) or bombs < 0 or bombs > 8 then return nil, "invalid bombs" end
	local power = r.power
	if not isInt(power) or power < 0 or power > 128 then return nil, "invalid power" end
	local tick = r.tick
	if tick == nil then tick = 0 end
	if not isInt(tick) or tick < 0 or tick > 100000000 then return nil, "invalid tick" end
	local continues = r.continues
	if continues == nil then continues = 0 end
	if not isInt(continues) or continues < 0 or continues > 99 then return nil, "invalid continues" end
	local campaign = r.campaign
	if campaign == nil then campaign = false end
	if type(campaign) ~= "boolean" then return nil, "invalid campaign flag" end
	if campaign and (stage > 6 or difficulty == 4) then return nil, "invalid campaign stage" end
	if campaign and continues > 0 then return nil, "campaign save cannot be continued" end
	local savedAt = r.savedAt
	if savedAt == nil then savedAt = 0 end
	if not isFiniteNumber(savedAt) or savedAt < 0 then return nil, "invalid savedAt" end
	local reason = r.reason
	if type(reason) ~= "string" or not VALID_REASONS[reason] then reason = "checkpoint" end
	local out = {
		version = Save.VERSION,
		stage = stage,
		difficulty = difficulty,
		character = character,
		shot = shot,
		seed = seed,
		score = math.floor(score),
		lives = lives,
		bombs = bombs,
		power = power,
		tick = tick,
		continues = continues,
		campaign = campaign,
		savedAt = savedAt,
		reason = reason,
	}
	if r.state == nil then return nil, "missing mid-stage checkpoint state" end
	if not (T.Checkpoint and T.Checkpoint.Validate) then
		return nil, "checkpoint module not loaded"
	end
	local meta = {
		stage = out.stage, difficulty = out.difficulty, character = out.character,
		shot = out.shot, tick = out.tick, continues = out.continues,
	}
	local state, err = T.Checkpoint.Validate(r.state, meta, stageExists)
	if not state then return nil, err or "invalid checkpoint state" end
	out.state = state
	return out
end

-- Internal validation (does not touch the Save.Read identity cache).
local function validateRaw(raw, stageExists)
	if type(raw) ~= "table" then return nil, "not a table" end
	if not isPlainData(raw) then return nil, "not plain data" end
	if not isInt(raw.version) or raw.version ~= Save.VERSION then
		return nil, "unsupported save version"
	end
	return validateFields(raw, stageExists)
end

function Save.Validate(raw, stageExists)
	local save, verr = validateRaw(raw, stageExists)
	if save then lastNormalized = save end
	return save, verr
end

function Save.Capture(sim, meta)
	meta = meta or {}
	if type(sim) ~= "table" or type(sim.player) ~= "table" then return nil end
	local now = 0
	if type(time) == "function" then
		local ok, value = pcall(time)
		if ok and type(value) == "number" then now = value end
	end
	local raw = {
		version = Save.VERSION,
		stage = meta.stage,
		difficulty = meta.difficulty,
		character = meta.character,
		shot = meta.shot,
		seed = meta.seed,
		score = sim.score or 0,
		lives = sim.player.lives or 1,
		bombs = sim.player.bombs or 0,
		power = sim.power or 0,
		tick = sim.tick or sim.timelineTime or 0,
		continues = math.floor(tonumber(sim.continues) or tonumber(meta.continues) or 0),
		campaign = meta.campaign and true or false,
		savedAt = meta.savedAt or now,
		reason = meta.reason or "checkpoint",
	}
	if not (T.Checkpoint and T.Checkpoint.Capture) then return nil end
	local ok, state = pcall(T.Checkpoint.Capture, sim)
	if not ok or type(state) ~= "table" then return nil end
	raw.state = state
	return Save.Validate(raw, nil)
end

function Save.Read(db, stageExists)
	if type(db) ~= "table" or type(db.play) ~= "table" then return nil end
	local raw = db.play.save
	if raw == nil then return nil end
	if lastNormalized ~= nil and raw == lastNormalized then
		if stageExists and not stageExists(raw.stage) then
			db.play.save = nil
			lastNormalized = nil
			Save.lastError = "stage not in pack"
			return nil
		end
		return raw
	end
	local save, err = Save.Validate(raw, stageExists)
	if not save then
		db.play.save = nil
		Save.lastError = err
		return nil
	end
	-- Persist the normalized copy so corrupt extra fields are cleaned up in
	-- SavedVariables as well.
	db.play.save = save
	return save
end

---------------------------------------------------------------------------
-- Manual save slots (0.41.0). play.save stays the active slot's snapshot;
-- play.saveSlots stores slot names/order plus inactive snapshots.
---------------------------------------------------------------------------

local function freshSlots()
	return {
		version = Save.SLOTS_VERSION,
		active = 1,
		nextId = 2,
		slots = { { id = 1, name = "Slot 1" } },
	}
end

local function findSlotEntry(meta, id)
	for i = 1, #meta.slots do
		if meta.slots[i].id == id then return meta.slots[i], i end
	end
	return nil, nil
end

function Save.EnsureSlots(db, stageExists)
	if type(db) ~= "table" then return nil end
	if type(db.play) ~= "table" then db.play = {} end
	local play = db.play
	local raw = play.saveSlots
	local meta = nil
	if type(raw) == "table" and isPlainData(raw)
		and raw.version == Save.SLOTS_VERSION
		and type(raw.slots) == "table" then
		local slots = {}
		local seen = {}
		local maxId = 0
		for i = 1, #raw.slots do
			if #slots >= Save.MAX_SLOTS then break end
			local s = raw.slots[i]
			if type(s) == "table" then
				local id = s.id
				if isInt(id) and id >= 1 and id <= 1000000 and not seen[id] then
					local name = Save.NormalizeSlotName(s.name)
					if name == "" then name = "Slot " .. tostring(id) end
					local entry = { id = id, name = name }
					if type(s.save) == "table" then
						local norm = validateRaw(s.save, stageExists)
						if norm then entry.save = norm end
					end
					slots[#slots + 1] = entry
					seen[id] = true
					if id > maxId then maxId = id end
				end
			end
		end
		if #slots > 0 then
			local active = raw.active
			if not (isInt(active) and seen[active]) then active = slots[1].id end
			for i = 1, #slots do
				local entry = slots[i]
				if entry.id == active then
					-- The active snapshot is canonical in play.save; promote a
					-- surviving entry snapshot if play.save is empty, then drop
					-- the duplicate so SavedVariables never stores it twice.
					if play.save == nil and entry.save ~= nil then
						play.save = entry.save
					end
					entry.save = nil
				end
			end
			local nextId = raw.nextId
			if not (isInt(nextId) and nextId >= 1) then nextId = maxId + 1 end
			if nextId <= maxId then nextId = maxId + 1 end
			meta = {
				version = Save.SLOTS_VERSION,
				active = active,
				nextId = nextId,
				slots = slots,
			}
		end
	end
	if not meta then
		-- Missing or corrupt slot metadata resets to a clean single slot; no
		-- snapshot is carried over from an unmatched play.save.
		meta = freshSlots()
		play.save = nil
		lastNormalized = nil
	end
	play.saveSlots = meta
	return meta
end

-- Lightweight summary for menu/UI (no deep save validation).
function Save.SlotSummary(db)
	local out = { name = "Slot 1", count = 1, activeIndex = 1, activeId = 1 }
	if type(db) ~= "table" or type(db.play) ~= "table" then return out end
	local raw = db.play.saveSlots
	if type(raw) ~= "table" or type(raw.slots) ~= "table" then return out end
	local count = #raw.slots
	if count < 1 then return out end
	local activeIndex = nil
	local activeId = raw.active
	for i = 1, count do
		local s = raw.slots[i]
		if type(s) == "table" then
			if s.id == activeId and activeIndex == nil then activeIndex = i end
		end
	end
	if activeIndex == nil then activeIndex = 1; activeId = type(raw.slots[1]) == "table" and raw.slots[1].id or 1 end
	local s = raw.slots[activeIndex]
	local name = (type(s) == "table" and Save.NormalizeSlotName(s.name)) or ""
	if name == "" then name = "Slot " .. tostring(activeId or activeIndex) end
	out.name, out.count, out.activeIndex, out.activeId = name, count, activeIndex, activeId
	return out
end

local function slotInfo(db, meta, entry, index)
	local save = nil
	if entry.id == meta.active then
		save = Save.Read(db, nil)
	elseif entry.save ~= nil then
		local norm = validateRaw(entry.save, nil)
		if norm then
			entry.save = norm
			save = norm
		else
			entry.save = nil
		end
	end
	return {
		index = index, id = entry.id, name = entry.name,
		active = entry.id == meta.active, save = save, hasSave = save ~= nil,
	}
end

function Save.ListSlots(db, stageExists)
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return {} end
	local out = {}
	for i = 1, #meta.slots do
		local entry = meta.slots[i]
		local save
		if entry.id == meta.active then
			save = Save.Read(db, stageExists)
		elseif entry.save ~= nil then
			local norm = validateRaw(entry.save, stageExists)
			if norm then
				entry.save = norm
				save = norm
			else
				entry.save = nil
			end
		end
		out[i] = {
			index = i, id = entry.id, name = entry.name,
			active = entry.id == meta.active, save = save, hasSave = save ~= nil,
		}
	end
	return out
end

function Save.GetSlot(db, index, stageExists)
	index = tonumber(index)
	if not index or index ~= math.floor(index) then return nil end
	local list = Save.ListSlots(db, stageExists)
	return list[index]
end

function Save.ActiveSlot(db, stageExists)
	local list = Save.ListSlots(db, stageExists)
	for i = 1, #list do
		if list[i].active then return list[i] end
	end
	return list[1]
end

-- Move the active snapshot into its slot entry (or nil) before changing the
-- active slot. Callers clear play.save and set a new active.
local function stashActive(db, meta, stageExists)
	local play = db.play
	local activeSave = Save.Read(db, stageExists)
	local activeEntry = findSlotEntry(meta, meta.active)
	if activeEntry then
		activeEntry.save = activeSave
	elseif activeSave then
		activeEntry = nil
	end
	play.save = nil
	lastNormalized = nil
	return activeEntry
end

local function activateEntry(db, meta, entry, stageExists)
	local s = entry.save
	entry.save = nil
	if s ~= nil then
		local norm = validateRaw(s, stageExists)
		s = norm or nil
	end
	db.play.save = s
	meta.active = entry.id
	lastNormalized = nil
end

function Save.SelectSlot(db, index, stageExists)
	index = tonumber(index)
	if not index or index ~= math.floor(index) then return nil, "invalid slot index" end
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if index < 1 or index > #meta.slots then return nil, "slot index out of range" end
	local target = meta.slots[index]
	if target.id == meta.active then
		return slotInfo(db, meta, target, index), false
	end
	stashActive(db, meta, stageExists)
	activateEntry(db, meta, target, stageExists)
	markDirty("slot")
	return slotInfo(db, meta, target, index), true
end

function Save.CreateSlot(db, name, stageExists)
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if #meta.slots >= Save.MAX_SLOTS then
		local names = {}
		for i = 1, #meta.slots do
			local e = meta.slots[i]
			names[#names + 1] = tostring(e.name or ("Slot " .. tostring(e.id or i)))
		end
		local activeName = "?"
		for i = 1, #meta.slots do
			if meta.slots[i].id == meta.active then
				activeName = tostring(meta.slots[i].name or "?"); break
			end
		end
		warnCap("slots", string.format(
			"save slots are full (%d/%d, active '%s'): no new slot can be created until a slot is deleted. Type /reload first to write the current save slots to disk before replacing or deleting a slot. Slots: %s.",
			#meta.slots, Save.MAX_SLOTS, activeName, table.concat(names, ", ")))
		return nil, "all save slots are in use"
	end
	stashActive(db, meta, stageExists)
	local id = meta.nextId
	-- Defensive: guarantee a unique id even if nextId was corrupt.
	while findSlotEntry(meta, id) do id = id + 1 end
	local clean = Save.NormalizeSlotName(name)
	if clean == "" then clean = "Slot " .. tostring(id) end
	local entry = { id = id, name = clean }
	meta.slots[#meta.slots + 1] = entry
	meta.active = id
	meta.nextId = id + 1
	db.play.save = nil
	lastNormalized = nil
	markDirty("slot", "slot")
	return slotInfo(db, meta, entry, #meta.slots)
end

function Save.RenameSlot(db, index, name, stageExists)
	index = tonumber(index)
	if not index or index ~= math.floor(index) then return nil, "invalid slot index" end
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if index < 1 or index > #meta.slots then return nil, "slot index out of range" end
	local entry = meta.slots[index]
	local clean = Save.NormalizeSlotName(name)
	if clean == "" then clean = "Slot " .. tostring(entry.id) end
	entry.name = clean
	markDirty("slot")
	return slotInfo(db, meta, entry, index)
end

function Save.ClearSlot(db, index, stageExists)
	index = tonumber(index)
	if not index or index ~= math.floor(index) then return nil, "invalid slot index" end
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if index < 1 or index > #meta.slots then return nil, "slot index out of range" end
	local entry = meta.slots[index]
	if entry.id == meta.active then
		db.play.save = nil
		lastNormalized = nil
	else
		entry.save = nil
	end
	markDirty("save")
	return true
end

function Save.DeleteSlot(db, index, stageExists)
	index = tonumber(index)
	if not index or index ~= math.floor(index) then return nil, "invalid slot index" end
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if index < 1 or index > #meta.slots then return nil, "slot index out of range" end
	if #meta.slots <= 1 then return nil, "cannot delete the last save slot" end
	local removed = slotInfo(db, meta, meta.slots[index], index)
	local wasActive = meta.slots[index].id == meta.active
	if wasActive then
		db.play.save = nil
		lastNormalized = nil
	end
	table.remove(meta.slots, index)
	if wasActive then
		local newIndex = index
		if newIndex > #meta.slots then newIndex = #meta.slots end
		if newIndex < 1 then newIndex = 1 end
		activateEntry(db, meta, meta.slots[newIndex], stageExists)
	end
	markDirty("slot")
	return removed
end

function Save.Write(db, snapshot)
	if type(db) ~= "table" then return nil end
	if type(db.play) ~= "table" then db.play = {} end
	local save = validateRaw(snapshot, nil)
	if not save then return nil end
	if type(db.play.saveSlots) ~= "table" then
		Save.EnsureSlots(db)
	else
		local raw = db.play.saveSlots
		if type(raw) == "table" and type(raw.slots) == "table" then
			for i = 1, #raw.slots do
				local s = raw.slots[i]
				if type(s) == "table" and s.id == raw.active then s.save = nil end
			end
		end
	end
	db.play.save = save
	lastNormalized = save
	markDirty("checkpoint", "checkpoint")
	return save
end

function Save.Clear(db)
	if type(db) == "table" and type(db.play) == "table" then
		db.play.save = nil
		local raw = db.play.saveSlots
		if type(raw) == "table" and type(raw.slots) == "table" then
			for i = 1, #raw.slots do
				local s = raw.slots[i]
				if type(s) == "table" and s.id == raw.active then s.save = nil end
			end
		end
		lastNormalized = nil
	end
	markDirty("save")
end

return Save
