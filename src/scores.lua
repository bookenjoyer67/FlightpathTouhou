-- Flightpath Touhou: plain-data score records (source score.dat equivalent).
--
-- Persists the 10-slot high score table per shot type x difficulty (Easy,
-- Normal, Hard, Lunatic, Extra) and the per-stage practice best table (pscr)
-- per shot type x stage 1-6 x difficulty in FlightpathTouhouDB.play.scores.
-- SavedVariables are validated/sanitized on boot and stay plain data only.
local T = FlightpathTouhou
local Scores = {}
T.Scores = Scores

Scores.VERSION = 1
Scores.SHOT_NAMES = { "ReimuA", "ReimuB", "MarisaA", "MarisaB" }
Scores.DIFFICULTY_NAMES = { "Easy", "Normal", "Hard", "Lunatic", "Extra" }
Scores.MAX_SLOTS = 10
Scores.DEFAULT_HIGH_NAME = "Nanashi "
Scores.DEFAULT_PLAYER_NAME = "Player"
Scores.MAX_NAME_LENGTH = 8
Scores.MAX_SCORE = 4294967295
Scores.ALL_CLEARED = 99
Scores.PSCR_NUM_STAGES = 6
Scores.PSCR_NUM_DIFFICULTIES = 4

local SHOT_SET = {}
for i = 1, #Scores.SHOT_NAMES do SHOT_SET[Scores.SHOT_NAMES[i]] = i - 1 end
local DIFF_SET = {}
for i = 1, #Scores.DIFFICULTY_NAMES do DIFF_SET[Scores.DIFFICULTY_NAMES[i]] = i - 1 end

local function isFinite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v)
	return isFinite(v) and v == math.floor(v)
end

local function cleanName(value, fallback)
	if type(value) ~= "string" then return fallback end
	local s = value:gsub("[%c]", "")
	if #s > Scores.MAX_NAME_LENGTH then s = s:sub(1, Scores.MAX_NAME_LENGTH) end
	if s:match("^%s*$") then return fallback end
	return s
end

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

local function dataDB()
	local db = rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then
		db = {}
		rawset(_G, "FlightpathTouhouDB", db)
	end
	if type(db.play) ~= "table" then db.play = {} end
	return db
end

function Scores.FormatScore(n)
	n = math.floor(tonumber(n) or 0)
	local sign = n < 0 and "-" or ""
	local s = tostring(math.abs(n))
	local out = ""
	while #s > 3 do
		out = "," .. s:sub(-3) .. out
		s = s:sub(1, -4)
	end
	return sign .. s .. out
end

function Scores.ShotName(character, shotType)
	character = tonumber(character) or 0
	shotType = tonumber(shotType) or 0
	local idx = character * 2 + shotType
	if idx < 0 or idx > 3 then idx = 0 end
	return Scores.SHOT_NAMES[idx + 1]
end

function Scores.NormalizeShot(value)
	if type(value) == "number" then
		value = math.floor(value)
		if value >= 0 and value <= 3 then return Scores.SHOT_NAMES[value + 1] end
		return nil
	end
	if type(value) ~= "string" then return nil end
	local lower = value:lower()
	local map = { reimua = "ReimuA", reimub = "ReimuB", marisaa = "MarisaA", marisab = "MarisaB" }
	if map[lower] then return map[lower] end
	if SHOT_SET[value] then return value end
	return nil
end

function Scores.NormalizeDifficulty(value)
	if type(value) == "number" then
		value = math.floor(value)
		if value >= 0 and value <= 4 then return Scores.DIFFICULTY_NAMES[value + 1] end
		return nil
	end
	if type(value) ~= "string" then return nil end
	local lower = value:lower()
	local map = { easy = "Easy", normal = "Normal", hard = "Hard", lunatic = "Lunatic", extra = "Extra" }
	if map[lower] then return map[lower] end
	if DIFF_SET[value] then return value end
	return nil
