import 'package:aipictors/v2/post/post_tags.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('moveTag', () {
    test('from 番目を to 番目へ動かす', () {
      expect(moveTag(['a', 'b', 'c', 'd'], 0, 2), ['b', 'c', 'a', 'd']);
      expect(moveTag(['a', 'b', 'c', 'd'], 3, 1), ['a', 'd', 'b', 'c']);
    });
    test('範囲の外や同じ位置は元のまま', () {
      final tags = ['a', 'b'];
      expect(moveTag(tags, 1, 1), tags);
      expect(moveTag(tags, -1, 0), tags);
      expect(moveTag(tags, 0, 2), tags);
    });
  });

  group('よく使うタグの整形', () {
    test('空・重なり・数値は捨て、前後の空白を削る', () {
      expect(normalizeSavedPostTags([' a ', 'a', '', 3, 'b']), ['a', 'b']);
      expect(normalizeSavedPostTags(null), isEmpty);
    });
    test('50 個を超える分は足さない', () {
      final many = List.generate(60, (i) => 't$i');
      expect(normalizeSavedPostTags(many), hasLength(maxSavedPostTags));
      expect(addSavedPostTags(many.take(50).toList(), ['new']), hasLength(50));
    });
    test('足す・外す', () {
      expect(addSavedPostTags(['a'], ['a', 'b']), ['a', 'b']);
      expect(removeSavedPostTag(['a', 'b'], 'a'), ['b']);
    });
    test('保存して読み直せる', () async {
      SharedPreferences.setMockInitialValues({});
      await SavedPostTagsStore.save(['x', 'y']);
      expect(await SavedPostTagsStore.load(), ['x', 'y']);
    });
  });

  group('SavedPostTags', () {
    Future<List<String>> pump(WidgetTester tester, List<String> attached, {bool full = false}) async {
      SharedPreferences.setMockInitialValues({savedPostTagsKey: ['a', 'b']});
      final added = <String>[];
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SavedPostTags(tags: attached, isFull: full, onAddTag: added.add))));
      await tester.pumpAndSettle();
      return added;
    }

    testWidgets('押すと 1 つ付き、付けたものは押せない', (tester) async {
      final added = await pump(tester, ['a']);
      await tester.tap(find.text('a'));
      await tester.tap(find.text('b'));
      expect(added, ['b']);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('上限のときは押せない', (tester) async {
      final added = await pump(tester, [], full: true);
      await tester.tap(find.text('a'));
      expect(added, isEmpty);
    });

    testWidgets('編集で × を押すと外れる', (tester) async {
      await pump(tester, []);
      await tester.tap(find.text('編集'));
      await tester.pump();
      await tester.tap(find.descendant(of: find.byType(InputChip).first, matching: find.byType(Icon)).last);
      await tester.pump();
      expect(find.text('a'), findsNothing);
      expect((await SavedPostTagsStore.load()), ['b']);
    });
  });
}
