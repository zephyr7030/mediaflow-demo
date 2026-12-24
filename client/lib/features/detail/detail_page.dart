import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/app_config.dart';
import '../../l10n/app_strings.dart';
import '../../playback/playback_coordinator.dart';
import '../comments/comments_sheet.dart';

/// Detail page does NOT create its own video player.
/// Pauses feed video on enter and resumes on exit, reading like/comment counts from
/// the shared MediaRepository so feed and detail always stay in sync.
class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.mediaId});

  final String mediaId;

  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  PlaybackCoordinator? _coordinator;

  @override
  void initState() {
    super.initState();
    // Cache coordinator reference before dispose() — Riverpod 3 forbids using `ref` in dispose().
    _coordinator = ref.read(playbackCoordinatorProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _coordinator?.enterDetail();
    });
  }

  @override
  void dispose() {
    _coordinator?.exitDetail();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = ref.watch(mediaRepositoryProvider);
    final item = repo.getById(widget.mediaId);

    return Scaffold(
      appBar: AppBar(title: Text(s.details)),
      body: item == null
          ? Center(child: Text(s.loadFailed))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 340),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: item.aspectRatio,
                        child: CachedNetworkImage(
                          imageUrl: AppConfig.resolveUrl(item.coverPath),
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) => const ColoredBox(
                            color: Colors.black26,
                            child: Center(child: Icon(Icons.broken_image)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(item.title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(item.description, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('${s.authorLabel}: ${item.authorName}')),
                    Chip(label: Text('${s.durationLabel}: ${item.durationSec.toStringAsFixed(0)}s')),
                    if (item.width != null && item.height != null)
                      Chip(label: Text('${s.resolutionLabel}: ${item.width}x${item.height}')),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => repo.toggleLike(item.id),
                      icon: Icon(
                        item.isLiked ? Icons.favorite : Icons.favorite_border,
                        color: item.isLiked ? Colors.redAccent : null,
                      ),
                      label: Text('${s.likesLabel} ${item.likeCount}'),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () => CommentsSheet.show(context, item.id),
                      icon: const Icon(Icons.comment_outlined),
                      label: Text('${s.comments} ${item.commentCount}'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
