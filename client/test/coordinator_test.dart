import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/playback/media_cache.dart';
import 'package:mediaflow_demo/playback/playback_coordinator.dart';
import 'package:mediaflow_demo/playback/player_slot.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';
import 'package:video_player/video_player.dart';

class FakeVideoHandle implements VideoPlayerHandle {
  FakeVideoHandle({
    required this.url,
    this.localFile,
    this.initCompleter,
    this.failInit = false,
  });

  final String url;
  final File? localFile;
  final Completer<void>? initCompleter;
  final bool failInit;
  final List<VoidCallback> _listeners = [];

  bool initialized = false;
  bool playing = false;
  bool buffering = false;
  bool hasError = false;
  String? errorDescription;
  bool disposed = false;
  double volume = 1.0;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  Duration position = Duration.zero;
  Duration duration = const Duration(seconds: 12);

  @override
  VideoPlayerController? get nativeController => null;

  @override
  PlayerSnapshot get snapshot => PlayerSnapshot(
        isInitialized: initialized,
        isPlaying: playing,
        isBuffering: buffering,
        isCompleted: false,
        hasError: hasError,
        position: position,
        duration: duration,
        bufferedEnd: duration,
        aspectRatio: 9 / 16,
        errorDescription: errorDescription,
      );

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  void notify() {
    for (final l in List<VoidCallback>.from(_listeners)) {
      l();
    }
  }

  void advancePosition(Duration nextPos) {
    position = nextPos;
    notify();
  }

  @override
  Future<void> initialize() async {
    if (initCompleter != null) {
      await initCompleter!.future;
    }
    if (failInit) {
      throw Exception('Network init failed');
    }
    initialized = true;
    notify();
  }

  @override
  Future<void> play() async {
    playCalls += 1;
    playing = true;
    notify();
  }

  @override
  Future<void> pause() async {
    pauseCalls += 1;
    playing = false;
    notify();
  }

  @override
  Future<void> setVolume(double v) async {
    volume = v;
  }

  @override
  Future<void> setLooping(bool looping) async {}

  @override
  Future<void> seekTo(Duration p) async {
    position = p;
    notify();
  }

  @override
  Future<void> dispose() async {
    disposeCalls += 1;
    playing = false;
    disposed = true;
  }
}

class FakeAudioBridge implements AudioControlBridge {
  final _ctrl = StreamController<bool>.broadcast();
  bool _playing = false;
  int pauseCalls = 0;

  @override
  bool get isPlaying => _playing;

  @override
  Stream<bool> get playingStream => _ctrl.stream;

  void simulateExternalPlay() {
    _playing = true;
    _ctrl.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls += 1;
    _playing = false;
    _ctrl.add(false);
  }

  void dispose() => _ctrl.close();
}

class StubMediaCache extends MediaCache {
  StubMediaCache({
    required super.qualitySelector,
    required this.files,
  }) : super(dio: Dio());

  final Map<String, File> files;
  int prefetchCalls = 0;
  int cancelCalls = 0;

  @override
  bool isCached(String mediaId, VideoQuality quality) =>
      files.containsKey(cacheKey(mediaId, quality));

  @override
  Future<File?> getCachedFile(String mediaId, VideoQuality quality, {int? expectedBytes}) async =>
      files[cacheKey(mediaId, quality)];

  @override
  void schedulePrefetch(List<MediaItem> feed, int currentIndex) {
    prefetchCalls += 1;
  }

  @override
  void cancelAllPrefetch([String reason = 'yield_bandwidth']) {
    cancelCalls += 1;
  }
}

List<MediaItem> _makeFeed(int count) {
  return List.generate(count, (i) {
    final id = 'video_${(i + 1).toString().padLeft(3, '0')}';
    return MediaItem(
      id: id,
      title: 'Video $i',
      description: '',
      mediaType: 'video',
      mediaPath: '/media/videos/${id}_720p.mp4',
      mediaSize: 2_800_000,
      mediaPathLow: '/media/videos/${id}_360p.mp4',
      mediaSizeLow: 700_000,
      coverPath: '/media/covers/$id.jpg',
      durationSec: 12,
      width: 720,
      height: 1280,
      authorName: 'Author',
      likeCount: 0,
      isLiked: false,
      commentCount: 0,
      createdAt: '2026-12-24T00:00:00Z',
    );
  });
}

