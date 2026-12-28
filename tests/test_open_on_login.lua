-- Optional play-window auto-open at login/start (0.61.0): persistent
-- play.openOnLogin boolean default true, Settings panel toggle, chat command,
-- no play/bench fallback when off, manual + taxi autoOpen behavior unaffected.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: open_on_login (skipped: local data pack not generated)")
	return
end
probe:close()

-- ------------------------------------------------- default shows like before
local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
H.eq(T.VERSION, "0.100.0", "addon version")
H.eq(Settings.GetBool("openOnLogin"), true, "openOnLogin defaults on")
H.eq(Settings.GetOpenOnLogin(), true, "GetOpenOnLogin defaults on")
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, true, "openOnLogin persisted plain true")
H.check(Play.IsShown() and Play._GetPhase() == "menu", "default login opens the play menu")
local summary = table.concat(Settings.SummaryLines(), "\n")
H.contains(summary, "openOnLogin: on", "settings summary reports openOnLogin")

-- Settings panel toggle.
H.check(Play.OpenSettings(), "settings panel opens")
local sb = Play._GetSettingsButtons()
H.check(sb.openOnLogin ~= nil, "settings panel has Open on login toggle")
H.eq(sb.openOnLogin.label:GetText(), "Open on login: On", "toggle label on")
sb.openOnLogin:Click()
H.eq(Settings.GetOpenOnLogin(), false, "panel click turns openOnLogin off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, false, "panel toggle persisted off")
H.eq(sb.openOnLogin.label:GetText(), "Open on login: Off", "toggle label off")
sb.openOnLogin:Click()
H.eq(Settings.GetOpenOnLogin(), true, "panel click turns openOnLogin back on")
H.eq(sb.openOnLogin.label:GetText(), "Open on login: On", "toggle label on again")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "settings closed")

-- Chat command on/off/toggle/status/alias/usage on the default instance.
env.command("/fpttouhou loginopen off")
H.check(H.findMessage(env, "loginopen: off") ~= nil, "loginopen off chat")
H.eq(Settings.GetOpenOnLogin(), false, "command turns openOnLogin off")
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, false, "command off persisted")
env.command("/fpttouhou loginopen status")
H.check(H.findMessage(env, "loginopen: off") ~= nil, "loginopen status prints off")
env.command("/fpttouhou loginopen toggle")
H.check(H.findMessage(env, "loginopen: on") ~= nil, "loginopen toggle chat")
H.eq(Settings.GetOpenOnLogin(), true, "toggle turns on")
env.command("/fpttouhou openonlogin off")
H.eq(Settings.GetOpenOnLogin(), false, "openonlogin alias turns off")
env.command("/fpttouhou loginopen bogus")
H.check(H.findMessage(env, "usage: /fpttouhou loginopen") ~= nil, "loginopen usage on bad argument")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "default DB plain")

-- --------------------------------------------- off: no auto-open or fallback
local envOff = H.boot({ dataPack = true, apiCostMs = 0.00005, seed = { play = { openOnLogin = false } } })
local MOff, TOff, PlayOff = envOff.M, envOff.T, envOff.T.Play
H.eq(TOff.Settings.GetOpenOnLogin(), false, "off restored from SavedVariables")
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, false, "off remains plain false")
H.check(not PlayOff.IsShown(), "login does not open the play window when off")
H.eq(PlayOff._GetPhase(), "hidden", "play window stays hidden")
H.check(not TOff.Stage1.IsShown(), "data-check window not opened as fallback")
local benchFrame = envOff.UI._GetFrame()
H.check(benchFrame == nil or not benchFrame:IsShown(), "bench window not opened as fallback")
envOff.frames(10)
H.check(not PlayOff.IsShown(), "still hidden on later frames")

-- Manual open still works.
envOff.command("/fpttouhou play")
H.check(PlayOff.IsShown() and PlayOff._GetPhase() == "menu", "/fpttouhou play opens manually when off")
-- Settings panel toggle works from the manually opened window.
H.check(PlayOff.OpenSettings(), "settings panel opens manually")
local sbOff = PlayOff._GetSettingsButtons()
H.eq(sbOff.openOnLogin.label:GetText(), "Open on login: Off", "panel reflects off setting")
sbOff.openOnLogin:Click()
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, true, "panel toggles on from off")
sbOff.openOnLogin:Click()
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, false, "panel toggles back off")
sbOff.back:Click()
PlayOff.Close()
H.check(not PlayOff.IsShown(), "manual window closed")

-- Taxi autoOpen is independent of the login setting.
envOff.command("/fpttouhou debug taxi on")
H.check(envOff.runUntil(function() return TOff.Flight.IsFlightActive() and PlayOff.IsShown() and PlayOff._GetPhase() == "menu" end, 3),
	"taxi autoOpen still opens the play window with openOnLogin off")
envOff.command("/fpttouhou debug taxi off")
H.check(envOff.runUntil(function() return not TOff.Flight.IsFlightActive() and not PlayOff.IsShown() end, 3),
	"taxi landing closes the play window")
envOff.command("/fpttouhou debug taxi auto")

-- Turning the setting back on lets a later login/world event open the window.
envOff.command("/fpttouhou loginopen on")
H.eq(TOff.Settings.GetOpenOnLogin(), true, "command turns openOnLogin on")
MOff.messages = {}
MOff.SendEvent("PLAYER_LOGIN")
H.check(PlayOff.IsShown() and PlayOff._GetPhase() == "menu", "login opens once setting is enabled")
H.check(H.findMessage(envOff, "Flightpath Touhou ready") ~= nil, "enabled login prints ready message")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "off DB plain")

-- ------------------------------------------------------- sanitize corrupt
local envBad = H.boot({ dataPack = true, seed = { play = { openOnLogin = "nope", music = true } } })
H.eq(envBad.T.Settings.GetOpenOnLogin(), true, "non-boolean openOnLogin sanitized to default true")
H.eq(rawget(_G, "FlightpathTouhouDB").play.openOnLogin, true, "sanitized true persisted")
H.check(envBad.T.Play.IsShown() and envBad.T.Play._GetPhase() == "menu", "sanitized default still auto-opens")

print("ALL OK: open_on_login")
