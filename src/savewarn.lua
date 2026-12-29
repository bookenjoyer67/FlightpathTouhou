-- Flightpath Touhou: SavedVariables data-loss warning system.
--
-- WoW only flushes FlightpathTouhouDB to
-- WTF/Account/<acct>/SavedVariables/FlightpathTouhou.lua on /reload, logout
-- or exit; there is no on-demand flush API. Persisted play data is held in
-- memory, capped, and overwritten in memory when full. This module tracks
-- whether any persisted play data changed since boot (a boolean + counter,
-- zero allocation at steady state), prints one throttled chat reminder when a
-- notable persisted event happens or dirty play has run a while, warns BEFORE
-- a cap would evict existing data, and keeps a cheap throttled serialized-size
-- estimate for /fpttouhou savewarn status and size-threshold warnings.
--
-- Presentation-only advisory: this module never blocks or changes a write.
local T = FlightpathTouhou
local SW = {}
T.SaveWarn = SW

SW.DEFAULT_LIMIT_KB = 256
SW.MIN_LIMIT_KB = 32
SW.MAX_LIMIT_KB = 4096
SW.REMINDER_COOLDOWN = 600        -- at most one reminder per 10 minutes
SW.SESSION_REMIND_SECONDS = 300   -- dirty + session running 5+ min
SW.CHECKPOINT_REMIND_SECONDS = 300 -- dirty checkpoint after 5+ min unsaved play
SW.SIZE_CHECK_INTERVAL = 2        -- seconds between throttled size estimates while dirty
SW.GROWTH_FACTOR = 1.5            -- warn again every +50% beyond the limit

SW.REMINDER_TEXT = "Progress is saved in memory only. Type /reload (or log out normally) to write it to disk."
SW.MARKER_TEXT = "Unsaved - /reload"
SW.CAP_PREFIX = "Save warning: "

-- Estimate walker bounds and per-item serialized costs (bytes). Kept cheap:
-- capped entry count/depth, no cycles/seen table allocation (depth bounds
-- recursion; SavedVariables are plain data anyway).
SW.MAX_ESTIMATE_ENTRIES = 200000
SW.MAX_ESTIMATE_DEPTH = 32
local STRING_OVERHEAD = 16
local NUMBER_BYTES = 8
local BOOLEAN_BYTES = 5
local KEY_OVERHEAD = 8
local TABLE_OVERHEAD = 2

-- Runtime/session state. All scalar fields, no per-frame allocation.
SW.dirty = false
SW.dirtyCount = 0
SW.lastReason = nil
SW.elapsed = 0
SW.unsavedSeconds = 0
SW.dirtySince = nil
SW.lastReminderAt = nil
SW.lastReminderType = nil
SW.reminderCount = 0
SW.reminded = {}
SW.limitWarnTier = 0
SW.limitKB = SW.DEFAULT_LIMIT_KB
SW.estimateBytes = 0
SW.estimateKB = 0
SW.estimateCapped = false
SW.lastEstimateAt = nil
SW.sizeDirty = false
SW.sizeTimer = 0
SW.capWarnCount = 0
SW.lastCapWarning = nil
SW.markerVisible = false
SW.ready = false

local function nowSeconds()
	local fn = rawget(_G, "GetTime")
	if type(fn) == "function" then
		local ok, value = pcall(fn)
		if ok and type(value) == "number" and value == value then return value end
	end
	return T.Now and T.Now() or 0
end

local function getSettings()
	return T.Settings
end

function SW.WarningsEnabled()
	local Settings = getSettings()
	if Settings and Settings.GetSaveWarn then
		return Settings.GetSaveWarn() and true or false
	end
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	if play and play.saveWarn == false then return false end
	return true
end

function SW.LimitKB()
	local Settings = getSettings()
	if Settings and Settings.GetSaveWarnLimitKB then
		return Settings.GetSaveWarnLimitKB()
	end
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or nil
	local value = play and play.saveWarnLimitKB or nil
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return SW.DEFAULT_LIMIT_KB
	end
	if value < SW.MIN_LIMIT_KB then return SW.MIN_LIMIT_KB end
	if value > SW.MAX_LIMIT_KB then return SW.MAX_LIMIT_KB end
	return math.floor(value)
end

-- Mark boot in progress so sanitize/Ensure warnings are suppressed until
-- Reset() completes.
function SW.BeginBoot()
	SW.ready = false
end

