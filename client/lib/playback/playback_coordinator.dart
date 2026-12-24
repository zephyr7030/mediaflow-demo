import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_config.dart';
import '../core/models.dart';
import 'media_cache.dart';
import 'player_slot.dart';
import 'quality_selector.dart';

/// Optional bridge to mobile AudioEngine so PlaybackCoordinator enforces mutual exclusion
/// even when audio resumes from lock screen / notification controls.
abstract class AudioControlBridge {
  bool get isPlaying;
  Stream<bool> get playingStream;
  Future<void> pause();
}

class NoopAudioBridge implements AudioControlBridge {
  const NoopAudioBridge();

  @override
  bool get isPlaying => false;

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Future<void> pause() async {}
}

typedef FirstFrameCallback = void Function({
  required String mediaId,
  required bool preloadHit,
  required int latencyMs,
});

/// Central video playback coordinator enforcing all plan 6.3 / 6.4 / 7.4 rules:
/// 1. Single entry point for play / pause / create / dispose.
/// 2. Independent `slotId` + `mediaId` per player (no global requestId killing valid preloads).
/// 3. Window check after async initialize() -> out-of-window slots are disposed immediately.
/// 4. Preload promotion: sliding to preloaded next video (even while still initializing!)
///    promotes the slot without destroying or reloading it.
/// 5. Network `initialize()` is decoupled from `_opQueue` so swipes, pauses, tab switches,
///    detail navigation, and backgrounding execute immediately under weak networks (0ms crosstalk).
/// 6. Serialized slot lifecycle queue: dispose completes BEFORE next create -> live <= 2 strictly.
/// 7. Settle debounce (default 150ms) during rapid swiping, while immediately silencing departed video.
/// 8. High-frequency progress ticks update `progressListenable` only, avoiding full-page rebuilds.
/// 9. Disk prefetch waits until current video is stably playing, and yields bandwidth on buffering.
/// 10. Bounded automatic backoff recovery across transient (e.g. 10s) network outages, resuming at
///     the last playback position.
class PlaybackCoordinator extends ChangeNotifier {
  PlaybackCoordinator({
    required this._handleFactory,
    required this.qualitySelector,
    this.mediaCache,
    AudioControlBridge? audioBridge,
    this.settleDuration = const Duration(milliseconds: 150),
    this.initTimeout = const Duration(seconds: 10),
    this.stallDowngradeThreshold = const Duration(seconds: 3),
    this.prefetchStabilizeDelay = const Duration(milliseconds: 1500),
    this.errorRetryDelays = const [
      Duration(milliseconds: 1500),
      Duration(seconds: 3),
      Duration(seconds: 6),
      Duration(seconds: 10),
    ],
    this.enablePreload = true,
    this.onFirstFrameReady,
    this.onPageSwipe,
  }) : _audioBridge = audioBridge ?? const NoopAudioBridge() {
    _audioSub = _audioBridge.playingStream.listen((playing) {
      if (playing) {
        _pauseCurrentImmediately();
      }
    });
  }

  final VideoHandleFactory _handleFactory;
  final QualitySelector qualitySelector;
  final MediaCache? mediaCache;
  final AudioControlBridge _audioBridge;
  final Duration settleDuration;
  final Duration initTimeout;
  final Duration stallDowngradeThreshold;
  final Duration prefetchStabilizeDelay;
  final List<Duration> errorRetryDelays;
  final bool enablePreload;
  final FirstFrameCallback? onFirstFrameReady;
  final ValueChanged<int>? onPageSwipe;

  StreamSubscription<bool>? _audioSub;

  List<MediaItem> _feed = const [];
  int _currentIndex = -1;
  String? _currentMediaId;
  String? _nextMediaId;
  Duration _lastKnownPosition = Duration.zero;
  int _errorRetryAttempt = 0;

  PlayerSlot? _currentSlot;
  PlayerSlot? _preloadSlot;

  /// The video just swiped away from. Releasing a player blocks the main thread for ~30 ms, so it
  /// stays paused on its last frame until the swipe has visually settled.
  PlayerSlot? _retiredSlot;
  bool _scrolling = false;
  int _nextSlotId = 1;

  // Serializes slot state mutations and disposals ONLY (never awaits network initialize()).
  Future<void> _opQueue = Future<void>.value();
  final Set<Future<void>> _inFlightInits = {};
  int _livePlayerCount = 0;
  int _maxObservedLivePlayers = 0;

