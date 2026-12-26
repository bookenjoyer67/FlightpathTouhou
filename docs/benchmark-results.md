# Rendering benchmark results

Client under test: WoW Forever 1.60 via Proton, UI scale 0.63, display 144 Hz, foreground FPS cap uncapped (`maxFPSForeground=0`), `vsync=0`. Source: chat screenshots of `/fptbench run` provided by the user.

## 0.1.1 — complete eight-scenario run (2026-12-26 15:14:00)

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

## 0.1.0 — initial run (2026-12-25 13:56:54), for history

Five scenarios: `add-100` 47.2 fps, `add-250` 47.9, `add-400` 47.1, `add-640` 39.2, `alpha-640` 42.5 (invalid: the client rejected `"ALPHA"`). That run lacked baselines, so the ~48 fps ceiling could not be separated from addon cost. The fixes and baselines were added in 0.1.1.

## Decision

- No addon-side rendering bottleneck was found at up to 640 sprites with additive or `BLEND` alpha.
- The host client in this setup runs around 43 fps; visible 60 fps cannot be validated without improving host framerate (lower graphics, quieter scene, fewer other addons). The benchmark can be rerun to check headroom if that changes.
- Stage 1 target: fixed 60 Hz simulation, host-paced rendering, pooled 640-sprite renderer with `ADD` and `BLEND`. No addon-side 30 fps mode is needed based on these numbers.