void main() {
  test('Rule 3 & 4: preload promoted without recreating and live count <= 2', () async {
    final created = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url, localFile: localFile);
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
    );
    addTearDown(coordinator.dispose);

    final feed = _makeFeed(5);
    coordinator.updateFeed(feed);
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    expect(created.length, 2); // video_001 (current) + video_002 (preload)
    expect(coordinator.livePlayerCount, 2);
    expect(coordinator.maxObservedLivePlayers, 2);
    expect(created[0].playing, isTrue);
    expect(created[1].playing, isFalse);
    expect(created[1].volume, 0.0);

    final preloadHandle = created[1];
    coordinator.onPageChanged(1, immediate: true);
    await coordinator.idle;

    expect(coordinator.currentSlot!.mediaId, 'video_002');
    expect(identical(coordinator.currentSlot!.handle, preloadHandle), isTrue);
    expect(preloadHandle.volume, 1.0);
    expect(preloadHandle.playing, isTrue);
    expect(created[0].disposed, isTrue);
    expect(created.length, 3);
    expect(coordinator.livePlayerCount, 2);
    expect(coordinator.maxObservedLivePlayers, 2);
  });

  test('Rule 5: stuck initialize times out and coordinator cleans up without hanging', () async {
    final stuckCompleter = Completer<void>();
    final created = <FakeVideoHandle>[];

    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(
          url: url,
          initCompleter: created.isEmpty ? stuckCompleter : null,
        );
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
      initTimeout: const Duration(milliseconds: 120),
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(2));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    expect(coordinator.currentPhase, PlaybackPhase.error);
    final stuckHandle = created.first;
    coordinator.onPageChanged(1, immediate: true);
    await coordinator.idle;
    expect(stuckHandle.disposed, isTrue);
    expect(coordinator.currentMediaId, 'video_002');
    expect(coordinator.currentPhase, PlaybackPhase.playing);
    expect(coordinator.livePlayerCount, lessThanOrEqualTo(1));
  });

  test('Rule 6: rapid 50 swipes never exceed 2 live players and only settled video plays', () async {
    final created = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url);
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: const Duration(milliseconds: 20),
    );
    addTearDown(coordinator.dispose);

    final feed = _makeFeed(50);
    coordinator.updateFeed(feed);
    for (var i = 0; i < 50; i++) {
      coordinator.onPageChanged(i);
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await coordinator.idle;

    expect(coordinator.maxObservedLivePlayers, lessThanOrEqualTo(2));
    expect(coordinator.livePlayerCount, lessThanOrEqualTo(2));
    expect(coordinator.currentMediaId, 'video_050');
    final playingHandles = created.where((h) => !h.disposed && h.playing).toList();
    expect(playingHandles.length, 1);
    expect(playingHandles.single.url, contains('video_050'));
  });

  test('Mutual exclusion: external audio start pauses video immediately', () async {
    final audio = FakeAudioBridge();
    addTearDown(audio.dispose);

    final created = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url);
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      audioBridge: audio,
      settleDuration: Duration.zero,
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(1));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;
    expect(created.single.playing, isTrue);

    audio.simulateExternalPlay();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(created.single.playing, isFalse);
    expect(coordinator.currentPhase, PlaybackPhase.paused);
  });

  test('P1-2 & P1-5: swiping onto still-initializing preload immediately stops old video and reuses preload without reload', () async {
    final preloadInit = Completer<void>();
    final created = <FakeVideoHandle>[];

    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final isVideo2 = url.contains('video_002');
        final h = FakeVideoHandle(
          url: url,
          initCompleter: isVideo2 ? preloadInit : null,
        );
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: const Duration(milliseconds: 150),
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(3));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.queueIdle;
    // Allow video_001 fast init to finish while video_002 preload remains pending in initialize().
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final video1 = created[0];
    final video2Preload = created[1];
    expect(video1.playing, isTrue);
    expect(video2Preload.initialized, isFalse);

    // User swipes to video_002 while video_002 preload is STILL stuck in initialize()!
    coordinator.onPageChanged(1);
    // IMMEDIATELY (0ms, before preloadInit completes): video_001 must NOT be playing (no crosstalk!).
    expect(video1.playing, isFalse);

    await coordinator.queueIdle;
    expect(video1.disposed, isTrue);
    // video_002 preload was promoted to currentSlot, NOT destroyed or recreated!
    expect(identical(coordinator.currentSlot!.handle, video2Preload), isTrue);
    expect(created.where((h) => h.url.contains('video_002')).length, 1);
    expect(coordinator.currentPhase, PlaybackPhase.preparing);

    // Now weak-network initialize() finally finishes -> plays immediately!
    preloadInit.complete();
    await coordinator.idle;
    expect(video2Preload.disposed, isFalse);
    expect(video2Preload.playing, isTrue);
    expect(video2Preload.volume, 1.0);
    expect(coordinator.currentPhase, PlaybackPhase.playing);
  });

  test('P1-3: entering detail / background / audio tab pauses immediately even while preload is stuck initializing', () async {
    final preloadInit = Completer<void>();
    final created = <FakeVideoHandle>[];

    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(
          url: url,
          initCompleter: url.contains('video_002') ? preloadInit : null,
        );
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(3));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.queueIdle;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final video1 = created[0];
    expect(video1.playing, isTrue);
    expect(created[1].initialized, isFalse); // preload still stuck on slow network

    // Detail enter must pause synchronously without waiting 10s for preloadInit!
    coordinator.enterDetail();
    expect(video1.playing, isFalse);
    expect(coordinator.currentPhase, PlaybackPhase.paused);

    coordinator.exitDetail();
    await coordinator.queueIdle;
    expect(video1.playing, isTrue);

    // Backgrounding must also pause immediately!
    coordinator.onAppLifecycleChanged(false);
    expect(video1.playing, isFalse);

    coordinator.onAppLifecycleChanged(true);
    await coordinator.queueIdle;
    expect(video1.playing, isTrue);

    // Leaving feed tab must pause immediately!
    coordinator.setFeedVisible(false);
    expect(video1.playing, isFalse);
  });

  test('P2-1: manual 720p never plays 360p cached file; auto offline fallback updates slot.quality to 360p', () async {
    final qs = QualitySelector(initialPreference: QualityPreference.high);
    final fake360File = File('cached_video_001_low.mp4');
    final cache = StubMediaCache(
      qualitySelector: qs,
      files: {'video_001_low': fake360File},
    );

    final created = <FakeVideoHandle>[];
    var failNetwork720 = false;
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(
          url: url,
          localFile: localFile,
          failInit: failNetwork720 && localFile == null && url.contains('720p'),
        );
        created.add(h);
        return h;
      },
      qualitySelector: qs,
      mediaCache: cache,
      settleDuration: Duration.zero,
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(1));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    // Manual 720p selected while only 360p is cached -> MUST NOT use 360p localFile!
    expect(created.single.localFile, isNull);
    expect(created.single.url, contains('720p'));
    expect(coordinator.currentSlot!.quality, VideoQuality.high);

    // Switch to Auto mode while 720p network fails (offline) -> falls back to 360p cache AND reports low quality!
    failNetwork720 = true;
    qs.setPreference(QualityPreference.auto);
    coordinator.switchQualityNow();
    await coordinator.idle;

    expect(coordinator.currentSlot!.quality, VideoQuality.low);
    expect(coordinator.currentSlot!.isFromCache, isTrue);
    expect(coordinator.currentPhase, PlaybackPhase.playing);
  });

  test('P2-6: 10Hz playback progress ticks update progressListenable without rebuilding coordinator listeners', () async {
    late FakeVideoHandle handle;
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        handle = FakeVideoHandle(url: url);
        return handle;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(1));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    var coordinatorNotifications = 0;
    var progressNotifications = 0;
    coordinator.addListener(() => coordinatorNotifications += 1);
    coordinator.progressListenable.addListener(() => progressNotifications += 1);

    for (var i = 1; i <= 20; i++) {
      handle.advancePosition(Duration(milliseconds: i * 100));
    }

    expect(progressNotifications, 20);
    expect(coordinatorNotifications, 0);
  });

  test('Plan 7.4: disk prefetch waits until current video plays stably and cancels on buffering', () async {
    final initGate = Completer<void>();
    final qs = QualitySelector();
    final cache = StubMediaCache(qualitySelector: qs, files: {});
    late FakeVideoHandle handle;

    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        handle = FakeVideoHandle(url: url, initCompleter: initGate);
        return handle;
      },
      qualitySelector: qs,
      mediaCache: cache,
      settleDuration: Duration.zero,
      prefetchStabilizeDelay: const Duration(milliseconds: 80),
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(3));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.queueIdle;

    // Still initializing -> must NOT steal bandwidth with disk prefetch!
    expect(cache.prefetchCalls, 0);

    initGate.complete();
    await coordinator.idle;
    // Just started playing (< 80ms stable window) -> still 0!
    expect(cache.prefetchCalls, 0);

    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(cache.prefetchCalls, 1);

    // Entering buffering cancels background prefetch to yield bandwidth!
    handle.buffering = true;
    handle.notify();
    expect(cache.cancelCalls, greaterThanOrEqualTo(1));
  });

  test('M3 outage recovery: 10s network drop auto-recovers when network returns and seeks back to position', () async {
    var networkDown = false;
    final created = <FakeVideoHandle>[];

    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url, failInit: networkDown);
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
      stallDowngradeThreshold: const Duration(milliseconds: 40),
      errorRetryDelays: const [
        Duration(milliseconds: 50),
        Duration(milliseconds: 90),
        Duration(milliseconds: 150),
      ],
      enablePreload: false,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(1));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    // Playing at 4.2s when network drops completely
    created.first.advancePosition(const Duration(milliseconds: 4200));
    networkDown = true;
    created.first.buffering = true;
    created.first.notify();

    // Wait past stall downgrade (fails while offline) and first retry (still offline)
    await Future<void>.delayed(const Duration(milliseconds: 110));
    await coordinator.idle;
    expect(coordinator.currentPhase, PlaybackPhase.error);

    // Network recovers -> automatic backoff retry reconnects and restores position 4.2s!
    networkDown = false;
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await coordinator.idle;

    expect(coordinator.currentPhase, PlaybackPhase.playing);
    expect(created.last.playing, isTrue);
    expect(created.last.position, const Duration(milliseconds: 4200));
  });

  test('Slow first load in auto drops to 360p before the init timeout; manual 720p does not', () async {
    Future<List<String>> run(QualityPreference preference) async {
      final urls = <String>[];
      final coordinator = PlaybackCoordinator(
        handleFactory: ({required String url, File? localFile}) {
          urls.add(url);
          return FakeVideoHandle(
            url: url,
            initCompleter: url.contains('720p') ? Completer<void>() : null,
          );
        },
        qualitySelector: QualitySelector(initialPreference: preference),
        settleDuration: Duration.zero,
        stallDowngradeThreshold: const Duration(milliseconds: 40),
        initTimeout: const Duration(milliseconds: 400),
        enablePreload: false,
      );
      coordinator.updateFeed(_makeFeed(1));
      coordinator.onPageChanged(0, immediate: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (preference == QualityPreference.auto) {
        expect(coordinator.currentPhase, PlaybackPhase.playing);
        expect(coordinator.currentSlot!.quality, VideoQuality.low);
      } else {
        expect(coordinator.currentPhase, PlaybackPhase.preparing);
      }
      coordinator.dispose();
      return urls;
    }

    final auto = await run(QualityPreference.auto);
    expect(auto.length, 2);
    expect(auto.last, contains('360p'));
    expect((await run(QualityPreference.high)).single, contains('720p'));
  });

  test('Preload starts only after the current video has loaded', () async {
    final currentInit = Completer<void>();
    final created = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(
          url: url,
          initCompleter: url.contains('video_001') ? currentInit : null,
        );
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: Duration.zero,
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(3));
    coordinator.onPageChanged(0, immediate: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(created.length, 1);

    currentInit.complete();
    await coordinator.idle;
    expect(created.length, 2);
    expect(coordinator.preloadSlot!.mediaId, 'video_002');
  });

  test('Leaving the feed inside the settle window resumes with the new page, not the old video', () async {
    final created = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url);
        created.add(h);
        return h;
      },
      qualitySelector: QualitySelector(),
      settleDuration: const Duration(milliseconds: 60),
    );
    addTearDown(coordinator.dispose);

    coordinator.updateFeed(_makeFeed(6));
    coordinator.onPageChanged(2, immediate: true);
    await coordinator.idle;

    coordinator.onPageChanged(1); // backwards, so not preloaded
    coordinator.setFeedVisible(false);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    coordinator.setFeedVisible(true);
    await coordinator.idle;

    expect(coordinator.currentSlot!.mediaId, 'video_002');
    final playing = created.where((h) => h.playing && !h.disposed).toList();
    expect(playing.single.url, contains('video_002'));
    expect(coordinator.livePlayerCount, lessThanOrEqualTo(2));
  });

  test('Backgrounding while play() is about to be issued never leaves the video playing', () async {
    // Sweep the background event across the whole promote-and-play sequence.
    for (var ms = 0; ms <= 24; ms += 2) {
      final created = <FakeVideoHandle>[];
      final coordinator = PlaybackCoordinator(
        handleFactory: ({required String url, File? localFile}) {
          final h = _SlowCommandHandle(url: url);
          created.add(h);
          return h;
        },
        qualitySelector: QualitySelector(),
        settleDuration: Duration.zero,
      );
      coordinator.updateFeed(_makeFeed(3));
      coordinator.onPageChanged(0, immediate: true);
      await coordinator.idle;

      coordinator.onPageChanged(1);
      await Future<void>.delayed(Duration(milliseconds: ms));
      coordinator.onAppLifecycleChanged(false);
      await coordinator.idle;
      expect(created.where((h) => h.playing && !h.disposed), isEmpty, reason: 'offset ${ms}ms');

      coordinator.onAppLifecycleChanged(true);
      await coordinator.idle;
      expect(
        created.where((h) => h.playing && !h.disposed).single.url,
        contains('video_002'),
        reason: 'offset ${ms}ms',
      );
      coordinator.dispose();
    }
  });

  test('a preloaded video never counts as paused on its way to playing', () async {
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) => _ChattyVolumeHandle(url: url),
      qualitySelector: QualitySelector(),
    );
    addTearDown(coordinator.dispose);
    coordinator.updateFeed(_makeFeed(3));
    coordinator.onPageChanged(0, immediate: true);
    await coordinator.idle;

    final phases = <PlaybackPhase>[];
    coordinator.addListener(() {
      if (coordinator.currentSlot?.mediaId == 'video_002') phases.add(coordinator.currentPhase);
    });
    coordinator.onPageChanged(1);
    await coordinator.idle;
    expect(phases, isNot(contains(PlaybackPhase.paused)));
    expect(coordinator.currentPhase, PlaybackPhase.playing);
  });

  group('While a swipe is still moving', () {
    late List<FakeVideoHandle> created;
    late PlaybackCoordinator coordinator;

    setUp(() async {
      created = [];
      coordinator = PlaybackCoordinator(
        handleFactory: ({required String url, File? localFile}) {
          final h = FakeVideoHandle(url: url);
          created.add(h);
          return h;
        },
        qualitySelector: QualitySelector(),
        settleDuration: const Duration(milliseconds: 20),
      );
      coordinator.updateFeed(_makeFeed(6));
      coordinator.onPageChanged(0, immediate: true);
      await coordinator.idle;
      coordinator.setScrolling(true);
    });
    tearDown(() => coordinator.dispose());

    test('no player is released or created until it settles', () async {
      coordinator.onPageChanged(1);
      await coordinator.idle;
      expect(created.length, 2);
      expect(created[0].disposed, isFalse);
      expect(created[0].playing, isFalse);
      expect(created[1].playing, isTrue);
      expect(coordinator.slotFor('video_001'), isNotNull); // still shows its last frame

      coordinator.setScrolling(false);
      await coordinator.idle;
      expect(created[0].disposed, isTrue);
      expect(coordinator.preloadSlot!.mediaId, 'video_003');
      expect(coordinator.maxObservedLivePlayers, 2);
    });

    test('swiping back reuses the player that was just left', () async {
      coordinator.onPageChanged(1);
      await coordinator.idle;
      coordinator.onPageChanged(0);
      await coordinator.idle;
      expect(created[0].playing, isTrue);
      expect(created[1].playing, isFalse);

      coordinator.setScrolling(false);
      await coordinator.idle;
      expect(created[0].disposed, isFalse);
      expect(coordinator.currentSlot!.mediaId, 'video_001');
      expect(coordinator.preloadSlot!.mediaId, 'video_002');
      expect(coordinator.maxObservedLivePlayers, 2);
    });

    test('flicking past several pages only starts the one it stops on', () async {
      for (var i = 1; i <= 4; i++) {
        coordinator.onPageChanged(i);
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(created.where((h) => h.playing), isEmpty);
      coordinator.setScrolling(false);
      await coordinator.idle;
      expect(created.where((h) => h.playing).single.url, contains('video_005'));
      expect(coordinator.maxObservedLivePlayers, 2);
    });
  });
}

/// Real players report a value change when the volume is set.
class _ChattyVolumeHandle extends FakeVideoHandle {
  _ChattyVolumeHandle({required super.url});

  @override
  Future<void> setVolume(double v) async {
    await super.setVolume(v);
    notify();
  }
}

/// Platform-channel commands take a few milliseconds on real devices.
class _SlowCommandHandle extends FakeVideoHandle {
  _SlowCommandHandle({required super.url});

  @override
  Future<void> setVolume(double v) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await super.setVolume(v);
  }

  @override
  Future<void> play() async {
    await super.play();
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
