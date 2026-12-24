import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'providers.dart';
import 'theme.dart';

enum HomeTab { video, audio }

final homeTabProvider = StateProvider<HomeTab>((ref) => HomeTab.video);

/// Bottom navigation: Home / Messages / Me.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  void _select(WidgetRef ref, int index) {
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
    // Leaving the video feed releases the preload and pauses the current video.
    ref
        .read(playbackCoordinatorProvider)
        .setFeedVisible(index == 0 && ref.read(homeTabProvider) == HomeTab.video);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final labels = [s.tabHome, s.tabMessages, s.tabMe];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(systemNavigationBarColor: Colors.black),
      child: Scaffold(
        body: shell,
        bottomNavigationBar: ColoredBox(
          color: Colors.black,
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 52,
              child: Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == shell.currentIndex,
                        child: InkWell(
                          onTap: () => _select(ref, i),
                          child: Center(
                            child: Text(
                              labels[i],
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: i == shell.currentIndex
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i == shell.currentIndex
                                    ? Colors.white
                                    : AppColors.secondaryText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
