-- 1.4.0 dialogue translation overlay ("anime subtitles"):
-- thcrap jdiff key matching/normalisation from the real pack data, locale
-- selection/persistence/sanitization, delay timing (0/default/clamped/pause/
-- replay), overlay appears/hides/advances, covers the Japanese text rect,
-- locale off/no translation/no translations in pack, windowed + fullscreen,
-- no per-frame text churn and identical deterministic replay final state.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: subtitles (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings = env.M, env.T, env.T.Play, env.T.Settings
H.eq(T.VERSION, "1.6.0", "addon version")
local db = rawget(_G, "FlightpathTouhouDB")
H.check(Play.Open(), "open play window loads the pack")
local data = T.Stage1.LoadPack()
H.check(data ~= nil, "local data pack loaded")
H.eq(data.packVersion, "0.8.7", "data pack 0.8.5")
H.check(type(data.translations) == "table", "pack has translations table")
local tr = data.translations
H.check(type(tr.en) == "table", "pack has English translations (thcrap lang_en)")
H.eq(tr.en.source, "thcrap thpatch lang_en", "translation source recorded")
local Subtitles = T.Subtitles
H.check(Subtitles ~= nil, "T.Subtitles module loaded")

-- ------------------------------------------------------------ markup normalisation
do
	local plain, speaker, color = Subtitles.NormalizeMarkup('<c$Reimu:$12345678> "Ah, this is how summer should be.')
	H.eq(plain, '"Ah, this is how summer should be.', "speaker+colour tag stripped")
	H.eq(speaker, "Reimu", "speaker extracted")
	H.eq(color, "12345678", "colour extracted")
	plain, speaker, color = Subtitles.NormalizeMarkup('<c$$12345678"> You wouldn\'t even be able to get any sunflower oil.')
	H.eq(plain, "You wouldn't even be able to get any sunflower oil.", "continuation colour tag stripped")
	H.eq(speaker, nil, "continuation has no speaker")
	H.eq(color, "12345678", "continuation colour extracted")
	plain, speaker, color = Subtitles.NormalizeMarkup("<c$Rumia$Youkai of the Dusk>")
	H.eq(plain, "Youkai of the Dusk", "speaker$text form keeps text")
	H.eq(speaker, "Rumia", "speaker$text form extracts speaker")
	H.eq(color, nil, "speaker$text form has no colour")
	plain, speaker, color = Subtitles.NormalizeMarkup("So you <i$are> strong, then.")
	H.eq(plain, "So you are strong, then.", "inline i$ tag keeps text")
	H.eq(speaker, nil, "inline tag no speaker")
	plain, speaker, color = Subtitles.NormalizeMarkup("plain  line ")
	H.eq(plain, "plain  line ", "plain line preserved")
	H.eq(speaker, nil, "plain line no speaker")
	H.eq(Subtitles.ColorFromMarkup("12345678"), nil, "dark placeholder colour falls back")
	local bright = Subtitles.ColorFromMarkup("ffffff")
	H.check(bright ~= nil and bright[1] == 1 and bright[2] == 1 and bright[3] == 1, "bright markup colour accepted")
	local block = Subtitles.NormalizeBlock({
		'<c$Reimu:$12345678> "Line one',
		'<c$$12345678"> line two"',
	})
	H.eq(#block.lines, 2, "normalize block preserves line breaks")
	H.eq(block.speaker, "Reimu", "block speaker")
	H.eq(block.lines[1], '"Line one', "block line 1")
	H.eq(block.lines[2], 'line two"', "block line 2")
	local packed = tr.en["end"]["end00"]["15"]
	H.eq(packed.speaker, "Reimu", "ending jdiff ingested/normalised speaker")
	H.eq(packed.color, "12345678", "ending jdiff ingested/normalised colour")
	H.eq(packed.lines[1], '"Ah, this is how summer should be.', "ending line normalised")
	H.check(tr.en["end"]["end00"]["#63"] ~= nil, "ending extra # keys preserved")
	H.eq(#Subtitles.AvailableLocales(tr), 1, "one locale in pack")
	H.eq(Subtitles.AvailableLocales(tr)[1], "en", "en locale listed")
end

-- ------------------------------------------------------------ real msg jdiff key matching
do
	local expected = { 32, 25, 35, 38, 57, 59, 122 }
	local total = 0
	for stage = 1, 7 do
		local stageTr = tr.en.msg[tostring(stage)]
		H.check(type(stageTr) == "table", "stage " .. stage .. " translations present")
		local count = 0
		local scripts = data.stages[stage].dialogue.scripts
		for scriptKey, entries in pairs(stageTr) do
			local sidx = tonumber(scriptKey)
			local instrs = scripts[sidx]
			H.check(type(instrs) == "table", "translation script exists in msg data: stage " .. stage .. " script " .. scriptKey)
			-- Every translation key must be derivable from a real text instruction.
			local valid = {}
			for i = 1, #instrs do
				local k = Subtitles.BlockKeyAt(instrs, i)
				if k then valid[k] = true end
			end
			for key, entry in pairs(entries) do
				H.check(valid[key] == true, "jdiff key matches an instruction: stage " .. stage .. " script " .. scriptKey .. " key " .. key)
				H.check(type(entry.lines) == "table" and #entry.lines >= 1, "entry has lines: " .. key)
				count = count + 1
			end
		end
		H.eq(count, expected[stage], "matched translation count stage " .. stage)
		total = total + count
	end
	H.eq(total, 368, "total matched dialogue keys")
	local s1 = tr.en.msg["1"]["0"]
	H.check(s1["60_0"] ~= nil and s1["60_1"] ~= nil, "same-time duplicate slot-0 keys 60_0/60_1")
	H.eq(s1["60_0"].lines[1], "It's been a while since my last job.", "60_0 translation")
	H.eq(s1["60_1"].lines[1], "It sure feels great out.", "60_1 translation")
	H.eq(#s1["61_0"].lines, 2, "61_0 two-line block")
	H.eq(s1["61_0"].lines[1], "There aren't many evil spirits about", "61_0 line 1")
	H.eq(s1["61_0"].lines[2], "during the day, so I'm trying my luck at night...", "61_0 line 2")
	H.eq(s1["62_0"].lines[2], "I'm not sure where to go.", "62_0 includes later slot-1 line translation")
	H.eq(s1["135_h1_0"].speaker, "Rumia", "135 h1 header speaker")
	H.eq(s1["135_h1_0"].lines[1], "Youkai of the Dusk", "135 h1 header line 1")
	H.eq(tr.en.msg["3"]["1"]["63_0"], nil, "unmatched stage 3 script 1 key 63_0 ignored")
	H.eq(tr.en.msg["3"]["1"]["64_0"], nil, "unmatched stage 3 script 1 key 64_0 ignored")
	H.eq(tr.en.msg["3"]["1"]["61_0"].lines[1], "Alright, I'll have you show me the way.", "matched stage 3 script 1 key")
	-- Manifest records matched/unmatched per stage.
	local mf = io.open(H.DATA_DIR .. "/manifest.json", "rb")
	local manifest = mf:read("*a")
	mf:close()
	H.contains(manifest, '"matched": 35', "manifest stage 3 matched count")
	H.contains(manifest, '"unmatched": 2', "manifest stage 3 unmatched count")
	H.contains(manifest, '"unmatchedKeys": [', "manifest unmatched keys listed")
	H.contains(manifest, '"endFiles": 6', "manifest ending file count")
	H.contains(manifest, '"endEntries": 107', "manifest ending entry count")
end

-- ------------------------------------------------------------ locale settings / sanitization / commands
do
	H.eq(Settings.GetLocale(), "en", "locale defaults en when pack has en")
	H.eq(Settings.GetSubtitlesEnabled(), true, "subtitles default on")
	H.near(Settings.GetSubtitleDelay(), 0.4, 1e-9, "subtitle delay default 0.4")
	local summary = table.concat(Settings.SummaryLines(), "\n")
	H.contains(summary, "locale: en", "settings summary locale")
	H.contains(summary, "subtitleDelay: 0.4", "settings summary delay")
	H.eq(db.play.locale, "en", "locale persisted plain en")
	H.near(db.play.subtitleDelay, 0.4, 1e-9, "delay persisted plain 0.4")
	local ok, res = Settings.SetLocale("fr")
	H.eq(ok, false, "unknown locale rejected when pack loaded")
	H.eq(Settings.GetLocale(), "en", "locale unchanged after rejected set")
	H.eq(Settings.SetSubtitleDelay(99), 3.0, "delay clamps to 3.0")
	H.eq(Settings.SetSubtitleDelay(-1), 0.0, "delay clamps to 0.0")
	H.eq(Settings.SetSubtitleDelay("bad"), nil, "bad delay rejected")
	Settings.SetSubtitleDelay(0.4)
	-- Sanitization of corrupt SavedVariables.
	db.play.locale = 42
	db.play.subtitleDelay = "oops"
	Settings.Ensure()
	H.eq(db.play.locale, "en", "corrupt locale sanitized to default en")
	H.near(db.play.subtitleDelay, 0.4, 1e-9, "corrupt delay sanitized default")
	db.play.locale = "xx"
	Settings.Ensure()
	H.eq(db.play.locale, "en", "unknown stored locale sanitized to default")
	db.play.locale = "off"
	Settings.Ensure()
	H.eq(db.play.locale, "off", "explicit off preserved by sanitize")
	Settings.SetLocale("en")
	-- Commands.
	M.messages = {}
	env.command("/fpttouhou locale list")
	H.check(H.findMessage(env, "locales in pack: en") ~= nil, "locale list command")
	env.command("/fpttouhou locale off")
	H.eq(Settings.GetLocale(), "off", "locale off command")
	H.eq(db.play.locale, "off", "locale off persisted")
	env.command("/fpttouhou locale en")
	H.eq(Settings.GetLocale(), "en", "locale en command")
	M.messages = {}
	env.command("/fpttouhou locale fr")
	H.check(H.findMessage(env, "not available") ~= nil, "unknown locale command reports error")
	env.command("/fpttouhou subtitle status")
	H.check(H.findMessage(env, "subtitles: on") ~= nil, "subtitle status command")
	H.check(H.findMessage(env, "delay: 0.40s") ~= nil, "subtitle status delay")
	env.command("/fpttouhou subtitle off")
	H.eq(Settings.GetLocale(), "off", "subtitle off command")
	env.command("/fpttouhou subtitle toggle")
	H.eq(Settings.GetLocale(), "en", "subtitle toggle command on")
	env.command("/fpttouhou subtitle delay 2.5")
	H.near(Settings.GetSubtitleDelay(), 2.5, 1e-9, "subtitle delay command")
	env.command("/fpttouhou subtitle delay 99")
	H.near(Settings.GetSubtitleDelay(), 3.0, 1e-9, "subtitle delay command clamps high")
	Settings.SetSubtitleDelay(0.4)
	-- Settings panel Subtitles row.
	H.check(Play.OpenSettings(), "open settings panel")
	local sb = Play._GetSettingsButtons()
	H.check(sb.subtitles ~= nil, "settings panel has subtitles toggle row")
	H.eq(sb.subtitles.label:GetText(), "Subtitles: On", "settings subtitles label On")
	sb.subtitles:Click()
	H.eq(Settings.GetLocale(), "off", "settings toggle turns subtitles off")
	H.eq(sb.subtitles.label:GetText(), "Subtitles: Off", "settings subtitles label Off")
	sb.subtitles:Click()
	H.eq(Settings.GetLocale(), "en", "settings toggle turns subtitles back on")
	Play.CloseSettings()
end

-- ------------------------------------------------------------ dialogue helpers
local function freshRun()
	Play.Close()
	H.check(Play.Open(), "open play window")
	Play.Restart()
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	return sim, combat
end

local function startDialogue(sim, scriptId)
	sim.msgActive = true
	sim.msgScript = scriptId
	sim.msgScriptId = scriptId
	sim.msgAdvances = 0
end

local function waitForKey(key, maxSteps)
	for _ = 1, maxSteps or 400 do
		env.step(1 / 60)
		local v = Play._GetVisual()
		local d = v and v.dialogue
		if d and d.subKey == key then return d end
	end
	error("dialogue key did not appear: " .. tostring(key))
end

local function rectCovers(outer, inner, label)
	H.check(outer.x <= inner.x + 1e-9, label .. ": left covers")
	H.check(outer.y <= inner.y + 1e-9, label .. ": top covers")
	H.check(outer.x + outer.w >= inner.x + inner.w - 1e-9, label .. ": right covers")
	H.check(outer.y + outer.h >= inner.y + inner.h - 1e-9, label .. ": bottom covers")
end

local function assertHidden(label)
	local st = Play._GetSubtitleState()
	H.eq(st.visible, false, label .. ": state hidden")
	local w = Play._GetSubtitleWidgets()
	H.check(not w.frame:IsShown(), label .. ": frame hidden")
	H.check(not w.bg:IsShown(), label .. ": backing hidden")
	H.check(not w.text:IsShown(), label .. ": text hidden")
end

-- ------------------------------------------------------------ delay timing (default) + overlay/hide/advance
do
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0.4)
	local sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	local st = Play._GetSubtitleState()
	H.eq(st.visible, false, "JP shows first; overlay waits for delay")
	H.eq(st.age, 0, "line appearance resets subtitle age")
	H.eq(st.delayTicks, 24, "0.4s = 24 ticks at 60 Hz")
	-- 23 more ticks still hidden, 24th tick shows.
	for i = 1, 23 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "hidden one tick before delay")
	env.step(1 / 60)
	st = Play._GetSubtitleState()
	H.eq(st.visible, true, "overlay appears after 0.4s")
	H.eq(st.text, "It's been a while since my last job.\nIt sure feels great out.", "merged same-time two-row translation")
	H.eq(st.key, "60_1", "current block key")
	local w = Play._GetSubtitleWidgets()
	H.check(w.frame:IsShown() and w.bg:IsShown() and w.text:IsShown(), "overlay widgets visible")
	H.check(w.bg.color ~= nil and w.bg.color[4] >= 0.95, "backing is dark near-opaque")
	H.check(w.bg.color[1] < 0.1 and w.bg.color[2] < 0.1 and w.bg.color[3] < 0.1, "backing colour dark")
	H.check(w.frame:GetFrameLevel() > Play._GetView():GetFrameLevel(), "overlay frame above view layers")
	H.check(w.frame:GetFrameLevel() > Play._GetFrame():GetFrameLevel(), "overlay frame level valid")
	-- Backing covers the Japanese text rect (two-row dialogue layout).
	local jp = st.jp
	H.check(jp.w > 0 and jp.h >= 36, "two-row JP text rect measured")
	rectCovers(st.panel, jp, "two-row panel covers JP text")
	H.contains(w.text.text, "It's been a while since my last job.", "text widget shows English line 1")
	H.contains(w.text.text, "It sure feels great out.", "text widget shows English line 2")
	H.check(#w.text.text > 0 and w.text.text:find("\n", 1, true) ~= nil, "line break preserved")
	-- No per-frame text churn while visible/steady.
	local textCalls = M.textCalls
	local pointCalls = M.pointCalls
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(M.textCalls, textCalls, "no per-frame FontString SetText churn")
	H.eq(M.pointCalls, pointCalls, "no per-frame SetPoint churn")
	H.eq(Play._GetSubtitleState().text, st.text, "steady text unchanged")
	-- Skip (Z) hides immediately.
	local frame = Play._GetFrame()
	env.keyDown(frame, "Z")
	env.keyUp(frame, "Z")
	assertHidden("advance/skip")
	H.eq(sim.msgActive, false, "Z dismissed dialogue")
	-- Restart/close while overlay visible hides it.
	sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	for _ = 1, 26 do env.step(1 / 60) end
	H.check(Play._GetSubtitleState().visible, true, "overlay visible before close")
	Play.Close()
	assertHidden("close")
	-- New dialogue: two-line block 61_0 (slot0 + slot1 same time; the
	-- preceding WAIT op4 is 300 dialogue frames).
	sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("61_0", 700)
	st = Play._GetSubtitleState()
	H.eq(st.visible, false, "new block restarts delay")
	H.eq(st.age, 0, "new line age resets 0")
	-- Previous overlay hidden when line advances to new block.
	for _ = 1, 23 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "61_0 still waiting one tick before delay")
	env.step(1 / 60)
	st = Play._GetSubtitleState()
	H.check(st.visible, true, "two-row block overlay visible")
	H.eq(st.text, "There aren't many evil spirits about\nduring the day, so I'm trying my luck at night...", "two-row block text")
	rectCovers(st.panel, st.jp, "two-row 61_0 panel covers JP")
	H.check(st.jp.h >= 36, "two-row 61_0 JP rect spans both rows")
end

-- ------------------------------------------------------------ single-line layout (script 10)
do
	Settings.SetSubtitleDelay(0)
	local sim = freshRun()
	startDialogue(sim, 10)
	waitForKey("60_0", 200)
	local st = Play._GetSubtitleState()
	H.eq(st.visible, true, "delay 0 shows immediately on line appearance")
	H.eq(st.text, "This kinda feeling, it's...", "single-line block translation")
	local d = Play._GetVisual().dialogue
	H.check(d.lines[1] ~= nil and d.lines[2] == nil, "single-line JP layout")
	rectCovers(st.panel, st.jp, "single-line panel covers JP")
	H.check(st.jp.h <= 20, "single-line JP rect one row high")
	H.check(st.panel.h >= 20, "panel sits in dialogue box area")
	-- Panel stays within the 640x480 view.
	H.check(st.panel.x >= 0 and st.panel.y >= 0 and st.panel.x + st.panel.w <= 640 and st.panel.y + st.panel.h <= 480,
		"subtitle panel inside view")
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ pause-aware timing + locale off/no translation
do
	Settings.SetSubtitleDelay(0.2) -- 12 ticks
	local sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	for _ = 1, 5 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "not yet visible before pause")
	Play.Pause("paused")
	local agePaused = Play._GetSubtitleState().age
	local visPaused = Play._GetSubtitleState().visible
	for _ = 1, 30 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().age, agePaused, "pause freezes subtitle delay (no ticks)")
	H.eq(Play._GetSubtitleState().visible, visPaused, "pause keeps overlay frozen with JP")
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "resumed")
	for _ = 1, 6 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, false, "delay still not elapsed on resume")
	for _ = 1, 2 do env.step(1 / 60) end
	H.eq(Play._GetSubtitleState().visible, true, "overlay appears after remaining delay on resume")
	-- Toggling subtitles off hides the overlay immediately.
	Settings.SetLocale("off")
	env.step(1 / 60)
	assertHidden("locale off mid-dialogue")
	for _ = 1, 30 do env.step(1 / 60) end
	assertHidden("locale off stays hidden")
	Settings.SetLocale("en")
	env.step(1 / 60)
	H.eq(Play._GetSubtitleState().visible, true, "re-enabling locale shows translated block again")
	-- No translation for this script index (duplicate msg1 offset script 2 is
	-- not in the jdiff): JP dialogue shows, no overlay.
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0)
	sim = freshRun()
	startDialogue(sim, 2)
	waitForKey("60_1", 200)
	H.check(Play._GetVisual().dialogue.lines[1] ~= nil, "JP line exists for untranslated script")
	assertHidden("no translation entry")
	for _ = 1, 10 do env.step(1 / 60) end
	assertHidden("no translation stays hidden")
	-- No translations in pack at all: overlay hides and reports off.
	Settings.SetSubtitleDelay(0.4)
	sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	for _ = 1, 26 do env.step(1 / 60) end
	H.check(Play._GetSubtitleState().visible, true, "overlay visible before removing translations")
	data.translations = nil
	env.step(1 / 60)
	assertHidden("no translations in pack")
	H.eq(Settings.GetLocale(), "off", "no translations resolves locale off")
	data.translations = tr
	Settings.SetLocale("en")
