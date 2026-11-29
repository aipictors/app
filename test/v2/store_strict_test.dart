import 'dart:convert';
import 'dart:io';

import 'package:aipictors/features/home/widgets/home_navigation_bar.dart';
import 'package:aipictors/providers/home_tab_index_provider.dart';
import 'package:aipictors/v2/albums/album_api.dart';
import 'package:aipictors/v2/community/help_screen.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:aipictors/v2/core/paged.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/explore/explore_api.dart';
import 'package:aipictors/v2/requests/requests_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Map<String, dynamic> _work(String id, {Object? isStoreSafe = true, String rating = 'G', bool isSensitive = false, String image = 'https://img/x.webp'}) => {
      'id': id,
      'title': 'w$id',
      'rating': rating,
      'isSensitive': isSensitive,
      'isStoreSafe': ?isStoreSafe,
      'largeThumbnailImageURL': image,
      'smallThumbnailImageURL': image,
      'largeThumbnailImageWidth': 100,
      'largeThumbnailImageHeight': 100,
      'user': {'id': '1', 'name': 'u'},
    };

/// アプリと同じ redirect を付けたルーター（生成・プランの画面はホームへ）
GoRouter _router() => GoRouter(
      initialLocation: '/',
      redirect: (context, state) => StorePolicy.redirectFor(state.uri.path),
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(path: '/generation', builder: (_, _) => const Text('generation')),
        GoRoute(path: '/generation/tasks/:task', builder: (_, _) => const Text('task')),
        GoRoute(path: '/plans', builder: (_, _) => const Text('plans')),
        GoRoute(path: '/models', builder: (_, _) => const Text('models')),
        GoRoute(path: '/works/:id', builder: (_, _) => const Text('work')),
      ],
    );

