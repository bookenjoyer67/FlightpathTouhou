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
LB.MAX_MESSAGE = 255
LB.MAX_RECORDS = 500
LB.MAX_PLAYERS = 500
LB.PRUNE_SECONDS = 30 * 86400
LB.SEND_INTERVAL = 0.6
LB.SEND_JITTER = 0.1
LB.SEND_BACKOFF_MAX_LEVEL = 4
LB.LOGIN_BROADCAST_JITTER = 10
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
-- Replay verification transport/storage caps: compact base64url replay
-- payloads <= 12 KB encoded (compact v3 shrinks replays); RPL chunks use the full WoW 255-byte addon
-- message allowance with the header width computed per message; one active
-- viewer fetch; per-sender RREQ cooldown, bounded active outbound transfers,
-- bounded reassembly and a capped peer replay cache (pruned with records).
LB.MAX_XFER_ID = 16
local function replayChunkHeaderWidth(xferId, checksum, seq, count)
	return #LB.PREFIX + 1 + #tostring(LB.PROTOCOL) + 1 + 3 + 1 + #tostring(xferId) + 1
		+ #tostring(seq) + 1 + #tostring(count) + 1 + #checksum + 1
end
LB.ReplayChunkHeaderWidth = replayChunkHeaderWidth
LB.REPLAY_MAX_BYTES = 12288
-- Worst-case header: 16-char xfer id, 8-char checksum, protocol digits and
-- 2-digit seq/count (max chunks remains below 100; asserted by tests).
LB.REPLAY_CHUNK_PAYLOAD = LB.MAX_MESSAGE - replayChunkHeaderWidth("xxxxxxxxxxxxxxxx", "deadbeef", 58, 58)
LB.REPLAY_MAX_CHUNKS = math.ceil(LB.REPLAY_MAX_BYTES / LB.REPLAY_CHUNK_PAYLOAD)
LB.REPLAY_REQUEST_TIMEOUT = 30
LB.REPLAY_COOLDOWN = 45
LB.REPLAY_TRANSFER_EXPIRY = 30
LB.MAX_REPLAY_OUT = 4
LB.MAX_REPLAY_PENDING = 4
LB.MAX_CACHED_REPLAYS = 16
LB.MAX_REPLAY_CACHE_BYTES = 1024 * 1024
LB.MAX_OWN_REPLAYS = 32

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

local function peerLabel(state, key)
	local entry = type(state) == "table" and type(state.entries) == "table" and state.entries[key] or nil
	if type(entry) ~= "table" then return tostring(key or "?") end
	local name = tostring(entry.name or "?")
	local realm = entry.realm and entry.realm ~= "" and ("-" .. tostring(entry.realm)) or ""
	return name .. realm
end

local function isFinite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFinite(v) and v == math.floor(v)
end

-- 32-bit FNV-1a hex checksum implemented with exact Lua 5.1 arithmetic (no
-- bit library dependency): XOR the low byte, then multiply by 16777619 mod
-- 2^32 by splitting into 16-bit halves so products stay below 2^53.
local function bxor8(a, b)
	local r, bit = 0, 1
	for _ = 1, 8 do
		local aa, bb = a % 2, b % 2
		if aa ~= bb then r = r + bit end
		a = (a - aa) / 2
		b = (b - bb) / 2
		bit = bit * 2
	end
	return r
end

function LB.ChecksumHex(text)
	if type(text) ~= "string" then return nil end
	local h = 2166136261
	for i = 1, #text do
		local byte = string.byte(text, i)
		local lo8 = h % 256
		h = h - lo8 + bxor8(lo8, byte)
		local lo = h % 65536
		local hi = math.floor(h / 65536)
		local p = lo * 16777619
		local q = hi * 16777619 + math.floor(p / 65536)
		h = (q % 65536) * 65536 + (p % 65536)
	end
	return string.format("%08x", h)
end

local function validChecksum(text)
	return type(text) == "string" and #text == 8 and text:match("^[0-9a-f]+$") ~= nil
end
LB.ValidChecksum = validChecksum

local function validReplayChars(text)
	return type(text) == "string" and #text > 0 and text:match("^[A-Za-z0-9_-]+$") ~= nil
end

local function remoteStageExists(stage)
	return isInt(stage) and stage >= 1 and stage <= LB.MAX_STAGE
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

-- Board record keys: stages 1-7 are Arcade single-stage boards; stage 0 is
-- the Campaign whole-run board (Easy..Lunatic only, no Extra).
local function validCampaignDiff(diff)
	return isInt(diff) and diff >= 0 and diff <= 3
end
LB.ValidCampaignDiff = validCampaignDiff

local function validBoardKey(stage, diff)
	if not isInt(stage) or not isInt(diff) then return false end
	if stage == 0 then return validCampaignDiff(diff) end
	return validStageDiff(stage, diff)
end
LB.ValidBoardKey = validBoardKey

local function replayMatchesBoard(rec, stage, diff)
	if type(rec) ~= "table" or not isInt(stage) or not isInt(diff) then return false end
	if rec.difficulty ~= diff then return false end
	if stage == 0 then return rec.campaign == true end
	return rec.campaign ~= true and rec.stage == stage
end
LB.ReplayMatchesBoard = replayMatchesBoard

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
	if not validBoardKey(stage, diff) then return 0, nil end
	local best, bestShot = 0, nil
	if stage == 0 then
		if not (T.Scores and T.Scores.GetRankedCampaignBest) then return 0, nil end
		for shot = 0, 3 do
			local score = T.Scores.GetRankedCampaignBest(shot, diff) or 0
			if score > best then
				best = score
				bestShot = shot
			end
		end
	else
		if not (T.Scores and T.Scores.GetRankedStageBest) then return 0, nil end
		for shot = 0, 3 do
			local score = T.Scores.GetRankedStageBest(shot, stage, diff) or 0
			if score > best then
				best = score
				bestShot = shot
			end
		end
	end
	return best, bestShot
end

function LB.OwnBestForCampaignDiff(diff)
	return LB.OwnBestForStageDiff(0, diff)
end

local function migrateCompactToV2(enc, checksum)
	if not (T.Replay and T.Replay.DecodeCompact and T.Replay.EncodeCompact) then
		return nil, "replay invalid"
	end
	local ver = T.Replay.CompactVersion and T.Replay.CompactVersion(enc) or nil
	if ver == T.Replay.COMPACT_VERSION then return enc, checksum, false end
	if ver ~= 1 and ver ~= 2 then return nil, "replay invalid" end
	local rec = T.Replay.DecodeCompact(enc, remoteStageExists)
	if not rec then return nil, "replay invalid" end
	local newEnc = T.Replay.EncodeCompact(rec, remoteStageExists)
	if not newEnc or #newEnc < 1 or #newEnc > LB.REPLAY_MAX_BYTES then
		return nil, "unavailable"
	end
	return newEnc, LB.ChecksumHex(newEnc), true
end

local function envelopeMatchesChecksum(env, checksum)
	if type(env) ~= "table" or not validChecksum(checksum) then return false end
	return env.checksum == checksum or env.sourceChecksum == checksum
end
LB.EnvelopeMatchesChecksum = envelopeMatchesChecksum

-- Small runtime-only validation cache keyed by the encoded string reference
-- (no string copying): repeated Ensure/Query calls reuse a completed decode
-- instead of re-decoding every cached peer/own replay payload. Bounded and
-- never persisted; corrupting a payload changes its string/checksum.
local validatedEnvelopes = {}
local validatedEnvelopeCount = 0
local function rememberValidatedEnvelope(enc, checksum, stage, diff, rec)
	if validatedEnvelopes[enc] then return end
	if validatedEnvelopeCount >= 64 then
		validatedEnvelopes = {}
		validatedEnvelopeCount = 0
	end
	validatedEnvelopes[enc] = {
		checksum = checksum, stage = stage, diff = diff,
		score = rec.score, shotKey = (rec.character or 0) * 2 + (rec.shot or 0),
		ticks = rec.ticks,
	}
	validatedEnvelopeCount = validatedEnvelopeCount + 1
end
local function lookupValidatedEnvelope(enc, checksum, stage, diff)
	local c = validatedEnvelopes[enc]
	if type(c) == "table" and c.checksum == checksum and c.stage == stage and c.diff == diff then
		return c
	end
	return nil
end