end

-- ------------------------------------------------------------ fullscreen layouts (side columns + compact)
do
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0)
	local origW, origH = UIParent:GetWidth(), UIParent:GetHeight()
	UIParent:SetSize(1920, 1080)
	M.screenW, M.screenH = 1920, 1080
	Settings.SetPlayFullscreen(true)
	Play.RefreshLayoutScale()
	local sim = freshRun()
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	local st = Play._GetSubtitleState()
	H.check(st.visible, true, "fullscreen 1080p overlay visible")
	local layout = Play._GetLayoutState()
	rectCovers(st.panel, st.jp, "fullscreen side-column panel covers JP")
	H.eq(st.panel.x, layout.dialogue.x + 1, "fullscreen overlay anchored to dialogue layout x")
	H.eq(st.panel.y, layout.dialogue.y + 1, "fullscreen overlay anchored to dialogue layout y")
	H.eq(st.panel.w, layout.dialogue.w - 2, "fullscreen overlay width follows dialogue box")
	H.eq(layout.dialogue.shifted, false, "1080p fullscreen uses side-column dialogue layout")
	-- Compact narrow fullscreen layout rebases the dialogue box; overlay must
	-- follow it and still cover the JP text.
	Play.Close()
	UIParent:SetSize(1000, 1000)
	M.screenW, M.screenH = 1000, 1000
	Play.Open()
	Play.RefreshLayoutScale()
	Play.Restart()
	sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	startDialogue(sim, 0)
	waitForKey("60_1", 200)
	st = Play._GetSubtitleState()
	layout = Play._GetLayoutState()
	H.check(st.visible, true, "compact fullscreen overlay visible")
	H.check(layout.dialogue.shifted, true, "square fullscreen rebases dialogue box")
	H.eq(st.panel.x, layout.dialogue.x + 1, "compact overlay follows rebased x")
	rectCovers(st.panel, st.jp, "compact fullscreen panel covers JP")
	H.check(st.panel.x + st.panel.w <= 640, "compact overlay stays inside view width")
	Play.Close()
	Settings.SetPlayFullscreen(false)
	Play.RefreshLayoutScale()
	UIParent:SetSize(origW, origH)
	M.screenW, M.screenH = 1920, 1080
