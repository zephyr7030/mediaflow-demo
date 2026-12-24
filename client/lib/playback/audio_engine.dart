import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart' as bg;

import '../core/app_config.dart';
import '../core/models.dart';
import 'playback_coordinator.dart';

/// Single AudioPlayer engine for Android (backed by just_audio_background + audio_session).
/// Exposes real `playingStream` so PlaybackCoordinator enforces mutual exclusion even when
/// playback is triggered from lock screen / notification controls.
class AudioEngine extends ChangeNotifier implements AudioControlBridge {
  AudioEngine() : _player = AudioPlayer() {
    _playingSub = _player.playingStream.listen((playing) {
      _playingController.add(playing);
      notifyListeners();
    });
    _indexSub = _player.currentIndexStream.listen((_) => notifyListeners());
    _speedSub = _player.speedStream.listen((_) => notifyListeners());
    _stateSub = _player.playerStateStream.listen((_) => notifyListeners());
    unawaited(_configureSession());
  }

  final AudioPlayer _player;
  final StreamController<bool> _playingController = StreamController<bool>.broadcast();
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<double>? _speedSub;
  StreamSubscription<PlayerState>? _stateSub;

  List<MediaItem> _queue = const [];
  bool _loaded = false;

  List<MediaItem> get queue => _queue;
  AudioPlayer get player => _player;
  int? get currentIndex => _player.currentIndex;
  MediaItem? get currentTrack {
    final i = _player.currentIndex;
    if (i == null || i < 0 || i >= _queue.length) return null;
    return _queue[i];
  }

  double get speed => _player.speed;
  bool get hasQueue => _queue.isNotEmpty;

  @override
  bool get isPlaying => _player.playing;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  Future<void> _configureSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {}
  }

  Future<void> setQueueAndPlay(List<MediaItem> items, {required int startIndex}) async {
    if (items.isEmpty) return;
    final sameQueue = _loaded &&
        _queue.length == items.length &&
        _queue.asMap().entries.every((e) => e.value.id == items[e.key].id);

    if (!sameQueue) {
      _queue = List<MediaItem>.unmodifiable(items);
      final sources = items.map((item) {
        return AudioSource.uri(
          Uri.parse(AppConfig.resolveUrl(item.mediaPath)),
          tag: bg.MediaItem(
            id: item.id,
            title: item.title,
            artist: item.authorName,
            artUri: Uri.parse(AppConfig.resolveUrl(item.coverPath)),
            duration: Duration(milliseconds: (item.durationSec * 1000).round()),
          ),
        );
      }).toList();
      await _player.setAudioSources(
        sources,
        initialIndex: startIndex.clamp(0, items.length - 1),
      );
      await _player.setLoopMode(LoopMode.all);
      _loaded = true;
    } else {
      await _player.seek(Duration.zero, index: startIndex.clamp(0, items.length - 1));
    }
    await _player.play();
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    if (_player.playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    if (_player.playing) {
      await _player.pause();
      notifyListeners();
    }
  }

  Future<void> seek(Duration position) => _player.seek(position);
  Future<void> next() => _player.seekToNext();
  Future<void> previous() => _player.seekToPrevious();

  Future<void> setSpeed(double nextSpeed) async {
    await _player.setSpeed(nextSpeed);
    notifyListeners();
  }

  @override
  void dispose() {
    _playingSub?.cancel();
    _indexSub?.cancel();
    _speedSub?.cancel();
    _stateSub?.cancel();
    _playingController.close();
    _player.dispose();
    super.dispose();
  }
}
