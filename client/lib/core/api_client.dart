import 'package:dio/dio.dart';

import 'app_config.dart';
import 'models.dart';
import 'retry_policy.dart';

abstract class MediaApi {
  Future<FeedPage> fetchFeed({String? cursor, int limit = 10});
  Future<FeedPage> fetchAudio({String? cursor, int limit = 20});
  Future<MediaItem> fetchMediaDetail(String mediaId);
  Future<LikeState> putLike(String mediaId);
  Future<LikeState> deleteLike(String mediaId);
  Future<CommentPage> fetchComments(String mediaId, {String? cursor, int limit = 20});
  Future<CommentItem> createComment({
    required String mediaId,
    required String clientId,
    required String authorName,
    required String content,
  });
}

class ApiClient implements MediaApi {
  ApiClient({
    required this.demoUserId,
    String? baseUrl,
    RetryPolicy? retryPolicy,
  }) : _dio = Dio(
          BaseOptions(
            baseUrl: baseUrl ?? AppConfig.normalizedBaseUrl,
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 10),
            sendTimeout: const Duration(seconds: 10),
            headers: {'X-Demo-User': demoUserId},
          ),
        ) {
    _dio.interceptors.add(
      RetryInterceptor(dio: _dio, policy: retryPolicy ?? RetryPolicy()),
    );
  }

  final String demoUserId;
  final Dio _dio;

  Dio get rawDio => _dio;

  @override
  Future<FeedPage> fetchFeed({String? cursor, int limit = 10}) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/feed',
      queryParameters: {
        'limit': limit,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return FeedPage.fromJson(res.data ?? const {});
  }

  @override
  Future<FeedPage> fetchAudio({String? cursor, int limit = 20}) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/audio',
      queryParameters: {
        'limit': limit,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return FeedPage.fromJson(res.data ?? const {});
  }

  @override
  Future<MediaItem> fetchMediaDetail(String mediaId) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/media/$mediaId');
    return MediaItem.fromJson(res.data ?? const {});
  }

  @override
  Future<LikeState> putLike(String mediaId) async {
    final res = await _dio.put<Map<String, dynamic>>('/api/media/$mediaId/like');
    return LikeState.fromJson(res.data ?? const {});
  }

  @override
  Future<LikeState> deleteLike(String mediaId) async {
    final res = await _dio.delete<Map<String, dynamic>>('/api/media/$mediaId/like');
    return LikeState.fromJson(res.data ?? const {});
  }

  @override
  Future<CommentPage> fetchComments(
    String mediaId, {
    String? cursor,
    int limit = 20,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/media/$mediaId/comments',
      queryParameters: {
        'limit': limit,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return CommentPage.fromJson(res.data ?? const {});
  }

  @override
  Future<CommentItem> createComment({
    required String mediaId,
    required String clientId,
    required String authorName,
    required String content,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/media/$mediaId/comments',
      data: {
        'client_id': clientId,
        'author_name': authorName,
        'content': content,
      },
    );
    return CommentItem.fromJson(res.data ?? const {});
  }
}
