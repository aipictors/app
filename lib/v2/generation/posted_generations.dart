import 'package:aipictors/v2/generation/generation_api.dart';

/// 生成履歴のどれが投稿済みかを決める（Web の posted-generations.ts と同じ）。
/// - links: 投稿画面から投稿したときの記録
/// - works: 記録がない過去の投稿は、Seed とプロンプトが同じ作品を探す
///   （Seed を固定して生成することがあるので、Seed だけでは同じと見なさない）。
///   「設定を再利用」で作った生成も Seed とプロンプトが同じになるので、生成中のものと、作品の投稿より後にできた生成は同じと見なさない
class PostedGenerations {
  PostedGenerations._();

  static const query = r'''
query PostedGenerations($nanoids: [String!]!, $seeds: [String!]!) {
  postedGenerations(nanoids: $nanoids, seeds: $seeds) {
    links { nanoid workId }
    works { workId seed prompt createdAt }
  }
}''';

  /// 空白と区切りの違いは同じと見なす
  static String normalizePrompt(String prompt) => prompt.toLowerCase().replaceAll(RegExp(r'[\s,]+'), ' ').trim();

  /// 調べる Seed（-1 はランダム指定のまま、0 は未設定なので探さない）
  static List<String> searchableSeeds(Iterable<GenResult> tasks) => {
    for (final t in tasks)
      if (t.seed > 0) t.seed.toString(),
  }.toList();

  /// nanoid → 作品の ID
  static Map<String, String> toWorkMap(Iterable<GenResult> tasks, {required List<Map<String, dynamic>> links, required List<Map<String, dynamic>> works}) {
    final result = <String, String>{};
    final bySeedAndPrompt = <String, List<({String workId, int? createdAt})>>{};
    for (final w in works) {
      final workId = w['workId']?.toString();
      final seed = w['seed']?.toString();
      final prompt = w['prompt']?.toString();
      if (workId == null || seed == null || prompt == null) continue;
      final createdAt = w['createdAt'];
      bySeedAndPrompt.putIfAbsent('$seed|${normalizePrompt(prompt)}', () => []).add((workId: workId, createdAt: createdAt is num ? createdAt.toInt() : null));
    }
    for (final t in tasks) {
      final nanoid = t.nanoid;
      if (nanoid == null || nanoid.isEmpty || t.seed <= 0) continue;
      if (normalizePrompt(t.prompt).isEmpty) continue;
      // 生成中（順番待ちを含む）はまだ投稿できない
      if (t.status != 'DONE') continue;
      final completedAt = t.completedAt > 0 ? t.completedAt : null;
      final candidates = bySeedAndPrompt['${t.seed}|${normalizePrompt(t.prompt)}'];
      if (candidates == null) continue;
      for (final w in candidates) {
        if (completedAt == null || w.createdAt == null || completedAt <= w.createdAt!) {
          result[nanoid] = w.workId;
          break;
        }
      }
    }
    // 投稿画面の記録を優先する
    for (final l in links) {
      final nanoid = l['nanoid']?.toString();
      final workId = l['workId']?.toString();
      if (nanoid != null && workId != null) result[nanoid] = workId;
    }
    return result;
  }
}
