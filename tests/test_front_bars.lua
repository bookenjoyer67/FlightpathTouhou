-- 0.38.0 F4 presentation polish: source front.anm declaration name bars
-- (bomb background script 23 sprite 21, enemy spellcard background script 24
-- sprite 22). Verifies the data pack 0.8.4 front assets, the source pos/scale
-- formulas in the play window, right-aligned spellcard name canvas, hiding on
-- banner end, and the solid-colour fallback when front.anm is unavailable.
-- Requires the local data pack 0.8.4.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.DATA_DIR .. "/data.lua", "rb")
if not probe then
	print("ALL OK: front_bars (skipped: local data pack not generated)")
	return
end
probe:close()

local env = H.boot({ dataPack = true, apiCostMs = 0.0005 })
local M, T, Play = env.M, env.T, env.T.Play

H.eq(T.VERSION, "0.46.0", "addon version")

-- 1. Data pack 0.8.4: shared front.anm (24 sprites/25 scripts) + front.tga
-- with the two 14x16 static bar sprites and the shared declaration scripts.
local pack = T.Stage1.LoadPack()
H.eq(pack.packVersion, "0.8.4", "pack version 0.8.4")
local front = pack.stage1.anmFiles.front
H.check(front ~= nil, "front ANM present in stage 1 merged files")
H.eq(front.source, "front.anm", "front ANM source")
H.eq(front.sprites[21].w, 14, "sprite 21 width 14")
H.eq(front.sprites[21].h, 16, "sprite 21 height 16")
H.eq(front.sprites[22].w, 14, "sprite 22 width 14")
H.eq(front.sprites[22].h, 16, "sprite 22 height 16")
H.eq(front.scripts[23][1].o, 1, "script 23 sets a sprite")
H.eq(front.scripts[23][1].a[1], 21, "script 23 selects sprite 21")
H.eq(front.scripts[23][2].o, 15, "script 23 ends static (ANM_STATIC)")
H.eq(front.scripts[24][1].a[1], 22, "script 24 selects sprite 22")
H.eq(front.scripts[24][2].o, 15, "script 24 ends static (ANM_STATIC)")
H.check(pack.stage1.sheets.front ~= nil, "front sheet registered")
H.eq(pack.stage1.sheets.front.caption, "UI front sprites (bomb/spellcard name bars)", "front sheet caption")
H.check(pack.stage7.anmFiles.front == pack.stage1.anmFiles.front, "front ANM shared into stage 7")

-- 2. Play window: bomb and spellcard backgrounds draw from front.anm with the
-- source Gui::DrawStageElements pos.x/scaleX overrides; the solid fallback
-- bars stay hidden while front.anm is available.
Play.Close()
H.check(Play.SetShotName("ReimuA"), "select ReimuA")
H.check(Play.Open(), "open play window")
Play._GetButtons().resume:Click()
H.eq(Play._GetPhase(), "playing", "playing")
local frame = Play._GetFrame()
local sim = Play._GetSim()
local combat = Play._GetCombat()
local visual = Play._GetVisual()
H.check(visual ~= nil, "visual created")
local backdrops = Play._GetTextBackdrops()

-- Static background VMs are created once at stage start like
-- GuiImpl::ActualAddedCallback (scripts 23/24).
H.check(visual.bombBgVM ~= nil and visual.bombBgVM.visible, "bomb background VM started")
H.eq(visual.bombBgVM.fileKey, "front", "bomb background file front")
H.eq(visual.bombBgVM.scriptId, 23, "bomb background script 23")
H.eq(visual.bombBgVM.spriteId, 21, "bomb background sprite 21")
H.check(visual.spellBgVM ~= nil and visual.spellBgVM.visible, "spellcard background VM started")
H.eq(visual.spellBgVM.fileKey, "front", "spellcard background file front")
H.eq(visual.spellBgVM.scriptId, 24, "spellcard background script 24")
H.eq(visual.spellBgVM.spriteId, 22, "spellcard background sprite 22")
H.check(not Play._GetRenderStats().bombBar, "bomb bar hidden before bomb")
H.check(not Play._GetRenderStats().spellBar, "spell bar hidden before spellcard")

-- Bomb banner: front sprite 21 spans scaleX = barLength / 14 centered at
-- name.pos.x + barLength*16/15/2 - 128 - 16 (source formula).
combat.godMode = true
sim.player.state = T.Combat.PLAYER_STATE_ALIVE
sim.player.stateTimer = 0
sim.player.bulletGracePeriod = 0
env.keyDown(frame, "X")
env.step(1 / 60)
env.keyUp(frame, "X")
H.check(combat.bomb.active, "bomb active")
local st = Play._GetRenderStats()
H.check(st.bombBar == true, "front.anm bomb background drawn")
H.check(st.bombName == true, "bomb name drawn")
H.check(visual.bombBgVM.posX ~= nil, "bomb background pos updated")
H.near(visual.bombBgVM.scaleX, visual.bombNameBarLength / 14, 1e-5, "bomb bar scaleX")
H.near(visual.bombBgVM.scaleY, 1, 1e-5, "bomb bar scaleY stays 1")
H.near(visual.bombBgVM.posX, visual.bombNameVM.posX + visual.bombNameBarLength * 16 / 15 / 2 - 128 - 16,
	1e-4, "bomb bar source pos.x offset")