void main() {
  tearDown(() => StorePolicy.debugStrict = null);

  group('Android 版（strict）', () {
    setUp(() => StorePolicy.debugStrict = true);

    test('生成・サブスク・ヘッダー画像を出さない', () {
      expect(StorePolicy.allowsGeneration, isFalse);
      expect(StorePolicy.allowsSubscription, isFalse);
      expect(StorePolicy.allowsUserHeaderImage, isFalse);
    });

    test('生成・プラン・生成のモデルの画面は開けない', () {
      for (final p in ['/generation', '/generation/', '/generation/tasks/abc', '/plans', '/models', '/models/12', '/models/u/3', '/releases/9', '/roadmap', '/announcements']) {
        expect(StorePolicy.isBlockedPath(p), isTrue, reason: p);
        expect(StorePolicy.redirectFor(p), '/', reason: p);
      }
      for (final p in ['/', '/works/1', '/users/2', '/requests/plans', '/settings', '/notifications', '/generations-like-but-not']) {
        expect(StorePolicy.isBlockedPath(p), isFalse, reason: p);
        expect(StorePolicy.redirectFor(p), isNull, reason: p);
      }
    });

    testWidgets('生成のルートを開いてもホームになる（ディープリンク・通知と同じ経路）', (tester) async {
      final router = _router();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      for (final p in ['/generation?work=1', '/generation/tasks/x', '/plans', '/models']) {
        router.go(p);
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget, reason: p);
      }
      router.go('/works/1');
      await tester.pumpAndSettle();
      expect(find.text('work'), findsOneWidget);
    });

    test('生成のタブは無く、指してもホームになる', () {
      expect(HomeTabIndex.allowed(HomeTabIndex.generationTab), 0);
      expect(HomeTabIndex.allowed(3), 3);
      expect(HomeNavigationBar.shown, [0, 1, 3, 4]);
      expect(HomeNavigationBar.slotOf(3), 2);
      expect(HomeNavigationBar.slotOf(2), 0);
    });

    test('isStoreSafe が true で画像のある作品だけ出す', () {
      expect(StorePolicy.isStoreSafeWork(_work('1')), isTrue);
      expect(StorePolicy.isStoreSafeWork(_work('2', isStoreSafe: false)), isFalse);
      expect(StorePolicy.isStoreSafeWork(_work('3', isStoreSafe: null)), isFalse, reason: 'フィールドが無い');
      expect(StorePolicy.isStoreSafeWork({..._work('4'), 'isStoreSafe': null}), isFalse, reason: 'null');
      expect(StorePolicy.isStoreSafeWork(_work('5', image: '')), isFalse, reason: '画像 URL が空');
      expect(StorePolicy.isStoreSafeWork(null), isFalse);
    });

    test('一覧（listFrom）から安全でない作品を除く', () {
      final list = WorkSummary.listFrom([
        _work('1'),
        _work('2', isStoreSafe: false),
        _work('3', isStoreSafe: null),
        _work('4', image: ''),
        _work('5', rating: 'R15'),
        _work('6', isSensitive: true),
        _work('7'),
      ]);
      expect(list.map((w) => w.id), ['1', '7']);
    });

    test('作品詳細・サムネイルの共通の入口も isStoreSafe を見る', () {
      expect(AppContentFilter.allowsWork(_work('1')), isTrue);
      expect(AppContentFilter.allowsWork(_work('2', isStoreSafe: false)), isFalse);
      expect(isWorkAllowedInApp(_work('3', isStoreSafe: null)), isFalse);
      expect(allowedThumbnail(_work('4'), 'smallThumbnailImageURL'), 'https://img/x.webp');
      expect(allowedThumbnail(_work('5', isStoreSafe: false), 'smallThumbnailImageURL'), isNull);
      // シリーズ・フォルダの表紙は判定が無いので出さない（シリーズ自体は残す）
      final album = {'id': 'a', 'rating': 'G', 'isSensitive': false, 'thumbnailImageURL': 'https://img/a.webp'};
      expect(isAllowedInApp(album), isTrue);
      expect(allowedThumbnail(album, 'thumbnailImageURL'), isNull);
      // タグ・お題のサムネイル
      expect(tagThumbnailIfAllAges(_work('6')), isNotNull);
      expect(tagThumbnailIfAllAges(_work('7', isStoreSafe: false)), isNull);
    });

    test('除いた作品で 1 ページ空になっても続きを読む（空が 4 ページ続いたら終わり）', () async {
      final pages = <int, List<String>>{0: ['a'], 24: [], 48: [], 72: ['b']};
      final calls = <int>[];
      final c = PagedController<String>(fetch: (offset, limit) async {
        calls.add(offset);
        return pages[offset] ?? const [];
      });
      await c.loadMore();
      await c.loadMore();
      expect(c.items, ['a', 'b']);
      expect(c.hasMore, isTrue);
      await c.loadMore();
      expect(c.hasMore, isFalse);
      expect(calls, [0, 24, 48, 72, 96, 120, 144, 168]);
    });

    test('リクエストの実績・見本の絵は出さない', () {
      expect(RequestShowcaseItem({'imageUrls': ['https://img/r.webp']}).imageUrls, isEmpty);
      expect(RequestPlan({'sampleImageUrls': ['https://img/s.webp']}).sampleImageUrls, isEmpty);
    });

    test('使い方ガイドから生成・有料プランの章と言葉を除く', () {
      final j = jsonDecode(File('assets/docs/help_guide.json').readAsStringSync()) as Map<String, dynamic>;
      HelpGuide.storeSafe(j);
      final ids = [for (final s in j['sections'] as List) (s as Map)['id']];
      expect(ids, isNot(contains('generation')));
      expect(ids, isNot(contains('plus')));
      expect([for (final g in j['groups'] as List) (g as Map)['id']], isNot(contains('create')));
      final text = jsonEncode(j['sections']);
      expect(text.contains('生成'), isFalse);
      expect(text.contains('有料プラン'), isFalse);
      expect(text.contains('/generation'), isFalse);
      expect(text.contains('R18'), isFalse);
      expect(ids, containsAll(['quickstart', 'coins', 'requests']));
    });
  });

  group('iOS（strict でない）', () {
    setUp(() => StorePolicy.debugStrict = false);

    test('生成・プランは今までどおり', () {
      expect(StorePolicy.allowsGeneration, isTrue);
      expect(StorePolicy.allowsSubscription, isTrue);
      expect(StorePolicy.allowsUserHeaderImage, isTrue);
      expect(StorePolicy.isBlockedPath('/generation'), isFalse);
      expect(StorePolicy.isBlockedPath('/plans'), isFalse);
      expect(HomeTabIndex.allowed(HomeTabIndex.generationTab), 2);
      expect(HomeNavigationBar.shown, [0, 1, 2, 3, 4]);
    });

    testWidgets('生成のルートを開ける', (tester) async {
      final router = _router();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.go('/plans');
      await tester.pumpAndSettle();
      expect(find.text('plans'), findsOneWidget);
    });

    test('isStoreSafe が無くても作品を出す（iOS はサーバーの判定に頼らない）', () {
      expect(WorkSummary.listFrom([_work('1', isStoreSafe: null), _work('2', isStoreSafe: false)]).map((w) => w.id), ['1', '2']);
      expect(RequestShowcaseItem({'imageUrls': ['https://img/r.webp']}).imageUrls, hasLength(1));
    });

    test('使い方ガイドは全部の章', () {
      final j = jsonDecode(File('assets/docs/help_guide.json').readAsStringSync()) as Map<String, dynamic>;
      final ids = [for (final s in j['sections'] as List) (s as Map)['id']];
      expect(ids, containsAll(['generation', 'plus']));
    });
  });
}
