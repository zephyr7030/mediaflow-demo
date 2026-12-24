import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../app/providers.dart';
import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/app_config.dart';
import '../../core/models.dart';
import '../../l10n/app_strings.dart';
import '../../playback/playback_coordinator.dart';
import '../../playback/player_slot.dart';
import '../../widgets/buffered_progress_bar.dart';
import '../../widgets/unsupported.dart';
import '../comments/comments_sheet.dart';

class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({super.key});

  static const desktopPanelWidth = 340.0;

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> {
  final PageController _pageController = PageController();
  final FocusNode _keyboardFocus = FocusNode();

  List<String> _feedIds = const [];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _currentPage = 0;
  DateTime _lastWheelAt = DateTime.fromMillisecondsSinceEpoch(0);
  late final PlaybackCoordinator _coordinator;
  bool _wasVisible = true;

  @override
  void initState() {
    super.initState();
    // Listen directly: Riverpod pauses ref.listen while another tab hides this page.
    _coordinator = ref.read(playbackCoordinatorProvider)..addListener(_restoreFocus);
    unawaited(_loadInitial());
  }

  /// Gives the keyboard back to the feed after returning from another tab.
  void _restoreFocus() {
    final visible = _coordinator.feedVisible;
    if (visible && !_wasVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _keyboardFocus.requestFocus();
      });
    }
    _wasVisible = visible;
  }

  @override
  void dispose() {
    _coordinator.removeListener(_restoreFocus);
    _pageController.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final requestedAt = DateTime.now();
    try {
      final api = ref.read(apiClientProvider);
      final page = await api.fetchFeed(limit: 10);
      final repo = ref.read(mediaRepositoryProvider);
      repo.upsertAll(page.items, requestedAt: requestedAt);

      if (!mounted) return;
      final List<MediaItem> items = page.items.map((e) => repo.getById(e.id) ?? e).toList();
      setState(() {
        _feedIds = items.map((e) => e.id).toList();
        _nextCursor = page.nextCursor;
        _loading = false;
        _currentPage = 0;
      });

      final coordinator = ref.read(playbackCoordinatorProvider);
      coordinator.updateFeed(items);
      if (items.isNotEmpty) {
        coordinator.onPageChanged(0, immediate: true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMoreIfNeeded(int index) async {
    if (_loadingMore || _nextCursor == null) return;
    if (index < _feedIds.length - 3) return;
    _loadingMore = true;
    final requestedAt = DateTime.now();
    try {
      final api = ref.read(apiClientProvider);
      final page = await api.fetchFeed(cursor: _nextCursor, limit: 10);
      final repo = ref.read(mediaRepositoryProvider);
      repo.upsertAll(page.items, requestedAt: requestedAt);

      if (!mounted) return;
      final existingSet = _feedIds.toSet();
      final newIds = page.items.map((e) => e.id).where((id) => !existingSet.contains(id)).toList();
      final mergedIds = [..._feedIds, ...newIds];
      setState(() {
        _feedIds = mergedIds;
        _nextCursor = page.nextCursor;
      });
      final items = mergedIds.map((id) => repo.getById(id)).whereType<MediaItem>().toList();
      ref.read(playbackCoordinatorProvider).updateFeed(items);
    } catch (_) {
      // Keep current list intact under weak network.
    } finally {
      _loadingMore = false;
    }
  }

  void _onPageChanged(int idx) {
    setState(() => _currentPage = idx);
    final repo = ref.read(mediaRepositoryProvider);
    final items = _feedIds.map((id) => repo.getById(id)).whereType<MediaItem>().toList();
    final coordinator = ref.read(playbackCoordinatorProvider);
    coordinator.updateFeed(items);
    coordinator.onPageChanged(idx);
    unawaited(_loadMoreIfNeeded(idx));
  }

  /// Reports the swipe to the coordinator. The snap animation keeps running for several hundred
  /// milliseconds after the page looks still, so "settled" is judged by distance, not by its end.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification) {
      _coordinator.setScrolling(true);
    } else if (n is ScrollEndNotification) {
      _coordinator.setScrolling(false);
    } else if (n is ScrollUpdateNotification &&
        n.dragDetails == null &&
        defaultTargetPlatform != TargetPlatform.windows) {
      // Windows pages with a short fixed animation, whose end is reported above.
      final height = n.metrics.viewportDimension;
      final offset = n.metrics.pixels / height;
      if ((offset - offset.roundToDouble()).abs() * height < 2) _coordinator.setScrolling(false);
    }
    return false;
  }

  void _jumpBy(int delta) {
    if (_feedIds.isEmpty || !_pageController.hasClients) return;
    final target = (_currentPage + delta).clamp(0, _feedIds.length - 1);
    if (target == _currentPage) return;
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  bool _isTextInputFocused() {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_isTextInputFocused()) return KeyEventResult.ignored;

    final coordinator = ref.read(playbackCoordinatorProvider);
    // Other tabs keep this page alive, so shortcuts must not reach a hidden feed.
    if (!coordinator.feedVisible) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.space) {
      unawaited(coordinator.togglePlayPause());
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _jumpBy(1);
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _jumpBy(-1);
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      unawaited(coordinator.seekRelative(const Duration(seconds: 5)));
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      unawaited(coordinator.seekRelative(const Duration(seconds: -5)));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // Register with PointerSignalResolver so inner/outer Scrollables never hijack the wheel
    // and cancel our page animation.
    GestureBinding.instance.pointerSignalResolver.register(event, (PointerSignalEvent resolved) {
      if (resolved is! PointerScrollEvent) return;
      final now = DateTime.now();
      if (now.difference(_lastWheelAt) < const Duration(milliseconds: 280)) return;
      if (resolved.scrollDelta.dy > 0) {
        _lastWheelAt = now;
        _jumpBy(1);
      } else if (resolved.scrollDelta.dy < 0) {
        _lastWheelAt = now;
        _jumpBy(-1);
      }
    });
  }

  void _openDetail(String mediaId) {
    context.push('/home/detail/$mediaId');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = ref.watch(mediaRepositoryProvider);
    final coordinator = ref.watch(playbackCoordinatorProvider);
    final session = ref.watch(sessionStoreProvider);
    final qs = ref.watch(qualitySelectorProvider);
    final cache = ref.watch(mediaCacheProvider);

    if (_loading) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(s.loading),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.loadFailed, style: const TextStyle(fontSize: 16)),
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                const SizedBox(height: 16),
                FilledButton(onPressed: _loadInitial, child: Text(s.retry)),
              ],
            ),
          ),
        ),
      );
    }

    if (_feedIds.isEmpty) {
      return Scaffold(body: Center(child: Text(s.emptyFeed)));
    }

    final isDesktop = !isMobilePlatform && defaultTargetPlatform == TargetPlatform.windows;
    final currentItem = repo.getById(_feedIds[_currentPage]);

    // On Windows desktop, disable user-offset scrolling on PageView so native wheel scrolling
    // never cancels animateToPage and snaps back to the previous page.
    final feedView = Listener(
      onPointerSignal: _handlePointerSignal,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _pageController,
          scrollDirection: Axis.vertical,
          physics: isDesktop ? const NeverScrollableScrollPhysics() : const _SnappyPagePhysics(),
          itemCount: _feedIds.length,
          onPageChanged: _onPageChanged,
          itemBuilder: (context, idx) {
            final item = repo.getById(_feedIds[idx]);
            if (item == null) return const SizedBox.shrink();
            final slot = coordinator.slotFor(item.id);
            final activeForThis = slot != null &&
                identical(slot, coordinator.currentSlot) &&
                item.id == coordinator.currentMediaId;
            final isCached = cache.isCached(item.id, VideoQuality.high) ||
                cache.isCached(item.id, VideoQuality.low);

            return _VideoFeedTile(
              item: item,
              slot: slot,
              phase: activeForThis ? coordinator.currentPhase : PlaybackPhase.idle,
              progressListenable: activeForThis ? coordinator.progressListenable : null,
              isCached: isCached,
              showInlineOverlay: !isDesktop,
              onTogglePlay: () => coordinator.togglePlayPause(),
              onSeek: (pos) => coordinator.seekTo(pos),
              onRetry: () => coordinator.retryCurrent(),
              onToggleLike: () => repo.toggleLike(item.id),
              onOpenComments: () => CommentsSheet.show(context, item.id),
              onOpenDetail: () => _openDetail(item.id),
              activePlayersCount: coordinator.livePlayerCount,
            );
          },
        ),
      ),
    );

    if (isDesktop && currentItem != null) {
      return Focus(
        focusNode: _keyboardFocus,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          body: Row(
            children: [
              Expanded(flex: 3, child: feedView),
              SizedBox(
                width: FeedPage.desktopPanelWidth,
                child: _DesktopInfoPanel(
                  item: currentItem,
                  qualityPref: session.qualityPreference,
                  currentQuality: coordinator.currentSlot?.quality,
                  activePlayersCount: coordinator.livePlayerCount,
                  maxPlayersCount: coordinator.maxObservedLivePlayers,
                  estimatedBps: qs.estimatedBps,
                  isCached: cache.isCached(currentItem.id, VideoQuality.high) ||
                      cache.isCached(currentItem.id, VideoQuality.low),
                  onToggleLike: () => repo.toggleLike(currentItem.id),
                  onOpenComments: () => CommentsSheet.show(context, currentItem.id),
                  onOpenDetail: () => _openDetail(currentItem.id),
                  onToggleLocale: () => session.toggleLocale(),
                  onChangeQuality: (pref) async {
                    await session.setQualityPreference(pref);
                    qs.setPreference(pref);
                    coordinator.switchQualityNow();
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(body: feedView);
  }
}

/// The default page spring creeps for about 0.8 s before it stops. This one snaps in roughly half
/// the time, so the next video can start preloading sooner.
class _SnappyPagePhysics extends PageScrollPhysics {
  const _SnappyPagePhysics({super.parent});

  @override
  _SnappyPagePhysics applyTo(ScrollPhysics? ancestor) =>
      _SnappyPagePhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring =>
      SpringDescription.withDampingRatio(mass: 0.5, stiffness: 300, ratio: 1);
}

class _VideoFeedTile extends StatelessWidget {
  const _VideoFeedTile({
    required this.item,
    required this.slot,
    required this.phase,
    required this.progressListenable,
    required this.isCached,
    required this.showInlineOverlay,
    required this.onTogglePlay,
    required this.onSeek,
    required this.onRetry,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onOpenDetail,
    required this.activePlayersCount,
  });

  final MediaItem item;
  final PlayerSlot? slot;
  final PlaybackPhase phase;
  final ValueListenable<ProgressState>? progressListenable;
  final bool isCached;
  final bool showInlineOverlay;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onRetry;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenDetail;
  final int activePlayersCount;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final controller = slot?.handle.nativeController;
    final showVideo = slot != null &&
        slot!.initialized &&
        controller != null &&
        slot!.handle.snapshot.isInitialized;
    final fallbackDuration = Duration(milliseconds: (item.durationSec * 1000).round());

    return Stack(
      fit: StackFit.expand,
      children: [
        // Cover-first: always rendered beneath video so users never see a black frame.
        ColoredBox(
          color: Colors.black,
          child: _VideoFrame(
            aspectRatio: item.aspectRatio,
            // Phones fill the screen; desktop shows the whole frame.
            fit: showInlineOverlay ? BoxFit.cover : BoxFit.contain,
            child: Stack(
                fit: StackFit.expand,
                children: [
                  CachedNetworkImage(
                    imageUrl: AppConfig.resolveUrl(item.coverPath),
                    fit: BoxFit.cover,
                    placeholder: (_, _) => const ColoredBox(color: Color(0xFF14171E)),
                    errorWidget: (_, _, _) => const ColoredBox(
                      color: Color(0xFF14171E),
                      child: Center(child: Icon(Icons.broken_image, color: Colors.white38)),
                    ),
                  ),
                  if (showVideo) VideoPlayer(controller),
                ],
            ),
          ),
        ),

        // Tap surface for play/pause
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onTogglePlay,
          ),
        ),

        // Preparing / buffering / paused / error indicators
        if (phase == PlaybackPhase.preparing || phase == PlaybackPhase.buffering)
          const IgnorePointer(
            child: Center(child: CircularProgressIndicator(color: Colors.white70)),
          )
        else if (phase == PlaybackPhase.paused)
          const IgnorePointer(
            child: Center(
              child: Icon(Icons.play_arrow_rounded, size: 72, color: Color(0xCCFFFFFF)),
            ),
          )
        else if (phase == PlaybackPhase.error)
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(s.playbackError, style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: Text(s.retry),
                  ),
                ],
              ),
            ),
          ),

        // Keeps white text readable on bright frames.
        if (showInlineOverlay)
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 260,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xB3000000)],
                  ),
                ),
              ),
            ),
          ),

        // Playback status for demo purposes (mobile only; desktop shows it in the side panel)
        if (showInlineOverlay)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 54,
            left: 12,
            child: _ChipBadge(
              text: '${s.activePlayersPrefix}: $activePlayersCount/2'
                  '${slot != null ? ' · ${slot!.quality == VideoQuality.low ? '360p' : '720p'}' : ''}'
                  '${isCached ? ' · ${s.cachedBadge}' : ''}',
            ),
          ),

        // Right action rail (mobile only)
        if (showInlineOverlay)
          Positioned(
            right: 8,
            bottom: 36,
            child: Column(
              children: [
                _AuthorAvatar(name: item.authorName),
                const SizedBox(height: 18),
                _ActionIcon(
                  icon: Icons.favorite,
                  color: item.isLiked ? AppColors.accent : Colors.white,
                  label: '${item.likeCount}',
                  semanticLabel: s.likesLabel,
                  onTap: onToggleLike,
                ),
                const SizedBox(height: 14),
                _ActionIcon(
                  icon: Icons.sms,
                  label: '${item.commentCount}',
                  semanticLabel: s.comments,
                  onTap: onOpenComments,
                ),
                const SizedBox(height: 14),
                _ActionIcon(
                  icon: Icons.star,
                  label: s.collect,
                  semanticLabel: s.collect,
                  onTap: () => showUnsupported(context),
                ),
                const SizedBox(height: 14),
                _ActionIcon(
                  icon: Icons.reply,
                  mirrored: true,
                  label: s.share,
                  semanticLabel: s.share,
                  onTap: () => showUnsupported(context),
                ),
                const SizedBox(height: 18),
                const _MusicDisc(),
              ],
            ),
          ),

        Positioned(
          left: 16,
          right: showInlineOverlay ? 76 : 16,
          bottom: showInlineOverlay ? 4 : 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showInlineOverlay) ...[
                Text(
                  '@${item.authorName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.music_note, size: 14, color: Colors.white),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${s.originalSound} · ${item.authorName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onOpenDetail,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.info_outline, size: 14, color: Colors.white),
                            const SizedBox(width: 4),
                            Text(
                              s.details,
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
              if (progressListenable != null)
                ValueListenableBuilder<ProgressState>(
                  valueListenable: progressListenable!,
                  builder: (context, prog, _) => BufferedProgressBar(
                    position: prog.position,
                    buffered: prog.buffered,
                    duration: prog.duration > Duration.zero ? prog.duration : fallbackDuration,
                    onSeek: onSeek,
                  ),
                )
              else
                BufferedProgressBar(
                  position: slot?.handle.snapshot.position ?? Duration.zero,
                  buffered: Duration.zero,
                  duration: fallbackDuration,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DesktopInfoPanel extends StatelessWidget {
  const _DesktopInfoPanel({
    required this.item,
    required this.qualityPref,
    required this.currentQuality,
    required this.activePlayersCount,
    required this.maxPlayersCount,
    required this.estimatedBps,
    required this.isCached,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onOpenDetail,
    required this.onToggleLocale,
    required this.onChangeQuality,
  });

  final MediaItem item;
  final QualityPreference qualityPref;
  final VideoQuality? currentQuality;
  final int activePlayersCount;
  final int maxPlayersCount;
  final double? estimatedBps;
  final bool isCached;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenDetail;
  final VoidCallback onToggleLocale;
  final ValueChanged<QualityPreference> onChangeQuality;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final bwText = estimatedBps != null
        ? '${(estimatedBps! / 1000).toStringAsFixed(0)} kbps'
        : '--';

    return Container(
      color: const Color(0xFF13161D),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.appTitle,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(onPressed: onToggleLocale, child: Text(s.languageLabel)),
            ],
          ),
          const Divider(color: Colors.white12),
          const SizedBox(height: 12),
          Text(item.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text('@${item.authorName}', style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          Text(item.description, style: const TextStyle(color: Colors.white60, fontSize: 13)),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: onToggleLike,
                icon: Icon(
                  item.isLiked ? Icons.favorite : Icons.favorite_border,
                  color: item.isLiked ? Colors.redAccent : null,
                ),
                label: Text('${item.likeCount}'),
              ),
              OutlinedButton.icon(
                onPressed: onOpenComments,
                icon: const Icon(Icons.comment_outlined),
                label: Text('${item.commentCount}'),
              ),
              OutlinedButton.icon(
                onPressed: onOpenDetail,
                icon: const Icon(Icons.info_outline),
                label: Text(s.details),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text('${s.qualityLabel}: ', style: const TextStyle(color: Colors.white70)),
              _QualityMenuButton(current: qualityPref, onChanged: onChangeQuality),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '${s.activePlayersPrefix}: $activePlayersCount / 2 (${s.maxPrefix} $maxPlayersCount)',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            '${s.downloadedSpeedPrefix}: $bwText'
            '${currentQuality != null ? ' · ${currentQuality == VideoQuality.low ? '360p' : '720p'}' : ''}'
            '${isCached ? ' · ${s.cachedBadge}' : ''}',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const Spacer(),
          Text(
            s.keyboardHint,
            style: const TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _QualityMenuButton extends StatelessWidget {
  const _QualityMenuButton({required this.current, required this.onChanged});

  final QualityPreference current;
  final ValueChanged<QualityPreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    String label(QualityPreference p) {
      switch (p) {
        case QualityPreference.auto:
          return s.qualityAuto;
        case QualityPreference.high:
          return s.quality720;
        case QualityPreference.low:
          return s.quality360;
      }
    }

    return PopupMenuButton<QualityPreference>(
      initialValue: current,
      onSelected: onChanged,
      itemBuilder: (_) => QualityPreference.values
          .map((p) => PopupMenuItem<QualityPreference>(value: p, child: Text(label(p))))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(label(current), style: const TextStyle(color: Colors.white, fontSize: 12)),
      ),
    );
  }
}

class _ChipBadge extends StatelessWidget {
  const _ChipBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 11)),
    );
  }
}

/// Scales a frame of [aspectRatio] into the available space.
class _VideoFrame extends StatelessWidget {
  const _VideoFrame({required this.aspectRatio, required this.fit, required this.child});

  final double aspectRatio;
  final BoxFit fit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: FittedBox(
        fit: fit,
        child: SizedBox(width: 1280 * aspectRatio, height: 1280, child: child),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.color = Colors.white,
    this.mirrored = false,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool mirrored;

  @override
  Widget build(BuildContext context) {
    const shadows = [Shadow(color: Colors.black45, blurRadius: 6)];
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 56,
          child: Column(
            children: [
              Transform.flip(
                flipX: mirrored,
                child: Icon(icon, color: color, size: 36, shadows: shadows),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 12, shadows: shadows),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthorAvatar extends StatelessWidget {
  const _AuthorAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => showUnsupported(context),
      child: Container(
        width: 50,
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF3A4668),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 1.5),
        ),
        child: Text(
          name.characters.first,
          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _MusicDisc extends StatelessWidget {
  const _MusicDisc();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => showUnsupported(context),
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: const Color(0xFF26262C),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF0C0C0F), width: 8),
        ),
        child: const Icon(Icons.music_note, size: 18, color: Colors.white),
      ),
    );
  }
}