H.near(visual.bombBgVM.posY, visual.bombNameVM.posY, 1e-4, "bomb bar tracks name y")
H.check(not backdrops.bombNameBar:IsShown(), "solid bomb fallback hidden with front.anm")
-- Bar tracks the name VM's scale-in and (from t=100) slide animation.
for _ = 1, 40 do env.step(1 / 60) end
H.near(visual.bombBgVM.posX, visual.bombNameVM.posX + visual.bombNameBarLength * 16 / 15 / 2 - 128 - 16,
	1e-4, "bomb bar follows animated name VM")
H.near(visual.bombNameVM.scaleX, 1, 0.01, "bomb name reached scale 1")
local yBefore = visual.bombBgVM.posY
for _ = 1, 85 do env.step(1 / 60) end
H.check(visual.bombNameVM ~= nil and visual.bombNameVM.posY > 350, "bomb name slides down from t=100")
H.near(visual.bombBgVM.posY, visual.bombNameVM.posY, 1e-4, "bomb bar follows animated name y")
H.check(visual.bombBgVM.posY ~= yBefore, "bomb bar moved with the name slide")

-- End bomb and wait until the banner VM exits; the bar stops being drawn.
combat.bomb.timer = combat.bomb.duration
env.step(1 / 60)
for _ = 1, 80 do
	env.step(1 / 60)
	if visual.bombNameVM == nil then break end
end
H.check(visual.bombNameVM == nil, "bomb banner exited")
H.check(Play._GetRenderStats().bombBar == false, "front bomb bar hidden after exit")
H.check(not backdrops.bombNameBar:IsShown(), "solid bomb fallback stays hidden after exit")

-- Spellcard banner: front sprite 22 spans scaleX = barLength / 14 centered at
-- name.pos.x + 128 - barLength*16/15/2.
local fakeEnemy = { position = { x = 192, y = 160, z = 0 }, _dead = false, flags = {} }
sim:showSpellcard(fakeEnemy, 0, 0, "Test Spell")
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(st.spellBar == true, "front.anm spellcard background drawn")
H.check(st.spellName == true, "spellcard name drawn")
H.check(visual.spellNameVM ~= nil, "spellcard name VM exists")
local sc = pack.stage1.spellcardNames[1]
H.eq(visual.spellNameBarLength, #sc.bytes * 15 / 2 + 16, "spellcardNameBarLength source formula")
H.near(visual.spellBgVM.scaleX, visual.spellNameBarLength / 14, 1e-5, "spell bar scaleX")
H.near(visual.spellBgVM.scaleY, 1, 1e-5, "spell bar scaleY stays 1")
H.near(visual.spellBgVM.posX, visual.spellNameVM.posX + 128 - visual.spellNameBarLength * 16 / 15 / 2,
	1e-4, "spell bar source pos.x offset")
H.near(visual.spellBgVM.posY, visual.spellNameVM.posY, 1e-4, "spell bar tracks name y")
H.check(not backdrops.spellNameBar:IsShown(), "solid spellcard fallback hidden with front.anm")
sim:endSpellcard(fakeEnemy)
for _ = 1, 90 do
	env.step(1 / 60)
	if visual.spellNameVM == nil then break end
end
H.check(visual.spellNameVM == nil, "spellcard name VM exited")
H.check(Play._GetRenderStats().spellBar == false, "front spell bar hidden after exit")

-- 3. Fallback: if front.anm is unavailable (old 0.8.2 pack), both banners fall
-- back to the solid-colour BACKGROUND bars so the UI stays readable.
visual.bombBgVM = nil
visual.spellBgVM = nil
sim.player.bombs = 3
sim.player.state = T.Combat.PLAYER_STATE_ALIVE
sim.player.bulletGracePeriod = 0
env.keyDown(frame, "X")
env.step(1 / 60)
env.keyUp(frame, "X")
H.check(combat.bomb.active, "second bomb active")
st = Play._GetRenderStats()
H.check(st.bombBar == false, "no front bomb bar without front VM")
H.check(st.bombName == true, "bomb name still drawn in fallback")
H.check(backdrops.bombNameBar:IsShown(), "solid bomb fallback bar shown")
H.check(backdrops.bombNameBar:GetAlpha() > 0, "solid fallback bar alpha > 0")

sim:showSpellcard(fakeEnemy, 0, 1, "Test Fallback")
env.step(1 / 60)
st = Play._GetRenderStats()
H.check(st.spellBar == false, "no front spell bar without front VM")
H.check(st.spellName == true, "spellcard name still drawn in fallback")
H.check(backdrops.spellNameBar:IsShown(), "solid spellcard fallback bar shown")
H.eq(sim:FirstError(), nil, "no simulation errors during front bar test")

Play.Close()
H.eq(Play._GetPhase(), "hidden", "play window closed")
H.finish("front_bars")
