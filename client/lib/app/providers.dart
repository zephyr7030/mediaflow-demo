import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/api_client.dart';
import '../data/media_repository.dart';
import '../data/session_store.dart';
import '../playback/audio_engine.dart';
import '../playback/media_cache.dart';
import '../playback/playback_coordinator.dart';
import '../playback/quality_selector.dart';

final sessionStoreProvider = ChangeNotifierProvider<SessionStore>((ref) {
  throw UnimplementedError('sessionStoreProvider must be overridden in main()');
});

final apiClientProvider = Provider<MediaApi>((ref) {
  final session = ref.watch(sessionStoreProvider);
  return ApiClient(demoUserId: session.demoUserId);
});

// Note: ChangeNotifierProvider automatically disposes the returned ChangeNotifier
// when the provider is disposed — never register `ref.onDispose(notifier.dispose)`.
final mediaRepositoryProvider = ChangeNotifierProvider<MediaRepository>((ref) {
  final api = ref.watch(apiClientProvider);
  return MediaRepository(api: api);
});

final qualitySelectorProvider = ChangeNotifierProvider<QualitySelector>((ref) {
  final session = ref.read(sessionStoreProvider);
  final qs = QualitySelector(initialPreference: session.qualityPreference);
  void listener() => qs.setPreference(session.qualityPreference);
  session.addListener(listener);
  ref.onDispose(() => session.removeListener(listener));
  return qs;
});

final mediaCacheProvider = ChangeNotifierProvider<MediaCache>((ref) {
  final api = ref.watch(apiClientProvider);
  final qs = ref.watch(qualitySelectorProvider);
  final dio = api is ApiClient ? api.rawDio : Dio();
  return MediaCache(dio: dio, qualitySelector: qs);
});

/// Null on Windows (first phase Windows is video-only).
final audioEngineProvider = ChangeNotifierProvider<AudioEngine?>((ref) => null);

final playbackCoordinatorProvider = ChangeNotifierProvider<PlaybackCoordinator>((ref) {
  throw UnimplementedError('playbackCoordinatorProvider must be overridden in main()');
});
