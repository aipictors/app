import 'dart:convert';

import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/post/post_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「使用AI」の一覧のまとまり（Web の app/.../utils/ai-model-categories.ts と同じ）。
/// モデルの一覧には種類の情報がないので、名前の形で分ける。利用者があとから足したモデルも、名前が合えば自動でそのまとまりに入る
enum AiModelCategory { video, service, sdxl, modern, other }

/// 投稿するもの（小説・コラムは画像と同じ扱い）
enum AiModelMedia { image, video }

const aiModelCategoryOrder = AiModelCategory.values;

String aiModelCategoryLabel(AiModelCategory c) => switch (c) {
  AiModelCategory.video => tr('動画', 'Video'),
  AiModelCategory.service => tr('生成サービス・アプリ', 'Services & apps'),
  AiModelCategory.sdxl => tr('SDXL系（Illustrious・NoobAI・Pony など）', 'SDXL family (Illustrious, NoobAI, Pony, etc.)'),
  AiModelCategory.modern => tr('FLUX・Qwen・Z-Image など', 'FLUX, Qwen, Z-Image, etc.'),
  AiModelCategory.other => tr('その他（SD1.5 など）', 'Others (SD1.5, etc.)'),
};

/// 動画をつくる AI（名前に image が入るものは画像のモデルとして扱う）
final _videoPattern = RegExp(
  r'minimax|hailuo|seedance|kling|veo|vidu|video|sora|runway|luma|pika|^wan(?:[\s\d.-]|$)|hunyuan|ltx|animatediff|dreamina|pixverse|hedra|higgsfield|\bmochi\b',
  caseSensitive: false,
);

/// 画像も動画もつくれるサービス（どちらの投稿でも出す）
final _bothPattern = RegExp(r'^grok|^gemini(?!.*nano\s*banana)|omni|^meta\s*ai', caseSensitive: false);

/// 画像生成のサービス・アプリ
final _servicePattern = RegExp(
  r'novel\s*ai|^nai\b|midjourney|niji|chat\s*g|gpt|4o image|dall[-\s]?e|gemini|nano\s*banana|imagefx|imagen|grok|copilot|bing|meta\s*ai|firefly|canva|seedream|mai-image|manus|holara|meitu|pixai|tsubaki|^pix\b|^pix\s*ai|days ai|dayseum|spellai|aipictors|ばりぐっどくん|trinart|ernie|krea|ideogram|leonardo|recraft|flux.*pro|^その他$',
  caseSensitive: false,
);

/// Stable Diffusion XL の系統（Illustrious・NoobAI・Pony・Animagine など）
final _sdxlPattern = RegExp(
  r'xl|illustrious|illu|noob|pony|animagine|^wai(?:[-_\s]|illustrious|nsfw|snack)|\bil\b|ill(?:\s|_|$)|vpred|sdxl|semi-real mm',
  caseSensitive: false,
);

/// SDXL より新しい世代のモデル
final _modernPattern = RegExp(
  r'flux|qwen|z-?image|hidream|sd\s*3|stable\s*diffusion\s*3|auraflow|lumina|\banima\b|moss|cosmos|kolors|pixart|playground|omnigen',
  caseSensitive: false,
);

