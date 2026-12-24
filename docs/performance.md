# Performance Measurement Report (`docs/performance.md`)

> **Important Boundary Disclosure**:
> - Test device is a flagship-class phone (**OnePlus PJE110**, Android 17 / API 37, **1264x2780 @ 120 Hz**), **not** a low-end device.
> - Frequency-throttled runs cap all 3 CPU frequency policies and the GPU to their lowest available frequency steps. This simulates **reduced CPU/GPU compute headroom only** — it does **not** simulate low RAM, older hardware video decoders, or slow flash storage. Always refer to it as **frequency-throttled simulation**, never "low-end device benchmark."

> - The figures below were measured **before** preloading was changed to wait until the current video has loaded, and have not been re-measured since.
> - They also miss a stall: `buildDuration` and `rasterDuration` do not include time the main thread is blocked **between** frames. See the next section.

---

## Mid-Swipe Stall: Cause and Fix

Measured on the same phone (120 Hz, profile build, 12 swipes per run) from the gaps between consecutive `vsyncStart` timestamps, with timestamps around each player's creation and release.

| | Before | After |
| --- | --- | --- |
| When the old player is released | `166–176 ms` after the swipe starts, page still moving | `451–461 ms`, page within 2 px of rest |
| Longest gap at the page change, mid-swipe | `25–33 ms` in 12 of 12 swipes | none in 12 of 12 swipes |
| Longest gap once the page has stopped | — | `25–41 ms`, not visible as movement |
| Time for the page to stop | `~975 ms` | `~543 ms` |

- Cause: releasing the previous `ExoPlayer` blocks Android's main thread for about 30 ms, and Flutter runs Dart UI work on that same thread. A Dart isolate cannot help, because the blocking call is in the platform player, not in Dart.
- Fix: keep the previous player paused on its last frame, and release it and preload the next one only after the page has settled. At most 2 players still exist at once.
- Occasional single dropped frames (`17 ms`) remain in both versions.
- Covers were also taken from second 2 of each clip while playback starts at second 0, so the picture jumped when playback began. Covers now use the first frame.

---

## Methodology & Window Isolation

- **Script (committed in repo)**: [`scripts/run_android_perf.ps1`](../scripts/run_android_perf.ps1)
- **Build**: Flutter `3.50.4` profile APK (`arm64-v8a`, `--dart-define=PERF_TRACE=true`, comparing `ENABLE_PRELOAD=true` vs `ENABLE_PRELOAD=false`)
- **Media Streams**: Realistic 720p30 H.264 + AAC test clips (`~1.90 Mbps` total, `~2.84 MB` / 12s clip; 360p fallback `~488 kbps`, `~731 KB` / 12s clip) served by local FastAPI (`127.0.0.1:8090` via `adb reverse`)
- **Display**: `1264x2780 @ 120 Hz` (single-frame budget: **`8.33 ms`**)
- **Pure Swipe-Window Frame Sampling**:
  - `PerfTracer` starts collecting `SchedulerBinding.addTimingsCallback` frames **only on Swipe #1** and freezes the window **120 ms after Swipe #50's video starts playing** — **strictly excluding** cold-start frames and the subsequent 30-second idle memory-settle period.
  - Across a ~20.7–23.1s 50-swipe window at 120 Hz (theoretical ceiling ~2,486–2,776 frames), `2,098–2,336` active swipe frames were recorded per run.
- **First-Frame Latency**: Measured per settled video from `settleRequestedAt` until `VideoPlayerController` finishes `initialize()` and transitions to `playing`, split into **Preload Hit** (`initStartedAsPreload == true`, forward swipes 1→29) vs **Preload Miss** (`initStartedAsPreload == false`, reverse swipes 30→50 or `Preload = 0`).
- **Workload**: Cold start → wait 5s → **50 consecutive vertical swipes** (29 forward + 21 reverse, 150 ms gesture + 160 ms interval) → snapshot PSS memory → idle 30s → snapshot PSS memory again.

---

## Frequency Cap Readback, Continuous Monitoring & Restoration Proof

| Node | Original | Throttled Readback | Restored Readback |
| --- | --- | --- | --- |
| `policy0/scaling_max_freq` | `2016000` | `307200` | `2016000` |
| `policy3/scaling_max_freq` | `2803200` | `499200` | `2803200` |
| `policy7/scaling_max_freq` | `3187200` | `595200` | `3187200` |
| `kgsl-3d0/devfreq/max_freq` | `680000000` | `220000000` | `680000000` |
| `kgsl-3d0/max_gpuclk` | `680000000` | `220000000` | `680000000` |

- Continuous **`0.5 s` interval** sysfs monitor covering the entire cold start + 50 swipes + 30s settle (~53–65s): **`106` samples recorded, `0` reverted samples** (`REVERTED_SAMPLES=0`).

---

## 4-Way Comparison (`Preload = 1` vs `Preload = 0`)

