import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/router.dart';
import '../../app/shell.dart';
import '../../l10n/app_strings.dart';
import '../../widgets/unsupported.dart';
import '../audio/audio_page.dart';
import '../feed/feed_page.dart';

/// Home: full-bleed content with Video / Audio tabs floating on top.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  static const topBarHeight = 48.0;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  // Audio is built on first visit so the feed does not wait for its request.
  bool _audioOpened = false;

  void _select(HomeTab tab) {
    if (tab == HomeTab.audio) _audioOpened = true;
    ref.read(homeTabProvider.notifier).state = tab;
    ref.read(playbackCoordinatorProvider).setFeedVisible(tab == HomeTab.video);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final tab = ref.watch(homeTabProvider);
    // The desktop feed has its own info panel on the right; keep the bar over the video only.
    final barRight = !isMobilePlatform && tab == HomeTab.video ? FeedPage.desktopPanelWidth : 0.0;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
            index: tab.index,
            sizing: StackFit.expand,
            children: [
              const FeedPage(),
              _audioOpened ? const AudioPage() : const SizedBox.shrink(),
            ],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: barRight,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: HomePage.topBarHeight,
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.menu, color: Colors.white),
                      tooltip: s.more,
                      onPressed: () => showUnsupported(context),
                    ),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _TopTab(
                            label: s.tabVideo,
                            selected: tab == HomeTab.video,
                            onTap: () => _select(HomeTab.video),
                          ),
                          _TopTab(
                            label: s.tabAudio,
                            selected: tab == HomeTab.audio,
                            onTap: () => _select(HomeTab.audio),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.search, color: Colors.white),
                      tooltip: s.search,
                      onPressed: () => showUnsupported(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopTab extends StatelessWidget {
  const _TopTab({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : Colors.white70,
                  shadows: const [Shadow(color: Colors.black45, blurRadius: 4)],
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: 24,
                height: 2.5,
                decoration: BoxDecoration(
                  color: selected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
