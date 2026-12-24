import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class _LikeEntry {
  _LikeEntry({
    required this.confirmedLiked,
    required this.confirmedCount,
    required this.desiredLiked,
  });

  bool confirmedLiked;
  int confirmedCount;
  bool desiredLiked;
  bool inFlight = false;
  bool dirty = false;
  DateTime? lastConfirmedAt;

  int get displayedCount {
    final delta = (desiredLiked ? 1 : 0) - (confirmedLiked ? 1 : 0);
    final next = confirmedCount + delta;
    return next < 0 ? 0 : next;
  }
}

/// Shared single source of truth for media metadata and interaction states keyed by media ID.
/// Feed, detail page, and comments sheet all read from here.
class MediaRepository extends ChangeNotifier {
  MediaRepository({
    required this.api,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final MediaApi api;
  final DateTime Function() _clock;

  final Map<String, MediaItem> _items = {};
  final Map<String, _LikeEntry> _likes = {};
  final StreamController<String> _errors = StreamController<String>.broadcast();

  Stream<String> get errorStream => _errors.stream;

  Iterable<MediaItem> get videos => _items.values.where((e) => e.mediaType == 'video');

  MediaItem? getById(String mediaId) => _items[mediaId];

  bool isLikePending(String mediaId) {
    final entry = _likes[mediaId];
    return entry != null && (entry.inFlight || entry.desiredLiked != entry.confirmedLiked);
  }

  /// Merges items fetched by a request that started at [requestedAt].
  /// Never overwrites unconfirmed desired like state or fresher confirmed like fields.
  void upsertAll(List<MediaItem> incoming, {required DateTime requestedAt}) {
    var changed = false;
    for (final raw in incoming) {
      final existingLike = _likes[raw.id];
      if (existingLike == null) {
        _likes[raw.id] = _LikeEntry(
          confirmedLiked: raw.isLiked,
          confirmedCount: raw.likeCount,
          desiredLiked: raw.isLiked,
        );
        _items[raw.id] = raw;
        changed = true;
        continue;
      }

      final hasPendingDesired =
          existingLike.inFlight || existingLike.desiredLiked != existingLike.confirmedLiked;
      final isStaleResponse = existingLike.lastConfirmedAt != null &&
          requestedAt.isBefore(existingLike.lastConfirmedAt!);

      if (!hasPendingDesired && !isStaleResponse) {
        existingLike.confirmedLiked = raw.isLiked;
        existingLike.confirmedCount = raw.likeCount;
        existingLike.desiredLiked = raw.isLiked;
      }

      final merged = raw.copyWith(
        isLiked: existingLike.desiredLiked,
        likeCount: existingLike.displayedCount,
      );
      _items[raw.id] = merged;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Toggles the desired like state immediately and submits serially per video ID.
  Future<void> toggleLike(String mediaId) {
    final item = _items[mediaId];
    if (item == null) return Future.value();
    final entry = _likes.putIfAbsent(
      mediaId,
      () => _LikeEntry(
        confirmedLiked: item.isLiked,
        confirmedCount: item.likeCount,
        desiredLiked: item.isLiked,
      ),
    );
    return setDesiredLike(mediaId, !entry.desiredLiked);
  }

  /// Sets the desired like state immediately (optimistic UI) and drives serial PUT/DELETE.
  Future<void> setDesiredLike(String mediaId, bool desired) async {
    final item = _items[mediaId];
    if (item == null) return;
    final entry = _likes.putIfAbsent(
      mediaId,
      () => _LikeEntry(
        confirmedLiked: item.isLiked,
        confirmedCount: item.likeCount,
        desiredLiked: item.isLiked,
      ),
    );

    entry.desiredLiked = desired;
    _items[mediaId] = item.copyWith(
      isLiked: entry.desiredLiked,
      likeCount: entry.displayedCount,
    );
    notifyListeners();

    if (entry.inFlight) {
      entry.dirty = true;
      return;
    }

    await _flushLike(mediaId, entry);
  }

  Future<void> _flushLike(String mediaId, _LikeEntry entry) async {
    entry.inFlight = true;
    try {
      while (true) {
        entry.dirty = false;
        final target = entry.desiredLiked;
        final res = target ? await api.putLike(mediaId) : await api.deleteLike(mediaId);
        entry.confirmedLiked = res.isLiked;
        entry.confirmedCount = res.likeCount;
        entry.lastConfirmedAt = _clock();

        // If the user tapped again while this request was in flight, send latest desired state.
        if (entry.dirty || entry.desiredLiked != target) {
          final current = _items[mediaId];
          if (current != null) {
            _items[mediaId] = current.copyWith(
              isLiked: entry.desiredLiked,
              likeCount: entry.displayedCount,
            );
            notifyListeners();
          }
          continue;
        }

        entry.desiredLiked = res.isLiked;
        final current = _items[mediaId];
        if (current != null) {
          _items[mediaId] = current.copyWith(
            isLiked: res.isLiked,
            likeCount: res.likeCount,
          );
        }
        notifyListeners();
        break;
      }
    } catch (e) {
      // Retries exhausted -> revert desired back to confirmed state and surface error.
      entry.desiredLiked = entry.confirmedLiked;
      entry.dirty = false;
      final current = _items[mediaId];
      if (current != null) {
        _items[mediaId] = current.copyWith(
          isLiked: entry.confirmedLiked,
          likeCount: entry.confirmedCount,
        );
      }
      _errors.add('like_failed:$mediaId');
      notifyListeners();
    } finally {
      entry.inFlight = false;
    }
  }

  void incrementCommentCount(String mediaId) {
    final item = _items[mediaId];
    if (item == null) return;
    _items[mediaId] = item.copyWith(commentCount: item.commentCount + 1);
    notifyListeners();
  }

  @override
  void dispose() {
    _errors.close();
    super.dispose();
  }
}