/// Web の normalize("NFKC").trim() の代わり。全角の英数字・記号と全角スペースを半角にする
/// （名前の判定に使う文字はこれで足りる。Dart には NFKC がない）
String _foldName(String name) =>
    name.replaceAllMapped(RegExp('[！-～]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0)).replaceAll('　', ' ').trim();

bool _isVideoName(String name) => _videoPattern.hasMatch(name) && !RegExp('image', caseSensitive: false).hasMatch(name);

/// モデル名からまとまりを決める
AiModelCategory toAiModelCategory(String name) {
  final n = _foldName(name);
  if (_isVideoName(n) && !_bothPattern.hasMatch(n)) return AiModelCategory.video;
  if (_servicePattern.hasMatch(n)) return AiModelCategory.service;
  if (_modernPattern.hasMatch(n)) return AiModelCategory.modern;
  if (_sdxlPattern.hasMatch(n)) return AiModelCategory.sdxl;
  return AiModelCategory.other;
}

/// このモデルがどちらの投稿で使われるか。null は両方
AiModelMedia? toAiModelMedia(String name) {
  final n = _foldName(name);
  if (_bothPattern.hasMatch(n) || n == 'その他') return null;
  return toAiModelCategory(n) == AiModelCategory.video ? AiModelMedia.video : AiModelMedia.image;
}

/// この投稿（画像・動画）の一覧に出すモデルか
bool isAiModelForMedia(NamedOption model, AiModelMedia media) {
  final m = toAiModelMedia(model.name);
  return m == null || m == media;
}

/// もう選ばせないモデル（「CustomModel(その他)」はどのモデルか分からないので、名前で選ぶか足してもらう）。
/// すでにこのモデルの作品を編集するときは、選ばれている間だけ一覧に残す
bool isRetiredAiModel(NamedOption model) => RegExp(r'^custommodel', caseSensitive: false).hasMatch(model.name.trim());

/// 一覧に出すモデル（もう選ばせないものは、選ばれているときだけ残す）
List<NamedOption> selectableAiModels(List<NamedOption> models, String? selectedId) =>
    models.where((m) => !isRetiredAiModel(m) || m.id == selectedId).toList();

class AiModelGroup {
  const AiModelGroup(this.category, this.models);

  final AiModelCategory category;
  final List<NamedOption> models;
}

/// まとまりごとに分けた一覧。投稿の種類に合わないモデルは外す（画像のときは動画の AI を出さない）。
/// 検索しているときと、選ばれているモデルは種類に関係なく残す（名前で分けきれないモデルも探せるように）
List<AiModelGroup> groupAiModels(List<NamedOption> models, AiModelMedia media, {required String? selectedId, required bool isSearching}) {
  final groups = <AiModelCategory, List<NamedOption>>{};
  for (final model in models) {
    final shown = isSearching || model.id == selectedId || isAiModelForMedia(model, media);
    if (!shown) continue;
    groups.putIfAbsent(toAiModelCategory(model.name), () => []).add(model);
  }
  // 画像の投稿では「動画」を最後に回す（選ばれているときだけ出る）
  final order = media == AiModelMedia.video ? aiModelCategoryOrder : [...aiModelCategoryOrder.where((c) => c != AiModelCategory.video), AiModelCategory.video];
  return [
    for (final c in order)
      if (groups[c] != null) AiModelGroup(c, groups[c]!),
  ];
}

/// 畳んでいるまとまりの記録を読む（無い・壊れているときは null = まだ決めていない）。知らない名前は除く
List<AiModelCategory>? parseCollapsedAiModelCategories(String? raw) {
  if (raw == null) return null;
  try {
    final value = jsonDecode(raw);
    if (value is! List) return null;
    return [
      for (final item in value)
        for (final c in aiModelCategoryOrder)
          if (c.name == item) c,
    ];
  } on FormatException {
    return null;
  }
}

/// 開いたとき畳んでおくまとまり（まだ決めていなければ、選んでいるモデルのまとまり以外）
List<AiModelCategory> effectiveCollapsedCategories(List<AiModelCategory>? saved, AiModelCategory? selected) =>
    saved ?? aiModelCategoryOrder.where((c) => c != selected).toList();

/// 前回選んだモデルを入れてよいか（一覧にあり、もう選ばせないモデルでなく、この種類の投稿で使うもの）。
/// 以前の記録に別の種類のモデルが残っていても、種類が合わなければ入れない
NamedOption? usableLastAiModel(List<NamedOption> models, String? savedId, AiModelMedia media) {
  final saved = models.where((m) => m.id == savedId).firstOrNull;
  if (saved == null || isRetiredAiModel(saved)) return null;
  return isAiModelForMedia(saved, media) ? saved : null;
}

/// 前回のモデル・畳んだまとまりの記録（画像と動画で別。端末の SharedPreferences）
class AiModelPrefs {
  AiModelPrefs._();

  static String lastModelKey(AiModelMedia media) => media == AiModelMedia.video ? 'post-form-last-ai-model-video' : 'post-form-last-ai-model';
  static String collapsedKey(AiModelMedia media) => media == AiModelMedia.video ? 'post-form-ai-model-collapsed-video' : 'post-form-ai-model-collapsed';

  static Future<String?> loadLastModelId(AiModelMedia media) async {
    try {
      return (await SharedPreferences.getInstance()).getString(lastModelKey(media));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveLastModelId(AiModelMedia media, String? id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(lastModelKey(media));
      } else {
        await prefs.setString(lastModelKey(media), id);
      }
    } catch (_) {}
  }

  static Future<List<AiModelCategory>?> loadCollapsed(AiModelMedia media) async {
    try {
      return parseCollapsedAiModelCategories((await SharedPreferences.getInstance()).getString(collapsedKey(media)));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveCollapsed(AiModelMedia media, List<AiModelCategory> value) async {
    try {
      await (await SharedPreferences.getInstance()).setString(collapsedKey(media), jsonEncode([for (final c in value) c.name]));
    } catch (_) {}
  }
}
