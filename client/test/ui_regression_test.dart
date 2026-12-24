import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow_demo/app/app.dart';
import 'package:mediaflow_demo/app/providers.dart';
import 'package:mediaflow_demo/core/api_client.dart';
import 'package:mediaflow_demo/core/models.dart';
import 'package:mediaflow_demo/data/session_store.dart';
import 'package:mediaflow_demo/features/comments/comments_sheet.dart';
import 'package:mediaflow_demo/l10n/app_strings.dart';
import 'package:mediaflow_demo/playback/playback_coordinator.dart';
import 'package:mediaflow_demo/playback/player_slot.dart';
import 'package:mediaflow_demo/playback/quality_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coordinator_test.dart' show FakeVideoHandle;

class FakeUiApi implements MediaApi {
  FakeUiApi(this.items);

  final List<MediaItem> items;
  final Map<String, CommentItem> commentsByClientId = {};
  final List<String> submittedClientIds = [];
  bool dropNextCommentResponse = false;
  int _nextId = 1;

  @override
  Future<FeedPage> fetchFeed({String? cursor, int limit = 10}) async {
    return FeedPage(items: items, nextCursor: null);
  }

  @override
  Future<FeedPage> fetchAudio({String? cursor, int limit = 20}) async {
    return const FeedPage(items: [], nextCursor: null);
  }

  @override
  Future<MediaItem> fetchMediaDetail(String mediaId) async {
    return items.firstWhere((e) => e.id == mediaId);
  }

  @override
  Future<LikeState> putLike(String mediaId) async {
    return LikeState(mediaId: mediaId, isLiked: true, likeCount: 1);
  }

  @override
  Future<LikeState> deleteLike(String mediaId) async {
    return LikeState(mediaId: mediaId, isLiked: false, likeCount: 0);
  }

  @override
  Future<CommentPage> fetchComments(String mediaId, {String? cursor, int limit = 20}) async {
    return CommentPage(items: commentsByClientId.values.toList(), nextCursor: null);
  }

  @override
  Future<CommentItem> createComment({
    required String mediaId,
    required String clientId,
    required String authorName,
    required String content,
  }) async {
    submittedClientIds.add(clientId);
    final existing = commentsByClientId[clientId];
    if (existing != null) {
      return existing;
    }
    final created = CommentItem(
      id: _nextId++,
      clientId: clientId,
      mediaId: mediaId,
      authorName: authorName,
      content: content,
      createdAt: '2026-12-24T00:00:00Z',
    );
    commentsByClientId[clientId] = created;
    if (dropNextCommentResponse) {
      dropNextCommentResponse = false;
      throw Exception('Simulated dropped HTTP response after DB commit');
    }
    return created;
  }
}

