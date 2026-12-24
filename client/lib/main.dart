import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/api_client.dart';
import 'core/app_config.dart';
import 'core/offline_server.dart';
import 'core/perf_tracer.dart';
import 'data/session_store.dart';
import 'playback/audio_engine.dart';
import 'playback/media_cache.dart';
import 'playback/playback_coordinator.dart';
import 'playback/player_slot.dart';
import 'playback/quality_selector.dart';

const bool _enablePreload = bool.fromEnvironment(
  'ENABLE_PRELOAD',
  defaultValue: true,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Note: On Windows, fvp 0.41 auto-registers without calling fvp.registerWith().
  final isMobile = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  AudioEngine? audioEngine;
  if (isMobile) {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'io.example.mediaflow.audio',
      androidNotificationChannelName: 'MediaFlow Audio',
      androidNotificationOngoing: true,
    );
    audioEngine = AudioEngine();
  }

  if (AppConfig.offlineDemo) AppConfig.apiBaseUrl = await OfflineServer.start();

  final sessionStore = await SessionStore.load();
  final apiClient = ApiClient(demoUserId: sessionStore.demoUserId);
  final qualitySelector = QualitySelector(
    initialPreference: sessionStore.qualityPreference,
  );
  final mediaCache = MediaCache(
    dio: apiClient.rawDio,
    qualitySelector: qualitySelector,
  );
  final coordinator = PlaybackCoordinator(
    handleFactory: ({required url, localFile}) => RealVideoPlayerHandle(
      url: url,
      localFile: localFile,
    ),
    qualitySelector: qualitySelector,
    mediaCache: mediaCache,
    audioBridge: audioEngine,
    enablePreload: _enablePreload,
    onPageSwipe: PerfTracer.enabled ? PerfTracer.onPageSwipe : null,
    onFirstFrameReady: PerfTracer.enabled ? PerfTracer.onFirstFrameReady : null,
  );

  PerfTracer.attach(maxPlayersGetter: () => coordinator.maxObservedLivePlayers);

  runApp(
    ProviderScope(
      // Retries live strictly in the network layer (RetryInterceptor).
      retry: (retryCount, error) => null,
      overrides: [
        sessionStoreProvider.overrideWith((ref) => sessionStore),
        apiClientProvider.overrideWithValue(apiClient),
        qualitySelectorProvider.overrideWith((ref) => qualitySelector),
        mediaCacheProvider.overrideWith((ref) => mediaCache),
        audioEngineProvider.overrideWith((ref) => audioEngine),
        playbackCoordinatorProvider.overrideWith((ref) => coordinator),
      ],
      child: const MediaFlowApp(),
    ),
  );
}
