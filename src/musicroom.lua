-- Flightpath Touhou: Music Room track catalog.
-- Derives the 14 stage/boss tracks from the imported per-stage data (std
-- songNames/songPaths and the converted stageN.ogg/bossN.ogg audio entries).
-- The source MusicRoom.cpp uses data/musiccmt.txt and music*.anm files which
-- are not part of the private data pack, so labels/descriptions are derived
-- and explicitly marked approximated in the UI.
local T = FlightpathTouhou
local MR = {}
T.MusicRoom = MR

MR.TRACKS_PER_STAGE = 2
MR.MAX_TRACKS = 14

local function shortStageName(full)
	full = tostring(full or "")
	if T.StageDisplayName then return T.StageDisplayName(nil, full) end
	return full:match("～%s*(.+)$") or full
end
MR.ShortStageName = shortStageName

local function addTrack(tracks, def)
	tracks[#tracks + 1] = def
	def.index = #tracks
	return def
end

-- Build the ordered track list (for each stage in ascending id: stage theme,
-- then boss theme). Only stages present in the loaded data pack are listed;
-- a full stages 1-7 pack yields 14 tracks.
function MR.BuildTracks(data)
	local tracks = {}
	if type(data) ~= "table" or type(data.stages) ~= "table" then return tracks end
	local ids = {}
	for id in pairs(data.stages) do
		local n = tonumber(id)
		if n then ids[#ids + 1] = n end
	end
	table.sort(ids)
	for i = 1, #ids do
		local id = ids[i]
		local stage = data.stages[id]
		if type(stage) == "table" then
			local std = type(stage.std) == "table" and stage.std or {}
			local audio = type(stage.audio) == "table" and stage.audio or {}
			local names = type(std.songNames) == "table" and std.songNames or {}
			local paths = type(std.songPaths) == "table" and std.songPaths or {}
			local rawName = tostring(std.stageName or ("Stage " .. tostring(id)))
			local fullName = T.StageDisplayName and T.StageDisplayName(id, rawName)
				or shortStageName(rawName)
			local shortName = fullName
			local defs = {
				{ kind = "stage", kindLabel = "Stage theme", slot = 1, audio = audio.stage },
				{ kind = "boss", kindLabel = "Boss theme", slot = 2, audio = audio.boss },
			}
			for k = 1, #defs do
				local def = defs[k]
				local info = def.audio
				local path = type(info) == "table" and info.path or nil
				if type(path) == "string" and path ~= "" then
					local title = names[def.slot]
					if type(title) ~= "string" or title == "" then
						title = shortName .. (def.kind == "boss" and " boss theme" or " theme")
					end
					local source = paths[def.slot]
					if type(source) ~= "string" then source = "" end
					local track = {
						stage = id,
						kind = def.kind,
						kindLabel = def.kindLabel,
						title = title,
						source = source,
						path = path,
						stageName = fullName,
						stageShort = shortName,
						caption = tostring((type(info) == "table" and info.caption) or title),
					}
					track.label = string.format("Stage %d %s  -  %s", id, def.kindLabel, title)
					track.description = string.format("%s from Stage %d (%s). Source track: %s.",
						def.kindLabel, id, fullName, source ~= "" and source or "unknown")
					track.audioSource = type(info) == "table" and tostring(info.source or "") or ""
					addTrack(tracks, track)
				end
			end
		end
	end
	return tracks
end

function MR.FindTrack(tracks, index)
	index = tonumber(index)
	if not index then return nil end
	index = math.floor(index)
	if index < 1 or index > #tracks then return nil end
	return tracks[index]
end

function MR.DescribeTrack(track, total)
	if type(track) ~= "table" then return "No track selected." end
	local index = track.index or 0
	total = tonumber(total) or index
	local label = track.label or tostring(track.title or "Unknown track")
	local desc = track.description or ""
	local audio = track.source ~= "" and track.source or track.path or "?"
	return string.format("%s\n%s\nAudio: %s\n\nApproximated labels: derived from stage song data (source musiccmt.txt is not in the private pack).",
		"Track " .. tostring(index) .. " of " .. tostring(total) .. "  -  " .. label, desc, audio)
end

return MR
