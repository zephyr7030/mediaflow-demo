# MediaFlow Architecture

## Overview

MediaFlow is a minimal Monorepo combining a cross-platform Flutter client (Android + Windows) with a local FastAPI + SQLite server. All media paths returned by the server are relative (`/media/...`) and resolved on the client using `--dart-define=API_BASE_URL=...`, so the same backend serves Windows desktop, USB-connected Android devices (`adb reverse`), and emulators (`10.0.2.2`) simultaneously.

```text
Flutter Client (Android / Windows)
  ├── UI (Feed / Detail / Comments / Audio[Android])
  │     └── BufferedProgressBar listens to progressListenable (10Hz isolated repaint)
  ├── Shared MediaRepository (keyed by mediaId; confirmed vs desired like state)
  ├── PlaybackCoordinator (single player lifecycle owner; live slots <= 2)
  │     ├── _opQueue (fast slot allocate/dispose/promote; never awaits network init)
  │     ├── VideoPlayerHandle (video_player: ExoPlayer on Android, fvp on Windows)
  │     ├── MediaCache (Dio + CancelToken + .part atomic rename, exact-quality lookup)
  │     ├── QualitySelector (720p ~1.9Mbps / 360p ~488kbps auto-downgrade & recovery)
  │     └── AudioEngine [Android only] (single just_audio_background player)
  └── ApiClient (Dio + RetryInterceptor; Riverpod retry disabled)
          │ HTTP (profile/debug) or HTTPS (optional reverse proxy)
          ▼
FastAPI Server (python -m app.main -> HOST:PORT from .env, default 127.0.0.1:8090)
  ├── /api/*    REST API -> SQLite (WAL, foreign_keys=ON, busy_timeout=5000)
  └── /media/*  StaticFiles (HTTP Range 206, Starlette >= 1.3.1) + dev weak-net sim
```

## Key Invariants

1. **Single Source of Truth for Media & Interactions**: `MediaRepository` holds media items keyed by `id`. Feed, Detail, and Comments all read from the same repository so counts never drift.
2. **Idempotent, Serialized Likes**: `PUT /api/media/{id}/like` and `DELETE /api/media/{id}/like` are idempotent. The client maintains both `confirmed` and `desired` states and serializes in-flight requests per `mediaId`. Stale feed responses started before the latest like confirmation never overwrite newer like fields.
3. **Non-Blocking, Bounded Video Playback (`livePlayerCount <= 2`)**:
   - `PlaybackCoordinator` serializes slot allocation and disposal through `_opQueue` (counting completed disposals), while running network `handle.initialize()` outside `_opQueue`.
   - Swiping away, entering Detail, switching tabs, minimizing, or starting external audio pauses the active player **immediately** without waiting behind slow weak-network preload initialization.
   - Swiping onto a preload slot whose `initialize()` is still in flight promotes that slot directly to `currentSlot` without destroying or reloading it.
   - Releasing a player that is still loading cancels its creation first (`FvpCreateCancellation`). On Windows, fvp's `create()` waits for the network and `VideoPlayerController.dispose()` waits for `create()`, so without this a slow video would block the next one.
   - The next video is preloaded only after the current one has loaded, and permission to play is re-checked right before and after `play()`.
4. **Isolated 10 Hz Progress Updates**: Playback position/buffer updates flow through `PlaybackCoordinator.progressListenable` (`ValueListenable<ProgressState>`) directly to `BufferedProgressBar`, causing zero full-page `FeedPage` rebuilds during steady playback.
5. **Audio/Video Mutual Exclusion**: The coordinator subscribes directly to `AudioEngine.playingStream` (reflecting the real player state, including lock-screen/notification actions) and pauses video whenever audio starts.
6. **Single Retry Layer**: Exponential backoff + jitter + `Retry-After` lives exclusively in `RetryInterceptor`. Riverpod 3's built-in retry is explicitly disabled (`retry: (_, _) => null`).
