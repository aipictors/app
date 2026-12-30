import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/posted_generations.dart';
import 'package:flutter_test/flutter_test.dart';

// Web の posted-generations.test.ts と同じ考え方
GenResult _r(String nanoid, {int seed = 100, String prompt = '1girl, white hair', String status = 'DONE', int completedAt = 1000}) =>
    GenResult.fromJson({'id': nanoid, 'nanoid': nanoid, 'status': status, 'seed': seed, 'prompt': prompt, 'completedAt': completedAt});

void main() {
  test('Seed が 0 以下のものは探さない', () {
    expect(PostedGenerations.searchableSeeds([_r('a', seed: -1), _r('b', seed: 0), _r('c', seed: 5), _r('d', seed: 5)]), ['5']);
  });

  test('投稿画面の記録（links）が優先で、記録がない過去の投稿は Seed とプロンプトで探す', () {
    final map = PostedGenerations.toWorkMap(
      [_r('a'), _r('b', seed: 200), _r('c', seed: 300)],
      links: [
        {'nanoid': 'b', 'workId': 'w-link'},
      ],
      works: [
        {'workId': 'w1', 'seed': '100', 'prompt': '1girl,  White hair', 'createdAt': 2000},
        {'workId': 'w2', 'seed': '200', 'prompt': '1girl, white hair', 'createdAt': 2000},
      ],
    );
    expect(map, {'a': 'w1', 'b': 'w-link'});
  });

  test('作品の投稿より後にできた生成・生成中のものは同じと見なさない', () {
    final map = PostedGenerations.toWorkMap(
      [_r('late', completedAt: 3000), _r('running', status: 'IN_PROGRESS')],
      links: const [],
      works: [
        {'workId': 'w1', 'seed': '100', 'prompt': '1girl, white hair', 'createdAt': 2000},
      ],
    );
    expect(map, isEmpty);
  });

  test('同じ Seed・プロンプトの作品が複数あれば、生成より後に投稿したものを選ぶ', () {
    final map = PostedGenerations.toWorkMap(
      [_r('a', completedAt: 1500)],
      links: const [],
      works: [
        {'workId': 'old', 'seed': '100', 'prompt': '1girl, white hair', 'createdAt': 1000},
        {'workId': 'new', 'seed': '100', 'prompt': '1girl, white hair', 'createdAt': 2000},
      ],
    );
    expect(map, {'a': 'new'});
  });
}
