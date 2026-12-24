import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/perf_tracer.dart';
import '../l10n/app_strings.dart';
import '../playback/playback_coordinator.dart';
import 'providers.dart';
import 'router.dart';

class MediaFlowApp extends ConsumerStatefulWidget {
  const MediaFlowApp({super.key});

  @override
  ConsumerState<MediaFlowApp> createState() => _MediaFlowAppState();
}

class _MediaFlowAppState extends ConsumerState<MediaFlowApp> {
  late final AppLifecycleListener _lifecycleListener;
  PlaybackCoordinator? _coordinator;
  StreamSubscription<String>? _repoErrorSub;
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    _coordinator = ref.read(playbackCoordinatorProvider);
    final isDesktop = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);

    // On Windows desktop, clicking another window fires `onInactive` while the window is still
    // visible; only minimizing fires `onHide`. Per plan Section 8, desktop pauses ONLY on minimize
    // (`onHide`/`onPause`), not on focus loss (`onInactive`).
    _lifecycleListener = AppLifecycleListener(
      onShow: () => _coordinator?.onAppLifecycleChanged(true),
      onResume: () => _coordinator?.onAppLifecycleChanged(true),
      onHide: () => _coordinator?.onAppLifecycleChanged(false),
      onPause: () => _coordinator?.onAppLifecycleChanged(false),
      onInactive: isDesktop ? null : () => _coordinator?.onAppLifecycleChanged(false),
      onStateChange: PerfTracer.enabled
          ? (state) => debugPrint(
                'TRACE_LIFECYCLE state=${state.name} phase=${_coordinator?.currentPhase.name}',
              )
          : null,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _repoErrorSub = ref.read(mediaRepositoryProvider).errorStream.listen((code) {
        if (!mounted) return;
        final s = AppStrings(ref.read(sessionStoreProvider).locale);
        final msg = code.startsWith('like_failed:') ? s.likeFailed : s.loadFailed;
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(msg)));
      });
    });
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _repoErrorSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionStoreProvider);
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'MediaFlow',
      scaffoldMessengerKey: _messengerKey,
      debugShowCheckedModeBanner: false,
      locale: session.locale,
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const [
        AppStrings.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0D12),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xF0303038),
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      routerConfig: router,
    );
  }
}
