import 'package:aipictors/v2/community/support_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('以前の相談を開いて選べる（解決済みの印つき）', (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SupportPastTickets(
          tickets: const [
            {'id': 't1', 'status': 'resolved', 'summary': 'コインが届かない', 'updatedAt': 1767000000},
            {'id': 't2', 'status': 'staff_replied', 'summary': null, 'updatedAt': 1767100000},
          ],
          busy: false,
          onOpen: (id) => opened = id,
        ),
      ),
    ));
    expect(find.text('以前の相談を見る（2件）'), findsOneWidget);
    expect(find.text('コインが届かない'), findsNothing);

    await tester.tap(find.text('以前の相談を見る（2件）'));
    await tester.pumpAndSettle();
    expect(find.text('コインが届かない'), findsOneWidget);
    expect(find.text('お問い合わせ'), findsOneWidget);
    expect(find.textContaining('解決済み・'), findsOneWidget);

    await tester.tap(find.text('コインが届かない'));
    expect(opened, 't1');
  });

  testWidgets('読み込み中は開けない', (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SupportPastTickets(tickets: const [{'id': 't1', 'status': 'ai', 'summary': 'a', 'updatedAt': 1}], busy: true, onOpen: (id) => opened = id),
      ),
    ));
    await tester.tap(find.text('以前の相談を見る（1件）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a'));
    expect(opened, isNull);
  });

  testWidgets('運営に引き継ぐ前は「運営に確認してもらう」、引き継いだあとは確認中の案内', (tester) async {
    var escalated = 0;
    Widget actions(bool waiting) => MaterialApp(home: Scaffold(body: SupportTicketActions(waitingStaff: waiting, busy: false, onEscalate: () => escalated++, onResolve: () {})));
    await tester.pumpWidget(actions(false));
    await tester.tap(find.text('運営に確認してもらう'));
    expect(escalated, 1);
    await tester.pumpWidget(actions(true));
    expect(find.text('運営に確認してもらう'), findsNothing);
    expect(find.textContaining('運営が確認中です'), findsOneWidget);
  });
}
