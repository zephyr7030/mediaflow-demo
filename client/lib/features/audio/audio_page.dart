import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_config.dart';
import '../../core/models.dart';
import '../../l10n/app_strings.dart';
import '../../widgets/buffered_progress_bar.dart';

/// Android-only Audio page backed by a single AudioEngine (`just_audio_background`).
class AudioPage extends ConsumerStatefulWidget {
  const AudioPage({super.key});

  @override
  ConsumerState<AudioPage> createState() => _AudioPageState();
}

class _AudioPageState extends ConsumerState<AudioPage> {
  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  List<MediaItem> _tracks = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final requestedAt = DateTime.now();
    try {
      final api = ref.read(apiClientProvider);
      final page = await api.fetchAudio(limit: 20);
      ref.read(mediaRepositoryProvider).upsertAll(page.items, requestedAt: requestedAt);
      if (!mounted) return;
      setState(() {
        _tracks = page.items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final engine = ref.watch(audioEngineProvider);
    if (engine == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(child: Text(s.audioUnsupported)),
      );
    }

    final current = engine.currentTrack;

    return Scaffold(
      backgroundColor: AppColors.background,
      // The Home page draws its Video / Audio tabs over the top of this page.
      body: Padding(
        padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 52),
        child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.loadFailed),
                      const SizedBox(height: 8),
                      OutlinedButton(onPressed: _load, child: Text(s.retry)),
                    ],
                  ),
                )
              : _tracks.isEmpty
                  ? Center(child: Text(s.emptyAudio))
                  : Column(
                      children: [
                        Expanded(
                          child: ListView.builder(
                            padding: EdgeInsets.zero,
                            itemCount: _tracks.length,
                            itemBuilder: (context, idx) {
                              final t = _tracks[idx];
                              final active = current?.id == t.id;
                              return ListTile(
                                selected: active,
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: CachedNetworkImage(
                                    imageUrl: AppConfig.resolveUrl(t.coverPath),
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => const Icon(Icons.music_note),
                                  ),
                                ),
                                title: Text(t.title),
                                subtitle: Text('${t.authorName} · ${t.durationSec.toInt()}s'),
                                trailing: Icon(
                                  active && engine.isPlaying
                                      ? Icons.graphic_eq
                                      : Icons.play_arrow,
                                ),
                                onTap: () => engine.setQueueAndPlay(_tracks, startIndex: idx),
                              );
                            },
                          ),
                        ),
                        if (current != null) _buildNowPlayingBar(context, s, engine, current),
                      ],
                    ),
      ),
    );
  }

  Widget _buildNowPlayingBar(
    BuildContext context,
    AppStrings s,
    dynamic engine,
    MediaItem current,
  ) {
    final player = engine.player;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: const BoxDecoration(
        color: Color(0xFF171A21),
        border: Border(top: BorderSide(color: Colors.white12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  current.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
              ),
              PopupMenuButton<double>(
                initialValue: engine.speed as double,
                tooltip: s.speedLabel,
                onSelected: (v) => engine.setSpeed(v),
                itemBuilder: (_) => _speeds
                    .map((sp) => PopupMenuItem<double>(value: sp, child: Text('${sp}x')))
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    '${engine.speed}x',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
          StreamBuilder<Duration>(
            stream: player.positionStream,
            builder: (context, posSnap) {
              final pos = posSnap.data ?? Duration.zero;
              final dur = (player.duration as Duration?) ??
                  Duration(milliseconds: (current.durationSec * 1000).round());
              final buf = (player.bufferedPosition as Duration?) ?? Duration.zero;
              return BufferedProgressBar(
                position: pos,
                buffered: buf,
                duration: dur,
                onSeek: (target) => engine.seek(target),
              );
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                onPressed: () => engine.previous(),
              ),
              IconButton(
                iconSize: 40,
                icon: Icon(
                  engine.isPlaying ? Icons.pause_circle : Icons.play_circle,
                  color: Colors.white,
                ),
                onPressed: () => engine.togglePlayPause(),
              ),
              IconButton(
                icon: const Icon(Icons.skip_next, color: Colors.white),
                onPressed: () => engine.next(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
