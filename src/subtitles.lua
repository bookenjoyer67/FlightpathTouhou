-- Flightpath Touhou: optional dialogue translation overlay helpers.
-- Translations are generated into the private local data pack from the user's
-- own thcrap language repos (data.translations[locale]); this module resolves
-- locales, normalizes thcrap markup, maps msg script instructions to jdiff
-- keys and exposes the current translation block lookup. Presentation only:
-- the simulation, Japanese text atlas and replay format are untouched.
local T = FlightpathTouhou
local Subtitles = {}
T.Subtitles = Subtitles

Subtitles.DEFAULT_LOCALE = "en"
Subtitles.DEFAULT_TEXT_COLOR = { 1.0, 0.96, 0.82 }
Subtitles.DEFAULT_SPEAKER_COLOR = { 1.0, 0.86, 0.48 }

-- Single source of truth for the translation overlay delay, in whole 60 Hz
-- game ticks (rounded, clamped 0..180). Every delayed overlay (dialogue line,
-- enemy spellcard name, player bomb name, ending line) calls this helper
-- instead of duplicating the formula.
--
-- Timing rule (1.5.4): an overlay's age is reset to 0 on the reference tick
-- when the Japanese text/name first becomes visible/drawn: the dialogue text
-- instruction tick, the first rendered tick of the spellcard/bomb declaration
-- name VM (declaration start, even though the name fades in from alpha 0), or
-- the ending line start tick. The age advances by exactly 1 per 60 Hz game
-- tick while active (frozen on pause, identical in replay playback, never
-- incremented by extra render calls), and the translation is shown when
-- age >= DelayTicks() (so delay 0 shows on the reference tick itself and
-- 0.4 s shows exactly 24 ticks later).
Subtitles.MAX_DELAY_TICKS = 180

function Subtitles.DelayTicks()
	local Settings = T.Settings
	local delay = 0.4
	if Settings and Settings.GetSubtitleDelay then
		delay = Settings.GetSubtitleDelay()
	end
	delay = tonumber(delay) or 0
	local ticks = math.floor(delay * 60 + 0.5)
	if ticks < 0 then ticks = 0 end
	if ticks > Subtitles.MAX_DELAY_TICKS then ticks = Subtitles.MAX_DELAY_TICKS end
	return ticks
end

function Subtitles.IsDue(age, delayTicks)
	if delayTicks == nil then delayTicks = Subtitles.DelayTicks() end
	return (tonumber(age) or 0) >= delayTicks
