import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/recent_user_models.dart';
import 'package:flutter_test/flutter_test.dart';

// Web の recent-user-checkpoints.test.ts と同じ考え方
UserModel _m(String id, {String rating = 'G'}) => UserModel(id: id, kind: 'CHECKPOINT', name: 'm$id', baseModel: 'SDXL', thumbnailUrl: 't$id', triggerWords: '', recommendedWeight: 0.8, status: 'READY', useCount: 0, authorName: null, authorId: null, rating: rating);

void main() {
  test('選んだモデルを先頭に入れ、同じモデルは前のものを消す', () {
    final list = RecentUserModels.push([_m('1'), _m('2')], _m('2'));
    expect(list.map((m) => m.id), ['2', '1']);
  });

  test('上限を超えた古いものは捨てる', () {
    var list = <UserModel>[];
    for (var i = 1; i <= 10; i++) {
      list = RecentUserModels.push(list, _m('$i'));
    }
    expect(list.length, RecentUserModels.limit);
    expect(list.first.id, '10');
    expect(list.last.id, '3');
  });

  test('R18 は覚えない・出さない', () {
    expect(RecentUserModels.push([_m('1')], _m('2', rating: 'R18')).map((m) => m.id), ['1']);
    expect(RecentUserModels.push([_m('1')], _m('3', rating: 'R18G')).map((m) => m.id), ['1']);
    expect(RecentUserModels.visible([_m('1', rating: 'R18'), _m('2')]).map((m) => m.id), ['2']);
  });

  test('今選んでいるモデルは並べない', () {
    expect(RecentUserModels.visible([_m('1'), _m('2')], selectedId: '1').map((m) => m.id), ['2']);
  });

  test('保存した形から戻せる', () {
    final back = RecentUserModels.fromJson(RecentUserModels.toJson(_m('5')))!;
    expect((back.id, back.name, back.baseModel, back.thumbnailUrl, back.rating), ('5', 'm5', 'SDXL', 't5', 'G'));
    expect(RecentUserModels.fromJson({'name': 'x'}), isNull);
  });
}
