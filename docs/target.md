# Target and reference notes

## Personal target copy

Location checked read-only on 2026-12-25:

`/home/user/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip` (338,557,846 bytes, 345 entries)

The archive contains the clean Japanese release alongside thcrap English-patch files and `vpatch`.

| File | Size | Notes |
| --- | ---: | --- |
| `東方紅魔郷.exe` | 512,000 bytes | SHA-256 `9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245` — Japanese 1.02h |
| `紅魔郷CM.DAT` | 935,275 bytes | PBG3 archive |
| `紅魔郷ED.DAT` | 2,017,777 bytes | PBG3 archive |
| `紅魔郷IN.DAT` | 760,223 bytes | PBG3 archive |
| `紅魔郷MD.DAT` | 306,003 bytes | PBG3 archive |
| `紅魔郷ST.DAT` | 2,964,458 bytes | PBG3 archive |
| `紅魔郷TL.DAT` | 1,040,706 bytes | PBG3 archive |

Also present: `bgm/th06_01.wav` … `bgm/th06_17.wav` (17 BGM tracks), `custom.exe`, readmes/manual, `vpatch`, and a `thcrap/` tree with the English patch and its small launcher executables.

The thcrap launchers (`th06 (thpatch-en).exe`, `th06 custom (thpatch-en).exe`) are not the target executable. Initial behaviour work uses the clean 1.02h executable and clean data. English dialogue can be layered on later from the thcrap data if useful; it is not part of the benchmark.

## Verified target properties

- 32-bit Windows PE, image base `0x400000`, entry point `0x45d746`.
- Compiled with Visual C++ .NET 2002 (MSVC 7.0) and DirectX 8 SDK; imports `d3d8`, `DSOUND`, `DINPUT8`, `WINMM`, `GDI32`, `USER32`, `KERNEL32`.
- Native game presentation: 640 × 480 at 60 Hz.
- Known gameplay limits: 640 enemy bullets, 512 items on screen.

## Reference projects (specification / oracle only)

These are public reverse-engineering resources. They are not shipped with this addon.

- **GensokyoClub/th06** — <https://github.com/GensokyoClub/th06> — decompilation of EoSD 1.02h with a portable branch and replay/trace tooling. The repository's own contributions are CC0; the original game remains ZUN's.
- **Cirno-Labs/th06** — <https://github.com/Cirno-Labs/th06> — independent matching decompilation of 1.02h, built under Linux/Wine; includes executable parity notes and a replay harness.
- **thpatch/thtk** — <https://github.com/thpatch/thtk> — `thdat`, `thanm`, `thecl`, `thstd`, `thmsg`; useful for cross-checking archive and script decoders.
- **Format documentation** — <https://linkmauve.fr/doc/touhou/06/> and the Touhou Wiki file-format pages (ECL, STD, ANM, MSG, PBG3, T6RP).

## Data formats relevant to the port

- `.DAT` containers are **PBG3** archives (magic `PBG3`).
- **ECL** — enemy control scripts: 16-byte header, subroutine table, per-subroutine timed instructions with 12-byte minimum instruction headers, registers and native builtins.
- **STD** — stage background scripts: object definitions, quad placement, camera/fog instructions.
- **MSG** — dialogue scripts (Shift-JIS text and opcodes).
- **ANM** — sprite atlases and animation scripts; references textures by ID.
- **SHT** — shot-type definitions.
- Audio: BGM WAV tracks and sound-effect WAVs; thtk does not extract the BGM archive, but here BGM files are already loose under `bgm/`.

## Environment observations

- Local tools include Wine, Python 3 with Pillow/numpy, LuaJIT, `luac5.1`, ffmpeg and ImageMagick. Ghidra is not installed; a matching decompilation makes starting from raw disassembly unnecessary for most work.
- The official matching-decomp projects can be used as readable ground truth. For a public release, use them as a specification and write independent Lua; this build is personal-only.
- The active WoW Forever client runs under Proton at `/home/user/Games/battlenet/pfx/drive_c/Program Files (x86)/World of Warcraft/_forever_/`. The benchmark addon is installed into that client's `Interface/AddOns/FlightpathTouhou` and run by the user in-game; the report is sent back as chat export or SavedVariables.
- WoW Forever's texture blend modes are `"ADD"`, `"BLEND"` and `"MOD"`; normal alpha is `"BLEND"`. `"ALPHA"` is rejected.
