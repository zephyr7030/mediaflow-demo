import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/core/retry_policy.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';

void main() {
  test('RetryPolicy honors maxRetries, status codes, and Retry-After', () {
    final policy = RetryPolicy(maxRetries: 3);
    expect(policy.shouldRetryStatus(429), isTrue);
    expect(policy.shouldRetryStatus(503), isTrue);
    expect(policy.shouldRetryStatus(404), isFalse);

    final req = RequestOptions(path: '/api/feed');
    final timeoutErr = DioException(
      requestOptions: req,
      type: DioExceptionType.connectionTimeout,
    );
    expect(policy.shouldRetry(timeoutErr, 0), isTrue);
    expect(policy.shouldRetry(timeoutErr, 2), isTrue);
    expect(policy.shouldRetry(timeoutErr, 3), isFalse);

    final headers = Headers.fromMap({
      'retry-after': ['2'],
    });
    expect(policy.delayFor(0, headers: headers), const Duration(seconds: 2));
  });

  test('QualitySelector downgrades below 1.5x bitrate and recovers after 3 fast samples', () {
    final qs = QualitySelector();
    final item = const MediaItem(
      id: 'v1',
      title: 'T',
      description: '',
      mediaType: 'video',
      mediaPath: '/media/v1_720p.mp4',
      mediaSize: 1_200_000, // 800 kbps for 12s -> 1.5x threshold = 1.2 Mbps
      mediaPathLow: '/media/v1_360p.mp4',
      mediaSizeLow: 400_000,
      coverPath: '/media/c.jpg',
      durationSec: 12,
      authorName: 'A',
      likeCount: 0,
      isLiked: false,
      commentCount: 0,
      createdAt: '2026-12-24T00:00:00Z',
    );

    expect(qs.selectFor(item), VideoQuality.high);

    // Slow sample: 100 KB / 2s = 400 kbps < 1.2 Mbps -> downgrade
    qs.recordDownloadSample(
      bytes: 100_000,
      elapsed: const Duration(seconds: 2),
      referenceBitrateBps: item.highBitrateBps,
    );
    expect(qs.selectFor(item), VideoQuality.low);

    // 3 fast samples -> recover to high
    for (var i = 0; i < 3; i++) {
      qs.recordDownloadSample(
        bytes: 500_000,
        elapsed: const Duration(seconds: 1),
        referenceBitrateBps: item.highBitrateBps,
      );
    }
    expect(qs.selectFor(item), VideoQuality.high);
  });
}
