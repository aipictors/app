import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/post/post_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => Api.debugMutationHandler = null);

  test('生成履歴から選んだ画像は、投稿した作品とつなぐ（投稿済みの印）', () async {
    final sent = <Map<String, dynamic>?>[];
    Api.debugMutationHandler = (doc, vars) async {
      expect(doc, contains(r'linkWorkToGenerations(workId: $workId'));
      sent.add(vars);
      return {'linkWorkToGenerations': 1};
    };
    await PostApi.linkWorkToGenerations('w1', ['n1', 'n2']);
    expect(sent, [
      {'workId': 'w1', 'generationNanoids': ['n1', 'n2']},
    ]);
  });

  test('生成画像がなければ送らない・つなぐのに失敗しても投稿は失敗にしない', () async {
    var calls = 0;
    Api.debugMutationHandler = (doc, vars) async {
      calls++;
      throw const ApiException('失敗');
    };
    await PostApi.linkWorkToGenerations('w1', const []);
    expect(calls, 0);
    await PostApi.linkWorkToGenerations('w1', ['n1']);
    expect(calls, 1);
  });
}
