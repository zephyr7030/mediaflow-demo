import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/core/api_client.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/data/media_repository.dart';

class FakeMediaApi implements MediaApi {
  final List<String> calls = [];
  bool serverLiked = false;
  int serverCount = 10;
  bool failNext = false;
  Completer<void>? gate;

  @override
  Future<LikeState> putLike(String mediaId) async {
    calls.add('PUT');
    if (gate != null) await gate!.future;
    serverLiked = true;
    serverCount = 11;
    if (failNext) {
      failNext = false;
      throw Exception('Simulated dropped response');
    }
    return LikeState(mediaId: mediaId, isLiked: serverLiked, likeCount: serverCount);
  }

  @override
  Future<LikeState> deleteLike(String mediaId) async {
    calls.add('DELETE');
    if (gate != null) await gate!.future;
    serverLiked = false;
    serverCount = 10;
    if (failNext) {
      failNext = false;
      throw Exception('Simulated dropped response');
    }
    return LikeState(mediaId: mediaId, isLiked: serverLiked, likeCount: serverCount);
  }

  @override
  Future<FeedPage> fetchFeed({String? cursor, int limit = 10}) =>
      throw UnimplementedError();

  @override
  Future<FeedPage> fetchAudio({String? cursor, int limit = 20}) =>
      throw UnimplementedError();

  @override
  Future<MediaItem> fetchMediaDetail(String mediaId) =>
      throw UnimplementedError();

  @override
  Future<CommentPage> fetchComments(String mediaId, {String? cursor, int limit = 20}) =>
      throw UnimplementedError();

  @override
  Future<CommentItem> createComment({
    required String mediaId,
    required String clientId,
    required String authorName,
    required String content,
  }) =>
      throw UnimplementedError();
}

MediaItem _item({bool liked = false, int count = 10}) => MediaItem(
      id: 'video_001',
      title: 'Test',
      description: '',
      mediaType: 'video',
      mediaPath: '/media/videos/sample_01_720p.mp4',
      mediaSize: 1000,
      coverPath: '/media/covers/sample_01.jpg',
      durationSec: 12,
      width: 720,
      height: 1280,
      authorName: 'A',
      likeCount: count,
      isLiked: liked,
      commentCount: 0,
      createdAt: '2026-12-24T00:00:00Z',
    );

void main() {
  test('9 rapid taps serialize and converge UI + server to odd-tap state', () async {
    final api = FakeMediaApi();
    final repo = MediaRepository(api: api);
    addTearDown(repo.dispose);

    repo.upsertAll([_item()], requestedAt: DateTime(2026, 12, 24, 10));
    api.gate = Completer<void>();

    // 9 rapid taps starting from false -> desired ends up true (odd number)
    final futures = <Future<void>>[];
    for (var i = 0; i < 9; i++) {
      futures.add(repo.toggleLike('video_001'));
    }
    expect(repo.getById('video_001')!.isLiked, isTrue);
    expect(repo.getById('video_001')!.likeCount, 11);

    // Only 1 request in flight while gate is held.
    expect(api.calls.length, 1);

    api.gate!.complete();
    await Future.wait(futures);

    expect(api.serverLiked, isTrue);
    expect(repo.getById('video_001')!.isLiked, isTrue);
    expect(repo.getById('video_001')!.likeCount, 11);
  });

  test('Failed like reverts desired state back to confirmed state', () async {
    final api = FakeMediaApi()..failNext = true;
    final repo = MediaRepository(api: api);
    addTearDown(repo.dispose);

    repo.upsertAll([_item()], requestedAt: DateTime(2026, 12, 24, 10));
    await repo.toggleLike('video_001');

    expect(repo.getById('video_001')!.isLiked, isFalse);
    expect(repo.getById('video_001')!.likeCount, 10);
  });

  test('Stale feed refresh does not overwrite newer confirmed like state', () async {
    var now = DateTime(2026, 12, 24, 10, 0, 0);
    final api = FakeMediaApi();
    final repo = MediaRepository(api: api, clock: () => now);
    addTearDown(repo.dispose);

    repo.upsertAll([_item()], requestedAt: now);
    final staleRequestStart = now.add(const Duration(seconds: 1));
    now = now.add(const Duration(seconds: 5));
    await repo.toggleLike('video_001');
    expect(repo.getById('video_001')!.isLiked, isTrue);

    // Stale feed response started BEFORE like was confirmed -> ignore like fields.
    repo.upsertAll([_item(liked: false, count: 10)], requestedAt: staleRequestStart);
    expect(repo.getById('video_001')!.isLiked, isTrue);
    expect(repo.getById('video_001')!.likeCount, 11);
  });
}
