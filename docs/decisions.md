# Design Decisions (`docs/decisions.md`)

> Disclosure: Code in this repository was written with AI assistance. Project direction, plan revisions, code review, hardware validation, and acceptance decisions were performed by the repository owner.

Each decision records: **Problem**, **Choice**, **Rejected Alternative**, and **Evidence**.

---

## 1. Idempotent `PUT`/`DELETE` Likes Instead of Toggle

- **Problem**: A `POST /like` toggle flips server state when retried after a dropped response or double-tap.
- **Choice**: `PUT /api/media/{id}/like` sets liked; `DELETE /api/media/{id}/like` unlikes. Both return `{media_id, is_liked, like_count}`.
- **Rejected Alternative**: Toggle endpoint (`POST /like`).
- **Evidence**: `server/tests/test_api.py::test_idempotent_like_put_and_delete` verifies 5 repeated `PUT` calls increase count by exactly 1; `test_dev_drop_like_response_executes_write` confirms simulated dropped response (`503`) converges cleanly.

## 2. Desired vs Confirmed Like State with Serial Per-Video Submission

- **Problem**: Even with idempotent `PUT`/`DELETE`, concurrent out-of-order requests from rapid taps can leave server and UI inconsistent.
- **Choice**: `MediaRepository` keeps `confirmedLiked`/`confirmedCount` and `desiredLiked` per `mediaId`, allows only one in-flight request per video, and re-flushes if the user taps while a request is pending.
- **Rejected Alternative**: Firing parallel HTTP requests on every tap.
- **Evidence**: `client/test/media_repository_test.dart` verifies 9 rapid taps keep `inFlight == 1`, converge UI + server to the odd-tap state, revert on error, and ignore stale feed refreshes.

## 3. Comment `client_id` Bound to Draft Signature `(author, content)`

- **Problem**: Reusing a single `_pendingClientId` across user edits causes the server's idempotency check (`SELECT ... WHERE client_id = ?`) to return the old comment (`200 OK`) and silently discard edits made after a dropped response.
- **Choice**: Bind `_pendingClientId` to the exact `(author, content)` signature; retry with unchanged text reuses `client_id`, while modifying either field invalidates `_pendingClientId` and mints a fresh UUID.
- **Rejected Alternative**: Keeping one `_pendingClientId` until submission succeeds regardless of text edits.
- **Evidence**: `client/test/ui_regression_test.dart` (`P2-2`) verifies both unchanged-retry deduplication and fresh `client_id` generation upon editing.

## 4. Shared `MediaRepository` Keyed by Video ID & Cached Coordinator in `DetailPage`

- **Problem**: Feed and Detail pages holding separate model copies drift out of sync; calling `ref.read(...)` inside `DetailPage.dispose()` throws in Riverpod 3, leaving `_inDetail` stuck `true` and breaking subsequent autoplay/preload.
- **Choice**: Store media items in `MediaRepository` keyed by ID; cache `PlaybackCoordinator` in `DetailPage.initState()` and invoke `_coordinator?.exitDetail()` in `dispose()` without touching `ref`.
- **Rejected Alternative**: Passing `MediaItem` snapshots via route extras or reading `ref` in `dispose()`.
- **Evidence**: `client/test/ui_regression_test.dart` (`P1-1`) and real-device Android E2E trace (`Detail -> Back -> Swipe` hits preload in `51 ms` and auto-plays).

## 5. Decoupling Network `initialize()` from `_opQueue` & In-Place Promotion of Initializing Preloads

- **Problem**: Awaiting `handle.initialize()` (up to 10s on weak networks) inside `_opQueue` blocks subsequent pauses and disposals — causing old-video audio crosstalk on swipe, delayed pause on background/detail/tab switch, and premature disposal/reload when swiping onto an still-initializing preload slot.
- **Choice**: `_opQueue` serializes only fast slot state transitions and disposals (`livePlayerCount <= 2` still counts completed disposals), while `handle.initialize()` runs outside `_opQueue` and re-enters `_opQueue` on completion. Departed videos pause synchronously on swipe/detail/tab/background, and still-initializing preload slots are promoted in place without recreation.
- **Rejected Alternative**: Running `await handle.initialize()` inside `_opQueue`.
- **Windows caveat**: On Windows, fvp's `create()` itself waits for the network, and `VideoPlayerController.dispose()` waits for `create()`. `RealVideoPlayerHandle` therefore runs `initialize()` inside `FvpCreateCancellation` and cancels it before disposing; otherwise the dispose step would still block `_opQueue`.
- **Slow first load**: A current video that has not loaded within the 3 s stall threshold counts as stalled, so `auto` drops to 360p instead of retrying 720p until the 10 s timeout.
- **Evidence**: `client/test/coordinator_test.dart` (`P1-2 & P1-5`, `P1-3`, `Rule 3–6`, `Slow first load ...`, `Preload starts only after ...`) and `client/test/player_handle_test.dart`.

