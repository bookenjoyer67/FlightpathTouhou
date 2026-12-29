-- Generate short FPTR1 export fixtures for every stage + all four shot types (dev tool).
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/tools/replay_web/[^/]+$") or "."
local H = dofile(here .. "/tests/harness.lua")
local env = H.boot({ dataPack = true, apiCostMs = 0 })
local T = env.T
local Play, Replay = T.Play, T.Replay
Play.SetExtraUnlocked(true)
local cases = {
	{ stage = 1, diff = 1, char = 0, shot = 0, ticks = 600 },
	{ stage = 2, diff = 1, char = 0, shot = 1, ticks = 500 },
	{ stage = 3, diff = 2, char = 1, shot = 0, ticks = 500 },
	{ stage = 4, diff = 3, char = 0, shot = 1, ticks = 400 },
	{ stage = 5, diff = 0, char = 1, shot = 1, ticks = 400 },
	{ stage = 6, diff = 1, char = 1, shot = 0, ticks = 400 },
	{ stage = 7, diff = 4, char = 1, shot = 1, ticks = 400 },
}
local function q(s)
	return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end
local out = {}
for _, c in ipairs(cases) do
	Play.Close(false)
	Play.Open()
	assert(Play.SetStage(c.stage), "stage " .. c.stage)
	Play.SetCharacter(c.char)
	Play.SetShotType(c.shot)
	Play.SetDifficulty(c.diff)
	Play.Restart()
	for i = 1, c.ticks do
		-- wiggle + shoot so sprites/bullets appear
		local frame = Play._GetFrame()
		if i > 10 then
			env.keyDown(frame, (i % 120 < 60) and "LEFT" or "RIGHT")
			env.keyDown(frame, "Z")
		end
		env.step(1 / 60)
		if i > 10 then
			env.keyUp(frame, "LEFT"); env.keyUp(frame, "RIGHT"); env.keyUp(frame, "Z")
		end
	end
	Play.Close()
	local rec = Play.GetLastReplay()
	assert(rec, "no record for stage " .. c.stage)
	local line = assert(Replay.EncodeExport(rec, function(id) return Play.HasStage(id) end))
	out[#out + 1] = string.format('{"stage":%d,"diff":%d,"char":%d,"shot":%d,"ticks":%d,"line":%s}',
		c.stage, c.diff, c.char, c.shot, rec.ticks, q(line))
	print(string.format("stage %d diff %d char %d shot %d: %d ticks, line %d chars", c.stage, c.diff, c.char, c.shot, rec.ticks, #line))
end
local f = assert(io.open("/tmp/opencode/extra_replays.json", "w"))
f:write("[\n" .. table.concat(out, ",\n") .. "\n]\n")
f:close()