-- Reset the session to clean (called on addon boot after ensureDB/sanitize).
function SW.Reset()
	SW.dirty = false
	SW.dirtyCount = 0
	SW.lastReason = nil
	SW.elapsed = 0
	SW.unsavedSeconds = 0
	SW.dirtySince = nil
	SW.lastReminderAt = nil
	SW.lastReminderType = nil
	SW.reminderCount = 0
	SW.reminded = {}
	SW.limitWarnTier = 0
	SW.limitKB = SW.LimitKB()
	SW.estimateBytes = 0
	SW.estimateKB = 0
	SW.estimateCapped = false
	SW.lastEstimateAt = nil
	SW.sizeDirty = false
	SW.sizeTimer = 0
	SW.capWarnCount = 0
	SW.lastCapWarning = nil
	SW.markerVisible = false
	SW.ready = true
end

function SW.OnLimitChanged()
	SW.limitKB = SW.LimitKB()
	SW.limitWarnTier = 0
	SW.sizeDirty = true
	SW.sizeTimer = 0
end

function SW.IsDirty()
	return SW.dirty == true
end

-- Marker visibility is only recomputed when dirty/setting changes (never per
-- frame); the footer reads SW.markerVisible as a boolean cache key.
function SW.RefreshMarker()
	local visible = SW.dirty == true and SW.WarningsEnabled()
	if SW.markerVisible == visible then return end
	SW.markerVisible = visible
	if T.Play and T.Play.RefreshSaveWarnMarker then
		pcall(T.Play.RefreshSaveWarnMarker)
	end
end

-- Cheap serialized-size estimate of FlightpathTouhouDB (walking tables,
-- counting keys/string bytes/numbers/booleans with fixed overheads), capped
-- by entry count and depth. Only called on dirty transitions/throttle/status.
local function walkEstimate(value, depth, budget)
	local t = type(value)
	if t == "string" then
		return #value + STRING_OVERHEAD
	elseif t == "number" then
		return NUMBER_BYTES
	elseif t == "boolean" then
		return BOOLEAN_BYTES
	elseif t ~= "table" then
		return 0
	end
	if depth >= SW.MAX_ESTIMATE_DEPTH then
		budget.capped = true
		return 0
	end
	local bytes = TABLE_OVERHEAD
	for k, v in pairs(value) do
		if budget.entries >= SW.MAX_ESTIMATE_ENTRIES then
			budget.capped = true
			return bytes
		end
		budget.entries = budget.entries + 1
		bytes = bytes + KEY_OVERHEAD + walkEstimate(k, depth + 1, budget)
			+ walkEstimate(v, depth + 1, budget)
	end
	return bytes
end

local function thresholdForTier(limitKB, tier)
	local threshold = limitKB
	for _ = 2, tier do threshold = threshold * SW.GROWTH_FACTOR end
	return threshold
end

local function checkLimitTier()
	local limitKB = SW.LimitKB()
	if limitKB ~= SW.limitKB then
		SW.limitKB = limitKB
		SW.limitWarnTier = 0
	end
	local kb = SW.estimateKB
	local tier = 0
	if kb >= limitKB then
		tier = 1
		while kb >= thresholdForTier(limitKB, tier + 1) do
			tier = tier + 1
			if tier >= 1000 then break end
		end
	end
	if tier < SW.limitWarnTier then
		SW.limitWarnTier = tier
	end
	if tier > SW.limitWarnTier and SW.ready and SW.WarningsEnabled() then
		SW.limitWarnTier = tier
		local threshold = thresholdForTier(limitKB, tier)
		local overPct = 0
		if tier > 1 then overPct = math.floor((threshold / limitKB - 1) * 100 + 0.5) end
		local slotsMax = (T.Save and T.Save.MAX_SLOTS) or 8
		local replaysMax = (T.Replay and T.Replay.MAX_RECORDS) or 5
		local lbRecords = (T.Leaderboard and T.Leaderboard.MAX_RECORDS) or 500
		local lbPlayers = (T.Leaderboard and T.Leaderboard.MAX_PLAYERS) or 500
		local scoresMax = (T.Scores and T.Scores.MAX_SLOTS) or 10
		local msg = string.format(
			"estimated saved data is %.1f KB (limit %d KB, threshold %.0f KB%s). Type /reload to write it to disk. Per-category caps exist: slots %d, replays %d, high scores top %d, leaderboard %d records/%d players.",
			kb, limitKB, threshold,
			overPct > 0 and (" +" .. tostring(overPct) .. "%") or "",
			slotsMax, replaysMax, scoresMax, lbRecords, lbPlayers)
		T.Print(SW.CAP_PREFIX .. msg)
		SW.capWarnCount = SW.capWarnCount + 1
		SW.lastCapWarning = "size: " .. msg
	end
