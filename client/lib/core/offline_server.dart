import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Loopback stand-in for the FastAPI server, used only by `OFFLINE_DEMO=true` builds so the
/// packaged app can be tried without deploying anything. It speaks the same HTTP API, so the rest
/// of the client is unchanged. Likes and comments last until the app is closed.
class OfflineServer {
  OfflineServer._(this._mediaDir, Map<String, dynamic> data)
      : _videos = _maps(data['videos']),
        _audio = _maps(data['audio']),
        _comments = {
          for (final e in (data['comments'] as Map).entries) e.key as String: _maps(e.value),
        };

  static const _assetDir = 'assets/demo';
  static const _preferredPort = 18090;

  final Directory _mediaDir;
  final List<Map<String, dynamic>> _videos;
  final List<Map<String, dynamic>> _audio;
  final Map<String, List<Map<String, dynamic>>> _comments;
  int _nextCommentId = 1000000;

  static List<Map<String, dynamic>> _maps(Object? raw) =>
      [for (final e in raw as List) Map<String, dynamic>.from(e as Map)];

  /// Unpacks the bundled media once, then serves it from a background isolate so file streaming
  /// never competes with the UI. Returns the base URL.
  static Future<String> start() async {
    final json = await rootBundle.loadString('$_assetDir/data.json');
    final support = await getApplicationSupportDirectory();
    final dir = await Directory('${support.path}/offline_demo').create(recursive: true);
    final files = (jsonDecode(json) as Map)['files'] as Map;
    for (final entry in files.entries) {
      final file = File('${dir.path}/${entry.key}');
      if (await file.exists() && await file.length() == entry.value) continue;
      final bytes = await rootBundle.load('$_assetDir/${entry.key}');
      await file.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      rootBundle.evict('$_assetDir/${entry.key}');
    }

    final ready = ReceivePort();
    await Isolate.spawn(_isolateMain, (ready.sendPort, dir.path, json));
    final port = await ready.first as int;
    return 'http://127.0.0.1:$port';
  }

  static Future<void> _isolateMain((SendPort, String, String) args) async {
    final (ready, path, json) = args;
    HttpServer server;
    try {
      server = await serve(Directory(path), json, port: _preferredPort);
    } on SocketException {
      server = await serve(Directory(path), json);
    }
    ready.send(server.port);
  }

  static Future<HttpServer> serve(Directory mediaDir, String json, {int port = 0}) async {
    final api = OfflineServer._(mediaDir, jsonDecode(json) as Map<String, dynamic>);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    server.listen(api._handle);
    return server;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.pathSegments;
      if (path.length == 3 && path[0] == 'media') {
        await _sendFile(req, path[2]);
      } else {
        await _sendJson(req, await _api(req, path));
      }
    } catch (_) {
      // The player drops connections while seeking or being released; nothing to recover here.
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<(int, Object)> _api(HttpRequest req, List<String> path) async {
    const notFound = (404, {'detail': 'Media not found'});
    if (path.length < 2 || path[0] != 'api') return notFound;
    if (path.length == 2 && path[1] == 'feed') return (200, _page(req, _videos, 10));
    if (path.length == 2 && path[1] == 'audio') return (200, _page(req, _audio, 20));
    if (path.length < 3 || path[1] != 'media') return notFound;

    final item = [..._videos, ..._audio].where((m) => m['id'] == path[2]).firstOrNull;
    if (item == null) return notFound;
    if (path.length == 3) return (200, item);

    final comments = _comments.putIfAbsent(path[2], () => []);
    switch ((req.method, path[3])) {
      case ('PUT' || 'DELETE', 'like'):
        final liked = req.method == 'PUT';
        if (item['is_liked'] != liked) {
          item['is_liked'] = liked;
          item['like_count'] = (item['like_count'] as int) + (liked ? 1 : -1);
        }
        return (
          200,
          {'media_id': item['id'], 'is_liked': liked, 'like_count': item['like_count']},
        );
      case ('GET', 'comments'):
        return (200, _page(req, comments, 20));
      case ('POST', 'comments'):
        final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        final existing = comments.where((c) => c['client_id'] == body['client_id']).firstOrNull;
        if (existing != null) return (200, existing);
        final created = {
          'id': _nextCommentId++,
          'client_id': body['client_id'],
          'media_id': item['id'],
          'author_name': body['author_name'],
          'content': body['content'],
          'created_at': '${DateTime.now().toUtc().toIso8601String().split('.').first}Z',
        };
        comments.insert(0, created);
        item['comment_count'] = (item['comment_count'] as int) + 1;
        return (201, created);
    }
    return notFound;
  }

  /// The cursor is the id of the last item already sent, so a comment added in between never
  /// shifts the next page.
  Map<String, Object?> _page(HttpRequest req, List<Map<String, dynamic>> all, int fallback) {
    final query = req.uri.queryParameters;
    final limit = int.tryParse(query['limit'] ?? '') ?? fallback;
    final cursor = query['cursor'];
    final start = cursor == null ? 0 : all.indexWhere((m) => '${m['id']}' == cursor) + 1;
    final items = all.skip(start).take(limit).toList();
    final more = start + items.length < all.length;
    return {'items': items, 'next_cursor': more && items.isNotEmpty ? '${items.last['id']}' : null};
  }

  Future<void> _sendJson(HttpRequest req, (int, Object) result) async {
    req.response
      ..statusCode = result.$1
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(result.$2));
    await req.response.close();
  }

  Future<void> _sendFile(HttpRequest req, String name) async {
    final res = req.response;
    final file = File('${_mediaDir.path}/$name');
    if (name.contains(RegExp(r'[\\/]|\.\.')) || !await file.exists()) {
      res.statusCode = 404;
      await res.close();
      return;
    }
    final size = await file.length();
    var start = 0;
    var end = size - 1;
    final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(req.headers.value('range') ?? '');
    if (range != null) {
      start = int.parse(range[1]!);
      if (range[2]!.isNotEmpty) end = int.parse(range[2]!).clamp(0, size - 1);
      if (start > end) {
        res
          ..statusCode = 416
          ..headers.set('content-range', 'bytes */$size');
        await res.close();
        return;
      }
      res
        ..statusCode = 206
        ..headers.set('content-range', 'bytes $start-$end/$size');
    }
    res
      ..contentLength = end - start + 1
      ..headers.set('accept-ranges', 'bytes')
      ..headers.contentType = switch (name.split('.').last) {
        'mp4' => ContentType('video', 'mp4'),
        'm4a' => ContentType('audio', 'mp4'),
        _ => ContentType('image', 'jpeg'),
      };
    if (req.method != 'HEAD') await res.addStream(file.openRead(start, end + 1));
    await res.close();
  }
}
