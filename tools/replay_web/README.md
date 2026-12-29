# Flightpath Touhou - Browser Replay Player (`tools/replay_web/`)

An offline web player for exported Flightpath Touhou replays (`FPTR1:...` lines).
It runs the **real addon Lua code** (`src/*.lua`) and the **real data pack**
(`FlightpathTouhou_Data`) inside the browser and paints the addon's actual WoW
frame/texture tree onto a `<canvas>`: stage background, enemies, player,
bullets, lasers, items, effects, spellcard/bomb declarations, HUD, header and
footer are all reconstructed from the data pack.

This folder is shipped inside the addon zip as part of
`Interface/AddOns/FlightpathTouhou/tools/replay_web/`.

## How to open

### 1. Double-click `index.html` (recommended, no server, no network)

Browsers cannot `fetch()` local files from a `file://` page and cannot decode
the data pack's TGA textures natively, so double-click mode uses a small
generated bundle, `webdata.js`, that embeds the addon Lua sources, the data
pack's `data.lua` and every texture as a base64 PNG data URL. Generate it once
(and again after updating the addon or rebuilding the data pack):

```sh
# from the addon root; auto-detects local/generated/FlightpathTouhou_Data
# or ../FlightpathTouhou_Data, or pass --pack DIR
python3 tools/replay_web/build_bundle.py
# -> tools/replay_web/webdata.js  (LOCAL/PRIVATE, gitignored, never shipped)
```

Then double-click `tools/replay_web/index.html` (Chromium/Chrome, Firefox or
Edge). The built-in Stage 1 ReimuA Normal example loads automatically; paste
any `FPTR1:...` line into the Replay box (or use **Open file...**) and press
**Load Replay**. No network access or web server is needed.

You can also open a replay directly with page URL query parameters (in both
`file://` bundle mode and HTTP mode): `?replay=<value>` accepts either a raw
(optionally URL-encoded) `FPTR1:...` line or the unpadded base64url UTF-8
encoding of the whole line, and adding `&autoplay=1` starts playback immediately.
If `replay` is missing or invalid, the built-in Stage 1 example loads instead
and the status bar shows an error. **Copy link** next to **Load Replay** builds
such a `file://` page URL (from the current page path, without any existing
query string) for the loaded replay; it copies the link to the clipboard, or
shows the URL in the Replay box when the clipboard API is unavailable (as can
happen on `file://`).

`webdata.js` is derived from your own Touhou 6 copy / installed addon, so it is
gitignored and excluded from the addon zip by the packaging scripts.

### 2. HTTP mode (no bundle step; reads the installed data pack directly)

If you do not want to generate `webdata.js`, run the bundled launcher. It
serves the addon folder and your `FlightpathTouhou_Data` folder over
`http://127.0.0.1`, and the player reads `data.lua` + TGA textures over HTTP
(the JS player decodes the TGAs on the fly):

```sh
python3 tools/replay_web/serve.py            # add --pack DIR if auto-detect fails
# opens http://127.0.0.1:8765/FlightpathTouhou/tools/replay_web/index.html?mode=http&pack=/FlightpathTouhou_Data
```

Installed layout: `.../Interface/AddOns/FlightpathTouhou/tools/replay_web/`
next to `.../Interface/AddOns/FlightpathTouhou_Data/`.

## Player controls

- **Play / Pause** (Space), **-1 Frame** / **+1 Frame** (Left / Right arrows)
- **Speed** selector: 0.25x, 0.5x, 1x, 1.5x, 2x, 4x
- **Seek** scrubber by tick (release to seek; seeking replays the deterministic
  input log from tick 0 to the chosen tick)
- **Loop** checkbox (restarts at tick 0 when the replay finishes)
- Readouts: tick / total ticks, elapsed / total time, stage / difficulty /
  shot / campaign / practice / replay name, recorded score / seed / reason /
  timestamp, live score / lives / bombs / power / stage / spell card / dialogue
- Replay input: paste an `FPTR1:...` line, **Load Replay**, **Copy link**
  (shareable `?replay=<base64url>` page URL), **Load Example** (Stage 1 ReimuA
  Normal fixture), **Open file...** (extracts the first `FPTR1:` token from a
  text file) or **Clear**

FPTR1 exports in current compact v3 and legacy compact v2 form are supported
(v1 stored payloads inside an FPTR1 line also decode) for any stage 1-7, any
difficulty and all four shot types ReimuA/ReimuB/MarisaA/MarisaB, including
arcade or campaign replays with their recorded campaign seeds; Stage 7/Extra
is unlocked automatically for playback. New exports are compact v3 (smaller
run/state encoding). Restore-snapshot exports are also supported when the
embedded checkpoint fits the FPTR1 caps (65,535-char line / 49,152-char
payload); oversized snapshots are rejected cleanly by the addon. Campaign
replays with multiple stage seeds play through the addon's real campaign stage
transitions. The built-in Stage 1 example is a legacy compact v2 line and
continues to load as a backward-compatibility fixture.

## How it works