end

-- ------------------------------------------------------------ speaker/colour display (temporary entry override)
do
	Settings.SetSubtitleDelay(0)
	local sim = freshRun()
	local original = tr.en.msg["1"]["10"]["60_0"]
	local override = {
		lines = { "Spoken line" },
		speaker = "Rumia",
		color = "ffffff",
	}
	tr.en.msg["1"]["10"]["60_0"] = override
	startDialogue(sim, 10)
	waitForKey("60_0", 200)
	local st = Play._GetSubtitleState()
	H.eq(st.visible, true, "override overlay visible")
	H.eq(st.speaker, "Rumia", "speaker stored in overlay state")
	local w = Play._GetSubtitleWidgets()
	H.check(w.speaker:IsShown(), "speaker FontString shown")
	H.eq(w.speaker.text, "Rumia", "speaker FontString text")
	H.check(w.speaker.textColor ~= nil, "speaker text coloured")
	H.eq(w.text.text, "Spoken line", "body text shown")
	H.check(w.text.textColor ~= nil and w.text.textColor[1] > 0.9, "bright markup colour used")
	tr.en.msg["1"]["10"]["60_0"] = original
	Settings.SetSubtitleDelay(0.4)
	Play.Close()
end

-- ------------------------------------------------------------ replay playback: identical final state + subtitle timing
do
	local Replay = T.Replay
	local function makeRecord(ticks)
		local rec = Replay.NewRecorder({
			stage = 1, difficulty = 1, character = 0, shot = 0, seed = 4660,
			practice = false,
		})
		Replay.RecordInput(rec, 0, 0)
		Replay.RecordInput(rec, 5, Replay.EncodeInput({ shoot = true, right = true }))
		Replay.RecordInput(rec, 35, Replay.EncodeInput({ shoot = true }))
		Replay.RecordInput(rec, 70, 0)
		return Replay.Finish(rec, ticks, { score = 999, reason = "stopped" })
	end
	local ticks = 120
	local rec = makeRecord(ticks)
	H.check(rec ~= nil, "synthetic replay record valid")
	local function runReplay(locale)
		Settings.SetLocale(locale)
		Play.Close()
		H.check(Play.Open(), "open before replay")
		H.check(Play.StartReplay(rec), "StartReplay " .. locale)
		local steps = 0
		local snaps = {}
		local psim, pcombat = Play._GetSim(), Play._GetCombat()
		while Play._GetPhase() == "playing" and steps < ticks + 10 do
			env.step(1 / 60)
			steps = steps + 1
			snaps[#snaps + 1] = {
				tick = psim.tick, timeline = psim.timelineTime,
				x = psim.player.x, y = psim.player.y,
				score = psim.score, rng = psim.rngSeed,
				graze = psim.graze or 0, shots = pcombat.shotsFired or 0,
			}
		end
		local result = Play._GetReplayResult()
		return {
			steps = steps,
			reason = result and result.reason,
			score = result and result.score,
			ticks = result and result.ticks,
			snaps = snaps,
		}
	end
	local off = runReplay("off")
	local on = runReplay("en")
	H.eq(off.reason, "End of replay", "replay off finished")
	H.eq(on.reason, "End of replay", "replay on finished")
	H.eq(on.steps, off.steps, "replay step count identical with subtitles on/off")
	H.eq(on.score, off.score, "replay final score identical with subtitles on/off")
	H.eq(on.ticks, off.ticks, "replay final ticks identical")
	H.eq(#on.snaps, #off.snaps, "replay snapshot count identical")
	for i = 1, #off.snaps do
		local a, b = off.snaps[i], on.snaps[i]
		H.eq(a.tick, b.tick, "replay tick parity " .. i)
		H.eq(a.timeline, b.timeline, "replay timeline parity " .. i)
		H.near(a.x, b.x, 1e-12, "replay x parity " .. i)
		H.near(a.y, b.y, 1e-12, "replay y parity " .. i)
		H.eq(a.score, b.score, "replay score parity " .. i)
		H.eq(a.rng, b.rng, "replay RNG parity " .. i)
		H.eq(a.graze, b.graze, "replay graze parity " .. i)
		H.eq(a.shots, b.shots, "replay shots parity " .. i)
	end
	-- Subtitle delay runs on dialogue ticks during replay playback (sim tick
	-- frozen), identical to live dialogue.
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0.4)
	Play.Close()
	H.check(Play.Open(), "open for replay subtitle test")
	H.check(Play.StartReplay(rec), "replay for subtitle timing")
	for _ = 1, 3 do env.step(1 / 60) end
	local psim = Play._GetSim()
	local frozenTick = psim.tick
	psim.msgActive = true
	psim.msgScript = 0
	psim.msgScriptId = 0
	psim.msgAdvances = 0
	waitForKey("60_1", 200)
	local st = Play._GetSubtitleState()
	H.eq(st.visible, false, "replay subtitle waits for delay")
	H.eq(psim.tick, frozenTick, "replay sim tick stays frozen during dialogue")
	for _ = 1, 24 do env.step(1 / 60) end
	st = Play._GetSubtitleState()
	H.eq(st.visible, true, "replay subtitle appears after delay using dialogue ticks")
	H.eq(st.text, "It's been a while since my last job.\nIt sure feels great out.", "replay subtitle text matches live")
	H.eq(psim.tick, frozenTick, "replay sim tick still frozen while subtitle advances")
	H.check(Play.StopReplay(), "stop replay")
	assertHidden("replay stop hides overlay")
	Settings.SetSubtitleDelay(0.4)
end

-- ------------------------------------------------------------ no pack / no translations command reporting
do
	Play.Close()
	local savedData = rawget(_G, "FlightpathTouhouData")
	rawset(_G, "FlightpathTouhouData", nil)
	M.messages = {}
	env.command("/fpttouhou locale list")
	H.check(H.findMessage(env, "none (data pack has no translations)") ~= nil, "no pack/pack without translations reported")
	M.messages = {}
	env.command("/fpttouhou subtitle status")
	H.check(H.findMessage(env, "subtitles: off") ~= nil, "no pack subtitle status reports off")
	M.messages = {}
	env.command("/fpttouhou subtitle on")
	H.check(H.findMessage(env, "no translations in pack") ~= nil, "no pack subtitle on reports no translations")
	rawset(_G, "FlightpathTouhouData", savedData)
end

print("ALL OK: subtitles")