## 6. Isolated 10 Hz `progressListenable` vs Structural `PlaybackCoordinator` Notifications

- **Problem**: Calling `PlaybackCoordinator.notifyListeners()` on every ~100 ms `VideoPlayerController` progress tick rebuilds the entire `FeedPage` and `PageView` 10 times per second.
- **Choice**: Emit position/buffer updates through `ValueListenable<ProgressState>` consumed solely by `BufferedProgressBar`, and call `PlaybackCoordinator.notifyListeners()` only when playback phase, slot identity, or error changes.
- **Rejected Alternative**: Watching full player value snapshots at the page level.
- **Evidence**: `client/test/coordinator_test.dart` (`P2-6`) verifies 20 consecutive position ticks fire `progressListenable` 20 times with `0` coordinator rebuild notifications.

## 7. Whole-Segment Disk Cache via Dio + `CancelToken` & Exact-Quality Lookup

- **Problem**: `flutter_cache_manager 3.6.0` lacks a `CancelToken` abort API on `downloadFile()`; falling back to `getAnyCachedFile()` plays cached `360p` even when the user manually selects `720p` while displaying a `720p` badge.
- **Choice**: Custom `MediaCache` using `dio.download` to `.part` + `CancelToken` + atomic rename (max 24 files, LRU by mtime). Lookups strictly match the requested `VideoQuality`; alternate-quality cache fallback happens only on network failure in `auto` mode and updates `slot.quality` to the actual fallback quality.
- **Rejected Alternative**: `getAnyCachedFile()` unconditional fallback or `flutter_cache_manager` without mid-flight cancellation.
- **Evidence**: `client/test/coordinator_test.dart` (`P2-1`) and live `1100 kbps` Android E2E test (`m3_weaknet_360p.png`).

## 8. Retaining 1 Decoder Preload Slot (`Preload = 1` vs `Preload = 0`)

- **Problem**: Need quantitative proof of whether 1 decoder preload slot improves first-frame latency enough to justify its frame-time and memory cost under reduced compute headroom.
- **Choice**: Keep **1 decoder preload slot** (`ENABLE_PRELOAD=true`, `livePlayerCount <= 2`) plus separate disk prefetching.
- **Rejected Alternative**: `Preload = 0` (on-demand initialization only) or `>= 2` preload decoders.
- **Evidence**: 4-way pure swipe-window profile benchmark on `PJE110` (120 Hz, `8.33 ms` budget, 720p ~1.9 Mbps clips; full table in [docs/performance.md](performance.md)):
  - **Normal frequency**: `Preload = 1` cuts forward-swipe first-frame P50 from **`136 ms` to `47 ms`** (~2.9x faster) with **`0.00%`** build/raster frames over the `8.33 ms` 120 Hz budget.
  - **Frequency-throttled simulation**: `Preload = 1` cuts forward-swipe first-frame P50 from **`359 ms` to `134 ms`** (~2.7x faster, allowing 29 vs 6 clips to render video during ~310 ms-cadence scrolling) while keeping build P99 (`7.93 ms`) within the `8.33 ms` 120 Hz budget and settling back to `100.9%` baseline PSS memory after 30s.

## 9. Windows Desktop Input, Lifecycle & Audio Spike

- **Problem**: `PageView`'s built-in `Scrollable` pointer-scroll handler cancels `animateToPage` on a single wheel notch and bounces back to the previous page; pausing on `AppLifecycleState.inactive` pauses playback merely when clicking another desktop window; `just_audio_windows 0.2.4` has open issues and CP936 build warnings.
- **Choice**:
  - Use `NeverScrollableScrollPhysics` on Windows `PageView` + `PointerSignalResolver.register` for crisp single-notch wheel switching.
  - Ignore `onInactive` on desktop so playback pauses only on `onHide`/`onPause` (window minimize) and resumes on restore.
  - Keep first-phase Windows video-only (`just_audio_windows 0.2.4` failed default CP936 MSVC build with `C4819 -> C2220`, passed 50/50 track switches + 20/20 `fvp` coexistence after adding `/utf-8`; deferred to optional O1).
- **Evidence**: `client/test/ui_regression_test.dart` (`P1-4 & P2-3`) + live Win32 empirical trace on Windows 11 (`mouse_event -120` -> `index=1 readyMs=49ms`; focus loss -> `state=inactive phase=playing`; `SW_MINIMIZE` -> `state=hidden phase=paused`).

## 10. Scope & Boundaries of Frequency-Throttled Simulation

- **What it shows**: Frame build/raster timings, first-frame latency, and player lifecycle stability under reduced CPU/GPU compute headroom.
- **What it does NOT show**: Low-RAM OOM pressure, older hardware video decoders, or slow flash storage. Always labeled **frequency-throttled simulation**, never "low-end device benchmark."