end

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Normalize one thcrap markup line into (plainText, speaker, color).
-- Matches the extractor rule: <c$Name:$HEX> / <c$$HEX...> set speaker/color
-- and disappear; <c$Speaker$Text> is speaker + text; other tags (<i$You>)
-- keep their argument text.
function Subtitles.NormalizeMarkup(raw)
	local line = tostring(raw or "")
	local speaker, color = nil, nil
	local changed = false
	local plain = line:gsub("<([%a]+)%$([^>]*)>", function(tag, body)
		changed = true
		tag = tag:lower()
		if tag == "c" then
			local head, tail
			local pos = body:match(".*()%$")
			if pos then
				head = body:sub(1, pos - 1)
				tail = body:sub(pos + 1)
			else
				head, tail = "", body
			end
			local tailClean = tail:gsub("[\"' ]+$", "")
			if tailClean:match("^[0-9A-Fa-f]+$") and (#tailClean == 6 or #tailClean == 8) then
				local sp = trim(head):gsub(":$", "")
				sp = trim(sp)
				if sp ~= "" and speaker == nil then speaker = sp end
				color = tailClean:lower()
				return ""
			end
			local sp = trim(head)
			if sp ~= "" and speaker == nil then speaker = sp end
			return tail
		end
		return body
	end)
	if changed then plain = plain:gsub("^ +", "") end
	return plain, speaker, color
end

-- Convert a markup color token (6/8 hex digits) to a readable RGB table.
-- The thcrap files use the placeholder hex 12345678 which is too dark for the
-- dialogue box, so low-luminance colors fall back to the default text color.
function Subtitles.ColorFromMarkup(color)
	if type(color) ~= "string" then return nil end
	local hex = color:lower()
	if #hex == 8 then hex = hex:sub(3) end
	if not hex:match("^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$") then return nil end
	local r = tonumber(hex:sub(1, 2), 16) / 255
	local g = tonumber(hex:sub(3, 4), 16) / 255
	local b = tonumber(hex:sub(5, 6), 16) / 255
	local lum = 0.299 * r + 0.587 * g + 0.114 * b
	if lum < 0.45 then return nil end
	return { r, g, b }
end

-- Normalize a whole raw lines array into the pack entry shape.
function Subtitles.NormalizeBlock(lines)
	local out = { lines = {} }
	local speaker, color
	for i = 1, #(lines or {}) do
		local plain, sp, col = Subtitles.NormalizeMarkup(lines[i])
		out.lines[#out.lines + 1] = plain
		if sp and not speaker then speaker = sp end
		if col and not color then color = col end
	end
	if speaker then out.speaker = speaker end
	if color then out.color = color end
	return out
end

-- Available locale codes present in a translations table (sorted).
function Subtitles.AvailableLocales(tr)
	if tr == nil then
		local data = rawget(_G, "FlightpathTouhouData")
		if type(data) == "table" then tr = data.translations end
	end
	if type(tr) ~= "table" then return {} end
	local out = {}
	for locale, loc in pairs(tr) do
		if type(locale) == "string" and locale ~= "off" and type(loc) == "table" then
			local hasMsg = type(loc.msg) == "table" and next(loc.msg) ~= nil
			local hasEnd = type(loc["end"]) == "table" and next(loc["end"]) ~= nil
			local hasSpells = type(loc.spells) == "table" and next(loc.spells) ~= nil
			local hasBombs = type(loc.bombs) == "table" and next(loc.bombs) ~= nil
			if hasMsg or hasEnd or hasSpells or hasBombs then out[#out + 1] = locale end
		end
	end
	table.sort(out)
	return out
end

function Subtitles.HasTranslations(tr)
	return #Subtitles.AvailableLocales(tr) > 0
end

function Subtitles.DefaultLocale(tr)
	local avail = Subtitles.AvailableLocales(tr)
	for i = 1, #avail do
		if avail[i] == "en" then return "en" end
	end
	return "off"
end

-- Resolve a stored locale setting against the locales actually in the pack.
function Subtitles.ResolveLocale(tr, stored)
	if stored == "off" then return "off" end
	local avail = Subtitles.AvailableLocales(tr)
	if #avail == 0 then return "off" end
	if type(stored) == "string" then
		for i = 1, #avail do
			if avail[i] == stored then return stored end
		end
	end
	for i = 1, #avail do
		if avail[i] == "en" then return "en" end
	end
	return "off"
end

-- Compute the thcrap msg jdiff key for the text instruction at instrs[index]
-- (Lua 1-based). Rule: slot-0 TEXT_DIALOGUE starts a block keyed
-- "<time>_<ordinal among slot-0 blocks at that time>"; slot-1 lines belong to
-- the previous slot-0 block; TEXT_INTRO (op 8) lines at one time form key
-- "<time>_h1_0".
function Subtitles.BlockKeyAt(instrs, index)
	local ins = instrs and instrs[index]
	if type(ins) ~= "table" then return nil end
	local o = ins.o
	local t = tonumber(ins.t) or 0
	if o == 8 then
		return tostring(t) .. "_h1_0"
	end
	if o ~= 3 then return nil end
	local a = ins.a or {}
	local slot = tonumber(a[2]) or 0
	if slot == 0 then
		local ord = 0
		for i = 1, index - 1 do
			local prev = instrs[i]
			if prev.o == 3 and (tonumber(prev.a and prev.a[2]) or 0) == 0
				and (tonumber(prev.t) or 0) == t then
				ord = ord + 1
			end
		end
		return tostring(t) .. "_" .. tostring(ord)
	end
	for i = index - 1, 1, -1 do
		local prev = instrs[i]
		if prev.o == 3 and (tonumber(prev.a and prev.a[2]) or 0) == 0 then
			return Subtitles.BlockKeyAt(instrs, i)
		end
	end
	return nil
end

-- Lookup the localized entry for a dialogue block.
function Subtitles.GetDialogEntry(tr, locale, stageId, scriptId, key)
	if not tr or locale == "off" or locale == nil or key == nil or stageId == nil or scriptId == nil then
		return nil
	end
	local loc = tr[locale]
	if type(loc) ~= "table" or type(loc.msg) ~= "table" then return nil end
	local stage = loc.msg[tostring(stageId)]
	if type(stage) ~= "table" then return nil end
	local script = stage[tostring(scriptId)]
	if type(script) ~= "table" then return nil end
	local entry = script[key]
	if type(entry) ~= "table" or type(entry.lines) ~= "table" then return nil end
	return entry
end

-- Lookup the localized entry for one real-ending line. Translation jdiff
-- blocks are keyed by the physical .end line index of the block's first
-- Japanese line; a block may split one Japanese line into several English
-- lines or merge several Japanese lines into one. "#<key>" jdiff entries are
-- extra continuation lines appended to the base block (verified against the
-- parsed scripts by the extractor). Returns a normalized entry table
-- ({ lines, speaker?, color? }) or nil.
function Subtitles.GetEndingEntry(tr, locale, fileId, blockKey, blockLine, blockLines)
	if not tr or locale == "off" or locale == nil or fileId == nil or blockKey == nil then
		return nil
	end
	local loc = tr[locale]
	if type(loc) ~= "table" or type(loc["end"]) ~= "table" then return nil end
	local file = loc["end"][fileId]
	if type(file) ~= "table" then return nil end
	local key = tostring(blockKey)
	local base = file[key]
	local extra = file["#" .. key]
	if type(base) ~= "table" and type(extra) ~= "table" then return nil end
	local lines = {}
	local speaker, color
	if type(base) == "table" and type(base.lines) == "table" then
		for i = 1, #base.lines do lines[#lines + 1] = tostring(base.lines[i]) end
		speaker = base.speaker
		color = base.color
	end
	if type(extra) == "table" and type(extra.lines) == "table" then
		for i = 1, #extra.lines do lines[#lines + 1] = tostring(extra.lines[i]) end
		speaker = speaker or extra.speaker
		color = color or extra.color
	end
	if #lines == 0 then return nil end
	blockLines = tonumber(blockLines) or 1
	blockLine = tonumber(blockLine) or 0
	local chosen
	if blockLines <= 1 then
		chosen = lines
	elseif #lines == blockLines then
		chosen = { lines[blockLine + 1] }
	elseif #lines > blockLines then
		if blockLine == 0 then
			chosen = lines
		elseif lines[blockLine + 1] ~= nil then
			chosen = { lines[blockLine + 1] }
		else
			return nil
		end
	else
		if blockLine < #lines then
			chosen = { lines[blockLine + 1] }
		else
			return nil
		end
	end
	return { lines = chosen, speaker = speaker, color = color }
end


-- Trim/normalize a localized name string (preserves internal spacing and line
-- breaks; only strips surrounding whitespace/CR).
function Subtitles.FormatName(raw)
	if type(raw) ~= "string" then return nil end
	local text = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then return nil end
	return text
end

-- Normalize one spell/bomb translation value (plain string or an entry table
-- with lines/name/text) into an entry table [{lines,speaker?,color?}] + text.
local function normalizeNameValue(v)
	local text, speaker, color
	if type(v) == "string" then
		text = Subtitles.FormatName(v)
	elseif type(v) == "table" then
		if type(v.lines) == "table" and #v.lines > 0 then
			local parts = {}
			for i = 1, #v.lines do
				local s = Subtitles.FormatName(tostring(v.lines[i]))
				if s then parts[#parts + 1] = s end
			end
			text = #parts > 0 and table.concat(parts, "\n") or nil
		elseif type(v.name) == "string" then
			text = Subtitles.FormatName(v.name)
		elseif type(v.text) == "string" then
			text = Subtitles.FormatName(v.text)
		end
		speaker = v.speaker
		color = v.color
	end
	if not text then return nil end
	return { lines = { text }, speaker = speaker, color = color }, text
end

local function lookupNameEntry(tr, locale, field, id, jpName)
	if not tr or locale == "off" or locale == nil then return nil end
	local loc = tr[locale]
	if type(loc) ~= "table" then return nil end
	local container = loc[field]
	if type(container) ~= "table" then return nil end
	local v
	if id ~= nil then
		v = container[tostring(id)]
		if v == nil then v = container[id] end
	end
	if v == nil and type(jpName) == "string" then v = container[jpName] end
	if v == nil then
		for _, val in pairs(container) do
			if type(val) == "table" then
				if id ~= nil and val.id == id then v = val; break end
				if type(jpName) == "string" and val.name == jpName then v = val; break end
			end
		end
	end
	local entry, text = normalizeNameValue(v)
	if not entry then return nil end
	return entry, text
end

-- Lookup a localized enemy spellcard name by its global spellcard id (0..63
-- in the extracted pack) or Japanese name fallback. Returns a normalized
-- entry table or nil; GetSpellName returns the plain formatted string.
function Subtitles.GetSpellEntry(tr, locale, id, jpName)
	local entry = lookupNameEntry(tr, locale, "spells", id, jpName)
	return entry
end

function Subtitles.GetSpellName(tr, locale, id, jpName)
	local entry, text = lookupNameEntry(tr, locale, "spells", id, jpName)
	if not entry then return nil end
	return text or (entry.lines and entry.lines[1])
end

-- Lookup a localized player bomb declaration name. Extractor pack 0.8.7
-- populates loc.bombs from thcrap lang_<locale>/stringdefs.js (shotKey 0..3
-- -> "th06 Bomb Reimu A/B, Marisa A/B"); returns nil when absent.
function Subtitles.GetBombEntry(tr, locale, id, jpName)
	local entry = lookupNameEntry(tr, locale, "bombs", id, jpName)
	return entry
end

function Subtitles.GetBombName(tr, locale, id, jpName)
	local entry, text = lookupNameEntry(tr, locale, "bombs", id, jpName)
	if not entry then return nil end
	return text or (entry.lines and entry.lines[1])
end

-- Shared text-overlay placement helper used by the dialogue subtitle overlay
-- and the spellcard/bomb declaration translation overlays. Positions a
-- near-opaque backing rect plus speaker/body FontStrings on a view-sized
-- frame in 640x480 view coordinates, wraps the body text to the panel width,
-- covers at least minHeight/jpBottom, clamps to viewH, and only touches the
-- widgets when called (callers cache state to avoid steady-frame churn).
-- widgets = { frame=, bg=, speaker=, text= }
-- opts = { x, y, width, text, speaker?, colorToken?, color?, pad?, minHeight?,
--          jpBottom?, viewH?, maxH? }
function Subtitles.PlaceTextPanel(widgets, opts)
	if type(widgets) ~= "table" or type(opts) ~= "table" then return nil end
	local frame = widgets.frame
	local bg = widgets.bg
	local sp = widgets.speaker
	local txt = widgets.text
	if not (frame and bg and sp and txt) then return nil end
	local x = tonumber(opts.x) or 0
	local y = tonumber(opts.y) or 0
	local width = tonumber(opts.width) or 288
	if width < 1 then width = 1 end
	local pad = tonumber(opts.pad) or 3
	local innerW = width - pad * 2
	if innerW < 16 then innerW = 16 end
	sp:ClearAllPoints()
	sp:SetPoint("TOPLEFT", frame, "TOPLEFT", x + pad, -(y + pad))
	sp:SetWidth(innerW)
	local speaker = opts.speaker
	local spVisible = type(speaker) == "string" and speaker ~= ""
	if spVisible then
		if sp:GetText() ~= speaker then sp:SetText(speaker) end
		local col = Subtitles.DEFAULT_SPEAKER_COLOR
		sp:SetTextColor(col[1], col[2], col[3])
	end
	local sh = 0
	if spVisible then
		sh = (sp.GetStringHeight and sp:GetStringHeight()) or 13
		if sh <= 0 then sh = 13 end
	end
	local textY = y + pad + sh + (spVisible and 2 or 0)
	local text = opts.text or ""
	txt:ClearAllPoints()
	txt:SetPoint("TOPLEFT", frame, "TOPLEFT", x + pad, -textY)
	txt:SetWidth(innerW)
	if txt:GetText() ~= text then txt:SetText(text) end
	local textColor = opts.color
	if not textColor then textColor = Subtitles.ColorFromMarkup(opts.colorToken) end
	if not textColor then textColor = Subtitles.DEFAULT_TEXT_COLOR end
	txt:SetTextColor(textColor[1], textColor[2], textColor[3])
	local th = (txt.GetStringHeight and txt:GetStringHeight()) or 13
	if th <= 0 then th = 13 end
	local neededH = pad * 2 + sh + (spVisible and 2 or 0) + th
	local panelH = neededH
	if opts.minHeight and opts.minHeight > panelH then panelH = opts.minHeight end
	if opts.jpBottom then
		local jpNeeded = (opts.jpBottom - y) + pad
		if jpNeeded > panelH then panelH = jpNeeded end
	end
	local viewH = tonumber(opts.viewH) or 480
	local maxH = opts.maxH or (viewH - y - 1)
	if panelH > maxH then panelH = maxH end
	if panelH < 20 then panelH = 20 end
	bg:ClearAllPoints()
	bg:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
	bg:SetSize(width, panelH)
	if not frame:IsShown() then frame:Show() end
	if not bg:IsShown() then bg:Show() end
	if spVisible then
		if not sp:IsShown() then sp:Show() end
	elseif sp:IsShown() then
		sp:Hide()
	end
	if not txt:IsShown() then txt:Show() end
	return panelH
end

-- Plain text block for an entry (speaker prefix line if present) preserving
-- line breaks. Used by tests/commands; the runtime builds its FontStrings from
-- the entry fields directly without per-frame allocations.
function Subtitles.FormatEntry(entry, withSpeaker)
	if type(entry) ~= "table" then return "" end
	local parts = {}
	if withSpeaker ~= false and type(entry.speaker) == "string" and entry.speaker ~= "" then
		parts[#parts + 1] = entry.speaker
	end
	local lines = entry.lines or {}
	for i = 1, #lines do parts[#parts + 1] = tostring(lines[i]) end
	return table.concat(parts, "\n")
end

return Subtitles