end

function SW.EstimateNow()
	local db = rawget(_G, "FlightpathTouhouDB")
	local budget = { entries = 0, capped = false }
	local bytes = 0
	if type(db) == "table" then bytes = walkEstimate(db, 0, budget) end
	SW.estimateBytes = bytes
	SW.estimateKB = bytes / 1024
	SW.estimateCapped = budget.capped == true
	SW.lastEstimateAt = SW.elapsed
	SW.sizeDirty = false
	SW.sizeTimer = 0
	checkLimitTier()
	return bytes
end

function SW.MaybeRemind(eventType)
	if not SW.ready or not SW.WarningsEnabled() then return false end
	if SW.reminded[eventType] then return false end
	local now = nowSeconds()
	if SW.lastReminderAt and (now - SW.lastReminderAt) < SW.REMINDER_COOLDOWN then
		return false
	end
	T.Print(SW.REMINDER_TEXT)
	SW.reminded[eventType] = true
	SW.lastReminderAt = now
	SW.lastReminderType = eventType
	SW.reminderCount = SW.reminderCount + 1
	return true
end

-- Called from every persisted-data write entry point. Keeps a boolean +
-- counter; size estimates are only recomputed on the dirty transition or
-- when the throttle interval has elapsed (never per frame / per checkpoint).
function SW.MarkDirty(reason, eventType)
	local wasDirty = SW.dirty
	SW.dirty = true
	SW.dirtyCount = SW.dirtyCount + 1
	SW.lastReason = reason or SW.lastReason
	if not wasDirty then
		SW.unsavedSeconds = 0
		SW.dirtySince = nowSeconds()
		SW.sizeDirty = true
		SW.sizeTimer = 0
		SW.RefreshMarker()
		SW.EstimateNow()
		if SW.ready and SW.elapsed >= SW.SESSION_REMIND_SECONDS then
			SW.MaybeRemind("session")
		end
	else
		SW.sizeDirty = true
		if SW.ready then
			local due = (SW.elapsed - (SW.lastEstimateAt or -1e9)) >= SW.SIZE_CHECK_INTERVAL
			if due then SW.EstimateNow() end
		end
	end
	if eventType == "checkpoint" then
		if SW.unsavedSeconds >= SW.CHECKPOINT_REMIND_SECONDS then
			SW.MaybeRemind("checkpoint")
		end
	elseif eventType == "highscore" or eventType == "replay" or eventType == "slot" then
		SW.EstimateNow()
		SW.MaybeRemind(eventType)
	end
end

-- Called from Play.OnUpdate only while dirty (clean frames only test the
-- SW.dirty boolean in the caller): accumulates session/unsaved time, runs the
-- throttled size estimate and the time-based reminder check. Zero allocation.
function SW.Tick(elapsed)
	if not SW.ready then return end
	elapsed = tonumber(elapsed) or 0
	if elapsed <= 0 then return end
	SW.elapsed = SW.elapsed + elapsed
	if SW.dirty then
		SW.unsavedSeconds = SW.unsavedSeconds + elapsed
		if SW.sizeDirty then
			SW.sizeTimer = SW.sizeTimer + elapsed
			if SW.sizeTimer >= SW.SIZE_CHECK_INTERVAL then
				SW.sizeTimer = 0
				SW.EstimateNow()
			end
		end
		if SW.elapsed >= SW.SESSION_REMIND_SECONDS and not SW.reminded["session"] then
			SW.MaybeRemind("session")
		end
	end
end

-- Warn before a capped table replaces/drops existing persisted data. Never
-- blocks the write; callers proceed exactly as before. Returns false when
-- warnings are disabled (no chat output) or suppressed during boot.
function SW.WarnCap(kind, detail)
	if not SW.ready or not SW.WarningsEnabled() then return false end
	T.Print(SW.CAP_PREFIX .. tostring(detail))
	SW.capWarnCount = SW.capWarnCount + 1
	SW.lastCapWarning = tostring(kind or "cap") .. ": " .. tostring(detail)
	return true
end