-- Validate a cached peer/own replay envelope { checksum, enc, at }. Encoded
-- text must match its checksum, decode strictly, and describe the same
-- stage/diff as the record (score may differ: that is shown as a mismatch).
-- Stored v1/v2 payloads are re-encoded to current compact v3 when possible;
-- an oversize re-encode is marked unavailable cleanly.
local function sanitizeReplayEnvelope(raw, stage, diff, opts)
	if type(raw) ~= "table" then return nil, "replay invalid" end
	local origChecksum = raw.checksum
	local checksum = origChecksum
	local enc = raw.enc
	if not validChecksum(checksum) or type(enc) ~= "string" then return nil, "replay invalid" end
	if #enc < 1 or #enc > LB.REPLAY_MAX_BYTES or not validReplayChars(enc) then
		return nil, "replay invalid"
	end
	if LB.ChecksumHex(enc) ~= checksum then return nil, "checksum failed" end
	if not (T.Replay and T.Replay.DecodeCompact) then return nil, "replay invalid" end
	local newEnc, newChecksum, migrated = migrateCompactToV2(enc, checksum)
	if not newEnc then return nil, newChecksum or "replay invalid" end
	enc, checksum = newEnc, newChecksum
	local meta = lookupValidatedEnvelope(enc, checksum, stage, diff)
	if not meta then
		local rec = T.Replay.DecodeCompact(enc, remoteStageExists)
		if not rec then return nil, "replay invalid" end
		if not replayMatchesBoard(rec, stage, diff) then return nil, "replay invalid" end
		rememberValidatedEnvelope(enc, checksum, stage, diff, rec)
		meta = validatedEnvelopes[enc]
	end
	local at = raw.at
	if not isFinite(at) or at < 0 then at = 0 end
	local env = { checksum = checksum, enc = enc, at = math.floor(at) }
	if not (opts and opts.keepSourceChecksum == false) then
		if validChecksum(raw.sourceChecksum) then
			env.sourceChecksum = raw.sourceChecksum
		elseif migrated then
			env.sourceChecksum = origChecksum
		end
	end
	return env, nil, meta
end
LB.SanitizeReplayEnvelope = sanitizeReplayEnvelope

function LB.EnforceReplayLimits(state, now)
	now = now or nowTime()
	local list = {}
	local totalBytes = 0
	local checksumCounts = {}
	for key, entry in pairs(state.entries or {}) do
		for _, src in ipairs(LB.BOARDS) do
			local recs = entry[src]
			if type(recs) == "table" then
				for rk, rec in pairs(recs) do
					if type(rec) == "table" and type(rec.replay) == "table" then
						local env = rec.replay
						local size = type(env.enc) == "string" and #env.enc or 0
						totalBytes = totalBytes + size
						local ck = env.checksum
						if type(ck) == "string" then
							checksumCounts[ck] = (checksumCounts[ck] or 0) + 1
						end
						local stale = validChecksum(rec.replayChecksum)
							and not envelopeMatchesChecksum(env, rec.replayChecksum)
						list[#list + 1] = {
							rec = rec, at = (env.at or 0), size = size,
							key = key, src = src, rk = rk, checksum = ck,
							stale = stale,
						}
					end
				end
			end
		end
	end
	if #list <= LB.MAX_CACHED_REPLAYS and totalBytes <= LB.MAX_REPLAY_CACHE_BYTES then return state end
	table.sort(list, function(a, b)
		if a.stale ~= b.stale then return a.stale == true end
		if a.at ~= b.at then return a.at < b.at end
		local ar = type(a.checksum) == "string" and (checksumCounts[a.checksum] or 0) > 1 or false
		local br = type(b.checksum) == "string" and (checksumCounts[b.checksum] or 0) > 1 or false
		if ar ~= br then return ar == true end
		if a.size ~= b.size then return a.size < b.size end
		if a.key ~= b.key then return tostring(a.key) < tostring(b.key) end
		if a.src ~= b.src then return a.src < b.src end
		return tostring(a.rk) < tostring(b.rk)
	end)
	local first = list[1]
	if first then
		local label = peerLabel(state, first.key)
		local stage, diff = tostring(first.rk):match("^(%d+):(%d+)$")
		warnCap("leaderboard", string.format(
			"leaderboard replay cache is full (%d/%d replays, %d/%d bytes): new replay data will drop cached replay for %s (%s Stage %s %s). Type /reload first to write the current leaderboard cache to disk before it is overwritten.",
			#list, LB.MAX_CACHED_REPLAYS, totalBytes, LB.MAX_REPLAY_CACHE_BYTES,
			label, tostring(first.src), tostring(stage or "?"), tostring(diff or "?")))
	end
	local count = #list
	local idx = 1
	local changed = false
	while (count > LB.MAX_CACHED_REPLAYS or totalBytes > LB.MAX_REPLAY_CACHE_BYTES) and idx <= #list do
		local item = list[idx]
		idx = idx + 1
		if item.rec.replay then
			item.rec.replay = nil
			count = count - 1
			totalBytes = totalBytes - item.size
			changed = true
		end
	end
	if changed then markDirty("leaderboard") end
	return state
end

function LB.SyncOwnReplay(stage, diff)
	stage = tonumber(stage)
	diff = LB.DifficultyIndex(diff)
	if not stage or not diff or not isInt(stage) or not validBoardKey(stage, diff) then return nil end
	local state = LB.GetState()
	if type(state.ownReplays) ~= "table" then state.ownReplays = {} end
	local key = tostring(stage) .. ":" .. tostring(diff)
	local score, shot = LB.OwnBestForStageDiff(stage, diff)
	if score <= 0 or shot == nil then
		if state.ownReplays[key] ~= nil then
			state.ownReplays[key] = nil
			markDirty("leaderboard")
		end
		return nil
	end
	local ex = state.ownReplays[key]
	if ex and ex.score == score and ex.shot == shot then
		if (type(ex.enc) == "string" and validChecksum(ex.checksum)) or ex.unavailable == true then
			return ex
		end
	end
	local db = rawget(_G, "FlightpathTouhouDB")
	local list = (T.Replay and T.Replay.List and T.Replay.List(db)) or {}
	local anyMatch, unavailable = false, false
	local foundEnc, foundChecksum = nil, nil
	for i = #list, 1, -1 do
		local r = list[i]
		if type(r) == "table" and replayMatchesBoard(r, stage, diff)
			and r.practice ~= true and (tonumber(r.continues) or 0) == 0
			and ((r.character or 0) * 2 + (r.shot or 0)) == shot
			and r.score == score then
			anyMatch = true
			if r.restore ~= nil then
				unavailable = true
			else
				local enc = T.Replay.EncodeCompact and T.Replay.EncodeCompact(r, remoteStageExists) or nil
				if enc and #enc >= 1 and #enc <= LB.REPLAY_MAX_BYTES then
					foundEnc = enc
					foundChecksum = LB.ChecksumHex(enc)
					break
				else
					unavailable = true
				end
			end
		end
	end
	local now = nowTime()
	if foundEnc then
		state.ownReplays[key] = {
			score = score, shot = shot, checksum = foundChecksum,
			enc = foundEnc, updated = now,
		}
		markDirty("leaderboard")
		return state.ownReplays[key]
	elseif anyMatch or unavailable then
		state.ownReplays[key] = {
			score = score, shot = shot, unavailable = true, updated = now,
		}
		markDirty("leaderboard")
		return state.ownReplays[key]
	end
	if state.ownReplays[key] ~= nil then
		state.ownReplays[key] = nil
		markDirty("leaderboard")
	end
	return nil
end

local function ownReplayFor(stage, diff)
	local score, shot = LB.OwnBestForStageDiff(stage, diff)
	if score <= 0 or shot == nil then return nil, "none" end
	local state = LB.GetState()
	local ex = type(state.ownReplays) == "table" and state.ownReplays[tostring(stage) .. ":" .. tostring(diff)] or nil
	if type(ex) ~= "table" or ex.score ~= score or ex.shot ~= shot then return nil, "none" end
	if ex.unavailable then return nil, "unavailable" end
	if type(ex.enc) ~= "string" or #ex.enc < 1 or #ex.enc > LB.REPLAY_MAX_BYTES
		or not validChecksum(ex.checksum) then
		return nil, "replay invalid"
	end
	if LB.ChecksumHex(ex.enc) ~= ex.checksum then return nil, "checksum failed" end
	if not (T.Replay and T.Replay.DecodeCompact) then return nil, "replay invalid" end
	local rec = T.Replay.DecodeCompact(ex.enc, remoteStageExists)
	if not rec or not replayMatchesBoard(rec, stage, diff)
		or rec.score ~= score or ((rec.character or 0) * 2 + (rec.shot or 0)) ~= shot then
		return nil, "replay invalid"
	end
	return rec, "available", ex.checksum
end

function LB.GetOwnReplayFor(stage, diff)
	stage = tonumber(stage)
	diff = LB.DifficultyIndex(diff)
	if not stage or not diff or not isInt(stage) or not validBoardKey(stage, diff) then
		return nil, "none"
	end
	LB.SyncOwnReplay(stage, diff)
	return ownReplayFor(stage, diff)
end

