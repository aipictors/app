import 'package:aipictors/v2/community/events_screen.dart';
import 'package:aipictors/v2/core/list_like_count.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:aipictors/v2/explore/explore_api.dart';
import 'package:aipictors/v2/explore/ranking_screen.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:aipictors/v2/widgets/work_grid.dart';
import 'package:aipictors/v2/work/comment_drafts.dart';
import 'package:aipictors/v2/work/work_creator_note.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

WorkSummary work(String id, {bool liked = false, int likes = 0, String userId = '2'}) => WorkSummary.fromJson({
      'id': id,
      'title': '作品$id',
      'isLiked': liked,
      'likesCount': likes,
      'user': {'id': userId, 'login': 'u', 'name': '作者'},
    });

Widget app(Widget child, {double width = 200}) => MaterialApp(home: Scaffold(body: SizedBox(width: width, child: child)));

void main() {
  testWidgets('一覧のハートは 0 件でも出て、押せる範囲が 44px 以上', (tester) async {
    ListLikeCount.hidden.value = false;
    await tester.pumpWidget(app(WorkCard(work: work('1'))));
    expect(find.byType(WorkLikeButton), findsOneWidget);
    final size = tester.getSize(find.byType(WorkLikeButton));
    expect(size.width, greaterThanOrEqualTo(44));
    expect(size.height, greaterThanOrEqualTo(44));
    expect(find.text('0'), findsNothing);
  });

  testWidgets('カードの中のハートを押しても、外側（作品を開く）は反応しない', (tester) async {
    var opened = 0;
    var liked = 0;
    await tester.pumpWidget(app(Pressable(
      onTap: () => opened++,
      child: SizedBox(
        height: 200,
        child: Stack(children: [Positioned(right: 0, bottom: 0, child: Pressable(onTap: () => liked++, child: const SizedBox(key: ValueKey('heart'), width: 44, height: 44)))]),
      ),
    )));
    await tester.tap(find.byKey(const ValueKey('heart')));
    expect((liked, opened), (1, 0));
    await tester.tapAt(const Offset(20, 20));
    expect((liked, opened), (1, 1));
  });

  testWidgets('いいね済みは塗りのハート、自分の作品の一覧では押せるハートを出さない', (tester) async {
    await tester.pumpWidget(app(WorkCard(work: work('1', liked: true, likes: 3))));
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    await tester.pumpWidget(app(WorkCard(work: work('1', likes: 3), canLike: false)));
    expect(find.byType(WorkLikeButton), findsNothing);
    expect(find.text('3'), findsOneWidget);
  });

  test('イベント: 並びは全員分、いいね済みは自分の結果から。前のページで読んだぶんも使う', () {
    final own = <String, WorkSummary>{};
    // b はブロック中の作者。ログイン中の 1 ページ目は b が外れて c まで返る
    final first = mergeHiddenWorks(
      own: own,
      mine: [work('a', liked: true), work('c', liked: true)],
      everyone: [work('a'), work('b', userId: '9')],
    );
    expect(first.map((w) => w.id), ['a', 'b']);
    expect(first.first.isLiked, isTrue);
    final second = mergeHiddenWorks(own: own, mine: [work('d')], everyone: [work('c'), work('d')]);
    expect(second.map((w) => w.id), ['c', 'd']);
    expect(second.first.isLiked, isTrue);
  });

  test('コメントの下書きは作品・返信先・ユーザーごとに分かれ、空にすると消える', () {
    final a = CommentDrafts.keyFor(workId: '1', userId: 'x');
    final reply = CommentDrafts.keyFor(workId: '1', replyToId: '5', userId: 'x');
    final other = CommentDrafts.keyFor(workId: '1', userId: 'y');
    CommentDrafts.write(a, '書きかけ');
    expect(CommentDrafts.read(a), '書きかけ');
    expect(CommentDrafts.read(reply), '');
    expect(CommentDrafts.read(other), '');
    CommentDrafts.write(a, '');
    expect(CommentDrafts.read(a), '');
  });

  testWidgets('作者コメント: 無ければ他の人には出さず、作者には書くボタン。あれば本文を出す', (tester) async {
    await tester.pumpWidget(app(const WorkCreatorNote(workId: '1', note: null, isOwner: false)));
    expect(find.textContaining('作者コメント'), findsNothing);
    await tester.pumpWidget(app(const WorkCreatorNote(workId: '1', note: null, isOwner: true), width: 390));
    expect(find.text('作者コメントを書く'), findsOneWidget);
    await tester.tap(find.text('作者コメントを書く'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(app(const WorkCreatorNote(key: ValueKey('x'), workId: '1', note: '裏話 https://www.aipictors.com/', isOwner: false)));
    expect(find.textContaining('裏話', findRichText: true), findsOneWidget);
    expect(find.text('編集'), findsNothing);
  });

  testWidgets('ランキングの決まりは閉じていて、押すと出る', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: RankingRulesNote(period: RankingPeriod.daily)))));
    expect(find.textContaining('毎朝 4 時ごろ'), findsNothing);
    await tester.tap(find.text('ランキングの決まり'));
    await tester.pumpAndSettle();
    expect(find.textContaining('毎朝 4 時ごろ'), findsOneWidget);
  });
}