  final ValueNotifier<ProgressState> _progress = ValueNotifier(ProgressState.zero);

  Timer? _settleTimer;
  Timer? _stallTimer;
  Timer? _prefetchTimer;
  Timer? _errorRetryTimer;
  bool _feedVisible = true;
  bool _inDetail = false;
  bool _appInForeground = true;
  bool _userPaused = false;
  bool _disposed = false;

  VoidCallback? _currentListener;

  // --- Observable getters ---
  PlayerSlot? get currentSlot => _currentSlot;
  PlayerSlot? get preloadSlot => _preloadSlot;
  int get livePlayerCount => _livePlayerCount;

  /// The live player holding [mediaId], in whatever role, so a page can show its real frame.
  PlayerSlot? slotFor(String mediaId) {
    for (final slot in [_currentSlot, _preloadSlot, _retiredSlot]) {
      if (slot != null && !slot.disposed && slot.mediaId == mediaId) return slot;
    }
    return null;
  }
  int get maxObservedLivePlayers => _maxObservedLivePlayers;
  int get currentIndex => _currentIndex;
  String? get currentMediaId => _currentMediaId;
  String? get nextMediaId => _nextMediaId;
  bool get feedVisible => _feedVisible;
  bool get inDetail => _inDetail;
  ValueListenable<ProgressState> get progressListenable => _progress;

  PlaybackPhase get currentPhase => _currentSlot?.phase ?? PlaybackPhase.idle;
  PlayerSnapshot get currentSnapshot =>
      _currentSlot?.handle.snapshot ?? PlayerSnapshot.empty;

  bool get shouldPlayNow =>
      _feedVisible && !_inDetail && _appInForeground && !_userPaused && !_audioBridge.isPlaying;

  /// Updates the feed list reference without recreating existing valid slots.
  void updateFeed(List<MediaItem> items) {
    _feed = items;
    if (_currentIndex >= 0 && _currentIndex < _feed.length) {
      _currentMediaId = _feed[_currentIndex].id;
      _nextMediaId = (_currentIndex + 1 < _feed.length) ? _feed[_currentIndex + 1].id : null;
    }
  }

  void _cancelBackgroundTimers({bool cancelPrefetchDownloads = false}) {
    _stallTimer?.cancel();
    _prefetchTimer?.cancel();
    _errorRetryTimer?.cancel();
    if (cancelPrefetchDownloads) {
      mediaCache?.cancelAllPrefetch();
    }
  }

  void _schedulePrefetchWhenStable(PlayerSlot slot) {
    if (_disposed || mediaCache == null) return;
    _prefetchTimer?.cancel();
    final targetId = slot.mediaId;
    final targetSlotId = slot.slotId;
    if (prefetchStabilizeDelay == Duration.zero) {
      if (!_disposed &&
          _currentSlot?.slotId == targetSlotId &&
          _currentMediaId == targetId &&
          slot.phase == PlaybackPhase.playing) {
        mediaCache!.schedulePrefetch(_feed, _currentIndex);
      }
      return;
    }
    _prefetchTimer = Timer(prefetchStabilizeDelay, () {
      if (_disposed) return;
      if (_currentSlot?.slotId == targetSlotId &&
          _currentMediaId == targetId &&
          !slot.disposed &&
          slot.phase == PlaybackPhase.playing) {
        mediaCache?.schedulePrefetch(_feed, _currentIndex);
      }
    });
  }

  void _scheduleErrorRecoveryIfEligible(PlayerSlot slot) {
    if (_disposed || slot.isPreload || !shouldPlayNow) return;
    if (_currentSlot?.slotId != slot.slotId || slot.mediaId != _currentMediaId) return;
    if (_errorRetryAttempt >= errorRetryDelays.length) return;
    if (_errorRetryTimer?.isActive ?? false) return;

    final delay = errorRetryDelays[_errorRetryAttempt++];
    final mediaId = slot.mediaId;
    _errorRetryTimer = Timer(delay, () {
      if (_disposed || !shouldPlayNow || _currentMediaId != mediaId) return;
      final item = _findItem(mediaId);
      if (item == null) return;
      final resumePos = _lastKnownPosition;
      final now = DateTime.now();
      _enqueue(() async {
        if (_disposed || _currentMediaId != mediaId) return;
        await _disposeSlot(_currentSlot);
        _currentSlot = null;
        await _allocateAndStartInit(
          item: item,
          isPreload: false,
          seekPosition: resumePos,
          settledAt: now,
        );
      });
    });
  }