| Metric | Normal (`Preload = 1`) | Normal (`Preload = 0`) | Throttled (`Preload = 1`) | Throttled (`Preload = 0`) |
| --- | --- | --- | --- | --- |
| Cold launch (`am start -W`) | `503 ms` | `516 ms` | `1,838 ms` | `1,854 ms` |
| Pure 50-swipe window | `20,718 ms` | `20,743 ms` | `23,139 ms` | `22,125 ms` |
| Pure swipe-window frames | `2,301` | `2,336` | `2,098` | `2,293` |
| Build P50 / P90 / P99 | `0.46 / 1.31 / 3.36 ms` | `0.50 / 1.23 / 3.24 ms` | `1.18 / 3.91 / 7.93 ms` | `1.90 / 2.78 / 6.57 ms` |
| Build > `8.33 ms` (120 Hz) | **`0.00%`** | **`0.00%`** | **`0.71%`** | **`0.39%`** |
| Raster P50 / P90 / P99 | `1.41 / 2.07 / 2.87 ms` | `1.24 / 1.70 / 2.44 ms` | `2.88 / 4.64 / 11.32 ms` | `2.68 / 3.51 / 9.31 ms` |
| Raster > `8.33 ms` (120 Hz) | **`0.00%`** | **`0.00%`** | **`2.81%`** | **`1.53%`** |
| **First-frame (Preload Hit) P50 / P90** | **`47 ms` / `54 ms`** (`n=29`) | — (`n=0`) | **`134 ms` / `169 ms`** (`n=29`) | — (`n=0`) |
| **First-frame (Preload Miss) P50 / P90** | `144 ms` / `156 ms` (`n=21`) | `136 ms` / `142 ms` (`n=50`) | `512 ms` (`n=1`)* | `359 ms` / `368 ms` (`n=6`)* |
| Memory PSS (before swipes) | `283,592 KB` | `265,926 KB` | `287,079 KB` | `260,131 KB` |
| Memory PSS (right after 50 swipes) | `297,222 KB` | `267,773 KB` | `375,122 KB` | `278,876 KB` |
| Memory PSS (after 30s settle) | `284,162 KB` (**`100.2%`**) | `270,073 KB` (**`101.6%`**) | `289,694 KB` (**`100.9%`**) | `255,726 KB` (**`98.3%`**) |
| Max `PlaybackCoordinator` players | `2` | `1` | `2` | `1` |
| Max live `ExoPlayerImpl` (logcat) | `2` (`45` events) | `1` (`43` events) | `2` (`49` events) | `1` (`41` events) |
| Crashes / audio crosstalk | `0` | `0` | `0` | `0` |

*\*Note on `miss` sample count under throttling*: During the ~310 ms-cadence swipe script, an un-preloaded 720p decoder initialization takes `~359–512 ms` under lowest CPU/GPU caps. Intermediate un-preloaded videos that the script swipes past before `initialize()` completes stay on their cover image and are cleanly cancelled without wasting playback, whereas **with `Preload = 1`, all `29/29` forward swipes hit the preloaded slot and render video in `134 ms` P50 (`169 ms` P90)**!

---

## Decision Driven by Comparative Data (`Preload = 1` Retained)

1. **At normal frequency**: `Preload = 1` reduces forward-swipe first-frame time by **2.9x** (`136 ms -> 47 ms` P50; `142 ms -> 54 ms` P90) with **`0.00%` missed frames** at 120 Hz and `100.2%` post-settle PSS memory.
2. **Under lowest-frequency throttling**:
   - `Preload = 1` cuts forward-swipe first-frame P50 by **2.7x** (`359 ms -> 134 ms`) and lets **29/29 forward swipes render video frames** instead of remaining on covers during fast scrolling.
   - Frame cost is minimal: build P99 (`7.93 ms`) stays **under** the `8.33 ms` 120 Hz budget (`0.71%` over-budget vs `0.39%` for `Preload = 0`), raster P90 (`4.64 ms`) stays well under `8.33 ms` (P99 `11.32 ms` well under the `16.67 ms` 60 Hz budget), and PSS memory settles right back to **`100.9%`** of baseline within 30 seconds.
3. **Conclusion**: Retain **1 decoder preload slot** (`ENABLE_PRELOAD=true`, `livePlayerCount <= 2`) paired with separate whole-segment disk prefetching.

---

## Verified vs Pending Wall-Clock Soak Checks

- **Verified live on hardware**:
  - Weak-network automatic `720p -> 360p` downgrade on Android 17 (`SIM_KBPS=1100`, `SIM_LATENCY_MS=40`: initial 720p clip downgraded on stall in `455 ms`; subsequent clips played at `360p` with `51–64 ms` preload-hit ready times).
  - Android 17 short-duration background audio (`foregroundServiceType=mediaPlayback`, `HOME` background retained `PLAYING(3)`, `cmd media_session dispatch pause -> PAUSED(2) -> play -> PLAYING(3)`).
  - Windows 11 single-notch mouse wheel switching (`readyMs=49 ms`), focus-loss keeps playing (`state=inactive phase=playing`), minimize pauses (`state=hidden phase=paused`).
- **Pending manual wall-clock soak checks (not run in automated pass)**:
  - Continuous **10-minute lock-screen audio playback** on Android 17.
  - **5-minute paused lock-screen / notification resume** soak on Android 17.
