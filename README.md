# Flightpath Touhou

Play **Touhou 6: the Embodiment of Scarlet Devil** on a taxi flight, as a Lua reimplementation for **WoW Forever 1.60** (Interface 16001).

> **Current status: 0.36.0 — F4 real-client performance tuning: deterministic render perf counters (`/fpttouhou perf [reset]`, per-frame `lastRenderStats` deltas), pooled background cell tables, adaptive/capped STD background subdivision (edge-taper tolerance 3 px, 256-cell per-frame budget, never more cells than the old grid), allocation-free cached bullet/item sprite drawing, guarded pooled-texture API updates, cached HUD/footer string formatting, larger pool prewarm (256 bg/bullet, 32/64 bullet_fx); no data-pack or simulation change. Previous 0.35.0 — F4 enemy tails presentation: Remilia/Flandre bat-wing trail particles now carry source-exact velocity/acceleration (`ExInsBatWingEffect` f32 `GetRandomF32InRange(40)` velocity, `Effect_Move` integration in the renderer), render deep-blue additive kind-19 sparks that fan out and expire after 120 ticks, reset orbit effects when invisible, and `ExInsBatTransformation` switches the primary ANM to `ANM_SCRIPT_ENEMY_END` (enemies2 script 165) on a bomb then restores script 160 + pose 161 after 60 ticks; no data-pack change. Previous 0.34.0 — submenu overlay fix (real-client bug report): opening Settings, Replays, Music or Ending now hides every main-menu card widget and draws the submenu on its own opaque, content-sized panel raised above the card; Back/Close/footer toggles restore the previous main card exactly (stage menu, pause card or clear card with View Ending). Previous 0.33.0 — STD background camera facing/pitch/yaw projection, 3D-rotated quads + billboards and per-quad depth fog tint for Stages 1–7 (source `SetupCamera` look-at basis, adaptive affine strips/cells, in-plane 90° swapped UVs, near-plane clipping, multiplicative fog tint). Previous 0.32.0 — menu card cleanup and English stage display titles (real-client bug fixes): the stage menu card now sits on an opaque panel above hidden playfield HUD/help text, uses a fixed non-overlapping description/help box above the Start/Close/selector rows, fits/ellipsizes long stage labels between Prev/Next, and displays consistent English titles for all stages (Stages 5/6 use the thcrap `lang_en/th06/stages.js` strings "An Elegant Servant for the Scarlet Moon" and "Rain of Blood over Elysium"; raw `std.stageName` stays in the data pack). Previous 0.31.0: F4 polish player bomb-name declaration banner (text.anm script 6 bomb-name cell on `text3.tga` + face script 1 portrait/sprite matching `Gui::ShowBombNamePortrait`/`EndPlayerSpellcard` for all four shot types; data pack 0.8.2 adds four shared `bombNames` cells extracted from the user's verified 1.02h executable). Previous 0.30.0: music room (14 stage/boss tracks derived from the imported stage song metadata, footer Music panel with selection/playback, persisted `FlightpathTouhouDB.play.musicRoom`, `/fpttouhou musicroom`), endings (original approximate Stage 6 and Extra ending cards unlocked by those clears, footer/clear-card panels, `/fpttouhou ending`) and title/extra-start menu styling, built on deterministic plain-data replays (input-run recording per tick + dialogue advances + seed/selection/restore snapshot under `FlightpathTouhouDB.play.replays`, validation/sanitization, auto-recording on clear/game over/close, exact playback through the play window, footer Replays panel, `/fpttouhou replay [list|play [N]|info [N]|stop|clear]`), plain-data score files (top-10 high scores per shot type × difficulty with source 1,000,000–100,000 placeholder slots, per-stage practice best table `pscr`, menu/HUD/result-card display, `/fpttouhou scores|name`), practice mode for Stages 1–6 (no run-save writes; practice clears never unlock Extra; dedicated menu button/command/flight handling), an Extra unlock flag for Stage 7 (locked by default, unlocked by clearing Stage 6 on Normal/Hard/Lunatic without continues or `/fpttouhou extra unlock`; Stage 7 still always forces Extra difficulty), stage-start run save/restore (`Resume Run` card, plain-data versioned save with validation/migration, periodic/pause/landing/close snapshots, Stage 2/3/7 quirks) and a persisted Settings panel (music/SFX toggles, auto-open/auto-close, keyboard remapping with boot validation and HUD hints), all four shot types (ReimuA/ReimuB/MarisaA/MarisaB) with source-exact shot tables, needles, accelerating missiles, orb lasers and bombs, character/shot/difficulty selectors (persisted in SavedVariables); Stages 1–7 playable (Extra included); all EX instructions 0–16 implemented; the default play window auto-scales to fill 96% of the available WoW screen/UIParent; login opens the level-select menu; 3-page paginated text atlas; full Extra oracle parity. Data pack 0.8.2 adds shared bomb names (`shared.bombNames`, four text cells on page 3) on top of 0.8.1's Marisa shared player/face ANM+sheets (`player_marisa`, `face_chara_m_a/b/c`).** Gameplay for Stage 1 Normal is reference-backed: faithful ReimuA/B and MarisaA/B shots/options/bombs/death, bullet templates/spawn states/all EX flags, particle RNG, ItemManager, lasers, spellcard damage scaling/capture/timeouts, contact, callbacks, drops, extend lives, and ECL register/numeric parity. 0.24.0 fixed real-client sprite loading (stage sheet prewarm + pool rebinding across stage switches), enemy/boss ANM file + pose/auto-rotate accuracy, bullet EX spriteOffset drawing, and the game-tick visual clock (player animation/tracking during boss waits). The deterministic headless-th06 oracle matches tick-by-tick on Stages 1–7 gate traces (Stage 1 through tick 2358, Stage 2 1909, Stage 3 2165, Stage 4 death 834/death-continue 1559, Stage 5 death 630/death-continue 1668, Stage 6 death 803/death-continue 1851, Stage 7 Extra death 573/death-continue through 1207) including full items/bullets/lasers arrays and RNG; all four shot types also match 2000-tick Stage 1 Normal god-mode held-fire traces; a full Stage 7 Extra timed god-mode run matches through STAGEEND tick 62460 (13 spellcards, score 144,238,770); a 17,000-tick Stage 2 Normal god-mode `--auto-shoot` trace matches with EX id 0/1. Data pack 0.8.2 defaults to stages 1–7 (571 text cells across `text.tga` 1024×1024 + `text2.tga` 1024×1024 + `text3.tga` 1024×512; per-stage ANM/sheets/faces/BGM as `stageN_<sheet>.tga`, `stageN.ogg`/`bossN.ogg`). Stage 7 extra (0.21.0): Extra data (70 subs / 2238 instructions / 13 spellcards / 167 lines), EX ids 13/14/15/16, forced Extra difficulty/rank, face12c/eff07 msg 0/10 reloads, page-3 text rendering and the eff07 spellcard cloud. 0.22.0 makes the play window large out of the box: the 640×480 logical view / 656×576 frame is scaled to fit 96% of UIParent (height-limited, preserving aspect) and refreshes on UI/screen-size changes. 0.23.0 closed the Stage 1/2 EX 0/1/2 gap with source-exact f32/RNG behavior. Still approximate or missing: affine STD background strips/cells and multiplicative fog tint (bright fog cannot add colour), full mid-stage checkpoint saves (stage-start resume only), and optional bright-fog additive blending if desired.

## Install

1. Close the game.
2. Copy the `FlightpathTouhou` folder into `World of Warcraft/_forever_/Interface/AddOns/`.
   - Or unzip `dist/FlightpathTouhou-0.36.0.zip` there.
3. Start the game and enable **Flightpath Touhou** in the AddOns list.
4. Log in. If the local data pack is installed, the playable stage-select menu opens (use `< Prev` / `Next >` or `/fpttouhou stage N`); otherwise the rendering benchmark opens as before. Use `/fpttouhou` for the data import check and `/fptbench` for the benchmark.

The standalone windows do not require being on a flight.

## Taxi flights (0.8.0)

The play window is now flight-aware. Detection uses `UnitOnTaxi("player")`, polled every 0.2 seconds; a flight starts after two consecutive positive samples (about 0.4 s) and ends on the first negative sample or immediately on `PLAYER_CONTROL_GAINED`.

- **Takeoff:** with `autoopen on` (default) the Stage 1 card opens in its menu. If the play window is already open, it is left alone. Starting a run captures the keyboard and starts the stage theme as usual.
- **Landing (0.26.0, practice-aware 0.27.0):** if a run is playing it is saved as a stage-start snapshot, paused and the keyboard released. With `autoclose on` (default) the window closes and the **Resume Run** button stays available in the menu (the saved stage/difficulty/shot/score/lives/bombs/power are restored at the stage start with the saved RNG seed). With `autoclose off` the paused card and in-memory run stay open so you can resume immediately; the save is kept either way. Practice runs never write or clear a run save: landing logs that no run was saved and leaves any existing campaign save untouched.
- **Combat:** `PLAYER_REGEN_DISABLED` pauses a playing run and releases the keyboard; click Resume or press the footer button when ready.
- **Loading screens:** `PLAYER_ENTERING_WORLD` pauses a playing run.
- **Player death:** `PLAYER_DEAD` pauses the run.
- **Logout:** closes the window, saves a resume snapshot if a run is in progress, releases keys and stops music.
- **Night/alt-tab frame gaps** over 0.5 s still auto-pause independently.

Commands:

```text
/fpttouhou autoopen on|off|status
/fpttouhou autoclose on|off|status
/fpttouhou debug taxi on|off|auto
```

`debug taxi on` simulates a flight start without waiting for a real taxi (and works outside a flight); `off` simulates landing; `auto` returns to the real `UnitOnTaxi` state. Settings are stored in `FlightpathTouhouDB.play`.

## Playing Stages 1–7

Open the play window with any of:

- the **Play Stage 1** button in the data-check window,
- `/fpttouhou play`,
- `/fptplay` (toggles the window),
- automatically when a taxi flight starts (when `autoopen` is on).

Imported stages can be selected in the play window menu/overlay with the **< Prev** / **Next >** buttons (the label shows `Stage N of 6 - Name` while Extra is locked and `Stage N of 7 - Name` once unlocked; the choice is saved in `FlightpathTouhouDB.play.stage`), or with `/fpttouhou stage N` / `/fptplay N` (the default 0.8.2 pack contains stages 1–7). `/fpttouhou stage` lists the available ids.

**Practice and Extra unlock (0.27.0):** Stage 7 / Extra is locked by default (`FlightpathTouhouDB.play.extraUnlocked = false`); the selector cycles Stages 1–6 and `/fpttouhou stage 7` / `/fptplay 7` report that it is locked. Clearing Stage 6 on **Normal, Hard or Lunatic** without continues sets the unlock flag (a Stage 6 Easy clear does not; practice clears never do); `/fpttouhou extra unlock|lock|status` shows or changes it manually. Unlocking reveals Stage 7 in the selector, and Stage 7 still always runs Extra difficulty (rank 14–18, Extra lives index, no practice mode). The **Practice: Off/On** button in the menu (Stages 1–6 only; `Practice: N/A` on Stage 7) or `/fpttouhou practice on|off|status` starts the chosen stage at the chosen difficulty in practice mode: practice uses the source start-power quirks (Stage 1 0, Stage 2 64, Stage 3+ 128), marks the HUD/pause/game-over/clear cards as Practice, writes **no** `FlightpathTouhouDB.play.save` snapshot on start/pause/checkpoint/landing/close and never clears an existing campaign save; practice clears show `STAGE N PRACTICE CLEAR` and leave Extra locked. Resume Run always leaves practice mode and restores the saved campaign run.

**Character/shot and difficulty selection (0.25.0):** the menu/overlay has **< Shot** / **Shot >** (ReimuA → ReimuB → MarisaA → MarisaB) and **< Diff** / **Diff >** (Easy → Normal → Hard → Lunatic; locked to Extra on Stage 7). Choices persist in `FlightpathTouhouDB.play.character` / `.shot` / `.difficulty` (default ReimuA, Normal) and appear in the HUD/menu/pause/game-over/clear labels as `Difficulty  -  Shot`. Commands: `/fpttouhou shot [reimua|reimub|marisaa|marisab]` (also `a`/`b`), `/fpttouhou character [reimu|marisa]`, `/fpttouhou difficulty [easy|normal|hard|lunatic]`, or set them before starting/restarting. Stage 7 always runs Extra (selector disabled); Stage 2 still starts at 64 power and Stage 3+ at 128. Marisa uses her own sprites/portraits (`player_marisa`, `face_chara_m_a/b/c`). All four shot types have source-exact shot tables, options, collisions and bombs: ReimuB persuasion needles (straight, tall hitbox), MarisaA accelerating missiles (damage decays and the hitbox grows on each hit, remaining active through their collision script), MarisaB long orb lasers (per-tick damage, cadence timers, suppressed during the bomb) and their 140/250/300-tick bombs (ReimuB sweeping screen-wide beams, MarisaA eight radial stars, MarisaB Master Spark full-width beam + 30% move speed). Stage 2 uses its own ECL/STD/ENM/face/BGM (`stage2.ogg`/`boss2.ogg`) and starts at 64 power; Stage 3 uses `stage3.ogg`/`boss3.ogg`, face06a/b portraits and eff03 cloud, and starts at 128 power; Stage 4 uses `stage4.ogg`/`boss4.ogg`, face08a/b, padded 512×512 eff04 cloud, and starts at 128 power; Stage 5 uses `stage5.ogg`/`boss5.ogg`, face09a/b, eff05 cloud, `stg5enm`/`stg5enm2` and starts at 128 power (source practice-start quirks). Stage 6 uses `stage6.ogg`/`boss6.ogg`, stage faces face09b (A, 2 sprites)/face10a (B, 1)/face10b (C, 1), eff05 cloud, `stg6enm`/`stg6enm2`/`stg6bg` and starts at 128 power; its spellcard names (cells 380–390) and dialogue lines use the second text atlas page (`text2.tga`). Stage 7 / Extra uses `stage7.ogg`/`boss7.ogg` (th06_14/15), face08a (A, 2 sprites)/face12a (B)/face12b (C), padded 512×512 eff04 cloud, `stg7enm`/`stg7enm2`/`stg7bg`, and starts at 128 power; it always runs on **Extra** difficulty (rank 14..18, extra lives index 4), and its spellcard names (cells 555–567) use the third text atlas page (`text3.tga`). Stage 7 dialogue msg 0/10 reloads face12c into the A face slot and eff07 into the effects slot (persisting for the rest of the stage), matching `GuiImpl::MsgRead`. Stage 5 and later dialogue/spellcard text binds the matching text page per cell.

The play window opens large by default: its 640×480 logical view and 656×576 frame are automatically scaled to fill 96% of the available UIParent height (preserving aspect, so it fits the screen on any resolution and UI scale; roughly ×1.5 at 1600×900 and ×1.8 at 1920×1080), and the scale updates when the UI scale or screen size changes. All layout coordinates, clickable buttons and keyboard controls stay in the original logical layout.

**Replays (0.29.0):** `src/replay.lua` (`T.Replay`) records each live run under plain-data `FlightpathTouhouDB.play.replays` (version 1, up to the 5 newest records): stage, difficulty, character, shot, stage-start RNG seed, optional resumed-run restore snapshot (`score/lives/bombs/power`), compressed per-tick input runs (`{t, m}` changes, bit mask for left/right/up/down/focus/shoot/bomb), dialogue-advance ticks, final score, reason and timestamp. A run is committed when it clears, reaches game over, or is closed (window Close/landing; partial runs get reason `closed`). The footer **Replays** button (or `/fpttouhou replays`) opens a panel listing recent records with `<`/`>` selection, **Play Replay**, **Clear All** and **Back**. Playback (`Play.StartReplay` / `/fpttouhou replay play [N]`) switches to the recorded stage/difficulty/shot and replays the recorded input stream at the recorded simulation ticks through the real play window; it is exact for the seeded 60 Hz simulation and supports pause/resume, stopping (`/fpttouhou replay stop`) and recording dialogue dismissal. Playback never writes a run save, high score, practice best, replay or Extra unlock; the card title/HUD/footer show `Replay`. Corrupt, non-plain, future-version or out-of-range replay data is dropped/reset safely on boot. Commands: `/fpttouhou replay [list|play [N]|info [N]|stop|clear]` (index 1 = newest). Replays do not serialize mid-stage enemy/bullet/ECL state; they rely on deterministic replay of inputs from the saved seed (or the stored restore snapshot for resumed runs).

**Menu card layout + English stage titles (0.32.0):** the stage-select/pause/game-over/clear card is drawn on an opaque solid panel above the playfield, and the gameplay HUD/help (stage/shot labels, score/high/lives/bombs, key hints) is hidden whenever a card is shown so it can no longer show through or duplicate behind the card. The menu description/help block uses a small font in a fixed box strictly above the Start button, with compact lines for controls, selector/command hints, Extra/ending/music status, high score/practice best and saved-run details, so it never runs behind Start/Close/selectors. Stage selector Prev/Next are spaced further apart and the stage label between them is fitted/ellipsized to its box; the title is also fitted. Stage display titles are English everywhere (menu title, selector label, header/description, music room and ending interpolation): Stages 1–4 and 7 keep `Mystic Flier`, `Water Magus`, `Scarlet Land`, `Save the mind.` and `Sister of Scarlet`; Stage 5 displays `An Elegant Servant for the Scarlet Moon` and Stage 6 displays `Rain of Blood over Elysium` (exact `lang_en/th06/stages.js` strings). The raw source `std.stageName` strings remain unchanged in the data pack.

**Render performance tuning (0.36.0):** `src/stage1_bg.lua` now reuses pooled cell tables across frames (no per-cell table allocation while scrolling), uses an edge-taper error tolerance (`Bg.CELL_TOLERANCE = 3` px) to coarsen affine strips/cells only where the old fixed 64px/128px grid would have subdivided needlessly (never adding cells; out-of-plane 3D quads keep at least their old grid dimensions) and enforces a deterministic per-frame cell cap (`Bg.CELL_BUDGET = 256`, `Bg.lastStats` reports cells/coarsened/dropped). `src/stage1_play.lua` caches sprite regions by ANM-file identity, draws bullets/items through an allocation-free fast path, reuses scratch option tables for enemies/lasers, guards texture pool property updates (point/size/UV/colour/blend/rotation/show/hide), formats HUD strings only when the underlying values change, caches the footer status text between changes, and prewarms larger pools (256 `bg_objects`/`bullets`, 32 `bullet_fx`, 64 `fx:bullet_fx`). `lastRenderStats` reports per-frame deltas (`drawCalls`, `bgCells`, `bgCoarsened`, `bgDropped`, `bgBudget`, `bgTolerance`, `apiPoint`, `apiSize`, `apiTexCoord`, `apiColor`, `apiBlend`, `apiRotate`, `apiShow`, `apiHide`, `textUpdates`, `hudFormats`, `hudUpdates`, `poolCreated`), and `/fpttouhou perf [reset]` prints or resets cumulative averages (`Play._GetPerfMetrics()`, `Play.GetPerfSummary()`, `Play.ResetPerf()`).

**Enemy tails / bat-wing trail (0.35.0):** Remilia/Flandre's bat-wing trail is the source `ExInsBatWingEffect` / `ExInsBatTransformation` effect (EX ids 6/10, used on Stage 6 and Stage 7/Extra). Every emission tick (roughly every 8 frames for the first 30, then 4/2/1 frame cadences as the timer grows) it spawns two symmetric `PARTICLE_DIM_SPARK` particles (`bullet_fx` script 19, deep-blue `0xff3030ff` tint, additive blend, random spark sprite 7..10, shrinking and fading out over 120 ticks) at `enemy ± (cos,sin)(wingAngle - modifier*π/40) * distance`. Each particle now carries the source f32 velocity `vx = (rand40 - 20)/60`, `vy = 8*modifier/60 - 4/15` and acceleration `-v/120`, and the renderer moves it every tick with `Effect_Move` (`pos += v; v += accel`) instead of leaving it static. If the enemy is invisible the effect resets and fades out its orbit effects (`ResetOrbitEffects`). During a bomb, `ExInsBatTransformation` switches the boss's primary ANM to `ANM_SCRIPT_ENEMY_END` (enemies2 script 165), disables pose scripts and interaction for 60 ticks, and then restores primary script 160 and pose-left script 161 with interaction re-enabled. The render stats expose `tailParticles`.

**Submenu panels (0.34.0):** opening **Settings**, **Replays**, **Music** or **Ending** hides every main menu card widget (header/badge, title, description, Start/Restart/Resume Run/View Ending/Close, stage/shot/difficulty selectors, Practice button) so the menu can no longer bleed through or collide with the submenu, and shows the submenu on an opaque content-sized panel centered on the card overlay at a frame level above it. Each panel has a **Back** button; the footer toggle buttons (Settings/Replays/Music/Ending) switch between panels or close the open one, and the window Close button closes everything. Closing a submenu restores the exact previous card state (stage menu, pause card, or clear card with View Ending). `/fpttouhou scores` and `/fpttouhou name` are chat-only commands with no overlay panel.

**STD background projection + depth fog (0.33.0):** the background runtime now applies the source `SetupCamera` look-at basis from each stage's `CAMERA_FACING` vector (pitch/yaw), so Stage 1's `(0,500,0.9)`→`(0,1000,0.75)`, Stage 2's pitched water plane `(0,950,0.5)`, Stage 5/7's `(0,700,0.65)` (+ brief ±50 yaw), Stage 6's `(0,-700,0.5)`→flat transition and all other stage camera moves project as true perspective rather than a vertical scrolling strip. Flat-camera axis-aligned quads remain one exact screen rectangle; pitched/yawed or 3D-rotated quads are subdivided into adaptive affine screen-space strips/cells (near plane 100 with polygon clipping), 90° in-plane rotations get swapped-orientation UVs (Stage 5/7 side pillars), π rotations become UV flips, out-of-plane rotations use the source X→Y→Z rotation order (Stage 4 floor/ceiling, Stage 6 angled walls), and auto-rotate billboard quads (Stage 3) draw as screen-space rects scaled by projected width. Each projected cell carries a depth fog factor from the stage fog near/far planes; the renderer tints the quad's vertex colour toward the ZunColor fog RGB (exact for dark/black fog; approximate for bright fog because WoW multiplies rather than adds fog colour).

**Bomb-name declaration banner (0.31.0):** when a bomb activates, the play window reproduces the source `Gui::ShowBombNamePortrait` presentation: the character's face portrait slides in from the left (`face00a`/`face01a` script 1, sprite selected by `BombData.cpp` — ReimuA/MarisaB face A sprite 1, ReimuB/MarisaA face B sprite 1) and the bomb name appears on the left as a scale-3→1 fade-in banner (`text.anm` script 6) with a dark bar behind the text, sliding down and then off-left when `EndPlayerSpellcard` interrupts it at bomb end. Bomb names come from the local data pack (`shared.bombNames`, four cells on page 3 of the text atlas: ReimuA/ReimuB/MarisaA/MarisaB), so the banner uses the same text-atlas rendering as dialogue and spellcard names. All four shot types and Marisa's face sheets are supported; the banner retriggers for each new bomb and renders nothing before a bomb is used.

**Music room, endings and menu styling (0.30.0):** the footer **Music** button (or `/fpttouhou musicroom` / `/fpttouhou music room`) opens a music room panel listing the 14 stage/boss tracks derived from the imported stage song metadata (`std.songNames`/`std.songPaths`, converted `stageN.ogg`/`bossN.ogg`): `<`/`>` selects, **Play Track**/**Stop** plays through `PlayMusic` (respecting the Music setting; opening while playing pauses first), and **Back** closes/stops. The selected track is persisted as plain `FlightpathTouhouDB.play.musicRoom` (1–14). Labels are explicitly marked approximated because the source `musiccmt.txt`/`music*.anm` files are not in the private pack. `/fpttouhou musicroom list|play N|stop` works from chat. Campaign clears of Stage 6 or Stage 7/Extra set plain boolean ending-unlock flags (`FlightpathTouhouDB.play.endingStage6` / `.endingExtra`), add a **View Ending** button to the clear card, and make the **Ending** footer button / `/fpttouhou ending [stage6|extra|list|next|prev|close]` open a four-page original approximate ending card panel (`< Prev`/`Next >`/`Back`, page counter, unlocked/preview note); practice clears never unlock endings or show the button. The stage menu also shows a title header (`TOUHOU 6 - THE EMBODIMENT OF SCARLET DEVIL`) and a `STAGE SELECT` / `EXTRA START - STAGE 7` badge, and its description shows ending unlock states.

**Score records (0.28.0):** `src/scores.lua` (`T.Scores`) persists the source `score.dat` equivalents as plain data under `FlightpathTouhouDB.play.scores` (version 1): a top-10 high score table per shot type (ReimuA/ReimuB/MarisaA/MarisaB) × difficulty (Easy/Normal/Hard/Lunatic/Extra), seeded with the source placeholder slots 1,000,000 down to 100,000 (`Nanashi `, stage 1), and the per-stage practice best table `pscr` per shot × Stages 1–6 × Easy–Lunatic. A campaign stage clear or game over inserts the final score into the matching high-score table (with the saved player name, default `Player`, max 8 chars), shows `High score (...):` / `New high score! Rank #N` on the card and updates the HUD `High` line; it also updates the stage practice best. Practice runs update only the stage practice best (`Practice best Stage N` / `new practice best!` on the card) and never insert a high score; on a practice start the HUD `High` value comes from that stage's `pscr` best (0 if unset), matching the source `GameManager` practice quirk. The menu shows the current selection's high score and practice best; `/fpttouhou scores [shot] [difficulty|clear]` prints the top 10 (including placeholder slots) and current stage practice best, `/fpttouhou name <name>` shows/sets the high-score name. Corrupt, non-plain, wrong-type, out-of-range or future-version records are dropped/reset safely on boot and the table stays plain SavedVariables data. Because the port runs one stage standalone, each stage clear/game over records immediately (the source only shows the result screen at game completion/Extra clear/retries exhausted). **Saving and settings (0.26.0):** a plain-data versioned save lives in `FlightpathTouhouDB.play.save` (stage, difficulty, character, shot, stage-start RNG seed, score, lives, bombs, power, tick, timestamp, reason). It is captured at stage start, every 300 gameplay ticks (5 s checkpoint), on pause, flight landing and close/resume, and cleared on game over or stage clear. When a compatible save exists the menu shows a **Resume Run** button and a summary line (`Saved run: Stage N - Difficulty - Shot`, score, lives, bombs, power); resuming switches to the saved stage/selection, restarts that stage from its beginning with the saved RNG seed, and carries the saved score/lives/bombs/power (Stage 2 fresh power 64, Stage 3+ 128, Stage 7 forced Extra are respected; invalid/old/future saves are migrated or discarded safely). This is **stage-start resume**, not a full mid-stage checkpoint of enemies/bullets/ECL state. The footer **Settings** button (or `/fpttouhou settings`) opens a panel with persisted Music On/Off, SFX On/Off, Auto-open On/Off, Auto-close On/Off and `< >` remapping + Reset Keys for Move Up/Down/Left/Right, Shoot, Bomb, Focus and Pause; opening settings while playing pauses first and releases keyboard capture. Bindings are validated on boot (invalid keys fall back to defaults), shown in the HUD hints/footer/menu, and stored as plain strings in `FlightpathTouhouDB.play.keys`; Esc always pauses as a safety exit. Music/SFX toggles gate `PlayMusic`/`PlaySoundFile`.

Click **Start Stage 1** on the card (or **Resume Run** when a save exists). The keyboard is captured while playing:

| Key | Action |
| --- | --- |
| Arrows or WASD (remappable) | Move |
| Z (remappable) | Shoot (hold) |
| X (remappable) | Bomb |
| Left/Right Shift (remappable) | Focus (slow movement) |
| Esc or P (remappable; Esc always pauses) | Pause and release the keyboard |
| Z / Enter / Space | Dismiss the dialogue banner when it appears |

Pause opens a card with **Resume**, **Restart Stage N** and **Close**. Losing all lives shows **Game Over** with **Try Again**; clearing the stage shows **Stage N Clear** with **Play Again** (and **View Ending** after a campaign Stage 6 or Stage 7/Extra clear). The footer also has mouse buttons for Pause/Resume, Restart, Close, Settings, Replays, Music (music room) and Ending. Closing the window or any long frame gap (over 0.5 s, e.g. a loading screen or alt-tab) releases the keyboard and pauses.

### What is drawn

- Playfield at the original 384×448 region inside a 640×480 logical view, positioned at (32,16), masked around the edges so sprites cannot bleed onto the header/HUD. The entire 656×576 frame is scaled up to fit 96% of UIParent (see above), so the playfield is much larger on screen while keeping the exact logical layout and hitboxes.
- The real Stage 1–7 **STD background**: decoded `stageN.std` objects, instances, quads and camera/facing/fog scripts run at 60 Hz (30° perspective camera with the source facing look-at basis, camera path from frame 0 through boss z=300 on Stage 1). Flat-camera axis-aligned quads are exact projected screen rectangles; pitched/yawed/3D-rotated quads are drawn as adaptive affine strips/cells approximating perspective and projected the same way as `AnmManager::Draw3DRotated`/`Stage.cpp RenderObjects` (including 90° rotated pillar UVs and auto-rotate billboards), clipped to the source near plane and playfield. Per-quad depth fog from the stage near/far planes tints quads toward the fog RGB (multiplicative approximation), while the clear colour uses the exact ZunColor fog colour.
- **ANM script VM** (`src/anm.lua`): decoded scripts from `player00.anm`, `etama3.anm`, `etama4.anm`, `stg1enm.anm`, `stg1enm2.anm`, `stg1bg.anm` and `eff01.anm`. Supported opcodes: sprite select/random, scale/scale-speed/scale-time, alpha/color/fade, flip, rotations/angle-velocity, position + linear/decel/accel interpolation, anchor, auto-rotate, UV scroll, additive/default blend, visibility, Stop/StopHide, Exit/ExitHide, Jump loops and Interrupt labels. `SetRandomSprite` uses a private deterministic visual LCG so gameplay RNG is untouched.
- **Entities:** Reimu or Marisa with idle/moving/stopping scripts, spawn/death scale-flash and invulnerable additive flash, focus option orbs (scripts 128/129); fairies and bosses via ECL `ANM_SET_MAIN`/slots, FlipX directions and 4-tick additive hit flash; items with off-screen indicators; all four characters' shot sprites rendered through per-bullet ANM VMs on the active player sheet (talismans, homing/reimuB amulets, MarisaA star missiles, MarisaB orb-laser beams); all ten enemy bullet templates with spawn-state (2/3/4) and donut-fade (5) scripts, colour sprite offsets and auto-rotation (rice/kunai/dagger); enemy lasers with additive beam sprites, colour offsets, spin-up/fade width and origin glow; all four bomb viewport darkenings and sprite sets (ReimuA projectiles 133..136 with interrupt explosions, ReimuB beams 137..140, MarisaA stars 5..7 with trailing ghosts, MarisaB Master Spark 8..11). Dialogue/spellcard/bomb portraits use Reimu's face00a-c or Marisa's face01a-c sheets.
- **Effects:** `EffectManager` particle scripts from `etama4.anm` (bubble explosions, glows, splashes), random-splash/splash-big/attract movement callbacks, and ECL `SPELLCARDEFFECT` orbit effects around bosses using the source quaternion orbit math, radius ramp and death fade; the eff01 cloud texture tiled over the playfield with vertical UV scroll and 60-tick fade during spellcard declarations.
- **Dialogue and spellcard presentation (0.14.0, bomb banner 0.31.0):** real `msg1.dat` scripts play while the stage is paused for dialogue — timed text lines drawn from a rasterised CJK text atlas with source colours (`COLOR_GUI_1`/`COLOR_GUI_2`) and drop shadows, Reimu/boss face portraits driven by the face00a script + stage face sprites, and the source 640×480 dialogue box geometry. Spellcard declarations show the enemy portrait (face00a script 3 + stage face sprite) and the text.anm script 7 name banner (scale 3→1, fade, slide to top, slide-out interrupt on spell end) with a dark name bar. Bomb declarations show the player face portrait (character face A sheet script 1 + source face A/B sprite override) and the text.anm script 6 bomb-name banner (scale 3→1 fade, slide down at t=100, left slide-out interrupt at bomb end) with its own dark bar. Z/Enter/Space skips the dialogue; a textless fallback banner is used if a pack lacks msg script data.
- **Player-shot collisions (0.14.0):** colliding shots play player00 script 96/97 (16×16 additive fade, scale-speed growth, 1/8-velocity drift for 30/20 ticks), matching `Player::CalcDamageToEnemy`'s script+0x20 switch.
- **HUD:** score, lives, bombs, power, graze, items, boss health bar, spellcard countdown, red hitbox dot and menu/pause/game-over/clear cards.
- **Sound:** 26 Stage 1 WAVs from `紅魔郷IN.DAT` converted to OGG with each file's loudest source volume gain baked in (WoW `PlaySoundFile` has no per-sound volume argument). 32 sound indices map through the source `g_SoundBufferIdxVol` table; cues cover shooting, graze, player death, bombs/spellcard declaration, enemy hit/death, item pickup/power-up/1UP, extends, timeout and ECL `EFFECT_SOUND`, played on the `SFX` channel with source 3-per-tick/dedupe limits. Shared files whose slots had different source volumes use the loudest slot's gain.

**Documented deviations/limits:** WoW textures are affine 2D quads, so STD perspective/3D quads are approximated by adaptive axis-aligned screen strips/cells (1–6 strips for pitched axis-aligned quads, up to 3×3 cells for out-of-plane rotations; no perspective warp inside a cell), with the exact source camera facing/pitch/yaw, rotation order (X→Y→Z), near-plane clipping (100), 90° swapped UVs and billboard screen-rect scaling. Per-quad depth fog uses the source near/far factor but is applied as a multiplicative vertex-colour tint toward the ZunColor fog RGB: this matches black/dark fog well (Stages 1/2/4/5/7 dark skies) but cannot brighten toward a light fog colour (WoW affine textures cannot add fog colour), so bright/white fog frames remain approximate. Text is rasterised at import time with a local CJK font (glyphs may differ slightly from the original MS Gothic rendering; the font file is not shipped); cells are slightly brighter than the raw source colours with a black outline for readability. Dialogue portrait/line motion is simplified to script-driven sprite fades/positions (no GDI texture overwrite); the Stage 1 `msg1.dat` same-tick duplicate-`textLine 0` instructions are shown on rows 0/1 instead of overwriting row 0. Spellcard name centring is based on the rendered glyph cell width rather than the original 256×16 sprite's internal text placement; bomb names are drawn left-aligned within the script's 256px canvas, and the bomb/spellcard background bars are solid colour quads rather than the source `front.anm` background sprites. Stage 2 has only the face05a stage portrait sheet; portraits referencing face_stage_b/c render when those sheets exist. Music loops via `PlayMusic` (see below); sound effects use `PlaySoundFile` and rely on the game's SFX volume slider.

### Simulation and loop

- Fixed 60 Hz step accumulator (up to four steps per UI frame); rendering follows the WoW frame rate.
- The loop, input, pause/restart/clear/game-over/dialogue flow and renderer are covered by `tests/test_stage1_play.lua` in the mock client; real-client visuals still need an in-game check.

## Stage 1 data import

The data pack is generated locally from a clean Japanese 1.02h copy and is installed as a load-on-demand addon beside Flightpath Touhou:

```sh
# Needs Python 3 with Pillow, a built thtk toolkit (thdat, thanm, thmsg), ffmpeg
# and a CJK font (--font; auto-detects msgothic.ttc / Noto Sans CJK / WenQuanYi).
# --stages defaults to 1,2,3,4,5,6,7; use --stages all for 1..7.
python3 tools/extract_stage1.py \
  --zip "$HOME/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip" \
  --out local/generated/FlightpathTouhou_Data \
  --thtk /path/to/thtk/build \
  --stages 1,2,3,4,5,6,7 \
  --font /path/to/msgothic.ttc

# Then copy the generated folder into the game's AddOns directory and /reload:
cp -a local/generated/FlightpathTouhou_Data \
  "/path/to/World of Warcraft/_forever_/Interface/AddOns/"
```

The importer verifies the executable SHA-256 against the 1.02h target, unpacks `紅魔郷CM.DAT`, `紅魔郷ST.DAT` and `紅魔郷IN.DAT`, and for each requested stage decodes `ecldataN.ecl` with its own binary parser, `stageN.std` objects/quads/instances/camera script, `msgN.dat` instruction streams (timing, opcodes, portraits, text, waits), ECL spellcard names and per-stage enemy/bg/effect/face ANM + sheets. Shared assets (Reimu `player00`/Marisa `player01`, `etama3`/`etama4`/`text`, Reimu `face00a-c` and Marisa `face01a-c`, 26 SFX) live once under `shared`; the generated `data.lua` merges them into each `stages[n].anmFiles/sheets/anm/audio` at load time and keeps `stage1`/`stage2`/`sheets`/`audio` aliases. For the default stages 1–7 the shared text atlas is paginated across `text.tga` (1024×1024, 259 cells), `text2.tga` (1024×1024, 275 cells) and `text3.tga` (1024×512, 37 cells), rasterised natively at 17px with a bright fill and thin 1px black shadow using a CJK font (`--font` or auto-detected `msgothic.ttc` / Noto Sans CJK / WenQuanYi); each cell carries a 1-based `page` and the play renderer binds the matching sheet pool. The last four cells (568–571) are the player bomb names, extracted as Shift-JIS strings from the verified 1.02h executable's read-only data and recorded in `shared.bombNames` (ReimuA/ReimuB/MarisaA/MarisaB order with face/sprite selector metadata); no bomb-name text is embedded in the addon source or release zip. Per-stage ANM/sheets: Stage 1 17 merged ANM/19 sheets, Stage 2 16/18, Stage 3 16/18, Stage 4 16/18, Stage 5 17/19, Stage 6 18/20, Stage 7 20/22 (13 shared sheets = 10 sprite/face sheets incl. `player`, `player_marisa`, `face_chara_a-c`, `face_chara_m_a-c`, `bullets`, `bullet_fx` + 3 text pages; Stage 7 adds 9 own incl. `face_stage_alt_a`/`fx_cloud_alt` msg 0/10 reloads). Per-stage BGM OGGs are named from each STD's songPaths (`stageN.ogg`/`bossN.ogg`: stage1–7, boss1–7), and all 26 IN-archive SFX OGGs have source gains baked. Non-power-of-two source sheets are padded to the next power of two. The CJK font itself is not copied into the pack — only the rendered glyph bitmaps are generated locally. Data pack 0.8.2 (schema 2; 0.8.2 adds shared `bombNames` metadata + four bomb-name cells on `text3.tga`, on top of 0.8.1's shared Marisa player/face sheets/ANMs); per-stage own sheets are stored as `stageN_<sheet>.tga` so stages do not overwrite each other.

Imported Stage 1 facts shown in the window:

| Item | Value |
| --- | ---: |
| ECL subroutines | 24 |
| ECL instructions | 644 |
| Distinct ECL opcodes in use | 64 |
| Timeline events | 231 |
| Enemy waves (timeline ops 0/2/4/6) | 224 |
| Dialogue cues / waits | 2 / 3 |
| Dialogue entries / text lines | 4 / 43 |
| Background objects / faces / instances | 13 / 343 / 90 |
| Background camera script entries | 21 |
| Decoded ANM files / scripts / sprites | 13 / 153 / 305 |
| RGBA sheets registered for Stage 1 (shared sprites + 3 text pages + Stage 1 own/faces) | 19 |
| Text atlas cells (shared stages 1–7 + bomb names; pages 1 / 2 / 3) | 571 (259 / 275 / 37) |
| Shared bomb names (ReimuA/ReimuB/MarisaA/MarisaB) | 4 |
| Stage 1 / 2 / 3 / 4 / 5 / 6 / 7 spellcard names | 3 / 4 / 7 / 18 / 8 / 11 / 13 |
| SFX sound slots / OGG files | 32 / 26 |
| Stage 2 ECL subs / instructions / timeline / opcodes | 33 / 565 / 473 / 74 |
| Stage 2 dialogue entries / lines | 4 / 30 |
| Stage 2 STD objects / quads / instances / script entries | 1 / 4 / 29 / 34 |
| Stage 2 enemies / boss / effect / face ANM + sheets | stg2enm / stg2enm2 / eff02 / face05a |
| Stage 2 BGM | th06_04.wav (stage2.ogg) / th06_05.wav (boss2.ogg) |
| Stage 3 ECL subs / instructions / timeline / opcodes | 35 / 838 / 418 / 80 |
| Stage 3 dialogue entries / lines | 6 / 43 |
| Stage 3 STD objects / quads / instances / script entries | 9 / 220 / 98 / 36 |
| Stage 3 BGM | th06_06.wav (stage3.ogg) / th06_07.wav (boss3.ogg) |
| Stage 4 ECL subs / instructions / timeline / opcodes | 61 / 1969 / 404 / 89 |
| Stage 4 dialogue entries / lines | 4 / 49 |
| Stage 4 STD objects / quads / instances / script entries | 5 / 82 / 54 / 35 |
| Stage 4 BGM | th06_08.wav (stage4.ogg) / th06_09.wav (boss4.ogg) |
| Stage 5 ECL subs / instructions / timeline / opcodes | 52 / 972 / 238 / 71 |
| Stage 5 dialogue entries / lines | 8 / 84 |
| Stage 5 STD objects / quads / instances / script entries | 4 / 49 / 145 / 97 |
| Stage 5 BGM | th06_10.wav (stage5.ogg) / th06_11.wav (boss5.ogg) |
| Stage 6 ECL subs / instructions / timeline / opcodes | 46 / 1158 / 139 / 75 |
| Stage 6 dialogue entries / lines | 6 / 81 |
| Stage 6 STD objects / quads / instances / script entries | 3 / 18 / 19 / 15 |
| Stage 6 BGM | th06_12.wav (stage6.ogg) / th06_13.wav (boss6.ogg) |
| Stage 7 ECL subs / instructions / timeline / opcodes | 70 / 2238 / 351 / 91 |
| Stage 7 dialogue entries / lines | 6 / 167 |
| Stage 7 STD objects / quads / instances / script entries | 4 / 49 / 145 / 97 |
| Stage 7 BGM | th06_14.wav (stage7.ogg) / th06_15.wav (boss7.ogg) |

The import-check window above shows Stage 1's counts and the 7 preview sheets; the pack also contains Stages 2–7 under `data.stages[2..7]` (aliases `data.stage2`..`data.stage7`). The paginated atlas handles 1–7: 571 cells on 3 pages (`text.tga`, `text2.tga`, `text3.tga`), including the four bomb-name cells.

The window displays the sheets (Reimu, fairy enemies, boss, bullets/items, effect orbs, background objects and cloud effect), the counts above, and source verification. Transparency comes from the game's separate `*_a` mask sheets, which the importer combines into each TGA's alpha channel.

## ECL virtual machine (0.3.0)

`src/ecl.lua` implements the Touhou 6 ECL VM in Lua 5.1: per-enemy contexts, registers, call/return with a seven-entry stack, jump/loop/compare/call-condition opcodes, difficulty rank masks, movement/interpolation modes, bullet pattern configuration, shooting intervals, lasers, spellcard hooks, enemy creation, interrupts, callbacks and animation/effect host hooks. It is pure logic with a host table for RNG, rank interpolation, player position, bullet/enemy/laser spawning and presentation.

Run the built-in check from the import-check window (**Run ECL self-test**) or with:

```text
/fpttouhou selftest
```

It executes real Stage 1 bytecode through the VM on the client's Lua runtime:

- **Sub0 on Lunatic** for 144 ticks: rank-gated shoot block, aimed fan setup, shoot interval, angular-velocity changes at frames 40/120/220, and the first interval shot at tick 143 (color 6, count 1, speed 3.0, flags 4).
- **Sub4 via CALL/RET on Normal** with call arguments `I0=6` and `F0=0.5`: bullet circle with color 6, count1 14, count2 1, angle1 0.5, flags 21, bullet effects, sound 9, and a balanced call stack.

Offline VM tests additionally cover Easy/Hard/Lunatic/Extra rank selection, conditional calls, arithmetic, movement setup, variable encoding (`float(varId)` operands), deletion, and the full Sub0 lifetime through frame 10000.

The VM is now wired into the headless Stage 1 simulation described below.

## Headless Stage 1 simulation (0.4.0)

`src/stage1_sim.lua` implements the timeline runner and enemy manager at 60 Hz against the imported Stage 1 ECL:

- **Timeline:** all 231 entries; normal/mirrored/random enemy waves, boss gating, dialogue read/wait (auto-advance option), boss interrupts/waits, player power and gameplay ticks.
- **Enemy manager:** template defaults, immediate initial VM tick on spawn, the 256-enemy slot budget, mirrored movement, axis-speed integration, playfield bounds, phase timers, life/timer callbacks, delete/despawn and boss registration/cleanup.
- **Randomness:** the original 16-bit RNG algorithm and range helpers, plus `rank * (max - min) / 32 + min` rank interpolation.
- **Hooks for later systems:** bullet-pattern spawns, lasers, spellcards, sounds, ANMs, particles, orbit effects, drops and kill-all (consumed by the combat and presentation layers).

Run the built-in check from the window (**Run Stage 1 sim**) or with:

```text
/fpttouhou simtest
```

On Normal, seed `0x1234`, 16,000 ticks, the expected result is:

```text
Stage 1 simulation test passed: Normal Stage 1: 187 spawns, 889 bullet patterns, spellcards at 7381/10681, final boss leaves at 15241, 0 errors
```

Reference timeline landmarks on Normal:

| Tick | Event |
| ---: | --- |
| 128 | First Sub0 wave spawns at (60, −32), life 8, score 300 |
| 2008 | Midboss Sub8 becomes boss 0; times out and leaves at 3499 |
| 5278 | First dialogue script read |
| 5279 | Final boss Sub10 spawned after the dialogue wait |
| 5281 | Boss interrupt starts the fight script |
| 7381 / 8881 | First spellcard starts / ends (id 1) |
| 10681 / 12241 | Second spellcard starts / ends (id 2) |
| 15241 | Final boss times out and leaves |

Of the 224 enemy-wave timeline entries, 187 actually spawn on Normal; the other 37 are skipped while a boss is present, matching the original's `!IsBossPresent()` guard. The offline test suite checks all four main difficulties (Easy/Normal/Hard/Lunatic), dialogue blocking, alternate seeds, early waves and the RNG sequence.

The default `simtest` mode records patterns without damage, so bosses there leave through their timer callbacks. The combat layer below adds actual bullets, damage and drops.

## Headless combat core (updated 0.10.0)

`src/stage1_combat.lua` attaches to a `StageSim` and adds:

- **Enemy bullet pool and templates (0.10.0):** 640 slots, round-robin allocation (slot order matches the oracle), the nine spawn modes with the original fan/circle/offset/random formulas, and the 10 bullet templates from `BulletManager::AddedCallback` (pellet 8×8 graze 4, ring ball 16×16/6, rice 14×16/4, ball 16×16/6, kunai 14×16/5, shard 14×16/4, big ball 32×32/16, fireball 30×30/11, dagger 32×32/9, bubble 64×64/32) used for both sprite bounds and graze/collision sizes.
- **Spawn-effect states (0.10.0):** EX flags 2/4/8 start bullets in states 2/3/4 (fast/normal/slow) moving at velocity/2, /2.5, /3 with the exact ANM script durations (pellet 10/16/32, small types 10/16/32, big types 32/32/32, bubble 24/24/24), falling through to state 1 on the transition tick; state 5 is the 11-tick donut fade (bubble 15) used by hits, bomb cancels and bullet clears.
- **EX flags (0.10.0):** `EX_SPEEDUP` (1; +5 decaying over 16 ticks), `EX_ACCELERATION` (0x10), `EX_VELOCITY`/speed-angle change (0x20), direction change 0x40 (angle add), 0x100 (angle set), 0x80 (angle to player), bounces 0x400 (TBLR) and 0x800 (TLR), including their timers and 256-tick off-screen leniency exactly as `BulletManager::OnUpdate`.
- **Particle RNG parity (0.10.0):** a lightweight EffectManager model for the RNG stream: particle-script `SetRandomSprite` calls at spawn (effect ids 4..11) and RandomSplash/RandomSplashBig (4 calls) or Attract (2 calls) on the first EffectManager update, ordered relative to player/enemy/bullet updates. This is what lets the oracle RNG/bullet traces match tick for tick.
- **Player state machine, ReimuA shots, bomb (0.9.0):** initial spawning 120 → invulnerable 240 → alive; start (192, 384); 6-tick deathbomb window; power drops (1 big + 5 small, −16 power; last life 5 full-power); 30+30 ticks death/spawning then 240 invulnerable; 90-tick bullet grace; all nine ReimuA power levels, 30-tick shot timer, option focus state machine, homing amulets, and the 300-tick ReimuA bomb with cancel/damage regions.
- **Items (0.10.0):** `ItemManager` 513-slot pool, falling/magnet/spawned-by-death state-2 animation with random targets, collection box (player ±12, item ±8), source scoring (point items 100000 at top down to 60000−100·(y−128) on Normal; power-item overflow table; point-bullet items from cancels/spellcards), power/bomb/life/full-power effects, powering to 128 turns all bullets into point items, expiry below y=464, and exact type enum (0 power small, 1 point, 2 power big, 3 bomb, 4 full power, 5 life, 6 point bullet).
- **Lasers (0.10.0):** 64-slot manager, aimed/unaimed creation, moving/trimming length, state 0 spin-up (startTime, grazeDelay, growing hitbox unless flag 1), state 1 active (duration), state 2 fade (endTime, width shrink unless flag 1, grazeInterval window), `Player::CalcLaserHitbox` rotated collision plus the 48 px graze expansion on `timer % 12 == 0`, cancel/clear via ECL state changes, and RemoveAllBullets/DespawnBullets item drops along the beam.
- **Enemy damage and death modes:** 70 damage cap, score `(damage/5)*10` (pre-scaling), homing target selection, the four death modes (mode 2 revival etc.), drop tables (source 32-entry random-item table driven by the two stage-init RNG draws), death particle calls, and enemy body contact (1.5×-shrunk hitbox kills the player / −10 life to non-boss enemies unless covered by a bomb region).
- **Spellcards/progression (0.11.0):** full spellcard info (`isActive` 1 normal / 2 timed out, capturing, usedBomb, idx, 64-entry capture scores), per-tick `spellcardSecondsRemaining`, damage scaling during spells (non-bomb /7 min 1, bomb after spell start /3, bomb before spell 0, score uses pre-scaling damage), capture bonus `captureScore + captureScore*seconds/10` and point-item bullet despawn on normal end, timeout timer-callback bullet clear + kill-all non-boss enemies, life-callback kill-all, ECL DROPITEMS/DROPITEMID real spawns with ±72 random offsets, GameManager guiScore smoothing and extend lives at 10M/20M/40M/60M/1.9B (+200 subrank), last-life livesEarned disable.
- **Graze/collision/score:** cancel regions first, 20 px graze margin, graze counters paused while bombing (500 score still added), invulnerable players graze/despawn bullets, score/subrank/rank progression (difficulty min/max, graze +6, bomb −200, death −1600, item gains/losses).

Run the built-in check from the window (**Run combat test**) or with:

```text
/fpttouhou combattest
```

The expected result is:

```text
Combat core test passed: fan/circle formulas OK, cap 640, hit test OK, ReimuA tables OK, bomb/death OK, power-128 volley 4 shots, shot types OK
```

The offline suite adds focused tests for every bullet mode and template, spawn-effect durations/movement, state-5 fade, every EX flag, off-screen bounds, the particle RNG model, item scoring/effects/state-2 animation, laser state machine/hitbox/graze/cancel, the player/death/ReimuA/bomb systems, spellcard scaling/capture/timeouts, callbacks/contact/ECL drops/extend lives, a synthetic two-bar boss revival, and the real final-boss script (`Sub10 → Sub11 → Sub16` revival at 7,500 HP → `Sub17` terminal death at tick 3381 with clear-ready). The 16,000-tick combat smoke run with god mode and held fire finishes with no runtime errors and becomes stage-clear-ready at tick 11,297 (3,562 main shots, 116 kills, peak 421 active enemy bullets, 1,656 grazes, 12 lasers with 6 concurrent, score 1,584,780).

**Later slices:** the list above reflected 0.10.0; 0.11.0–0.13.0 added spellcard/contact/callback/progression fidelity, ECL numeric parity, and ANM/STD/SFX presentation; 0.14.0 added dialogue/spellcard text and portraits, shot collision animations and the fog colour fix; 0.15.0 added the schema-2 multi-stage pack, stage selector and Stage 2.

### ECL numeric fidelity (0.12.0)

`src/ecl.lua` now mirrors `EnemyEclInstr::GetVar`/`GetVarFloat`/`SetVar` exactly: typed registers store raw 32-bit values (int values or IEEE-754 f32 bit patterns); cross-type reads reinterpret bits; `SET_INT`/`SET_FLOAT` and random setters copy raw bits; float operands use the `float(varId)` encoding; math uses the destination variable's type with 32-bit wrapping ints and f32-quantized floats; `LOOP`/`MATH_INC`/`MATH_DEC` operate on raw i32 storage; `MATH_LINE_ANGLE` uses source `atan2(arg4-arg2, arg3-arg1)`; and `CALL`/callbacks/interrupts preserve registers while switching sub/time/pointer. Covered by `tests/test_ecl_numeric.lua`.

### Presentation and sound effects (0.13.0)

- `src/anm.lua` — decoded TH06 ANM VM (one `ExecuteScript` call per 60 Hz frame; immediate `SetAndExecuteScript` semantics, loops/jumps/Stop/interrupt labels, fades/scales/position easing/rotations/UV scroll, deterministic private visual RNG).
- `src/stage1_bg.lua` — multi-stage STD camera/fog/object runtime: camera key + facing/fog interpolation, object ANM execution, source `SetupCamera` look-at projection (`cameraDistance = 224 / tan(15°)`, near 100), adaptive affine strip/cell subdivision for pitched/yawed/3D-rotated quads, swapped UVs for 90° rotations, billboard projection, per-quad depth fog factors and playfield clipping.
- `src/stage1_play.lua` — pooled per-layer/sheet textures with cached position/size/UV/vertex-colour/blend/rotation state; draws the real background, spellcard cloud tiling, items, enemies, player/orbs, shots, lasers, bombs, enemy bullets/spawn effects, orbits and particles; plays SFX through `PlaySoundFile` with source slot mapping and gain-baked OGGs.
- Enemy primary ANM sprite bounds (fairy 30×30, boss 32×48) now feed `EnemyManager::IsInBounds` instead of the old 16×16 approximation (verified not to change the 187 spawns / 889 patterns / spellcard goldens).
- Enemy hit flash (`hitFlash` 4 ticks additive), orbit effect array visuals, bomb darkening/projectile sprites, spellcard countdown HUD and `EFFECT_SOUND` + combat/item/progression SFX cues added without touching gameplay RNG or oracle traces.
- Pack 0.8.2: decoded ANM/STD tables, per-stage `dialogue.scripts`/`textCells`/`font`, `spellcardNames`, shared `audio.sfx[0..31]` / `audio.sfxFiles[26]` with OGGs under `snd/sfx/`, shared `bombNames` (four entries: `id`, `name`, `cell`, CP932 `bytes`, `face`, `sprite`; merged into every stage and `D.bombNames`), plus per-stage `audioStage`/`audioBoss` merged into `stageN.audio` (stages 1–7 by default; text cells paginated across `text.tga`/`text2.tga`/`text3.tga`).
- Tests: `test_anm.lua` (synthetic VM semantics), `test_stage1_bg.lua` (projection/camera/ZunColor fog), `test_bg_projection.lua` (0.33.0 facing/pitch/yaw projection, 3D rotations, billboards, near clipping, depth fog factors/tint), `test_menu_layout.lua` (0.32.0 menu card layout/z-order/titles) / `test_submenu_layout.lua` (0.34.0 submenu panel visibility/opaque/content bounds/restore), `test_enemy_tails.lua` (0.35.0 bat-wing trail particles, orbit reset, ANM 165/160+pose 161 bat transformation, mock render motion/stats), `test_perf_tuning.lua` (0.36.0 pooled bg cells, adaptive/capped subdivision, steady-frame zero API/text/pool churn on Stages 1–7, dense 300-bullet fast path, HUD/footer cache, perf command), and `test_stage1_presentation.lua` (real pack rendering/SFX/laser/spellcard/orbit/bounds/dialogue/collision).

### Dialogue, spellcard banner and shot collisions (0.14.0)

- `stage1.dialogue.scripts` holds all 12 raw `msg1.dat` entries decoded into `{t, o, a, text, cell}` instructions (portrait script/sprite, text colour/line, waits, interrupts, music, skippable); four unique entry contents, 43 dialogue lines, 48 text-atlas cells (dialogue/intro lines + 3 spellcard names).
- `stage1_play.lua` runs a small msg VM while `sim.msgActive` is true: scripts 0/1 load their portraits via face sheets and draw lines from the text atlas in the source 640×480 dialogue box; `MSGDELETE` releases the paused timeline, and Z/Enter/Space still skips the current dialogue immediately.
- `Sim:showSpellcard` drives the enemy spellcard portrait (face00a script 3 + stage face sprite) and text.anm script 7 name banner (scale/fade/slide/end-interrupt) with a dark bar; `Combat:calcDamageToEnemy` records presentation-only collision cues that the renderer turns into player00 script 96/97 animations.
- Fog colour unpacking follows ZunColor AABBGGRR (R low byte) and round-trips interpolated fog colours. 0.33.0 adds per-quad depth fog factors from the stage near/far planes, applied as a multiplicative vertex-colour tint toward the fog colour (approximate for bright fog because WoW affine textures multiply vertex colour instead of adding a fog colour).

### Multi-stage pipeline and Stage 2 (0.15.0)

- Pack schema 2: top-level `shared` (player/bullets/bullet_fx/text/face00a-c ANMs + sheets, shared text atlas, 26 SFX OGGs) and `stages[1..7]` (ECL/STD/MSG/spellcard names, own enemy/bg/effect/face ANM + sheets, stage/boss BGM). `data.lua` post-load code merges shared+own into each `stages[n].anmFiles/sheets/anm/audio` and keeps `stage1`/`stage2`/`sheets`/`audio` aliases.
- Stage 2: `/fpttouhou stage 2`, `/fpttouhou play 2`, `/fptplay 2`; menu/HUD/clear labels follow the stage name; uses `stage2.ogg`/`boss2.ogg`, face05a portraits, `eff02` spellcard cloud, `stg2enm`/`stg2enm2` enemies and starts at 64 power (source practice-start quirk).
- Oracle gate: `tools/oracle_stage2.sh` + `tests/test_oracle_stage2_compare.lua` match Stage 2 seed 4660 Normal traces tick-by-tick: idle 600, move 480, fire 300, death 1165, death-continue 1909 (before the oracle enters GameManager reinit at tick 1910) including all items/bullets/lasers arrays and RNG.
- Headless checks (updated 0.20.0): Stage 2 Normal 17000 ticks / 282 spawns / 783 patterns / 3 spellcards / 0 errors / clear-ready; Easy 16000 334/702, Hard 282/704, Lunatic 331/667 all 0 errors. `tests/test_stage2.lua` also exercises Stage 2 in the mock play window.
- `--stages all` import smoke: stages 3–7 parse and import. Stages 3–7 are now runtime-verified with oracle gates (Stage 3 in 0.16.0, Stage 4 in 0.18.0, Stage 5 in 0.19.0, Stage 6 in 0.20.0, Stage 7/Extra in 0.21.0). Since 0.33.0, Stage 1–7 pitched/yawed STD cameras (and rotated quads/billboards) are projected through the source facing basis with adaptive affine strips/cells and per-quad depth fog tint.

### Stage 3 + readable text (0.16.0)

- Text atlas cells are rendered natively at 17px (bright fill, 1px black shadow, no thick stroke) so dialogue no longer turns into dark outlined blocks on the dark box; atlas width is 1024 (stages 1+2+3 = 1024×1024 / 137 cells).
- Stage 3 data: ECL 35 subs / 838 instructions / 418 timeline events / 80 opcodes / 7 spellcards, msg3 6 entries / 43 lines, STD 9 objects / 220 quads / 98 instances / 36 script entries (`紅色の境 ～ Scarlet Land`), `stg3enm`/`stg3bg`/`eff03`/`face06a`/`face06b`, `stage3.ogg`/`boss3.ogg`; starts at 128 power.
- Deferred boss interrupt: the Stage 3 timeline interrupt at tick 5916 can arrive before the pre-spawn boss executes `BOSS_SET 0` when dialogue is skipped; `Sim` queues missing-boss interrupts and applies them when that boss is set (non-fatal warning + event), so the real 2-bar Meiling boss/7 spellcards run and all difficulties clear with 0 errors.
- Stage 3 oracle gate: `tools/oracle_stage3.sh` + `tests/test_oracle_stage3_compare.lua` match seed 4660 Normal idle 600, move 480, fire 300, death 1289, death-continue 2165 including full arrays/RNG. New `tests/test_stage3.lua` covers headless smoke and the mock play window.

### Stage 4 + EX/f32/slot fidelity (0.18.0)

- Stage 4 data: ECL 61 subs / 1969 instructions / 404 timeline events / 89 opcodes / 18 spellcards, msg4 4 entries / 49 lines, STD 5 objects / 82 quads / 54 instances / 35 script entries (`暗闇の館 ～ Save the mind.`), `stg4enm`/`stg4bg`/`eff04` (413×407 padded to 512×512, ANM dims updated)/`face08a`/`face08b`, `stage4.ogg`/`boss4.ogg`; starts at 128 power.
- `Sim:exIns`: id 3 `ExInsPatchouliShottypeSetVars` writes `var1/2/3` from the character/shot table; id 12 `ExInsStage4Func12` spawns the enemy bullet pattern 64px out along each active laser angle (including the source mutation of `bulletProps.position`). Fixes Stage 4's `pc out of range in sub 39` error and runs its element phases/spellcards.
- f32/slot fidelity: ECL movement quantizes speed/axis velocity/position to f32 (`sincosmul`/`Enemy::Move`) fixing bounds tangencies; enemy storage mirrors the source 255-slot pool (lowest-free-slot allocation, ascending-slot per-tick scan with per-tick stamps) so stage 4 pattern phases match the oracle. Stage 1–3 oracle traces re-verified unchanged.
- Stage 4 oracle gate: idle 600, move 480, fire 300, death 834, death-continue through tick 1559 (oracle reinit at 1560) all match seed 4660 Normal. `tests/test_stage4.lua` covers headless clear (Normal 22590 ticks; Easy 18741 / Hard 24384 / Lunatic 24424, 0 errors) and the mock play window; 26 test files pass.
- Per-stage TGA names are now `stageN_<sheet>.tga` so stage own sheets no longer overwrite `fx_cloud.tga` etc. (this previously caused stage 1's fx_cloud path to point at stage 4's padded atlas file).

### Stage 5 + paginated text atlas (0.19.0)

- **Data pack 0.8.0:** default stages 1–5. Stage 5 data: ECL 52 subs / 972 instructions / 238 timeline events / 71 opcodes / 8 spellcards, msg5 14 raw scripts (8 unique entries) / 84 lines, STD 4 objects / 49 quads / 145 instances / 97 script entries (`紅い月に瀟洒な従者を`), `stg5enm`/`stg5enm2`/`stg5bg`/`eff05`/`face09a`/`face09b`, BGM `th06_10.wav` → `stage5.ogg`, `th06_11.wav` → `boss5.ogg`; starts at 128 power. Shared text atlas now paginates: 297 cells = 259 on `text.tga` (1024×1024) + 38 on `text2.tga` (1024×512); Stage 5 spellcard names (cells 290–297) and 30 dialogue ops are on page 2.
- **Paginated renderer:** each text cell has a `page`; `src/stage1_play.lua` selects `text` / `text2` / ... per cell and binds a pooled UI texture to each page's `sheets` entry for dialogue lines and spellcard name banners.
- **Stage 5 EX instructions:** `Sim:exIns` id 4 `ExInsStage56Func4` (param<2 spawns particles + sets/clears `isTimeStopped` using the low byte; param>=2 retimes up to 14 large bullets on Easy/Normal or 52 on Hard/Lunatic, setting `spriteOffset=5`, random angle/speed, clearing `var2`) and id 5 `ExInsStage5Func5` (9-bullet ring every `var2 % 9 == 0` with source matrix/trig math, 1 bullet on Easy/Normal or 3 on Hard/Lunatic, sound 7).
- **Source-exact core fixes surfaced by Stage 5:** `EnemyManager::RunEclTimeline` periodic subrank increase (`IncreaseSubrank(100)` every `2400 - livesRemaining*240` frames while no dialogue is active); ItemManager state-2 interpolation/movement and item positions quantised to f32 (fixes an exact item-box boundary tick in the death-continue trace); ECL `AddNormalizeAngle`/`ReduceAngle` use the source f32 `ZUN_PI`/`ZUN_2PI` constants. Stage 1–4 oracle gates re-verified unchanged; Stage 2/Stage 5 long-smoke goldens updated for the periodic subrank RNG shift.
- **Stage 5 oracle gate:** `tools/oracle_stage5.sh` + `tests/test_oracle_stage5_compare.lua` match seed 4660 Normal: idle 600/600, move 480/480, fire 300/300, death 630/630 (physical-hit terminal), death-continue through tick 1668 (oracle GameManager reinit at 1669) including full items/bullets/lasers arrays and RNG.
- **Stage 5 checks:** `tests/test_stage5.lua` covers direct EX id 4/5 behaviour, periodic subrank timing, all-difficulty headless smoke (24000 ticks: Easy 176 spawns / 2997 patterns / clear 23082; Normal 180 / 3124 / 22753; Hard 174 / 3485 / 23271; Lunatic 192 / 3988 / 23155; 4 spellcards, 3 dialogue reads, time stop observed, 0 errors/warnings), mock play window (`STAGE 5 - 紅い月に瀟洒な従者を`, `stage5.ogg`, power 128, msg5 dialogue, page-2 spellcard name drawn from `text2.tga`), and `/fptplay 5`.
- **Known trace-harness limit:** `tools/lua_oracle_trace.lua` uses `autoAdvanceDialogue=true`, which skips MSG_WAIT frames immediately; the oracle plays dialogue scripts for their timed duration (e.g. Stage 5 script 2 pauses the timeline for 240 ticks from tick 3374 to 3614). The five Stage 5 gate traces stop before that first dialogue; a full god-mode trace diverges at the dialogue wait by design until the harness models timed dialogue.

### Stage 6 + timed dialogue/oracle parity (0.20.0)

- **Data pack 0.8.0:** default stages 1–6 (no schema change). Shared text atlas: 390 cells = 259 on `text.tga` (1024×1024) + 131 on `text2.tga` (1024×512). Stage 6 data: ECL 46 subs / 1158 instructions / 139 timeline events / 75 opcodes / 11 spellcards, msg6 13 raw scripts (6 unique entries) / 81 lines, STD 3 objects / 18 quads / 19 instances / 15 script entries (`エリュシオンに血の雨`), `stg6enm`/`stg6enm2`/`stg6bg`/`eff05`, stage faces `face09b` (A, 2 sprites), `face10a` (B, 1 sprite), `face10b` (C, 1 sprite), `stage6.ogg`/`boss6.ogg` (th06_12/13); starts at 128 power. Stage 6 spellcard names (cells 380–390) and 343 dialogue ops use page 2.
- **Stage 6 EX instructions:** `Sim:exIns` id 6 (angle sweep + periodic effect-19 particles; first spawn at timer current 8 with 7 RNG draws), id 7 (48-laser double ring, Normal 28×112 / Hard-Lunatic 20×440; attackType 1 bullet mode), id 8 (large bullets → slow state-8 ball replacements), id 9 (distance-angled acceleration for stationary small bullets), id 10 (bomb-driven anm/interaction suppress/restore, shares id 6), id 11 (random-angle acceleration); `EX_INS_REPEAT` callbacks persist across callbacks/interrupts.
- **Timed dialogue and results:** `Sim:updateTimedDialogue` implements `GuiImpl::RunMsg` (timer, timed WAIT pauses, ECLRESUME ignore counter, STAGERESULTS, STAGEEND) and `tools/lua_oracle_trace.lua` now uses it, enabling full-stage oracle traces across dialogue waits. `MSG_OPCODE_STAGERESULTS` applies the source stage-clear bonus formula on the next tick (Stage 6+ lives/bombs bonus and `extraLives = -1`), also wired into the play window.
- **Source-exact fixes surfaced by full traces:** timeline op 11 is `PLAYER_POWER` and op 12 is `BOSS_WAIT` (previously swapped; timeline now freezes at boss waits); `EnemyManager::bosses[]` pointers and `g_Gui.bossPresent` are separate (pointers clear only on `BOSS_SET(-1)`); `BulletManager::DespawnBullets` adds its escalating bullet bonus; death mode 3 leaves the enemy interactable (damage/score pass continues) and does not add boss score or retire it, allowing the script's later `ENEMY_LIFE_SET 0` to trigger mode 0 (score/drop/terminal despawn); `CallEclSub` preserves `funcSetFunc`.
- **Oracle parity:** `tools/oracle_stage6.sh` + `tests/test_oracle_stage6_compare.lua` match seed 4660 Normal idle 600, move 480, fire 300, death 803, death-continue through tick 1851 (reinit 1852). Full god-mode `--auto-shoot` traces generated in `/tmp` with the timed harness also match Stage 6 Normal through tick 30770 (all compared fields incl. full arrays, max bullet position error 0.00769, covering EX ids 4/6/7/8/9/10) and Stage 6 Hard through tick 27244 (covering EX id 11; a near-boundary bullet despawn drift appears at tick 27245 at x≈392). Stage 1–5 gates still match.
- **Stage 6 checks:** new `tests/test_stage6.lua` covers direct EX id 6/10/7/8/9/11 behaviour, timed-dialogue freeze/release, stage-results bonus, all-difficulty 30000-tick headless smoke (Easy 546 spawns / 5184 patterns / clear 18984; Normal 306 / 4948 / 16849; Hard 426 / 6178 / 18120; Lunatic 426 / 7574 / 18121; 6 spellcards, 3 dialogue reads, 0 errors/warnings, EX id 11 on Hard/Lunatic) and mock play window (`STAGE 6 - エリュシオンに血の雨`, `stage6.ogg`, power 128, page-2 dialogue/spellcard text from `text2.tga`, `face_stage_c` portrait switch, `/fptplay 6`). Stage selector/list tests updated to 6 stages; all tests use the source-correct Stage 1/2/3/4/5 smoke goldens after the timeline/boss/death fixes; 30 test files pass.

### Stage 7 / Extra + 3-page text atlas (0.21.0)

- **Data pack 0.8.0:** default stages 1–7 (no schema change). Shared text atlas: 567 cells = 259 on `text.tga` (1024×1024) + 275 on `text2.tga` (1024×1024) + 33 on `text3.tga` (1024×512). Stage 7 data: ECL 70 subs / 2238 instructions / 351 timeline events / 91 opcodes / 13 spellcards, msg7 13 raw scripts (6 unique entries) / 167 lines, STD 4 objects / 49 quads / 145 instances / 97 script entries (`東方紅魔狂　～ Sister of Scarlet`), `stg7enm`/`stg7enm2`/`stg7bg`/`eff04` (padded 512×512), stage faces `face08a` (A, 2 sprites), `face12a` (B), `face12b` (C), plus `face12c` (`face_stage_alt_a`) and `eff07` (`effects_alt`/`fx_cloud_alt`) for the msg 0/10 reload, `stage7.ogg`/`boss7.ogg` (th06_14/15); starts at 128 power. Stage 7 spellcard names (cells 555–567) and 20 dialogue ops use page 3; Reimu dialogue scripts 0/1/2 use page 2. Stage 1–6 merged sheet counts grew by 1 for the shared third text page.
- **Stage 7 EX instructions:** `Sim:exIns` id 13 `ExInsStageXFunc13` (every 6th call fires numPatterns bullets around (192,224) with context float2/float3/float1 and f32 angles, preserving copied shooter z/props), id 14 `ExInsStageXFunc14` (spawns along active enemy lasers every 48px while endOffset > offset; var3 counts active lasers), id 15 `ExInsStageXFunc15` (stationary small bullets within 64px of a large >=30px bullet gain exFlags 0x10, speed 0.01, 120-tick timer, mirrored angle and +1 spriteOffset; calls id 10; var3 counts large bullets), id 16 `ExInsStageXFunc16` (param 0 writes float3 = 2 - life/6000 and var5 = life*240/6000+40; param 1 picks f32 block centres float2/float3 from RNG; bossTimer >= 7200 clamps life to 0). EX_INS_REPEAT id 15 drives the repeated bullet-conversion callback.
- **Extra difficulty and presentation:** `Sim.New` forces difficulty 4 (Extra) for stageId >= 7, matching `GameManager::RegisterChain`'s `currentStage >= 6` rule (rank clamps 14..18, `extraLives = 4`, stage-results bonus ×2). The oracle trace keeps the CLI `--difficulty` in its scope while simulating Extra internally. Play window menu/HUD/pause/game-over/clear labels show `Extra` for Stage 7. `GuiImpl::MsgRead`'s stage 7 msg 0/10 reload is modeled: face A switches persistently from face08a to face12c and effects switch from eff04 to eff07 (spellcard cloud draws `fx_cloud_alt`, fixing `drawTiled`'s missing file-key argument so the cloud actually renders). Spellcard portraits resolve through face_stage_alt_a after the reload; page-3 text is drawn from `text3.tga`.
- **Stage 7 oracle parity:** new `tools/oracle_stage7.sh` + `tests/test_oracle_stage7_compare.lua` match seed 4660 Extra (CLI `--difficulty 1`) idle 600-requested (573 rows, physical hit), move 480, fire 300, death 573, death-continue through tick 1207 (oracle GameManager reinit at 1208) with full arrays/RNG. A full god-mode `--auto-shoot` timed trace matches every compared field through STAGEEND tick 62460 with 13 spellcards and final score 144,238,770: max bullet error stays below 0.0087 through tick 50000, a single long-lived bullet crosses 0.01 at tick 53244 (max ~0.0137 by exit) — float accumulation near tolerance, all counts/state/player/RNG/score/items/lasers still match. All Stage 1–6 gates remain green.
- **Stage 7 checks:** new `tests/test_stage7.lua` covers direct EX 13/14/15/16 behaviour, forced Extra difficulty/rank bounds, Extra results bonus, 4×38000-tick headless smoke (all CLI difficulty args force Extra; clear tick 37727, 506 spawns, 8877 patterns, 13 spellcards, 3 dialogue reads, 0 errors/warnings, EX ids 6/10/13/14/15/16) and mock play window (`STAGE 7 - SISTER OF SCARLET`, HUD `Extra - ReimuA`, `stage7.ogg`, power 128, page-2 script 2 dialogue, msg 0 face12c/eff07 reload, page-3 spellcard name from `text3.tga`, `fx_cloud_alt` cloud, `face_stage_alt_a` portrait, `/fptplay 7`). Data/view/selector tests updated for 7 stages and 3 text pages; 32 test files pass.

### Stage 1/2 EX instructions 0/1/2 (0.23.0)

- **EX id 0 `ExInsCirnoRainbowBallJank`:** spawns white particle effect 12 at the enemy and marks every bullet whose state is not 0/5 with `spriteOffset = 15`. Param 0 freezes bullets (speed/velocity 0); param 1 gives them `exFlags 0x10`, a 220-tick acceleration timer and a 0.01 acceleration at a random angle (one source-exact f32 RNG float per active bullet). Stage 2's Cirno fight calls it with params 0 and 1.
- **EX id 1 `ExInsShootAtRandomArea`:** converts the i32 param to f32 and spawns the enemy's current bullet pattern at a random point in a param × 0.75·param box relative to the enemy, preserving z from enemy+shootOffset and mutating `bulletProps.position` (2 f32 RNG floats). Stage 2 calls it with param 128.
- **EX id 2 `ExInsShootStarPattern`:** EX_INS_REPEAT star fan callback with per-sim static coordinates/6-angle table, `var2 >= var3` clearing `funcSetFunc`, 30-call table shifts, 6-call 5-bullet interpolated volleys using `float3` radius and per-bullet f32 speed in `speed2` with `speed1` restore, and SFX 22. No imported stage calls it; it is implemented and unit-tested.
- **Validation:** the Stage 2 gate traces end before the first EX call (tick ~11020) and remain green. A 17,000-tick Stage 2 Normal god-mode `--auto-shoot` stay trace against the oracle matches all compared fields including full bullet arrays and RNG. Stage 2 Normal 17k smoke is 282 spawns / 922 patterns / 3 spellcards / clear tick 14730; Easy 334/635/2 spellcards/clear 11921, Hard 282/828/3/14172, Lunatic 331/830/3/13968. `tests/test_stage1_ex012.lua` covers direct EX 0/1/2 behavior and `EX_INS_REPEAT` integration; 33 test files passed at 0.23.0 (34 after 0.24.0).

### Sprite/loading fixes (0.24.0)

- **Texture loading:** all active-stage sheets are warmed at menu/open and common per-layer/sheet texture pools are pre-created for the stage, so WoW's async TGA loads happen while the menu is shown rather than mid-game. Switching stages rebinds existing pooled textures to the new stage's sheet paths (previously `layer:sheet` pools kept drawing the old stage's TGA).
- **Boss/enemy ANM accuracy:** enemy scripts resolve by actual file membership (`stgNenm.anm` vs `stgNenm2.anm`, fixing Stage 6's 128..138 scripts), signed `ANM_SET_POSES` drives the source default/left/right/far-left/far-right pose scripts from `axisSpeed.x`, invisible enemies are skipped, slots use `SET_AUTO_ROTATE` while the primary uses `ANM_FLAG_ROTATION`, and bullets draw with the effective `spriteOffset` (ECL colour + EX id 0/4/9/11/15 overrides).
- **Player/visual clock:** presentation events carry `gameTick` and visuals advance on game ticks, not `timelineTime` (which freezes during `BOSS_WAIT`/dialogue). Player walk animation/flip, pose scripts, bullet spawn VMs, particles and SFX keep running during boss fights, and the player sprite anchor always follows the live logical position.

### Shot types and difficulty selection (0.25.0)

- **Shot tables:** all 9 power levels per character/shot (ReimuA, ReimuB, MarisaA, MarisaB) transcribed from `BulletData.cpp`. ReimuB fires straight persuasion needles (script 66, tall 12×40 hitbox, speed 22); MarisaA fires accelerating type-2 missiles (0.3 downward acceleration per tick, damage quarters on each hit, state grows to 32/42/48/48 px and stays active through a 20-tick collision script); MarisaB fires two long-lived orb lasers (scripts 69–71, per-orb `laserTimer` cadences 120–330, beam position/scale recomputed from the orb each tick, 60-tick fade, per-tick multi-enemy damage). Collision animation cues use `spriteScript + 0x20` (96–100). Character speeds: Reimu 4 / 2 focused, Marisa 5 / 2.5 focused.
- **Bombs:** ReimuB (140 ticks, 4 sweeping screen-wide beams on odd ticks), MarisaA (250 ticks, 8 radial 128×128 stars except every 3rd tick), MarisaB (300 ticks, full-width Master Spark to the player's y except every 4th tick, 30% move speed while active) and ReimuA's 300-tick homing projectiles; all remove items at activation and cancel bullets in their bomb regions.
- **Selectors/persistence:** `< Shot >` and `< Diff >` in the play menu/overlay, saved in `FlightpathTouhouDB.play.character`/`.shot`/`.difficulty` (default ReimuA/Normal) and restored on boot; `/fpttouhou shot|character|difficulty` commands; HUD/card labels show `Difficulty - Shot`; Stage 7 locks the difficulty selector to Extra. Marisa uses `player_marisa` and `face_chara_m_a/b/c` sheets (data pack 0.8.1); the play window renders player shots and bombs through the character's ANM scripts and prewarms the new shared pools.
- **Validation:** `tools/lua_oracle_trace.lua` accepts `--character`/`--shot-type`; `tools/oracle_shots.sh` compares 2000-tick Stage 1 Normal god-mode held-fire traces for all four shots against the headless oracle (all match on every compared field); all Stage 1–7 gates stay green; `tests/test_shot_types.lua` covers tables, bullets, lasers, bombs, selectors, commands, persistence/restore and play rendering.

### Practice mode and Extra unlock (0.27.0)

- **Practice button:** the menu/overlay shows `Practice: Off` / `Practice: On` for Stages 1–6 (`Practice: N/A`, disabled on Stage 7/Extra). Toggling it (or `/fpttouhou practice on|off`) changes the Start label to `Start Practice Stage N`, marks the HUD/menu/pause/game-over cards as Practice, and starts the selected stage/difficulty/shot. Practice uses the same source start-power quirks (Stage 1 0, Stage 2 64, Stage 3+ 128).
- **No run save in practice:** practice runs never write or clear `FlightpathTouhouDB.play.save` at start, pause, 300-tick checkpoints, landing, close, game-over or clear, and leave any existing campaign save untouched. Resume Run leaves practice mode and restores the saved run. Practice clear cards show `STAGE N PRACTICE CLEAR`, state that no saved run was changed, and do not unlock Extra. Landing during a practice run logs `practice run; no run saved`.
- **Extra locked by default:** `FlightpathTouhouDB.play.extraUnlocked` is a plain boolean defaulting to `false`. While locked the selector cycles Stages 1–6 (`Stage N of 6 - Name`), Stage 7 is rejected by the selector, `Play.SetStage(7)`, `/fpttouhou stage 7` and `/fptplay 7` with a clear locked message, and a stale saved selection of Stage 7 falls back to Stage 1 on boot. Clearing **Stage 6 on Normal, Hard or Lunatic** (without continues; Easy and practice clears do not count) sets the flag and the clear card announces `Extra stage unlocked!`; `/fpttouhou extra unlock|lock|status` shows or changes it manually. Unlocking reveals Stage 7 in the selector (`Stage N of 7 - Name`); Stage 7 still always runs Extra difficulty/rank/lives and practice is unavailable there.
- **Tests:** new `tests/test_practice_extra.lua` covers the above plus SavedVariables sanitization/plain-data checks, flight landing, and boot persistence; 38 test files pass and the simulation/oracle/data pack are unchanged.

### Score files (0.28.0)

- **Storage:** `src/scores.lua` (`T.Scores`) keeps plain data in `FlightpathTouhouDB.play.scores` (version 1): `playerName` (default `Player`, max 8 chars), `high[shot][difficulty]` persisted top-10 entries `{score, stage, name}` for ReimuA/ReimuB/MarisaA/MarisaB × Easy/Normal/Hard/Lunatic/Extra, and `pscr[shot][stage][difficulty]` stage bests for Stages 1–6 × Easy–Lunatic. Displayed top-10 lists merge persisted entries with the source placeholder slots (1,000,000 down to 100,000 in 100,000 steps, `Nanashi `, stage 1). `Scores.Ensure()` validates/sanitizes on boot: bad types/scores, functions, unknown fields, invalid stages/names and future versions are dropped/coerced/reset, and SavedVariables remain plain data.
- **Insertion and recording:** `AddHighScore` follows source `LinkScore` ordering (a new score ranks before equal existing entries; rank 1 is best; rank ≥ 11 is rejected; persisted storage is capped to the top-10 real entries). At stage clear or game over a campaign run updates the matching high-score table and the stage practice best; a practice run updates only the stage practice best and never inserts a high score (matching the source practice result-screen path). Stage 7/Extra records into the Extra table and has no `pscr`. A practice run's HUD `High` value comes from `pscr` (0 until set), matching the source practice high-score quirk.
- **Display/commands:** HUD adds `High <score>` (menu selection high or practice best; gameplay uses `sim.highScore` initialized from the score table and updated by score smoothing). The menu description shows the current selection's `High score (Difficulty - Shot)` and `Practice best Stage N (Difficulty - Shot)`; clear/game-over cards show `High score`, `New high score! Rank #N - score (name)`, `Stage best`, or `Practice best ... (new practice best!)`. `/fpttouhou scores [shot] [difficulty|clear]` prints the top 10 + practice best or clears records; `/fpttouhou name [name]` shows/sets the player name. Because the port runs one stage standalone, records commit at each stage clear/game over; there is no on-screen high-score name keyboard.
- **Tests:** new `tests/test_scores.lua` covers defaults, insertion/ties/rank/cap, practice vs campaign recording, pscr, sanitization/persistence, menu/HUD/card display, commands and boot corruption; 39 test files pass and the simulation/oracle/data pack are unchanged.

### Replays (0.29.0)

- **Storage/validation:** `src/replay.lua` (`T.Replay`) stores plain data at `FlightpathTouhouDB.play.replays` (version 1, `records` newest last, capped to 5). Each record has `version`, `stage`, `difficulty` 0–4 (Stage 7 requires Extra), `character`, `shot`, `seed` 0–65535, `practice`, `ticks`, compressed input `runs` (`{t, m}`, strictly increasing ticks, mask 0–127), `advances` (strictly increasing dialogue-advance ticks), optional `restore` snapshot (score/lives/bombs/power), `score`, `reason` (`clear|gameover|closed|stopped|unknown`) and `savedAt`. `Replay.Validate` rejects non-plain data (functions/metatables/cycles), future versions, invalid types/ranges and non-increasing lists; `Replay.Ensure` sanitizes/rebuilds the table on boot and drops corrupt records.
- **Recording/playback:** a live run starts a recorder in `newSimulation`; every simulation step records the encoded input mask only when it changes, dialogue dismissal records the frozen simulation tick, and clear/game-over/close commits the record via `SU.commitReplay`. `Play.StartReplay` restores the record's stage/difficulty/character/shot/seed (and resume snapshot) and feeds `Replay.InputAt`/`Replay.PopAdvance` each tick; playback returns to the menu with a `REPLAY FINISHED` card and `Play._GetReplayResult()`. Playback suppresses run saves, score recording, replay recording and Extra unlocks. `Play.IsReplay/IsRecordingReplay/StopReplay/StartReplay/GetLastReplay/DescribeReplay/OpenReplays/CloseReplays/IsReplaysOpen/RefreshReplays` and a footer **Replays** button/panel (Play Replay, Clear All, Back, `<`/`>`) expose it in the UI.
- **Commands/docs/tests:** `/fpttouhou replay [list|play [N]|info [N]|stop|clear]` and `/fpttouhou replays`; help updated. New `tests/test_replays.lua` (40th test file) covers input masks, recorder compression, validation/plain-data rejection, DB cap/ordering/sanitization, live recording + exact tick-by-tick playback parity (player/score/lives/bombs/power/RNG/shots), no save/score/Extra side effects, Replays panel and commands, dialogue-advance recording/playback, game-over and stage-clear replay endings, resumed-run restore snapshot replay, and empty/clear states. Simulation/oracle/data pack (0.8.1) are unchanged; all Stage 1–7 oracle gates and four-shot traces remain green; version bumped to 0.29.0; release zip `../dist/FlightpathTouhou-0.29.0.zip`.

### Reference oracle (updated 0.23.0)

`tools/oracle_setup.sh` builds the pinned public headless runtime (`N0zoM1z0/th06-headless` @ `008cda4f4a2a93202e8f115f4bf10e3f8cb8dd10`) under `/tmp/fptouhou` and prepares a run directory from the user's own Japanese 1.02h zip plus a `msgothic.ttc` font. `tools/oracle_stage1.sh` generates deterministic Stage 1 traces (idle, move+shoot, fire, death, death-continue) into `local/generated/oracle/`, runs the Lua port (`tools/lua_oracle_trace.lua`) with the same seed/actions and compares tick-by-tick with `tools/oracle_compare.py` (player, score/resources, RNG seed/generation, and the full items/bullets/lasers arrays with float tolerance).

The headless oracle seeds `g_Rng` at startup and consumes 2048 fixed RNG steps before stage registration; `EnemyManager::AddedCallback` then consumes 2 more for the random-item counters (mod 3 / mod 8), which `Sim.New` reproduces. Current comparison status: **all Stages 1–7 gate traces match** — Stage 1 idle 600/move 480/fire 300/death 924/death-continue 2358, Stage 2 (1909), Stage 3 (2165), Stage 4 (1559), Stage 5 (1668), Stage 6 (death 803, death-continue through tick 1851 before reinit at 1852) and Stage 7 (Extra; death 573, death-continue through tick 1207 before reinit at 1208), including RNG and full items/bullets/lasers arrays. The timed-dialogue harness models dialogue waits and stage results for full-stage traces. `tests/test_oracle_compare.lua` runs the comparison when the optional oracle traces exist locally (skips otherwise). Traces stay under `local/generated/oracle/` and are never packaged.

## Music (0.7.0)

The importer now also converts the two Stage 1 BGM WAVs from your own copy:

- `bgm/th06_02.wav` → `FlightpathTouhou_Data/snd/stage1.ogg` (stage theme)
- `bgm/th06_03.wav` → `FlightpathTouhou_Data/snd/boss1.ogg` (boss theme)

This needs `ffmpeg` with an Ogg Vorbis encoder on `PATH` (or pass `--ffmpeg <path>` to the importer). Data pack 0.8.0 includes per-stage `audio.stage` / `audio.boss` (`stage1.ogg`/`boss1.ogg` … `stage7.ogg`/`boss7.ogg`), shared `audio.sfx[0..31]` (26 gain-adjusted OGG SFX files) and the paginated shared text atlas (`text.tga` + `text2.tga` + `text3.tga`).

Playback uses WoW's `PlayMusic` channel (the only looping, gapless addon music path): the stage theme starts with **Start Stage 1**, switches to the boss theme while a boss is present, switches back when it clears, and stops on pause, game over, stage clear or close. Because `PlayMusic` cannot resume mid-track, resuming restarts the current stage/boss theme. If the pack has no audio or playback fails, gameplay continues and one chat warning is printed. Sound effects play through `PlaySoundFile(..., "SFX")` with per-tick dedupe/3-cue limits mirroring `SoundPlayer::PlaySoundByIdx`; the game's SFX volume slider controls loudness.

**Private data:** `local/generated/FlightpathTouhou_Data` and anything copied into the game client are derived from the original game. They are not part of the addon release zip and must not be redistributed. The addon source, generated textures under `tex/` and benchmark remain original; the release script never includes `local/`.

## Run the benchmark

- Click **Run suite** or type `/fptbench run`. The full suite has eight scenarios and takes about 45 seconds.
- **Quick** (`/fptbench quick`) runs the baselines, 250/640 additive and 640 alpha with a shorter warm-up and run. It takes about 15 seconds.
- Do not alt-tab, enter combat, open a loading screen or close the window while it is measuring. A long hitch aborts the run and keeps any scenarios that already completed.
- After a run, type `/reload` or log out so WoW writes `SavedVariables` to disk.

Run it in a quiet spot where the normal game runs comfortably above 60 fps. Check **Max Foreground FPS** in the game's graphics settings: if it is 60 or lower, the benchmark cannot show headroom above that cap. Set it to at least 120 (or uncapped) for the test if possible. The report prints `maxFPS`, `maxFPSForeground` and `vsync`.

### What the window draws

The benchmark window contains a fixed **640 × 480** game view:

- **Sprites:** a pool of 640 textures (32 × 32 UI units), all created at startup and shown or hidden by count. Each loaded scenario shows only its count. Sprites move every frame and wrap around the view.
- **Atlas:** one 512 × 512 procedural texture, 8 × 8 cells. One eighth of the sprites change atlas cell (`SetTexCoord`) each frame, simulating animated effects.
- **Blend:** additive scenarios use `SetBlendMode("ADD")`; `alpha-640` uses `SetBlendMode("BLEND")`, the client's normal alpha mode. (`"ALPHA"` is not accepted by WoW Forever.) The benchmark verifies the mode with `GetBlendMode` when available. A rejected mode is flagged `(blend rejected - INVALID)` instead of silently keeping the previous blend.
- **Background:** a full-view stretched backdrop plus 6 moving translucent pattern quads (also texture draws, also updated every frame).
- **HUD:** 3 colour bars and 6 text regions. Two score labels change five times per second while a scenario is running, like a live game HUD.

### Scenarios

| Scenario | Sprites | View / blend | Purpose |
| --- | ---: | --- | --- |
| `bare-0` | 0 | View hidden, no background/HUD work | Raw client frame rate with only the benchmark driver and footer alive |
| `base-0` | 0 | View shown, background + live HUD | Loaded-window baseline; every other scenario is compared to it |
| `add-100` | 100 | View, `ADD` | Low bullet count |
| `add-250` | 250 | View, `ADD` | Typical moderate load |
| `add-400` | 400 | View, `ADD` | Heavy normal/hard load |
| `add-640` | 640 | View, `ADD` | Original bullet cap, additive bullets |
| `alpha-640` | 640 | View, `BLEND` | Cap with alpha-blended sprites |
| `base-0-end` | 0 | View shown, background + live HUD | Repeat of the baseline to expose slowdown or drift during the suite |

The full suite uses a 1.25 s warm-up and a 4 s measure window per scenario, with a 0.25–0.5 s settle delay between scenarios. Quick uses a 0.6 s warm-up, 2 s measure, and omits `add-100`, `add-400` and `base-0-end`. Only the measure window is reported. The 640 figure is the original game's bullet cap; 640 is also the pool size.

## Reading the result

At the end of a run the report is printed to chat and saved to `FlightpathTouhouDB.bench.last` (and a five-entry history). Each scenario line looks like:

```text
add-640: 60.0 fps | p50/p95/p99/max 16.67/16.72/16.90/17.30 ms | >20ms 0, >33ms 0 | vs base-0: p50 +0.40 ms, -1.4 fps | cpu avg/p95/max 0.38/0.51/0.80 ms | 240 frames, 12040 texcoord
```

- **fps** is `frames / summed frame intervals`. Frame intervals come from WoW's `OnUpdate` elapsed time.
- **p50/p95/p99/max** are nearest-rank percentiles of frame intervals in milliseconds. A 60 Hz frame is 16.67 ms.
- **>20ms / >33ms** count frames slower than 20 ms (below 50 fps) and 33.4 ms (below 30 fps).
- **vs base-0** is the scenario's p50 frame time and FPS minus the `base-0` measurement. It is omitted on the `base-0` line itself. `base-0-end` shows how much the baseline drifted by the end of the suite; `bare-0` shows the fixed cost of the view/background/HUD.
- **cpu avg/p95/max** is the time spent inside the benchmark's own sprite, background and HUD update, measured with `debugprofilestop()` around that work. It excludes the UI frame footer and WoW's own frame commit. Use frame intervals as the player-visible result; CPU time tells you whether the Lua/draw-call side is the bottleneck.
- **texcoord** is the number of atlas-coordinate changes during the measure window.
- **blend rejected - INVALID** means the requested blend mode was not accepted; that scenario's numbers are not usable as a blend test.

The header records screen size, UI dimensions, effective UI scale, `maxFPS`, `maxFPSForeground` and `vsync`. The config line records view size, pool size, warmup, measure duration and churn.

### Sending the result back

Either paste the output of:

```text
/fptbench export
```

or provide the SavedVariables file after `/reload` or logout:

```text
World of Warcraft/_forever_/WTF/Account/<ACCOUNT>/SavedVariables/FlightpathTouhouDB.lua
```

`/fptbench export` prints compact `FPTBENCH|...` lines: header, client, config, then one per completed scenario. The SavedVariables copy is the full report.

### How the result is used

| Observation | Consequence for the port |
| --- | --- |
| `bare-0` and `base-0` both comfortably above 60 fps, and `add-640`/`alpha-640` still hold 60 with few slow frames | Proceed with a 640 × 480, 60 fps target for all bullet loads. |
| Baselines sit around 45–50 fps, far below the FPS cap | The client itself is the ceiling in this setup. Fix the test environment (scene, graphics settings, other addons), or plan a 30 fps visual cadence with a 60 Hz simulation. |
| `base-0` is comfortably above 60, `add-250`/`add-400` hold, `add-640` drops below | Build the game but plan a lower-load mode for Lunatic/Extra (fewer effect sprites, optional 30 fps visual cadence). |
| `base-0` is above 60 but even `add-100`/`add-250` lose most of the headroom | Revisit the renderer approach before porting every stage. |

The final call will also use the actual per-frame bullet counts measured from the game's stage scripts, not only the 640 worst case.

## Commands

Stage 1 commands accept `/fpttouhou`; `/fptt` is an alias.

| Command | Effect |
| --- | --- |
| `/fpttouhou` | Show or hide the Stage 1 import-check window |
| `/fpttouhou play` | Open the playable Stage 1 window |
| `/fptplay` | Toggle the playable Stage 1 window |
| `/fpttouhou open` / `close` | Explicitly show or hide it |
| `/fpttouhou autoopen on\|off\|status` | Open the play card automatically when a taxi flight starts |
| `/fpttouhou autoclose on\|off\|status` | Close on landing (on, run saved) or leave the paused card open (off) |
| `/fpttouhou music on\|off\|status` | Toggle stage/boss BGM (persisted; same as Settings panel) |
| `/fpttouhou sfx on\|off\|status` | Toggle sound effects (persisted; same as Settings panel) |
| `/fpttouhou settings` | Open the Settings panel (toggles + key remapping) |
| `/fpttouhou key [action] [key]` | Show bindings or remap `up/down/left/right/shoot/bomb/focus/pause` (e.g. `key shoot j`, `key focus rctrl`) |
| `/fpttouhou save [clear\|discard]` | Show the saved stage-start run summary or clear it |
| `/fpttouhou resume` | Resume the saved stage-start run |
| `/fpttouhou scores [shot] [difficulty\|clear]` | Show the top-10 high scores + current stage practice best, or clear all score records |
| `/fpttouhou name [name]` | Show or set the high-score player name (1–8 chars, persisted) |
| `/fpttouhou perf [reset]` | Print or reset the deterministic render performance counters (frames, background cells, draw calls, API update counts, pool creation, HUD/footer formatting) |
| `/fpttouhou debug taxi on\|off\|auto` | Simulate takeoff/landing for testing, or return to real `UnitOnTaxi` detection |
| `/fpttouhou status` | Data-pack load state, imported counts and window visibility |
| `/fpttouhou selftest` | Run real Stage 1 Sub0/Sub4 bytecode through the Lua ECL VM and print the result |
| `/fpttouhou simtest` | Run the full Stage 1 timeline + enemy simulation headlessly (16,000 ticks, Normal) and print the result |
| `/fpttouhou shot [reimua\|reimub\|marisaa\|marisab\|a\|b]` | Select character/shot type (persisted; takes effect on start/restart) |
| `/fpttouhou character [reimu\|marisa]` | Select character, keeping the current shot letter |
| `/fpttouhou difficulty [easy\|normal\|hard\|lunatic]` | Select difficulty for Stages 1–6 (Stage 7 is always Extra) |
| `/fpttouhou practice on\|off\|status` | Toggle practice mode for Stages 1–6 (no run saves; clears do not unlock Extra) |
| `/fpttouhou extra [unlock\|lock\|status]` | Show, unlock or lock Stage 7 / Extra (also unlocked by clearing Stage 6 on Normal/Hard/Lunatic) |
| `/fpttouhou combattest` | Run the bullet/player/collision/drop/score checks and print the result |
| `/fpttouhou help` | List Stage 1 commands |

Benchmark commands accept `/fptbench`; `/fptb` is an alias.

| Command | Effect |
| --- | --- |
| `/fptbench` | Show or hide the benchmark window |
| `/fptbench run` | Full eight-scenario suite (same as **Run suite**) |
| `/fptbench quick` | Baselines, 250/640 additive and 640 alpha with shorter timing |
| `/fptbench custom <count> [seconds] [add\|alpha\|blend\|mod]` | One scenario. `count` 0–640, seconds 0.5–20 (default 4), blend default `add`. `count 0` is a loaded baseline with no sprites. `alpha` is an alias for `blend`. Seconds may be omitted when giving a blend: `/fptbench custom 300 alpha`. |
| `/fptbench stop` | Stop a run and keep scenarios that already completed; the report is marked interrupted |
| `/fptbench status` | Phase, active scenario, view size, texture counts, last saved summary |
| `/fptbench report` | Print the last saved report |
| `/fptbench export` | Print compact `FPTBENCH|...` lines for the last saved report |
| `/fptbench close` / `/fptbench hide` | Close the window (also stops a running suite) |
| `/fptbench help` | List commands |

The benchmark is also stopped and marked interrupted on combat, loading screens, logout or closing the window. A frame gap above 0.5 s while running aborts the suite with `frame gap of ...s`. The benchmark view is restored after any abort, including one during `bare-0`.

## Files and saved data

- `FlightpathTouhou.toc` — Interface 16001, SavedVariables `FlightpathTouhouDB`, loads `src/core.lua`, `src/bench.lua`, `src/stage1.lua`, `src/anm.lua`, `src/stage1_bg.lua`, `src/ecl.lua`, `src/stage1_sim.lua`, `src/stage1_combat.lua`, `src/settings.lua`, `src/save.lua`, `src/scores.lua`, `src/replay.lua`, `src/musicroom.lua`, `src/ending.lua`, `src/stage1_play.lua`, `src/flight.lua`, `src/main.lua`.
- `src/core.lua` — namespace, constants, chat printing, percentiles, rounding, plain-data copying.
- `src/bench.lua` — texture pool, background/HUD, scenario state machine, metrics, baseline deltas, report formatting/export.
- `src/stage1.lua` — load-on-demand Stage 1 data-pack loader and import-check window.
- `src/ecl.lua` — Lua 5.1 ECL virtual machine, host interface, decoded-variable handling and self-test.
- `src/stage1_sim.lua` — headless 60 Hz Stage 1 timeline runner, enemy manager, original RNG and simulation self-test.
- `src/stage1_combat.lua` — enemy bullet pool, player movement/bombs/lives for all four shot types (ReimuA/B, MarisaA/B shot tables, needles, accelerating missiles, orb lasers, bombs), collision, damage/death callbacks, items, score and combat self-test.
- `src/stage1_bg.lua` — STD background runtime: camera/facing/fog scripts, object ANM execution, 30° perspective projection with source look-at facing basis, adaptive affine strips/cells for pitched/yawed/3D-rotated quads, swapped UVs, billboards, near-plane clipping and per-quad depth fog factors.
- `src/stage1_play.lua` — playable Stage 1–7 window: renderer pools, layered background with per-quad fog tint, HUD, keyboard capture, 60 Hz loop, cards for menu/pause/game over/clear and dialogue banner.
- `src/settings.lua` — persisted music/SFX/auto-open/auto-close booleans, Extra unlock/practice/ending flags, music-room selection (1–14) and validated keyboard bindings (defaults, alt keys, choices, cycling, labels).
- `src/save.lua` — plain-data stage-start run save validation/migration (`FlightpathTouhouDB.play.save`), snapshot capture and crash-safe read/discard.
- `src/scores.lua` — plain-data score files (`FlightpathTouhouDB.play.scores`): top-10 high scores per shot × difficulty with placeholder slots, per-stage practice bests (`pscr`), sanitization/versioning and `RecordRun`/`HighScoreForRun` helpers.
- `src/replay.lua` — plain-data deterministic replays (`FlightpathTouhouDB.play.replays`): compressed input runs, dialogue advances, optional restore snapshot, validation/sanitization and recording/playback cursors.
- `src/musicroom.lua` — music room catalog derived from imported stage song metadata (14 stage/boss tracks, labels/descriptions marked approximated).
- `src/ending.lua` — original approximate Stage 6 / Extra ending pages (headings, lines, interpolation, approximation note).
- `src/flight.lua` — taxi-flight detection with start debounce, auto-open, combat/loading/death pauses, landing pause/close with saved run and debug taxi override.
- `src/main.lua` — windows, buttons, slash commands, events, SavedVariables handling.
- `tools/extract_stage1.py` — local importer for the user's 1.02h copy; writes the private `FlightpathTouhou_Data` addon (not shipped).
- `tools/oracle_setup.sh`, `tools/oracle_stage1.sh` … `tools/oracle_stage7.sh`, `tools/oracle_shots.sh`, `tools/oracle_compare.py`, `tools/lua_oracle_trace.lua` — deterministic Stage 1–7 and all-shot-type reference-oracle build, trace generation and comparison tooling (oracle and traces live outside the release zip).
- `tex/` — procedural benchmark TGA textures. `tools/make_bench_assets.py` regenerates them byte-for-byte.
- `tests/` — offline mock-WoW harness and test suite. Run `./tests/run.sh` (needs `luajit`, `luac5.1`, `python3`; asset regeneration check also needs Pillow and numpy). Stage 1 tests use `local/generated/FlightpathTouhou_Data` when present and report a skip otherwise; the optional oracle comparison uses `local/generated/oracle/` and also skips when absent.
- `FlightpathTouhouDB.bench.last` — last benchmark report; `FlightpathTouhouDB.bench.history` — up to five reports, oldest removed first.
- `FlightpathTouhouDB.play.scores` — versioned plain-data score records: `high[shot][difficulty]` persisted top-10 entries (`score`, `stage`, `name`), `pscr[shot][stage][difficulty]` stage practice bests, and `playerName`.
- `FlightpathTouhouDB.play.replays` — versioned plain-data replay records: up to 5 recent runs with stage/difficulty/character/shot/seed/practice, compressed per-tick input runs, dialogue-advance ticks, optional resume restore snapshot, final score, reason and timestamp.
- `FlightpathTouhouDB.play.musicRoom` — persisted music room track index (1–14, reset to 1 if invalid); `FlightpathTouhouDB.play.endingStage6` / `.endingExtra` — ending unlock booleans (default false).

The saved report is plain data only (strings, numbers, booleans, nested tables). The addon release contains no original Touhou executable, data, art, music or converted game assets; the private data pack exists only where the user builds it locally.

## Known limits of the benchmark

- FPS cannot exceed WoW's foreground cap or vsync. If the game is capped at or below 60, the test cannot show spare capacity above the cap. That is why `maxFPSForeground`, `vsync`, `bare-0` and `base-0` are reported.
- On a healthy run `bare-0`, `base-0` and `base-0-end` should be close to one another. A big gap between `bare-0` and `base-0` means the fixed view/background/HUD is expensive; a big gap between the two baselines means the machine slowed down during the suite. Rerun in a quieter spot if that happens.
- Real Touhou has a 3D-ish background, alpha-blended sprites, additive bullets, items, HUD, large enemy sprites and text. This test covers the dominant cost (many moving sprite quads plus a modest background and HUD), not every effect. Stage 1 will add a game-specific benchmark and real bullet data once imported.
- Framerate measurements are only as meaningful as the client's base framerate and current scene.
- 0.36.0 adds render performance telemetry and low-allocation drawing: surface `lastRenderStats` per-frame deltas plus `/fpttouhou perf [reset]` for real-client measurements, pooled background cell tables, adaptive error-tolerance background strips/cells with a 256-cell frame budget, cached sprite regions + allocation-free bullet/item drawing, guarded pooled-texture property updates, cached HUD/footer string formatting, and larger pool prewarm. 0.36.0's play window covers Stages 1–7 on Easy/Normal/Hard/Lunatic (Stage 7 Extra, locked until unlocked) with all four shot types, practice mode for Stages 1–6, stage-start run save/restore (`Resume Run`), score files (top-10 high scores per shot × difficulty, practice bests, menu/HUD/card display), deterministic replays (compressed input runs + dialogue advances + restore snapshot; no mid-stage state serialization), the music room (14 derived stage/boss tracks; labels approximated), Stage 6/Extra approximate ending cards, the bomb-name declaration banner (text + portrait for all four shot types, from data pack 0.8.2), the Remilia/Flandre bat-wing trail particles (source-exact velocity/acceleration `Effect_Move` motion, orbit reset, bat-transformation script 165→160 + pose 161 switch) and the Settings panel, and scales the original 640×480 logical view / 656×576 frame to fill 96% of UIParent (larger default window, height/aspect-limited; real-client appearance needs a check); the Stage 1–7 STD background applies the source camera facing/pitch/yaw basis, 3D rotations, 90° swapped pillar UVs and billboards via adaptive affine strips/cells with per-quad depth fog tint (multiplicative; bright fog remains approximate); dialogue/spellcard/bomb-name text is rasterised from a local CJK font at import and bomb/spellcard background bars are colour quads; the msg1.dat duplicate-`textLine 0` quirk is shown on both rows. Text atlas pagination supports all 7 stages (3 pages, 571 cells incl. four bomb names). Stage sheet warming/pool prewarming, the game-tick visual clock, shot tables/bombs via mock/oracle, selector persistence, stage-start save/restore, settings/key remapping, practice mode, Extra unlock, score records, replay recording/playback, music room selection/playback, ending unlock/panel flow, the bomb-name banner, the 0.32.0 menu card layout/visibility/English titles, the 0.33.0 STD facing/3D/billboard/fog math + mock render checks, the 0.34.0 submenu panel visibility/opaque/content-bounds/restore mock checks, the 0.35.0 enemy-tails particle motion/orbit reset/ANM switch mock checks, and the 0.36.0 perf-tuning checks (idempotent steady Render with zero pool/API/text churn, bounded bg cells, adaptive/capped subdivision, dense 300-bullet fast path, HUD/footer cache, perf command) are offline-verified; real-client texture preload timing/appearance, the 0.36.0 measured frame cost (`/fpttouhou perf` numbers), the 0.35.0 bat-wing trail visuals, the 0.34.0 submenu overlay appearance, the 0.33.0 background projection/fog visuals, the 0.32.0 menu card layout/opaque panel/English stage titles, Marisa/ReimuB/MarisaA/MarisaB visuals, all four bomb sprites and banner text/portrait, the Settings/save/practice/Extra/score/Replays/music-room/ending UI still need a user check. The score high-score name is set with `/fpttouhou name` (no on-screen name-entry keyboard), and records commit at stage clear/game over. Stage 7's long god trace shows a single bullet float drift crossing 0.01 at tick 53244 (max ~0.0137 at STAGEEND), same class as the Stage 6 Hard tick 27245 drift; the Stage 2 17k god trace matched exactly.
- Flight integration saves a **stage-start** snapshot on landing/pause/checkpoint/close (score/lives/bombs/power + stage/difficulty/shot/seed); resuming restarts the saved stage from its beginning rather than restoring mid-stage enemy/bullet/ECL positions. Practice runs never write/clear the run save or end a campaign save. A crash, disconnect or reload before the next checkpoint/pause/close may lose up to about 5 seconds of progress; the last written snapshot is validated and incompatible saves are discarded. A non-practice run ends (save cleared) on game over or stage clear.
- Flight detection is a 0.2 s poll of `UnitOnTaxi` with two-sample start debounce, not a hook into flight-timer addons.
- Enemy screen-bounds checks use the primary ANM sprite size when the data pack is loaded (30×30 fairies, 32×48 bosses); headless sims without the pack fall back to 32×32. Lasers/contact/bullets use source hitboxes and are drawn from the real ANM sheets.
- Music playback stops on pause and restarts the current theme on resume (a `PlayMusic` limitation). SFX use `PlaySoundFile`; WoW has no per-sound volume, so the loudest source slot gain per file is baked into the OGG (shared-file secondary slots can differ by up to ~2x from the source mix).
- The local data pack must be regenerated with ffmpeg and a CJK font to obtain the 0.8.2 multi-stage entries (default `--stages 1,2,3,4,5,6,7`, including Marisa's shared `player_marisa`/`face_chara_m_a-c` assets, the shared `bombNames` cells on the third text page `text3.tga` and Stage 7 face12c/eff07 reload assets); an older pack still runs Stage 1 (or Reimu-only content) with the fallback/missing new sheets, and without `bombNames` the bomb banner omits the text/portrait.

## Roadmap

1. **Rendering benchmark** (0.1.x): baselines, additive counts and real alpha blending in the target client. Completed; results recorded in `docs/benchmark-results.md`.
2. **Stage 1 data pipeline** (0.2.0): local extractor, decoded ECL/timeline/dialogue, private sprite-sheet pack and import-check window. Completed as a static check.
3. **ECL virtual machine** (0.3.0): Lua VM for the Stage 1 opcode set, host interface, rank masks, CALL/RET, movement, bullets, lasers, interrupts and self-test. Completed headlessly.
4. **Timeline + enemy manager** (0.4.0): full 231-entry timeline, 187 spawned enemies, RNG/rank interpolation, timers/callbacks and boss cleanup headlessly; verified inside the client with `/fpttouhou simtest`.
5. **Headless combat core** (0.5.0): enemy bullet pool, player movement/focus/bombs/lives, ReimuA shots, hit/graze collision, damage/death callbacks, drops/items and score; verified with `/fpttouhou combattest` and a full-stage combat smoke run.
6. **Playable Stage 1 window** (0.6.0): renderer/HUD, keyboard capture, fixed 60 Hz loop, menu/pause/restart/game-over/clear/dialogue flow. Presentation is simplified.
7. **Boss fix, homing options and music** (0.7.0): four death modes, final-boss revival bar and true death, prompt stage clear, ReimuA homing option pairs, stage/boss BGM via ffmpeg + `PlayMusic`.
8. **Flight integration** (0.8.0): taxi auto-open, combat/loading/death pauses, landing pause/close, autoopen/autoclose settings, debug taxi and logout cleanup. Stage-start save/Resume Run on landing landed in 0.26.0; full mid-stage checkpointing is not implemented.
9. **Player/bomb fidelity + oracle** (0.9.0): full ReimuA power tables and shot timer, option state machine, faithful death/respawn/invulnerability/deathbomb/power penalty, ReimuA bomb regions, and a deterministic headless-th06 reference oracle with tick-by-tick comparisons.
10. **Bullets, items, lasers + full oracle parity** (0.10.0): bullet templates/spawn states/EX flags, particle RNG model, ItemManager items and scoring, 64-slot laser hazards, source drop tables and rank/subrank, with full tick-by-tick oracle parity for the death traces.
11. **Spellcards, contact, callbacks + progression** (0.11.0): spellcard damage scaling/capture/timeout handling, enemy body contact, callback kill-all/bullet clears, ECL drop items, extend lives and score smoothing.
12. **ECL numeric/register fidelity** (0.12.0): raw bit copies, float(varId) encodings, destination-typed math with f32 storage, CALL/callback/interrupt register inheritance, source atan2/normangle semantics.
13. **ANM/STD presentation + SFX** (0.13.0): decoded ANM VM, real bullet/laser/item/enemy/player/particle/orbit/bomb rendering, STD background camera/projection, spellcard cloud background, 26 OGG SFX with source slot/gain mapping.
14. **Dialogue/spellcard text + shot collisions** (0.14.0): msg1.dat VM, face portraits, rendered text atlas, enemy spellcard name/portrait banner, player00 script 96/97 collision animations, ZunColor fog fix; data pack 0.6.0.
15. **Multi-stage pipeline + Stage 2** (0.15.0): data pack 0.7.0 schema 2 with shared+per-stage tables, stage selector commands, Stage 2 playable with its own BGM/faces/enemies/background approximation, Stage 2 oracle parity (5 traces).
16. **Readable text + Stage 3** (0.16.0): native 17px bright text cells with thin shadow (1024-wide atlas), Stage 3 data (ECL/STD/msg3/ANM/BGM), deferred boss-interrupt fix so the real boss/spellcards/clear run, Stage 3 oracle parity (5 traces), mock play window test; data pack 0.7.1.
17. **Text z-order fix + stage selector** (0.17.x): dialogue/spellcard backdrops moved to BACKGROUND so text renders bright above them; in-window `< Prev`/`Next >` stage selector persisted in SavedVariables.
18. **Level-select startup** (0.18.1): the play stage-select menu is now the default window after /reload/login; the data import check remains on `/fpttouhou`.
19. **Stage 4 + EX/f32/slot fidelity** (0.18.0): data pack 0.7.2 (default stages 1–4, 206 text cells, per-stage TGA filenames), Stage 4 EX instructions (Patchouli vars + laser pattern spawns), f32 movement + source slot iteration, Stage 4 oracle parity (5 traces), mock play window test.
20. **Stage 5 + paginated text atlas** (0.19.0): data pack 0.8.0 (default stages 1–5, 297 text cells across `text.tga`+`text2.tga`), Stage 5 EX instructions id 4/5, source-exact periodic subrank + f32 item interpolation + f32 angle constants, Stage 5 oracle parity (5 traces), mock play window test; 28 test files.
21. **Stage 6 + timed dialogue/oracle parity** (0.20.0): data pack 0.8.0 default stages 1–6 (390 text cells on 2 pages), Stage 6 EX ids 6/7/8/9/10/11 (+ shared id 4), timed dialogue/stage-clear results model, source-exact timeline opcode 11/12, boss pointers, DespawnBullets score and death mode 3/0 fixes, Stage 6 oracle gate + full Normal/Hard god-trace parity, all-difficulty smoke, mock play window with `face_stage_c`, 30 test files.
22. **Stage 7 / Extra + 3-page text atlas** (0.21.0): data pack 0.8.0 default stages 1–7 (567 text cells across `text.tga`/`text2.tga`/`text3.tga`), Stage 7 data (70 subs / 2238 instructions / 351 timeline / 91 opcodes / 13 spellcards / 167 lines), EX ids 13/14/15/16, forced Extra difficulty/rank, face12c/eff07 msg 0/10 reloads, Stage 7 oracle gate + full Extra god-trace parity through STAGEEND 62460, 38k-tick Extra smoke and mock play window (page-3 text/cloud/portrait); 32 test files.
23. **Larger default play window** (0.22.0): the play frame auto-scales to fill 96% of UIParent (x1.5 at 1600×900, x1.8 at 1920×1080) while keeping the 640×480 logical layout, hitboxes and click coordinates; refreshes on `UI_SCALE_CHANGED`/`DISPLAY_SIZE_CHANGED` and on open; mock tests cover scale/resize/buttons; no data-pack change.
24. **Stage 1/2 EX 0/1/2** (0.23.0): source-exact `ExInsCirnoRainbowBallJank` (id 0, Stage 2 params 0/1), `ExInsShootAtRandomArea` (id 1, Stage 2 param 128) and `ExInsShootStarPattern` (id 2, unit-tested), source-exact f32 RNG helpers, Stage 2 smoke goldens for all difficulties, a 17k-tick Stage 2 god-mode oracle trace match and `tests/test_stage1_ex012.lua`; all EX ids 0–16 implemented; 33 test files.
25. **Real-client sprite fixes** (0.24.0): stage sheet preloading + pool prewarming, stage-switch texture pool path rebinding, enemy ANM file resolution (`enemies` vs `enemies2`), signed `ANM_SET_POSES` pose scripts, slot auto-rotate vs primary rotation, invisible enemy skip, bullet effective `spriteOffset` rendering, game-tick visual clock (frozen-timeline boss-wait animation/particles/SFX) and `tests/test_play_fixes.lua`; 34 test files.
26. **All four shot types + difficulty selection** (0.25.0): source-exact ReimuB/MarisaA/MarisaB tables (needles, accelerating missiles, orb lasers), all four bombs (ReimuB sweeping beams 140t, MarisaA radial stars 250t, MarisaB Master Spark 300t + 30% move speed), character speeds, selectors/persistence (`FlightpathTouhouDB.play.character/shot/difficulty`), `/fpttouhou shot|character|difficulty`, Marisa `player_marisa` + `face_chara_m_a/b/c` data pack 0.8.1 assets, per-bullet ANM VMs and bomb VMs, `--character/--shot-type` oracle traces; all four shots match 2000-tick Stage 1 oracle fire traces; 36 test files.
27. **Phase F3 stage-start saving + settings** (0.26.0): plain-data versioned `FlightpathTouhouDB.play.save` (stage-start resume with saved seed + score/lives/bombs/power, validation/v0 migration/discard, periodic + pause/landing/close checkpoints, Resume Run menu card), Settings panel (music/SFX/auto-open/auto-close toggles + validated keyboard remapping, HUD hints), commands (`music|sfx|settings|key|save|resume`) and `tests/test_save_settings.lua`; 37 test files pass.
28. **F2 practice mode + Extra unlock** (0.27.0): practice toggle (Stages 1–6, menu button + `/fpttouhou practice on|off|status`), practice runs write/clear no campaign save (including pause/checkpoint/landing/close) and never unlock Extra, practice labels/cards/flight messages, source start-power quirks kept; `FlightpathTouhouDB.play.extraUnlocked` boolean (locked by default), Stage 6 Normal/Hard/Lunatic clear unlocks Extra (Easy and practice do not), `/fpttouhou extra unlock|lock|status`, selector switches between `Stage N of 6`/`Stage N of 7`, locked commands report the lock, Stage 7 still forces Extra and rejects practice; `tests/test_practice_extra.lua`; 38 test files pass.
29. **F2 score files** (0.28.0): `src/scores.lua` plain-data `FlightpathTouhouDB.play.scores` (version 1): top-10 high scores per shot × difficulty seeded with source 1,000,000–100,000 placeholder slots, per-stage practice best `pscr` per shot × Stages 1–6 × Easy–Lunatic, tie/rank/cap rules, campaign clear/game over insertion (`High score`, `New high score! Rank #N`) and practice clear/game over pscr-only updates, practice high score = pscr, menu/HUD/result-card display, `/fpttouhou scores [shot] [difficulty|clear]`, `/fpttouhou name [name]`, boot validation/sanitization, `tests/test_scores.lua`; 39 test files pass.
30. **F2 replays** (0.29.0): `src/replay.lua` plain-data `FlightpathTouhouDB.play.replays` (version 1, up to 5 records): stage/difficulty/character/shot/seed/practice, optional resumed-run restore snapshot, compressed per-tick input runs, dialogue-advance ticks, score/reason/timestamp; validation/plain-data rejection, boot sanitization, auto-commit on clear/game over/close, deterministic tick-exact playback via `Play.StartReplay`/`Replay.InputAt`/`PopAdvance`, replay HUD/card/result, footer Replays panel, `/fpttouhou replay [list|play [N]|info [N]|stop|clear]` and `/fpttouhou replays`; playback writes no save/score/replay/Extra unlock; `tests/test_replays.lua`; 40 test files pass.
31. **F2 menus/music room/endings** (0.30.0): `src/musicroom.lua` 14-track catalog derived from stage song metadata, footer Music panel (selection/play/stop/persisted selection, Music-off gating), `src/ending.lua` original approximate Stage 6/Extra four-page ending cards with unlock flags (`endingStage6`/`endingExtra`), clear-card View Ending button, footer Ending panel and `/fpttouhou musicroom|ending` commands; title/extra-start menu header+badge; `tests/test_music_endings.lua`; 41 test files pass.
32. **F4 bomb-name banner** (0.31.0): `Gui::ShowBombNamePortrait`/`EndPlayerSpellcard` presentation for all four shot types — `text.anm` script 6 bomb-name cell left-aligned with `bombNameBar`, `face` script 1 portrait with source face A/B sprite override, fade/scale/slide/interrupt/hide lifecycle, retrigger per bomb; data pack 0.8.2 extracts the four bomb-name strings from the verified 1.02h exe into `shared.bombNames` + four text cells on `text3.tga` (571 cells total, page 3 37 cells); `tests/test_bomb_banner.lua`; 42 test files pass.
33. **Menu card layout + English stage titles** (0.32.0): opaque card backdrop over hidden HUD/help widgets, fixed non-overlapping description/help box above Start/Close/selectors, fitted/ellipsized stage label between spaced Prev/Next, English display titles for all stages (Stage 5 "An Elegant Servant for the Scarlet Moon", Stage 6 "Rain of Blood over Elysium"; raw `std.stageName` kept in the data pack), menu/music/ending/stats display updates and `tests/test_menu_layout.lua`; 43 test files pass.
34. **F4 STD background facing/3D/billboard/fog** (0.33.0): source `SetupCamera` facing look-at pitch/yaw projection for Stages 1–7, adaptive affine strips/cells for pitched/yawed quads with near-plane 100 clipping, 90° swapped pillar UVs, X→Y→Z 3D rotations, auto-rotate billboards, per-quad depth fog factors + multiplicative vertex-colour fog tint (`lastRenderStats.bgFogged`), bg pool prewarm 288; `tests/test_bg_projection.lua`; 44 test files pass.
35. **Submenu overlay fix** (0.34.0): Settings/Replays/Music/Ending panels hide all main-card widgets, draw opaque content-sized panels centered above the card overlay (Settings 520×460, Replays/Music 620×456, Ending 620×468) with Back/footer-close restoring the exact previous menu/pause/clear card; `tests/test_submenu_layout.lua`; 45 test files pass.
36. **F4 enemy tails** (0.35.0): Remilia/Flandre bat-wing trail (`ExInsBatWingEffect`/`ExInsBatTransformation`, EX ids 6/10) now emits kind-19 `PARTICLE_DIM_SPARK` events with source-exact f32 positions/velocities/acceleration (`GetRandomF32InRange(40)`), the renderer runs the source `Effect_Move` integration and draws deep-blue additive `bullet_fx` script 19 sparks (`lastRenderStats.tailParticles`), invisible enemies reset/fade orbit effects (`sim.orbitResets`/`ResetOrbitEffects`), and a bomb switches the boss primary ANM to `ANM_SCRIPT_ENEMY_END` (enemies2 165) then restores script 160 + pose 161 after 60 ticks; `tests/test_enemy_tails.lua`; 46 test files pass.
37. **F4 real-client performance tuning** (0.36.0): pooled background cell tables, adaptive edge-taper subdivision (never more cells than the old fixed grid) with a 256-cell per-frame budget, allocation-free cached bullet/item drawing, guarded pooled-texture updates, cached HUD/footer formatting, larger pool prewarm (256 bg/bullets, 32/64 bullet_fx), per-frame `lastRenderStats` API/draw deltas, cumulative metrics + `/fpttouhou perf [reset]`; `tests/test_perf_tuning.lua`; 47 test files pass. No data-pack/simulation change; all Stage 1–7 gates and shot traces stay green.
38. **Remaining after 0.36.0 (later/optional):** optional full mid-stage checkpoint save/resume (enemy/bullet/ECL state) if the user wants it beyond stage-start resume; optional additive/bright-fog blending; real-client confirmation + `/fpttouhou perf` measurement of 0.22–0.36 features (deferred to the user).

The target copy found locally has been verified as Japanese 1.02h: `東方紅魔郷.exe`, 512,000 bytes, SHA-256 `9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245`, with six `紅魔郷*.DAT` archives and 17 BGM WAVs. See `docs/target.md`.

## Development handoff (workspace only, not in the addon zip)

- `AGENTS.md` — durable rules for anyone/any agent continuing the port: constraints, environment, architecture, traps and release checklist.
- `HANDOFF.md` — current snapshot, verified facts, the Phase F1 faithful-port plan with concrete fidelity gaps, open questions and a copy-paste start prompt.
- `handoff.sh` — run `./handoff.sh` for a live environment briefing, `./handoff.sh --prompt` for the start prompt, or `./handoff.sh --test` for the offline suite.

## Licence and credits

The addon code and tests are licensed under the **GNU GPL, version 2 or later**; see `LICENSE.txt`. The offline test harness adapts patterns from Flightpath Doom's mock WoW harness. Procedural textures in `tex/` are original to this project. See `NOTICE.md`.

Touhou Project and the Embodiment of Scarlet Devil are by ZUN / Team Shanghai Alice. This is an unofficial personal fan project, not affiliated with or endorsed by ZUN, Team Shanghai Alice or Blizzard Entertainment. Do not distribute the original game or converted game data with this addon.
