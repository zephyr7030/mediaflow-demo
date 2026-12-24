import 'dart:math';

import 'package:dio/dio.dart';

/// Network-layer retry policy with exponential backoff, jitter, and Retry-After.
/// Riverpod's built-in retry MUST stay disabled to avoid stacking retries.
class RetryPolicy {
  RetryPolicy({
    this.maxRetries = 3,
    this.baseDelay = const Duration(milliseconds: 300),
    this.maxDelay = const Duration(seconds: 6),
    Random? random,
  }) : _random = random ?? Random();

  final int maxRetries;
  final Duration baseDelay;
  final Duration maxDelay;
  final Random _random;

  bool shouldRetryStatus(int? statusCode) {
    if (statusCode == null) return false;
    return statusCode == 429 || (statusCode >= 500 && statusCode <= 599);
  }

  bool shouldRetry(DioException err, int attempt) {
    if (attempt >= maxRetries) return false;
    if (err.requestOptions.extra['disableRetry'] == true) return false;
    switch (err.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.badResponse:
        return shouldRetryStatus(err.response?.statusCode);
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.unknown:
        return false;
    }
  }

  Duration delayFor(int attempt, {Headers? headers}) {
    final retryAfter = headers?.value('retry-after');
    if (retryAfter != null) {
      final seconds = int.tryParse(retryAfter.trim());
      if (seconds != null && seconds >= 0) {
        final d = Duration(seconds: seconds);
        return d > maxDelay ? maxDelay : d;
      }
    }
    final expMs = baseDelay.inMilliseconds * (1 << attempt);
    final cappedMs = min(expMs, maxDelay.inMilliseconds);
    final jitterMs = _random.nextInt(max(1, (cappedMs * 0.25).round()));
    return Duration(milliseconds: min(maxDelay.inMilliseconds, cappedMs + jitterMs));
  }
}

class RetryInterceptor extends Interceptor {
  RetryInterceptor({
    required this.dio,
    required this.policy,
  });

  final Dio dio;
  final RetryPolicy policy;

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final attempt = (err.requestOptions.extra['retryAttempt'] as int?) ?? 0;
    if (!policy.shouldRetry(err, attempt)) {
      handler.next(err);
      return;
    }

    final delay = policy.delayFor(attempt, headers: err.response?.headers);
    await Future<void>.delayed(delay);

    final opts = err.requestOptions;
    opts.extra['retryAttempt'] = attempt + 1;

    try {
      final response = await dio.fetch<dynamic>(opts);
      handler.resolve(response);
    } on DioException catch (retryErr) {
      handler.next(retryErr);
    }
  }
}
