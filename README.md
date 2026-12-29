> **Current status: 1.6.0** — a faithful Lua 5.1 port of *Touhou 6: the Embodiment of Scarlet Devil* (Japanese 1.02h) running as a WoW Forever 1.60 addon (Interface 16001), including during taxi flights.
>
> Play Stages 1–7 (and Extra) with all four shot types, Easy–Lunatic difficulties, practice mode, checkpoint saves, named save slots, deterministic replays, in-game Guild/Server leaderboards with replay-backed score verification, music room, real endings, fullscreen mode, a visual 60 Hz frame-lock option, an optional FPS counter and auto-low graphics.
>
> See [CHANGELOG.md](CHANGELOG.md) for every version's changes and measured numbers.

# FlightpathTouhou

A complete, playable bullet-hell game inside World of Warcraft. It runs standalone in its own window at any time, and can also open automatically when you take a taxi flight (auto-pauses for combat, loading screens, death and landing).

**No Touhou game data is included.** The addon code, rendering and rules are here; the original art, music, text and stage data must be generated locally from your own legally owned Japanese Touhou 6 ~ the Embodiment of Scarlet Devil ~ 1.02h copy. Without the data pack only the benchmark and import check work.

## Easy install (no terminal)

You need your own Japanese Touhou 6 1.02h zip (or extracted folder) and World of Warcraft Forever 1.60 with the addon unzipped into `World of Warcraft/_forever_/Interface/AddOns/FlightpathTouhou/`.

The one-click launchers are **not** inside the normal addon zip (CurseForge rejects executable launcher files in mod packages). Download `FlightpathTouhou-<version>-launchers.zip` from the same GitHub release and extract it **over** the installed `Interface/AddOns/FlightpathTouhou/` folder so the launchers merge into the existing addon folder next to `FlightpathTouhou.toc`. CurseForge users install the addon normally (or through the CurseForge client) and can grab `FlightpathTouhou-<version>-launchers.zip` from the GitHub release if they want the one-click wizard; the manual command-line steps below work with the addon zip alone.

Inside that `FlightpathTouhou` folder, double-click the launcher for your system:

- **Windows:** `Install FlightpathTouhou Data.bat`  
  It uses `py` or `python`. If Python is missing, it shows the python.org download link (`https://www.python.org/downloads/`).
- **macOS:** `Install FlightpathTouhou Data.command`  
  The file is executable. If macOS blocks a downloaded file, right-click it and choose **Open** (or run `chmod +x "Install FlightpathTouhou Data.command"` once).
- **Linux:** `install_data.sh` (or run `./install_data.sh`)

The launcher finds your Touhou 6 zip/folder automatically (Downloads, Desktop, Documents, `~/Documents/downloads`) and asks you to pick from a numbered list if there is more than one. It also finds your WoW `Interface/AddOns` folder automatically (Windows Program Files, macOS `/Applications/World of Warcraft/_forever_`, Linux Wine/Proton paths), picks a CJK font and the tools, builds the data pack, and copies `FlightpathTouhou_Data` into `AddOns`. Just press **Enter** to accept each default.

On the easy path it also handles the usual setup automatically:

- Installs **Pillow** to your user Python folder if it is missing.
- Uses **thtk** if present, otherwise a built-in pure-Python Touhou 6 decoder (no thtk build needed).
- Uses **ffmpeg** if present, otherwise downloads a pinned static ffmpeg build for your OS/architecture and verifies its pinned SHA-256 before using it.

When it finishes it prints the exact install path and `Start WoW and enable FlightpathTouhou_Data in the AddOns list`. On errors the launcher pauses/shows a dialog instead of closing immediately. If you prefer the manual command-line steps, they remain below unchanged.

## Install (for WoW players)

### 1. Install the addon

**From CurseForge / a release zip:**

1. Close World of Warcraft.
2. Unzip `FlightpathTouhou-<version>.zip` into:
   `World of Warcraft/_forever_/Interface/AddOns/`
   so that the folder `Interface/AddOns/FlightpathTouhou/` contains `FlightpathTouhou.toc`.
3. Start WoW, open the **AddOns** list on the character screen and enable **Flightpath Touhou**.

The addon zip contains `tools/extract_data.py`, `tools/install_data.py` and `tools/inspect_replay.py` but no one-click launchers (`Install FlightpathTouhou Data.bat`, `Install FlightpathTouhou Data.command`, `install_data.sh`). If you want the wizard, also download `FlightpathTouhou-<version>-launchers.zip` from the GitHub release and extract it over `Interface/AddOns/FlightpathTouhou/` (see **Easy install** above). The manual steps below work with just the addon zip.

Or copy from source:

- Copy the `FlightpathTouhou` folder into `World of Warcraft/_forever_/Interface/AddOns/`.
- Or unzip `dist/FlightpathTouhou-1.6.0.zip` there.

During development you can also skip the zip step entirely by copying/symlinking the repo folder itself into `AddOns/`.

### 2. Generate and install the data pack (one-time, required for gameplay)

Skip this only if you just want to open the benchmark or import check.

