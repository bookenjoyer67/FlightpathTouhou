-- Shared harness for Flightpath Touhou offline tests (LuaJIT/Lua 5.1 + mock_wow).
local H = {}
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
H.ADDON_DIR = here:match("^(.*)/tests$") or (here .. "/..")
H.ROOT = H.ADDON_DIR:match("^(.*)/FlightpathTouhou$") or "."
H.DATA_DIR = H.ADDON_DIR .. "/local/generated/FlightpathTouhou_Data"

function H.boot(opts)
	opts = opts or {}
	local M = dofile(H.ADDON_DIR .. "/tests/mock_wow.lua")
	if opts.apiCostMs then M.apiCostMs = opts.apiCostMs end
	if opts.messages ~= nil then M.messages = opts.messages end
	if opts.cvars then
		for k, v in pairs(opts.cvars) do M.cvars[k] = v end
	end
	if opts.graphicsQualityPresets then
		M.graphicsQualityPresets = opts.graphicsQualityPresets
	end
	if opts.raidGraphicsQualityPresets then
		M.raidGraphicsQualityPresets = opts.raidGraphicsQualityPresets
	end
	if opts.seed then FlightpathTouhouDB = opts.seed end
	if opts.dataPack then M.addonPaths["FlightpathTouhou_Data"] = H.DATA_DIR end

	M.LoadAddon(H.ADDON_DIR, "FlightpathTouhou.toc")
	M.SendEvent("ADDON_LOADED", "FlightpathTouhou")
	if opts.login ~= false then
		M.SendEvent("PLAYER_LOGIN")
		M.SendEvent("PLAYER_ENTERING_WORLD", false, false)
	end

	local T = FlightpathTouhou
	local UI = T.UI
	local env = { M = M, T = T, UI = UI, Bench = T.Bench }

	function env.step(dt)
		dt = dt or (1 / 60)
		M.Step(dt)
	end

	function env.frames(n, dt)
		for _ = 1, n do env.step(dt) end
	end

	-- Advance until predicate is true or the time budget runs out.
	function env.runUntil(predicate, seconds, dt)
		dt = dt or (1 / 60)
		local elapsed = 0
		while elapsed < (seconds or 60) do
			if predicate() then return true end
			env.step(dt)
			elapsed = elapsed + dt
		end
		return predicate()
	end

	function env.command(text)
		M.Command(text)
	end

	function env.click(name)
		local b = UI._GetButtons()[name]
		assert(b, "no benchmark button named " .. tostring(name))
		assert(b.enabled, "button is disabled: " .. tostring(name))
		b:Click()
	end

	function env.refreshFrame()
		return UI._GetFrame(), UI._GetView()
	end

	function env.keyDown(frame, key)
		local fn = frame.scripts.OnKeyDown
		assert(fn, "frame has no OnKeyDown")
		fn(frame, key)
	end

	function env.keyUp(frame, key)
		local fn = frame.scripts.OnKeyUp
		assert(fn, "frame has no OnKeyUp")
		fn(frame, key)
	end

	function env.btn(name)
		return UI._GetButtons()[name]
	end

	M.messages = {}
	return env
end

function H.check(cond, msg)
	if not cond then error("FAIL: " .. tostring(msg), 2) end
end

function H.eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("FAIL: %s (expected %s, got %s)", tostring(msg), tostring(expected), tostring(actual)), 2)
	end
end

function H.near(actual, expected, tolerance, msg)
	if type(actual) ~= "number" or math.abs(actual - expected) > tolerance then
		error(string.format("FAIL: %s (expected %s +/- %s, got %s)", tostring(msg), tostring(expected), tostring(tolerance), tostring(actual)), 2)
	end
end

function H.contains(haystack, needle, msg)
	if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
		error(string.format("FAIL: %s (%s does not contain %s)", tostring(msg), tostring(haystack), tostring(needle)), 2)
	end
end

function H.lastMessage(env)
	local m = env.M.messages
	return m[#m] or ""
end

function H.findMessage(env, needle)
	for i = #env.M.messages, 1, -1 do
		if tostring(env.M.messages[i]):find(needle, 1, true) then return env.M.messages[i], i end
	end
	return nil
end

-- SavedVariables must be plain data: no functions, userdata, threads, cycles
-- or shared table references (WoW's serializer writes data, not object graphs).
function H.assertSerializable(value, label, skipSlashFunctions)
	local seen = {}
	local function walk(v, path, depth)
		local t = type(v)
		if t == "nil" or t == "boolean" or t == "number" or t == "string" then return end
		if t ~= "table" then error("FAIL: " .. path .. " is not serializable (" .. t .. ")", 2) end
		if seen[v] then error("FAIL: " .. path .. " contains a cycle or shared table reference", 2) end
		if depth > 20 then error("FAIL: " .. path .. " is too deep", 2) end
		seen[v] = true
		for k, val in pairs(v) do
			local kt = type(k)
			if kt ~= "string" and kt ~= "number" then
				error("FAIL: " .. path .. " has a non-serializable key type " .. kt, 2)
			end
			if not (skipSlashFunctions and path == "_G" and type(val) == "function") then
				walk(val, path .. "." .. tostring(k), depth + 1)
			end
		end
		seen[v] = nil
	end
	walk(value, label or "value", 0)
end

function H.finish(name)
	print("ALL OK: " .. name)
end

return H