  /// Immediately silences and pauses `_currentSlot` without waiting on any queue.
  void _pauseCurrentImmediately() {
    final slot = _currentSlot;
    if (slot == null || slot.disposed) return;
    var changed = false;
    if (slot.initialized) {
      unawaited(slot.handle.pause().catchError((_) {}));
      if (slot.phase == PlaybackPhase.playing || slot.phase == PlaybackPhase.buffering) {
        slot.phase = PlaybackPhase.paused;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Called on page swipe changes. Immediately silences the departed video so old audio
  /// never bleeds onto the new page, and applies settle debounce for rapid swipes.
  void onPageChanged(int index, {bool immediate = false}) {
    if (_disposed || index < 0 || index >= _feed.length) return;
    final previousIndex = _currentIndex;
    final nextTargetId = _feed[index].id;
    final mediaChanged = _currentMediaId != nextTargetId;

    // Immediately pause old video the instant user swipes away from it (prevents crosstalk!).
    if (_currentSlot != null && _currentSlot!.mediaId != nextTargetId) {
      _pauseCurrentImmediately();
      _progress.value = ProgressState.zero;
    }

    if (mediaChanged) {
      _lastKnownPosition = Duration.zero;
      _errorRetryAttempt = 0;
    }

    _currentIndex = index;
    _currentMediaId = nextTargetId;
    _nextMediaId = (index + 1 < _feed.length) ? _feed[index + 1].id : null;
    _userPaused = false;

    if (previousIndex != -1 && previousIndex != index) {
      onPageSwipe?.call(index);
    }

    _settleTimer?.cancel();
    _cancelBackgroundTimers(cancelPrefetchDownloads: mediaChanged);

    // If target video already has a player (preloaded, still initializing, or just swiped away
    // from), promote it immediately!
    if (_reusableSlotFor(nextTargetId) != null) {
      final now = DateTime.now();
      _enqueue(() => _settleToCurrent(startPreload: true, settledAt: now));
      return;
    }

    if (immediate || settleDuration == Duration.zero) {
      final now = DateTime.now();
      _enqueue(() => _settleToCurrent(startPreload: true, settledAt: now));
    } else {
      notifyListeners();
      _settleTimer = Timer(settleDuration, () {
        if (_disposed) return;
        final settledAt = DateTime.now();
        _enqueue(() => _settleToCurrent(startPreload: true, settledAt: settledAt));
      });
    }
  }

  PlayerSlot? _reusableSlotFor(String mediaId) {
    for (final slot in [_preloadSlot, _retiredSlot]) {
      if (slot != null && !slot.disposed && slot.mediaId == mediaId) return slot;
    }
    return null;
  }

  /// The feed reports when a swipe starts and when it has visually settled. Creating and releasing
  /// players is held back in between, because both would drop frames mid-swipe.
  void setScrolling(bool scrolling) {
    if (_disposed || _scrolling == scrolling) return;
    _scrolling = scrolling;
    if (scrolling || !_feedVisible) return;
    _settleTimer?.cancel();
    final settledAt = DateTime.now();
    _enqueue(() => _settleToCurrent(startPreload: true, settledAt: settledAt));
  }

  Future<void> _releaseRetired() async {
    final slot = _retiredSlot;
    if (slot == null) return;
    await _disposeSlot(slot);
    _retiredSlot = null;
  }

  Future<void> _settleToCurrent({
    required bool startPreload,
    required DateTime settledAt,
  }) async {
    if (_disposed || _currentMediaId == null) return;
    if (!_scrolling && _retiredSlot?.mediaId != _currentMediaId) await _releaseRetired();
    final targetId = _currentMediaId!;
    final targetItem = _findItem(targetId);
    if (targetItem == null) return;

    // Case 1: Current slot already matches target.
    if (_currentSlot != null && _currentSlot!.mediaId == targetId && !_currentSlot!.disposed) {
      _currentSlot!.settleRequestedAt ??= settledAt;
      if (_currentSlot!.initialized && shouldPlayNow) {
        if (_currentSlot!.phase != PlaybackPhase.playing) await _safePlayCurrent();
      } else if (!_currentSlot!.initialized) {
        _startLoadTimerIfNeeded(_currentSlot!);
      }
      if (startPreload && enablePreload && _feedVisible && !_inDetail) {
        await _ensurePreload();
      }
      return;
    }

    // Case 2: A live player already holds the target (ready OR still initializing!) -> promote it.
    final promoted = _reusableSlotFor(targetId);
    if (promoted != null) {
      if (identical(promoted, _preloadSlot)) _preloadSlot = null;
      if (identical(promoted, _retiredSlot)) _retiredSlot = null;
      final previous = _currentSlot;
      if (_scrolling && previous != null && previous.initialized && _retiredSlot == null) {
        _detachCurrentListener(previous);
        _retiredSlot = previous;
      } else {
        await _disposeSlot(previous);
      }
      _currentSlot = promoted;
      promoted.isPreload = false;
      promoted.settleRequestedAt = settledAt;
      _attachCurrentListener(promoted);

      if (promoted.initialized) {
        await promoted.handle.setVolume(1.0);
        if (await _safePlayCurrent()) {
          _recordFirstFrameIfNeeded(promoted);
        } else if (!promoted.disposed) {
          await promoted.handle.pause();
          promoted.phase = PlaybackPhase.paused;
        }
      } else {
        // Still initializing on weak network: keep preparing, _runInitialize will start it on completion!
        promoted.phase = PlaybackPhase.preparing;
        _progress.value = ProgressState.zero;
        _startLoadTimerIfNeeded(promoted);
      }
      notifyListeners();

      if (startPreload && enablePreload && _feedVisible && !_inDetail) {
        await _ensurePreload();
      }
      return;
    }

    // Mid-swipe there is nothing to promote: the cover stays until setScrolling(false) settles.
    if (_scrolling) return;

    // Case 3: Neither matches -> dispose out-of-window slots FIRST so live count stays <= 2!
    await _disposeSlot(_currentSlot);
    _currentSlot = null;
    if (_preloadSlot != null && _preloadSlot!.mediaId != _nextMediaId) {
      await _disposeSlot(_preloadSlot);
      _preloadSlot = null;
    }
    if (_livePlayerCount >= 2) {
      await _disposeSlot(_preloadSlot);
      _preloadSlot = null;
    }

    await _allocateAndStartInit(
      item: targetItem,
      isPreload: false,
      seekPosition: _lastKnownPosition,
      settledAt: settledAt,
    );
    if (startPreload && enablePreload && _feedVisible && !_inDetail) {
      await _ensurePreload();
    }
  }

  Future<void> _ensurePreload() async {
    if (_disposed || !enablePreload || !_feedVisible || _inDetail || _scrolling) return;
    await _releaseRetired();
    final nextId = _nextMediaId;
    if (nextId == null) {
      await _disposeSlot(_preloadSlot);
      _preloadSlot = null;
      return;
    }
    if (_preloadSlot != null && _preloadSlot!.mediaId == nextId && !_preloadSlot!.disposed) {
      return;
    }
    await _disposeSlot(_preloadSlot);
    _preloadSlot = null;

    // Leave all bandwidth to the current video until it has loaded; _runInitialize calls back here.
    if (!(_currentSlot?.initialized ?? false)) return;
    if (_livePlayerCount >= 2) return;
    final nextItem = _findItem(nextId);
    if (nextItem == null) return;
    await _allocateAndStartInit(item: nextItem, isPreload: true);
  }

  /// Allocates a slot inside `_opQueue` and kicks off network `initialize()` OUTSIDE `_opQueue`
  /// so `_opQueue` is never blocked by slow networks.
  Future<void> _allocateAndStartInit({
    required MediaItem item,
    required bool isPreload,
    VideoQuality? forceQuality,
    Duration seekPosition = Duration.zero,
    DateTime? settledAt,
    bool allowOfflineAltFallback = true,
  }) async {
    if (_disposed) return;
    if (isPreload && item.id != _nextMediaId) return;
    if (!isPreload && item.id != _currentMediaId) return;
    if (_livePlayerCount >= 2) return;

    final quality = forceQuality ?? qualitySelector.selectFor(item);
    // Strict exact-quality cache lookup: NEVER substitute 360p cache when 720p was requested!
    File? cachedFile;
    if (mediaCache != null) {
      cachedFile = await mediaCache!.getCachedFile(
        item.id,
        quality,
        expectedBytes: item.sizeForQuality(quality),
      );
    }

    if (_disposed) return;
    if (isPreload && item.id != _nextMediaId) return;
    if (!isPreload && item.id != _currentMediaId) return;
    if (_livePlayerCount >= 2) return;

    final url = AppConfig.resolveUrl(item.pathForQuality(quality));
    final handle = _handleFactory(url: url, localFile: cachedFile);
    final slot = PlayerSlot(
      slotId: _nextSlotId++,
      mediaId: item.id,
      quality: quality,
      isFromCache: cachedFile != null,
      handle: handle,
      isPreload: isPreload,
      settleRequestedAt: settledAt,
    );

    _livePlayerCount += 1;
    if (_livePlayerCount > _maxObservedLivePlayers) {
      _maxObservedLivePlayers = _livePlayerCount;
    }

    if (isPreload) {
      _preloadSlot = slot;
    } else {
      _currentSlot = slot;
      _progress.value = ProgressState.zero;
      _attachCurrentListener(slot);
      _startLoadTimerIfNeeded(slot);
    }
    notifyListeners();

    late final Future<void> initTask;
    initTask = _runInitialize(
      slot: slot,
      item: item,
      seekPosition: seekPosition,
      allowOfflineAltFallback: allowOfflineAltFallback,
    ).whenComplete(() {
      _inFlightInits.remove(initTask);
    });
    _inFlightInits.add(initTask);
  }

  Future<void> _runInitialize({
    required PlayerSlot slot,
    required MediaItem item,
    required Duration seekPosition,
    required bool allowOfflineAltFallback,
  }) async {
    Object? initError;
    try {
      await slot.handle.initialize().timeout(initTimeout);
    } catch (e) {
      initError = e;
    }

    if (_disposed || slot.disposed) return;

    await _enqueueAndWait(() async {
      if (_disposed || slot.disposed) return;

      if (initError != null) {
        final stillValid = _isSlotStillActive(slot);
        if (!stillValid) {
          await _disposeSlot(slot);
          return;
        }

        // Offline fallback: ONLY when preference is `auto` (never override manual 720p/360p!)
        // and the alternate quality is actually cached on disk, switch to it with accurate `slot.quality`.
        if (allowOfflineAltFallback &&
            !slot.isPreload &&
            mediaCache != null &&
            qualitySelector.preference == QualityPreference.auto) {
          final altQuality =
              slot.quality == VideoQuality.high ? VideoQuality.low : VideoQuality.high;
          final altFile = await mediaCache!.getCachedFile(
        item.id,
        altQuality,
        expectedBytes: item.sizeForQuality(altQuality),
      );
          if (altFile != null && !_disposed && _currentMediaId == item.id) {
            final prevSettle = slot.settleRequestedAt;
            await _disposeSlot(slot);
            await _allocateAndStartInit(
              item: item,
              isPreload: false,
              forceQuality: altQuality,
              seekPosition: seekPosition,
              settledAt: prevSettle,
              allowOfflineAltFallback: false,
            );
            return;
          }
        }

        if (!slot.isPreload) _stallTimer?.cancel();
        slot.phase = PlaybackPhase.error;
        slot.errorMessage = initError.toString();
        notifyListeners();
        _scheduleErrorRecoveryIfEligible(slot);
        return;
      }

      // Post-init window & identity check:
      if (!_isSlotStillActive(slot)) {
        await _disposeSlot(slot);
        return;
      }

      slot.initialized = true;
      if (!slot.isPreload) _stallTimer?.cancel();
      await slot.handle.setLooping(true);
      if (seekPosition > Duration.zero) {
        await slot.handle.seekTo(seekPosition);
      }

      if (slot.isPreload) {
        await slot.handle.setVolume(0.0);
        await slot.handle.pause();
        slot.phase = PlaybackPhase.ready;
      } else {
        await slot.handle.setVolume(1.0);
        _syncProgressFromSlot(slot);
        if (await _safePlayCurrent()) {
          _recordFirstFrameIfNeeded(slot);
        } else if (!slot.disposed) {
          await slot.handle.pause();
          slot.phase = PlaybackPhase.paused;
        }
        await _ensurePreload();
      }
      notifyListeners();
    });
  }

  void _recordFirstFrameIfNeeded(PlayerSlot slot) {
    if (slot.firstFrameRecorded) return;
    slot.firstFrameRecorded = true;
    final settledAt = slot.settleRequestedAt;
    final ms = settledAt != null ? DateTime.now().difference(settledAt).inMilliseconds : 0;
    if (onFirstFrameReady != null) {
      debugPrint(
        'TRACE_PLAY index=$_currentIndex media=${slot.mediaId} quality=${slot.quality.name} '
        'cache=${slot.isFromCache} preloadHit=${slot.initStartedAsPreload} readyMs=${ms < 0 ? 0 : ms}',
      );
      if (settledAt != null) {
        onFirstFrameReady!(
          mediaId: slot.mediaId,
          preloadHit: slot.initStartedAsPreload,
          latencyMs: ms < 0 ? 0 : ms,
        );
      }
    }
  }

  bool _isSlotStillActive(PlayerSlot slot) {
    if (slot.isPreload) {
      return _preloadSlot?.slotId == slot.slotId &&
          (slot.mediaId == _nextMediaId || slot.mediaId == _currentMediaId);
    }
    return _currentSlot?.slotId == slot.slotId && slot.mediaId == _currentMediaId;
  }

  Future<void> _disposeSlot(PlayerSlot? slot) async {
    if (slot == null || slot.disposed) return;
    slot.disposed = true;
    if (_currentSlot?.slotId == slot.slotId) {
      _detachCurrentListener(slot);
      _currentSlot = null;
    }
    if (_preloadSlot?.slotId == slot.slotId) {
      _preloadSlot = null;
    }
    if (_retiredSlot?.slotId == slot.slotId) {
      _retiredSlot = null;
    }
    if (slot.initialized) {
      try {
        await slot.handle.pause().timeout(const Duration(milliseconds: 500), onTimeout: () {});
      } catch (_) {}
    }
    try {
      await slot.handle.dispose();
    } catch (_) {}
    if (_livePlayerCount > 0) {
      _livePlayerCount -= 1;
    }
  }

  void _syncProgressFromSlot(PlayerSlot slot) {
    final snap = slot.handle.snapshot;
    if (snap.position > Duration.zero) {
      _lastKnownPosition = snap.position;
    }
    _progress.value = ProgressState(
      position: snap.position,
      buffered: snap.bufferedEnd,
      duration: snap.duration,
    );
  }

  void _attachCurrentListener(PlayerSlot slot) {
    _detachCurrentListener(slot);
    _currentListener = () {
      if (_disposed || slot.disposed || _currentSlot?.slotId != slot.slotId) return;
      final snap = slot.handle.snapshot;

      if (snap.position > Duration.zero) {
        _lastKnownPosition = snap.position;
      }

      // Update dedicated progress listenable (only BufferedProgressBar listens to this!).
      _progress.value = ProgressState(
        position: snap.position,
        buffered: snap.bufferedEnd,
        duration: snap.duration,
      );

      final prevPhase = slot.phase;
      final prevErr = slot.errorMessage;

      if (snap.hasError) {
        slot.phase = PlaybackPhase.error;
        slot.errorMessage = snap.errorDescription;
        _stallTimer?.cancel();
        _prefetchTimer?.cancel();
        mediaCache?.cancelAllPrefetch('current_video_error');
        _scheduleErrorRecoveryIfEligible(slot);
      } else if (snap.isBuffering) {
        slot.phase = PlaybackPhase.buffering;
        // Yield 100% of bandwidth to current video while buffering.
        _prefetchTimer?.cancel();
        mediaCache?.cancelAllPrefetch('current_video_buffering');
        _startStallTimerIfNeeded(slot);
      } else {
        if (snap.isInitialized) _stallTimer?.cancel();
        if (snap.isCompleted) {
          slot.phase = PlaybackPhase.completed;
        } else if (snap.isPlaying) {
          slot.phase = PlaybackPhase.playing;
          _errorRetryAttempt = 0;
          _errorRetryTimer?.cancel();
          if (prevPhase != PlaybackPhase.playing) {
            _schedulePrefetchWhenStable(slot);
          }
        } else if (snap.isInitialized && slot.initialized && prevPhase != PlaybackPhase.ready) {
          // `ready` means play() is already on its way; calling it paused would flash the play icon.
          slot.phase = PlaybackPhase.paused;
          _prefetchTimer?.cancel();
        }
      }

      // Only rebuild page/tile listeners when phase or error actually changes!
      if (slot.phase != prevPhase || slot.errorMessage != prevErr) {
        notifyListeners();
      }
    };
    slot.handle.addListener(_currentListener!);
  }

  void _detachCurrentListener(PlayerSlot slot) {
    if (_currentListener != null) {
      slot.handle.removeListener(_currentListener!);
      _currentListener = null;
    }
  }

  /// A first load that takes too long counts as a stall, so `auto` can drop to 360p before the
  /// init timeout. Cached files are local, so a lower quality would not help them.
  void _startLoadTimerIfNeeded(PlayerSlot slot) {
    if (slot.isFromCache || !shouldPlayNow) return;
    _startStallTimerIfNeeded(slot);
  }

  void _startStallTimerIfNeeded(PlayerSlot slot) {
    if (slot.quality == VideoQuality.low) return;
    if (qualitySelector.preference == QualityPreference.high) return;
    if (_stallTimer?.isActive ?? false) return;
    final item = _findItem(slot.mediaId);
    if (item == null || item.mediaPathLow == null) return;

    _stallTimer = Timer(stallDowngradeThreshold, () {
      if (_disposed || slot.disposed || _currentSlot?.slotId != slot.slotId) return;
      final snap = slot.handle.snapshot;
      if (snap.isInitialized && !snap.isBuffering) return;
      final pos = slot.handle.snapshot.position > Duration.zero
          ? slot.handle.snapshot.position
          : _lastKnownPosition;
      _lastKnownPosition = pos;
      qualitySelector.forceDowngradeAuto();
      _enqueue(() async {
        if (slot.disposed || slot.mediaId != _currentMediaId) return;
        await _disposeSlot(_preloadSlot);
        _preloadSlot = null;
        await _disposeSlot(_currentSlot);
        _currentSlot = null;
        await _allocateAndStartInit(
          item: item,
          isPreload: false,
          forceQuality: VideoQuality.low,
          seekPosition: pos,
          settledAt: DateTime.now(),
        );
      });
    });
  }

  bool _mayPlay(PlayerSlot slot) =>
      !_disposed &&
      !slot.disposed &&
      _currentSlot?.slotId == slot.slotId &&
      slot.mediaId == _currentMediaId &&
      shouldPlayNow;

  /// Plays the current slot and returns whether it is playing. The user can swipe away or
  /// background the app during any `await` here, so permission is re-checked around `play()`.
  Future<bool> _safePlayCurrent({bool takeOverAudio = false}) async {
    final slot = _currentSlot;
    if (slot == null || slot.disposed || !slot.initialized) return false;
    if (takeOverAudio && _audioBridge.isPlaying) {
      await _audioBridge.pause();
    }
    if (!_mayPlay(slot)) return false;
    await slot.handle.setVolume(1.0);
    if (!_mayPlay(slot)) return false;
    await slot.handle.play();
    if (!_mayPlay(slot)) {
      if (!slot.disposed) {
        await slot.handle.pause();
        slot.phase = PlaybackPhase.paused;
        notifyListeners();
      }
      return false;
    }
    slot.phase = PlaybackPhase.playing;
    _errorRetryAttempt = 0;
    _errorRetryTimer?.cancel();
    _syncProgressFromSlot(slot);
    _schedulePrefetchWhenStable(slot);
    notifyListeners();
    return true;
  }

  /// Brings the feed back after a tab switch, detail page or background. If the page changed
  /// while its settle timer was cancelled, the slot still holds the old video, so settle first.
  Future<void> _resumeFeed() async {
    if (!_feedVisible || _inDetail || !_appInForeground || _currentMediaId == null) return;
    final slot = _currentSlot;
    if (slot == null || slot.disposed || slot.mediaId != _currentMediaId) {
      await _settleToCurrent(startPreload: true, settledAt: DateTime.now());
      return;
    }
    if (shouldPlayNow) {
      if (slot.phase == PlaybackPhase.error) {
        retryCurrent();
      } else if (slot.initialized) {
        await _safePlayCurrent();
      } else {
        _startLoadTimerIfNeeded(slot);
      }
    }
    await _ensurePreload();
  }

  // --- Public controls ---
  Future<void> togglePlayPause() async {
    final slot = _currentSlot;
    // Until the new page settles, the slot still belongs to the page the user just left.
    if (slot == null || slot.disposed || slot.mediaId != _currentMediaId) return;
    if (slot.phase == PlaybackPhase.error) {
      retryCurrent();
      return;
    }
    if (!slot.initialized) return;
    if (slot.handle.snapshot.isPlaying) {
      _userPaused = true;
      _prefetchTimer?.cancel();
      await slot.handle.pause();
      slot.phase = PlaybackPhase.paused;
    } else {
      _userPaused = false;
      await _safePlayCurrent(takeOverAudio: true);
    }
    notifyListeners();
  }

  Future<void> seekTo(Duration position) async {
    final slot = _currentSlot;
    if (slot == null || slot.disposed || !slot.initialized) return;
    final dur = slot.handle.snapshot.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (dur > Duration.zero && position > dur ? dur : position);
    _lastKnownPosition = clamped;
    await slot.handle.seekTo(clamped);
    _syncProgressFromSlot(slot);
  }

  Future<void> seekRelative(Duration delta) async {
    final slot = _currentSlot;
    if (slot == null || slot.disposed || !slot.initialized) return;
    await seekTo(slot.handle.snapshot.position + delta);
  }

  void retryCurrent() {
    if (_disposed || _currentMediaId == null) return;
    final item = _findItem(_currentMediaId!);
    if (item == null) return;
    _userPaused = false;
    _errorRetryAttempt = 0;
    _errorRetryTimer?.cancel();
    final resumePos = _lastKnownPosition;
    final now = DateTime.now();
    _enqueue(() async {
      await _disposeSlot(_currentSlot);
      _currentSlot = null;
      await _allocateAndStartInit(
        item: item,
        isPreload: false,
        seekPosition: resumePos,
        settledAt: now,
      );
      if (enablePreload && _feedVisible && !_inDetail) {
        await _ensurePreload();
      }
    });
  }

  void switchQualityNow() {
    if (_disposed || _currentMediaId == null) return;
    final item = _findItem(_currentMediaId!);
    if (item == null) return;
    final pos = _currentSlot?.handle.snapshot.position ?? _lastKnownPosition;
    _lastKnownPosition = pos;
    _errorRetryAttempt = 0;
    _errorRetryTimer?.cancel();
    final now = DateTime.now();
    _enqueue(() async {
      await _disposeSlot(_preloadSlot);
      _preloadSlot = null;
      await _disposeSlot(_currentSlot);
      _currentSlot = null;
      await _allocateAndStartInit(
        item: item,
        isPreload: false,
        seekPosition: pos,
        settledAt: now,
      );
      if (enablePreload && _feedVisible && !_inDetail) {
        await _ensurePreload();
      }
    });
  }

  void setFeedVisible(bool visible) {
    if (_feedVisible == visible) return;
    _feedVisible = visible;
    _scrolling = false;
    _settleTimer?.cancel();
    if (!visible) {
      _cancelBackgroundTimers(cancelPrefetchDownloads: true);
      _pauseCurrentImmediately();
    }
    notifyListeners();
    _enqueue(() async {
      if (!visible) {
        await _releaseRetired();
        await _disposeSlot(_preloadSlot);
        _preloadSlot = null;
        notifyListeners();
      } else {
        await _resumeFeed();
      }
    });
  }

  void enterDetail() {
    if (_inDetail) return;
    _inDetail = true;
    setScrolling(false);
    _cancelBackgroundTimers();
    _pauseCurrentImmediately();
  }

  void exitDetail() {
    if (!_inDetail) return;
    _inDetail = false;
    _enqueue(_resumeFeed);
  }

  void onAppLifecycleChanged(bool foreground) {
    if (_appInForeground == foreground) return;
    _appInForeground = foreground;
    if (!foreground) {
      _cancelBackgroundTimers();
      _pauseCurrentImmediately();
    } else {
      _enqueue(_resumeFeed);
    }
  }

  MediaItem? _findItem(String id) {
    for (final it in _feed) {
      if (it.id == id) return it;
    }
    return null;
  }

  /// Exposed for unit tests to await completion of both queued lifecycle ops and in-flight inits.
  Future<void> get idle async {
    while (true) {
      await _opQueue;
      if (_inFlightInits.isEmpty) break;
      await Future.wait(List<Future<void>>.from(_inFlightInits));
    }
  }

  /// Awaits only the immediate slot lifecycle queue (without waiting for slow in-flight network inits).
  Future<void> get queueIdle => _opQueue;

  void _enqueue(Future<void> Function() task) {
    _enqueueAndWait(task);
  }

  Future<void> _enqueueAndWait(Future<void> Function() task) {
    final next = _opQueue.then((_) async {
      if (_disposed) return;
      try {
        await task();
      } catch (_) {}
    });
    _opQueue = next;
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    _settleTimer?.cancel();
    _cancelBackgroundTimers(cancelPrefetchDownloads: true);
    _audioSub?.cancel();
    unawaited(_disposeSlot(_retiredSlot));
    unawaited(_disposeSlot(_preloadSlot));
    unawaited(_disposeSlot(_currentSlot));
    _progress.dispose();
    super.dispose();
  }
}