function LB.GetPeerReplayFor(board, key, stage, diff)
	if not validBoard(board) or type(key) ~= "string" then return nil, "none" end
	if not isInt(stage) or not isInt(diff) or not validBoardKey(stage, diff) then return nil, "none" end
	local state = LB.GetState()
	local entry = state.entries[key]
	local recs = type(entry) == "table" and entry[board] or nil
	local rec = type(recs) == "table" and recs[tostring(stage) .. ":" .. tostring(diff)] or nil
	if type(rec) ~= "table" then return nil, "none" end
	if rec.replayError and not rec.replay then return nil, rec.replayError end
	if type(rec.replay) == "table" then
		local checksum = rec.replay.checksum
		local enc = rec.replay.enc
		if not validChecksum(checksum) or type(enc) ~= "string" or #enc < 1
			or #enc > LB.REPLAY_MAX_BYTES or not validReplayChars(enc) then
			return nil, "replay invalid"
		end
		if LB.ChecksumHex(enc) ~= checksum then return nil, "checksum failed" end
		if not (T.Replay and T.Replay.DecodeCompact) then return nil, "replay invalid" end
		local decoded = T.Replay.DecodeCompact(enc, remoteStageExists)
		if not decoded or not replayMatchesBoard(decoded, stage, diff) then
			return nil, "replay invalid"
		end
		return decoded, "available", checksum
	end
	if validChecksum(rec.replayChecksum) then return nil, "remote", rec.replayChecksum end
	return nil, "none"
end

