-- 0.31.0 F4 presentation polish: player bomb declaration banner (text.anm
-- script 6 bomb name cell on text3.tga + face script 1 portrait/sprite from
-- BombData.cpp/Gui::ShowBombNamePortrait), all four shot types, interrupt and
-- hide on bomb end. Requires the local data pack 0.8.2.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: bomb_banner (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play

H.eq(T.VERSION, "0.39.0", "addon version")

-- 1. Data pack: four bomb names (shotKey 0..3 = ReimuA/ReimuB/MarisaA/MarisaB)
-- with CP932 byte lengths from the verified exe, source face/sprite mapping
-- and shared text-atlas cells on page 3.
local pack = T.Stage1.LoadPack()
H.eq(pack.packVersion, "0.8.3", "pack version 0.8.3")
local bombs = pack.bombNames
H.check(type(bombs) == "table" and #bombs == 4, "four bomb-name entries")
local expectedBytes = { 16, 14, 30, 24 }
local expectedFace = { "a", "b", "b", "a" }
local expectedCell = { 568, 569, 570, 571 }
for i = 1, 4 do
	local e = bombs[i]
	H.eq(e.id, i - 1, "bomb entry id " .. i)
	H.check(type(e.name) == "string" and #e.name > 0, "bomb name string " .. i)
	H.check(e.name:find("「", 1, true) ~= nil and e.name:sub(-3) == "」",
		"bomb name has source brackets " .. i)
	H.eq(#e.bytes, expectedBytes[i], "bomb name CP932 byte length " .. i)
	H.eq(e.face, expectedFace[i], "bomb portrait face sheet selector " .. i)
	H.eq(e.sprite, 1, "bomb portrait sprite 1 " .. i)
	H.eq(e.cell, expectedCell[i], "bomb name text atlas cell " .. i)
	local cell = pack.textCells[e.cell]
	H.check(cell ~= nil, "bomb cell exists " .. i)
	H.eq(cell.page, 3, "bomb name cell on text3.tga " .. i)
	H.check(cell.w > 100 and cell.w <= 256 and cell.h == 18, "bomb cell dimensions " .. i)
	H.eq(pack.stages[1].bombNames, bombs, "stage merged bombNames alias")
	H.eq(pack.stages[7].bombNames, bombs, "stage 7 merged bombNames alias")
end
H.eq(pack.textCells[bombs[1].cell].x ~= pack.textCells[bombs[2].cell].x
	or pack.textCells[bombs[1].cell].y ~= pack.textCells[bombs[2].cell].y, true,
	"bomb cells occupy distinct atlas rectangles")

-- 2. Play window: each of the four shot types triggers the bomb banner once
-- when the bomb starts, with the source script/sprite/cell, animates it and
-- interrupts/hides it when the bomb ends.
local shots = {
	{ name = "ReimuA", key = 0, duration = 300, sheetA = "face_chara_a", sheetB = "face_chara_b",
		portraitSheet = "face_chara_a" },
	{ name = "ReimuB", key = 1, duration = 140, sheetA = "face_chara_a", sheetB = "face_chara_b",
		portraitSheet = "face_chara_b" },
	{ name = "MarisaA", key = 2, duration = 250, sheetA = "face_chara_m_a", sheetB = "face_chara_m_b",
		portraitSheet = "face_chara_m_b" },
	{ name = "MarisaB", key = 3, duration = 300, sheetA = "face_chara_m_a", sheetB = "face_chara_m_b",
		portraitSheet = "face_chara_m_a" },
}

for _, spec in ipairs(shots) do
	Play.Close()
	H.check(Play.SetShotName(spec.name), "select " .. spec.name)
	H.check(Play.Open(), "open play window for " .. spec.name)
	Play._GetButtons().resume:Click()
	H.eq(Play._GetPhase(), "playing", spec.name .. " playing")
	local frame = Play._GetFrame()
	local sim = Play._GetSim()
	local combat = Play._GetCombat()
	local visual = Play._GetVisual()
	H.check(visual ~= nil, spec.name .. " visual created")
	combat.godMode = true
	sim.player.state = T.Combat.PLAYER_STATE_ALIVE
	sim.player.stateTimer = 0
	sim.player.bulletGracePeriod = 0
	H.eq(combat.shotKey, spec.key, spec.name .. " combat shot key")
	H.eq(visual.bombNameVM, nil, spec.name .. " no bomb banner before bombing")
	H.eq(visual.bombPortraitVM, nil, spec.name .. " no bomb portrait before bombing")
	H.check(not Play._GetRenderStats().bombName, spec.name .. " render stats bombName false before bomb")
	local backdrops = Play._GetTextBackdrops()
	H.check(backdrops.bombNameBar ~= nil, "bomb name bar created")
	H.eq(backdrops.bombNameBar.layer, "BACKGROUND", "bomb name bar draws below pooled text")
	H.check(not backdrops.bombNameBar:IsShown(), "bomb name bar hidden before bombing")

	-- Press X: bomb starts on the next simulation tick.
	env.keyDown(frame, "X")
	env.step(1 / 60)
	env.keyUp(frame, "X")
	H.check(combat.bomb.active, spec.name .. " bomb active")
	H.eq(combat.bomb.duration, spec.duration, spec.name .. " bomb duration")
	H.check(visual.bombActive, spec.name .. " visual bomb banner active")
	H.check(visual.bombNameVM ~= nil, spec.name .. " bomb name VM created")
	H.eq(visual.bombNameCellId, bombs[spec.key + 1].cell, spec.name .. " bomb name cell id")
	H.eq(visual.bombNameCell, pack.textCells[bombs[spec.key + 1].cell], spec.name .. " bomb name cell")
	H.eq(visual.bombNameBarLength, #bombs[spec.key + 1].bytes * 15 / 2 + 16,
		spec.name .. " source bombNameBarLength formula")
	H.check(visual.bombPortraitVM ~= nil, spec.name .. " bomb portrait VM created")
	H.eq(visual.bombPortraitVM.fileKey, spec.portraitSheet, spec.name .. " bomb portrait sheet")
	H.eq(visual.bombPortraitVM.spriteId, 1, spec.name .. " bomb portrait sprite 1")
	H.check(visual.bombPortraitVM.instrs ~= nil, spec.name .. " bomb portrait script runs")
	local st = Play._GetRenderStats()
	H.check(st.bombName == true, spec.name .. " bomb name drawn")
	H.check(st.bombPortrait == true, spec.name .. " bomb portrait drawn")
	H.check(st.bombBar == true, spec.name .. " front.anm bomb background bar drawn")
	H.check(visual.bombBgVM ~= nil and visual.bombBgVM.spriteId == 21, spec.name .. " bomb bar uses front.anm sprite 21")
	H.near(visual.bombBgVM.scaleX, visual.bombNameBarLength / 14, 1e-4,
		spec.name .. " front.anm bomb bar scaleX = barLength / 14")
	H.near(visual.bombBgVM.posX,
		visual.bombNameVM.posX + visual.bombNameBarLength * 16 / 15 / 2 - 128 - 16, 1e-4,
		spec.name .. " source bomb background pos.x formula")
	H.check(not backdrops.bombNameBar:IsShown(), spec.name .. " solid fallback bar not shown with front.anm")

	local nameVM = visual.bombNameVM
	local portraitVM = visual.bombPortraitVM
	H.near(nameVM.posX, 192, 0.001, spec.name .. " bomb name starts at source x=192")
	H.near(nameVM.posY, 344, 0.01, spec.name .. " bomb name starts at source y=344")
	H.check(nameVM.scaleX > 2.5 and nameVM.scaleX < 3.0, spec.name .. " bomb name starts near 3x scale")
	local alpha0, scale0, portraitX0 = nameVM.a, nameVM.scaleX, portraitVM.posX

	-- Animation advances on game ticks without recreating the VMs.
	for _ = 1, 12 do env.step(1 / 60) end
	H.eq(visual.bombNameVM, nameVM, spec.name .. " bomb name VM persists across ticks")
	H.eq(visual.bombPortraitVM, portraitVM, spec.name .. " bomb portrait VM persists across ticks")
	H.check(nameVM.a > alpha0, spec.name .. " bomb name alpha fades in")
	H.check(nameVM.scaleX < scale0, spec.name .. " bomb name scale shrinks toward 1")
	H.check(portraitVM.posX > portraitX0, spec.name .. " bomb portrait slides in from the left")
	st = Play._GetRenderStats()
	H.check(st.bombName == true, spec.name .. " bomb name still drawn mid-banner")
	H.check(st.bombPortrait == true, spec.name .. " bomb portrait still drawn mid-banner")

	-- Let the script reach scale 1 / full alpha at t=30 (source script 6).
	for _ = 1, 18 do env.step(1 / 60) end
	H.near(nameVM.scaleX, 1, 0.01, spec.name .. " bomb name scale reaches 1 at t=30")
	H.near(nameVM.scaleY, 1, 0.01, spec.name .. " bomb name scaleY reaches 1 at t=30")
	H.check(nameVM.a >= 250, spec.name .. " bomb name fully opaque after fade-in")

	-- Finish the bomb: EndPlayerSpellcard interrupts the name script and it
	-- slides off-left and hides; the portrait script also finishes by t=120.
	combat.bomb.timer = combat.bomb.duration
	env.step(1 / 60)
	H.check(not combat.bomb.active, spec.name .. " bomb ended")
	H.check(not visual.bombActive, spec.name .. " visual bomb flag cleared on end")
	local gone = false
	for _ = 1, 60 do
		env.step(1 / 60)
		if visual.bombNameVM == nil then gone = true; break end
	end
	H.check(gone, spec.name .. " bomb name VM exits after interrupt")
	H.check(Play._GetRenderStats().bombName == false, spec.name .. " bomb name hidden after exit")
	H.check(not backdrops.bombNameBar:IsShown(), spec.name .. " solid fallback bar hidden after exit")
	H.check(Play._GetRenderStats().bombBar == false, spec.name .. " front bomb bar hidden after exit")
	local portraitGone = false
	for _ = 1, 140 do
		env.step(1 / 60)
		if visual.bombPortraitVM == nil then portraitGone = true; break end
	end
	H.check(portraitGone, spec.name .. " bomb portrait VM finishes")
	H.check(Play._GetRenderStats().bombPortrait == false, spec.name .. " bomb portrait hidden after finish")
	H.eq(sim:FirstError(), nil, spec.name .. " no simulation errors during bomb banner test")
end

-- 3. Second bomb retriggers the banner and uses the new character sheet after
-- switching from Reimu to Marisa (shared face keys updated per sim).
Play.Close()
Play.SetShotName("ReimuA")
Play.SetStage(1)
Play.Open()
Play._GetButtons().resume:Click()
local frame = Play._GetFrame()
local sim = Play._GetSim()
local combat = Play._GetCombat()
local visual = Play._GetVisual()
combat.godMode = true
sim.player.state = T.Combat.PLAYER_STATE_ALIVE
sim.player.bulletGracePeriod = 0
env.keyDown(frame, "X")
env.step(1 / 60)
env.keyUp(frame, "X")
H.check(visual.bombNameVM ~= nil, "first bomb banner started")
-- End the bomb rapidly and wait for exit.
combat.bomb.timer = combat.bomb.duration
env.step(1 / 60)
for _ = 1, 60 do
	env.step(1 / 60)
	if visual.bombNameVM == nil then break end
end
H.check(visual.bombNameVM == nil, "first bomb banner exited")
-- Second bomb on the same run triggers a fresh banner VM.
sim.player.bombs = 3
sim.player.state = T.Combat.PLAYER_STATE_ALIVE
sim.player.bulletGracePeriod = 0
env.keyDown(frame, "X")
env.step(1 / 60)
env.keyUp(frame, "X")
H.check(combat.bomb.active, "second bomb active")
H.check(visual.bombNameVM ~= nil, "second bomb banner created")
H.eq(visual.bombNameCellId, bombs[1].cell, "second bomb uses ReimuA name cell")
H.eq(Play._GetRenderStats().bombName, true, "second bomb banner drawn")
Play.Close()
H.check(Play._GetVisual() == nil, "close clears visual state")
H.eq(Play._GetPhase(), "hidden", "play window closed")

H.finish("bomb_banner")
