import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:fvp/src/create_cancellation.dart' show currentFvpCreateCancellation;
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/playback/playback_coordinator.dart';
import 'package:mediaflow_demo/playback/player_slot.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Same contract as fvp 0.41 on Windows: create() waits for the network unless it is cancelled.
class _FvpLikePlatform extends VideoPlayerPlatform {
  final _events = <int, StreamController<VideoEvent>>{};
  int _nextId = 1;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final events = _events[id] = StreamController<VideoEvent>();
    if (options.dataSource.uri!.contains('stuck')) {
      final cancellation = currentFvpCreateCancellation;
      await (cancellation?.whenCancelled ?? Completer<void>().future);
      return id;
    }
    events.add(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 12),
      size: Size(720, 1280),
    ));
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(int playerId, bool prevents) async {}
}

MediaItem _item(String id) => MediaItem(
      id: id,
      title: id,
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

PlaybackCoordinator _coordinator({Duration initTimeout = const Duration(seconds: 10)}) {
  return PlaybackCoordinator(
    handleFactory: ({required url, localFile}) =>
        RealVideoPlayerHandle(url: url, localFile: localFile),
    qualitySelector: QualitySelector(),
    settleDuration: Duration.zero,
    initTimeout: initTimeout,
    errorRetryDelays: const [Duration(milliseconds: 20)],
    enablePreload: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => VideoPlayerPlatform.instance = _FvpLikePlatform());

  test('Swiping away from a video stuck in create() starts the next one at once', () async {
    final coordinator = _coordinator();
    coordinator.updateFeed([_item('stuck'), _item('fast')]);
    coordinator.onPageChanged(0, immediate: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(coordinator.currentPhase, PlaybackPhase.preparing);

    coordinator.onPageChanged(1, immediate: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(coordinator.currentSlot?.mediaId, 'fast');
    expect(coordinator.currentPhase, PlaybackPhase.playing);
    expect(coordinator.livePlayerCount, 1);
    coordinator.dispose();
  });

  test('A video stuck in create() still ends in a retryable error', () async {
    final coordinator = _coordinator(initTimeout: const Duration(milliseconds: 40));
    coordinator.updateFeed([_item('stuck')]);
    coordinator.onPageChanged(0, immediate: true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(coordinator.currentPhase, PlaybackPhase.error);
    expect(coordinator.livePlayerCount, 1);
    coordinator.dispose();
  });
}
