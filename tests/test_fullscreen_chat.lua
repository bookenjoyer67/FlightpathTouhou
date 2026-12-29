-- 1.1.0: fullscreen chat toast. Listens to public chat message events while
-- the addon is open, shows one compact fading speaker+text line (colored by
-- channel, refreshed rather than stacked, auto-hide ~10s) only in fullscreen
-- mode, with a persisted "Show chat in fullscreen" toggle (default ON) that
-- immediately hides/shows the existing toast, no mouse/focus capture, and no
-- interference with render counters.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: fullscreen_chat (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play = env.M, env.T, env.T.Play
local Settings = T.Settings
H.eq(T.VERSION, "1.1.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")

-- ------------------------------------------------------------ defaults/state
H.eq(Settings.GetShowChatFullscreen(), true, "showChatFullscreen defaults on")
H.eq(db.play.showChatFullscreen, true, "showChatFullscreen persisted plain true")
H.contains(table.concat(Settings.SummaryLines(), "\n"), "showChatFullscreen: on", "settings summary includes chat toggle")
H.eq(Play._GetPhase(), "menu", "menu shown")
H.eq(Play.IsFullscreen(), false, "windowed by default")
local toast = Play._GetChatToast()
H.check(toast.frame ~= nil and toast.textWidget ~= nil, "chat toast frame + text exist")
H.eq(toast.shown, false, "toast hidden at boot")
H.eq(toast.mouseEnabled, false, "toast frame not mouse-enabled")
H.eq(toast.keyboardEnabled, false, "toast frame not keyboard-enabled")
H.eq(toast.focused, false, "toast never focused")
H.eq(toast.duration, 10, "toast duration ~10s")
H.eq(toast.fade, 1, "toast fade window 1s")

-- ------------------------------------------------------------ hidden windowed
M.SendEvent("CHAT_MSG_SAY", "windowed hello", "Alice")
toast = Play._GetChatToast()
H.eq(toast.shown, false, "chat toast hidden in windowed mode")
H.eq(toast.active, false, "windowed chat not stored")
H.eq(toast.textWidget:GetText(), "", "windowed chat leaves toast text empty")

-- ------------------------------------------------------------ shown in fullscreen
env.command("/fpttouhou fullscreen on")
H.eq(Play.IsFullscreen(), true, "fullscreen active")
local perf0 = Play._GetPerfMetrics()
local textUpdates0 = perf0.textUpdates
local renderStats = {}
for k, v in pairs(Play._GetRenderStats()) do
	if type(v) == "number" or type(v) == "boolean" then renderStats[k] = v end
end
M.SendEvent("CHAT_MSG_SAY", "hello fullscreen", "Alice")
toast = Play._GetChatToast()
H.eq(toast.shown, true, "chat toast shown on event in fullscreen")
H.eq(toast.active, true, "toast active")
H.eq(toast.event, "CHAT_MSG_SAY", "event recorded")
H.eq(toast.line, "Alice: hello fullscreen", "toast line speaker + text")
H.eq(toast.textWidget:GetText(), "Alice: hello fullscreen", "font string text")
H.check(toast.textWidget.textColor ~= nil, "text color set")
H.near(toast.textWidget.textColor[1], 0.96, 1e-9, "text color r matches channel")
H.near(toast.textWidget.textColor[2], 0.96, 1e-9, "text color g matches channel")
H.check(toast.color ~= nil and toast.color[1] == 0.96 and toast.color[2] == 0.96, "say color coding")
H.near(toast.timer, 10, 1e-6, "toast timer starts at duration")
H.near(toast.alpha, 1, 1e-6, "toast alpha starts opaque")
local frame = toast.frame
local rect = M.GetScreenRect(frame)
local st = Play._GetLayoutState()
H.check(rect ~= nil and rect.width > 0 and rect.height > 0, "toast has screen rect")
H.check(rect.left >= st.playfield.left - 1e-6 and rect.right <= st.playfield.right + 1e-6
	and rect.top <= st.playfield.top + 1e-6 and rect.bottom >= st.playfield.bottom - 1e-6,
	"toast inside fullscreen playfield")
H.check(rect.left >= st.frame.left - 1e-6 and rect.right <= st.frame.right + 1e-6
	and rect.top <= st.frame.top + 1e-6 and rect.bottom >= st.frame.bottom - 1e-6,
	"toast inside fullscreen frame")
local cx, cy = (rect.left + rect.right) / 2, (rect.bottom + rect.top) / 2
H.check(M.MouseTargetAt(cx, cy) ~= frame, "toast does not block mouse input")
H.eq(frame.mouseEnabled, false, "toast frame mouseEnabled false")
H.eq(frame.keyboardEnabled, false, "toast frame not keyboard enabled")

-- Chat events do not perturb render counters in the headless harness.
H.eq(Play._GetPerfMetrics().textUpdates, textUpdates0, "chat toast does not bump render textUpdates")
for k, v in pairs(renderStats) do
	H.eq(Play._GetRenderStats()[k], v, "render stat unchanged by chat event: " .. k)
end

-- Refresh replaces the last message (no stacking / flooding) and resets timer.
M.SendEvent("CHAT_MSG_PARTY", "first party", "Bob")
toast = Play._GetChatToast()
H.eq(toast.frame, frame, "same single toast frame reused")
H.eq(toast.line, "Bob: first party", "party line")
H.eq(toast.event, "CHAT_MSG_PARTY", "party event")
H.check(toast.color[1] == 0.55 and toast.color[2] == 0.78, "party color coding")
H.near(toast.timer, 10, 1e-6, "timer reset")
M.SendEvent("CHAT_MSG_GUILD", "second guild", "Carol")
toast = Play._GetChatToast()
H.eq(toast.line, "Carol: second guild", "latest message replaces previous")
H.eq(toast.event, "CHAT_MSG_GUILD", "guild event")
H.check(toast.color[1] == 0.38 and toast.color[2] == 0.95, "guild color coding")
H.eq(toast.frame, frame, "still one reusable toast frame")

-- Channel label, system and monster/whisper events are supported and sanitized.
M.SendEvent("CHAT_MSG_CHANNEL", "channel hello", "Dave", 0, "World")
toast = Play._GetChatToast()
H.eq(toast.line, "[World] Dave: channel hello", "channel line includes channel name")
H.check(toast.color[1] == 0.92 and toast.color[2] == 0.78, "channel color coding")
M.SendEvent("CHAT_MSG_SYSTEM", "server restart soon")
toast = Play._GetChatToast()
H.eq(toast.line, "System: server restart soon", "system line")
H.check(toast.color[1] == 0.96 and toast.color[2] == 0.86, "system color coding")
M.SendEvent("CHAT_MSG_MONSTER_YELL", "beware", "Rumia")
toast = Play._GetChatToast()
H.eq(toast.line, "Rumia: beware", "monster line")
M.SendEvent("CHAT_MSG_WHISPER", "secret", "Eve")
toast = Play._GetChatToast()
H.eq(toast.line, "Eve: secret", "whisper line")
H.check(toast.color[1] == 1.0 and toast.color[2] == 0.58, "whisper color coding")

local longText = "line1\nline2\t" .. string.rep("x", 400)
M.SendEvent("CHAT_MSG_YELL", longText, "Frank")
toast = Play._GetChatToast()
H.check(toast.line:find("\n", 1, true) == nil and toast.line:find("\t", 1, true) == nil,
	"control characters sanitized")
H.check(#toast.line <= 240, "line bounded")
H.eq(#toast.line, 240, "long line truncated to max chars")
H.eq(toast.line:sub(-3), "...", "truncated line ends with ellipsis")
H.contains(toast.line, "Frank: line1 line2", "speaker + sanitized text kept")

-- ------------------------------------------------------------ fade + auto-hide
M.SendEvent("CHAT_MSG_SAY", "fade test", "Gina")
for _ = 1, 34 do env.step(0.25) end -- 8.5s elapsed
toast = Play._GetChatToast()
H.eq(toast.shown, true, "still shown at 8.5s")
H.near(toast.timer, 1.5, 0.05, "timer counts down")
H.near(toast.alpha, 1, 1e-6, "fully opaque before fade window")
env.step(1.0)
toast = Play._GetChatToast()
H.eq(toast.shown, true, "still shown at 9.5s")
H.near(toast.timer, 0.5, 0.05, "timer near fade end")
H.near(toast.alpha, 0.5, 0.06, "fades during last second")
env.step(0.6)
toast = Play._GetChatToast()
H.eq(toast.shown, false, "auto-hidden after ~10s")
H.eq(toast.active, false, "inactive after auto-hide")

-- ------------------------------------------------------------ setting toggle
M.SendEvent("CHAT_MSG_PARTY", "toggle me", "Hank")
toast = Play._GetChatToast()
H.eq(toast.shown, true, "toast shown before toggle")
H.eq(toast.line, "Hank: toggle me", "toast line before toggle")
H.check(Play.OpenSettings(), "open Settings panel")
local sb = Play._GetSettingsButtons()
H.check(sb.showChatFullscreen ~= nil, "Settings panel has chat toggle")
H.eq(sb.chatinfullscreen, sb.showChatFullscreen, "chat toggle alias exposed")
H.eq(sb.showChatFullscreen.label:GetText(), "Show chat in fullscreen: On", "chat toggle label on")
sb.showChatFullscreen:Click()
H.eq(Settings.GetShowChatFullscreen(), false, "toggle turns setting off")
H.eq(db.play.showChatFullscreen, false, "setting persisted plain false")
H.eq(sb.showChatFullscreen.label:GetText(), "Show chat in fullscreen: Off", "label off")
toast = Play._GetChatToast()
H.eq(toast.shown, false, "existing toast hidden immediately on toggle off")
H.check(toast.active, "existing toast state kept while disabled")
local oldLine = toast.line
M.SendEvent("CHAT_MSG_GUILD", "suppressed", "Ivy")
toast = Play._GetChatToast()
H.eq(toast.shown, false, "chat suppressed while setting off")
H.eq(toast.line, oldLine, "suppressed message does not replace toast")
sb.showChatFullscreen:Click()
H.eq(Settings.GetShowChatFullscreen(), true, "toggle turns setting back on")
H.eq(db.play.showChatFullscreen, true, "setting persisted plain true")
H.eq(sb.showChatFullscreen.label:GetText(), "Show chat in fullscreen: On", "label on again")
toast = Play._GetChatToast()
H.eq(toast.shown, true, "existing toast shown immediately on toggle on")
H.eq(toast.line, oldLine, "existing toast content preserved")
sb.back:Click()
H.check(not Play.IsSettingsOpen(), "settings closed")

-- CLI command toggles and persists the same setting.
M.messages = {}
env.command("/fpttouhou chatfullscreen off")
H.check(H.findMessage(env, "chatfullscreen: off") ~= nil, "chatfullscreen off command")
H.eq(Settings.GetShowChatFullscreen(), false, "command disables chat toast")
H.eq(Play._GetChatToast().shown, false, "command hides existing toast")
env.command("/fpttouhou chatfullscreen status")
H.check(H.findMessage(env, "chatfullscreen: off") ~= nil, "chatfullscreen status off")
env.command("/fpttouhou chatfullscreen on")
H.check(H.findMessage(env, "chatfullscreen: on") ~= nil, "chatfullscreen on command")
H.eq(Settings.GetShowChatFullscreen(), true, "command enables chat toast")
env.command("/fpttouhou chatfullscreen bogus")
H.check(H.findMessage(env, "usage: /fpttouhou chatfullscreen") ~= nil, "chatfullscreen usage")
env.command("/fpttouhou help")
H.check(H.findMessage(env, "/fpttouhou chatfullscreen") ~= nil, "help mentions chatfullscreen")

-- ------------------------------------------------------------ fullscreen toggle + close
env.command("/fpttouhou fullscreen off")
H.eq(Play.IsFullscreen(), false, "windowed again")
H.eq(Play._GetChatToast().shown, false, "toast hidden when leaving fullscreen")
env.command("/fpttouhou fullscreen on")
H.eq(Play._GetChatToast().shown, true, "active toast restored on returning to fullscreen")
env.command("/fpttouhou fullscreen off")
M.SendEvent("CHAT_MSG_SAY", "ignored windowed", "Jack")
H.eq(Play._GetChatToast().shown, false, "windowed message ignored")
H.check(Play._GetChatToast().line ~= "Jack: ignored windowed", "windowed message not stored")
env.command("/fpttouhou fullscreen on")
M.SendEvent("CHAT_MSG_SAY", "close test", "Kate")
H.eq(Play._GetChatToast().shown, true, "toast shown before close")
Play.Close()
H.eq(Play._GetPhase(), "hidden", "closed")
toast = Play._GetChatToast()
H.eq(toast.shown, false, "toast hidden on close")
H.eq(toast.active, false, "toast reset on close")
H.eq(toast.textWidget:GetText(), "", "toast text cleared on close")
H.check(Play.Open(), "reopen")
H.eq(Play.IsFullscreen(), true, "reopen stays fullscreen")
H.eq(Play._GetChatToast().shown, false, "no stale toast after reopen")

-- ------------------------------------------------------------ persistence/sanitize
local envOff = H.boot({ dataPack = true, seed = { play = { showChatFullscreen = false, playFullscreen = true } } })
H.eq(envOff.T.Settings.GetShowChatFullscreen(), false, "reload restores showChatFullscreen off")
H.eq(envOff.T.Play.IsFullscreen(), true, "reload instance fullscreen")
envOff.M.SendEvent("CHAT_MSG_SAY", "should be suppressed", "Liam")
H.eq(envOff.T.Play._GetChatToast().shown, false, "persisted off suppresses fullscreen toast")
local envBad = H.boot({ dataPack = true, seed = { play = { showChatFullscreen = "yes" } } })
H.eq(envBad.T.Settings.GetShowChatFullscreen(), true, "corrupt showChatFullscreen sanitized to default on")
H.eq(rawget(_G, "FlightpathTouhouDB").play.showChatFullscreen, true, "sanitized plain true persisted")
H.assertSerializable(rawget(_G, "FlightpathTouhouDB"), "final DB plain")

H.finish("fullscreen_chat")