end

function Scores.DifficultyName(value)
	return Scores.NormalizeDifficulty(value) or "Normal"
end

local function freshState()
	return {
		version = Scores.VERSION,
		playerName = Scores.DEFAULT_PLAYER_NAME,
		high = {},
		campaign = {},
		pscr = {},
	}
end

local function sanitizeEntry(raw)
	if type(raw) ~= "table" then return nil end
	local score = raw.score
	if not isInt(score) or score < 0 or score > Scores.MAX_SCORE then return nil end
	local stage = raw.stage
	if not isInt(stage) or stage < 1 or stage > Scores.ALL_CLEARED then stage = 1 end
	local name = cleanName(raw.name, Scores.DEFAULT_PLAYER_NAME)
	return { score = score, stage = stage, name = name }
end

local function sortPersisted(list)
	table.sort(list, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return (a._order or 0) < (b._order or 0)
	end)
	for i = 1, #list do list[i]._order = nil end
	return list
end

-- Validate and rebuild FlightpathTouhouDB.play.scores as plain data.
-- Unknown fields, bad types, non-integer/out-of-range scores and corrupt
-- entries are dropped; a missing/future version resets the table safely.
function Scores.Ensure(db)
	db = db or rawget(_G, "FlightpathTouhouDB")
	if type(db) ~= "table" then db = dataDB() end
	if type(db.play) ~= "table" then db.play = {} end
	local raw = db.play.scores
	local state = freshState()
	if type(raw) == "table" and raw.version == Scores.VERSION then
		do
			state.playerName = cleanName(raw.playerName, Scores.DEFAULT_PLAYER_NAME)
			local function sanitizeScoreTable(rawTable, target)
				if type(rawTable) ~= "table" then return end
				for si = 1, #Scores.SHOT_NAMES do
					local shot = Scores.SHOT_NAMES[si]
					local shotRaw = rawTable[shot]
					if type(shotRaw) == "table" then
						for di = 1, #Scores.DIFFICULTY_NAMES do
							local diff = Scores.DIFFICULTY_NAMES[di]
							local listRaw = shotRaw[diff]
							if type(listRaw) == "table" then
								local list = {}
								for i = 1, Scores.MAX_SLOTS do
									local entry = sanitizeEntry(listRaw[i])
									if entry then
										entry._order = i
										list[#list + 1] = entry
									end
								end
								if #list > 0 then
									sortPersisted(list)
									if #list > Scores.MAX_SLOTS then
										for i = #list, Scores.MAX_SLOTS + 1, -1 do list[i] = nil end
									end
									if not target[shot] then target[shot] = {} end
									target[shot][diff] = list
								end
							end
						end
					end
				end
			end
			sanitizeScoreTable(raw.high, state.high)
			sanitizeScoreTable(raw.campaign, state.campaign)
			local rawPscr = raw.pscr
			if type(rawPscr) == "table" then
				for si = 1, #Scores.SHOT_NAMES do
					local shot = Scores.SHOT_NAMES[si]
					local shotRaw = rawPscr[shot]
					if type(shotRaw) == "table" then
						for stage = 1, Scores.PSCR_NUM_STAGES do
							local stageRaw = shotRaw[tostring(stage)]
							if type(stageRaw) == "table" then
								for di = 1, Scores.PSCR_NUM_DIFFICULTIES do
									local diff = Scores.DIFFICULTY_NAMES[di]
									local value = stageRaw[diff]
									if isInt(value) and value > 0 and value <= Scores.MAX_SCORE then
										if not state.pscr[shot] then state.pscr[shot] = {} end
										if not state.pscr[shot][tostring(stage)] then state.pscr[shot][tostring(stage)] = {} end
										state.pscr[shot][tostring(stage)][diff] = value
									end
								end
							end
						end
					end
				end
			end
		end
	end
	db.play.scores = state
	return state
end

local function persistedList(state, shot, diff, tableKey)
	local shotRaw = state[tableKey or "high"][shot]
	if type(shotRaw) ~= "table" then return {} end
	local list = shotRaw[diff]
	if type(list) ~= "table" then return {} end
	return list
end

local function buildMerged(persisted, extra)
	local out = {}
	for i = 1, #persisted do
		local e = persisted[i]
		out[#out + 1] = {
			score = e.score, stage = e.stage, name = e.name,
			isDefault = false, order = i,
		}
	end
	if extra then
		out[#out + 1] = {
			score = extra.score, stage = extra.stage, name = extra.name,
			isDefault = false, isNew = true, order = -1,
		}
	end
	for slot = 0, Scores.MAX_SLOTS - 1 do
		out[#out + 1] = {
			score = 1000000 - slot * 100000, stage = 1,
			name = Scores.DEFAULT_HIGH_NAME, isDefault = true, order = slot,
		}
	end
	table.sort(out, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		if a.isNew ~= b.isNew then return a.isNew and true or false end
		if a.isDefault ~= b.isDefault then return not a.isDefault end
		return a.order < b.order
	end)
	return out
end

function Scores.GetHighScores(shot, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return {} end
	local state = Scores.Ensure()
	local merged = buildMerged(persistedList(state, shot, diff), nil)
	local out = {}
	for i = 1, Scores.MAX_SLOTS do
		local e = merged[i]
		if e then
			out[#out + 1] = {
				score = e.score, stage = e.stage, name = e.name,
				isDefault = e.isDefault and true or false,
			}
		end
	end
	return out
end

function Scores.GetHighScore(shot, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return 0 end
	local state = Scores.Ensure()
	local merged = buildMerged(persistedList(state, shot, diff), nil)
	return merged[1] and merged[1].score or 0
end

function Scores.GetCampaignHighScores(shot, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return {} end
	local state = Scores.Ensure()
	local merged = buildMerged(persistedList(state, shot, diff, "campaign"), nil)
	local out = {}
	for i = 1, Scores.MAX_SLOTS do
		local e = merged[i]
		if e then
			out[#out + 1] = {
				score = e.score, stage = e.stage, name = e.name,
				isDefault = e.isDefault and true or false,
			}
		end
	end
	return out
end

function Scores.GetCampaignHighScore(shot, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return 0 end
	local state = Scores.Ensure()
	local merged = buildMerged(persistedList(state, shot, diff, "campaign"), nil)
	return merged[1] and merged[1].score or 0
end

function Scores.GetPscr(shot, stage, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	stage = tonumber(stage)
	if not shot or not diff or not isInt(stage) then return 0 end
	if stage < 1 or stage > Scores.PSCR_NUM_STAGES or diff == "Extra" then return 0 end
	local state = Scores.Ensure()
	local shotRaw = state.pscr[shot]
	if type(shotRaw) ~= "table" then return 0 end
	local stageRaw = shotRaw[tostring(stage)]
	if type(stageRaw) ~= "table" then return 0 end
	local value = stageRaw[diff]
	if isInt(value) and value > 0 then return value end
	return 0
end

-- Ranked best for one shot type on one stage and difficulty. Only
-- non-practice recorded high-score entries count (placeholder defaults and
-- practice pscr records are never included), so leaderboards can never rank
-- a practice score. Stage 7 is represented only by the Extra table.
function Scores.GetRankedStageBest(shot, stage, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	stage = tonumber(stage)
	if not shot or not diff or not isInt(stage) then return 0 end
	if stage < 1 or stage > 7 then return 0 end
	if stage == 7 then
		if diff ~= "Extra" then return 0 end
	elseif diff == "Extra" then
		return 0
	end
	local state = Scores.Ensure()
	local best = 0
	local list = persistedList(state, shot, diff)
	for i = 1, #list do
		local e = list[i]
		if type(e) == "table" and e.stage == stage and isInt(e.score)
			and e.score > best and e.score <= Scores.MAX_SCORE then
			best = e.score
		end
	end
	return best
end

-- Best persisted score for one shot type on one stage and difficulty. Uses
-- the practice best (pscr, Stages 1-6 Easy-Lunatic) and matching-stage
-- persisted high-score entries (placeholder defaults are never included).
-- Stage 7 is represented only by the Extra high-score table. Public ranked
-- callers (leaderboard) must use Scores.GetRankedStageBest instead.
function Scores.GetStageBest(shot, stage, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	stage = tonumber(stage)
	if not shot or not diff or not isInt(stage) then return 0 end
	if stage < 1 or stage > 7 then return 0 end
	if stage == 7 then
		if diff ~= "Extra" then return 0 end
	elseif diff == "Extra" then
		return 0
	end
	local state = Scores.Ensure()
	local best = 0
	if stage <= Scores.PSCR_NUM_STAGES and diff ~= "Extra" then
		best = Scores.GetPscr(shot, stage, diff)
	end
	local list = persistedList(state, shot, diff)
	for i = 1, #list do
		local e = list[i]
		if type(e) == "table" and e.stage == stage and isInt(e.score)
			and e.score > best and e.score <= Scores.MAX_SCORE then
			best = e.score
		end
	end
	return best
end

-- Source GameManager high score for a new run: practice runs use the stage
-- best (pscr); ranked campaign runs use their own whole-run campaign high
-- score table; arcade single-stage runs use the per-shot/difficulty table.
function Scores.HighScoreForRun(shot, diff, stage, practice, campaign)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return 0 end
	local stageNum = tonumber(stage) or 1
	if practice then
		return Scores.GetPscr(shot, stageNum, diff)
	end
	if campaign then
		if diff == "Extra" then return 0 end
		return Scores.GetCampaignHighScore(shot, diff)
	end
	return Scores.GetHighScore(shot, diff)
end

function Scores.GetPlayerName()
	local state = Scores.Ensure()
	return state.playerName or Scores.DEFAULT_PLAYER_NAME
end

function Scores.SetPlayerName(name)
	if type(name) ~= "string" then return nil end
	local trimmed = name:gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then return nil end
	local stored = cleanName(trimmed, nil)
	if not stored then return nil end
	local state = Scores.Ensure()
	state.playerName = stored
	markDirty("score")
	return stored
end

-- Insert a score into the top-10 list for shot type x difficulty. Returns
-- rank (1-based) when accepted, or nil when it does not make the top 10.
function Scores.AddHighScore(shot, diff, score, stage, name)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff then return nil, nil end
	if not isFinite(score) or score < 0 then return nil, nil end
	score = math.floor(score)
	if score > Scores.MAX_SCORE then score = Scores.MAX_SCORE end
	stage = tonumber(stage)
	if not isInt(stage) or stage < 1 or stage > Scores.ALL_CLEARED then stage = 1 end
	local state = Scores.Ensure()
	local persisted = persistedList(state, shot, diff)
	local before = buildMerged(persisted, nil)
	local rankZero = 0
	for i = 1, #before do
		if before[i].score > score then rankZero = rankZero + 1 else break end
	end
	if rankZero >= Scores.MAX_SLOTS then
		return nil, nil
	end
	local fallOff = before[Scores.MAX_SLOTS]
	if fallOff and not fallOff.isDefault then
		warnCap("highscore", string.format(
			"high score table %s - %s is full (top %d): new score %s will drop #%d %s (Stage %d, %s) from the list. Type /reload first to write the current scores to disk before it is overwritten.",
			diff, shot, Scores.MAX_SLOTS, Scores.FormatScore(score),
			Scores.MAX_SLOTS, tostring(fallOff.name or "?"), tonumber(fallOff.stage) or 1,
			Scores.FormatScore(fallOff.score)))
	end
	local entry = {
		score = score,
		stage = stage,
		name = cleanName(name or state.playerName, state.playerName or Scores.DEFAULT_PLAYER_NAME),
	}
	local merged = buildMerged(persisted, entry)
	local newPersisted = {}
	for i = 1, Scores.MAX_SLOTS do
		local e = merged[i]
		if e and not e.isDefault then
			newPersisted[#newPersisted + 1] = {
				score = e.score, stage = e.stage, name = e.name,
			}
		end
	end
	if #newPersisted > 0 then
		if not state.high[shot] then state.high[shot] = {} end
		state.high[shot][diff] = newPersisted
	elseif state.high[shot] then
		state.high[shot][diff] = nil
	end
	markDirty("score", "highscore")
	return rankZero + 1, { score = entry.score, stage = entry.stage, name = entry.name }
end

-- Insert a whole-run campaign score into the campaign top-10 table for
-- shot type x difficulty (Easy..Lunatic; no Extra campaign). Same insertion
-- rules as the source LinkScore used by AddHighScore.
function Scores.AddCampaignHighScore(shot, diff, score, name)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff or diff == "Extra" then return nil, nil end
	if not isFinite(score) or score < 0 then return nil, nil end
	score = math.floor(score)
	if score > Scores.MAX_SCORE then score = Scores.MAX_SCORE end
	local state = Scores.Ensure()
	local persisted = persistedList(state, shot, diff, "campaign")
	local before = buildMerged(persisted, nil)
	local rankZero = 0
	for i = 1, #before do
		if before[i].score > score then rankZero = rankZero + 1 else break end
	end
	if rankZero >= Scores.MAX_SLOTS then return nil, nil end
	local fallOff = before[Scores.MAX_SLOTS]
	if fallOff and not fallOff.isDefault then
		warnCap("highscore", string.format(
			"campaign high score table %s - %s is full (top %d): new score %s will drop #%d %s (Stage %d, %s) from the list. Type /reload first to write the current scores to disk before it is overwritten.",
			diff, shot, Scores.MAX_SLOTS, Scores.FormatScore(score),
			Scores.MAX_SLOTS, tostring(fallOff.name or "?"), tonumber(fallOff.stage) or 1,
			Scores.FormatScore(fallOff.score)))
	end
	local entry = {
		score = score, stage = 6,
		name = cleanName(name or state.playerName, state.playerName or Scores.DEFAULT_PLAYER_NAME),
	}
	local merged = buildMerged(persisted, entry)
	local newPersisted = {}
	for i = 1, Scores.MAX_SLOTS do
		local e = merged[i]
		if e and not e.isDefault then
			newPersisted[#newPersisted + 1] = {
				score = e.score, stage = e.stage, name = e.name,
			}
		end
	end
	if #newPersisted > 0 then
		if not state.campaign[shot] then state.campaign[shot] = {} end
		state.campaign[shot][diff] = newPersisted
	elseif state.campaign[shot] then
		state.campaign[shot][diff] = nil
	end
	markDirty("score", "highscore")
	return rankZero + 1, { score = entry.score, stage = entry.stage, name = entry.name }
end

-- Ranked campaign best for one shot type and difficulty: highest persisted
-- (non-placeholder, non-continued) campaign run score, or 0.
function Scores.GetRankedCampaignBest(shot, diff)
	shot = Scores.NormalizeShot(shot)
	diff = Scores.NormalizeDifficulty(diff)
	if not shot or not diff or diff == "Extra" then return 0 end
	local state = Scores.Ensure()
	local list = persistedList(state, shot, diff, "campaign")
	local best = 0
	for i = 1, #list do
		local e = list[i]
		if type(e) == "table" and isInt(e.score) and e.score > best and e.score <= Scores.MAX_SCORE then
			best = e.score
		end
	end
	return best
end

-- Record the end of a run (stage clear or game over).
--   info = { shot=,"ReimuA"|..., difficulty="Normal"|..., stage=1..7,
--            score=number, practice=bool, campaign=bool, name=optional }
-- Practice runs (including campaign+practice) update only the per-stage
-- practice best (pscr, Stages 1-6) and never insert into either the Arcade
-- high-score table or the Campaign high-score table; ranked campaign runs
-- update only the Campaign table (never pscr/Arcade).
function Scores.RecordRun(info)
	info = info or {}
	local shot = Scores.NormalizeShot(info.shot)
	if not shot and info.character ~= nil then
		shot = Scores.ShotName(info.character, info.shotType or 0)
	end
	local diff = Scores.NormalizeDifficulty(info.difficulty)
	local stage = tonumber(info.stage)
	if not isInt(stage) then stage = 1 end
	local score = tonumber(info.score) or 0
	if not isFinite(score) or score < 0 then score = 0 end
	score = math.floor(score)
	if score > Scores.MAX_SCORE then score = Scores.MAX_SCORE end
	local practice = info.practice and true or false
	local campaign = info.campaign and true or false
	if campaign and diff == "Extra" then campaign = false end
	if info.continued == true or info.disqualified == true or (tonumber(info.continues) or 0) > 0 then
		return {
			shot = shot, difficulty = diff, stage = stage, score = score,
			practice = practice, campaign = campaign, continued = true, disqualified = true,
			pscrUpdated = false, pscrScore = 0,
			highScore = 0, highRank = nil, highEntry = nil,
		}
	end
	if not shot or not diff then
		return {
			shot = shot, difficulty = diff, stage = stage, score = score,
			practice = practice, campaign = campaign, pscrUpdated = false, pscrScore = 0,
			highScore = 0, highRank = nil, highEntry = nil,
		}
	end
	local state = Scores.Ensure()
	local result = {
		shot = shot,
		difficulty = diff,
		stage = stage,
		score = score,
		practice = practice,
		campaign = campaign,
		pscrUpdated = false,
		pscrScore = 0,
		highScore = 0,
		highRank = nil,
		highEntry = nil,
	}
	if (not campaign or practice) and stage >= 1 and stage <= Scores.PSCR_NUM_STAGES and diff ~= "Extra" then
		local current = Scores.GetPscr(shot, stage, diff)
		result.pscrScore = current
		if score > current then
			state = Scores.Ensure()
			if not state.pscr[shot] then state.pscr[shot] = {} end
			local key = tostring(stage)
			if not state.pscr[shot][key] then state.pscr[shot][key] = {} end
			state.pscr[shot][key][diff] = score
			if T.SaveWarn and T.SaveWarn.MarkDirty then T.SaveWarn.MarkDirty("score", "highscore") end
			result.pscrUpdated = true
			result.pscrPrevious = current
			result.pscrScore = score
		end
	end
	if practice then
		result.highScore = campaign and Scores.GetCampaignHighScore(shot, diff) or Scores.GetHighScore(shot, diff)
		return result
	end
	if campaign then
		local rank, entry = Scores.AddCampaignHighScore(shot, diff, score, info.name)
		result.highRank = rank
		result.highEntry = entry
		local hi = Scores.GetCampaignHighScore(shot, diff)
		if entry and entry.score > hi then hi = entry.score end
		result.highScore = hi
		return result
	end
	local rank, entry = Scores.AddHighScore(shot, diff, score, stage, info.name)
	result.highRank = rank
	result.highEntry = entry
	local hi = Scores.GetHighScore(shot, diff)
	if entry and entry.score > hi then hi = entry.score end
	result.highScore = hi
	return result
end

-- Clear both the high score table and the practice best table (keeps the
-- player name).
function Scores.Clear()
	local db = dataDB()
	local state = Scores.Ensure(db)
	state.high = {}
	state.campaign = {}
	state.pscr = {}
	db.play.scores = state
	markDirty("score")
	return true
end
Scores.Reset = Scores.Clear

return Scores
