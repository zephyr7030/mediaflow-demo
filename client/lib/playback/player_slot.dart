import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:fvp/fvp.dart' show FvpCreateCancellation;
import 'package:video_player/video_player.dart';

import '../core/models.dart';

enum PlaybackPhase {
  idle,
  preparing,
  ready,
  playing,
  paused,
  buffering,
  completed,
  error,
}

@immutable
class ProgressState {
  const ProgressState({
    required this.position,
    required this.buffered,
    required this.duration,
  });

  static const zero = ProgressState(
    position: Duration.zero,
    buffered: Duration.zero,
    duration: Duration.zero,
  );

  final Duration position;
  final Duration buffered;
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProgressState &&
          other.position == position &&
          other.buffered == buffered &&
          other.duration == duration);

  @override
  int get hashCode => Object.hash(position, buffered, duration);
}

class PlayerSnapshot {
  const PlayerSnapshot({
    required this.isInitialized,
    required this.isPlaying,
    required this.isBuffering,
    required this.isCompleted,
    required this.hasError,
    required this.position,
    required this.duration,
    required this.bufferedEnd,
    required this.aspectRatio,
    this.errorDescription,
  });

  static const empty = PlayerSnapshot(
    isInitialized: false,
    isPlaying: false,
    isBuffering: false,
    isCompleted: false,
    hasError: false,
    position: Duration.zero,
    duration: Duration.zero,
    bufferedEnd: Duration.zero,
    aspectRatio: 9 / 16,
  );

  final bool isInitialized;
  final bool isPlaying;
  final bool isBuffering;
  final bool isCompleted;
  final bool hasError;
  final Duration position;
  final Duration duration;
  final Duration bufferedEnd;
  final double aspectRatio;
  final String? errorDescription;
}

/// Abstract adapter around VideoPlayerController so PlaybackCoordinator can be
/// unit-tested cleanly with fake handles.
abstract class VideoPlayerHandle {
  PlayerSnapshot get snapshot;
  VideoPlayerController? get nativeController;

  void addListener(VoidCallback listener);
  void removeListener(VoidCallback listener);

  Future<void> initialize();
  Future<void> play();
  Future<void> pause();
  Future<void> setVolume(double volume);
  Future<void> setLooping(bool looping);
  Future<void> seekTo(Duration position);
  Future<void> dispose();
}

typedef VideoHandleFactory = VideoPlayerHandle Function({
  required String url,
  File? localFile,
});

class RealVideoPlayerHandle implements VideoPlayerHandle {
  RealVideoPlayerHandle({required String url, File? localFile})
      : _controller = localFile != null
            ? VideoPlayerController.file(
                localFile,
                videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
              )
            : VideoPlayerController.networkUrl(
                Uri.parse(url),
                videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
              );

  final VideoPlayerController _controller;

  // On Windows, fvp's create() waits for the network, and VideoPlayerController.dispose() waits
  // for create(). Cancelling lets a still-loading player be released without waiting.
  final FvpCreateCancellation _createCancellation = FvpCreateCancellation();

  @override
  VideoPlayerController? get nativeController => _controller;

  @override
  PlayerSnapshot get snapshot {
    final v = _controller.value;
    Duration maxBuffered = Duration.zero;
    for (final range in v.buffered) {
      if (range.end > maxBuffered) maxBuffered = range.end;
    }
    return PlayerSnapshot(
      isInitialized: v.isInitialized,
      isPlaying: v.isPlaying,
      isBuffering: v.isBuffering,
      isCompleted: v.isCompleted,
      hasError: v.hasError,
      position: v.position,
      duration: v.duration,
      bufferedEnd: maxBuffered,
      aspectRatio: v.isInitialized && v.aspectRatio > 0 ? v.aspectRatio : 9 / 16,
      errorDescription: v.errorDescription,
    );
  }

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _controller.removeListener(listener);

  @override
  Future<void> initialize() => _createCancellation.run(_controller.initialize);

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> setVolume(double volume) => _controller.setVolume(volume);

  @override
  Future<void> setLooping(bool looping) => _controller.setLooping(looping);

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> dispose() {
    _createCancellation.cancel();
    return _controller.dispose();
  }
}

class PlayerSlot {
  PlayerSlot({
    required this.slotId,
    required this.mediaId,
    required this.quality,
    required this.isFromCache,
    required this.handle,
    required this.isPreload,
    this.settleRequestedAt,
  }) : initStartedAsPreload = isPreload;

  final int slotId;
  final String mediaId;
  final VideoQuality quality;
  final bool isFromCache;
  final VideoPlayerHandle handle;
  final bool initStartedAsPreload;

  bool isPreload;
  DateTime? settleRequestedAt;
  bool firstFrameRecorded = false;
  bool initialized = false;
  bool disposed = false;
  PlaybackPhase phase = PlaybackPhase.preparing;
  String? errorMessage;
}
