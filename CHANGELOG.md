# Changelog

## 0.20.0 - 2026-12-26

Stage 6 slice (Remilia), timed dialogue/stage-results model and source-exact fixes surfaced by full-stage oracle parity.

- **Data pack 0.8.0 (schema 2, no format change):** default stages are now `1,2,3,4,5,6` (`--stages all` still imports 1–7). Shared text atlas grows to 390 cells across two pages: 259 on `text.tga` (1024×1024) + 131 on `text2.tga` (1024×512). Stage 6 data: ECL 46 subs / 1158 instructions / 139 timeline events / 75 opcodes / 11 spellcard names, msg6 13 raw scripts (6 unique entries) / 81 lines, STD 3 objects / 18 quads / 19 instances / 15 script entries (`エリュシオンに血の雨`), `stg6enm`/`stg6enm2`/`stg6bg`/`eff05`, stage faces `face09b` (A, 2 sprites), `face10a` (B, 1 sprite), `face10b` (C, 1 sprite), BGM `th06_12.wav` → `stage6.ogg` and `th06_13.wav` → `boss6.ogg`; practice-start power 128. Stage 6 spellcard names are cells 380–390 (page 2) and Stage 6 dialogue uses 343 page-2 text ops.
- **Stage 6 EX instructions:** `Sim:exIns` id 6 `ExInsStage6XFunc6` (angle sweep, zeroed-template timer first spawns at current=8 with 1 range + 2 effect-19 immediate + 2 float RNG draws; invisible resets `effectIdx`), id 7 `ExInsStage6Func7` (two 8-laser rings × 3 passes = 48 lasers with Normal 28×112 / Hard-Lunatic 20×440 props and attackType 1 bullet mode), id 8 `ExInsStage6Func8` (large bullets → slow state-8 ball replacements + var3 count), id 9 `ExInsStage6Func9` (distance-angled acceleration on stationary small bullets), id 10 `ExInsStage6XFunc10` (bomb clears anm/interact for 60 ticks then restores `0xa1`/interaction while sharing id 6's body), and id 11 `ExInsStage6Func11` (per-bullet random acceleration). `EX_INS_REPEAT` uses `ctx.funcSetFunc` and persists across `CallEclSub` callbacks/interrupts.
- **Stage 6 presentation:** `stageFaceSprite` now follows source face-stage ANM offsets A=+0/B=+2/C=+3 and keeps the previous sprite on failed `SetActiveSprite` requests, so Stage 6 dialogue/spellcards resolve `face09b`/`face10a`/`face10b` (including `face_stage_c` and invalid sprite 4/5 no-ops). Stage-clear `MSG_OPCODE_STAGERESULTS` applies `Gui::UpdateStageElements`'s stage score formula (incl. stage≥6 lives/bombs bonus, difficulty modifiers, `extraLives = -1` for stage 6+) in timed traces and the play window.
- **Timed dialogue / reference traces:** `Sim:updateTimedDialogue` models `GuiImpl::RunMsg` (timer, timed WAIT frame pauses, `ECLRESUME` ignore counter, STAGERESULTS/STAGEEND), replacing the old `autoAdvanceDialogue=true` limitation in `tools/lua_oracle_trace.lua`; trace rows now use the real game tick and timed dialogue matches the oracle script-for-script (e.g. Stage 6 script 2 freezes the timeline 241 ticks).
- **Source-exact core fixes surfaced by Stage 6 full-stage oracle parity:**
  - Timeline opcodes 11/12 were swapped: 11 is `PLAYER_POWER`, 12 is `BOSS_WAIT`. Timeline time now genuinely freezes at a boss wait (and during dialogue waits); the old bug set power to 0 and advanced the timeline early.
  - Boss ownership mirrors source: `EnemyManager::bosses[]` pointers are cleared only by `ECL BOSS_SET(-1)`; `g_Gui.bossPresent` is cleared by deaths/despawns/negative BOSS_SET. Timeline boss-wait uses the pointer + active slot.
  - `BulletManager::DespawnBullets` awards its escalating bullet bonus (2000, 2010, … capped 12800) to score for every state≠0 bullet; spellcard end/capture, death drops and clears now include it.
  - Death modes mirror `EnemyManager` switch fallthrough: mode 3 keeps the enemy interactable (so the damage/score/particle pass continues), does not add `enemy.score`/mark terminal or count a kill, resets deathMode to 0, and lets the script's later `ENEMY_LIFE_SET 0` trigger mode 0 (score, drop, terminal despawn); `CallEclSub` callbacks keep `funcSetFunc`.
  - `StageResults`/dialogue/stage-clear timings and score bonuses match the oracle; `tests/test_stage1_sim.lua` event records now carry `gameTick` (diagnostic `.tick` stays timeline time). Stage 1 aimbot (both spellcards captured, score 1,811,340), Stage 2/3/4/5 goldens and Stage 1 sim timeline-time assertions were updated to the source-correct values.
- **Stage 6 oracle parity:** new `tools/oracle_stage6.sh` + `tests/test_oracle_stage6_compare.lua` match seed 4660 Normal idle 600/600, move 480/480, fire 300/300, death 803/803, death-continue through tick 1851 (oracle GameManager reinit at 1852) with full arrays/RNG. Additionally verified against the headless oracle with timed dialogue + `--god-mode --auto-shoot`: Stage 6 Normal matches every compared field through tick 30770 (STAGEEND after stage results; max bullet position error 0.00769 < 0.01 tolerance), covering EX ids 4/6/7/8/9/10; Stage 6 Hard matches through tick 27244 (covering EX id 11 first called tick 25537), with only a boundary-despawn float drift at x≈392 at tick 27245. All Stage 1–5 gate comparisons still pass.
- **Stage 6 tests:** new `tests/test_stage6.lua` covers direct EX id 6/10/7/8/9/11 behaviour, timed-dialogue freeze/release, stage-results bonus, all-difficulty 30000-tick god-mode smoke (Easy 546 spawns / 5184 patterns / clear 18984; Normal 306 / 4948 / 16849; Hard 426 / 6178 / 18120; Lunatic 426 / 7574 / 18121; 6 spellcards, 3 dialogue reads, EX ids 4/6/7/8/9/10 + 11 on Hard/Lunatic, 0 errors/warnings) and mock play window (`STAGE 6 - エリュシオンに血の雨`, `stage6.ogg`, power 128, page-2 dialogue/spellcard text, `face_stage_c` portrait, `/fptplay 6`). Selector/list tests updated for 6 stages. 30 test files pass.
- **Known gaps/limits:** Stage 1/2 EX ids 0/1/2 (`ExInsCirnoRainbowBallJank`, `ExInsShootAtRandomArea`, `ExInsShootStarPattern`) are still unimplemented (they lie after the current Stage 1/2 gate traces); Stage 7/Extra runtime is not yet verified; the Hard long god-trace shows a near-boundary float drift at tick 27245; real-client verification of 0.20.0 remains pending user testing.

## 0.19.0 - 2026-12-26

Stage 5 slice, paginated text atlas and source-exact simulation fixes.

- **Data pack 0.8.0 (schema 2):** default stages are now `1,2,3,4,5` (`--stages all` still imports 1–7). Stage 5 data: ECL 52 subs / 972 instructions / 238 timeline events / 71 opcodes / 8 spellcard names, msg5 14 raw scripts (8 unique entries) / 84 lines, STD 4 objects / 49 quads / 145 instances / 97 script entries (`紅い月に瀟洒な従者を`), `stg5enm`/`stg5enm2`/`stg5bg`/`eff05`/`face09a`/`face09b`, BGM `th06_10.wav` → `stage5.ogg` and `th06_11.wav` → `boss5.ogg`, starting power 128.
- **Paginated text atlas:** `build_text_atlas` now writes `text.tga` (1024×1024, 259 cells) and `text2.tga` (1024×512, 38 cells) for stages 1–5 (297 cells total); every cell carries `page`; the pack registers `text2` and the play renderer selects `text`/`text2`/… per cell for dialogue lines and spellcard name banners. Stage 5 spellcard names (cells 290–297) and 30 dialogue ops live on page 2. `--stages all` now paginates to 3 pages (567 cells).
- **Stage 5 EX instructions:** `Sim:exIns` id 4 `ExInsStage56Func4` (time stop from the low byte for param<2; retime up to 14/52 large bullets for param>=2, clearing var2) and id 5 `ExInsStage5Func5` (9-bullet ring every `var2 % 9 == 0`, source matrix/trig math, 1/3 bullets by difficulty, sound 7).
- **Source-exact fixes:** `EnemyManager::RunEclTimeline` periodic subrank increase (`IncreaseSubrank(100)` every `2400 - livesRemaining*240` frames while no dialogue is active); ItemManager state-2 interpolation/gravity/magnet positions quantised to f32 (fixes an exact item-box boundary tick in Stage 5 death-continue); ECL `AddNormalizeAngle`/`ReduceAngle` use source f32 `ZUN_PI`/`ZUN_2PI`; `tools/lua_oracle_trace.lua` records the real stage id in its trace scope. Stage 1–4 oracle gates still match; Stage 2/Stage 5 long-smoke goldens updated for the periodic subrank RNG shift.
- **Stage 5 oracle parity:** new `tools/oracle_stage5.sh` and `tests/test_oracle_stage5_compare.lua`: seed 4660 Normal idle 600/600, move 480/480, fire 300/300, death 630/630 (physical-hit terminal), death-continue through tick 1668 (oracle GameManager reinit at 1669) all match including full items/bullets/lasers arrays and RNG.
- **Stage 5 tests:** new `tests/test_stage5.lua` covers direct EX id 4/5 behaviour, periodic subrank timing, all-difficulty 24000-tick headless smoke (Easy 176 spawns / 2997 patterns / clear 23082; Normal 180 / 3124 / 22753; Hard 174 / 3485 / 23271; Lunatic 192 / 3988 / 23155; 4 spellcards, 3 dialogue reads, time stop observed, 0 errors/warnings), mock play window (`STAGE 5 - 紅い月に瀟洒な従者を`, `stage5.ogg`, power 128, msg5 dialogue, page-2 spellcard name drawn from `text2.tga`) and `/fptplay 5`. Data/view/stage 2–4 tests updated for 5 stages, 2 text pages and 14 registered Stage 1 sheets; 28 test files pass.
- **Known limit:** the headless trace harness (`autoAdvanceDialogue=true`) skips dialogue waits immediately while the oracle pauses for timed dialogue scripts (Stage 5's first dialogue pauses ticks 3374–3613); the five gate traces stop before it. Full god-mode trace parity after a dialogue wait waits for a timed-dialogue mode in the harness. Real-client verification of 0.19.0 remains pending user testing.

## 0.18.0 - 2026-12-26

Stage 4 slice, EX instructions, float/slot fidelity and per-stage sheet files.

- **Data pack 0.7.2:** default stages now 1,2,3,4 (206 text cells in the 1024×1024 atlas — stages 1–4 still fit one page; stage 5+ will need pagination). Stage 4: ECL 61 subs / 1969 instructions / 404 timeline events / 89 opcodes / 18 spellcards, msg4 4 entries / 49 lines, STD 5 objects / 82 quads / 54 instances / 35 script entries (`暗闇の館 ～ Save the mind.`), `stg4enm`/`stg4bg`/`eff04`/`face08a`/`face08b`, BGM `th06_08.wav` → `stage4.ogg`, `th06_09.wav` → `boss4.ogg`. Per-stage TGA filenames are now `stageN_<sheet>.tga` (previously stage 2+ own sheets overwrote `fx_cloud.tga` etc. on disk; fixed). `eff04.png` (413×407) is padded to 512×512 and the ANM texture dimensions updated.
- **Stage 4 EX instructions:** `Sim:exIns` implements `ExInsPatchouliShottypeSetVars` (id 3, `var1/2/3` per character/shot table) and `ExInsStage4Func12` (id 12, spawn the enemy bullet pattern 64px out along each active laser angle, `utils::Rotate` order, mutating `bulletProps`). This removes Stage 4's `pc out of range in sub 39` error and runs its element phases/spellcards.
- **Float32/slot fidelity (corrected across all stages):** ECL movement now quantizes `speed`/axis velocities/positions to f32 like the source (`sincosmul`, `Enemy::Move`), fixing exact bounds tangencies (Stage 4 first-wave enemy at y=-16, half-height 16). Enemy storage now mirrors the source fixed 255-slot pool: `SpawnEnemy` allocates the lowest free slot, `Sim:Step` visits enemies in ascending slot order using per-tick stamps so enemies spawned into a later free slot are processed the same tick while those reusing an already-passed slot wait — this fixes the Stage 4 pattern-phase drift. All Stage 1/2/3 oracle traces still match.
- **Stage 4 oracle parity:** `tools/oracle_stage4.sh` + `tests/test_oracle_stage4_compare.lua`: seed 4660 Normal idle 600/600, move 480/480, fire 300/300, death 834/834, death-continue through tick 1559 (oracle GameManager reinit at 1560) — all fields including full items/bullets/lasers arrays and RNG match.
- **Stage 4 checks:** god-mode held fire seed 0x1234 clears Easy 18741, Normal 22590, Hard 24384, Lunatic 24424 with 0 errors; Normal runs 4 spellcards and EX calls. New `tests/test_stage4.lua` covers headless, msg4 dialogue, spellcard banner/portrait, mock play window (menu `STAGE 4 - SAVE THE MIND.`, `stage4.ogg`, power 128, selector label `Stage 4 of 4 - Save the mind.`) and `/fptplay 4`. Stage 2/3 test expectations updated for the corrected f32/slot behaviour and 4-stage selector labels.
- **Tests:** 26 test files pass. Real-client verification of Stage 4 and the updated text z-order remains pending.

## 0.17.1 - 2026-12-26

Dialogue text visibility fix (real cause found).

- The text atlas itself was already bright, but `dialogueBox` (and `spellNameBar`) were created on the **OVERLAY** texture sublevel while pooled text/portrait textures are **ARTWORK**. In WoW, OVERLAY draws above ARTWORK regardless of creation order, so the 80%-opaque dark box was painted over the text, making it look dark grey (the screenshot symptom). Both backdrops now use the **BACKGROUND** sublevel, so the pooled ARTWORK text and portraits draw above the box; fallback FontString text remains OVERLAY.
- Added a regression assertion that the dialogue box and spellcard name bar stay on the BACKGROUND sublevel; 24 test files pass. No data-pack change (stays 0.7.1).

## 0.17.0 - 2026-12-26

In-window stage selector.

- Added **< Prev** / **Next >** stage selector buttons and a `Stage N of M - Name` label to the play-window overlay (menu, pause, game over, clear). Clicking cycles through every imported stage, updates the menu title/header/HUD/Start labels, and resets to the menu for the chosen stage. The selection is persisted in `FlightpathTouhouDB.play.stage` (plain data) and restored on the next open/reload if that stage is still in the pack.
- `Play._GetButtons()` now exposes `stagePrev`/`stageNext`, and `Play._GetStageLabel()` returns the selector text. `tests/test_stage3.lua` covers cycling/wrap 1→2→3, menu/label updates and SavedVariables persistence; 24 test files pass. Real-client verification pending.

## 0.16.0 - 2026-12-26

Readable text fix + Stage 3 slice.

- **Text readability fix (0.7.1):** the 0.15.0 outline was too thick for the 17px CJK glyphs and made cells mostly black (screenshot feedback). Text cells are now rendered natively at 17px (no downscale) with a bright fill (`dialogue0` 255,252,236 / `dialogue1` 210,236,255 / `spell` 255,248,225), a thin 1px black drop shadow and no thick stroke; cell height is 18px. The atlas width is now 1024 (pack stages 1+2+3 = 1024×1024 / 137 cells), so Stage 1+2+3 fits in a single ≤1024 texture; `--stages all` still needs atlas pagination.
- **Data pack 0.7.1:** default `--stages` is now `1,2,3`; Stage 3 adds `ecldata3` (35 subs / 838 instructions / 418 timeline events / 80 opcodes / 7 spellcard names), `msg3.dat` (6 entries / 43 lines), `stage3.std` (9 objects / 220 quads / 98 instances / 36 script entries, `紅色の境 ～ Scarlet Land`), `stg3enm`/`stg3bg`/`eff03`/`face06a`/`face06b`, BGM `th06_06.wav` → `stage3.ogg`, `th06_07.wav` → `boss3.ogg`; 12 merged ANM/sheets per Stage 3 (no enemies2 asset).
- **Stage 3 boss-interrupt fix:** the Stage 3 timeline fires a boss-0 interrupt at tick 5916 while the boss pre-spawn explosion script has not yet executed `BOSS_SET 0` (on the skipped/auto-advance dialogue route; source dereferences `bosses[0]` unconditionally). `Sim` now defers missing-boss interrupts in `pendingBossInterrupts`, applies them when that boss is set (recording a non-fatal warning + `boss_interrupt_deferred` event), and no longer records a fatal simulation error. With that, Stage 3 reaches its real boss (life 14,000, 2 life bars, 7 spellcards), clears on all difficulties with 0 errors, and keeps 1 deferred-interrupt warning on the fast-skip route.
- **Stage 3 oracle parity:** `tools/oracle_stage3.sh` + `tests/test_oracle_stage3_compare.lua`: seed 4660 Normal idle 600/600, move 480/480, fire 300/300, death 1289/1289 (physical-hit terminal), death-continue through tick 2165 (before oracle GameManager reinit at 2166) — all fields including items/bullets/lasers arrays and RNG match. Stage 1/2 oracle gates unchanged.
- **Stage 3 runtime checks:** `tests/test_stage3.lua` covers Normal 19,000-tick god-mode clear (deferred warning, ≥2 spellcards), Easy/Hard/Lunatic 6,000-tick 0-error runs, mock play window (menu `STAGE 3 - SCARLET LAND`, `stage3.ogg`, power 128, bullets/background, msg3 dialogue, spellcard name/portrait, stage list), and `/fptplay 3`.
- **Tests:** 24 test files pass. Real-client verification of the text fix and Stage 3 remains pending user testing.

## 0.15.0 - 2026-12-26

Multi-stage data pipeline and Stage 2 playable.

- **Data pack 0.7.0 (schema 2):** `tools/extract_stage1.py --stages 1,2` (default) or `--stages all` imports any of stages 1–7 into one pack with a `shared` section (player/bullets/bullet_fx/text/face00a-c ANMs + sheets, shared text atlas, 26 SFX files) and per-stage tables (`std`, `ecl`, `dialogue`, `spellcardNames`, enemy/bg/effect/stage-face ANMs+sheets, per-stage stage/boss BGM OGGs named from the STD songPaths). The generated `data.lua` merges shared+own assets into each `stages[n].anmFiles/sheets/anm/audio` at load time and keeps `stage1`/`stage2`/`sheets`/`audio` top-level aliases for compatibility. Shared text atlas now covers all imported stages (84 cells at 512×1024 for stages 1+2; larger stage sets use a taller atlas). Non-power-of-two source sheets (stage 4/7 `eff04.png` 413×407) are padded to the next power of two. Dialogue/spellcard text cells are brighter with a black stroke/outline for readability in the live client.
- **Stage 2 content:** 33 ECL subs / 565 instructions / 473 timeline events / 74 opcodes / 4 spellcard names (`氷符「アイシクルフォール」`…`雪符「ダイアモンドブリザード」`), 4 dialogue entries / 30 lines, STD 1 object / 4 quads / 29 instances / 34 script entries (`湖上の魔精 ～ Water Magus`), `stg2enm`/`stg2enm2`/`eff02`/`face05a` assets, BGM `th06_04.wav` → `snd/stage2.ogg` and `th06_05.wav` → `snd/boss2.ogg`. Practice-start power quirk reproduced: Stage 2 starts at 64 power (stage 3+ at 128).
- **Runtime stage selection:** `src/anm.lua` gained `Anm.Init(data, stageId)`/`Anm.InitStage(stage)`; `src/stage1_play.lua` now reads the active stage's ECL/STD/ANM/sheets/audio/dialogue/spellcard tables, updates title/HUD/menu/clear labels per stage, and adds `Play.SetStage/GetStage/ListStages`. Commands: `/fpttouhou stage [N]`, `/fpttouhou play [N]`, `/fptplay [N]`. Dialogue, spellcard banner/portrait and shot collision code is stage-agnostic (face_stage_a/b/c mapping supports stage 2's single face05a).
- **Stage 2 oracle parity:** `tools/lua_oracle_trace.lua` supports any imported `--practice-stage`; new `tools/oracle_stage2.sh` and `tests/test_oracle_stage2_compare.lua` compare Stage 2 seed 4660 Normal traces against the headless oracle: idle 600/600, move 480/480, fire 300/300, death 1165/1165 (physical-hit terminal), death-continue through tick 1909 (before the oracle enters GameManager reinit at 1910) — all fields including full items/bullets/lasers arrays and RNG match.
- **Stage 2 headless/gameplay checks:** Normal 16,000 ticks with god-mode held fire: 282 spawns, 807 patterns, 3 spellcards, 0 errors, clear-ready by tick 16000; Easy 407/709, Hard 282/778, Lunatic 282/839 (all 0 errors); 2 dialogue reads. New `tests/test_stage2.lua` also runs Stage 2 in the mock play window (menu/HUD labels, stage2.ogg BGM, 64 start power, bullets/backgrounds, msg2 dialogue, spellcard banner, `/fpttouhou stage` and `/fptplay 2`).
- **Import smoke of stages 3–7 (`--stages all`):** all data parses and imports cleanly (ECL 35–70 subs, 80–91 opcodes, 220–2238 instructions; 567 text cells; per-stage BGM/sheets/faces). A quick 12k-tick headless Normal run showed 0 errors for stages 1,2,4,5,6,7 and one recorded `boss interrupt without boss 0` error on Stage 3 at tick 5916 (to investigate with Stage 3); stage-specific background projection/visual verification for stages 3–7 is still pending. Default pack remains stages 1+2; full-game slices continue with Stage 3.
- **Tests:** 22 test files pass (`./tests/run.sh`), including both Stage 1 and Stage 2 oracle gates. Real-client verification of 0.14.0/0.15.0 remains pending user testing.

## 0.14.0 - 2026-12-26

Stage 1 dialogue/spellcard presentation and shot collision polish.

- **Data pack 0.6.0:** `tools/extract_stage1.py` now parses `msg1.dat` instruction streams directly (timing, opcodes 0–13, portrait scripts/sprites, text colour/line, waits, music/interrupts) rather than only extracting lines. It imports `text.anm` + the five Stage 1 face ANM/sheets (`face00a/b/c`, `face03a/b`, 305 sprites / 153 scripts total across 13 ANM files) and rasterises every dialogue/intro line and the three ECL spellcard names into a 512×512 RGBA text atlas (`tex/text.tga`, 48 cells) with coloured glyphs + drop shadow, using `--font` or an auto-detected CJK font (`msgothic.ttc` / Noto Sans CJK / WenQuanYi). New tables: `stage1.dialogue.scripts[0..11]`, `entryCount`, `textCells`, `font`; `stage1.spellcardNames` (id/sprite/UTF-8 name/raw Shift-JIS bytes/cell). Data pack sheets: 13 (7 sprite + 5 face + text atlas).
- **Dialogue VM (`src/stage1_play.lua`):** replays the msg VM while `sim.msgActive`: timed lines, WAIT holds, portrait scripts/sprites (face sheet mapping from the source ANM offsets), interrupts, skippable flag, `MSGDELETE` completing the script and releasing the timeline, and the source 640×480 dialogue box (x=80..368, y=384..432, height sliding in over 60 ticks). Two same-tick `textLine 0` instructions in Stage 1's msg1.dat are shown on rows 0/1 instead of overwriting. Z/Enter/Space remains the fast skip/dismiss; the textless fallback banner is still used when no msg script is available.
- **Spellcard declaration banner:** `Sim:showSpellcard` now drives the text.anm script 7 name VM (scale 3→1, fade, slide to top, interrupt slide-out on spell end), the face00a script 3 + stage face portrait VM, and a dark name bar behind the text; name lookup matches the raw Shift-JIS ECL inline string (falls back by spellcard id).
- **Player-shot collision animations:** `Combat:calcDamageToEnemy` emits presentation-only collision cues when a shot enters `collided`; the play window runs player00 script 96 (main talisman) / 97 (orb amulet) with 1/8-velocity drift for the 30/20-tick additive fade, matching `Player::CalcDamageToEnemy` script+0x20.
- **Fog colour fix:** `src/stage1_bg.lua` now unpacks ZunColor as AABBGGRR (low byte = red, matching `ZunColor.hpp` and `TextHelper`) and re-packs interpolated fog colours correctly; the cleared background uses the true Stage 1 dark-magenta fog (R=32,G=0,B=16) instead of the red/blue-swapped tint. Per-quad fog blend remains a documented WoW affine-texture approximation.
- **Tests:** expanded `test_stage1_data.lua` (msg scripts/text cells/spellcard names/13 ANM+sheets), `test_stage1_bg.lua` (ZunColor fog order), and `test_stage1_presentation.lua` (real msg script 0 lines/ports/box, spellcard name+portrait VMs, collision cues/drawing, oracle parity unchanged). Full suite: twenty test files. Real-client verification of 0.13.0/0.14.0 remains pending user testing.

## 0.13.0 - 2026-12-26

Stage 1 presentation and audio fidelity (Phase F1.5).

- **Data pack 0.5.0:** the importer now extracts `紅魔郷IN.DAT` as well, parses the TH06 binary ANM format for seven files (`player00`, `etama3`, `etama4`, `stg1enm`, `stg1enm2`, `stg1bg`, `eff01`: 271 sprites and 125 scripts with resolved jump targets), decodes the full `stage1.std` object/quad/instance layout and 21-entry camera/fog script, and converts 26 IN-archive WAV SFX files to OGG under `snd/sfx/` with the loudest source slot gain baked in. New pack tables: `stage1.anmFiles.*`, `stage1.std.objectList/instances/script`, `audio.sfx[0..31]`, `audio.sfxFiles[26]`.
- **ANM VM (`src/anm.lua`):** one `ExecuteScript` call per 60 Hz frame with immediate `SetAndExecuteScript` semantics; opcodes for sprite/random sprite, scale/scale-speed/scale-time, alpha/color/fade, flip, 3D rotation + angle velocity, position interpolation (linear/decel/accel), anchor, auto-rotate, UV scroll, additive/default blend, visibility, Stop/StopHide, Exit/ExitHide, Jump loops and interrupt labels (matching label / `-1` fallback). Fades truncate like the C code; `SetRandomSprite` uses a private deterministic LCG so gameplay RNG is never consumed.
- **STD background runtime (`src/stage1_bg.lua`):** runs the camera position keys, facing/fog interpolation and object scripts; projects every stage quad through the source 30° perspective camera (`cameraDistance = 224/tan(15°)`) with the exact `cameraDistance/(cameraDistance+z)` scale. Stage 1's unrotated axis-aligned quads therefore map to exact screen rectangles; 180° x/y-flipped tiles are handled and quads are clipped to the playfield. Fog colour is used as the clear-colour tint (per-quad fog blend remains approximated).
- **Real entity rendering (`src/stage1_play.lua`):** pooled per-layer/sheet textures with cached point/size/UV/vertex-colour/blend/rotation state; Reimu idle/move/stop ANM scripts with spawn/death scale-flash and invulnerable additive flash, focus option orbs; fairy/boss scripts from ECL `ANM_SET_MAIN`/slots with FlipX and 4-tick additive hit flash; items + off-screen indicators; player talisman/orb shots; all ten enemy bullet templates with spawn-state (2/3/4) and donut-fade (5) VMs, colour sprite offsets and auto-rotation; lasers with additive beam sprites, colour offsets, spin-up/fade width and origin glow; ReimuA bomb viewport darkening + projectile scripts 133..136 with interrupt explosions.
- **Effects:** particle scripts from `etama4.anm` (bubble explosions, glows, splashes), random-splash/splash-big/attract callbacks, ECL `SPELLCARDEFFECT` orbit visuals using the source quaternion orbit math/radius ramp/death fade, and the eff01 cloud texture tiled over the playfield with UV scroll + 60-tick fade during spellcard declarations. Playfield edges are masked so sprites do not bleed onto the header/HUD.
- **SFX:** 32 SoundIdx slots mapped through the source `g_SoundBufferIdxVol` table to 26 OGGs; `PlaySoundFile(path, "SFX")` with source per-tick dedupe/3-cue limits. New presentation-only `sim.sfx` cues (kept separate from the ECL `sim.sounds` trace log) cover shooting, graze, player death, bombs/spellcard declaration, enemy hit/death, item pickup/power-up/1UP, extends, timeout and hit flash. Enemy primary ANM sprite bounds (30×30 fairies, 32×48 bosses) now feed `Sim:InBounds` when the pack is loaded.
- **Verification:** oracle traces still match tick-by-tick (idle 600, move 480, fire 300, death 924, death-continue 2358) and Stage 1 goldens are unchanged (187 spawns / 889 patterns / spellcards 7381 & 10681). New `tests/test_anm.lua` (synthetic VM opcodes/timers/interrupts), `tests/test_stage1_bg.lua` (camera/projection/flip/fog), `tests/test_stage1_presentation.lua` (real-pack ANM/STD/SFX/laser/spellcard/orbit/enemy bounds) and expanded `test_stage1_data.lua`; full suite: twenty test files.
- **Documented presentation deviations:** affine WoW textures cannot warp a quad in perspective (axis-aligned projected rectangles + clear-colour fog tint instead), arbitrary 3D quad rotation is skipped, dialogue/spellcard text and portraits remain simplified HUD/banners, player-shot hit animations use particle scripts only, and shared-file SFX slots use the loudest slot's baked gain (WoW has no per-sound volume). Real-client verification of 0.7.0–0.13.0 remains pending user testing.

## 0.12.0 - 2026-12-26

ECL virtual machine numeric/register fidelity (Phase F1.4).

- Cross-type variable semantics now match `EnemyEclInstr::GetVar` / `GetVarFloat` / `SetVar`: integer reads of float variables return raw f32 bits, float reads of int variables reinterpret bits, `SetVar` copies raw bits into the destination storage type, and float operands use the `float(varId)` truncation encoding. Added pure-Lua IEEE-754 single-precision `f32Bits`/`ToF32` helpers.
- `SET_INT`/`SET_FLOAT` are raw 32-bit copies; `SET_VAR_SELF_X/Y/Z` write position float bits (int destinations get bits); `SET_INT_RAND`/`SET_INT_RAND_MIN`/`SET_FLOAT_RAND`/`SET_FLOAT_RAND_MIN` write raw int/f32 bits; `MATH_INC`/`MATH_DEC` and `LOOP` operate on the raw i32 storage (bit increments on float variables).
- Math operations follow destination type (not opcode), with raw-bit int operands and float operands via `GetVarFloat`; int results wrap 32-bit, division/mod truncate toward zero, float results are quantized to single precision, and float modulo uses `fmod`.
- Fixed `MATH_LINE_ANGLE` (`MathAtan2`) operand order to source `atan2(arg4 - arg2, arg3 - arg1)`; `MATH_REDUCE_ANGLE` (`MATHNORMANGLE`) reads the destination storage as float and uses the source 18-iteration `AddNormalizeAngle` bound.
- `CALL`, callbacks and interrupts now preserve registers (`CallEclSub` only changes subId/time/pc; var0/float0 come from call args; saved frames restore on RET). Pending interrupts skip the current instruction and save after it, matching `HANDLE_INTERRUPT`; stack depth handling preserved for overflow/dummy slots.
- Added `tests/test_ecl_numeric.lua` covering f32 bit conversion, raw cross-type reads/writes, destination-typed math, overflow/truncating div/mod, normangle, atan2 order, raw LOOP, CALL register inheritance and interrupt/context-switch semantics. Full suite: seventeen test files.
- Oracle parity retained unchanged: idle/move/fire/death/death-continue through tick 2358 still match tick-by-tick including full arrays.
- Debug-oracle note: built a survivor-patched headless oracle under `/tmp/fptouhou/th06-debug` (Die() no-op, extra player-bullet trace field) to try validating boss spellcards/lasers. Long survivor traces diverge on float32 boundary tangencies (e.g., tick 588 stationary: enemy `hasBeenInBounds` touched at exactly y=-16 while Lua double round-trip crosses the strict inequality), so bit-exact long-trace parity needs float32 emulation; not shipped. Fixing that exposed the missing `hasBeenInBounds && !isInvisible` gate in the damage pass, now fixed.

Not yet included: ANM/STD presentation and drawing of bullets/lasers/particles, sound effects, some enemy effect-array/sprite-bound details, and later stages/menus.

## 0.11.0 - 2026-12-26

Spellcard, contact, callback and progression fidelity (F1.3 remainder).

- Spellcard info model (`Sim.spellcardInfo`): start sets isActive=1/capturing/idx/captureScore from the 64-entry `g_SpellcardScore` table; `spellcardSecondsRemaining` updates each boss tick as `(timerCallbackThreshold - bossTimer)/60`; timer callbacks clear capturing, increment isActive (timed-out spells become 2), call RemoveAllBullets(false) unless the EX timeout-spell flag is set, and kill all non-boss enemies (calling non-interactable death callbacks); life callbacks also kill all non-boss enemies.
- Spellcard damage scaling in the enemy damage pass: cap 70 → score `(damage/5)*10` (pre-scaling) → during an active spellcard non-bomb damage >7 is divided by 7 (min 1), bomb-region damage with `usedBomb` is divided by 3, and bomb damage when the bomb was used before the spell is 0. Player shot damage during a bomb is already divided by 3 in `calcDamageToEnemy` (source order). `usedBomb`/capturing updates on bomb activation and player death mirror the source.
- Capture bonus on `SPELLCARD_END`: when isActive == 1, bullets despawn with point-bullet item drops (already wired) and, if still capturing, score `captureScore + captureScore*secondsRemaining/10` is awarded and counted; timed-out spells (isActive 2) get no bonus/despawn.
- Enemy body contact: `calcKillBoxCollision` with the 1.5×-shrunk enemy hitbox kills an alive player on contact (unless a bomb region covers the enemy, which returns 2), subtracts 10 life from non-boss interactable enemies, respects hasBeenInBounds/hasContactHitbox/invisible flags and god-mode test handling.
- ECL `DROPITEMS`/`DROPITEMID`: real item spawns with ±72 random offsets (2 float draws = 4 RNG calls per item), power big for the first item while power < 128 else small/point items; `DROPITEMID` spawns the requested item at the enemy position.
- GameManager score smoothing and extend lives: `guiScore` increment rules (cap 78910, min 10, multiple of 10, nextScoreIncrement), 10M/20M/40M/60M/1.9B extend thresholds with livesEarned/lives cap, subrank +200 on extend, Extra difficulty disabled-extend index, last-life death sets livesEarned=-1. GameManager runs before Player in the step order.
- Boss goldens updated for the faithful scaling/capture: aim-bot first bar tick 1629, revived bar emptied tick 3381 (max HP 7,500, captured spellcard bonus 380,000, score 1,024,900). Smoke run: clear-ready tick 11,297, 3,562 shots, 116 kills, peak 421 bullets, 1,656 grazes, 12 lasers, score 1,584,780.
- Oracle parity retained: idle/move/fire/death/death-continue (through tick 2358) all still match tick-by-tick; no-damage simulation unchanged at 889 patterns.
- Tests: new `test_stage1_f13.lua` for spellcard scaling/capture/timeouts, life/timer callback kill-all, contact, ECL drops and extend lives. Full suite: sixteen test files.

Not yet included: ANM/STD presentation and drawing of bullets/lasers/particles, sound effects, some enemy-manager callback/effect-array/sprite-bounds details, and later stages/menus.

## 0.10.0 - 2026-12-26

Bullet, item and laser fidelity with full reference-oracle parity (Phase F1.2 + most of F1.3).

- Bullet templates from `BulletManager::AddedCallback`: 10 sprite types with exact sprite dimensions and `grazeSize` (pellet 8×8/4, ring ball 16×16/6, rice 14×16/4, ball 16×16/6, kunai 14×16/5, shard 14×16/4, big ball 32×32/16, fireball 30×30/11, dagger 32×32/9, bubble 64×64/32); graze/collision and field bounds now use them.
- Bullet spawn-effect states 2/3/4 (EX flags 2/4/8) with source ANM durations (10/16/32 for pellet/small, 32 for big, 24 for bubble), velocity/2, /2.5, /3 movement and the state-1 fallthrough on the transition tick; state 5 is the 11-tick donut fade (15 for bubble) used by hits, cancels and clears.
- All bullet EX flags: speed-up (1: +5 decaying over 16 ticks), acceleration (0x10), speed/angle drift (0x20), direction change 0x40 / angle set 0x100 / angle to player 0x80, edge bounces 0x400 (TBLR) and 0x800 (TLR), with timer/interval/max-times handling and the 256-tick off-screen leniency. Spawn formula/timing now matches the oracle exactly.
- Particle RNG parity: lightweight EffectManager stream model (particle script 9..16 `SetRandomSprite` at spawn, RandomSplash/SplashBig 4 calls and Attract 2 calls on first update, ordered before/after bullet/enemy updates) so gameplay RNG stays aligned with the source.
- `ItemManager` port: 513-slot pool, exact item type enum (0 power small, 1 point, 2 power big, 3 bomb, 4 full power, 5 life, 6 point bullet), falling/magnet/state-2 player-death animation with random targets (2 float draws), pickup box (player ±12, item ±8), source point-item scoring (100000 top / 60000−100·(y−128) Normal, plus Hard/Lunatic/Extra tables), power-item overflow score table, power/bomb/life/full-power effects, power-128 bullet-to-point conversion, expiry below y=464, and enemy death drops from the 32-entry random table with the stage-init RNG counters (mod 3/mod 8) reproduced in `Sim.New`.
- Rank/subrank model: difficulties start at rank 16 with their min/max bounds; graze +6, bomb −200, death −1600, item gains/losses (rank clamping included). Fixed `Sim.New` default rank (was 0, now 16) — this corrected enemy shoot intervals (Normal pattern count 907 → 889).
- Lasers: 64-slot manager, aimed/unaimed creation, moving endOffset/startOffset clamp, state 0 spin-up (startTime/grazeDelay, growing hitbox unless flag 1), state 1 active (duration, graze every `timer % 12 == 0`), state 2 fade (endTime, width shrink unless flag 1, grazeInterval window), `Player::CalcLaserHitbox` rotated hitbox + 48 px graze expansion, ECL cancel/state effects, and RemoveAllBullets/DespawnBullets item drops along the beam. Laser hazards are active in the play window logic (drawing is still simplified).
- Graze/cancel/hit flow now spawns point-bullet items on bomb cancel-region collisions, keeps hit/cancelled bullets in the state-5 fade, and removes normal bullets only via template-sized field bounds.
- Oracle comparison extended to full `items`/`bullets`/`lasers` arrays. All reference traces now match: idle 600/600, move 480/480, fire 300/300, death 924/924, and death-continue 2,358/2,358 ticks (stops before the oracle's retry-menu freeze after the third death; the Lua trace keeps stepping). Known divergences are gone.
- Final-boss aim-bot golden updated: first bar tick 938, revived bar emptied tick 2088 (score 418,780). Smoke run: 16,000 ticks, clear-ready 9,598, 3,253 shots, 116 kills, 219/207 items, 423 grazes, peak 125 bullets, 18 lasers (max 6), score 1,388,500.
- Tests: new `test_stage1_bullets.lua` (templates, spawn states, EX flags, bounds, particle RNG, items, lasers) and updated sim/combat goldens. Full suite: fifteen test files.

Not yet included: spellcard damage scaling (÷7 etc.) and capture bonus, enemy body contact damage, some enemy-manager callback/effect-array details, laser/particle drawing, real ANM/STD presentation and sound effects.

## 0.9.0 - 2026-12-26

Faithful ReimuA player/bomb/death layer and a deterministic reference oracle (Phase F1.0/F1.1).

- Reference oracle: built and pinned `N0zoM1z0/th06-headless` @ `008cda4f4a2a93202e8f115f4bf10e3f8cb8dd10` under `/tmp/fptouhou` with the user's own Japanese 1.02h data (`tools/oracle_setup.sh`). `tools/oracle_stage1.sh` generates idle/move/fire/death/death-continue traces into `local/generated/oracle/`, `tools/lua_oracle_trace.lua` emits the same JSONL shape from the Lua port (reproducing the oracle's 2050-step startup RNG convention), and `tools/oracle_compare.py` compares tick-by-tick with float tolerance and documented known divergences. New `tests/test_oracle_compare.lua` (skips when oracle traces are absent). Idle matches the oracle exactly for 600 ticks; move/fire match player state/position/input/lives/bombs/score/power (RNG diverges only when oracle enemy-death particles call the gameplay RNG).
- ReimuA shots: full nine-level shot tables from `BulletData.cpp` (thresholds 8/16/32/48/64/80/96/127, 55 entries), exact 30-tick `shotTimer` with `fireRate`/`delay` modulo (burst continues to timer 30 after release), player/option spawn offsets, 12×12 bullet boxes, 14×14 sprite bounds, homing-amulet steering toward `homingPosition` (lowest interactable enemy) for lifetime < 40, and the damage cap of 70 per enemy per tick.
- Player state machine: initial `SPAWNING` 120 → `INVULNERABLE` 240 → `ALIVE`; start position corrected to (192, 384); hit → `DEAD` with no immediate life loss/bullet clear; 6-tick `respawnTimer` deathbomb window; at respawnTimer expiry drop 1 big + 5 small power items and −16 power (last life: 5 full-power items and power 0); 30 ticks after death `SPAWNING` (life−1, bombs reset, position reset), 30 ticks spawning, 240 ticks invulnerable; 90-tick `bulletGracePeriod` clearing enemy bullets.
- Option state machine: hidden below power 8; unfocused offsets x ±24; 8-tick focusing/unfocusing transitions; focused offsets x ±8, y −32; option bullets spawn from the two option positions.
- ReimuA bomb: rising-edge activation (blocked during dialogue or when `respawnTimer` is 0), 300-tick duration, forced invulnerability, 256 px cancel region at the player, 7 homing projectiles (indices 1..7 at timers 80/96/112/128/144/160/176), 48 px / 8-damage regions, 256 px / 200-damage burst regions at 100 damage dealt or timer ≥ 270; player shot damage is divided by 3 (min 1) while bombing.
- Graze/collision now follow `Player::CheckGraze`/`CheckCollision`/`ScoreGraze`: cancel regions first, 20 px graze margin, graze only counted outside bombs (score 500 still added), invulnerable players still graze and despawn touching bullets without dying.
- Tests: rewritten combat self-test (expected string now `Combat core test passed: fan/circle formulas OK, cap 640, hit test OK, ReimuA tables OK, bomb/death OK, power-128 volley 4 shots`), updated combat/play tests for the faithful death timeline and bomb regions, real final-boss aim-bot goldens updated to first bar tick 938 / second bar tick 2073, smoke run 4,872 main shots / 134 kills / score 565,630. Full suite: fourteen test files.
- Not yet included: bullet templates/`grazeSize` and EX flags, lasers, contact damage, exact items/spellcard damage scaling, particle RNG parity, ANM/STD presentation and sound effects.

## 0.8.0 - 2026-12-26

Taxi-flight lifecycle integration.

- New `src/flight.lua`: `UnitOnTaxi("player")` polling every 0.2 s with a two-sample start debounce (~0.4 s), immediate end on landing or `PLAYER_CONTROL_GAINED`, and a debug taxi override.
- Takeoff auto-opens the Stage 1 card when `autoopen` is on (default). If the play window is already open it is left untouched.
- Landing pauses a playing run, releases the keyboard and stops music; `autoclose on` (default) closes the window and discards the run, `autoclose off` leaves the paused card and in-memory run open. No mid-stage save yet.
- `PLAYER_REGEN_DISABLED` (combat), `PLAYER_ENTERING_WORLD` (loading), and `PLAYER_DEAD` pause a playing run and release the keyboard. `PLAYER_LOGOUT` closes the window and releases everything.
- Settings `autoOpen` / `autoClose` persist in `FlightpathTouhouDB.play`.
- Commands: `/fpttouhou autoopen on|off|status`, `/fpttouhou autoclose on|off|status`, `/fpttouhou debug taxi on|off|auto`.
- Tests: new `test_flight.lua` covering auto-open/auto-close, landing with autoClose off, autoOpen off, combat/loading/death pauses, logout cleanup, debug taxi commands, status/usage output and SavedVariables serialization. Full suite: thirteen test files.

Not yet included: mid-stage save/resume, sound effects, full ReimuA power tables, extended bullet flags, lasers/contact damage and full visual/ANM fidelity.

## 0.7.0 - 2026-12-26

Final-boss kill fix, ReimuA homing options and Stage 1 music.

- Fixed final boss progression to follow the original four death modes. Mode 2 (DropItemsOnly) keeps the boss interactable/present and runs its callback (Sub16), which restores 7,500 HP and switches to mode 3 with Sub17; mode 3 disables damage/interaction, clears the boss bar, awards score and runs the terminal animation; mode 1 (midboss) and mode 0 behave as their source cases. Removed the sticky handled flag and same-tick multi-bullet race that blocked the revival kill.
- Stage clear now uses `Combat:StageClearReady()` (timeline exhausted, no boss present, only terminal-death enemies left) instead of waiting for the 3,000-tick death animation to despawn. With an aim-bot test, the real Sub10 final boss is first depleted at tick 868 (Sub16), revives to 7,500 HP, and is terminally killed at tick 1918 (Sub17), making the stage clear-ready immediately with zero errors.
- ReimuA homing option amulets: one pair (offsets ±22) fires every 30 held ticks for 14 damage, speed 10, 0.12 rad/tick turn rate and 360-tick life; a second pair (±40) unlocks at 64 power. Straight talismans remain 48 damage every 5 ticks. This fixes low boss DPS and off-axis aiming.
- Music: importer now extracts `bgm/th06_02.wav` and `bgm/th06_03.wav` and converts them to `snd/stage1.ogg` / `snd/boss1.ogg` with ffmpeg; data pack 0.4.0 carries `audio.stage`/`audio.boss`. The play window loops the stage theme through `PlayMusic`, switches to the boss theme while a boss is present, switches back, and stops on pause/game over/clear/close; resume restarts the current theme.
- Tests: homing option kill test, synthetic two-bar boss revival test, real final-boss Sub10→Sub11→Sub16→Sub17 kill test, updated combat smoke run, OGG/data-pack validation, PlayMusic stage/boss/pause/close assertions. Full suite: twelve test files.

Not yet included: flight-card integration (auto-open/pause/landing), saved progress, sound effects, full ReimuA power tables, extended bullet flags, lasers/contact damage and full visual/ANM fidelity.

## 0.6.0 - 2026-12-26

First playable Stage 1 window (simplified presentation).

- New `src/stage1_play.lua`:
  - Playable window opened from the data-check window's **Play Stage 1** button, `/fpttouhou play`, or `/fptplay`.
  - 640×480 view with 384×448 playfield at (32,16), right-hand HUD (score, lives, bombs, power, graze, items, boss health bar), dialogue banner and card overlays.
  - Pooled texture renderer: player sprite with invulnerability blink and hitbox dot, four-frame fairies and bosses, tinted orb enemy bullets, ReimuA shots and item drops. Background uses the addon's procedural night-lake gradient.
  - Fixed 60 Hz accumulator (up to four steps/frame), keyboard capture with propagation disabled while playing and released on pause/close, arrows/WASD, Z shoot, X bomb, Shift focus, Esc/P pause, Z/Enter/Space dialogue dismiss.
  - Menu card, pause/resume, restart, game over/Try Again, Stage 1 Clear/Play Again, footer Pause/Restart/Close, automatic pause after frame gaps over 0.5 s, pcall-protected runtime errors with pause card.
- Presentation is simplified: procedural background instead of STD 3D background, one tinted orb for all enemy bullets, fixed atlas sprites instead of full ANM scripts, no lasers/particles/audio drawn or played.
- Mock client keyboard support and test helpers.
- Tests: new `test_stage1_play.lua` covering menu start, capture flags, 60 Hz stepping, movement/focus/shooting/bomb via keyboard, pause freeze and resume, long-gap auto-pause, restart, real wave spawning while playing, dialogue freeze/dismiss, game over/Try Again, stage clear/Play Again, close, `/fptplay` and `/fpttouhou play`. Full suite: twelve test files.

Not yet included: flight-card integration (auto-open/pause/landing), saved progress, audio, full combat/animation/background fidelity.

## 0.5.0 - 2026-12-26

Headless Stage 1 combat core.

- New `src/stage1_combat.lua` attached to `StageSim`:
  - 640-slot round-robin enemy bullet pool; base spawn formulas for aimed/non-aimed fans, aimed/circle, offset circles, random angle/speed/random; movement, off-screen removal, cancel-all, hit and graze checks.
  - Player movement (4 px/tick, 2 focused, normalized diagonals), field clamp, 3 lives/3 bombs by default, rising-edge bomb (clears bullets, 180 ticks invulnerability), hit/respawn/invulnerability/game over.
  - ReimuA talisman every 5 held ticks (speed 12, 48 damage); player bullets vs damageable/in-bounds enemies; score from hits.
  - Enemy death handling: score, item drop, boss flag clearing, death-callback context switch or despawn; bosses can now be defeated by damage and run their ECL death scripts.
  - Item drops/collection with power/point/bomb/life/star/full-power effects; graze (+500) and score.
- `/fpttouhou combattest` (`/fpttouhou combat`) and a **Run combat test** button: verifies fan/circle formulas, 640 cap, direct hit, ReimuA shots killing a target, drops and score in-client.
- Tests: new `test_stage1_combat.lua` covering every base spawn formula, cap, hit/invulnerability, graze-once, off-screen cleanup, movement/focus/clamping, diagonal normalisation, shot cadence, bomb edge handling, game over, damage/death/drop/collection, power/full-power items, boss death-callback ECL, and a 16,000-tick full Stage 1 combat smoke run (god mode + held fire): zero runtime errors, peak 269 active bullets, 192 spawns, both spellcards, 114 enemies killed, score 620,260. Full suite: eleven test files.
- Not yet implemented: extended bullet flags, player options/homing and power shot levels, laser hazards, enemy contact damage, deathbomb, boss bonus/capture rules, random-item table, rendering, audio playback, real-time input/game loop and flight integration.

## 0.4.0 - 2026-12-26

Headless Stage 1 timeline + enemy-manager simulation.

- New `src/stage1_sim.lua`: 60 Hz simulation of Stage 1's timeline and enemy manager using the imported ECL and the Lua VM. Includes timeline enemy/dummy/mirror/random spawns, boss gating, dialogue read/wait with optional auto-advance, boss interrupt/wait and player power; template enemy setup, immediate initial VM tick, mirrored movement, axis-speed integration, bounds, phase timers, life/timer callbacks, delete/despawn and boss registration/cleanup; hooks for bullet patterns (recorded), lasers, spellcards, sounds, ANMs, particles, orbit effects and drops.
- Original RNG ported exactly (16-bit `GetRandomU16`, U32 assembly, range/float helpers) plus `GameManager::RankLerpInt/Float`.
- VM fix: call-stack overflow now mirrors the original dummy-slot behaviour (writes slot at depth 7, keeps depth at 7, `RET` pops to depth 6). Stage 1's final-boss pattern recursion relies on this and previously failed with "call stack overflow"; the full timeline now runs with zero VM/runtime errors on all four main difficulties.
- Full Normal run (seed 0x1234, 16–20k ticks): 187 enemies spawned and despawned, 224 timeline wave entries with 37 skipped while a boss is present, 907 bullet patterns recorded, 2 Cirno spellcards at ticks 7381 and 10681, final boss leaves via timer at tick 15241, 2 dialogue scripts, 0 errors. Easy/Hard/Lunatic verified as well.
- Self-test: `StageSim.SelfTest`, `/fpttouhou simtest` (`/fpttouhou sim`) and a **Run Stage 1 sim** button in the import-check window. Prints the 16,000-tick Normal result in-client.
- Tests: new `test_stage1_sim.lua` covering exact RNG values, rank interpolation, first timeline waves, the full Normal run and landmark ticks, dialogue blocking, all four difficulties, alternate seed and the packaged self-test. Full suite: ten test files.

Not yet included: player movement/shots, enemy-bullet movement and collision, damage/death drops, items, bombs, scoring, stage rendering, audio playback, flight session integration.

## 0.3.0 - 2026-12-26

Lua ECL virtual machine (headless; gameplay still under construction).

- New `src/ecl.lua`: Lua 5.1 implementation of the Touhou 6 ECL VM. Covers context/register storage, seven-entry call stack, jumps, loops, compare and conditional jump/call, integer/float arithmetic, random ranges, self-position reads, movement and interpolation modes, bounds, all nine bullet pattern opcodes, shooting timers, bullet effects/cancel/sound, laser create/aim/index/rotate/offset/test/cancel/clear, spellcard start/end hooks, enemy create/kill, ANM/death-effect/pose/boss/orbit/hitbox/flag hooks, interrupts, callbacks, sound/effect/item hooks, EX instruction hooks, time add, bullet rank influence, difficulty rank masks and `float(varId)` operand encoding.
- ECL self-test (`Ecl.SelfTest`, `/fpttouhou selftest`, and a **Run ECL self-test** button in the import-check window): runs real Stage 1 Sub0 on Lunatic for 144 ticks and real Sub4 through CALL/RET on Normal, checking bullet properties, call arguments, rank masks, effects, sound and call-stack balance inside the client runtime.
- Stage 1 data pack schema update: ECL instructions now carry their file byte offset and size so CALL/RET and jump/loop targets resolve against the imported bytecode. Pack version 0.3.0; importer regenerates it.
- Fixed float-variable operand decoding: TH06 encodes float operands as `float(varId)`; the VM now truncates the float back to the variable id (as EclGetVarFloat does) and also accepts raw integer var ids.
- Added a self-test button beside Close in the Stage 1 window; the summary line reports pass/fail and the full detail goes to chat.
- Tests: new `test_ecl_vm.lua` with real-bytecode Sub0 (Normal skip block + Lunatic full 10000-tick lifetime), Sub4 CALL/RET across difficulties, synthetic arithmetic/compare/conditional-call/movement checks, and self-test. Full suite: nine test files.

Not yet included: timeline runner (224 enemy waves), 60 Hz entity simulation, player/bullets/items, stage renderer, audio, flight card integration.

## 0.2.0 - 2026-12-26

Stage 1 data pipeline and import check (gameplay still under construction).

- `tools/extract_stage1.py`: locally imports Stage 1 from the user's clean Japanese 1.02h copy. Verifies the executable hash, extracts `紅魔郷CM.DAT`/`紅魔郷ST.DAT` with thtk tools, decodes `ecldata1.ecl` (subroutines, instructions, rank masks, raw argument words, timeline), parses `stage1.std`, decodes `msg1.dat` dialogue to UTF-8, reads ANM sprite manifests, and converts seven colour sheets plus their separate alpha-mask sheets into 32-bit RGBA TGA.
- Generated private load-on-demand addon `FlightpathTouhou_Data`: `data.lua` with Stage 1 ECL/timeline/dialogue/metadata, seven RGBA TGA sheets and a checksum manifest. Not part of the release zip; private use only.
- New `src/stage1.lua`: on-demand data-pack loader and `/fpttouhou` (`/fptt`) import-check window. It shows imported counts (24 subs, 644 instructions, 231 timeline entries, 224 enemy waves, 4 dialogue entries/43 lines, 7 sheets), source verification and a gallery of the extracted sheets.
- On login the import-check window opens when the local pack is present; otherwise the benchmark opens as before. `/fptbench` remains available alongside it.
- Fixed: the benchmark window now starts explicitly hidden when first constructed, so the first `/fptbench` toggle always opens it.
- Importer output for Stage 1: 64 distinct ECL opcodes, 24 subs, 644 instructions, 231 timeline events, 2 dialogue cues, 3 dialogue waits, 13 background objects / 343 faces.
- Tests: Stage 1 data-pack validation and import-check window tests (skipped when the local private pack has not been generated), plus a missing-pack fallback check. Full suite: eight test files.
- Added `docs/benchmark-results.md` recording the 0.1.0/0.1.1 real-client runs and the Stage 1 performance decision (host-limited ~43 fps; 60 Hz simulation, host-paced rendering).

Not yet included: ECL virtual machine execution, 60 Hz simulation, player/bullets/enemies/items runtime, stage renderer, audio, flight card integration.

## 0.1.1 - 2026-12-25

Fixes and additions after the first real-client run.

- Added hidden-view `bare-0` and loaded `base-0` baseline scenarios, plus a repeat `base-0-end` to expose drift. Every loaded scenario now reports p50 and FPS change relative to `base-0`.
- Full suite is now eight scenarios (about 45 s): `bare-0`, `base-0`, `add-100`, `add-250`, `add-400`, `add-640`, `alpha-640`, `base-0-end`. Quick is five scenarios (about 15 s).
- Fixed alpha blending: WoW Forever accepts `"BLEND"` for normal alpha and rejects `"ALPHA"`. The alpha scenario now requests `BLEND`, verifies it with `GetBlendMode` when present, and flags rejected modes as `(blend rejected - INVALID)` so a failed blend can never masquerade as an earlier mode. `alpha` is still accepted as a command alias.
- The zero-sprite baselines and custom `count 0` scenarios keep the background and live HUD updating, so the loaded baseline covers the fixed window overhead.
- Report and export now print `maxFPSForeground` alongside `maxFPS` and `vsync`.
- The benchmark view is restored after stopping or aborting during `bare-0`.
- Offline tests added for the full eight-scenario suite, baselines, visibility, BLEND rejection and validation.

## 0.1.0 - 2026-12-25

First release: real-client rendering benchmark.

- Standalone addon `FlightpathTouhou` for WoW Forever 1.60 (Interface 16001), saved variables `FlightpathTouhouDB`.
- Benchmark window auto-opens after login: pooled 640-texture sprite layer, six moving background quads, HUD bars and live text.
- Full suite: additive 100/250/400/640 sprites plus alpha 640; quick suite; custom single scenarios; manual stop that keeps completed scenarios.
- Measurements: FPS, p50/p95/p99/max frame intervals, slow-frame counts over 20 ms and 33.4 ms, per-frame CPU time via `debugprofilestop`, atlas-coordinate churn and blend-mode support flag.
- Reports print to chat, save to `FlightpathTouhouDB.bench.last` with a five-entry history, and export as `FPTBENCH|...` lines via `/fptbench export`.
- Runs abort cleanly and keep completed scenarios on frame gaps over 0.5 s, combat, loading screens, logout or window close.
- Procedural TGA textures generated by `tools/make_bench_assets.py`; no Touhou game assets are included.
- Offline mock-WoW test suite covering boot/layout, metrics, suites, interrupts, commands and SavedVariables serialization.
- Verified target reference copy: Japanese 1.02h `東方紅魔郷.exe` SHA-256 `9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245` in `~/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip`.

Not yet included: the game engine, importer, Touhou assets, audio, menus or Stage 1. Those follow after the real-client benchmark results are reviewed.
