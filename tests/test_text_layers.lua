-- 1.5.3 in-game text layering + spell/bomb declaration translation overlay:
-- shared compact fullscreen uncovered-playfield strip, spellcard/bomb banner
-- + portrait rebase/fit, dedicated text layer above portraits, translation
-- overlay above text and below cards/panels, real pack spell-name lookup
-- (64/64 entries), delayed pause-aware overlay timing/geometry/no-churn and
-- replay parity parity.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: text_layers (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.00005 })
local M, T, Play, Settings, Subtitles = env.M, env.T, env.T.Play, env.T.Settings, env.T.Subtitles
H.eq(T.VERSION, "1.5.4", "addon version")
local data = T.Stage1.LoadPack()
H.check(data ~= nil, "local data pack loaded")
local tr = data.translations
local origW, origH = UIParent:GetWidth(), UIParent:GetHeight()
local origScreenW, origScreenH = M.screenW, M.screenH

local EPS = 1e-4
local function inside(r, a, eps, label)
	eps = eps or EPS
	H.check(r.x >= a.x - eps, label .. ": left inside")
	H.check(r.y >= a.y - eps, label .. ": top inside")
	H.check(r.x + r.w <= a.x + a.w + eps, label .. ": right inside")
	H.check(r.y + r.h <= a.y + a.h + eps, label .. ": bottom inside")
end
local function noOverlap(r, c, eps, label)
	eps = eps or EPS
	local overlap = r.x < c.x + c.w - eps and r.x + r.w > c.x + eps
		and r.y < c.y + c.h - eps and r.y + r.h > c.y + eps
	H.check(not overlap, label .. ": does not intersect character card")
end
local function rectCovers(outer, inner, label)
	H.check(outer.x <= inner.x + 1e-6, label .. ": left covers")
	H.check(outer.y <= inner.y + 1e-6, label .. ": top covers")
	H.check(outer.x + outer.w >= inner.x + inner.w - 1e-6, label .. ": right covers")
	H.check(outer.y + outer.h >= inner.y + inner.h - 1e-6, label .. ": bottom covers")
end
local function areaRect(ta)
	return { x = ta.x, y = ta.y, w = ta.w, h = ta.h }
end
local function layoutRect(r)
	return { x = r.x, y = r.y, w = r.w, h = r.h }
end
local function copyRect(r)
	return { x = r.x, y = r.y, w = r.w, h = r.h }
end

local function freshRun(shotName)
	Play.Close()
	if shotName then H.check(Play.SetShotName(shotName), "select shot " .. shotName) end
	H.check(Play.Open(), "open play window")
	Play._GetButtons().resume:Click()
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.bulletGracePeriod = 0
	return sim, combat
end

local function setShape(w, h)
	UIParent:SetSize(w, h)
	M.screenW, M.screenH = w, h
	Play.RefreshLayoutScale()
end

local function sourceSpellRects(v)
	local vm, cell, len = v.spellNameVM, v.spellNameCell, v.spellNameBarLength
	H.check(vm ~= nil and cell ~= nil, "spell name VM/cell exist")
	local sx, sy = vm.scaleX, vm.scaleY
	local nw, nh = cell.w * sx, cell.h * sy
	local name = { x = vm.posX + 128 * sx - nw, y = vm.posY - nh / 2, w = nw, h = nh }
	local bw = len
	local bh = 16 * ((v.spellBgVM and v.spellBgVM.scaleY) or 1)
	local bar = { x = v.spellBgVM.posX - bw / 2, y = vm.posY - bh / 2, w = bw, h = bh }
	local pvm = v.spellPortraitVM
	local portrait = nil
	if pvm and pvm.visible and pvm.sprite then
		local pw = pvm.sprite.w * (pvm.scaleX or 1)
		local ph = pvm.sprite.h * (pvm.scaleY or 1)
		portrait = { x = pvm.posX - pw / 2, y = pvm.posY - ph / 2, w = pw, h = ph }
	end
	return name, bar, portrait
end
local function sourceBombRects(v)
	local vm, cell, len = v.bombNameVM, v.bombNameCell, v.bombNameBarLength
	H.check(vm ~= nil and cell ~= nil, "bomb name VM/cell exist")
	local sx, sy = vm.scaleX, vm.scaleY
	local nw, nh = cell.w * sx, cell.h * sy
	local name = { x = vm.posX - 128 * sx, y = vm.posY - nh / 2, w = nw, h = nh }
	local bw = len
	local bh = 16 * ((v.bombBgVM and v.bombBgVM.scaleY) or 1)
	local bar = { x = v.bombBgVM.posX - bw / 2, y = vm.posY - bh / 2, w = bw, h = bh }
	local pvm = v.bombPortraitVM
	local portrait = nil
	if pvm and pvm.visible and pvm.sprite then
		local pw = pvm.sprite.w * (pvm.scaleX or 1)
		local ph = pvm.sprite.h * (pvm.scaleY or 1)
		portrait = { x = pvm.posX - pw / 2, y = pvm.posY - ph / 2, w = pw, h = ph }
	end
	return name, bar, portrait
