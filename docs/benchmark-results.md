# Rendering benchmark results

This file records two separate benchmark phases:

1. **Early synthetic benchmark (no game data):** the 0.1.0/0.1.1 `/fptbench` texture benchmark run before the Touhou 6 data pack existed. It measured the client/host with procedural sprites only, not the real game renderer.
2. **Real-data dense-frame Lua 5.1 benchmark:** `tools/render_bench.lua` running the actual Stages 1–7 data pack with a deterministic dense frame (400 enemy bullets, 80 items, 8 lasers, 40 effects, spellcard cloud) and paired pinned-core (`taskset -c 0`) alternating min-of-N runs. Render performance slices 1–22 ran from 0.45.0 through 0.88.0; the last recorded slice is 0.88.0 (no later dense-frame slice is recorded through 0.97.0, or the packaging-only 0.98.0 release).

## Early synthetic benchmark (no game data)

Client under test: WoW Forever 1.60 via Proton, UI scale 0.63, display 144 Hz, foreground FPS cap uncapped (`maxFPSForeground=0`), `vsync=0`. Source: chat screenshots of `/fptbench run` provided by a player. This was the 0.1.x synthetic benchmark before any game data pack or real stage content existed.

### 0.1.1 — complete eight-scenario run (2026-12-26 15:14:00)

| Scenario | FPS | p50 ms | p95 ms | CPU avg ms | Note |
| --- | ---: | ---: | ---: | ---: | --- |
| `bare-0` | 43.2 | 23 | 31 | 0.00 | view hidden |
| `base-0` | 41.9 | 24 | 30 | 0.02 | one 118 ms hitch pulled the average down |
| `add-100` | 43.8 | 23 | 31 | 0.10 | |
| `add-250` | 43.4 | 23 | 31 | 0.22 | |
| `add-400` | 43.4 | 23 | 31 | 0.32 | |
| `add-640` | 43.2 | 23 | 34 | 0.50 | 13,840 texcoord updates |
| `alpha-640` | 43.5 | 22 | 30 | 0.50 | `BLEND` accepted, no INVALID flag |
| `base-0-end` | 43.4 | 23 | 33 | 0.02 | no drift |

Observations:

- Every scenario sits at 43–44 fps with p50 22–24 ms, independent of sprite count or blend mode.
- `bare-0` and `base-0-end` show that the benchmark window, background and HUD add no measurable cost.
- The 640-sprite loop costs 0.50 ms average CPU (0.89 ms max) but its frame-interval cost is below noise at this host frame rate.
- The foreground cap is 0 (`maxFPSForeground=0`), so ~43 fps is the host client's own frame rate in that scene, not an addon cap.

### 0.1.0 — initial run (2026-12-25 13:56:54), for history

Five scenarios: `add-100` 47.2 fps, `add-250` 47.9, `add-400` 47.1, `add-640` 39.2, `alpha-640` 42.5 (invalid: the client rejected `"ALPHA"`). That run lacked baselines, so the ~48 fps ceiling could not be separated from addon cost. The fixes and baselines were added in 0.1.1.

## Real-data dense-frame Lua 5.1 benchmark

`tools/render_bench.lua` boots the mock WoW client against the local private Stages 1–7 data pack and renders a deterministic dense frame: 400 active enemy bullets across all 10 templates, 80 items (all 7 types), 8 active lasers, 40 particle/effect visuals and a spellcard cloud. "Steady" frames leave the scene unchanged; "moving" frames move the 400 bullets. Results below are quoted from `CHANGELOG.md` and `HANDOFF.md` exactly as recorded; "—" means that figure was not recorded for that slice. Percentages are reductions in Lua 5.1 CPU time (positive = lower cost / faster). Stage 1 ms/frame values and exact instruction counts are included only where recorded.

