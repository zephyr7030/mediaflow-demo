import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_config.dart';
import '../../core/models.dart';
import '../../l10n/app_strings.dart';
import '../../widgets/unsupported.dart';

/// Layout only, except the top-right menu, which holds the real quality and language settings.
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final userId = ref.watch(sessionStoreProvider).demoUserId;
    final works = ref.watch(mediaRepositoryProvider).videos.take(9).toList();
    final topInset = MediaQuery.paddingOf(context).top;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Container(
                  padding: EdgeInsets.fromLTRB(16, topInset + 4, 4, 20),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF3A4668), Color(0xFF242838)],
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.search, color: Colors.white),
                            tooltip: s.search,
                            onPressed: () => showUnsupported(context),
                          ),
                          IconButton(
                            icon: const Icon(Icons.menu, color: Colors.white),
                            tooltip: s.settings,
                            onPressed: () => _showSettings(context),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const CircleAvatar(
                            radius: 42,
                            backgroundColor: Colors.white24,
                            child: Icon(Icons.person, size: 48, color: Colors.white),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.defaultAuthor,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${s.demoId}: ${userId.split('-').first}',
                                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _Stat(value: '1286', label: s.statLikes),
                          _Stat(value: '32', label: s.statFriends),
                          _Stat(value: '108', label: s.statFollowing),
                          _Stat(value: '256', label: s.statFollowers),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        s.profileBio,
                        style: const TextStyle(fontSize: 14, color: Colors.white70),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(child: _WideButton(label: s.editProfile)),
                          const SizedBox(width: 8),
                          Expanded(child: _WideButton(label: s.addFriends)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Row(
                  children: [
                    _ContentTab(label: s.tabWorks, selected: true),
                    _ContentTab(label: s.tabPrivate),
                    _ContentTab(label: s.tabCollected),
                    _ContentTab(label: s.tabLiked),
                  ],
                ),
              ),
              SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 160,
                  mainAxisSpacing: 1.5,
                  crossAxisSpacing: 1.5,
                  childAspectRatio: 3 / 4,
                ),
                itemCount: works.length,
                itemBuilder: (context, i) => _WorkCover(item: works[i]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _showSettings(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (_) => const _SettingsSheet(),
    );
  }
}

class _SettingsSheet extends ConsumerWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final session = ref.watch(sessionStoreProvider);

    Future<void> setQuality(QualityPreference pref) async {
      if (pref == session.qualityPreference) return;
      await session.setQualityPreference(pref);
      ref.read(qualitySelectorProvider).setPreference(pref);
      ref.read(playbackCoordinatorProvider).switchQualityNow();
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.hd_outlined),
              title: Text(s.qualityLabel),
              trailing: SegmentedButton<QualityPreference>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: QualityPreference.auto, label: Text(s.qualityAuto)),
                  ButtonSegment(value: QualityPreference.high, label: Text(s.quality720)),
                  ButtonSegment(value: QualityPreference.low, label: Text(s.quality360)),
                ],
                selected: {session.qualityPreference},
                onSelectionChanged: (v) => setQuality(v.first),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.language),
              title: Text(s.language),
              trailing: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'zh', label: Text('中文')),
                  ButtonSegment(value: 'en', label: Text('English')),
                ],
                selected: {session.locale.languageCode},
                onSelectionChanged: (v) => session.setLocale(Locale(v.first)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showUnsupported(context),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 13, color: AppColors.secondaryText)),
          ],
        ),
      ),
    );
  }
}

class _WideButton extends StatelessWidget {
  const _WideButton({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF2B2B33),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: () => showUnsupported(context),
      child: Text(label),
    );
  }
}

class _ContentTab extends StatelessWidget {
  const _ContentTab({required this.label, this.selected = false});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: selected ? null : () => showUnsupported(context),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: selected ? Colors.white : Colors.white12, width: 2),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? Colors.white : AppColors.secondaryText,
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkCover extends StatelessWidget {
  const _WorkCover({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => showUnsupported(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CachedNetworkImage(
            imageUrl: AppConfig.resolveUrl(item.coverPath),
            fit: BoxFit.cover,
            placeholder: (_, _) => const ColoredBox(color: AppColors.surface),
            errorWidget: (_, _, _) => const ColoredBox(color: AppColors.surface),
          ),
          Positioned(
            left: 6,
            bottom: 6,
            child: Row(
              children: [
                const Icon(Icons.favorite_border, size: 15, color: Colors.white),
                const SizedBox(width: 3),
                Text(
                  '${item.likeCount}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 3)],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
