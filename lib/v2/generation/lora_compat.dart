import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';

/// LoRA が効くモデルの系統（Web の lib/user-models/lora-compat.ts と dit-models.ts と同じ）。
/// SD1.5 の LoRA は SD1.5 のモデルだけ、SDXL の LoRA は SDXL 系（SDXL・Illustrious・NoobAI・Pony）だけ、
/// Z-Image の LoRA は Z-Image Turbo だけ、Anima の LoRA は公式の Anima・Anima Turbo だけで効く。
/// 合わない組み合わせは生成サーバーが黙って無視する。
/// 系統は 'SD1' / 'SDXL' / 'ZIMAGE' / 'ANIMA'（モデル側は LoRA を使えないものが 'NONE'、分からないものは null）
class LoraCompat {
  LoraCompat._();

  static const sd1 = 'SD1';
  static const sdxl = 'SDXL';
  static const zimage = 'ZIMAGE';
  static const anima = 'ANIMA';
  static const none = 'NONE';

  /// 公式 LoRA のうち SDXL 用のもの（生成サーバーの LoRA ファイルで確かめたもの）
  static const _officialSdxlLoras = {'pictorchan_ilxl20', 'deltamon_beta'};

  /// 公式の Anima 用 LoRA は名前を _anima で終える（animagine などの SDXL と区別するため末尾だけ見る）
  static final _animaName = RegExp(r'_anima$', caseSensitive: false);
  static final _sdxlName = RegExp(r'(^|[_\-\s])(sdxl|xl|ilxl|illustrious|noobai?|pony)', caseSensitive: false);

  static String officialLoraFamily(String name) {
    final n = name.replaceAll(RegExp(r'\.safetensors$', caseSensitive: false), '');
    if (_animaName.hasMatch(n)) return anima;
    if (_officialSdxlLoras.contains(n) || _sdxlName.hasMatch(n)) return sdxl;
    return sd1;
  }

  /// みんなのモデルの LoRA の系統（ベースモデルで決まる。その他・MOSS は分からないので null）
  static String? userLoraFamily(String? baseModel) => switch (baseModel) {
    'SD1.5' => sd1,
    'SDXL' || 'PONY' || 'ILLUSTRIOUS' || 'NOOBAI' => sdxl,
    'ZIMAGE' => zimage,
    'ANIMA' => anima,
    _ => null,
  };

  /// 選んだ LoRA の系統（みんなの LoRA は選んだときに覚えた系統、公式は名前から）
  static String? pickFamily(LoraPick pick) => pick.isUserModel ? pick.family : officialLoraFamily(pick.name);

  static final _ditLabels = <(RegExp, String)>[
    (RegExp(r'^z[_-]?image[_-]?turbo$', caseSensitive: false), 'Z-Image Turbo'),
    (RegExp(r'^moss[_-]image$', caseSensitive: false), 'MOSS Image'),
    (RegExp(r'^moss[_-]jibmix[_-]v3$', caseSensitive: false), 'Jib Mix Moss'),
    // animagine・animaPencil などの SDXL モデルと区別するため、名前全体で見る
    (RegExp(r'^anima([_-](turbo|base|aesthetic))?$', caseSensitive: false), 'Anima'),
  ];

  /// DiT 系の公式モデルなら表示名（違えば null）
  static String? ditLabel(String modelName) {
    final name = modelName.trim().split('/').last.replaceAll(RegExp(r'\s*\[[0-9a-f]{8,64}\]$', caseSensitive: false), '').replaceAll(RegExp(r'\.(safetensors|ckpt)$', caseSensitive: false), '');
    for (final (pattern, label) in _ditLabels) {
      if (pattern.hasMatch(name)) return label;
    }
    return null;
  }

  /// 公式モデルの系統。LoRA が効く DiT（Z-Image・Anima）は専用の系統、ほかの DiT・Gemini・FLUX は LoRA 非対応
  static String? officialCheckpointFamily({required String name, required String type}) {
    switch (ditLabel(name)) {
      case 'Z-Image Turbo':
        return zimage;
      case 'Anima':
        return anima;
      case final String _:
        return none;
    }
    return switch (type) {
      'SD1' => sd1,
      'SDXL' => sdxl,
      'GEMINI' || 'FLUX' || 'SD5' => none,
      _ => null,
    };
  }

  /// 今選んでいるモデルの系統（みんなのモデルのチェックポイントは SD1.5 / SDXL。分からなければ null）
  static String? currentFamily(GenSettings settings, ImageModel? model) {
    final user = settings.userCheckpoint;
    if (user != null) return user.modelType == 'SD1' ? sd1 : sdxl;
    if (model == null) return null;
    return officialCheckpointFamily(name: model.name, type: model.type);
  }

  /// 効くかどうか。どちらかが分からないときは null（警告しない）
  static bool? isUsableWith(String? lora, String? checkpoint) {
    if (lora == null || checkpoint == null) return null;
    return lora == checkpoint;
  }

  /// LoRA 一覧に並べるか。公式の LoRA は Anima の系統だけ、Anima のモデルでは Anima 用と、Anima のモデルでない時は Anima 用を隠す
  /// （SD1.5 と SDXL の公式 LoRA は名前から決めた系統が当てにならないので、今までどおり隠さず警告だけ）
  static bool showsOfficial(String name, String? checkpoint) {
    final family = officialLoraFamily(name);
    if (family == anima) return checkpoint == null || checkpoint == anima;
    return checkpoint != anima;
  }

  /// 警告の文（効かないとき。分からない・効くときは null）
  static String? warning(String? lora, String? checkpoint, String Function(String ja, String en) t) {
    if (isUsableWith(lora, checkpoint) != false) return null;
    if (checkpoint == none) return t('今のモデルでは LoRA は使えません', 'LoRA does not work with the current model');
    return t('今のモデルでは効きません（${familyLabel(lora!)} 用）', 'Has no effect on the current model (for ${familyLabel(lora)})');
  }

  static String familyLabel(String family) => switch (family) {
    sd1 => 'SD1.5',
    sdxl => 'SDXL',
    zimage => 'Z-Image',
    anima => 'Anima',
    _ => family,
  };
}
