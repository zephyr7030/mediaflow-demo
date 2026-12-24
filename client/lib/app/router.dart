import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/audio/audio_page.dart';
import '../features/detail/detail_page.dart';
import '../features/feed/feed_page.dart';
import '../l10n/app_strings.dart';
import 'providers.dart';

bool get isMobilePlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

final routerProvider = Provider<GoRouter>((ref) {
  if (!isMobilePlatform) {
    // Windows first phase: Video feed + Detail only (no Audio / Search / Profile placeholders).
    return GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const FeedPage(),
          routes: [
            GoRoute(
              path: 'detail/:id',
              builder: (_, state) => DetailPage(mediaId: state.pathParameters['id']!),
            ),
          ],
        ),
      ],
    );
  }

  return GoRouter(
    initialLocation: '/feed',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _MobileShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/feed',
                builder: (_, _) => const FeedPage(),
                routes: [
                  GoRoute(
                    path: 'detail/:id',
                    builder: (_, state) => DetailPage(mediaId: state.pathParameters['id']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/audio',
                builder: (_, _) => const AudioPage(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

class _MobileShell extends ConsumerWidget {
  const _MobileShell({required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF101318),
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (idx) {
          shell.goBranch(idx);
          // Leaving video tab releases preload and pauses current video.
          ref.read(playbackCoordinatorProvider).setFeedVisible(idx == 0);
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.play_circle_outline),
            selectedIcon: const Icon(Icons.play_circle),
            label: s.tabVideo,
          ),
          NavigationDestination(
            icon: const Icon(Icons.library_music_outlined),
            selectedIcon: const Icon(Icons.library_music),
            label: s.tabAudio,
          ),
        ],
      ),
    );
  }
}
