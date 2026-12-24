import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_config.dart';
import '../core/models.dart';
import 'quality_selector.dart';

/// Whole-segment disk cache using Dio + CancelToken + atomic temp-file rename.
/// Separate from CachedNetworkImage's cover cache, with bounded file count (LRU by mtime).
/// Chosen over flutter_cache_manager because flutter_cache_manager 3.6.0 does not expose
/// a CancelToken-based abort API for mid-flight downloads.
class MediaCache extends ChangeNotifier {
  MediaCache({
    required this.dio,
    required this.qualitySelector,
    this.maxCachedFiles = 24,
  });

  final Dio dio;
  final QualitySelector qualitySelector;
  final int maxCachedFiles;

  Directory? _cacheDir;
  final Map<String, CancelToken> _activeDownloads = {};
  final Set<String> _cachedKeys = {};

  String cacheKey(String mediaId, VideoQuality quality) => '${mediaId}_${quality.key}';

  Future<Directory> _ensureDir() async {
    if (_cacheDir != null) return _cacheDir!;
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}mediaflow_video_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    await _indexExisting(dir);
    return dir;
  }

  Future<void> _indexExisting(Directory dir) async {
    _cachedKeys.clear();
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final name = entity.uri.pathSegments.last;
        _cachedKeys.add(name.substring(0, name.length - 4));
      }
    }
    notifyListeners();
  }

  bool isCached(String mediaId, VideoQuality quality) {
    return _cachedKeys.contains(cacheKey(mediaId, quality));
  }

  /// Pass [expectedBytes] so a copy of an older file under the same id is not used.
  Future<File?> getCachedFile(String mediaId, VideoQuality quality, {int? expectedBytes}) async {
    final dir = await _ensureDir();
    final key = cacheKey(mediaId, quality);
    final file = File('${dir.path}${Platform.pathSeparator}$key.mp4');
    if (await _isUsable(file, expectedBytes)) {
      _cachedKeys.add(key);
      return file;
    }
    _cachedKeys.remove(key);
    return null;
  }

  static Future<bool> _isUsable(File file, int? expectedBytes) async {
    if (!await file.exists()) return false;
    final length = await file.length();
    return length > 0 && (expectedBytes == null || expectedBytes <= 0 || length == expectedBytes);
  }

  Future<File?> getAnyCachedFile(String mediaId) async {
    final preferred = await getCachedFile(mediaId, VideoQuality.high);
    if (preferred != null) return preferred;
    return getCachedFile(mediaId, VideoQuality.low);
  }

  /// Cancels all in-flight background prefetch downloads so 100% of bandwidth is available
  /// for the currently playing/buffering video.
  void cancelAllPrefetch([String reason = 'yield_bandwidth']) {
    for (final t in _activeDownloads.values) {
      t.cancel(reason);
    }
    _activeDownloads.clear();
  }

  /// Downloads upcoming videos according to current bandwidth estimate.
  /// - Good network: cache up to 3 upcoming items at selected quality.
  /// - Weak network (`low`): cache only the immediate next item at 360p to preserve bandwidth.
  void schedulePrefetch(List<MediaItem> feed, int currentIndex) {
    if (feed.isEmpty || currentIndex < 0) return;

    final isWeak = qualitySelector.currentAutoQuality == VideoQuality.low;
    final lookahead = isWeak ? 1 : 3;
    final desiredKeys = <String>{};

    for (var offset = 1; offset <= lookahead; offset++) {
      final idx = currentIndex + offset;
      if (idx >= feed.length) break;
      final item = feed[idx];
      final quality = isWeak ? VideoQuality.low : qualitySelector.selectFor(item);
      final key = cacheKey(item.id, quality);
      desiredKeys.add(key);
      unawaited(_downloadIfNeeded(item, quality));
    }

    // Cancel stale in-flight prefetch jobs outside the current lookahead window.
    final stale = _activeDownloads.keys.where((k) => !desiredKeys.contains(k)).toList();
    for (final k in stale) {
      _activeDownloads.remove(k)?.cancel('out_of_prefetch_window');
    }
  }

  Future<File?> _downloadIfNeeded(MediaItem item, VideoQuality quality) async {
    final dir = await _ensureDir();
    final key = cacheKey(item.id, quality);
    final finalFile = File('${dir.path}${Platform.pathSeparator}$key.mp4');
    if (await _isUsable(finalFile, item.sizeForQuality(quality))) {
      _cachedKeys.add(key);
      return finalFile;
    }
    if (_activeDownloads.containsKey(key)) return null;

    final token = CancelToken();
    _activeDownloads[key] = token;
    final partFile = File('${finalFile.path}.part');
    final url = AppConfig.resolveUrl(item.pathForQuality(quality));
    final sw = Stopwatch()..start();

    try {
      await dio.download(
        url,
        partFile.path,
        cancelToken: token,
        options: Options(
          extra: {'disableRetry': true},
          receiveTimeout: const Duration(seconds: 25),
        ),
      );
      sw.stop();
      if (await partFile.exists()) {
        final bytes = await partFile.length();
        if (bytes > 0) {
          if (await finalFile.exists()) {
            await finalFile.delete();
          }
          await partFile.rename(finalFile.path);
          _cachedKeys.add(key);
          qualitySelector.recordDownloadSample(
            bytes: bytes,
            elapsed: sw.elapsed,
            referenceBitrateBps: item.highBitrateBps,
          );
          await _evictIfNeeded(dir);
          notifyListeners();
          return finalFile;
        }
      }
      return null;
    } on DioException catch (_) {
      if (await partFile.exists()) {
        await partFile.delete().catchError((_) => partFile);
      }
      return null;
    } catch (_) {
      if (await partFile.exists()) {
        await partFile.delete().catchError((_) => partFile);
      }
      return null;
    } finally {
      _activeDownloads.remove(key);
    }
  }

  Future<void> _evictIfNeeded(Directory dir) async {
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        files.add(entity);
      }
    }
    if (files.length <= maxCachedFiles) return;

    final withTime = <({File file, DateTime modified})>[];
    for (final f in files) {
      final stat = await f.stat();
      withTime.add((file: f, modified: stat.modified));
    }
    withTime.sort((a, b) => a.modified.compareTo(b.modified));

    final toDelete = files.length - maxCachedFiles;
    for (var i = 0; i < toDelete; i++) {
      final f = withTime[i].file;
      final name = f.uri.pathSegments.last;
      final key = name.substring(0, name.length - 4);
      await f.delete().catchError((_) => f);
      _cachedKeys.remove(key);
    }
  }

  @override
  void dispose() {
    for (final t in _activeDownloads.values) {
      t.cancel('cache_disposed');
    }
    _activeDownloads.clear();
    super.dispose();
  }
}
