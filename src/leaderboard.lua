-- Flightpath Touhou: in-game cross-player leaderboards over WoW addon
-- messages (no external backend). Peer best scores are exchanged through
-- guild addon messages and a dedicated custom chat channel
-- ("FlightpathTouhou") using the "FPTT" prefix, then cached as plain data in
-- FlightpathTouhouDB.play.leaderboard. All inbound payloads are treated as
-- untrusted: strict size/field/range checks, sanitized strings, bounded
-- reassembly and a capped/pruned SavedVariables table.
local T = FlightpathTouhou
local LB = {}
T.Leaderboard = LB

LB.VERSION = 1
LB.PREFIX = "FPTT"
LB.PROTOCOL = 1
LB.CHANNEL_NAME = "FlightpathTouhou"
LB.MAX_MESSAGE = 240
LB.MAX_RECORDS = 500
LB.MAX_PLAYERS = 500
LB.PRUNE_SECONDS = 30 * 86400
LB.SEND_INTERVAL = 0.6
LB.REQUEST_DELAY = 1.5
LB.RESPONSE_COOLDOWN = 3
LB.REASSEMBLY_TIMEOUT = 10
LB.MAX_CHUNKS = 16
LB.MAX_RECORDS_PER_MSG = 5
LB.MAX_TOTAL_RECORDS = 64
LB.MAX_PENDING = 16
LB.MAX_QUEUE = 128
LB.MAX_NAME = 24
LB.MAX_REALM = 40
LB.MAX_CLASS = 24
LB.MAX_SCORE = 4294967295
LB.MAX_STAGE = 7
LB.MAX_DIFF = 4
LB.BOARDS = { "guild", "server" }
LB.SHOT_NAMES = { "ReimuA", "ReimuB", "MarisaA", "MarisaB" }

local function isFinite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFinite(v) and v == math.floor(v)
end

local function nowTime()
	local fn = rawget(_G, "time")
	if type(fn) == "function" then
		local ok, value = pcall(fn)
		if ok and isFinite(value) then return math.floor(value) end
	end
	fn = rawget(_G, "GetTime")
	if type(fn) == "function" then
		local ok, value = pcall(fn)
		if ok and isFinite(value) then return math.floor(value) end
	end
	return 0
end
LB.Now = nowTime

local function cleanText(value, maxLen, fallback)
	if type(value) ~= "string" then return fallback end
	local s = value:gsub("[%c|;,]", " ")
	s = s:gsub("%s+", " ")
	s = s:match("^%s*(.-)%s*$") or ""
	if #s > maxLen then s = s:sub(1, maxLen) end
	if s == "" then return fallback end
	return s
end
LB.CleanText = cleanText

local function playerKey(name, realm)
	local n = cleanText(name, LB.MAX_NAME, nil)
	if not n then return nil end
	local r = cleanText(realm, LB.MAX_REALM, "") or ""
	return n:lower() .. "|" .. r:lower()
end
LB.PlayerKey = playerKey

function LB.DifficultyIndex(value)
	if type(value) == "number" then
		if isInt(value) and value >= 0 and value <= LB.MAX_DIFF then return value end
		return nil
	end
	if type(value) ~= "string" or not T.Scores or not T.Scores.NormalizeDifficulty then return nil end
	local name = T.Scores.NormalizeDifficulty(value)
	if not name then return nil end
	for i = 0, LB.MAX_DIFF do
		if T.Scores.DIFFICULTY_NAMES[i + 1] == name then return i end
	end
	return nil
end

function LB.ShotIndex(value)
	if type(value) == "number" then
		if isInt(value) and value >= 0 and value <= 3 then return value end
		return nil
	end
	if type(value) ~= "string" or not T.Scores or not T.Scores.NormalizeShot then return nil end
	local name = T.Scores.NormalizeShot(value)
	if not name then return nil end
	for i = 1, #LB.SHOT_NAMES do
		if LB.SHOT_NAMES[i] == name then return i - 1 end
	end
	return nil
end

local function validStageDiff(stage, diff)
	if not isInt(stage) or not isInt(diff) then return false end
	if stage < 1 or stage > LB.MAX_STAGE or diff < 0 or diff > LB.MAX_DIFF then return false end
	if stage == 7 then return diff == 4 end
	return diff <= 3
end
LB.ValidStageDiff = validStageDiff

local function validBoard(board)
	return board == "guild" or board == "server"
end
LB.ValidBoard = validBoard

local function ownIdentity()
	local name, realm, class
	local un = rawget(_G, "UnitName")
	if type(un) == "function" then
		local ok, value = pcall(un, "player")
		if ok and type(value) == "string" and value ~= "" then name = value end
	end
	if not name and T.Scores and T.Scores.GetPlayerName then name = T.Scores.GetPlayerName() end
	local rn = rawget(_G, "GetNormalizedRealmName")
	if type(rn) ~= "function" then rn = rawget(_G, "GetRealmName") end
	if type(rn) == "function" then
		local ok, value = pcall(rn)
		if ok and type(value) == "string" then realm = value end
	end
	local uc = rawget(_G, "UnitClass")
	if type(uc) == "function" then
		local ok, localized, english = pcall(uc, "player")
		if ok then
			if type(english) == "string" and english ~= "" then class = english
			elseif type(localized) == "string" and localized ~= "" then class = localized end
		end
	end
	name = cleanText(name, LB.MAX_NAME, (T.Scores and T.Scores.DEFAULT_PLAYER_NAME) or "Player") or "Player"
	realm = cleanText(realm, LB.MAX_REALM, "") or ""
	class = cleanText(class, LB.MAX_CLASS, "") or ""
	return name, realm, class
