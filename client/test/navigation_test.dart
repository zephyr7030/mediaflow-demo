import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mediaflow_demo/app/app.dart';
import 'package:mediaflow_demo/app/providers.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/data/session_store.dart';
import 'package:mediaflow_demo/playback/playback_coordinator.dart';
import 'package:mediaflow_demo/playback/player_slot.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coordinator_test.dart' show FakeVideoHandle;
import 'ui_regression_test.dart' show FakeUiApi;

MediaItem _item(int i) => MediaItem(
      id: 'video_00$i',
      title: 'Clip $i',
      description: '',
      mediaType: 'video',
      mediaPath: '/media/videos/$i.mp4',
      mediaSize: 1,
      coverPath: '/media/covers/$i.jpg',
      durationSec: 12,
      width: 720,
      height: 1280,
      authorName: 'Studio',
      likeCount: 0,
      isLiked: false,
      commentCount: 0,
      createdAt: '2026-12-24T00:00:00Z',
    );

Future<PlaybackCoordinator> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final session = await SessionStore.load();
  final qs = QualitySelector();
  final coordinator = PlaybackCoordinator(
    handleFactory: ({required url, localFile}) => FakeVideoHandle(url: url),
    qualitySelector: qs,
    settleDuration: Duration.zero,
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sessionStoreProvider.overrideWith((ref) => session),
        apiClientProvider.overrideWithValue(FakeUiApi([_item(1), _item(2), _item(3)])),
        qualitySelectorProvider.overrideWith((ref) => qs),
        playbackCoordinatorProvider.overrideWith((ref) => coordinator),
      ],
      child: const MediaFlowApp(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return coordinator;
}

void main() {
  testWidgets('Three bottom tabs, no publish button, and only the video feed plays', (tester) async {
    final coordinator = await _pumpApp(tester);
    for (final label in ['视频', '音频', '首页', '消息', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byIcon(Icons.add), findsNothing);
    expect(coordinator.currentPhase, PlaybackPhase.playing);

    await tester.tap(find.text('消息'));
    await tester.pumpAndSettle();
    expect(find.text('系统通知'), findsOneWidget);
    expect(coordinator.currentPhase, PlaybackPhase.paused);

    // Back on Home, but on the Audio tab: the video must stay paused.
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(coordinator.currentPhase, PlaybackPhase.playing);
    await tester.tap(find.text('音频'));
    await tester.pumpAndSettle();
    expect(coordinator.currentPhase, PlaybackPhase.paused);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(coordinator.currentPhase, PlaybackPhase.paused);

    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(coordinator.currentPhase, PlaybackPhase.playing);
  });

  testWidgets('Placeholders say the demo does not support them; likes still work', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('分享').first);
    await tester.pump();
    expect(find.text('Demo 暂不支持'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Demo 暂不支持'), findsNothing);

    await tester.tap(find.byIcon(Icons.favorite).first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<Icon>(find.byIcon(Icons.favorite).first).color, isNot(Colors.white));

    await tester.tap(find.text('消息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统通知'));
    await tester.pump();
    expect(find.text('Demo 暂不支持'), findsOneWidget);
  });

  testWidgets('A wide Windows window uses the same layout and shows the whole video', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pumpApp(tester);

      final feed = tester.getRect(find.byType(PageView).first);
      expect(feed.width, 1280);
      expect(find.text('分享'), findsWidgets);
      expect(tester.widget<FittedBox>(find.byType(FittedBox).first).fit, BoxFit.contain);

      await tester.binding.setSurfaceSize(const Size(410, 720));
      await tester.pump();
      expect(tester.widget<FittedBox>(find.byType(FittedBox).first).fit, BoxFit.cover);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Windows shortcuts do not reach the feed while another tab is open', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final coordinator = await _pumpApp(tester);

      await tester.tap(find.text('消息'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(coordinator.currentIndex, 0);

      await tester.tap(find.text('首页'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(coordinator.currentIndex, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