| Version / slice | Steady mean gain | Moving mean gain | Stage 1 exact Lua instructions/frame (steady / moving) | Notes (recorded details) |
| --- | ---: | ---: | --- | --- |
| 0.45.0 / slice 1 | — | — | — | Hotspot #1, STD background frustum culling. Stage 1 ms/frame steady 6.148→2.896, moving 6.455→3.086 (60-frame run). |
| 0.46.0 / slice 2 | — | — | — | Hotspot #2. Stage 1 steady 2.843→2.539 (+10.7%), moving 3.103→2.813 (+9.3%). HANDOFF records 8–15% lower across Stages 1–7 steady/moving (no mean recorded). |
| 0.47.0 / slice 3 | — (overall mean +11.2%, min +6.4%) | — | — | Hotspot #3. Overall mean +11.2%, min +6.4% (steady/moving split not recorded). Stage 1 steady 2.557→2.125 (+16.9%), moving 2.678→2.352 (+12.2%). |
| 0.51.0 / slice 4 | — | — | — | Hotspot #4. Stage 1 steady 2.175→1.613 (+25.8%), moving 2.441→1.862 (+23.7%). |
| 0.52.0 / slice 5 | — (overall mean +14.9%, min +9.6%) | — | — | Hotspot #5. Stage 1 steady 1.900→1.704 (+10.3%), moving 2.279→1.981 (+13.1%); steady allocation 3,008→0 B/frame. |
| 0.53.0 / slice 6 | +11.2% | +7.5% | 400-frame debug-hook sample: 132,915→112,235 (−15.6%) | Overall mean +9.3%. Stage 1 steady 1.770→1.597 (+9.8%), moving 2.204→1.960 (+11.1%). |
| 0.55.0 / slice 7 | +9.2% (min +6.9%) | +7.8% (min +2.5%) | — | All mean +8.5%. Stage 1 steady 1.495→1.273 (+14.8%), moving 1.755→1.569 (+10.6%). |
| 0.56.0 / slice 8 | +11.1% (min +6.3%) | +11.3% (min +7.4%) | — | All mean +11.2% (min +6.3%). Stage 1 steady 1.146→0.995 (+13.2%), moving 1.537→1.317 (+14.3%). |
| 0.57.0 / slice 9 | +67.5% (min +47.0%) | +56.9% (min +33.4%) | — | Stage 1 steady 1.038→0.278 (+73.2%), moving 1.328→0.511 (+61.5%). |
| 0.58.0 / slice 10 | +25.0% | +17.8% | — | Steady range 22.3–29.2% lower; moving range 14.0–21.7% lower. Stage 1 steady 0.233→0.181 (+22.3%), moving 0.499→0.395 (+20.8%). |
| 0.60.0 / slice 11 | +37.9% | +8.4% | 40,133→25,967 (−35.3%) / 68,117→63,400 (−6.9%) | Steady range 33.3–42.0% lower; moving range 5.5–12.1% lower; all mean +23.2%. Stage 1 steady 0.196→0.129 (+34.2%), moving 0.470→0.439 (+6.6%). |
| 0.62.0 / slice 12 | +6.7% | +6.5% | — | Steady range 5.3–8.3% lower; moving range 5.4–9.0% lower. Stage 1 steady 0.117→0.108 (+7.7%), moving 0.353→0.333 (+5.7%). |
| 0.63.0 / slice 13 | +19.7% | +6.8% | 24,011→18,299 (−23.8%) / 54,016→46,304 (−14.3%) | Steady range 15.4–23.0% lower; moving range 2.1–11.2% lower; all mean +13.2%. Stage 1 steady 0.133→0.104 (+21.8%), moving 0.419→0.408 (+2.6%). |
| 0.76.0 / slice 14 | +13.76% | +5.31% | 18,398→15,712 (−14.6%) / 46,402→43,317 (−6.65%, moving render-only) | Stage 1 steady 0.092→0.081 (+11.96%), moving 0.338→0.319 (+5.62%). |
| 0.77.0 / slice 15 | +10.30% | +7.43% | 15,711→14,154 (−9.91%) / 49,055→45,609 (−7.02%, moving 500-frame average) | Stage 1 steady 0.078→0.070 (+10.26%), moving 0.314→0.296 (+5.73%). |
| 0.78.0 / slice 16 | +10.5% (min +7.2%) | +3.8% (min +0.3%, max +7.2%) | 14,155→12,668 (−10.5%) / 45,609→43,559 (−4.5%, moving 500-frame average) | Stage 1 steady 0.069→0.061 (+11.6%), moving 0.293→0.292 (+0.3%). |
| 0.82.0 / slice 17 | +20.52% (min +19.05%, max +24.62%) | +4.14% (min −0.86%, max +6.80%) | 12,686→10,293 (−18.9%) / 38,159→35,766 (−6.3%) | Stage 1 steady 0.065→0.049 (+24.62%), moving 0.294→0.274 (+6.80%). Moving wall timing dominated by the fixed mock `SetPoint` cost. |
| 0.84.0 / slice 18 | +9.14% (min +6.12%, max +11.76%) | +3.33% (min +1.13%, max +7.39%) | 10,295→9,422 (−8.5%) / 41,133→40,260 (−2.1%) | Stage 1 steady 0.049→0.045 (+8.16%), moving 0.266→0.263 (+1.13%). |
| 0.85.0 / slice 19 | +11.63% (min +9.09%, max +15.56%) | +2.70% (min +0.77%, max +5.91%) | 9,422→8,461 (−10.2%) / 40,260→39,299 (−2.4%) | Stage 1 steady 0.043→0.039 (+9.30%), moving 0.260→0.258 (+0.77%). |
| 0.86.0 / slice 20 | +10.84% (min +7.69%, max +14.63%) | +2.02% (min +0.49%, max +4.25%) | 8,461→7,945 (−6.1%) / 39,299→38,783 (−1.3%) | Stage 1 steady 0.039→0.036 (+7.69%), moving 0.256→0.254 (+0.78%). |
| 0.87.0 / slice 21 | +8.12% (min +5.41%, max +10.81%) | −0.64% (min −5.45%, max +1.83%) | 7,945→7,303 (−8.1%) / 38,783→38,141 (−1.7%) | Stage 1 steady 0.036→0.033 (+8.33%), moving 0.125→0.126 (−0.80%). Moving wall noise; exact moving instructions −642/frame. A 500-frame min-of-9 run also measured steady mean +6.78% (min +2.86%). |
| 0.88.0 / slice 22 | +11.58% (min +5.71%, max +17.95%) | +3.26% (min −5.35%, max +11.70%) | 7,300.1→6,811.6 (−6.69%) / 37,594.2→37,105.2 (−1.30%) | Stage 1 steady 0.035→0.033 (+5.71%), moving 0.187→0.197 (−5.35%). A 4000-frame min-of-5 run measured steady mean +7.89%, moving mean +4.69%; a 1000-frame min-of-5 run measured steady +8.61% (min +2.94%), moving +0.62%. |