end

local function collectLayerTextures(layer)
	local out = {}
	local tex = layer and layer.textures or {}
	for i = 1, #tex do
		local t = tex[i]
		if t.visible then
			local p = t.points and t.points[1]
			if p then
				out[#out + 1] = {
					path = tostring(t.path), x = p.x, y = -(p.y or 0),
					w = t.w or 0, h = t.h or 0, raw = t,
				}
			end
		end
	end
	return out
end
local function findLayerTexture(list, rect, pathPart)
	for i = 1, #list do
		local t = list[i]
		if (not pathPart) or t.path:find(pathPart, 1, true) then
			if math.abs(t.x - rect.x) < 0.02 and math.abs(t.y - rect.y) < 0.02
				and math.abs(t.w - rect.w) < 0.02 and math.abs(t.h - rect.h) < 0.02 then
				return t
			end
		end
	end
	return nil
end

-- ============================================================ lookup helpers
do
	local matched, unmatched = 0, 0
	local seen = {}
	for stageId = 1, 7 do
		local list = data.stages[stageId].spellcardNames
		H.check(type(list) == "table" and #list > 0, "stage " .. stageId .. " spellcard names")
		for i = 1, #list do
			local sc = list[i]
			local expected = tr.en.spells[tostring(sc.id)]
			local name = Subtitles.GetSpellName(tr, "en", sc.id, sc.name)
			if type(expected) == "string" then
				H.eq(name, expected, "spell translation id " .. sc.id .. " (" .. sc.name .. ")")
				local entry = Subtitles.GetSpellEntry(tr, "en", sc.id, sc.name)
				H.check(entry ~= nil and entry.lines and entry.lines[1] == expected,
					"spell entry lines id " .. sc.id)
				seen[sc.id] = true
				matched = matched + 1
			else
				unmatched = unmatched + 1
			end
		end
	end
	H.eq(matched, 64, "all 64 enemy spellcard entries matched to en translations")
	H.eq(unmatched, 0, "no unmatched spellcard entries")
	local unique = 0
	for _ in pairs(seen) do unique = unique + 1 end
	H.eq(unique, 64, "64 unique spellcard ids covered")
	H.eq(Subtitles.GetSpellName(tr, "en", 1, "夜符「ナイトバード」"), 'Night Sign "Night Bird"', "id 1 translation")
	H.eq(Subtitles.GetSpellName(tr, "en", 99, "no such spell"), nil, "unmatched spell id returns nil")
	H.eq(Subtitles.GetSpellName(tr, "en", nil, "no such spell"), nil, "unmatched spell name returns nil")
	H.eq(Subtitles.GetSpellName(tr, "off", 1, "夜符「ナイトバード」"), nil, "locale off returns nil")
	H.eq(Subtitles.GetSpellName({}, "en", 1), nil, "missing translations returns nil")
	H.eq(Subtitles.GetSpellName({ en = {} }, "en", 1), nil, "locale without spells returns nil")
	-- Japanese-name fallback keyed table.
	local synthetic = { en = { spells = { ["夜符「ナイトバード」"] = "Fallback Name" } } }
	H.eq(Subtitles.GetSpellName(synthetic, "en", nil, "夜符「ナイトバード」"), "Fallback Name", "spell lookup by JP name fallback")
	-- Pack 0.8.7 ingests the four thcrap stringdefs.js th06 bomb names
	-- (shotKey 0..3 = Reimu A/B, Marisa A/B).
	H.check(type(tr.en.bombs) == "table", "pack has bomb translations")
	local expectedBombs = {
		[0] = 'Spirit Sign "Fantasy Seal"',
		[1] = 'Dream Sign "Evil-Sealing Circle"',
		[2] = 'Magic Sign "Stardust Reverie"',
		[3] = 'Love Sign "Master Spark"',
	}
	for i = 1, #data.bombNames do
		local b = data.bombNames[i]
		local entry = Subtitles.GetBombEntry(tr, "en", b.id, b.name)
		H.check(entry ~= nil and type(entry.lines) == "table" and #entry.lines == 1,
			"real bomb translation entry " .. b.name)
		H.eq(entry.lines[1], expectedBombs[b.id], "real bomb translation text " .. b.id)
		H.eq(Subtitles.GetBombName(tr, "en", b.id, b.name), expectedBombs[b.id],
			"real bomb translation name " .. b.id)
	end
	H.eq(Subtitles.GetBombName(tr, "en", 99, "none"), nil, "unmatched bomb id returns nil")
	H.eq(Subtitles.GetBombName(tr, "off", 0, "bomb"), nil, "locale off bomb returns nil")
	local synthBomb = { en = { bombs = { ["0"] = "Fantasy Seal", ["2"] = { lines = { "Stardust Reverie" } } } } }
	H.eq(Subtitles.GetBombName(synthBomb, "en", 0, "bomb"), "Fantasy Seal", "synthetic bomb id lookup")
	H.eq(Subtitles.GetBombName(synthBomb, "en", 2, "bomb"), "Stardust Reverie", "synthetic bomb entry lines lookup")
	H.eq(Subtitles.GetBombName(synthBomb, "en", 9, "none"), nil, "synthetic bomb unmatched nil")
	H.eq(Subtitles.FormatName("  a\r\nb  "), "a\nb", "FormatName trims and normalizes newlines")
	H.eq(Subtitles.FormatName("   "), nil, "FormatName blank nil")
	-- A locale that only has spell names is still listed as available.
	H.eq(#Subtitles.AvailableLocales({ xx = { spells = { ["0"] = "Name" } } }), 1, "locale with only spells available")
end

-- ============================================================ shared text area + windowed/wide source coords
do
	Settings.SetPlayFullscreen(false)
	setShape(1600, 900)
	local sim, combat = freshRun("ReimuA")
	local lay = Play._GetLayoutState()
	H.eq(lay.textArea.active, false, "windowed text area inactive")
	H.eq(lay.textArea.x, 32, "windowed text area full playfield x")
	H.eq(lay.textArea.y, 16, "windowed text area full playfield y")
	H.eq(lay.textArea.w, 384, "windowed text area full playfield w")
	H.eq(lay.textArea.h, 448, "windowed text area full playfield h")
	local sc = data.stage1.spellcardNames[2]
	local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 35 do env.step(1 / 60) end
	local v = Play._GetVisual()
	local bl = Play._GetBannerLayouts()
	local s = bl.spell
	H.check(s and s.valid, "windowed spell banner layout valid")
	H.eq(s.active, false, "windowed spell banner not rebased")
	local sname, sbar, sport = sourceSpellRects(v)
	H.near(s.name.x, sname.x, 1e-6, "windowed spell name x source")
	H.near(s.name.y, sname.y, 1e-6, "windowed spell name y source")
	H.near(s.name.w, sname.w, 1e-6, "windowed spell name w source")
	H.near(s.name.h, sname.h, 1e-6, "windowed spell name h source")
	H.near(s.bar.x, sbar.x, 1e-6, "windowed spell bar x source")
	H.near(s.bar.y, sbar.y, 1e-6, "windowed spell bar y source")
	H.near(s.bar.w, sbar.w, 1e-6, "windowed spell bar w source")
	H.near(s.portrait.x, sport.x, 1e-6, "windowed spell portrait x source")
	H.near(s.portrait.y, sport.y, 1e-6, "windowed spell portrait y source")
	H.near(s.portrait.w, sport.w, 1e-6, "windowed spell portrait w source")
	H.eq(v.spellBgVM.posX, v.spellNameVM.posX + 128 - v.spellNameBarLength * 16 / 15 / 2,
		"windowed spell bg VM source formula kept")
	H.near(v.spellBgVM.scaleX, v.spellNameBarLength / 14, 1e-6, "windowed spell bg scaleX source")
	local st = Play._GetRenderStats()
	H.check(st.spellName and st.spellBar and st.spellPortrait, "windowed spell banner/name/portrait drawn")
	-- Wide fullscreen (side character panel) also stays source coordinates.
	local savedTe = s; local _ = savedTe
	Settings.SetPlayFullscreen(true)
	setShape(1366, 768)
	Play.Render()
	local wide = Play._GetLayoutState()
	H.eq(wide.fullscreen, true, "wide fullscreen")
	H.eq(wide.sideColumns, true, "wide side columns")
	H.eq(wide.textArea.active, false, "wide fullscreen text area inactive")
	bl = Play._GetBannerLayouts()
	s = bl.spell
	H.eq(s.active, false, "wide spell banner not rebased")
	v = Play._GetVisual()
	sname, sbar, sport = sourceSpellRects(v)
	H.near(s.name.x, sname.x, 1e-6, "wide spell name x source")
	H.near(s.bar.x, sbar.x, 1e-6, "wide spell bar x source")
	H.near(s.portrait.x, sport.x, 1e-6, "wide spell portrait x source")
	-- Wide bomb source coords.
	sim:endSpellcard(fakeEnemy)
	for _ = 1, 200 do env.step(1 / 60) end
	local frame = Play._GetFrame()
	env.keyDown(frame, "X"); env.step(1 / 60); env.keyUp(frame, "X")
	for _ = 1, 30 do env.step(1 / 60) end
	v = Play._GetVisual(); bl = Play._GetBannerLayouts(); local b = bl.bomb
	H.check(b and b.valid, "wide bomb banner layout valid")
	H.eq(b.active, false, "wide bomb banner not rebased")
	local bname, bbar, bport = sourceBombRects(v)
	H.near(b.name.x, bname.x, 1e-6, "wide bomb name x source")
	H.near(b.bar.x, bbar.x, 1e-6, "wide bomb bar x source")
	H.near(b.portrait.x, bport.x, 1e-6, "wide bomb portrait x source")
	H.eq(v.bombBgVM.posX, v.bombNameVM.posX + v.bombNameBarLength * 16 / 15 / 2 - 128 - 16,
		"wide bomb bg VM source formula kept")
	Settings.SetPlayFullscreen(false)
	setShape(origW, origH)
end

-- ============================================================ compact fullscreen rebase (spell + bomb)
do
	-- Widen the available stage-1 spellcard table with the widest Stage 7
	-- spellcard (id 62, 256px cell / 256 bar length) so the compact fit must
	-- scale the banner down to stay inside the uncovered strip.
	local list = data.stage1.spellcardNames
	local widest = nil
	for i = 1, #data.stages[7].spellcardNames do
		if data.stages[7].spellcardNames[i].id == 62 then widest = data.stages[7].spellcardNames[i] end
	end
	H.check(widest ~= nil, "widest stage 7 spellcard present")
	list[#list + 1] = widest
	local shapes = {
		{ 1024, 768, "4:3" },
		{ 1000, 1000, "square" },
		{ 800, 1200, "portrait" },
	}
	for si = 1, #shapes do
		local w, h, label = shapes[si][1], shapes[si][2], shapes[si][3]
		Settings.SetPlayFullscreen(true)
		setShape(w, h)
		local sim, combat = freshRun("ReimuA")
		Play.Render()
		local lay = Play._GetLayoutState()
		local ta = lay.textArea
		H.eq(ta.active, true, label .. ": compact text area active")
		H.check(ta.char ~= nil, label .. ": compact char rect exposed")
		H.eq(ta.x, math.ceil(ta.char.right + 2), label .. ": strip starts right of char card with gap")
		H.eq(ta.w, 416 - ta.x, label .. ": strip ends at playfield right")
		H.eq(ta.y, 16, label .. ": strip spans playfield top")
		H.eq(ta.h, 448, label .. ": strip spans playfield height")
		H.eq(lay.dialogue.logicalX, ta.stripX, label .. ": dialogue uses shared strip x")
		H.eq(lay.dialogue.logicalW, ta.stripW, label .. ": dialogue uses shared strip width")
		local area = areaRect(ta)
		-- Spell declaration: widest banner at settled scale (<1 fit) and early
		-- intro/vertical/exit animation all stay entirely inside the strip.
		local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
		sim:showSpellcard(fakeEnemy, widest.sprite, widest.id, widest.name)
		local sawScaled = false
		local portraitMoved = false
		local firstPortraitX = nil
		for tick = 1, 120 do
			env.step(1 / 60)
			local b = Play._GetBannerLayouts()
			local s = b.spell
			H.check(s and s.valid, label .. ": spell layout valid tick " .. tick)
			H.eq(s.active, true, label .. ": spell layout compact tick " .. tick)
			H.check(s.scale > 0 and s.scale <= 1 + 1e-9, label .. ": spell scale in (0,1] tick " .. tick)
			inside(s.name, area, EPS, label .. " spell name tick " .. tick)
			inside(s.bar, area, EPS, label .. " spell bar tick " .. tick)
			inside(s.union, area, EPS, label .. " spell union tick " .. tick)
			noOverlap(s.name, ta.char, EPS, label .. " spell name tick " .. tick)
			noOverlap(s.bar, ta.char, EPS, label .. " spell bar tick " .. tick)
			if s.portrait.valid then
				inside(s.portrait, area, EPS, label .. " spell portrait tick " .. tick)
				inside(s.portrait, { x = 32, y = 16, w = 384, h = 448 }, EPS, label .. " spell portrait playfield tick " .. tick)
				if firstPortraitX == nil then firstPortraitX = s.portrait.x end
				if math.abs(s.portrait.x - firstPortraitX) > 0.1 then portraitMoved = true end
			end
			if tick >= 40 and tick <= 95 and s.scale < 0.999 then sawScaled = true end
		end
		H.check(sawScaled, label .. ": widest spellcard banner scaled down to fit strip")
		H.check(portraitMoved, label .. ": spell portrait animation preserved inside strip")
		-- Bar/name relationship preserved at the mapped transform: both scaled
		-- by the same factor and bar length/scale follows name.
		local b = Play._GetBannerLayouts()
		local s = b.spell
		local v = Play._GetVisual()
		-- At tick 120 name VM is still settling/exiting; run a fresh stable check
		-- at a new declaration? Use source ratios from current VM state.
		local sname, sbar = sourceSpellRects(v)
		H.near(s.name.w / sname.w, s.scale, 1e-3, label .. ": spell name scaled by fit factor")
		H.near(s.bar.w / sbar.w, s.scale, 1e-3, label .. ": spell bar scaled by fit factor")
		H.near(s.bar.w, v.spellNameBarLength * s.scale, 1e-3, label .. ": spell bar length = barLength * scale")
		H.near(s.barCenterX, s.bar.x + s.bar.w / 2, 1e-6, label .. ": bar center")
		-- Text/banner drawn on the dedicated text layer, portrait on ui layer.
		local layers = Play._GetTextLayers()
		local textTex = collectLayerTextures(layers.text)
		H.check(findLayerTexture(textTex, s.name, "text"), label .. ": spell name drawn on text layer")
		H.check(findLayerTexture(textTex, s.bar, "front"), label .. ": spell bar drawn on text layer")
		if s.portrait.valid then
			local uiTex = collectLayerTextures(layers.portrait)
			H.check(findLayerTexture(uiTex, s.portrait, "face_chara"), label .. ": spell portrait drawn on portrait/ui layer")
		end
		-- Layer ordering.
		H.check(layers.text:GetFrameLevel() > layers.portrait:GetFrameLevel(), label .. ": text layer above portrait layer")
		H.check(layers.dialogue:GetFrameLevel() > layers.text:GetFrameLevel(), label .. ": dialogue layer above text layer")
		H.check(layers.subtitleFrame:GetFrameLevel() > layers.dialogue:GetFrameLevel(), label .. ": subtitle frame above dialogue layer")
		H.check(layers.spellSubtitleFrame:GetFrameLevel() > layers.dialogue:GetFrameLevel(), label .. ": spell overlay frame above dialogue layer")
		H.check(layers.bombSubtitleFrame:GetFrameLevel() > layers.text:GetFrameLevel(), label .. ": bomb overlay frame above text layer")
		H.check(layers.overlay:GetFrameLevel() > layers.spellSubtitleFrame:GetFrameLevel(), label .. ": overlay above translation frame")
		H.check(layers.text:GetFrameLevel() > layers.char:GetFrameLevel(), label .. ": text layer above compact char card")
		-- End spell, trigger a bomb (ReimuA) and verify the bomb banner +
		-- portrait stay in the uncovered strip through their animation.
		sim:endSpellcard(fakeEnemy)
		for _ = 1, 220 do env.step(1 / 60) end
		local frame = Play._GetFrame()
		env.keyDown(frame, "X"); env.step(1 / 60); env.keyUp(frame, "X")
		local sawBomb = false
		local bombPortraitMoved = false
		local firstBombPX = nil
		for tick = 1, 120 do
			env.step(1 / 60)
			local lb = Play._GetBannerLayouts()
			local bb = lb.bomb
			if bb and bb.valid then
				sawBomb = true
				H.eq(bb.active, true, label .. ": bomb layout compact tick " .. tick)
				H.check(bb.scale > 0 and bb.scale <= 1 + 1e-9, label .. ": bomb scale in (0,1] tick " .. tick)
				inside(bb.name, area, EPS, label .. " bomb name tick " .. tick)
				inside(bb.bar, area, EPS, label .. " bomb bar tick " .. tick)
				inside(bb.union, area, EPS, label .. " bomb union tick " .. tick)
				noOverlap(bb.name, ta.char, EPS, label .. " bomb name tick " .. tick)
				noOverlap(bb.bar, ta.char, EPS, label .. " bomb bar tick " .. tick)
				if bb.portrait.valid then
					inside(bb.portrait, area, EPS, label .. " bomb portrait tick " .. tick)
					inside(bb.portrait, { x = 32, y = 16, w = 384, h = 448 }, EPS, label .. " bomb portrait playfield tick " .. tick)
					if firstBombPX == nil then firstBombPX = bb.portrait.x end
					if math.abs(bb.portrait.x - firstBombPX) > 0.1 then bombPortraitMoved = true end
				end
			end
		end
		H.check(sawBomb, label .. ": bomb banner appeared")
		H.check(bombPortraitMoved, label .. ": bomb portrait animation preserved inside strip")
		local lb = Play._GetBannerLayouts()
		local bb = lb.bomb
		if bb and bb.valid then
			local layers = Play._GetTextLayers()
			local textTex = collectLayerTextures(layers.text)
			H.check(findLayerTexture(textTex, bb.name, "text"), label .. ": bomb name drawn on text layer")
			H.check(findLayerTexture(textTex, bb.bar, "front"), label .. ": bomb bar drawn on text layer")
		end
	end
	-- Widest bomb (MarisaA 256px name cell) also scales down inside the strip.
	Settings.SetPlayFullscreen(true)
	setShape(1024, 768)
	Play.Close()
	H.check(Play.SetShotName("MarisaA"), "select MarisaA")
	H.check(Play.Open(), "open MarisaA")
	Play._GetButtons().resume:Click()
	local sim, combat = Play._GetSim(), Play._GetCombat()
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	local frame = Play._GetFrame()
	env.keyDown(frame, "X"); env.step(1 / 60); env.keyUp(frame, "X")
	local maxScale = 0
	for tick = 1, 40 do
		env.step(1 / 60)
		local b = Play._GetBannerLayouts()
		if b.bomb and b.bomb.valid then
			if b.bomb.scale > maxScale then maxScale = b.bomb.scale end
			H.eq(b.bomb.active, true, "MarisaA bomb compact")
		end
	end
	H.check(maxScale > 0 and maxScale < 0.999, "MarisaA widest bomb banner scaled down to fit strip")
	-- Remove the temporary spellcard entry.
	list[#list] = nil
	Settings.SetPlayFullscreen(false)
	setShape(origW, origH)
end

-- ============================================================ spell/bomb translation overlay timing + geometry + churn
do
	Settings.SetPlayFullscreen(true)
	setShape(1000, 1000)
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0.4)
	local sim, combat = freshRun("ReimuA")
	Play.Render()
	local sc = data.stage1.spellcardNames[2] -- id 1 夜符「ナイトバード」
	local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 20 do
		env.step(1 / 60)
		if Play._GetVisual().spellDeclAge == 0 and Play._GetVisual().spellNameVM ~= nil then break end
	end
	local v = Play._GetVisual()
	H.eq(v.spellDeclAge, 0, "spell declaration age starts 0")
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell translation hidden at age 0")
	H.eq(Play._GetSpellSubtitleState().delayTicks, 24, "spell translation delay 0.4s = 24 ticks")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetSpellSubtitleState().visible, false, "spell translation hidden before delay tick " .. i)
	end
	env.step(1 / 60)
	local st = Play._GetSpellSubtitleState()
	H.eq(st.visible, true, "spell translation appears after delay")
	H.eq(st.text, 'Night Sign "Night Bird"', "spell translation text")
	H.eq(st.id, 1, "spell translation id")
	H.eq(st.locale, "en", "spell translation locale")
	H.eq(st.speaker, "", "spell translation no speaker")
	local w = Play._GetSpellSubtitleWidgets()
	H.check(w.frame:IsShown() and w.bg:IsShown() and w.text:IsShown(), "spell translation widgets visible")
	H.check(not w.speaker:IsShown(), "spell translation speaker hidden")
	H.check(w.bg.color ~= nil and w.bg.color[4] >= 0.95, "spell backing dark near-opaque")
	H.check(w.bg.color[1] < 0.1 and w.bg.color[2] < 0.1 and w.bg.color[3] < 0.1, "spell backing dark colour")
	H.check(w.text.textColor ~= nil and w.text.textColor[1] > 0.9, "spell translation bright text colour")
	-- Covers the rebased Japanese name text and its bar (banner union).
	local bl = Play._GetBannerLayouts()
	local union = copyRect(bl.spell.union)
	local area = areaRect(bl.textArea)
	rectCovers(st.panel, union, "spell panel covers JP name + bar union")
	inside(st.panel, area, EPS, "compact spell translation panel inside uncovered strip")
	noOverlap(st.panel, bl.textArea.char, EPS, "compact spell translation panel clears char card")
	-- Pause-aware timing: freeze the declaration age while paused.
	Play.Pause("paused")
	local ageP = Play._GetSpellSubtitleState().age
	for _ = 1, 30 do env.step(1 / 60) end
	H.eq(Play._GetSpellSubtitleState().age, ageP, "pause freezes spell declaration age")
	Play.Resume()
	H.eq(Play._GetPhase(), "playing", "resumed after pause")
	-- Locale off hides immediately; re-enabling shows again next render.
	Settings.SetLocale("off")
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, false, "locale off hides spell translation")
	H.check(not w.frame:IsShown(), "locale off hides spell overlay frame")
	Settings.SetLocale("en")
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "locale en re-shows spell translation")
	-- No translations in pack hides the overlay.
	data.translations = nil
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, false, "no translations hides spell translation")
	data.translations = tr
	Settings.SetLocale("en")
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, true, "translations restored re-shows spell translation")
	-- Steady-state no churn: render again at the same sim/visual tick.
	for _ = 1, 140 do env.step(1 / 60) end -- settled (t>=130 stopped VM)
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell translation still visible at settled state")
	local tc, pc = M.textCalls, M.pointCalls
	for _ = 1, 5 do Play.Render() end
	H.eq(M.textCalls, tc, "no steady-state spell translation text churn")
	H.eq(M.pointCalls, pc, "no steady-state spell translation point churn")
	-- Windowed overlay keeps source-coordinate union panel.
	Settings.SetPlayFullscreen(false)
	setShape(origW, origH)
	Play.Render()
	local blw = Play._GetBannerLayouts()
	H.eq(blw.textArea.active, false, "windowed text area inactive for overlay")
	st = Play._GetSpellSubtitleState()
	rectCovers(st.panel, blw.spell.union, "windowed spell panel covers source union")
	H.eq(st.visible, true, "windowed spell translation visible")
	Settings.SetPlayFullscreen(true)
	setShape(1000, 1000)
	Play.Render()
	-- Delay 0 shows immediately on declaration start.
	sim:endSpellcard(fakeEnemy)
	for _ = 1, 220 do env.step(1 / 60) end
	Settings.SetSubtitleDelay(0)
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 5 do
		env.step(1 / 60)
		if Play._GetVisual().spellDeclAge == 0 and Play._GetVisual().spellNameVM ~= nil then break end
	end
	H.eq(Play._GetSpellSubtitleState().delayTicks, 0, "delay 0 -> 0 ticks")
	H.eq(Play._GetSpellSubtitleState().visible, true, "delay 0 shows spell translation immediately")
	-- Delay clamp: 99 clamps to 3.0s = 180 ticks.
	Settings.SetSubtitleDelay(99)
	H.near(Settings.GetSubtitleDelay(), 3.0, 1e-9, "subtitle delay clamps to 3.0")
	sim:endSpellcard(fakeEnemy)
	for _ = 1, 220 do env.step(1 / 60) end
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 5 do
		env.step(1 / 60)
		if Play._GetVisual().spellDeclAge == 0 and Play._GetVisual().spellNameVM ~= nil then break end
	end
	st = Play._GetSpellSubtitleState()
	H.eq(st.delayTicks, 180, "clamped delay 3.0s = 180 ticks")
	H.eq(st.visible, false, "clamped 3s delay stays hidden at start")
	Settings.SetSubtitleDelay(0.4)
	-- Hide on declaration end and on window close.
	Settings.SetSubtitleDelay(0)
	sim:endSpellcard(fakeEnemy)
	for _ = 1, 220 do env.step(1 / 60) end
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 5 do
		env.step(1 / 60)
		if Play._GetVisual().spellDeclAge == 0 and Play._GetVisual().spellNameVM ~= nil then break end
	end
	H.eq(Play._GetSpellSubtitleState().visible, true, "delay 0 declaration visible before end")
	sim:endSpellcard(fakeEnemy)
	env.step(1 / 60)
	H.eq(Play._GetSpellSubtitleState().visible, false, "spell translation hidden on declaration end")
	H.check(not w.frame:IsShown(), "spell overlay frame hidden on end")
	-- No translation for an unmatched spell id: JP name draws, overlay hidden.
	Settings.SetSubtitleDelay(0)
	local list = data.stage1.spellcardNames
	local origCount = #list
	local unmatchedEntry = {
		id = 99, name = "Unmatched Spell", cell = sc.cell,
		bytes = { 65, 66, 67, 68, 69, 70, 71, 72, 73, 74 }, sprite = 0,
	}
	list[#list + 1] = unmatchedEntry
	for _ = 1, 220 do env.step(1 / 60) end
	sim:showSpellcard(fakeEnemy, 0, 99, "Unmatched Spell")
	for _ = 1, 10 do env.step(1 / 60) end
	H.check(Play._GetVisual().spellNameVM ~= nil and Play._GetVisual().spellNameCell ~= nil, "unmatched spell JP banner exists")
	H.check(Play._GetRenderStats().spellName == true, "unmatched spell JP name drawn")
	H.eq(Play._GetSpellSubtitleState().visible, false, "unmatched spell has no translation overlay")
	list[#list] = nil
	H.eq(#list, origCount, "temporary unmatched spellcard removed")
	-- Close hides overlays.
	sim:endSpellcard(fakeEnemy)
	for _ = 1, 220 do env.step(1 / 60) end
	sim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name)
	for _ = 1, 10 do env.step(1 / 60) end
	H.eq(Play._GetSpellSubtitleState().visible, true, "spell overlay visible before close")
	Play.Close()
	H.eq(Play._GetSpellSubtitleState().visible, false, "close hides spell overlay state")
	H.check(not w.frame:IsShown(), "close hides spell overlay frame")
	-- Restore defaults.
	Settings.SetSubtitleDelay(0.4)
	Settings.SetLocale("en")
	Settings.SetPlayFullscreen(false)
	setShape(origW, origH)
end

-- ============================================================ bomb translation overlay (real pack + synthetic timing)
do
	Settings.SetPlayFullscreen(true)
	setShape(1024, 768)
	Settings.SetLocale("en")
	Settings.SetSubtitleDelay(0)
	-- ReimuB (id 1) has a real bomb translation in pack 0.8.7.
	local sim, combat = freshRun("ReimuB")
	local frame = Play._GetFrame()
	env.keyDown(frame, "X"); env.step(1 / 60); env.keyUp(frame, "X")
	local v = Play._GetVisual()
	H.check(v.bombNameVM ~= nil and v.bombNameCell ~= nil, "ReimuB bomb banner exists")
	H.eq(Play._GetBombSubtitleState().visible, true, "delay 0 real ReimuB bomb translation shows on first tick")
	H.eq(Play._GetBombSubtitleState().text, 'Dream Sign "Evil-Sealing Circle"', "real ReimuB bomb translation text")
	H.eq(Play._GetBombSubtitleState().id, 1, "real ReimuB bomb translation id")
	for _ = 1, 10 do env.step(1 / 60) end
	H.check(Play._GetBombSubtitleWidgets().frame:IsShown(), "real bomb translation frame shown")
	local realBst = Play._GetBombSubtitleState()
	local realBl = Play._GetBannerLayouts()
	local realArea = areaRect(realBl.textArea)
	rectCovers(realBst.panel, copyRect(realBl.bomb.union), "real bomb panel covers JP name + bar union")
	inside(realBst.panel, realArea, EPS, "real bomb translation panel inside uncovered strip")
	noOverlap(realBst.panel, realBl.textArea.char, EPS, "real bomb translation panel clears char card")
	-- Synthetic override with the shared default 0.4s game-tick delay.
	Settings.SetSubtitleDelay(0.4)
	local savedBombs = tr.en.bombs
	tr.en.bombs = { ["0"] = "Fantasy Seal" }
	sim, combat = freshRun("ReimuA")
	frame = Play._GetFrame()
	env.keyDown(frame, "X"); env.step(1 / 60); env.keyUp(frame, "X")
	H.eq(Play._GetVisual().bombDeclAge, 0, "bomb declaration age starts 0")
	H.check(Play._GetVisual().bombNameVM ~= nil, "bomb banner created on declaration tick")
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb translation hidden before delay")
	H.eq(Play._GetBombSubtitleState().delayTicks, 24, "bomb translation delay 0.4s = 24 ticks")
	for i = 1, 23 do
		env.step(1 / 60)
		H.eq(Play._GetBombSubtitleState().visible, false, "bomb translation hidden before delay tick " .. i)
	end
	env.step(1 / 60)
	local bst = Play._GetBombSubtitleState()
	H.eq(bst.visible, true, "synthetic bomb translation appears after delay")
	H.eq(bst.text, "Fantasy Seal", "bomb translation text")
	H.eq(bst.id, 0, "bomb translation id")
	local bw = Play._GetBombSubtitleWidgets()
	H.check(bw.frame:IsShown() and bw.bg:IsShown() and bw.text:IsShown(), "bomb translation widgets shown")
	H.check(bw.bg.color ~= nil and bw.bg.color[4] >= 0.95, "bomb backing dark near-opaque")
	local bl = Play._GetBannerLayouts()
	local area = areaRect(bl.textArea)
	rectCovers(bst.panel, copyRect(bl.bomb.union), "bomb panel covers JP name + bar union")
	inside(bst.panel, area, EPS, "compact bomb translation panel inside uncovered strip")
	noOverlap(bst.panel, bl.textArea.char, EPS, "compact bomb translation panel clears char card")
	H.check(bw.frame:GetFrameLevel() > Play._GetTextLayers().text:GetFrameLevel(), "bomb overlay above text layer")
	H.check(bw.frame:GetFrameLevel() < Play._GetTextLayers().overlay:GetFrameLevel(), "bomb overlay below cards/panels")
	Settings.SetLocale("off")
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, false, "locale off hides bomb translation")
	Settings.SetLocale("en")
	env.step(1 / 60)
	H.eq(Play._GetBombSubtitleState().visible, true, "locale en re-shows bomb translation")
	-- Bomb end hides it.
	combat.bomb.timer = combat.bomb.duration
	for _ = 1, 80 do env.step(1 / 60) end
	H.eq(Play._GetBombSubtitleState().visible, false, "bomb translation hidden on bomb end")
	tr.en.bombs = savedBombs
	Settings.SetPlayFullscreen(false)
	setShape(origW, origH)
end

-- ============================================================ replay/final-state parity unchanged
do
	Settings.SetLocale("off")
	Settings.SetSubtitleDelay(0)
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
	local sc = data.stage1.spellcardNames[2]
	local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
	local function runReplay(locale)
		Settings.SetLocale(locale)
		Play.Close()
		H.check(Play.Open(), "open before replay")
		H.check(Play.StartReplay(rec), "StartReplay " .. locale)
		local steps = 0
		local snaps = {}
		local psim, pcombat = Play._GetSim(), Play._GetCombat()
		pcombat.godMode = true
		while Play._GetPhase() == "playing" and steps < ticks + 10 do
			env.step(1 / 60)
			steps = steps + 1
			if steps == 8 then psim:showSpellcard(fakeEnemy, sc.sprite, sc.id, sc.name) end
			if steps == 90 then psim:endSpellcard(fakeEnemy) end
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
	H.eq(on.steps, off.steps, "replay step count identical with spell overlay on/off")
	H.eq(on.score, off.score, "replay final score identical")
	H.eq(on.ticks, off.ticks, "replay final ticks identical")
	H.eq(#on.snaps, #off.snaps, "replay snapshot count identical")
	for i = 1, #off.snaps do
		local a, b = off.snaps[i], on.snaps[i]
		H.eq(a.tick, b.tick, "replay tick parity " .. i)
		H.eq(a.score, b.score, "replay score parity " .. i)
		H.eq(a.rng, b.rng, "replay RNG parity " .. i)
		H.near(a.x, b.x, 1e-12, "replay x parity " .. i)
		H.near(a.y, b.y, 1e-12, "replay y parity " .. i)
	end
	Settings.SetLocale("en")
end

Play.Close()
Settings.SetPlayFullscreen(false)
setShape(origW, origH)
M.screenW, M.screenH = origScreenW, origScreenH
print("ALL OK: text_layers")