function LB.BuildOwnRecords()
	local out = {}
	for stage = 1, LB.MAX_STAGE do
		local firstDiff, lastDiff = 0, 3
		if stage == 7 then firstDiff, lastDiff = 4, 4 end
		for diff = firstDiff, lastDiff do
			local score, shot = LB.OwnBestForStageDiff(stage, diff)
			if score > 0 and shot ~= nil then
				local ex = LB.SyncOwnReplay(stage, diff)
				local rec = { shot = shot, stage = stage, diff = diff, score = score }
				if ex and ex.score == score and ex.shot == shot and type(ex.enc) == "string"
					and validChecksum(ex.checksum) then
					rec.replayChecksum = ex.checksum
				end
				out[#out + 1] = rec
			end
		end
	end
	for diff = 0, 3 do
		local score, shot = LB.OwnBestForStageDiff(0, diff)
		if score > 0 and shot ~= nil then
			local ex = LB.SyncOwnReplay(0, diff)
			local rec = { shot = shot, stage = 0, diff = diff, score = score, campaign = true }
			if ex and ex.score == score and ex.shot == shot and type(ex.enc) == "string"
				and validChecksum(ex.checksum) then
				rec.replayChecksum = ex.checksum
			end
			out[#out + 1] = rec
		end
	end
	return out
end

function LB.OnReplayAdded(record)
	if type(record) ~= "table" then return nil end
	if record.practice == true or (tonumber(record.continues) or 0) > 0 then return nil end
	local stage = record.campaign == true and 0 or tonumber(record.stage)
	local diff = LB.DifficultyIndex(record.difficulty)
	if not stage or not diff or not validBoardKey(stage, diff) then return nil end
	return LB.SyncOwnReplay(stage, diff)
end

local function sanitizeRecord(raw, stage, diff)
	if type(raw) ~= "table" then return nil end
	local score = raw.score
	if not isInt(score) or score <= 0 or score > LB.MAX_SCORE then return nil end
	local shot = raw.shot
	if not isInt(shot) or shot < 0 or shot > 3 then shot = 0 end
	local updated = raw.updated
	if not isFinite(updated) or updated < 0 then updated = 0 end
	local out = { score = score, shot = math.floor(shot), updated = math.floor(updated) }
	if validChecksum(raw.replayChecksum) then out.replayChecksum = raw.replayChecksum end
	if raw.replay ~= nil then
		local envelope, err = sanitizeReplayEnvelope(raw.replay, stage, diff)
		if envelope then out.replay = envelope
		else out.replayError = err or "replay invalid" end
	elseif raw.replayError == "checksum failed" or raw.replayError == "replay invalid"
		or raw.replayError == "unavailable" then
		out.replayError = raw.replayError
	end
	return out
end

local function sanitizeBoardRecords(raw, now)
	local out = {}
	if type(raw) ~= "table" then return out end
	local cutoff = now > 0 and (now - LB.PRUNE_SECONDS) or nil
	for key, rec in pairs(raw) do
		if type(key) == "string" then
			local s, d = key:match("^(%d+):(%d+)$")
			local stage, diff = tonumber(s), tonumber(d)
			if stage and diff and validBoardKey(stage, diff) then
				local r = sanitizeRecord(rec, stage, diff)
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
	local changed = false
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
							changed = true
						else
							total = total + 1
						end
					end
				end
			end
			if total == 0 then state.entries[key] = nil; changed = true end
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
		local dropN = #list - LB.MAX_RECORDS
		local first = list[1]
		if first then
			local label = tostring(first.entry.name or "?")
			if first.entry.realm and first.entry.realm ~= "" then label = label .. "-" .. tostring(first.entry.realm) end
			local stage, diff = tostring(first.rk):match("^(%d+):(%d+)$")
			warnCap("leaderboard", string.format(
				"leaderboard cache is full (%d/%d records): adding new data will drop oldest cached record %s (%s Stage %s %s)%s. Type /reload first to write the current leaderboard cache to disk before it is overwritten.",
				#list, LB.MAX_RECORDS, label, tostring(first.src), tostring(stage or "?"), tostring(diff or "?"),
				dropN > 1 and (" and " .. tostring(dropN - 1) .. " more") or ""))
		end
		for i = 1, dropN do
			local item = list[i]
			if item.entry[item.src] then item.entry[item.src][item.rk] = nil; changed = true end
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
	for i = 1, #empty do state.entries[empty[i]] = nil; changed = true end
	local entries = {}
	for key, entry in pairs(state.entries) do entries[#entries + 1] = { key = key, entry = entry } end
	if #entries > LB.MAX_PLAYERS then
		table.sort(entries, function(a, b)
			local au, bu = a.entry.updated or 0, b.entry.updated or 0
			if au ~= bu then return au < bu end
			return tostring(a.key) < tostring(b.key)
		end)
		local dropN = #entries - LB.MAX_PLAYERS
		local first = entries[1]
		if first and first.entry then
			local label = tostring(first.entry.name or first.key or "?")
			if first.entry.realm and first.entry.realm ~= "" then label = label .. "-" .. tostring(first.entry.realm) end
			warnCap("leaderboard", string.format(
				"leaderboard cache is full (%d/%d players): adding new data will drop oldest cached player %s%s. Type /reload first to write the current leaderboard cache to disk before it is overwritten.",
				#entries, LB.MAX_PLAYERS, label,
				dropN > 1 and (" and " .. tostring(dropN - 1) .. " more") or ""))
		end
		for i = 1, dropN do
			state.entries[entries[i].key] = nil
			changed = true
		end
	end
	if changed then markDirty("leaderboard") end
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
		ownReplays = {},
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
									local kept = { score = r.score, shot = r.shot, stage = r.stage, diff = r.diff, updated = r.updated }
									if r.replayChecksum then kept.replayChecksum = r.replayChecksum end
									if r.replay then kept.replay = r.replay end
									if r.replayError then kept.replayError = r.replayError end
									if ex and ex.replay and r.score == ex.score
										and (not kept.replay)
										and envelopeMatchesChecksum(ex.replay, kept.replayChecksum) then
										kept.replay = ex.replay
										kept.replayError = nil
									end
									target[src][rk] = kept
								end
								if r.updated > target.updated then target.updated = r.updated end
							end
						end
					end
				end
			end
		end
		local rawOwn = type(raw.ownReplays) == "table" and raw.ownReplays or nil
		if rawOwn then
			local count = 0
			for key, entry in pairs(rawOwn) do
				count = count + 1
				if count > LB.MAX_OWN_REPLAYS * 4 then break end
				if type(key) == "string" and type(entry) == "table" then
					local s, d = key:match("^(%d+):(%d+)$")
					local stage, diff = tonumber(s), tonumber(d)
					if stage and diff and validBoardKey(stage, diff)
						and isInt(entry.score) and entry.score > 0 and entry.score <= LB.MAX_SCORE
						and isInt(entry.shot) and entry.shot >= 0 and entry.shot <= 3 then
						local clean = { score = entry.score, shot = entry.shot }
						if isFinite(entry.updated) and entry.updated >= 0 then clean.updated = math.floor(entry.updated) else clean.updated = 0 end
						if entry.unavailable == true then
							clean.unavailable = true
							state.ownReplays[key] = clean
						else
							local envelope, verr, meta = sanitizeReplayEnvelope({
								checksum = entry.checksum, enc = entry.enc, at = entry.updated,
							}, stage, diff, { keepSourceChecksum = false })
							if envelope then
								if meta and meta.score == clean.score and meta.stage == stage
									and meta.diff == diff and meta.shotKey == clean.shot then
									clean.checksum = envelope.checksum
									clean.enc = envelope.enc
									state.ownReplays[key] = clean
								end
							elseif verr == "unavailable" then
								clean.unavailable = true
								state.ownReplays[key] = clean
							end
						end
					end
				end
			end
		end
	end
	LB.EnforceLimits(state, now)
	LB.EnforceReplayLimits(state, now)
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
			and validBoardKey(r.stage, r.diff) and isInt(r.shot) and r.shot >= 0 and r.shot <= 3 then
			local rk = tostring(r.stage) .. ":" .. tostring(r.diff)
			local ex = recs[rk]
			local rc = validChecksum(r.replayChecksum) and r.replayChecksum or nil
			if ex then
				if r.score > ex.score then
					ex.score = math.floor(r.score)
					ex.shot = math.floor(r.shot)
					ex.replay = nil
					ex.replayError = nil
					ex.replayChecksum = rc
					ex.updated = now
					merged = merged + 1
				elseif r.score == ex.score then
					if rc and ex.replayChecksum ~= rc then
						ex.replayChecksum = rc
						if not (ex.replay and envelopeMatchesChecksum(ex.replay, rc)) then
							ex.replay = nil
							ex.replayError = nil
						end
					elseif rc and not ex.replayChecksum then
						ex.replayChecksum = rc
					end
				end
				ex.updated = now
				if ex.updated < now then ex.updated = now end
			else
				local entry = {
					score = math.floor(r.score), shot = math.floor(r.shot),
					stage = math.floor(r.stage), diff = math.floor(r.diff), updated = now,
				}
				if rc then entry.replayChecksum = rc end
				recs[rk] = entry
				merged = merged + 1
			end
		end
	end
	state.lastSync[board] = now
	LB.EnforceLimits(state, now)
	LB.EnforceReplayLimits(state, now)
	markDirty("leaderboard")
	return merged
end

function LB.Query(opts)
	opts = opts or {}
	local board = validBoard(opts.board) and opts.board or "guild"
	local stage = tonumber(opts.stage) or 1
	if opts.campaign == true then stage = 0 end
	if not isInt(stage) or stage < 0 or stage > LB.MAX_STAGE then stage = 1 end
	local campaign = stage == 0
	local diff = LB.DifficultyIndex(opts.difficulty)
	if diff == nil then diff = (stage == 7) and 4 or 1 end
	if not validBoardKey(stage, diff) then
		if stage == 7 then diff = 4 elseif diff == 4 then diff = 1 end
		if stage == 0 and diff == 4 then diff = 1 end
		if not validBoardKey(stage, diff) then return {
			board = board, stage = stage, difficulty = diff, campaign = campaign,
			rows = {}, total = 0,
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
			local replayState, replayChecksum = "none", nil
			if type(rec.replay) == "table" and type(rec.replay.enc) == "string" then
				replayState = "available"
				replayChecksum = rec.replay.checksum
			elseif rec.replayError then
				replayState = rec.replayError
				replayChecksum = rec.replayChecksum
			elseif validChecksum(rec.replayChecksum) then
				replayState = "remote"
				replayChecksum = rec.replayChecksum
			end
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
				replayState = replayState,
				replayChecksum = replayChecksum,
			}
		end
	end
	local ownName, ownRealm, ownClass = ownIdentity()
	local ownScore, ownShot = LB.OwnBestForStageDiff(stage, diff)
	if ownScore > 0 and ownShot ~= nil then
		local ownKey = playerKey(ownName, ownRealm) or (ownName:lower() .. "|" .. ownRealm:lower())
		local replayState, replayChecksum = "none", nil
		local ownRep = type(state.ownReplays) == "table" and state.ownReplays[rk] or nil
		if type(ownRep) == "table" and ownRep.score == ownScore and ownRep.shot == ownShot then
			if type(ownRep.enc) == "string" and validChecksum(ownRep.checksum) then
				replayState = "available"
				replayChecksum = ownRep.checksum
			elseif ownRep.unavailable == true then
				replayState = "unavailable"
			end
		end
		rows[#rows + 1] = {
			key = ownKey,
			name = ownName,
			realm = ownRealm,
			displayName = ownRealm ~= "" and (ownName .. "-" .. ownRealm) or ownName,
			class = ownClass,
			shot = ownShot,
			shotName = LB.SHOT_NAMES[ownShot + 1] or "ReimuA",
			score = ownScore,
			updated = now,
			isOwn = true,
			replayState = replayState,
			replayChecksum = replayChecksum,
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
		board = board, stage = stage, campaign = campaign, difficulty = diff,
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
		local parts = splitSep(token, ",", 5)
		if not parts or (#parts ~= 4 and #parts ~= 5) then return nil end
		local shot = parseUInt(parts[1], 3)
		local stage = parseUInt(parts[2], LB.MAX_STAGE)
		local diff = parseUInt(parts[3], LB.MAX_DIFF)
		local score = parseUInt(parts[4], LB.MAX_SCORE)
		if not shot or not stage or not diff or not score or score <= 0 then return nil end
		if not validBoardKey(stage, diff) then return nil end
		local rec = { shot = shot, stage = stage, diff = diff, score = score }
		if #parts == 5 then
			if not validChecksum(parts[5]) then return nil end
			rec.replayChecksum = parts[5]
		end
		records[#records + 1] = rec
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
			and validBoardKey(r.stage, r.diff) and isInt(r.score) and r.score > 0 and r.score <= LB.MAX_SCORE then
			local token = string.format("%d,%d,%d,%d", r.shot, r.stage, r.diff, r.score)
			if validChecksum(r.replayChecksum) then token = token .. "," .. r.replayChecksum end
			current[#current + 1] = token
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
local function newQueue()
	return { items = {}, head = 1, tail = 0 }
end

local rt = {
	prefixRegistered = false,
	frame = nil,
	queues = { normal = newQueue(), prio = newQueue() },
	sendTimer = 0,
	sendWait = LB.SEND_INTERVAL,
	sendBackoff = 0,
	sendFailures = 0,
	sendSuccesses = 0,
	lastSendInterval = LB.SEND_INTERVAL,
	lastSendOk = nil,
	lastSendReason = nil,
	jitterSeed = 1234567,
	pending = {},
	pendingCount = 0,
	replayPending = {},
	replayPendingCount = 0,
	replayWaiting = {},
	replayCooldown = {},
	replayReqCooldown = {},
	replayOut = {},
	replayOutList = {},
	replayOutLast = nil,
	replayFailures = {},
	lastBroadcast = {},
	xferSeq = 0,
	reqSeq = 0,
	replayReqSeq = 0,
	respCooldown = {},
	lastRequest = {},
	loginDelay = nil,
	loginBroadcastDelay = nil,
	worldReady = false,
	joined = false,
	channelId = nil,
	stats = {
		sent = 0, recv = 0, dropped = 0, requests = 0,
		responses = 0, merged = 0, lastBoard = nil,
		replayRequests = 0, replaysSent = 0, replaysRecv = 0,
		replaysStored = 0, replayChunksSent = 0, replayDropped = 0,
		replayTimeouts = 0, replayAbandoned = 0, replayChecksumFail = 0,
		replayCancelled = 0, sendFailed = 0,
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
	local ok, res, extra
	if cc and type(cc.SendAddonMessage) == "function" then
		ok, res, extra = pcall(cc.SendAddonMessage, prefix, text, chatType, target)
	else
		local fn = rawget(_G, "SendAddonMessage")
		if type(fn) ~= "function" then return false, "unavailable" end
		ok, res, extra = pcall(fn, prefix, text, chatType, target)
	end
	if not ok then return false, "error" end
	if res == false then return false, "rejected" end
	if type(res) == "string" and res ~= "" then return false, "throttled" end
	if type(extra) == "string" and extra ~= "" then return false, "throttled" end
	return true, res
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

local function qLen(q)
	if q.tail < q.head then return 0 end
	return q.tail - q.head + 1
end

local function qPush(q, item)
	if qLen(q) == 0 then
		q.items = {}
		q.head, q.tail = 1, 0
	end
	q.tail = q.tail + 1
	q.items[q.tail] = item
end

local function qPop(q)
	if qLen(q) == 0 then return nil end
	local item = q.items[q.head]
	q.items[q.head] = nil
	if q.head == q.tail then
		q.items = {}
		q.head, q.tail = 1, 0
	else
		q.head = q.head + 1
	end
	return item
end

local function normalCount() return qLen(rt.queues.normal) end
local function prioCount() return qLen(rt.queues.prio) end
local function queueCount() return normalCount() + prioCount() end
local function hasWork() return queueCount() > 0 or #rt.replayOutList > 0 end

-- Runtime PRNG for deterministic bounded jitter (small send pacing jitter and
-- the 0-10 s initial login best-broadcast spread).
local function nextRandom()
	rt.jitterSeed = (rt.jitterSeed * 1103515245 + 12345) % 2147483648
	return rt.jitterSeed / 2147483648
end

local function nextSendInterval()
	local base = LB.SEND_INTERVAL * (2 ^ rt.sendBackoff)
	local factor = 1 + (nextRandom() * 2 - 1) * LB.SEND_JITTER
	return base * factor
end

local function wakeSend()
	if not hasWork() then return end
	if rt.sendBackoff == 0 then
		if rt.sendWait < LB.SEND_INTERVAL then rt.sendWait = LB.SEND_INTERVAL end
		rt.sendTimer = rt.sendWait
	else
		rt.sendWait = nextSendInterval()
		rt.sendTimer = 0
	end
end

local function updateTicker()
	if not rt.frame then return end
	if queueCount() > 0 or rt.pendingCount > 0 or rt.replayPendingCount > 0
		or rt.loginDelay ~= nil or rt.loginBroadcastDelay ~= nil
		or next(rt.replayWaiting) ~= nil or #rt.replayOutList > 0 then
		if not rt.frame:IsShown() then rt.frame:Show() end
	else
		if rt.frame:IsShown() then rt.frame:Hide() end
	end
end

local function enqueue(board, text, priority, meta)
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
	local wasIdle = not hasWork()
	local q = priority and rt.queues.prio or rt.queues.normal
	qPush(q, {
		board = board, target = target, channel = channelArg, text = text,
		priority = priority == true, meta = meta,
	})
	if wasIdle then wakeSend() end
	updateTicker()
	return true
end

local function nextXferId()
	rt.xferSeq = rt.xferSeq + 1
	if rt.xferSeq > 999999999 then rt.xferSeq = 1 end
	return "x" .. tostring(rt.xferSeq)
end

local function nextReplayReqId()
	rt.replayReqSeq = rt.replayReqSeq + 1
	if rt.replayReqSeq > 999999999 then rt.replayReqSeq = 1 end
	return "r" .. tostring(rt.replayReqSeq)
end

local function queueSpace()
	return LB.MAX_QUEUE - queueCount()
end

function LB.ReplayChunkCapacity(xferId, checksum, seq, count)
	if type(xferId) ~= "string" or not validChecksum(checksum) then return nil end
	if type(seq) ~= "number" or type(count) ~= "number" then return nil end
	local header = replayChunkHeaderWidth(xferId, checksum, seq, count)
	local cap = LB.MAX_MESSAGE - header
	if cap < 1 then return nil end
	return cap
end

-- Build one bounded RPL addon message with the real header width:
-- FPTT|<proto>|RPL|<xferId>|<seq>|<count>|<fnv8>|<payload>
function LB.EncodeReplayChunk(encoded, checksum, xferId, seq, count)
	if type(encoded) ~= "string" or #encoded < 1 or #encoded > LB.REPLAY_MAX_BYTES then
		return nil, "replay too large or empty"
	end
	if not validReplayChars(encoded) then return nil, "invalid replay payload" end
	if not validChecksum(checksum) then return nil, "invalid checksum" end
	if type(xferId) ~= "string" or not parseId(xferId) then return nil, "invalid xfer id" end
	if not isInt(seq) or not isInt(count) or count < 1 or count > LB.REPLAY_MAX_CHUNKS
		or seq < 1 or seq > count then
		return nil, "invalid chunk position"
	end
	local headerWidth = replayChunkHeaderWidth(xferId, checksum, seq, count)
	local capacity = LB.MAX_MESSAGE - headerWidth
	if capacity < 1 then return nil, "chunk header too large" end
	local first = (seq - 1) * LB.REPLAY_CHUNK_PAYLOAD + 1
	local last = math.min(#encoded, first + LB.REPLAY_CHUNK_PAYLOAD - 1)
	local payload = encoded:sub(first, last)
	if #payload > capacity then return nil, "chunk too large" end
	local header = string.format("%s|%d|RPL|%s|%d|%d|%s|",
		LB.PREFIX, LB.PROTOCOL, xferId, seq, count, checksum)
	if #header ~= headerWidth then return nil, "chunk header mismatch" end
	local msg = header .. payload
	if #msg > LB.MAX_MESSAGE then return nil, "chunk too large" end
	return msg
end

-- Split a compact ASCII replay payload into bounded RPL addon messages
-- (full message <= 255 bytes including the computed header).
function LB.EncodeReplayChunks(encoded, checksum, xferId)
	if type(encoded) ~= "string" or #encoded < 1 or #encoded > LB.REPLAY_MAX_BYTES then
		return nil, "replay too large or empty"
	end
	if not validReplayChars(encoded) then return nil, "invalid replay payload" end
	if not validChecksum(checksum) then return nil, "invalid checksum" end
	if type(xferId) ~= "string" or not parseId(xferId) then return nil, "invalid xfer id" end
	local count = math.ceil(#encoded / LB.REPLAY_CHUNK_PAYLOAD)
	if count < 1 or count > LB.REPLAY_MAX_CHUNKS then return nil, "too many chunks" end
	local messages = {}
	for seq = 1, count do
		local msg, err = LB.EncodeReplayChunk(encoded, checksum, xferId, seq, count)
		if not msg then return nil, err or "chunk too large" end
		messages[seq] = msg
	end
	return messages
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

local function removeReplayOut(senderKey)
	if rt.replayOut[senderKey] then rt.replayOut[senderKey] = nil end
	for i = 1, #rt.replayOutList do
		if rt.replayOutList[i] == senderKey then
			table.remove(rt.replayOutList, i)
			break
		end
	end
	if rt.replayOutLast == senderKey then rt.replayOutLast = nil end
end

local function clearOutgoing()
	rt.queues.normal = newQueue()
	rt.queues.prio = newQueue()
	rt.sendTimer = 0
	rt.sendWait = LB.SEND_INTERVAL
	rt.sendBackoff = 0
	rt.lastSendInterval = LB.SEND_INTERVAL
	rt.lastSendOk = nil
	rt.lastSendReason = nil
	rt.pending = {}
	rt.pendingCount = 0
	rt.replayPending = {}
	rt.replayPendingCount = 0
	rt.replayWaiting = {}
	rt.replayCooldown = {}
	rt.replayReqCooldown = {}
	rt.replayOut = {}
	rt.replayOutList = {}
	rt.replayOutLast = nil
	rt.replayFailures = {}
	rt.loginDelay = nil
	rt.loginBroadcastDelay = nil
end

local function hasOwnBestRecords()
	for stage = 1, LB.MAX_STAGE do
		local firstDiff, lastDiff = 0, 3
		if stage == 7 then firstDiff, lastDiff = 4, 4 end
		for diff = firstDiff, lastDiff do
			local score, shot = LB.OwnBestForStageDiff(stage, diff)
			if score > 0 and shot ~= nil then return true end
		end
	end
	for diff = 0, 3 do
		local score, shot = LB.OwnBestForStageDiff(0, diff)
		if score > 0 and shot ~= nil then return true end
	end
	return false
end

function LB.OnLogout()
	clearOutgoing()
	rt.lastBroadcast = {}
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
		if hasOwnBestRecords() then
			rt.loginBroadcastDelay = nextRandom() * LB.LOGIN_BROADCAST_JITTER
		end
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
		if hasOwnBestRecords() then
			rt.loginBroadcastDelay = nextRandom() * LB.LOGIN_BROADCAST_JITTER
		end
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

local function recordSignatureModified(stage, diff, rec, now)
	local key = tostring(stage) .. ":" .. tostring(diff)
	rt.lastBroadcast[key] = {
		score = rec.score, shot = rec.shot, checksum = rec.replayChecksum,
		at = now or nowTime(),
	}
end

function LB.BroadcastAllBest(force)
	if not LB.ShareEnabled() then return false end
	local records = LB.BuildOwnRecords()
	if #records == 0 then return false end
	local picked = {}
	for i = 1, #records do
		local r = records[i]
		local key = tostring(r.stage) .. ":" .. tostring(r.diff)
		local last = rt.lastBroadcast[key]
		if force or not last or r.score > last.score then
			picked[#picked + 1] = r
		end
	end
	if #picked == 0 then return false end
	local a = LB.SendRecords("guild", picked)
	local b = LB.SendRecords("server", picked)
	if a or b then
		local now = nowTime()
		for i = 1, #picked do
			recordSignatureModified(picked[i].stage, picked[i].diff, picked[i], now)
		end
	end
	return a or b
end

function LB.BroadcastBest(stage, diff, force)
	if not LB.ShareEnabled() then return false end
	stage = tonumber(stage)
	diff = LB.DifficultyIndex(diff)
	if not stage or not diff or not validBoardKey(stage, diff) then return false end
	local score, shot = LB.OwnBestForStageDiff(stage, diff)
	if score <= 0 or shot == nil then return false end
	local key = tostring(stage) .. ":" .. tostring(diff)
	local last = rt.lastBroadcast[key]
	if not force and last and last.score >= score then return false, "unchanged" end
	local own = LB.SyncOwnReplay(stage, diff)
	local rec = { shot = shot, stage = stage, diff = diff, score = score }
	if own and own.score == score and own.shot == shot and type(own.enc) == "string"
		and validChecksum(own.checksum) then
		rec.replayChecksum = own.checksum
	end
	local records = { rec }
	local a = LB.SendRecords("guild", records)
	local b = LB.SendRecords("server", records)
	if a or b then recordSignatureModified(stage, diff, rec) end
	return a or b
end

function LB.OnScoreRecorded(result)
	if not result or not LB.ShareEnabled() then return false end
	-- Practice runs only update the per-stage practice best (pscr) and can
	-- never rank or broadcast on the public leaderboard.
	if result.practice == true or result.continued == true or result.disqualified == true then return false end
	if not result.highEntry then return false end
	local stage = result.campaign == true and 0 or tonumber(result.stage)
	if not stage or stage < 0 or stage > LB.MAX_STAGE then return false end
	local diff = LB.DifficultyIndex(result.difficulty)
	if not diff or not validBoardKey(stage, diff) then return false end
	local best, shot = LB.OwnBestForStageDiff(stage, diff)
	if best <= 0 or shot == nil then return false end
	-- Only broadcast when the run improved (or matched) the stage/diff best;
	-- non-improving top-10 entries do not re-broadcast the old best.
	if type(result.score) == "number" and result.score < best then return false end
	LB.SyncOwnReplay(stage, diff)
	return LB.BroadcastBest(stage, diff)
end

local function failureKey(board, key, stage, diff)
	return tostring(board) .. "|" .. tostring(key) .. "|" .. tostring(stage) .. ":" .. tostring(diff)
end

local function failureLabel(reason)
	if reason == "checksum" or reason == "checksum failed" then return "checksum failed" end
	if reason == "oversize" or reason == "replay too large" then return "replay too large" end
	if reason == "timeout" then return "timeout" end
	if reason == "cancelled" then return "cancelled" end
	if reason == "invalid" or reason == "incomplete" or reason == "mismatch"
		or reason == "replay invalid" then
		return "replay invalid"
	end
	return tostring(reason or "failed")
end

local function setFetchFailure(board, key, stage, diff, reason, now)
	if not validBoard(board) or type(key) ~= "string" then return end
	rt.replayFailures[failureKey(board, key, stage, diff)] = {
		reason = failureLabel(reason), raw = reason, at = now or nowTime(),
	}
end

function LB.GetReplayFailure(board, key, stage, diff)
	if not validBoard(board) or type(key) ~= "string"
		or not isInt(stage) or not isInt(diff) or not validBoardKey(stage, diff) then
		return nil
	end
	local f = rt.replayFailures[failureKey(board, key, stage, diff)]
	if type(f) == "table" then return f.reason, f.at end
	return nil
end

function LB.GetReplayFetchState()
	local now = nowTime()
	local activeKey, wait = nil, nil
	for key, w in pairs(rt.replayWaiting) do
		if type(w) == "table" and (now - (w.at or now)) <= LB.REPLAY_REQUEST_TIMEOUT then
			activeKey, wait = key, w
			break
		end
	end
	if not wait then return { active = false } end
	local pg = nil
	for _, p in pairs(rt.replayPending) do
		if p.senderKey == activeKey then pg = p; break end
	end
	return {
		active = true, key = activeKey, name = wait.name, realm = wait.realm,
		board = wait.board, stage = wait.stage, diff = wait.diff,
		reqId = wait.reqId, at = wait.at,
		got = pg and pg.got or wait.got or 0,
		count = pg and pg.count or wait.count or 0,
		bytes = pg and pg.bytes or wait.bytes or 0,
		receiving = pg ~= nil,
	}
end

-- Cancel the single active viewer replay fetch (waiting request and/or
-- partial reassembly). The failed target gets a retryable cancelled marker.
function LB.CancelReplayFetch()
	local now = nowTime()
	local cancelled = false
	local pkeys = {}
	for pkey, pg in pairs(rt.replayPending) do
		if type(pg) == "table" then
			setFetchFailure(pg.board, pg.senderKey, pg.stage, pg.diff, "cancelled", now)
			if pg.senderKey then rt.replayWaiting[pg.senderKey] = nil end
		end
		pkeys[#pkeys + 1] = pkey
	end
	for i = 1, #pkeys do
		rt.replayPending[pkeys[i]] = nil
		rt.replayPendingCount = rt.replayPendingCount - 1
		cancelled = true
	end
	local wkeys = {}
	for key, wait in pairs(rt.replayWaiting) do
		if type(wait) == "table" then
			setFetchFailure(wait.board, key, wait.stage, wait.diff, "cancelled", now)
			cancelled = true
		end
		wkeys[#wkeys + 1] = key
	end
	for i = 1, #wkeys do rt.replayWaiting[wkeys[i]] = nil end
	if cancelled then
		rt.stats.replayCancelled = rt.stats.replayCancelled + 1
		if LB.OnChanged then pcall(LB.OnChanged) end
	end
	updateTicker()
	return cancelled
end

-- Ask a peer (by name/realm) for the compact replay attached to their
-- stage/difficulty best. Only one viewer fetch may be active at a time;
-- requests are throttled/queued through the normal outgoing ticker and only
-- accepted back while the request is live.
function LB.RequestReplay(board, name, realm, stage, diff, force)
	if not LB.ShareEnabled() then return false, "sharing off" end
	if not validBoard(board) then return false, "bad board" end
	local targetName = cleanText(name, LB.MAX_NAME, nil)
	if not targetName then return false, "bad target" end
	local targetRealm = cleanText(realm, LB.MAX_REALM, "") or ""
	stage = tonumber(stage)
	diff = LB.DifficultyIndex(diff)
	if not stage or not diff or not isInt(stage) or not validBoardKey(stage, diff) then
		return false, "bad stage"
	end
	local now = nowTime()
	local targetKey = targetName:lower() .. "|" .. targetRealm:lower()
	local staleWaiting = {}
	for key, wait in pairs(rt.replayWaiting) do
		if now - (wait.at or now) > LB.REPLAY_REQUEST_TIMEOUT then
			staleWaiting[#staleWaiting + 1] = key
		end
	end
	for i = 1, #staleWaiting do rt.replayWaiting[staleWaiting[i]] = nil end
	local waiting = rt.replayWaiting[targetKey]
	if waiting and (now - (waiting.at or now)) <= LB.REPLAY_REQUEST_TIMEOUT then
		return false, "already pending"
	end
	for key in pairs(rt.replayWaiting) do
		if key ~= targetKey then return false, "fetch busy" end
	end
	if rt.replayPendingCount > 0 then return false, "fetch busy" end
	local last = rt.replayReqCooldown[targetKey]
	if not force and last and (now - last) < 1 then return false, "throttled" end
	if board == "server" then LB.JoinServerChannel() end
	local reqId = nextReplayReqId()
	local msg = string.format("%s|%d|RREQ|%s|%s|%s|%d|%d",
		LB.PREFIX, LB.PROTOCOL, reqId, targetName, targetRealm, stage, diff)
	if not enqueue(board, msg) then return false, "queue full" end
	rt.replayReqCooldown[targetKey] = now
	rt.replayWaiting[targetKey] = {
		name = targetName, realm = targetRealm, stage = stage, diff = diff,
		board = board, at = now, reqId = reqId,
		got = 0, count = 0, bytes = 0, state = "requesting",
	}
	rt.replayFailures[failureKey(board, targetKey, stage, diff)] = nil
	rt.stats.replayRequests = rt.stats.replayRequests + 1
	if LB.OnChanged then pcall(LB.OnChanged) end
	return true, nil, reqId
end

-- Create one active outbound replay transfer for one requester. Chunks are
-- produced lazily in round-robin order by the send loop (never all queued at
-- once) so one requester cannot flood the outgoing queue.
local function serveOwnReplay(board, senderKey, stage, diff)
	if rt.replayOut[senderKey] then return false, "active transfer" end
	if #rt.replayOutList >= LB.MAX_REPLAY_OUT then
		rt.stats.replayAbandoned = rt.stats.replayAbandoned + 1
		return false, "busy"
	end
	local rec, state = LB.GetOwnReplayFor(stage, diff)
	if rec then
		local st = LB.GetState()
		local ex = type(st.ownReplays) == "table" and st.ownReplays[tostring(stage) .. ":" .. tostring(diff)] or nil
		if ex and ex.score == rec.score and ex.shot ~= nil and type(ex.enc) == "string"
			and validChecksum(ex.checksum) then
			local enc, checksum = ex.enc, ex.checksum
			local count = math.ceil(#enc / LB.REPLAY_CHUNK_PAYLOAD)
			if count >= 1 and count <= LB.REPLAY_MAX_CHUNKS then
				local xferId = nextXferId()
				local probe = LB.EncodeReplayChunk(enc, checksum, xferId, 1, count)
				if probe then
					local idle = not hasWork()
					local now = nowTime()
					local tr = {
						senderKey = senderKey, board = board, xferId = xferId,
						encoded = enc, checksum = checksum, count = count,
						nextSeq = 1, created = now, updated = now,
						stage = stage, diff = diff,
					}
					rt.replayOut[senderKey] = tr
					rt.replayOutList[#rt.replayOutList + 1] = senderKey
					if idle then wakeSend() end
					rt.stats.replaysSent = rt.stats.replaysSent + 1
					updateTicker()
					return true
				end
			end
		end
	end
	return false, state or "unavailable"
end

local function pickReplayOut()
	local list = rt.replayOutList
	if #list == 0 then return nil end
	local startIdx = 1
	if rt.replayOutLast then
		for i = 1, #list do
			if list[i] == rt.replayOutLast then startIdx = i + 1; break end
		end
	end
	if startIdx > #list then startIdx = 1 end
	for offset = 0, #list - 1 do
		local idx = ((startIdx - 1 + offset) % #list) + 1
		local key = list[idx]
		local tr = rt.replayOut[key]
		if tr and tr.nextSeq <= tr.count then
			rt.replayOutLast = key
			return tr
		end
	end
	return nil
end

local function pumpReplayOutChunk()
	if prioCount() > 0 then return end
	if #rt.replayOutList == 0 then return end
	local tr = pickReplayOut()
	if not tr then return end
	local msg = LB.EncodeReplayChunk(tr.encoded, tr.checksum, tr.xferId, tr.nextSeq, tr.count)
	if not msg then
		removeReplayOut(tr.senderKey)
		rt.stats.replayAbandoned = rt.stats.replayAbandoned + 1
		return
	end
	local meta = { transfer = true, senderKey = tr.senderKey, seq = tr.nextSeq }
	enqueue(tr.board, msg, true, meta)
end

local function advanceReplayOut(meta, now)
	local tr = rt.replayOut[meta.senderKey]
	if not tr or tr.nextSeq ~= meta.seq then return end
	tr.nextSeq = tr.nextSeq + 1
	tr.updated = now
	rt.stats.replayChunksSent = rt.stats.replayChunksSent + 1
	if tr.nextSeq > tr.count then removeReplayOut(meta.senderKey) end
end

local function expireReplayOuts(now)
	if #rt.replayOutList == 0 then return end
	local expired = {}
	for i = 1, #rt.replayOutList do
		local key = rt.replayOutList[i]
		local tr = rt.replayOut[key]
		if tr and (now - (tr.updated or tr.created or now)) > LB.REPLAY_TRANSFER_EXPIRY then
			expired[#expired + 1] = key
		end
	end
	for i = 1, #expired do
		removeReplayOut(expired[i])
		rt.stats.replayAbandoned = rt.stats.replayAbandoned + 1
	end
end

local function dropReplayPending(key, reason)
	local pg = rt.replayPending[key]
	if not pg then return false end
	rt.replayPending[key] = nil
	rt.replayPendingCount = rt.replayPendingCount - 1
	if pg.senderKey then
		rt.replayWaiting[pg.senderKey] = nil
		setFetchFailure(pg.board, pg.senderKey, pg.stage, pg.diff, reason)
	end
	rt.stats.replayDropped = rt.stats.replayDropped + 1
	if reason == "checksum" then rt.stats.replayChecksumFail = rt.stats.replayChecksumFail + 1 end
	rt.stats.dropped = rt.stats.dropped + 1
	if LB.OnChanged then pcall(LB.OnChanged) end
	return true
end

local function finishReplayPending(key, now)
	local pg = rt.replayPending[key]
	if not pg then return false end
	if pg.got ~= pg.count then return false end
	local parts = {}
	local total = 0
	for i = 1, pg.count do
		local chunk = pg.chunks[i]
		if type(chunk) ~= "string" then
			dropReplayPending(key, "incomplete")
			return false
		end
		parts[i] = chunk
		total = total + #chunk
		if total > LB.REPLAY_MAX_BYTES then
			dropReplayPending(key, "oversize")
			return false
		end
	end
	local enc = table.concat(parts)
	if #enc < 1 or #enc > LB.REPLAY_MAX_BYTES or LB.ChecksumHex(enc) ~= pg.checksum then
		dropReplayPending(key, "checksum")
		return false
	end
	local rec = T.Replay and T.Replay.DecodeCompact and T.Replay.DecodeCompact(enc, remoteStageExists) or nil
	if not rec or not replayMatchesBoard(rec, pg.stage, pg.diff) then
		dropReplayPending(key, "invalid")
		return false
	end
	-- Stored payloads are always current compact v3; an older v1/v2 payload
	-- from a peer is re-encoded on store and keeps its original advertised
	-- checksum as sourceChecksum for merge matching.
	local storedEnc, storedChecksum, storedSource = enc, pg.checksum, nil
	local ver = T.Replay.CompactVersion and T.Replay.CompactVersion(enc) or nil
	if ver ~= T.Replay.COMPACT_VERSION then
		local newEnc = T.Replay.EncodeCompact(rec, remoteStageExists)
		if not newEnc or #newEnc > LB.REPLAY_MAX_BYTES then
			dropReplayPending(key, "oversize")
			return false
		end
		storedEnc = newEnc
		storedChecksum = LB.ChecksumHex(newEnc)
		storedSource = pg.checksum
	end
	rt.replayPending[key] = nil
	rt.replayPendingCount = rt.replayPendingCount - 1
	rt.replayWaiting[pg.senderKey] = nil
	rt.replayFailures[failureKey(pg.board, pg.senderKey, pg.stage, pg.diff)] = nil
	local state = LB.GetState()
	local entry = state.entries[pg.senderKey]
	local recs = type(entry) == "table" and entry[pg.board] or nil
	local rk = tostring(pg.stage) .. ":" .. tostring(pg.diff)
	local target = type(recs) == "table" and recs[rk] or nil
	if type(target) ~= "table" then
		rt.stats.replayDropped = rt.stats.replayDropped + 1
		rt.stats.dropped = rt.stats.dropped + 1
		setFetchFailure(pg.board, pg.senderKey, pg.stage, pg.diff, "replay invalid", now)
		return false
	end
	local env = { checksum = storedChecksum, enc = storedEnc, at = now or nowTime() }
	if storedSource and storedSource ~= storedChecksum then env.sourceChecksum = storedSource end
	target.replay = env
	target.replayError = nil
	target.replayChecksum = pg.checksum
	LB.EnforceReplayLimits(state, now or nowTime())
	rt.stats.replaysRecv = rt.stats.replaysRecv + 1
	rt.stats.replaysStored = rt.stats.replaysStored + 1
	markDirty("leaderboard")
	if LB.OnChanged then pcall(LB.OnChanged) end
	return true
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
	elseif kind == "RREQ" then
		if #fields ~= 8 then rt.stats.dropped = rt.stats.dropped + 1; return end
		local reqId = parseId(fields[4])
		local targetName = cleanText(fields[5], LB.MAX_NAME, nil)
		local targetRealm = cleanText(fields[6], LB.MAX_REALM, "") or ""
		local stage = parseUInt(fields[7], LB.MAX_STAGE)
		local diff = parseUInt(fields[8], LB.MAX_DIFF)
		if not reqId or not targetName or not stage or not diff
			or not validBoardKey(stage, diff) then
			rt.stats.dropped = rt.stats.dropped + 1
			return
		end
		if not LB.ShareEnabled() then return end
		local ownName, ownRealm = ownIdentity()
		local ownKey = playerKey(ownName, ownRealm)
		local targetKey = targetName:lower() .. "|" .. targetRealm:lower()
		if not ownKey or targetKey ~= ownKey then return end
		local last = rt.replayCooldown[senderKey]
		if last and (now - last) < LB.REPLAY_COOLDOWN then return end
		if rt.replayOut[senderKey] then return end
		rt.replayCooldown[senderKey] = now
		serveOwnReplay(board, senderKey, stage, diff)
		return
	elseif kind == "RPL" then
		if #fields ~= 8 then rt.stats.dropped = rt.stats.dropped + 1; return end
		local xferId = parseId(fields[4])
		local seq = parseUInt(fields[5], LB.REPLAY_MAX_CHUNKS)
		local count = parseUInt(fields[6], LB.REPLAY_MAX_CHUNKS)
		local checksum = fields[7]
		local payload = fields[8]
		if not xferId or not seq or not count or seq < 1 or count < 1 or seq > count then
			rt.stats.dropped = rt.stats.dropped + 1; return
		end
		if not validChecksum(checksum) or type(payload) ~= "string"
			or #payload < 1 or #payload > LB.REPLAY_CHUNK_PAYLOAD
			or not validReplayChars(payload) then
			rt.stats.dropped = rt.stats.dropped + 1; return
		end
		if count * LB.REPLAY_CHUNK_PAYLOAD < LB.REPLAY_CHUNK_PAYLOAD then
			rt.stats.dropped = rt.stats.dropped + 1; return
		end
		local wait = rt.replayWaiting[senderKey]
		if not wait or wait.board ~= board then
			rt.stats.dropped = rt.stats.dropped + 1; return
		end
		if now - (wait.at or now) > LB.REPLAY_REQUEST_TIMEOUT then
			rt.replayWaiting[senderKey] = nil
			setFetchFailure(board, senderKey, wait.stage, wait.diff, "timeout", now)
			rt.stats.replayTimeouts = rt.stats.replayTimeouts + 1
			rt.stats.dropped = rt.stats.dropped + 1
			if LB.OnChanged then pcall(LB.OnChanged) end
			return
		end
		wait.at = now
		local pkey = senderKey .. "|" .. xferId
		local pg = rt.replayPending[pkey]
		if not pg then
			if rt.replayPendingCount >= LB.MAX_REPLAY_PENDING then
				rt.stats.dropped = rt.stats.dropped + 1; return
			end
			local senderPending = 0
			for _, p in pairs(rt.replayPending) do
				if p.senderKey == senderKey then senderPending = senderPending + 1 end
			end
			if senderPending >= 2 then rt.stats.dropped = rt.stats.dropped + 1; return end
			pg = {
				senderKey = senderKey, name = senderName, realm = senderRealm,
				xferId = xferId, count = count, checksum = checksum, chunks = {},
				got = 0, bytes = 0, updated = now, board = board,
				stage = wait.stage, diff = wait.diff,
			}
			rt.replayPending[pkey] = pg
			rt.replayPendingCount = rt.replayPendingCount + 1
		else
			if pg.count ~= count or pg.board ~= board or pg.checksum ~= checksum then
				dropReplayPending(pkey, "mismatch")
				return
			end
		end
		if pg.chunks[seq] == nil then
			pg.bytes = pg.bytes + #payload
			if pg.bytes > LB.REPLAY_MAX_BYTES then
				dropReplayPending(pkey, "oversize")
				return
			end
			pg.chunks[seq] = payload
			pg.got = pg.got + 1
		end
		pg.updated = now
		wait.got = pg.got
		wait.count = pg.count
		wait.bytes = pg.bytes
		wait.state = pg.got > 0 and "receiving" or "requesting"
		if pg.got == pg.count then
			local ok = finishReplayPending(pkey, now)
			if not ok and LB.OnChanged then pcall(LB.OnChanged) end
		elseif LB.OnChanged then
			pcall(LB.OnChanged)
		end
		updateTicker()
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

local function popNextQueueItem()
	while prioCount() > 0 do
		local item = qPop(rt.queues.prio)
		if item then
			if not (item.meta and item.meta.transfer) then return item end
			local tr = rt.replayOut[item.meta.senderKey]
			if tr and tr.nextSeq == item.meta.seq then return item end
		end
	end
	if normalCount() > 0 then return qPop(rt.queues.normal) end
	return nil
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
	if rt.loginBroadcastDelay ~= nil then
		rt.loginBroadcastDelay = rt.loginBroadcastDelay - elapsed
		if rt.loginBroadcastDelay <= 0 then
			rt.loginBroadcastDelay = nil
			if LB.ShareEnabled() then LB.BroadcastAllBest() end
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
	local replayChanged = false
	if rt.replayPendingCount > 0 or next(rt.replayWaiting) ~= nil then
		local now = nowTime()
		local expired = {}
		for key, pg in pairs(rt.replayPending) do
			if now - (pg.updated or now) > LB.REASSEMBLY_TIMEOUT then expired[#expired + 1] = key end
		end
		for i = 1, #expired do
			dropReplayPending(expired[i], "timeout")
			rt.stats.replayTimeouts = rt.stats.replayTimeouts + 1
			replayChanged = true
		end
		local stale = {}
		for senderKey, wait in pairs(rt.replayWaiting) do
			if now - (wait.at or now) > LB.REPLAY_REQUEST_TIMEOUT then
				stale[#stale + 1] = senderKey
			end
		end
		for i = 1, #stale do
			local wait = rt.replayWaiting[stale[i]]
			if wait then setFetchFailure(wait.board, stale[i], wait.stage, wait.diff, "timeout", now) end
			rt.replayWaiting[stale[i]] = nil
			rt.stats.replayTimeouts = rt.stats.replayTimeouts + 1
			replayChanged = true
		end
		if replayChanged and LB.OnChanged then pcall(LB.OnChanged) end
	end
	expireReplayOuts(nowTime())
	pumpReplayOutChunk()
	if hasWork() then
		rt.sendTimer = rt.sendTimer + elapsed
		local wait = rt.sendWait
		if wait <= 0 then wait = LB.SEND_INTERVAL end
		if rt.sendTimer >= wait then
			rt.sendTimer = 0
			local item = popNextQueueItem()
			if item then
				local ok, reason = apiSend(LB.PREFIX, item.text, item.target, item.channel)
				local now = nowTime()
				if ok then
					rt.stats.sent = rt.stats.sent + 1
					rt.sendSuccesses = rt.sendSuccesses + 1
					if rt.sendBackoff > 0 then rt.sendBackoff = rt.sendBackoff - 1 end
					rt.lastSendOk = true
					rt.lastSendReason = nil
					if item.meta and item.meta.transfer then
						advanceReplayOut(item.meta, now)
					end
				else
					rt.stats.dropped = rt.stats.dropped + 1
					rt.stats.sendFailed = rt.stats.sendFailed + 1
					rt.sendFailures = rt.sendFailures + 1
					rt.lastSendOk = false
					rt.lastSendReason = reason
					if rt.sendBackoff < LB.SEND_BACKOFF_MAX_LEVEL then
						rt.sendBackoff = rt.sendBackoff + 1
					end
				end
				rt.sendWait = nextSendInterval()
				rt.lastSendInterval = rt.sendWait
			else
				rt.sendWait = nextSendInterval()
				rt.lastSendInterval = rt.sendWait
			end
		end
	else
		rt.sendTimer = 0
		local base = LB.SEND_INTERVAL * (2 ^ rt.sendBackoff)
		if rt.sendWait ~= base then rt.sendWait = base end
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
		loginBroadcastDelay = rt.loginBroadcastDelay,
		tickerShown = rt.frame ~= nil and rt.frame:IsShown(),
		replayRequests = rt.stats.replayRequests,
		replaysSent = rt.stats.replaysSent,
		replaysRecv = rt.stats.replaysRecv,
		replaysStored = rt.stats.replaysStored,
		replayChunksSent = rt.stats.replayChunksSent,
		replayDropped = rt.stats.replayDropped,
		replayTimeouts = rt.stats.replayTimeouts,
		replayAbandoned = rt.stats.replayAbandoned,
		replayChecksumFail = rt.stats.replayChecksumFail,
		replayCancelled = rt.stats.replayCancelled,
		replayPending = rt.replayPendingCount,
		replayWaiting = (next(rt.replayWaiting) ~= nil) and true or false,
		replayOutActive = #rt.replayOutList,
		replayFetch = LB.GetReplayFetchState(),
		sendBackoff = rt.sendBackoff,
		sendFailures = rt.sendFailures,
		sendSuccesses = rt.sendSuccesses,
		lastSendInterval = rt.lastSendInterval,
		sendWait = rt.sendWait,
		lastSendOk = rt.lastSendOk,
		lastSendReason = rt.lastSendReason,
		jitterSeed = rt.jitterSeed,
	}
end

function LB._GetReplayPendingCount()
	return rt.replayPendingCount
end

function LB._GetReplayOutState()
	local out = {}
	for i = 1, #rt.replayOutList do
		local key = rt.replayOutList[i]
		local tr = rt.replayOut[key]
		if tr then
			out[#out + 1] = {
				senderKey = key, xferId = tr.xferId, board = tr.board,
				nextSeq = tr.nextSeq, count = tr.count,
				stage = tr.stage, diff = tr.diff, updated = tr.updated,
			}
		end
	end
	return out
end

function LB._GetQueue()
	local out = {}
	local function add(q)
		for i = q.head, q.tail do
			if q.items[i] then out[#out + 1] = q.items[i].text end
		end
	end
	add(rt.queues.prio)
	add(rt.queues.normal)
	return out
end

function LB._GetPendingCount()
	return rt.pendingCount
end

function LB._GetTickerFrame()
	return rt.frame
end

function LB._ResetRuntimeForTests(seed)
	clearOutgoing()
	rt.lastBroadcast = {}
	rt.respCooldown = {}
	rt.lastRequest = {}
	rt.worldReady = false
	rt.joined = false
	rt.channelId = nil
	rt.xferSeq = 0
	rt.reqSeq = 0
	rt.replayReqSeq = 0
	rt.sendTimer = 0
	rt.sendWait = LB.SEND_INTERVAL
	rt.sendBackoff = 0
	rt.sendFailures = 0
	rt.sendSuccesses = 0
	rt.lastSendInterval = LB.SEND_INTERVAL
	rt.lastSendOk = nil
	rt.lastSendReason = nil
	rt.jitterSeed = tonumber(seed) or 1234567
	if rt.jitterSeed == 0 then rt.jitterSeed = 1 end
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
