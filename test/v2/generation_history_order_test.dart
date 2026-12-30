import 'package:aipictors/v2/generation/generation_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('古い順は where.isOldestFirst になり、絞り込みの扱いにはならない', () {
    final c = GenController();
    expect(c.historyWhere, isEmpty);
    c.historyOldestFirst = true;
    expect(c.historyWhere, {'isOldestFirst': true});
    expect(c.hasHistoryFilter, false);
    c
      ..historyMinRating = 3
      ..historyProtectedOnly = true;
    expect(c.historyWhere, {'minRating': 3, 'isProtected': true, 'isOldestFirst': true});
    c.dispose();
  });
}
