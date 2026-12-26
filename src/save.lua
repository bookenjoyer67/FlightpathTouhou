-- Flightpath Touhou: plain-data versioned run save with validation,
-- migration and manual save-slot selection. Version 2 stores the
-- stage/difficulty/character/shot selection, the stage-start RNG seed, the
-- run header (score/lives/bombs/power/tick) and the full mid-stage checkpoint
-- state from src/checkpoint.lua (ECL contexts/registers, enemies, bullets,
-- items, lasers, player state, timeline). Legacy v0/v1 saves without a state
-- restart the stage from tick 0 with the saved seed and resources.
--
-- FlightpathTouhouDB.play.save remains the active slot's snapshot (fully
-- backward compatible with seeds that only have play.save). Named save slots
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
	close = true, resume = true, migrated = true,
}
Save.VALID_REASONS = VALID_REASONS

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

-- Version 0 is an unversioned draft shape (also accepts shotType); it is
-- upgraded in memory to version 1. Unknown/future versions are rejected.
local function migrate(raw)
	local version = raw.version
	if version == nil then version = 0 end
	if not isInt(version) or version < 0 then return nil, "invalid version" end
	if version > Save.VERSION then return nil, "unsupported future version" end
	if version == 0 then
		-- Legacy v0 draft shape -> v1 stage-start snapshot (no mid-stage state).
		return {
			version = 1,
			stage = raw.stage,
			difficulty = raw.difficulty,
			character = raw.character ~= nil and raw.character or 0,
			shot = raw.shot ~= nil and raw.shot or (raw.shotType ~= nil and raw.shotType or 0),
			seed = raw.seed,
			score = raw.score,
			lives = raw.lives,
			bombs = raw.bombs,
			power = raw.power,
			tick = raw.tick ~= nil and raw.tick or 0,
			savedAt = raw.savedAt ~= nil and raw.savedAt or 0,
			reason = "migrated",
		}
	end
	return raw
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
	local savedAt = r.savedAt
	if savedAt == nil then savedAt = 0 end
	if not isFiniteNumber(savedAt) or savedAt < 0 then return nil, "invalid savedAt" end
	local reason = r.reason
	if type(reason) ~= "string" or not VALID_REASONS[reason] then reason = "checkpoint" end
	local isV2 = r.version == 2
	local out = {
		version = isV2 and 2 or 1,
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
		savedAt = savedAt,
		reason = reason,
	}
	if isV2 then
		if r.state == nil then return nil, "missing mid-stage checkpoint state" end
		if not (T.Checkpoint and T.Checkpoint.Validate) then
			return nil, "checkpoint module not loaded"
		end
		local state, err = T.Checkpoint.Validate(r.state, out, stageExists)
		if not state then return nil, err or "invalid checkpoint state" end
		out.state = state
	end
	return out
end

-- Internal validation (does not touch the Save.Read identity cache).
local function validateRaw(raw, stageExists)
	if type(raw) ~= "table" then return nil, "not a table" end
	if not isPlainData(raw) then return nil, "not plain data" end
	local migrated, err = migrate(raw)
	if not migrated then return nil, err end
	return validateFields(migrated, stageExists)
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
		savedAt = meta.savedAt or now,
		reason = meta.reason or "checkpoint",
	}
	if Save.VERSION == 2 and T.Checkpoint and T.Checkpoint.Capture then
		local ok, state = pcall(T.Checkpoint.Capture, sim)
		if ok and type(state) == "table" then
			raw.state = state
		else
			raw.version = 1
		end
	end
	local save = Save.Validate(raw, nil)
	if not save and raw.state ~= nil then
		-- Fall back to a stage-start snapshot if the full state failed
		-- validation for any reason; never write a corrupt save.
		raw.version = 1
		raw.state = nil
		save = Save.Validate(raw, nil)
	end
	return save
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
	-- Persist the migrated/normalized copy so corrupt extra fields or old
	-- layouts are cleaned up in SavedVariables as well.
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
		and (raw.version == nil or raw.version == Save.SLOTS_VERSION)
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
	if not meta then meta = freshSlots() end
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
	return slotInfo(db, meta, target, index), true
end

function Save.CreateSlot(db, name, stageExists)
	local meta = Save.EnsureSlots(db, stageExists)
	if not meta then return nil, "no slots" end
	if #meta.slots >= Save.MAX_SLOTS then return nil, "all save slots are in use" end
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
end

return Save