List<MediaItem> _sampleItems() => List.generate(4, (i) {
      final id = 'video_00${i + 1}';
      return MediaItem(
        id: id,
        title: 'Clip Title ${i + 1}',
        description: 'Desc ${i + 1}',
        mediaType: 'video',
        mediaPath: '/media/videos/${id}_720p.mp4',
        mediaSize: 2_800_000,
        mediaPathLow: '/media/videos/${id}_360p.mp4',
        mediaSizeLow: 700_000,
        coverPath: '/media/covers/$id.jpg',
        durationSec: 12,
        width: 720,
        height: 1280,
        authorName: 'Studio',
        likeCount: 0,
        isLiked: false,
        commentCount: 0,
        createdAt: '2026-12-24T00:00:00Z',
      );
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P1-1: DetailPage enter -> pop clears inDetail, resumes autoplay & preload, and re-enter pauses again', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final session = await SessionStore.load();
    final api = FakeUiApi(_sampleItems());
    final qs = QualitySelector();
    final handles = <FakeVideoHandle>[];
    final coordinator = PlaybackCoordinator(
      handleFactory: ({required String url, File? localFile}) {
        final h = FakeVideoHandle(url: url);
        handles.add(h);
        return h;
      },
      qualitySelector: qs,
      settleDuration: Duration.zero,
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          sessionStoreProvider.overrideWith((ref) => session),
          apiClientProvider.overrideWithValue(api),
          qualitySelectorProvider.overrideWith((ref) => qs),
          playbackCoordinatorProvider.overrideWith((ref) => coordinator),
        ],
        child: const MediaFlowApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(coordinator.inDetail, isFalse);
    expect(coordinator.currentPhase, PlaybackPhase.playing);

    // Open Detail page
    await tester.tap(find.byIcon(Icons.info_outline).first);
    await tester.pumpAndSettle();

    expect(coordinator.inDetail, isTrue);
    expect(coordinator.currentPhase, PlaybackPhase.paused);

    // Pop Detail page -> must NOT throw Riverpod disposed-ref error, must clear inDetail & resume!
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(coordinator.inDetail, isFalse);
    expect(coordinator.currentPhase, PlaybackPhase.playing);
    expect(coordinator.preloadSlot, isNotNull);

    // Re-enter Detail page a second time -> must pause again!
    await tester.tap(find.byIcon(Icons.info_outline).first);
    await tester.pumpAndSettle();
    expect(coordinator.inDetail, isTrue);
    expect(coordinator.currentPhase, PlaybackPhase.paused);
  });

  testWidgets('P1-4 & P2-3: Windows wheel 1-notch advances page without snapping back, and focus loss does not pause', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      SharedPreferences.setMockInitialValues({});
      final session = await SessionStore.load();
      final api = FakeUiApi(_sampleItems());
      final qs = QualitySelector();
      final coordinator = PlaybackCoordinator(
        handleFactory: ({required String url, File? localFile}) => FakeVideoHandle(url: url),
        qualitySelector: qs,
        settleDuration: Duration.zero,
      );

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            sessionStoreProvider.overrideWith((ref) => session),
            apiClientProvider.overrideWithValue(api),
            qualitySelectorProvider.overrideWith((ref) => qs),
            playbackCoordinatorProvider.overrideWith((ref) => coordinator),
          ],
          child: const MediaFlowApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(coordinator.currentIndex, 0);
      expect(coordinator.currentMediaId, 'video_001');
      expect(coordinator.currentPhase, PlaybackPhase.playing);

      // P1-4: Send a single mouse wheel notch (dy: 120) over the PageView area.
      final pageViewCenter = tester.getCenter(find.byType(PageView));
      final scrollEvent = PointerScrollEvent(
        position: pageViewCenter,
        scrollDelta: const Offset(0, 120),
      );
      GestureBinding.instance.handlePointerEvent(scrollEvent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Must advance cleanly to page 1 and stay at page 1 (not cancelled/bounced back to 0)!
      expect(coordinator.currentIndex, 1);
      expect(coordinator.currentMediaId, 'video_002');
      expect(find.text('Clip Title 2'), findsOneWidget);

      // P2-3: Focus loss (`inactive`) on Windows must NOT pause playback; `hidden` (minimize) MUST pause.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(coordinator.currentPhase, PlaybackPhase.playing);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(coordinator.currentPhase, PlaybackPhase.paused);

      // Restoring passes through inactive -> resumed in Flutter's AppLifecycleListener state machine.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(coordinator.currentPhase, PlaybackPhase.playing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('P2-2: CommentsSheet reuses client_id on unchanged retry, but mints new client_id when user edits text', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final session = await SessionStore.load();
    final api = FakeUiApi(_sampleItems());

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          sessionStoreProvider.overrideWith((ref) => session),
          apiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('zh'), Locale('en')],
          localizationsDelegates: const [
            AppStrings.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: const Scaffold(body: CommentsSheet(mediaId: 'video_001')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. User types "Draft v1" -> server commits but response drops!
    api.dropNextCommentResponse = true;
    final contentField = find.byType(TextField).last;
    await tester.enterText(contentField, 'Draft v1');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(api.submittedClientIds.length, 1);
    final firstClientId = api.submittedClientIds.first;

    // Wait for error SnackBar to auto-dismiss so it doesn't cover the bottom Send button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 1b. Retry WITHOUT editing -> MUST reuse the exact same client_id!
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(api.submittedClientIds.length, 2);
    expect(api.submittedClientIds[1], equals(firstClientId));

    // Wait for SnackBar to clear, then test edit-after-dropped-response:
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    api.dropNextCommentResponse = true;
    await tester.enterText(contentField, 'Draft v2 initial');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    final v2InitialId = api.submittedClientIds.last;

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 2. User edits text to "Draft v2 edited" and sends -> MUST mint a new client_id so edit isn't lost!
    await tester.enterText(contentField, 'Draft v2 edited');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(api.submittedClientIds.last, isNot(equals(v2InitialId)));
    expect(find.text('Draft v2 edited'), findsOneWidget);
  });
}