You need:
- Your own clean Japanese Touhou 6 EoSD **1.02h** copy (zip, or extracted folder with `東方紅魔郷.exe` and the six `紅魔郷*.DAT` files). The importer checks the exe SHA-256.
- Python 3 with Pillow (`pip install pillow`; numpy is optional, only used for asset self-checks).
- [thtk](https://github.com/thtk/thtk) built from source, so you have `thdat`, `thanm` and `thmsg` (`make` in the thtk build folder, usually `thtk/build`).
- `ffmpeg` with the Ogg Vorbis encoder (for BGM and SFX conversion; errors clearly if missing).
- A CJK font, e.g. `msgothic.ttc` (Windows: `C:\Windows\Fonts\msgothic.ttc`) or Noto Sans CJK.

The extractor ships inside the addon at `Interface/AddOns/FlightpathTouhou/tools/extract_data.py` (also in the GitHub repo). The standalone replay inspection tool ships beside it at `tools/inspect_replay.py` (see **Inspecting exported replays** below).

Linux:

```sh
python3 tools/extract_data.py \
  --zip "$HOME/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip" \
  --out local/generated/FlightpathTouhou_Data \
  --thtk /path/to/thtk/build \
  --stages 1,2,3,4,5,6,7 \
  --font /path/to/msgothic.ttc

cp -a local/generated/FlightpathTouhou_Data \
  "/path/to/World of Warcraft/_forever_/Interface/AddOns/"
```

macOS (Intel or Apple Silicon; the extractor is plain Python 3, cross-platform — only the tool installs and paths differ). One-time dependencies with [Homebrew](https://brew.sh):

```sh
brew install python ffmpeg git
python3 -m pip install --user pillow        # numpy optional
git clone https://github.com/thtk/thtk.git /tmp/thtk && make -C /tmp/thtk   # provides thanm/thdat/thmsg in /tmp/thtk
# CJK font: either install one, e.g.
brew install --cask font-noto-sans-cjk-jp
# or use a system font such as "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc"
```

Then run the extractor (default WoW install is `/Applications/World of Warcraft/_forever_`; if it lives elsewhere, e.g. under `~/Applications`, adjust the `cp` target):

```sh
python3 tools/extract_data.py \
  --zip "$HOME/Downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip" \
  --out local/generated/FlightpathTouhou_Data \
  --thtk /tmp/thtk \
  --stages 1,2,3,4,5,6,7 \
  --font "$HOME/Library/Fonts/NotoSansCJKjp-Regular.otf"

cp -a local/generated/FlightpathTouhou_Data \
  "/Applications/World of Warcraft/_forever_/Interface/AddOns/"
```

If the Noto CJK cask installed the font under `/Library/Fonts` instead of `~/Library/Fonts`, point `--font` there (or at the system Hiragino font). First run on macOS may prompt for folder access to `Downloads`/`Documents`; allow it.

Windows PowerShell (game usually under `C:\Program Files (x86)\World of Warcraft\_forever_`; use `py -3` if `python3` is not on PATH, and `.exe` paths for thtk/ffmpeg):

```powershell
py -3 tools\extract_data.py `
  --zip "$env:USERPROFILE\Downloads\Touhou 6 - The Embodiment of Scarlet Devil.zip" `
  --out local\generated\FlightpathTouhou_Data `
  --thtk C:\path\to\thtk\build `
  --stages 1,2,3,4,5,6,7 `
  --font C:\Windows\Fonts\msgothic.ttc
Copy-Item -Recurse local\generated\FlightpathTouhou_Data `
  "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\"
```

`--stages` defaults to `1,2,3,4,5,6,7`; `--stages all` also works. Use `--game-dir` instead of `--zip` if you already unpacked the game. If your archive/folder contains a thcrap language repo (`thcrap/repos/*/lang_*/th06/*.jdiff` and `thcrap/repos/*/lang_*/stringdefs.js`) the extractor automatically adds normalized dialogue/ending translations plus the four th06 player bomb names from `stringdefs.js` to the private pack; data pack **0.8.7** (schema 2) also imports the real ending scripts/backgrounds/staff-roll sprites/ending BGM from your own copy's `紅魔郷ED.DAT`; use `--tr-dir <dir>` to point at a separate thcrap translations folder, or omit it to build without translations. The generated `FlightpathTouhou_Data` folder must sit beside `FlightpathTouhou` in `Interface/AddOns/`. Re-run it whenever a changelog says the data pack version changed.

### 3. First launch in game

1. Start WoW, log in, and `/reload` if you copied files while in game.
2. Enable both **Flightpath Touhou** and **Flightpath Touhou Stage Data (local)** in the AddOns list if they are not already enabled, then log in.
3. With the data pack present, the stage-select menu opens on login (unless you turned **Open on login** off). Use `/fpttouhou play` or `/fptplay` to toggle the window, `/fpttouhou help` for all commands.
4. Take a taxi flight and the window can open automatically: `/fpttouhou autoopen on|off|status`, `/fpttouhou autoclose on|off|status`.

The standalone window works anywhere; it does not require being on a flight.

## What you get

- **Stages 1–7** plus **Stage 7 / Extra** (unlock by clearing Stage 6 on Normal or harder, or `/fpttouhou extra unlock`), with faithful enemy scripts, bosses, spell cards, dialogue, backgrounds and music.
- **Four shot types:** ReimuA, ReimuB, MarisaA, MarisaB; **Easy / Normal / Hard / Lunatic** (Extra is fixed).
- **Practice mode** (Stages 1–6), **mid-stage checkpoint save/resume**, **8 named save slots**, **top-10 score records**, **deterministic replays**, **Music Room** (14 stage/boss tracks from your own copy), **real Endings** (ending scripts/art/staff roll from your own copy).
- **Leaderboards:** Guild and Server tabs in the Board panel. No external server: clients exchange best scores over WoW addon messages (GUILD messages, or a custom chat channel named `FlightpathTouhou`). Entries can carry a compact deterministic replay so a viewer can watch it and see **verified** (replayed score matches) or **score mismatch**. Only players using the addon in your guild/channel, or cached entries from earlier, appear; all scores are client-reported, so a modified addon can fake its own entries — verification only proves the replay reproduces the score, not who earned it. `/fpttouhou shareboard [on|off]` controls sharing.
- **Fullscreen mode:** `/fpttouhou fullscreen [on|off|toggle]` (alias `/fpttouhou fs`) or the Settings toggle. The 384×448 playfield fills the screen height, centered with a character/info column and a stats column beside it.
- **FPS counter:** `/fpttouhou fps on` (Settings toggle). It measures the Touhou window's own rendered frame rate, not WoW's client FPS.
- **Frame lock 60 Hz:** `/fpttouhou framelock [on|off|toggle|status]` (alias `/fpttouhou fl`) or the **Frame lock 60 Hz** Settings row. Off (default) redraws the playfield on every WoW client frame. On redraws only on frames where the fixed 60 Hz simulation actually ticked, so each visual frame matches a new tick and the render rate stays at 60 Hz on high-refresh displays (a slower display still renders at its own frame rate). Simulation timing, inputs, replays and saves are unchanged in both modes; menus, pause cards, panels and dialogue waiting keep rendering normally.
- **Auto-low graphics:** `/fpttouhou lowgfx on` (Settings toggle) temporarily lowers the WoW graphics-quality preset and the safe visual CVars for both normal and raid profiles while the play window is open, restoring your exact original settings when you close it, turn the option off, log out or `/reload`. `/fpttouhou lowgfx probe` prints what it sees and changes if you need to diagnose.
- **Native gamepad support:** uses WoW: Forever's own `C_GamePad` API (Settings **Gamepad** toggle, `/fpttouhou gamepad ...`), plus a small Low-channel rumble while shooting on any keyboard/mouse/gamepad run. Gamepad input is digital-only and maps to the same simulation bits as the keyboard/mouse, so deterministic replays stay bit-exact. See **Gamepad** below.
- **Localized dialogue, ending, spell card and bomb subtitles:** if your own archive includes a thcrap language patch, the data pack can carry normalized dialogue/ending translations, `spells.js` enemy spell card names and the four th06 bomb names from `stringdefs.js`, shown as an overlay over the Japanese text after a uniform delay (Settings **Subtitles** toggle, `/fpttouhou subtitle ...`, `/fpttouhou locale ...`). See **Subtitles** and **Endings** below.
- **Layered in-game text:** in the compact fullscreen overlay layout the character card no longer covers playfield text — the dialogue box/Japanese lines, enemy spell card / player bomb declaration bars+names and their portraits are rebased into the uncovered playfield strip (scaled down only if needed) on dedicated layers above portraits. Windowed and wide fullscreen layouts keep their original coordinates.
- **Settings in game:** music/SFX, auto-open/auto-close on taxi, open on login, fullscreen, frame lock 60 Hz, FPS counter, auto-low graphics, gamepad + rumble, subtitles, save warnings, leaderboard sharing, key remapping (`/fpttouhou key ...`).
- **SavedVariables data-loss warnings:** WoW writes `FlightpathTouhouDB` to disk only on `/reload`, logout or exit. The addon tracks dirty play data, shows `Unsaved - /reload` in the footer status while dirty (only while the play window is shown), prints one throttled chat reminder per notable event/10 minutes, warns before a cap would overwrite the oldest replay/save slot/high-score/leaderboard entry (naming what will be dropped and suggesting `/reload` first), and estimates the saved size against a configurable limit (`play.saveWarnLimitKB`, default 256 KB, clamped 32–4096; warns at the limit and every +50% beyond it). `/fpttouhou savewarn status` reports dirty state, estimated size, last-flush note and caps counts; toggle with `/fpttouhou savewarn on|off|toggle|limit <KB>` or the **Save warnings: On/Off** row in the Settings panel.

## Controls

| Action | Default key (remappable in Settings) |
| --- | --- |
| Move | Arrows or WASD |
| Shoot (hold) | Z |
| Bomb | X |
| Focus (slow movement) | Left/Right Shift |
| Pause (also releases the keyboard) | Esc or P |
| Dialogue prompt | Z / Enter / Space |
| Board rows | Click a row, then Watch; UP/DOWN select, Enter/Space watch, Esc closes |

Pause opens **Resume / Restart Stage N / Close**. Losing all lives shows **Try Again**; clearing a stage shows the clear card with **Play Again** and ending access where relevant.

## Gamepad

Native gamepad support uses the WoW: Forever 1.60 client's own `C_GamePad` API (Interface 16001) and is **on by default** in the addon (Settings **Gamepad** toggle, `/fpttouhou gamepad on|off|toggle`). It polls the client's mapped device state; it does not require keyboard capture.

**Client requirement:** gamepad support is **OFF by default in the WoW client**. Enable it in WoW's Options / Key Bindings or run `/fpttouhou gamepad enable` once (this explicitly sets the `GamePadEnable` cvar to `1`; a UI reload or client restart may be needed before `C_GamePad.IsEnabled()` reports true). The addon never changes `GamePadEnable` automatically.

| Action | Gamepad mapping (config button names resolved via `C_GamePad.ButtonIndexToConfigName`; both canonical `PAD*` and alias spellings accepted, case-insensitive) |
| --- | --- |
| Move | Left stick (per-axis deadzone, default `0.35`, range `0.10–0.80`) or D-pad `Up`/`PADDUP`, `Right`/`PADDRIGHT`, `Down`/`PADDDOWN`, `Left`/`PADDLEFT` (ORed together; diagonals set both bits) |
| Shoot (hold) | `Face1`/`PAD1` (A) or `RTrigger`/`PADRTRIGGER` |
| Bomb | `Face2`/`PAD2` (B) or `LTrigger`/`PADLTRIGGER` |
| Focus (slow movement) | `Face3`/`PAD3` (X) or `LShoulder`/`PADLSHOULDER` / `RShoulder`/`PADRSHOULDER` |
| Pause (press edge) | `Back`/`PADBACK`, `Forward`/`PADFORWARD` or `System`/`PADSYSTEM` |
| Dialogue prompt | `Face1`/`PAD1` or `Back`/`PADBACK` while dialogue is active (same as Z / Enter / Space; ignored during replay playback) |

The WoW Forever client's generated `GamePadConfig_Default.json` uses the canonical `PAD*` button values (`PAD1`, `PAD2`, `PAD3`, `PADLTRIGGER`, `PADRTRIGGER`, `PADLSHOULDER`, `PADRSHOULDER`, `PADDUP`/`PADDRIGHT`/`PADDDOWN`/`PADDLEFT`, `PADBACK`/`PADFORWARD`/`PADSYSTEM`, ...), and the client can return either those or the alias names from `ButtonIndexToConfigName`; both are mapped identically. If `ButtonIndexToConfigName` is missing or returns unrecognized names and no shoot/bomb/focus mapping is found from names at all, the addon falls back once per session (cached, pcall-guarded) to `C_GamePad.ButtonBindingToIndex("PAD1" ...)` to locate each canonical button index and reads `state.buttons[index+1]` directly. `Face4`/`PAD4`–`Face6`/`PAD6`, sticks, paddles and Social are unmapped.

- Movement is **digital-only**: the stick is quantised to the four direction bits (no analog speed), and focus uses the same focus bit as the keyboard, so replays and simulation parity are unchanged.
- `/fpttouhou gamepad deadzone <0.10-0.80>` changes the left-stick deadzone (clamped; also persisted as `FlightpathTouhouDB.play.gamepadDeadzone`).
- `/fpttouhou gamepad status` prints the debug dump: whether `C_GamePad` is present, `IsEnabled()`, active device ID, mapped-state name, `buttonCount`/`axisCount`/`stickCount`, how buttons resolved (`resolvedVia: names`/`bindings`/`none`), every resolved button index/name/`[down]`/mapped actions, a `mappedActions:` summary showing which config indices became shoot/bomb/focus/pause/advance/D-pad (plus all matching triggers), the left-stick `x`/`y`/`len`, and the persisted `gamepadRumble` setting/intensity.
- Gamepad input only applies while a run is playing in the shown play window with no card/submenu open and not during replay playback. A disconnect, active-device drop, mapped-state loss while input is in use, pause, close or capture release clears held gamepad bits immediately (a mid-run device drop pauses the run with `Play.Pause("interrupted")`).
- **Binding conflict note:** gamepad button presses may **also** trigger the WoW client's own gamepad keybindings (for example an action bar button) if you have them bound. The addon only reads `C_GamePad` state and does not override or clear your bindings; check WoW's Key Bindings → Gamepad if a button press triggers another action.
- **Small shoot rumble (on by default):** while the effective shoot input is held (keyboard Z, mouse LMB or gamepad `Face1`/`RTrigger` — so a keyboard run rumbles a connected pad too), the addon sends a small **Low**-channel `C_GamePad.SetVibration("Low", 0.20)` pulse and re-issues it every 0.6 s so the client's ~1 s pulse never lapses. It stops immediately on release, pause, close/restart, window hide, logout, gamepad disconnect/active-device drop, when the setting is off, or whenever the play window is not actively playing; it never calls the vibration API when `C_GamePad` is absent or `IsEnabled()` is false, and never uses the `High` channel. Configure with the **Rumble: On/Off** row in the Settings panel (bound to the same flag, refreshes immediately) or `/fpttouhou gamepad rumble [on|off|toggle|status|intensity <0.05-1.0>]` (persisted `play.gamepadRumble` default true, `play.gamepadRumbleIntensity` default 0.20).

## Subtitles

The real Japanese dialogue stays the original game text (the existing text atlas is untouched). If you build the data pack from an archive that includes a thcrap language repo (`thcrap/repos/*/lang_*/th06/*.jdiff`, e.g. the `thpatch/lang_en` English patch), the importer normalizes those translations into the private pack (`data.translations`), and the addon can show them as anime-style subtitles on top of the Japanese lines.

- **How it looks:** after a short delay (default `0.40 s`, clamped `0.0–3.0 s`) a dark near-opaque backing panel with bright localized text (plus a gold speaker name when the translation has one) fades in over the dialogue box, covering the Japanese glyphs and wrapping to the box width with line breaks preserved. It works for both the two-row and single-line dialogue layouts, in windowed mode and both fullscreen layouts. The delay runs on dialogue/game ticks, stops while paused and is identical during replay playback; replays remain bit-exact.
- **Controls:** `/fpttouhou subtitle [on|off|toggle|status|delay <0.0-3.0>]` or the single **Subtitles: On/Off** row in the Settings panel. `/fpttouhou locale [list|off|<code>]` lists/chooses a locale present in the pack (`en` is selected by default when present, otherwise the feature reports `no translations in pack`). Persisted plain settings: `play.locale` (`"en"`/`"off"`/a pack locale) and `play.subtitleDelay`.
- **When it appears:** a translation entry is shown after the Japanese line/group becomes visible; advancing/skipping the line, closing/restarting, turning subtitles off or having no matching translation clears the overlay. Same-time two-row dialogue blocks merge their translations. Pausing freezes both the Japanese text and the subtitle delay.
- **Spell card and bomb names:** enemy spell card declarations also show their localized name (from the thcrap `spells.js` entries in your local pack; all 64 spellcard ids in the current English pack match) in the same dark-backing overlay after the subtitle delay, covering the rebased Japanese name and bar; player bomb declarations show the four thcrap `stringdefs.js` th06 bomb names (`th06 Bomb Reimu A/B`, `Marisa A/B`) in your local pack (pack 0.8.7+). The overlays hide when the declaration ends, on close/restart, or when subtitles/locale are off, and timing is paused with the game.
- **Uniform delay timing:** all four delayed overlays (dialogue lines, enemy spell card names, player bomb names and ending lines) share `Subtitles.DelayTicks()` = `floor(play.subtitleDelay * 60 + 0.5)` clamped to 0..180 game ticks (0.4 s = 24 ticks). Each age is reset to 0 on the first tick its Japanese text/name is visible (dialogue text instruction, first rendered declaration tick of the spell/bomb name VM, ending line start), advances once per 60 Hz tick (frozen on pause, identical in replay playback, extra render calls do not advance it), and the translation shows when age reaches the delay; delay 0 shows on that first tick itself, and changing `/fpttouhou subtitle delay` or the setting applies to every overlay on its next evaluation.
- **Pack generation:** the extractor auto-detects the thcrap tree inside your Touhou 6 zip or extracted folder; `--tr-dir <dir>` points at another thcrap translations folder (`lang_*/th06`, `lang_*/stringdefs.js` or a `th06` folder). Without thcrap the pack still builds cleanly without translations. Ending translations (`end*.end.jdiff`) are mapped onto the real parsed `.end` text blocks and shown in the ending player's delayed subtitle overlay (Japanese first, then the localized text covering it).
- **Attribution:** thcrap and the thpatch language patches are third-party community projects; translation text belongs to their authors/translators. No translation files or extracted text are stored in this repository or the release zip — they are written only into the private local pack on your own machine.

## Common commands

`/fpttouhou` (alias `/fptt`) and `/fptbench` (alias `/fptb`). Type `/fpttouhou help` in game for the full list.

| Command | What it does |
| --- | --- |
| `/fpttouhou` | Show/hide the data import-check window |
| `/fpttouhou play`, `/fptplay` | Open or toggle the play window |
| `/fpttouhou fullscreen on\|off\|toggle` | Fullscreen play window (alias `fs`) |
| `/fpttouhou fps on\|off\|toggle` | Touhou-window FPS counter |
| `/fpttouhou framelock on\|off\|toggle\|status` | Lock visual rendering to the 60 Hz simulation tick (alias `fl`; default off = every client frame) |
| `/fpttouhou gamepad on\|off\|toggle\|status` | Native gamepad input on/off; `status` prints the C_GamePad/device/buttons/actions/sticks/rumble debug dump |
| `/fpttouhou gamepad deadzone <0.10-0.80>` | Left-stick deadzone (default 0.35, clamped) |
| `/fpttouhou gamepad rumble [on\|off\|toggle\|status\|intensity <0.05-1.0>]` | Small Low-channel rumble while shooting (default on, 0.20) |
| `/fpttouhou gamepad enable` | Explicitly set the client `GamePadEnable` cvar to 1 (may need a UI reload; never set automatically) |
| `/fpttouhou locale [list\|off\|<code>]` | List or choose the dialogue subtitle translation locale from the data pack |
| `/fpttouhou subtitle [on\|off\|toggle\|status\|delay <0.0-3.0>]` | Toggle the localized dialogue subtitle overlay or set its delay (default 0.40 s) |
| `/fpttouhou lowgfx on\|off\|toggle\|probe` | Auto-low graphics while in the window |
| `/fpttouhou settings` | Open the Settings panel |
| `/fpttouhou board [guild\|server\|status]` | Open the Guild/Server leaderboard |
| `/fpttouhou shareboard on\|off\|toggle\|status` | Share your scores/replays with the board |
| `/fpttouhou savewarn on\|off\|toggle\|status\|limit <32-4096>` | SavedVariables data-loss warnings, dirty/size/counts status, size limit KB |
| `/fpttouhou stage N` | Choose the stage in the menu |
| `/fpttouhou shot reimua\|reimub\|marisaa\|marisab` | Choose character/shot type |
| `/fpttouhou difficulty easy\|normal\|hard\|lunatic` | Choose difficulty (Stages 1–6) |
| `/fpttouhou practice on\|off\|status` | Practice mode (Stages 1–6) |
| `/fpttouhou extra unlock\|lock\|status` | Stage 7 / Extra availability |
| `/fpttouhou slots [list\|new [name]\|select N\|rename N [name]\|delete N\|clear]` | Named save slots |
| `/fpttouhou save [clear\|discard]`, `/fpttouhou resume` | Show/clear/resume the mid-stage checkpoint |
| `/fpttouhou scores [shot] [difficulty\|clear]` | Show or clear top-10 score records |
| `/fpttouhou replay [list\|play [N]\|info [N]\|export [N]\|import <FPTR1:...>\|rename N [name]\|delete N\|stop\|clear]` | Manage, play, export or import deterministic replays (also `/fpttouhou replays` for the panel) |
| `/fpttouhou name [name]` | Show/set the scoreboard player name |
| `/fpttouhou key [action] [key]` | Show or change key bindings |
| `/fpttouhou music on\|off\|status`, `/fpttouhou sfx on\|off\|status` | Toggle BGM / sound effects |
| `/fpttouhou autoopen`, `/fpttouhou autoclose` | Taxi flight behavior |
| `/fpttouhou loginopen [on\|off\|toggle\|status]` | Open the window automatically at login |
| `/fpttouhou perf [reset]`, `/fpttouhou mem`, `/fpttouhou gc [status\|now\|<seconds>]` | Render counters, memory summary, closed-window GC |
| `/fpttouhou status`, `/fpttouhou help` | Data pack state / command list |
| `/fpttouhou selftest`, `/fpttouhou simtest`, `/fpttouhou combattest` | Run built-in offline sanity checks |
| `/fptbench`, `/fptbench run`, `/fptbench quick` | Rendering benchmark window and suites (`/fptbench help` for more) |

## Exporting and importing replays

The Replays panel **Export** button and `/fpttouhou replay export [N]` open a dedicated copy dialog (and print the line to chat as a fallback) with one copy-pastable `FPTR1:` line; `/fpttouhou replay import <FPTR1:...>` adds a valid line to the Replays list. The format is `FPTR1:<8-hex FNV-1a checksum>:<savedAt>:<compact payload>`, with the checksum covering `savedAt:payload`.

- New exports use **compact v3**: delta/Rice-coded input runs, single-button mask tokens, compact campaign seeds and an optional compact checkpoint for restore-snapshot replays. Legacy lines containing compact **v2** payloads (and stored v1 payloads) still decode and import.
- The line cap is **65,535 characters** and the compact payload cap is **49,152 characters**. A full multi-stage campaign fits comfortably; a replay whose encoded payload would exceed the caps (for example a very large embedded restore checkpoint) is rejected cleanly with `export data too long`.
- Restore-snapshot replays (runs resumed from a mid-stage save) are exported and imported too when their embedded checkpoint fits within the payload/line caps; if it does not fit, `/fpttouhou replay export` reports the clean `export data too long` error and the stored replay remains untouched.
- Malformed, truncated, tampered, wrong-checksum or oversized lines are rejected without mutating the stored replay list.

### Inspecting exported replays

To inspect or verify an `FPTR1:` line outside WoW, use the bundled standalone Python 3 tool (standard library only, no extra packages):

```sh
python3 tools/inspect_replay.py 'FPTR1:...'
python3 tools/inspect_replay.py --json 'FPTR1:...'
printf '%s\n' 'FPTR1:...' | python3 tools/inspect_replay.py -
```

It verifies the `FPTR1:` prefix, the 65,535-character line and 49,152-character payload limits, the 32-bit FNV-1a checksum over `savedAt:payload`, the timestamp and the compact payload (accepting compact v3, legacy compact v2 and stored v1 payloads), then prints a summary (stage/character/shot/difficulty, seed, tick count, input run summary, score/reason/flags, restore summary when present, timestamp in raw and ISO form) or machine-readable JSON with `--json` (including the decoded restore snapshot when present). Exit status is `0` for a valid line and `1` for invalid usage or a malformed, tampered, truncated or oversized line. The tool is for viewing and verification only; importing a line into the addon's replay list still happens in game with `/fpttouhou replay import <FPTR1:line>`.

### Browser replay player

The add-on package also includes an offline browser player at `tools/replay_web/` (double-click `index.html` after generating the local `webdata.js` bundle, or use `serve.py`). It runs the real add-on Lua modules in WebAssembly to play exported `FPTR1:` lines with stage backgrounds, enemies, player, bullets, lasers, items, effects, HUD and declarations. It accepts current compact v3 exports and legacy compact v2 lines (including restore-snapshot exports that fit the caps), and supports shareable `?replay=<base64url>` URL links plus the **Copy link** button. See `tools/replay_web/README.md` for setup, controls and limitations; no Touhou game data or assets are shipped with it.

## Troubleshooting / FAQ

- **The window opens but only the benchmark/import check works.** The data pack is missing or not loading. Check `/fpttouhou status`, confirm `Interface/AddOns/FlightpathTouhou_Data/` exists beside `FlightpathTouhou/`, and re-enable **Flightpath Touhou Stage Data (local)** in the AddOns list.
- **No music or sound.** The data pack was generated without ffmpeg or without the BGM/SFX; re-run `tools/extract_data.py` with `ffmpeg` (Ogg Vorbis) installed or passed via `--ffmpeg`, then copy the regenerated pack and `/reload`.
- **Japanese text missing or as boxes.** Re-run the importer with a valid CJK font via `--font` (e.g. `msgothic.ttc`).
- **Game still runs at high graphics while playing.** Enable auto-low graphics (`/fpttouhou lowgfx on`) and check `/fpttouhou lowgfx probe`; if writes fail, send that output.
- **Switching stages is slow.** Update to 0.73.0 or later, which fixed the stage-switch pause (and auto-low graphics no longer toggles on every stage switch).
- **Leaderboard is empty or has only my entries.** Both players must run the addon, be in the same guild, or join the custom channel `FlightpathTouhou` (the Server tab auto-joins it); entries are only exchanged while online and then cached locally. Nothing is stored on Blizzard's servers.
- **Where are my scores, saves, replays and settings?** In `World of Warcraft/_forever_/WTF/Account/<ACCOUNT>/SavedVariables/FlightpathTouhouDB.lua` (written on `/reload` or logout). WoW has no on-demand flush API, so unsaved progress gets the footer `Unsaved - /reload` marker and a throttled chat reminder; when a cap is full the addon warns in chat before overwriting the oldest item — type `/reload` first to write what you have to disk.
- **Importing a run or checking the data pack.** `/fpttouhou` shows the import-check window with sheets and counts; `/fpttouhou selftest|simtest|combattest` exercise the simulation headlessly.

## Development and benchmark

The repository contains a mock WoW harness and offline test suite; run `./tests/run.sh` (needs `luajit`, `luac5.1`, `python3`; asset-regeneration check also uses Pillow and numpy). Tests run without the private data pack — data-dependent tests skip cleanly.

`/fptbench run` runs the eight-scenario rendering benchmark (~45 s; `/fptbench quick` ~15 s). Do not alt-tab, enter combat, open a loading screen or close the window while it measures; a frame gap over 0.5 s aborts the run. Results are saved to `FlightpathTouhouDB.bench` and printed with `/fptbench report` or exportable with `/fptbench export`. See `docs/benchmark-results.md` and CHANGELOG for measured numbers.

Layout of the source:

- `src/` — addon Lua 5.1 modules: `core.lua`, `savewarn.lua` (SavedVariables dirty tracking/warnings), `main.lua`, `stage.lua` (data loader/import check), `bench.lua`, `ecl.lua` (ECL VM), `stage_sim.lua`, `stage_combat.lua`, `stage_bg.lua` (STD backgrounds), `stage_layout.lua`, `stage_dialogue.lua`, `stage_ui.lua`, `stage_saves.lua`, `stage_play.lua` (play window), `anm.lua`, `settings.lua`, `save.lua`, `checkpoint.lua`, `scores.lua`, `replay.lua`, `leaderboard.lua`, `musicroom.lua`, `ending.lua` (real ending selection + `.end` parser/VM), `ending_player.lua` (ending playback presentation/panel/subtitles), `gamepad.lua` (C_GamePad input + rumble), `subtitles.lua` (dialogue/ending/spell/bomb translation + shared text panel helpers), `flight.lua`.
- `tex/` — procedural benchmark textures (`tools/make_bench_assets.py` regenerates them byte-for-byte).
- `tools/extract_data.py` — the standalone data-pack importer (ships inside release/CurseForge builds too).
- `tools/inspect_replay.py` — the standalone FPTR1 exported-replay inspector/verifier (stdlib-only Python 3; ships inside release/CurseForge builds too).
- `tools/` also holds development tools (oracle scripts, `render_bench.lua`, `bump_version.sh`); they are not shipped in the release zip.
- `tests/` — offline mock-WoW test suite and fixtures.
- `.github/workflows/` — CI (tests + package build on every push/PR) and Release (annotated semver tags publish to CurseForge project 1906649 and GitHub Releases; needs the `release` environment with `CF_API_TOKEN`).
- `CHANGELOG.md` — canonical per-version history, measurements and technical details; `NOTICE.md` — provenance/licence notes; `docs/` — benchmark results and target notes.

## Known limits

- Backgrounds: WoW textures are affine 2D quads, so STD 3D/perspective background quads are approximated with adaptive screen strips/cells (the camera facing/pitch/fog math follows the original); font text is rasterised to an atlas with the chosen CJK font rather than matching the original bitmap font pixel-for-pixel.
- Music stops on pause and restarts on resume (`PlayMusic` limitation); WoW has no per-sound volume, so SFX gains are baked into the OGGs.
- Taxi detection polls `UnitOnTaxi` every 0.2 s with a two-sample debounce.
- The leaderboard has no server backend (see above); entries are client-reported and only visible to addon users in the same guild/custom channel or cached locally. Replay transport uses WoW addon-message rate limits and a 12 KB encoded replay cap; oversized replays are shown as unavailable instead of blocking. FPTR1 text exports use a 65,535-character line / 49,152-character payload cap; restore-snapshot exports whose embedded checkpoint exceeds that payload cap fail with `export data too long`.
- Subtitles require a thcrap language repo in your own archive (or passed with `--tr-dir`) and a data pack rebuilt with 0.8.7+ (0.8.6+ has dialogue/ending/spell translations but not the `stringdefs.js` bomb names); the overlay is rendered with WoW FontStrings over the rendered Japanese atlas lines (approximate font metrics/colour; dark placeholder markup colours such as `12345678` fall back to readable warm white). Dialogue, ending, spell card and bomb translations are all displayed; thcrap translation text is not redistributed. A delayed overlay disappears if its Japanese source ends before the delay elapses (for example a 3 s setting is longer than a declaration banner or short ending line on screen).

## Endings

The endings are the real original ending scripts, background pictures, staff-roll sprites and ending/staff music extracted from your own game copy's `紅魔郷ED.DAT` by `tools/extract_data.py` into the private local data pack (pack **0.8.7**; no ending assets or text are stored in this repository or the release zip). The ending player implements the original ending VM: timed waits (`@w`/`@r`), fades (`@0`–`@3`), background swaps (`@b`), `@c` text colours, per-line delays (`@s`), music cues with fades (`@m`/`@M`), scrolling staff roll (`@v`/`@V`/`@a` with the original staff ANM sprites) and the `@F` switch into `staff00.end`. Text lines fade in and are rasterised from your own copy into the shared text atlas with the source `@c` colours; the Japanese text appears first and the thcrap translation (when your pack has one for that locale, default `en`) appears over it after `play.subtitleDelay` seconds on the same near-opaque backing used for dialogue subtitles. Esc or the on-screen Close button stops playback; Z/Enter/Space shortens waits (hold to keep using the source short line delay).

The clear card **View Ending** button plays the real ending selected by the source `Ending::Ending_AddedCallback` rules: Easy or any continue gives Bad Ending No. 1/2 (`end00b` for Reimu, `end10b` for Marisa); otherwise Normal/Hard/Lunatic no-continue gives `end00`/`end01` (Reimu A/B) or `end10`/`end11` (Marisa A/B). As in the original game, an Extra clear returns to the result screen and has no ending file (the Extra unlock/high-score behaviour and persisted `endingExtra` flag are kept). The footer **Ending** panel lists all real endings (`end00`, `end00b`, `end01`, `end10`, `end10b`, `end11`, `staff00`) with route labels and a **Play Ending** button; `/fpttouhou ending [list|stage6|extra|play <file>|next|prev|close]` drives it from chat.

Credits/source note: all ending scripts, background pictures, staff-roll sprites and music are derived from the user's own Japanese 1.02h game copy by the extractor and live only in the private local `FlightpathTouhou_Data` pack (never in this repo or the release zip). The English dialogue/ending translation text and spell/bomb names come from the thcrap/thpatch community language patch found in the user's own archive (`th06/*.jdiff`, `spells.js` and the four `th06 Bomb ...` keys in `stringdefs.js`); attribution and licensing notes are in `NOTICE.md`.
- The shoot rumble is a simple fixed-interval Low-channel pulse (0.6 s re-arm, configurable intensity, no amplitude ramp); actual vibration hardware/strength is controlled by the WoW client and gamepad drivers.
- No original Touhou executable, data, art, music or converted assets are in the repository or release zip; the private `FlightpathTouhou_Data` comes only from your own copy.

## Licence and credits

Addon code and tests: **GNU GPL v2 or later** (see `LICENSE.txt`). The offline test harness adapts patterns from Flightpath Doom's mock WoW harness. Procedural benchmark textures are original generated assets.

Touhou Project and Embodiment of Scarlet Devil are by ZUN / Team Shanghai Alice. This is an unofficial personal fan project, not affiliated with or endorsed by ZUN, Team Shanghai Alice or Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment.
