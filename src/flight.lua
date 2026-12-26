-- Flightpath Touhou: taxi-flight lifecycle integration for the play window.
--
-- Polls UnitOnTaxi with a two-sample start debounce, opens the play window on
-- takeoff (when autoOpen is on), pauses on combat/loading/death, and on landing
-- releases the keyboard and either closes the window (autoClose on) or leaves
-- the paused card visible (autoClose off). Runs are saved on stage start,
-- pause, periodic checkpoints and landing/close as a plain-data mid-stage
-- checkpoint (Save v2 state; legacy v1 restarts at tick 0 with the saved seed and resources).
local T = FlightpathTouhou
local Flight = {}
T.Flight = Flight

local POLL_INTERVAL = 0.2
local pollElapsed = 0
local flightActive = false
local pendingStart = 0
local debugTaxi = nil -- nil = use UnitOnTaxi; true/false = simulated flight state
local initialized = false
local pollFrame, eventFrame

local function ensureDB()
	if T.Settings and T.Settings.Ensure then
		return T.Settings.Ensure()
	end
	local db = FlightpathTouhouDB
	if type(db) ~= "table" then db = {} end
	if type(db.play) ~= "table" then db.play = {} end
	if db.play.autoOpen == nil then db.play.autoOpen = true end
	if db.play.autoClose == nil then db.play.autoClose = true end
	FlightpathTouhouDB = db
	T.DB = db
	return db.play
end

function Flight.Settings()
	return ensureDB()
end

function Flight.Set(key, value)
	if T.Settings and T.Settings.SetBool then
		return T.Settings.SetBool(key, value)
	end
	local play = ensureDB()
	play[key] = value and true or false
	return play[key]
end

function Flight.IsFlightActive()
	return flightActive
end

function Flight.GetDebugTaxi()
	return debugTaxi
end

function Flight.SetDebugTaxi(value)
	-- nil/auto uses the real UnitOnTaxi; otherwise true/false simulate a flight.
	debugTaxi = value
	pollElapsed = POLL_INTERVAL -- sample immediately on the next update
end

local function rawOnTaxi()
	if debugTaxi ~= nil then return debugTaxi end
	if type(UnitOnTaxi) == "function" then
		local ok, value = pcall(UnitOnTaxi, "player")
		return ok and value and true or false
	end
	return false
end

local function startFlight()
	flightActive = true
	pendingStart = 0
	local play = ensureDB()
	if play.autoOpen and T.Play and T.Play.Open then
		if not T.Play.IsShown() then
			if T.Play.Open() then
				T.Print("Taxi flight started - Stage 1 card opened. Click Start Stage 1 or Resume Run.")
			end
		end
	end
end

local function endFlight()
	flightActive = false
	pendingStart = 0
	local play = ensureDB()
	if not (T.Play and T.Play.IsShown and T.Play.IsShown()) then return end
	local practice = T.Play.IsPractice and T.Play.IsPractice() or false
	if T.Play._GetPhase and T.Play._GetPhase() == "playing" then
		T.Play.Pause("flight ended", "landing")
	end
	if play.autoClose then
		T.Play.Close("landing")
		if practice then
			T.Print("Flight ended - Stage 1 closed (practice run; no run saved).")
		else
			T.Print("Flight ended - Stage 1 closed; run saved (Resume Run).")
		end
	else
		if practice then
			T.Print("Flight ended - Stage 1 paused; the card stays open (practice run, no run saved).")
		else
			T.Print("Flight ended - Stage 1 paused; the card stays open (run saved).")
		end
	end
end

local function sample()
	local onTaxi = rawOnTaxi()
	if not flightActive then
		if onTaxi then
			pendingStart = pendingStart + 1
			if pendingStart >= 2 then startFlight() end
		else
			pendingStart = 0
		end
	elseif not onTaxi then
		endFlight()
	end
end

function Flight.PollNow()
	pollElapsed = 0
	sample()
end

local function pauseIfPlaying(reason, message)
	if T.Play and T.Play.IsShown and T.Play.IsShown() and T.Play._GetPhase and T.Play._GetPhase() == "playing" then
		T.Play.Pause(reason)
		if message then T.Print(message) end
	end
end

local function onEvent(event)
	if not initialized then return end
	if event == "PLAYER_REGEN_DISABLED" then
		pauseIfPlaying("entered combat", "Entered combat - Stage 1 paused and keyboard released.")
	elseif event == "PLAYER_ENTERING_WORLD" then
		pauseIfPlaying("loading screen", "Loading screen - Stage 1 paused and keyboard released.")
	elseif event == "PLAYER_DEAD" then
		pauseIfPlaying("you died", "You died - Stage 1 paused.")
	elseif event == "PLAYER_LOGOUT" then
		if T.Play and T.Play.IsShown and T.Play.IsShown() then T.Play.Close() end
	elseif event == "PLAYER_CONTROL_GAINED" then
		Flight.PollNow()
	end
end

function Flight.Init()
	if initialized then return end
	initialized = true
	ensureDB()
	pollElapsed = 0
	flightActive = false
	pendingStart = 0

	pollFrame = CreateFrame("Frame")
	pollFrame:SetScript("OnUpdate", function(_, elapsed)
		if not initialized then return end
		elapsed = tonumber(elapsed) or 0
		if elapsed < 0 then elapsed = 0 end
		pollElapsed = pollElapsed + elapsed
		while pollElapsed >= POLL_INTERVAL do
			pollElapsed = pollElapsed - POLL_INTERVAL
			sample()
		end
	end)

	eventFrame = CreateFrame("Frame")
	for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD", "PLAYER_DEAD",
		"PLAYER_LOGOUT", "PLAYER_CONTROL_GAINED" }) do
		eventFrame:RegisterEvent(event)
	end
	eventFrame:SetScript("OnEvent", function(_, event) onEvent(event) end)
end

function Flight._SetInitializedForTests(value)
	initialized = value and true or false
end

return Flight