end
LB.GetOwnIdentity = ownIdentity

function LB.OwnBestForStageDiff(stage, diff)
	if not (T.Scores and T.Scores.GetStageBest) then return 0, nil end
	if not validStageDiff(stage, diff) then return 0, nil end
	local best, bestShot = 0, nil
	for shot = 0, 3 do
		local score = T.Scores.GetStageBest(shot, stage, diff) or 0
		if score > best then
			best = score
			bestShot = shot
		end
	end
	return best, bestShot
end

function LB.BuildOwnRecords()
	local out = {}
	for stage = 1, LB.MAX_STAGE do
		local firstDiff, lastDiff = 0, 3
		if stage == 7 then firstDiff, lastDiff = 4, 4 end
		for diff = firstDiff, lastDiff do
			local score, shot = LB.OwnBestForStageDiff(stage, diff)
			if score > 0 and shot ~= nil then
				out[#out + 1] = { shot = shot, stage = stage, diff = diff, score = score }
			end
		end
	end
	return out
end

local function sanitizeRecord(raw)
	if type(raw) ~= "table" then return nil end
	local score = raw.score
	if not isInt(score) or score <= 0 or score > LB.MAX_SCORE then return nil end
	local shot = raw.shot
	if not isInt(shot) or shot < 0 or shot > 3 then shot = 0 end
	local updated = raw.updated
	if not isFinite(updated) or updated < 0 then updated = 0 end
	return { score = score, shot = math.floor(shot), updated = math.floor(updated) }
end

local function sanitizeBoardRecords(raw, now)
	local out = {}
	if type(raw) ~= "table" then return out end
	local cutoff = now > 0 and (now - LB.PRUNE_SECONDS) or nil
	for key, rec in pairs(raw) do
		if type(key) == "string" then
			local s, d = key:match("^(%d+):(%d+)$")
			local stage, diff = tonumber(s), tonumber(d)
			if stage and diff and validStageDiff(stage, diff) then
				local r = sanitizeRecord(rec)
				if r and (not cutoff or r.updated >= cutoff) then
					r.stage = stage
					r.diff = diff
					out[tostring(stage) .. ":" .. tostring(diff)] = r
				end
			end
		end
	end
	return out
end

function LB.EnforceLimits(state, now)
	now = now or nowTime()
	local cutoff = now > 0 and (now - LB.PRUNE_SECONDS) or nil
	if cutoff then
		for key, entry in pairs(state.entries) do
			local total = 0
			for _, src in ipairs(LB.BOARDS) do
				local recs = entry[src]
				if type(recs) == "table" then
					for rk, r in pairs(recs) do
						if type(r) ~= "table" or not isFinite(r.updated) or r.updated < cutoff then
							recs[rk] = nil
						else
							total = total + 1
						end
					end
				end
			end
			if total == 0 then state.entries[key] = nil end
		end
	end
	local list = {}
	for _, entry in pairs(state.entries) do
		for _, src in ipairs(LB.BOARDS) do
			local recs = entry[src]
			if type(recs) == "table" then
				for rk, r in pairs(recs) do
					list[#list + 1] = {
						entry = entry, src = src, rk = rk,
						updated = (type(r) == "table" and isFinite(r.updated)) and r.updated or 0,
					}
				end
			end
		end
	end
	if #list > LB.MAX_RECORDS then
		table.sort(list, function(a, b)
			if a.updated ~= b.updated then return a.updated < b.updated end
			if a.rk ~= b.rk then return a.rk < b.rk end
			return tostring(a.entry.name) < tostring(b.entry.name)
		end)
		for i = 1, #list - LB.MAX_RECORDS do
			local item = list[i]
			if item.entry[item.src] then item.entry[item.src][item.rk] = nil end
		end
	end
	local empty = {}
	for key, entry in pairs(state.entries) do
		local any = false
		for _, src in ipairs(LB.BOARDS) do
			if type(entry[src]) == "table" and next(entry[src]) ~= nil then any = true; break end
		end
		if not any then empty[#empty + 1] = key end
	end
	for i = 1, #empty do state.entries[empty[i]] = nil end
	local entries = {}
	for key, entry in pairs(state.entries) do entries[#entries + 1] = { key = key, entry = entry } end
	if #entries > LB.MAX_PLAYERS then
		table.sort(entries, function(a, b)
			local au, bu = a.entry.updated or 0, b.entry.updated or 0
			if au ~= bu then return au < bu end
			return tostring(a.key) < tostring(b.key)
		end)
		for i = 1, #entries - LB.MAX_PLAYERS do
			state.entries[entries[i].key] = nil
		end
	end
	return state
end

-- Validate and rebuild FlightpathTouhouDB.play.leaderboard as plain data.
function LB.Ensure(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then
		db = {}
		rawset(_G, "FlightpathTouhouDB", db)
	end
	if type(db.play) ~= "table" then db.play = {} end
	local now = nowTime()
	local state = {
		version = LB.VERSION,
		entries = {},
		lastSync = { guild = 0, server = 0 },
	}
	local raw = db.play.leaderboard
	if type(raw) == "table" and raw.version == LB.VERSION then
		local rawSync = type(raw.lastSync) == "table" and raw.lastSync or nil
		if rawSync then
			for _, board in ipairs(LB.BOARDS) do
				local value = rawSync[board]
				if isFinite(value) and value >= 0 then state.lastSync[board] = math.floor(value) end
			end
		end
		local rawEntries = type(raw.entries) == "table" and raw.entries or nil
		if rawEntries then
			local scanned = 0
			for _, entry in pairs(rawEntries) do
				scanned = scanned + 1
				if scanned > 5000 then break end
				if type(entry) == "table" then
					local name = cleanText(entry.name, LB.MAX_NAME, nil)
					local realm = cleanText(entry.realm, LB.MAX_REALM, "") or ""
					if name then
						local key = name:lower() .. "|" .. realm:lower()
						local target = state.entries[key]
						if not target then
							target = { name = name, realm = realm, class = "", updated = 0, guild = {}, server = {} }
							state.entries[key] = target
						end
						local cls = cleanText(entry.class, LB.MAX_CLASS, "") or ""
						if cls ~= "" then target.class = cls end
						local upd = entry.updated
						if isFinite(upd) and upd >= 0 and upd > target.updated then target.updated = math.floor(upd) end
						for _, src in ipairs(LB.BOARDS) do
							local recs = sanitizeBoardRecords(entry[src], now)
							for rk, r in pairs(recs) do
								local ex = target[src][rk]
								if not ex or r.score > ex.score or (r.score == ex.score and r.updated > ex.updated) then
									target[src][rk] = {
										score = r.score, shot = r.shot, stage = r.stage,
										diff = r.diff, updated = r.updated,
									}
								end
								if r.updated > target.updated then target.updated = r.updated end
							end
						end
					end
				end
			end
		end
	end
	LB.EnforceLimits(state, now)
	db.play.leaderboard = state
	return state
end

function LB.GetState()
	return LB.Ensure(rawget(_G, "FlightpathTouhouDB"))
end

function LB.ShareEnabled()
	return (T.Settings and T.Settings.GetShareLeaderboard and T.Settings.GetShareLeaderboard()) and true or false
end

function LB.MergeRecords(state, name, realm, class, board, records, now)
	if not validBoard(board) or type(records) ~= "table" or #records == 0 then return 0 end
	now = now or nowTime()
	local key = playerKey(name, realm)
	if not key then return 0 end
	local entry = state.entries[key]
	if not entry then
		entry = { name = name, realm = realm, class = class or "", updated = now, guild = {}, server = {} }
		state.entries[key] = entry
	end
	entry.name = name
	entry.realm = realm
	if class and class ~= "" then entry.class = class end
	entry.updated = now
	local recs = entry[board]
	if type(recs) ~= "table" then recs = {}; entry[board] = recs end
	local merged = 0
	for i = 1, #records do
		local r = records[i]
		if type(r) == "table" and r.score and r.score > 0 and r.score <= LB.MAX_SCORE
			and validStageDiff(r.stage, r.diff) and isInt(r.shot) and r.shot >= 0 and r.shot <= 3 then
			local rk = tostring(r.stage) .. ":" .. tostring(r.diff)
			local ex = recs[rk]
			if ex then
				if r.score > ex.score then
					ex.score = math.floor(r.score)
					ex.shot = math.floor(r.shot)
					ex.updated = now
					merged = merged + 1
				end
				ex.updated = now
				if ex.updated < now then ex.updated = now end
			else
				recs[rk] = {
					score = math.floor(r.score), shot = math.floor(r.shot),
					stage = math.floor(r.stage), diff = math.floor(r.diff), updated = now,
				}
				merged = merged + 1
			end
		end
	end
	state.lastSync[board] = now
	LB.EnforceLimits(state, now)
	return merged
end

function LB.Query(opts)
	opts = opts or {}
	local board = validBoard(opts.board) and opts.board or "guild"
	local stage = tonumber(opts.stage) or 1
	if not isInt(stage) or stage < 1 or stage > LB.MAX_STAGE then stage = 1 end
	local diff = LB.DifficultyIndex(opts.difficulty)
	if diff == nil then diff = (stage == 7) and 4 or 1 end
	if not validStageDiff(stage, diff) then
		if stage == 7 then diff = 4 elseif diff == 4 then diff = 1 end
		if not validStageDiff(stage, diff) then return {
			board = board, stage = stage, difficulty = diff, rows = {}, total = 0,
			page = 1, pageCount = 1, perPage = 10, share = LB.ShareEnabled(),
			lastSync = 0, ownScore = 0, ownShot = nil, entryCount = 0,
		} end
	end
	local state = LB.Ensure(rawget(_G, "FlightpathTouhouDB"))
	local now = nowTime()
	LB.EnforceLimits(state, now)
	local rk = tostring(stage) .. ":" .. tostring(diff)
	local rows = {}
	for key, entry in pairs(state.entries) do
		local recs = entry[board]
		local rec = type(recs) == "table" and recs[rk] or nil
		if rec and rec.score and rec.score > 0 then
			rows[#rows + 1] = {
				key = key,
				name = entry.name,
				realm = entry.realm or "",
				displayName = (entry.realm and entry.realm ~= "" and (entry.name .. "-" .. entry.realm)) or entry.name,
				class = entry.class or "",
				shot = rec.shot or 0,
				shotName = LB.SHOT_NAMES[(rec.shot or 0) + 1] or "ReimuA",
				score = rec.score,
				updated = math.max(entry.updated or 0, rec.updated or 0),
				isOwn = false,
			}
		end
	end
	local ownName, ownRealm, ownClass = ownIdentity()
	local ownScore, ownShot = LB.OwnBestForStageDiff(stage, diff)
	if ownScore > 0 and ownShot ~= nil then
		rows[#rows + 1] = {
			key = playerKey(ownName, ownRealm) or (ownName:lower() .. "|" .. ownRealm:lower()),
			name = ownName,
			realm = ownRealm,
			displayName = ownRealm ~= "" and (ownName .. "-" .. ownRealm) or ownName,
			class = ownClass,
			shot = ownShot,
			shotName = LB.SHOT_NAMES[ownShot + 1] or "ReimuA",
			score = ownScore,
			updated = now,
			isOwn = true,
		}
	end
	table.sort(rows, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		if a.isOwn ~= b.isOwn then return a.isOwn and true or false end
		local an, bn = tostring(a.displayName):lower(), tostring(b.displayName):lower()
		if an ~= bn then return an < bn end
		return tostring(a.key) < tostring(b.key)
	end)
	for i = 1, #rows do rows[i].rank = i end
	local perPage = tonumber(opts.perPage) or 10
	if not isInt(perPage) or perPage < 1 then perPage = 10 end
	if perPage > 10 then perPage = 10 end
	local total = #rows
	local pageCount = total > 0 and math.ceil(total / perPage) or 1
	local page = tonumber(opts.page) or 1
	if not isInt(page) or page < 1 then page = 1 end
	if page > pageCount then page = pageCount end
	local outRows = {}
	local startIdx = (page - 1) * perPage + 1
	for i = startIdx, math.min(total, startIdx + perPage - 1) do
		outRows[#outRows + 1] = rows[i]
	end
	local players, records = 0, 0
	for _, entry in pairs(state.entries) do
		local recs = entry[board]
		if type(recs) == "table" then
			local n = 0
			for _ in pairs(recs) do n = n + 1 end
			if n > 0 then players = players + 1; records = records + n end
		end
	end
	return {
		board = board, stage = stage, difficulty = diff,
		difficultyName = (T.Scores and T.Scores.DIFFICULTY_NAMES[diff + 1]) or tostring(diff),
		rows = outRows, total = total, page = page, pageCount = pageCount,
		perPage = perPage, share = LB.ShareEnabled(),
		lastSync = state.lastSync[board] or 0,
		ownScore = ownScore, ownShot = ownShot,
		entryCount = players, recordCount = records,
	}
end

function LB.StatusLine(board)
	board = validBoard(board) and board or "guild"
	local q = LB.Query({ board = board, stage = 1, difficulty = 1 })
	local last = q.lastSync or 0
	local lastText = last > 0 and T.FormatTimestamp(last) or "never"
	return string.format("%s board: %d players cached (%d records in sync), last sync %s, sharing %s%s",
		board == "server" and "Server" or "Guild", q.entryCount or 0, q.recordCount or 0,
		lastText, LB.ShareEnabled() and "on" or "off",
		LB.ShareEnabled() and "" or " (cached only)")
end

------------------------------------------------------------------------ protocol
local function parseUInt(text, maxValue)
	if type(text) ~= "string" or #text == 0 or #text > 12 or not text:match("^%d+$") then return nil end
	local n = tonumber(text)
	if not n or not isFinite(n) or n < 0 or n > maxValue then return nil end
	return math.floor(n)
end

local function parseId(text)
	if type(text) ~= "string" or #text < 1 or #text > 16 or not text:match("^[%w]+$") then return nil end
	return text
end

local function splitSep(text, sep, maxFields)
	local fields = {}
	local start = 1
	local len = #text
	while true do
		local pos = text:find(sep, start, true)
		local part
		if pos then part = text:sub(start, pos - 1) else part = text:sub(start) end
		fields[#fields + 1] = part
		if maxFields and #fields > maxFields then return nil end
		if not pos then break end
		start = pos + 1
		if start > len + 1 then break end
	end
	return fields
end

local function splitPipe(text)
	return splitSep(text, "|", 12)
end

local function parseRecords(payload)
	if type(payload) ~= "string" or payload == "" or #payload > 200 then return nil end
	local tokens = splitSep(payload, ";", LB.MAX_RECORDS_PER_MSG)
	if not tokens then return nil end
	local records = {}
	for i = 1, #tokens do
		local token = tokens[i]
		if token == "" then return nil end
		local a, b, c, d = token:match("^(%d+),(%d+),(%d+),(%d+)$")
		if not a then return nil end
		local shot = parseUInt(a, 3)
		local stage = parseUInt(b, LB.MAX_STAGE)
		local diff = parseUInt(c, LB.MAX_DIFF)
		local score = parseUInt(d, LB.MAX_SCORE)
		if not shot or not stage or not diff or not score or score <= 0 then return nil end
		if not validStageDiff(stage, diff) then return nil end
		records[#records + 1] = { shot = shot, stage = stage, diff = diff, score = score }
	end
	if #records == 0 then return nil end
	return records
end

function LB.EncodeRecords(records, xferId, class)
	if type(records) ~= "table" or type(xferId) ~= "string" then return nil end
	if not parseId(xferId) then return nil end
	local cls = cleanText(class, LB.MAX_CLASS, "") or ""
	if #records > LB.MAX_TOTAL_RECORDS then return nil end
	local chunks = {}
	local current, count = {}, 0
	for i = 1, #records do
		local r = records[i]
		if type(r) == "table" and isInt(r.shot) and r.shot >= 0 and r.shot <= 3
			and validStageDiff(r.stage, r.diff) and isInt(r.score) and r.score > 0 and r.score <= LB.MAX_SCORE then
			current[#current + 1] = string.format("%d,%d,%d,%d", r.shot, r.stage, r.diff, r.score)
			count = count + 1
			if count >= LB.MAX_RECORDS_PER_MSG then
				chunks[#chunks + 1] = table.concat(current, ";")
				current, count = {}, 0
			end
		end
	end
	if count > 0 then chunks[#chunks + 1] = table.concat(current, ";") end
	if #chunks == 0 or #chunks > LB.MAX_CHUNKS then return nil end
	local messages = {}
	for i = 1, #chunks do
		local kind = i == 1 and "DATA" or "CHUNK"
		local msg = string.format("%s|%d|%s|%s|%d|%d|%s|%s",
			LB.PREFIX, LB.PROTOCOL, kind, xferId, i, #chunks, cls, chunks[i])
		if #msg > LB.MAX_MESSAGE then return nil end
		messages[#messages + 1] = msg
	end
	local done = string.format("%s|%d|DONE|%s", LB.PREFIX, LB.PROTOCOL, xferId)
	if #done > LB.MAX_MESSAGE then return nil end
	messages[#messages + 1] = done
	return messages
end

------------------------------------------------------------------------ runtime
local rt = {
	prefixRegistered = false,
	frame = nil,
	queue = {},
	queueHead = 1,
	queueTail = 0,
	sendTimer = 0,
	pending = {},
	pendingCount = 0,
	xferSeq = 0,
	reqSeq = 0,
	respCooldown = {},
	lastRequest = {},
	loginDelay = nil,
	worldReady = false,
	joined = false,
	channelId = nil,
	stats = {
		sent = 0, recv = 0, dropped = 0, requests = 0,
		responses = 0, merged = 0, lastBoard = nil,
	},
}

local function getCC()
	local cc = rawget(_G, "C_ChatInfo")
	if type(cc) == "table" then return cc end
	return nil
end

function LB.RegisterPrefix()
	local cc = getCC()
	local ok, res = false, nil
	if cc and type(cc.RegisterAddonMessagePrefix) == "function" then
		ok, res = pcall(cc.RegisterAddonMessagePrefix, LB.PREFIX)
	elseif type(rawget(_G, "RegisterAddonMessagePrefix")) == "function" then
		ok, res = pcall(rawget(_G, "RegisterAddonMessagePrefix"), LB.PREFIX)
	end
	rt.prefixRegistered = ok and res ~= false
	return rt.prefixRegistered
end

local function apiSend(prefix, text, chatType, target)
	local cc = getCC()
	local ok, res
	if cc and type(cc.SendAddonMessage) == "function" then
		ok, res = pcall(cc.SendAddonMessage, prefix, text, chatType, target)
		return ok and res ~= false
	end
	local fn = rawget(_G, "SendAddonMessage")
	if type(fn) == "function" then
		ok, res = pcall(fn, prefix, text, chatType, target)
		return ok and res ~= false
	end
	return false
end

local function channelFn(name)
	local fn = rawget(_G, name)
	if type(fn) == "function" then return fn end
	local cc = getCC()
	if cc and type(cc[name]) == "function" then return cc[name] end
	return nil
end

local function getChannelId(name)
	local fn = channelFn("GetChannelName")
	if not fn then return 0 end
	local ok, value = pcall(fn, name)
	if not ok then return 0 end
	if type(value) == "number" and isFinite(value) then return math.floor(value) end
	if type(value) == "string" then return tonumber(value) or 0 end
	return 0
end

local function queueCount()
	if rt.queueTail < rt.queueHead then return 0 end
	return rt.queueTail - rt.queueHead + 1
end

local function updateTicker()
	if not rt.frame then return end
	if queueCount() > 0 or rt.pendingCount > 0 or rt.loginDelay ~= nil then
		if not rt.frame:IsShown() then rt.frame:Show() end
	else
		if rt.frame:IsShown() then rt.frame:Hide() end
	end
end

local function enqueue(board, text)
	if type(text) ~= "string" or #text == 0 or #text > LB.MAX_MESSAGE then
		rt.stats.dropped = rt.stats.dropped + 1
		return false
	end
	local target = "CHANNEL"
	if board == "guild" then target = "GUILD"
	elseif board == "party" then target = "PARTY"
	elseif board ~= "server" then return false end
	local channelArg = nil
	if target == "CHANNEL" then
		local id = rt.channelId
		if not id or id <= 0 then id = getChannelId(LB.CHANNEL_NAME) end
		channelArg = (id and id > 0) and id or LB.CHANNEL_NAME
	end
	if queueCount() >= LB.MAX_QUEUE then
		rt.stats.dropped = rt.stats.dropped + 1
		return false
	end
	local wasEmpty = queueCount() == 0
	if wasEmpty then
		rt.queue = {}
		rt.queueHead, rt.queueTail = 1, 0
	end
	rt.queueTail = rt.queueTail + 1
	rt.queue[rt.queueTail] = { board = board, target = target, channel = channelArg, text = text }
	if wasEmpty and rt.sendTimer < LB.SEND_INTERVAL then rt.sendTimer = LB.SEND_INTERVAL end
	updateTicker()
	return true
end

local function nextXferId()
	rt.xferSeq = rt.xferSeq + 1
	if rt.xferSeq > 999999999 then rt.xferSeq = 1 end
	return "x" .. tostring(rt.xferSeq)
end

function LB.JoinServerChannel()
	if not LB.ShareEnabled() then return false end
	local id = getChannelId(LB.CHANNEL_NAME)
	if not id or id <= 0 then
		local join = channelFn("JoinChannelByName")
		local joinedResult = nil
		if join then
			local ok, value = pcall(join, LB.CHANNEL_NAME)
			if ok then joinedResult = value end
		end
		id = getChannelId(LB.CHANNEL_NAME)
		if (not id or id <= 0) and type(joinedResult) == "number" and joinedResult > 0 then
			id = math.floor(joinedResult)
		end
	end
	if id and id > 0 then
		rt.joined = true
		rt.channelId = id
		return id
	end
	rt.joined = true
	return false
end

function LB.LeaveServerChannel()
	local id = rt.channelId
	if not id or id <= 0 then id = getChannelId(LB.CHANNEL_NAME) end
	if id and id > 0 then
		local leave = channelFn("LeaveChannel")
		if leave then pcall(leave, id) end
	end
	rt.joined = false
	rt.channelId = nil
end

local function clearOutgoing()
	rt.queue = {}
	rt.queueHead, rt.queueTail = 1, 0
	rt.sendTimer = 0
	rt.pending = {}
	rt.pendingCount = 0
	rt.loginDelay = nil
end

function LB.OnLogout()
	clearOutgoing()
	rt.respCooldown = {}
	rt.lastRequest = {}
	rt.worldReady = false
	LB.LeaveServerChannel()
	updateTicker()
end

function LB.OnLoginWorld()
	if rt.worldReady then return end
	rt.worldReady = true
	if LB.ShareEnabled() then
		LB.JoinServerChannel()
		rt.loginDelay = LB.REQUEST_DELAY
		updateTicker()
	else
		LB.LeaveServerChannel()
		updateTicker()
	end
end

-- Play-window close: stop all leaderboard timers/queued work and leave the
-- custom channel cleanly. Reopening rejoins the channel when sharing is on
-- (the delayed login REQ burst is not repeated).
function LB.OnWindowClosed()
	clearOutgoing()
	rt.respCooldown = {}
	LB.LeaveServerChannel()
	updateTicker()
end

function LB.OnWindowOpened()
	if LB.ShareEnabled() then
		LB.JoinServerChannel()
	end
	updateTicker()
end

function LB.OnShareChanged()
	if LB.ShareEnabled() then
		LB.JoinServerChannel()
		rt.loginDelay = LB.REQUEST_DELAY
		updateTicker()
	else
		clearOutgoing()
		LB.LeaveServerChannel()
		updateTicker()
	end
	if LB.OnChanged then pcall(LB.OnChanged) end
end

function LB.RequestSync(board, force)
	if not LB.ShareEnabled() then return false, "sharing off" end
	if not validBoard(board) then return false, "bad board" end
	if board == "server" then LB.JoinServerChannel() end
	local now = nowTime()
	local last = rt.lastRequest[board]
	if not force and last and (now - last) < 1 then return false, "throttled" end
	rt.lastRequest[board] = now
	rt.reqSeq = rt.reqSeq + 1
	if rt.reqSeq > 999999999 then rt.reqSeq = 1 end
	local req = string.format("%s|%d|REQ|q%d", LB.PREFIX, LB.PROTOCOL, rt.reqSeq)
	local ok = enqueue(board, req)
	if ok then rt.stats.requests = rt.stats.requests + 1 end
	return ok
end

function LB.SendRecords(board, records)
	if not LB.ShareEnabled() then return false end
	if not validBoard(board) then return false end
	if type(records) ~= "table" or #records == 0 then return false end
	if board == "server" then LB.JoinServerChannel() end
	local _, _, cls = ownIdentity()
	local messages = LB.EncodeRecords(records, nextXferId(), cls)
	if not messages then return false end
	local queued = false
	for i = 1, #messages do
		if enqueue(board, messages[i]) then queued = true end
	end
	return queued
end

function LB.BroadcastBest(stage, diff)
	if not LB.ShareEnabled() then return false end
	stage = tonumber(stage)
	diff = LB.DifficultyIndex(diff)
	if not stage or not diff or not validStageDiff(stage, diff) then return false end
	local score, shot = LB.OwnBestForStageDiff(stage, diff)
	if score <= 0 or shot == nil then return false end
	local records = { { shot = shot, stage = stage, diff = diff, score = score } }
	local a = LB.SendRecords("guild", records)
	local b = LB.SendRecords("server", records)
	return a or b
end

function LB.OnScoreRecorded(result)
	if not result or not LB.ShareEnabled() then return false end
	if not (result.highEntry or result.pscrUpdated) then return false end
	local stage = tonumber(result.stage)
	if not stage or stage < 1 or stage > LB.MAX_STAGE then return false end
	local diff = LB.DifficultyIndex(result.difficulty)
	if not diff or not validStageDiff(stage, diff) then return false end
	return LB.BroadcastBest(stage, diff)
end

local function mergePending(senderKey, board, pg, now)
	if pg.got ~= pg.count then return false end
	local all = {}
	for i = 1, pg.count do
		local chunk = pg.chunks[i]
		if type(chunk) ~= "table" then return false end
		for j = 1, #chunk do
			all[#all + 1] = chunk[j]
			if #all > LB.MAX_TOTAL_RECORDS then return false end
		end
	end
	if #all == 0 then return false end
	local state = LB.Ensure(rawget(_G, "FlightpathTouhouDB"))
	LB.MergeRecords(state, pg.name, pg.realm, pg.class, board, all, now)
	rt.stats.merged = rt.stats.merged + 1
	rt.stats.lastBoard = board
	return true
end

local function handleAddonMessage(prefix, text, channel, sender, target, zoneChannelID, localID, channelIndex, channelName)
	if prefix ~= LB.PREFIX then return end
	rt.stats.recv = rt.stats.recv + 1
	if type(text) ~= "string" or #text == 0 or #text > LB.MAX_MESSAGE then
		rt.stats.dropped = rt.stats.dropped + 1
		return
	end
	if type(sender) ~= "string" or sender == "" or #sender > 80 then
		rt.stats.dropped = rt.stats.dropped + 1
		return
	end
	local channelType = type(channel) == "string" and channel:upper() or ""
	local board
	if channelType == "GUILD" then
		board = "guild"
	elseif channelType == "CHANNEL" then
		local okChan = false
		if type(channelName) == "string" and channelName ~= "" then
			okChan = channelName:lower() == LB.CHANNEL_NAME:lower()
		elseif type(channelIndex) == "number" and rt.channelId and rt.channelId > 0 then
			okChan = channelIndex == rt.channelId
		else
			okChan = rt.joined == true or (rt.channelId ~= nil and rt.channelId > 0)
		end
		if not okChan then
			rt.stats.dropped = rt.stats.dropped + 1
			return
		end
		board = "server"
	else
		-- PARTY and any other chat target are ignored harmlessly.
		return
	end
	local ownName, ownRealm = ownIdentity()
	local ownKey = playerKey(ownName, ownRealm)
	local rawName, rawRealm = sender:match("^([^-]+)%-(.+)$")
	if not rawName then
		rawName = sender
		rawRealm = ownRealm or ""
	end
	local senderName = cleanText(rawName, LB.MAX_NAME, nil)
	local senderRealm = cleanText(rawRealm, LB.MAX_REALM, "") or ""
	if not senderName then
		rt.stats.dropped = rt.stats.dropped + 1
		return
	end
	local senderKey = senderName:lower() .. "|" .. senderRealm:lower()
	if ownKey and senderKey == ownKey then return end

	local fields = splitPipe(text)
	if not fields or #fields < 4 then
		rt.stats.dropped = rt.stats.dropped + 1
		return
	end
	if fields[1] ~= LB.PREFIX or fields[2] ~= tostring(LB.PROTOCOL) then
		rt.stats.dropped = rt.stats.dropped + 1
		return
	end
	local kind = fields[3]
	local now = nowTime()

	if kind == "REQ" then
		if #fields ~= 4 then rt.stats.dropped = rt.stats.dropped + 1; return end
		if not parseId(fields[4]) then rt.stats.dropped = rt.stats.dropped + 1; return end
		if not LB.ShareEnabled() then return end
		local last = rt.respCooldown[senderKey]
		if last and (now - last) < LB.RESPONSE_COOLDOWN then return end
		rt.respCooldown[senderKey] = now
		local records = LB.BuildOwnRecords()
		if #records == 0 then return end
		local _, _, cls = ownIdentity()
		local messages = LB.EncodeRecords(records, nextXferId(), cls)
		if not messages then return end
		for i = 1, #messages do enqueue(board, messages[i]) end
		rt.stats.responses = rt.stats.responses + 1
		return
	elseif kind == "DATA" or kind == "CHUNK" then
		if #fields ~= 8 then rt.stats.dropped = rt.stats.dropped + 1; return end
		local xferId = parseId(fields[4])
		local seq = parseUInt(fields[5], LB.MAX_CHUNKS)
		local count = parseUInt(fields[6], LB.MAX_CHUNKS)
		local cls = cleanText(fields[7], LB.MAX_CLASS, "") or ""
		if not xferId or not seq or not count or seq < 1 or count < 1 or seq > count then
			rt.stats.dropped = rt.stats.dropped + 1
			return
		end
		local records = parseRecords(fields[8])
		if not records then rt.stats.dropped = rt.stats.dropped + 1; return end
		local pkey = senderKey .. "|" .. xferId
		local pg = rt.pending[pkey]
		if not pg then
			if rt.pendingCount >= LB.MAX_PENDING then rt.stats.dropped = rt.stats.dropped + 1; return end
			local senderPending = 0
			for _, p in pairs(rt.pending) do
				if p.senderKey == senderKey then senderPending = senderPending + 1 end
			end
			if senderPending >= 4 then rt.stats.dropped = rt.stats.dropped + 1; return end
			pg = {
				senderKey = senderKey, name = senderName, realm = senderRealm,
				class = cls, xferId = xferId, count = count, chunks = {},
				got = 0, records = 0, updated = now, board = board,
			}
			rt.pending[pkey] = pg
			rt.pendingCount = rt.pendingCount + 1
		else
			if pg.count ~= count or pg.board ~= board then
				rt.pending[pkey] = nil
				rt.pendingCount = rt.pendingCount - 1
				rt.stats.dropped = rt.stats.dropped + 1
				return
			end
			if pg.class == "" and cls ~= "" then pg.class = cls end
		end
		if pg.chunks[seq] == nil then
			pg.records = pg.records + #records
			if pg.records > LB.MAX_TOTAL_RECORDS then
				rt.pending[pkey] = nil
				rt.pendingCount = rt.pendingCount - 1
				rt.stats.dropped = rt.stats.dropped + 1
				return
			end
			pg.chunks[seq] = records
			pg.got = pg.got + 1
		end
		pg.updated = now
		updateTicker()
		return
	elseif kind == "DONE" then
		if #fields ~= 4 then rt.stats.dropped = rt.stats.dropped + 1; return end
		local xferId = parseId(fields[4])
		if not xferId then rt.stats.dropped = rt.stats.dropped + 1; return end
		local pkey = senderKey .. "|" .. xferId
		local pg = rt.pending[pkey]
		if not pg then rt.stats.dropped = rt.stats.dropped + 1; return end
		rt.pending[pkey] = nil
		rt.pendingCount = rt.pendingCount - 1
		if pg.board ~= board then rt.stats.dropped = rt.stats.dropped + 1; return end
		if mergePending(senderKey, board, pg, now) then
			if LB.OnChanged then pcall(LB.OnChanged) end
		else
			rt.stats.dropped = rt.stats.dropped + 1
		end
		updateTicker()
		return
	end
	rt.stats.dropped = rt.stats.dropped + 1
end

function LB.OnAddonMessage(prefix, text, channel, sender, ...)
	local ok = pcall(handleAddonMessage, prefix, text, channel, sender, ...)
	if not ok then
		rt.stats.dropped = rt.stats.dropped + 1
	end
end

function LB.ProcessTick(elapsed)
	elapsed = tonumber(elapsed) or 0
	if elapsed < 0 then elapsed = 0 end
	if rt.loginDelay ~= nil then
		rt.loginDelay = rt.loginDelay - elapsed
		if rt.loginDelay <= 0 then
			rt.loginDelay = nil
			if LB.ShareEnabled() then
				LB.RequestSync("guild", true)
				LB.RequestSync("server", true)
			end
		end
	end
	if rt.pendingCount > 0 then
		local now = nowTime()
		local expired = {}
		for key, pg in pairs(rt.pending) do
			if now - (pg.updated or now) > LB.REASSEMBLY_TIMEOUT then expired[#expired + 1] = key end
		end
		for i = 1, #expired do
			rt.pending[expired[i]] = nil
			rt.pendingCount = rt.pendingCount - 1
			rt.stats.dropped = rt.stats.dropped + 1
		end
	end
	local qcount = queueCount()
	if qcount > 0 then
		rt.sendTimer = rt.sendTimer + elapsed
		if rt.sendTimer >= LB.SEND_INTERVAL then
			rt.sendTimer = 0
			local item = nil
			if qcount == 1 then
				item = rt.queue[rt.queueHead]
				rt.queue = {}
				rt.queueHead, rt.queueTail = 1, 0
			else
				item = rt.queue[rt.queueHead]
				rt.queue[rt.queueHead] = nil
				rt.queueHead = rt.queueHead + 1
			end
			if item then
				local ok = apiSend(LB.PREFIX, item.text, item.target, item.channel)
				if ok then rt.stats.sent = rt.stats.sent + 1
				else rt.stats.dropped = rt.stats.dropped + 1 end
			end
		end
	else
		rt.sendTimer = 0
	end
	updateTicker()
end

function LB.Init()
	LB.RegisterPrefix()
	if not rt.frame then
		local f = CreateFrame("Frame")
		rt.frame = f
		f:RegisterEvent("CHAT_MSG_ADDON")
		f:RegisterEvent("PLAYER_LOGIN")
		f:RegisterEvent("PLAYER_ENTERING_WORLD")
		f:RegisterEvent("PLAYER_LOGOUT")
		f:SetScript("OnEvent", function(_, event, ...)
			if event == "CHAT_MSG_ADDON" then
				LB.OnAddonMessage(...)
			elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
				LB.OnLoginWorld()
			elseif event == "PLAYER_LOGOUT" then
				LB.OnLogout()
			end
		end)
		f:SetScript("OnUpdate", function(_, elapsed) LB.ProcessTick(elapsed) end)
		f:Hide()
	end
	LB.Ensure(rawget(_G, "FlightpathTouhouDB"))
end

function LB._GetStats()
	return {
		prefixRegistered = rt.prefixRegistered == true,
		sent = rt.stats.sent, recv = rt.stats.recv, dropped = rt.stats.dropped,
		requests = rt.stats.requests, responses = rt.stats.responses,
		merged = rt.stats.merged, lastBoard = rt.stats.lastBoard,
		queued = queueCount(), pending = rt.pendingCount,
		joined = rt.joined == true, channelId = rt.channelId,
		loginDelay = rt.loginDelay,
		tickerShown = rt.frame ~= nil and rt.frame:IsShown(),
	}
end

function LB._GetQueue()
	local out = {}
	for i = rt.queueHead, rt.queueTail do
		if rt.queue[i] then out[#out + 1] = rt.queue[i].text end
	end
	return out
end

function LB._GetPendingCount()
	return rt.pendingCount
end

function LB._GetTickerFrame()
	return rt.frame
end

function LB._ResetRuntimeForTests()
	clearOutgoing()
	rt.respCooldown = {}
	rt.lastRequest = {}
	rt.worldReady = false
	rt.joined = false
	rt.channelId = nil
	rt.xferSeq = 0
	rt.reqSeq = 0
	for k in pairs(rt.stats) do
		if type(rt.stats[k]) == "number" then rt.stats[k] = 0 end
	end
	rt.stats.lastBoard = nil
	updateTicker()
end

-- Register the prefix and event frame at addon load (the main bootstrap also
-- calls Init on ADDON_LOADED to ensure SavedVariables state).
LB.RegisterPrefix()
LB.Init()

return LB
