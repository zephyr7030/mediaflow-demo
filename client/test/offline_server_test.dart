import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/core/api_client.dart';
import 'package:mediaflow_demo/core/offline_server.dart';

Map<String, Object?> _video(int i) => {
      'id': 'video_$i',
      'title': 'Clip $i',
      'description': '',
      'media_type': 'video',
      'media_path': '/media/videos/a.mp4',
      'media_size': 10,
      'media_path_low': null,
      'media_size_low': null,
      'cover_path': '/media/covers/a.jpg',
      'duration_sec': 12.0,
      'width': 720,
      'height': 1280,
      'author_name': 'Demo',
      'like_count': 5,
      'is_liked': false,
      'comment_count': 0,
      'created_at': '2026-12-24T10:00:00Z',
    };

void main() {
  late Directory dir;
  late HttpServer server;
  late ApiClient api;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mf_offline_test');
    await File('${dir.path}/a.mp4').writeAsBytes(List.generate(10, (i) => i));
    server = await OfflineServer.serve(
      dir,
      jsonEncode({
        'videos': [for (var i = 0; i < 5; i++) _video(i)],
        'audio': <Object>[],
        'comments': <String, Object>{},
      }),
    );
    api = ApiClient(demoUserId: 'u', baseUrl: 'http://127.0.0.1:${server.port}');
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('feed pages cover every item exactly once', () async {
    final ids = <String>[];
    String? cursor;
    do {
      final page = await api.fetchFeed(cursor: cursor, limit: 2);
      ids.addAll(page.items.map((m) => m.id));
      cursor = page.nextCursor;
    } while (cursor != null);
    expect(ids, [for (var i = 0; i < 5; i++) 'video_$i']);
  });

  test('likes are idempotent and comments are deduplicated', () async {
    expect((await api.putLike('video_1')).likeCount, 6);
    expect((await api.putLike('video_1')).likeCount, 6);
    expect((await api.deleteLike('video_1')).likeCount, 5);

    for (var i = 0; i < 2; i++) {
      await api.createComment(
        mediaId: 'video_1',
        clientId: 'same',
        authorName: '我',
        content: '你好',
      );
    }
    final page = await api.fetchComments('video_1');
    expect(page.items.single.content, '你好');
    expect((await api.fetchMediaDetail('video_1')).commentCount, 1);
  });

  test('media supports range requests and rejects paths outside its folder', () async {
    final dio = Dio(BaseOptions(
      baseUrl: 'http://127.0.0.1:${server.port}',
      responseType: ResponseType.bytes,
      validateStatus: (_) => true,
    ));
    final part = await dio.get<List<int>>(
      '/media/videos/a.mp4',
      options: Options(headers: {'range': 'bytes=3-5'}),
    );
    expect(part.statusCode, 206);
    expect(part.data, [3, 4, 5]);
    expect(part.headers.value('content-range'), 'bytes 3-5/10');
    expect((await dio.get<List<int>>('/media/videos/..%2Fsecret')).statusCode, 404);
  });
}
