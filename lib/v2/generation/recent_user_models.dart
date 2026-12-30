import 'dart:convert';

import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 最近使ったみんなのモデル（チェックポイント）。Web の recent-user-checkpoints.ts と同じ（localStorage の代わりに端末に 8 件まで）。
/// アプリには最近使った公式モデルの枠がないので、モデルを選ぶシートの先頭に小さく並べる。R18 は覚えない・出さない
class RecentUserModels {
  RecentUserModels._();

  static const limit = 8;
  static const key = 'v2.generation.recentUserCheckpoints';

  /// 先頭に入れる（同じモデルは前のものを消し、上限を超えた古いものは捨てる）。R18 は入れない
  static List<UserModel> push(List<UserModel> list, UserModel entry, {int max = limit}) {
    if (entry.isR18 || entry.id.isEmpty) return list;
    return [entry, ...list.where((m) => m.id != entry.id)].take(max).toList();
  }

  /// シートに出す分。選択中のモデルと R18 は除き、最大 [max] 件
  static List<UserModel> visible(List<UserModel> list, {String? selectedId, int max = 8}) => list.where((m) => !m.isR18 && m.id != selectedId).take(max).toList();

  static Map<String, dynamic> toJson(UserModel m) => {'id': m.id, 'name': m.name, 'baseModel': m.baseModel, 'thumbnailUrl': m.thumbnailUrl, 'rating': m.rating};

  static UserModel? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return UserModel(
      id: id,
      kind: 'CHECKPOINT',
      name: j['name']?.toString() ?? '',
      baseModel: j['baseModel']?.toString() ?? 'SDXL',
      thumbnailUrl: j['thumbnailUrl']?.toString(),
      triggerWords: '',
      recommendedWeight: 0.8,
      status: 'READY',
      useCount: 0,
      authorName: null,
      authorId: null,
      rating: j['rating']?.toString() ?? 'G',
    );
  }

  static Future<List<UserModel>> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.map(fromJson).whereType<UserModel>().where((m) => !m.isR18).take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 選んだモデルを覚えて、新しい一覧を返す（保存できなくても一覧は返す）
  static Future<List<UserModel>> remember(UserModel model) async {
    final next = push(await load(), model);
    try {
      await (await SharedPreferences.getInstance()).setString(key, jsonEncode(next.map(toJson).toList()));
    } catch (_) {
      // 覚えられなくても選べる
    }
    return next;
  }
}