| File | Role |
| --- | --- |
| `index.html`, `style.css`, `player.js` | Web UI, replay loading, fixed-60 Hz playback loop decoupled from `requestAnimationFrame`, seek/step/speed/loop controls, metadata + HUD readouts, asset providers (bundle data URLs or HTTP TGA decode). |
| `engine.js` | Hosts the **wasmoon** Lua 5.4 WebAssembly VM (`vendor/wasmoon.js` + `vendor/wasmoon-glue.js`, MIT), loads the 5.1->5.4 compatibility shim (`unpack`, `loadstring`, `table.getn`, `math.atan2`, `math.frexp`), `wow_mock.lua`, all addon `src/*.lua` files in TOC order, the data pack `data.lua` and `web_bridge.lua`. |
| `wow_mock.lua` | Shipped copy of `tests/mock_wow.lua` (the offline WoW UI mock: frames, textures, font strings, events, keyboard, music/SFX). |
| `web_bridge.lua` | Lua-side bridge: boots the addon events, decodes/starts replays through the addon's own `Replay.DecodeExport` + `Play.StartReplay`, steps the addon update loop (`mock.Step(1/60)`), and harvests the visible frame/texture tree each rendered tick into a flat draw list (rects, texture path/UV/vertex colour/alpha/rotation/blend, solid quads, HUD text). Hot region mutators are replaced by lean equivalents (same data shape) for speed. |
| `renderer.js` | Canvas 2D painter: maps the 656x576 play window content rect onto the canvas, draws in WoW order (frame level, layer buckets, creation order) with BLEND/ADD compositing, per-vertex RGB tint via a scratch multiply pass, alpha, rotation, UV sub-rects and simple HUD text. |
| `build_bundle.py` | Generates `webdata.js` (Lua sources + `data.lua` + base64 PNG textures) from the local data pack using only the Python stdlib (pure-Python TGA decoder + PNG encoder). |
| `serve.py` | Optional `http.server` launcher for HTTP mode. |
| `vendor/wasmoon.js`, `vendor/wasmoon-glue.js`, `vendor/WASMOON-LICENSE.txt` | Vendored wasmoon 1.16.0 runtime with embedded Lua 5.4 `glue.wasm` (patched to instantiate from the embedded bytes so `file://` needs no `fetch`). |
| `fixture.txt` | Stage 1 ReimuA Normal example replay line (also embedded in `player.js` for **Load Example**). |

Key design points:

- **Real addon code, not a JS reimplementation.** The simulation, ECL VM, ANM
  VMs, STD background projection, rendering pools, replay decoder and
  `Play.Render` are the addon's Lua modules running unchanged. The bridge only
  supplies the WoW API mock, steps `M.Step(1/60)` and harvests the frame tree.
- **Why wasmoon (Lua 5.4) and not fengari (Lua 5.3).** fengari's Lua integers
  are 32-bit; the addon's 32-bit RNG (`hi * 65536 + lo`) overflowed to negative
  numbers and replay playback silently desynced at tick 1310. wasmoon's Lua
  5.4 has 64-bit integers, matches the LuaJIT/Lua 5.1 reference trace
  bit-for-bit (the fixture plays its full 8059 ticks to score 2,109,340), and
  is roughly 15x faster (about 7 ms per fully rendered 60 Hz tick).
- **Fixed 60 Hz simulation, decoupled rendering.** Playback advances the
  simulation at 60 Hz based on wall-clock time; `Play.Render` is skipped during
  per-tick stepping and called once per displayed `requestAnimationFrame`, so
  slow displays drop rendered frames instead of slowing gameplay. `Loop` and
  `Speed` change only stepping cadence; the simulation stays 60 Hz per tick.
- **Seeking** reloads the replay and fast-forwards with periodic real renders
  (visual ANM/particle state catches up in order inside `advanceVisuals`).
- **No audio.** The data pack's OGG SFX/BGM are not played in the browser.

## Known limitations / notes

- Canvas output is an approximation of the real WoW client's rasteriser: HUD
  text uses a browser sans-serif font with the mock's text metrics for
  anchoring, vertex-tinted sprites use a canvas multiply/destination-in blend
  pass, and WoW's exact texture filtering may differ slightly. Geometry, UVs,
  positions, colours, alpha, rotation and BLEND/ADD order come from the
  addon's draw calls.
- Only the windowed play-window layout is rendered (the fullscreen menu layout
  is not used; fullscreen HUD reflow is therefore not shown).
- HTTP mode shows the frame immediately with whatever textures have finished
  loading (TGAs decode asynchronously); bundle mode preloads all textures
  before the first frame.
- The browser player is offline-tested in headless Chromium; it does not
  replace real WoW client verification of the addon itself.

## Dev-only files (not shipped in the addon zip)

`node_modules/`, `package.json`, `package-lock.json`, `webdata.js`,
`fixture.txt`, `shots/`, `test_browser.js`, `test_engine_node.js`,
`dev_make_fixtures.lua`, `dev_all_stages_test.js`.

Checks (from the addon root, after `npm install` in `tools/replay_web` and
`python3 tools/replay_web/build_bundle.py`, with the local data pack present):

```sh
node tools/replay_web/test_engine_node.js   # fast Lua-side parity + harvest test
node tools/replay_web/test_browser.js       # headless Chromium file:// end-to-end check + screenshots in shots/
# optional: generate short fixtures for all stages/shots and check them in Chromium
luajit tools/replay_web/dev_make_fixtures.lua && node tools/replay_web/dev_all_stages_test.js
```