-- Counts for status/estimate reporting.
function SW.Counts()
	local db = rawget(_G, "FlightpathTouhouDB")
	local play = type(db) == "table" and type(db.play) == "table" and db.play or {}
	local counts = {
		slots = 0, maxSlots = (T.Save and T.Save.MAX_SLOTS) or 8,
		replays = 0, maxReplays = (T.Replay and T.Replay.MAX_RECORDS) or 5,
		lbPlayers = 0, lbRecords = 0,
		highScores = 0, practiceBests = 0,
	}
	local slots = play.saveSlots
	if type(slots) == "table" and type(slots.slots) == "table" then
		counts.slots = #slots.slots
	end
	local replays = play.replays
	if type(replays) == "table" and type(replays.records) == "table" then
		counts.replays = #replays.records
	end
	local lb = play.leaderboard
	if type(lb) == "table" and type(lb.entries) == "table" then
		for _, entry in pairs(lb.entries) do
			if type(entry) == "table" then
				local had = false
				for _, board in ipairs({ "guild", "server" }) do
					local recs = entry[board]
					if type(recs) == "table" then
						for _ in pairs(recs) do
							counts.lbRecords = counts.lbRecords + 1
							had = true
						end
					end
				end
				if had then counts.lbPlayers = counts.lbPlayers + 1 end
			end
		end
	end
	local scores = play.scores
	if type(scores) == "table" then
		local function countTable(raw)
			local n = 0
			if type(raw) ~= "table" then return 0 end
			for _, shotRaw in pairs(raw) do
				if type(shotRaw) == "table" then
					for _, list in pairs(shotRaw) do
						if type(list) == "table" then n = n + #list end
					end
				end
			end
			return n
		end
		counts.highScores = countTable(scores.high) + countTable(scores.campaign)
		local pscr = scores.pscr
		if type(pscr) == "table" then
			for _, shotRaw in pairs(pscr) do
				if type(shotRaw) == "table" then
					for _, stageRaw in pairs(shotRaw) do
						if type(stageRaw) == "table" then
							for _ in pairs(stageRaw) do
								counts.practiceBests = counts.practiceBests + 1
							end
						end
					end
				end
			end
		end
	end
	return counts
end

function SW.Status()
	SW.EstimateNow()
	local counts = SW.Counts()
	return {
		dirty = SW.dirty == true,
		dirtyCount = SW.dirtyCount,
		lastReason = SW.lastReason,
		elapsed = SW.elapsed,
		unsavedSeconds = SW.unsavedSeconds,
		estimateBytes = SW.estimateBytes,
		estimateKB = SW.estimateKB,
		estimateCapped = SW.estimateCapped == true,
		limitKB = SW.LimitKB(),
		limitTier = SW.limitWarnTier,
		reminderCount = SW.reminderCount,
		lastReminderAt = SW.lastReminderAt,
		lastReminderType = SW.lastReminderType,
		capWarnCount = SW.capWarnCount,
		lastCapWarning = SW.lastCapWarning,
		markerVisible = SW.markerVisible == true,
		markerText = SW.MARKER_TEXT,
		warningsEnabled = SW.WarningsEnabled(),
		counts = counts,
	}
end

function SW.StatusLines()
	local st = SW.Status()
	local c = st.counts
	local lines = {}
	lines[#lines + 1] = "save warnings: " .. (st.warningsEnabled and "on" or "off") ..
		string.format("  limit: %d KB", st.limitKB)
	lines[#lines + 1] = "dirty: " .. (st.dirty and "yes" or "no") ..
		" (changes since boot: " .. tostring(st.dirtyCount) ..
		", last: " .. tostring(st.lastReason or "none") .. ")" ..
		"  unsaved: " .. tostring(math.floor(st.unsavedSeconds)) .. "s"
	local sizeLine = string.format("estimated persisted size: %.1f KB (%d bytes)", st.estimateKB, st.estimateBytes)
	if st.estimateCapped then sizeLine = sizeLine .. " (estimate capped)" end
	if st.limitTier > 0 then
		sizeLine = sizeLine .. "  threshold tier: " .. tostring(st.limitTier)
	end
	lines[#lines + 1] = sizeLine
	lines[#lines + 1] = string.format(
		"counts: slots %d/%d, replays %d/%d, leaderboard %d records/%d players, high-score entries %d, practice bests %d",
		c.slots, c.maxSlots, c.replays, c.maxReplays, c.lbRecords, c.lbPlayers,
		c.highScores, c.practiceBests)
	lines[#lines + 1] = "last flush: unknown (WoW writes SavedVariables only on /reload, logout or exit; type /reload to write now)"
	return lines
end

function SW.FormatStatus()
	return table.concat(SW.StatusLines(), "\n")
end

return SW