### Overall earlier baseline → latest recorded

- **Stage 1 ms/frame:** earliest recorded real-data baseline 0.45.0 before background culling: steady **6.148**, moving **6.455** ms/frame (60-frame run). Latest recorded 0.88.0 after slice 22: steady **0.033**, moving **0.197** ms/frame (2000-frame min-of-7 run). These are quoted raw recorded endpoints; the harness used different frame counts/round counts across the series, so no single paired run or derived overall percentage is claimed here.
- **Stage 1 exact Lua instructions/frame:** earliest recorded exact count (0.60.0 baseline) steady **40,133**, moving **68,117**; latest recorded (0.88.0 after slice 22) steady **6,811.6**, moving **37,105.2**. (0.53.0 records a 400-frame debug-hook sample, not per-frame exact counts.)

These are **offline Lua 5.1 mock dense-frame measurements**, not real-client FPS. Real-client FPS verification and `/fpttouhou perf` steady/moving averages for these slices remain deferred to real-client testing; moving wall time in later slices is also noise-sensitive and partly dominated by the fixed mock `Region:SetPoint` cost, while exact Lua instruction counts are deterministic.

## Decision

- The early 0.1.1 `/fptbench` synthetic test (no game data, procedural sprites only) found no addon-side rendering bottleneck at up to 640 sprites with additive or `BLEND` alpha on that host. That result applies only to that early synthetic no-data benchmark.
- The later real-data dense-frame Lua 5.1 benchmark found substantial steady/moving render cost in the actual Stages 1–7 renderer, and render performance slices 1–22 (0.45.0–0.88.0) reduced it heavily (Stage 1 steady 6.148→0.033 ms/frame and exact steady instructions 40,133→6,811.6 across the recorded checkpoints; see the table for per-slice paired measurements). Offline dense-frame results are not real-client FPS.
- The host client in the early synthetic setup ran around 43 fps; visible 60 fps cannot be validated without improving host framerate (lower graphics, quieter scene, fewer other addons). Real-client FPS verification of the optimized real-data renderer is deferred to real-client testing.
- Stage 1 target: fixed 60 Hz simulation, host-paced rendering, pooled 640-sprite renderer with `ADD` and `BLEND`. No addon-side 30 fps mode is needed based on the synthetic host numbers; the dense real-data renderer has also been reduced offline by the slices above.
