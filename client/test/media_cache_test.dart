import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/playback/media_cache.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a cached copy of an older file is not used once the size differs', () async {
    final tmp = await Directory.systemTemp.createTemp('mf_cache_test');
    addTearDown(() => tmp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => tmp.path,
    );
    final file = File('${tmp.path}/mediaflow_video_cache/video_001_high.mp4');
    await file.create(recursive: true);
    await file.writeAsBytes(List.filled(10, 0));

    final cache = MediaCache(dio: Dio(), qualitySelector: QualitySelector());
    expect(
      await cache.getCachedFile('video_001', VideoQuality.high, expectedBytes: 10),
      isNotNull,
    );
    expect(await cache.getCachedFile('video_001', VideoQuality.high, expectedBytes: 99), isNull);
  });
}
