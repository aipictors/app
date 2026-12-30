import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';

/// 対話で作る（Web の /generation/chat）の提案を、生成画面の設定に入れる内容にする
/// （Web の routes/($lang).generation_.chat/utils/chat-generation-plan.ts と同じ決まり）。
/// AI の答えはそのまま信じず、ここでもう一度確かめる（知らないモデル・LoRA は使わない、モデルに合わない LoRA は外す、
/// プランの LoRA の数まで、画像が無いのに画像を使うモードにしない）。生成は今までの生成の仕組みで頼む

/// AI の提案（aipictors-api の lib/generation-chat.ts の形）
class ChatProposal {
  const ChatProposal({
    required this.mode,
    required this.title,
    required this.prompt,
    required this.negativePrompt,
    required this.modelId,
    required this.loras,
    required this.aspect,
    required this.strength,
    required this.changes,
  });

  /// text / variation / edit_image / lineart_to_image / sketch_to_image / image_to_lineart
  final String mode;
  final String title;

  /// 英語のタグ（品質タグ・LoRA は含まない）
  final String prompt;
  final String negativePrompt;

  /// "keep" は今のモデルのまま
  final String modelId;
  final List<({String name, double weight})> loras;

  /// keep / square / portrait / landscape
  final String aspect;

  /// 画像から生成のときの変える強さ（0.2〜0.85）
  final double strength;
  final List<String> changes;

  static ChatProposal? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final loras = <({String name, double weight})>[];
    final list = raw['loras'];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final name = item['name']?.toString() ?? '';
        if (name.isEmpty) continue;
        final w = item['weight'];
        loras.add((name: name, weight: w is num ? w.toDouble() : 0.8));
      }
    }
    final changes = raw['changes'];
    final strength = raw['strength'];
    return ChatProposal(
      mode: raw['mode']?.toString() ?? 'text',
      title: raw['title']?.toString() ?? '',
      prompt: raw['prompt']?.toString() ?? '',
      negativePrompt: raw['negativePrompt']?.toString() ?? '',
      modelId: raw['modelId']?.toString() ?? 'keep',
      loras: loras,
      aspect: raw['aspect']?.toString() ?? 'keep',
      strength: strength is num ? strength.toDouble() : 0.5,
      changes: changes is List ? changes.map((c) => c.toString()).where((c) => c.isNotEmpty).toList() : const [],
    );
  }
}

/// モデルに合うおすすめの設定（Web の RepresentativeSettings）
class ChatModelSettings {
  const ChatModelSettings({
    required this.sizeType,
    required this.sampler,
    required this.scheduler,
    required this.steps,
    required this.scale,
    required this.clipSkip,
    required this.qualityPrompt,
    required this.negativePrompt,
  });

  final String sizeType;
  final String sampler;
  final String? scheduler;
  final int steps;
  final double scale;
  final int clipSkip;
  final String qualityPrompt;
  final String negativePrompt;
}

/// 元の画像の使い方
class ChatReference {
  const ChatReference.none() : kind = 'none', strength = 0, module = null, model = null, weight = 0;

  const ChatReference.i2i(this.strength) : kind = 'i2i', module = null, model = null, weight = 0;

  const ChatReference.controlNet({required String this.module, required String this.model, required this.weight}) : kind = 'controlnet', strength = 0;

  /// none / i2i / controlnet
  final String kind;
  final double strength;
  final String? module;
  final String? model;
  final double weight;

  Map<String, dynamic> toJson() => switch (kind) {
    'i2i' => {'kind': 'i2i', 'strength': strength},
    'controlnet' => {'kind': 'controlnet', 'module': module, 'model': model, 'weight': weight},
    _ => {'kind': 'none'},
  };
}

class ChatPlan {
  const ChatPlan({
    required this.model,
    required this.isModelChanged,
    required this.settings,
    required this.sizeType,
    required this.prompt,
    required this.negativePrompt,
    required this.loras,
    required this.droppedLoras,
    required this.reference,
    required this.mode,
  });

  final ImageModel model;

  /// 今のモデルから変わるか（変わるときはモデルに合うおすすめの設定も入れる）
  final bool isModelChanged;
  final ChatModelSettings settings;
  final String sizeType;

  /// LoRA のタグを含まないプロンプト（LoRA は設定の LoRA 欄に入れる）
  final String prompt;
  final String negativePrompt;
  final List<({String name, double weight})> loras;

  /// モデルに合わない・数を超えたので外した LoRA
  final List<String> droppedLoras;
  final ChatReference reference;
  final String mode;

  /// Web と同じ書き方の、送るプロンプト（会話に結び付ける記録用）
  String get promptText => [prompt, ...loras.map((l) => '<lora:${l.name}:${l.weight == l.weight.roundToDouble() ? l.weight.toStringAsFixed(0) : l.weight}>')].join(' ').trim();
}

/// 作れなかった理由
enum ChatPlanError { noModel, needsImage, controlNetUnsupported }

class ChatPlanner {
  ChatPlanner._();

  static const _imageModes = {'edit_image', 'lineart_to_image', 'sketch_to_image', 'image_to_lineart'};

  /// 元画像を使うモード
  static bool isImageMode(String mode) => _imageModes.contains(mode);

  /// 拡散モデルが別ファイルの新しい世代のモデル（Z-Image など。LoRA・ControlNet は使えない）
  static final _ditModels = [
    RegExp(r'^z[_-]?image[_-]?turbo$', caseSensitive: false),
    RegExp(r'^moss[_-]image$', caseSensitive: false),
    RegExp(r'^moss[_-]jibmix[_-]v3$', caseSensitive: false),
    RegExp(r'^anima([_-](turbo|base|aesthetic))?$', caseSensitive: false),
  ];

  static bool isDit(String modelName) {
    final name = modelName.trim().split('/').last.replaceAll(RegExp(r'\s*\[[0-9a-f]{8,64}\]$', caseSensitive: false), '').replaceAll(RegExp(r'\.(safetensors|ckpt)$', caseSensitive: false), '');
    return _ditModels.any((p) => p.hasMatch(name));
  }

  /// 対話で選べるモデル（SD1.5・SDXL のイラスト・セミリアル。DiT・Gemini・FLUX・R18 向けは外す）
  static bool isSelectable(ImageModel model) {
    if (model.type != 'SD1' && model.type != 'SDXL') return false;
    if (isDit(model.name)) return false;
    if (RegExp('R18', caseSensitive: false).hasMatch(model.displayName)) return false;
    return true;
  }

  /// 返事の提案をそのまま生成に回すか。送ったらすぐ生成がオンで、送る前より新しい返事に提案があるときだけ（オフなら「この内容で生成」を押すまで作らない）
  static bool shouldAutoGenerate({required bool autoGenerate, required int? previousAssistantId, required int replyId, required String? replyIntent, required bool hasProposal}) {
    return autoGenerate && replyId != previousAssistantId && replyIntent == 'propose' && hasProposal;
  }

  /// 提案を設定に入れるときに、モデルとおすすめの設定を入れ直すか。
  /// みんなのモデルを選んだままだと、裏の公式モデルが提案と同じでも、そのままではみんなのモデルで作られてしまう（提案のカードの表示・コインとずれる）ので、外して入れ直す
  static bool shouldResetModel({required bool isModelChanged, required bool hasUserCheckpoint}) => isModelChanged || hasUserCheckpoint;

  /// LoRA・ControlNet が使える SD1.5 / SDXL のモデルか
  static bool isStableDiffusion(ImageModel model) => (model.type == 'SD1' || model.type == 'SDXL') && !isDit(model.name);

  // Web の representative-models.ts と同じ
  static const _sdxlIllustrious = ChatModelSettings(
    sizeType: 'SD3_832_1216',
    sampler: 'Euler a',
    scheduler: null,
    steps: 28,
    scale: 5,
    clipSkip: 2,
    qualityPrompt: 'masterpiece, best quality, amazing quality, very aesthetic',
    negativePrompt: 'nsfw, worst quality, low quality, bad anatomy, bad hands, watermark',
  );

  static const _sdxlReal = ChatModelSettings(
    sizeType: 'SD3_832_1216',
    sampler: 'DPM++ 2M',
    scheduler: 'Karras',
    steps: 30,
    scale: 5,
    clipSkip: 1,
    qualityPrompt: 'photorealistic, best quality, detailed skin, natural lighting',
    negativePrompt: 'nsfw, worst quality, low quality, cartoon, anime, illustration, watermark',
  );

  static const _beretMixReal = ChatModelSettings(
    sizeType: 'SD3_832_1216',
    sampler: 'Euler a',
    scheduler: null,
    steps: 28,
    scale: 5,
    clipSkip: 2,
    qualityPrompt: 'masterpiece, best quality, amazing quality, very aesthetic, photorealistic',
    negativePrompt: 'nsfw, worst quality, low quality, bad anatomy, bad hands, watermark, cartoon, anime, illustration',
  );

  static const _sdxlSemiReal = ChatModelSettings(
    sizeType: 'SD3_832_1216',
    sampler: 'Euler a',
    scheduler: null,
    steps: 28,
    scale: 5,
    clipSkip: 2,
    qualityPrompt: 'masterpiece, best quality, amazing quality, very aesthetic, semi-realistic',
    negativePrompt: 'nsfw, worst quality, low quality, bad anatomy, bad hands, watermark',
  );

  static const _sd1Background = ChatModelSettings(
    sizeType: 'SD1_768_512',
    sampler: 'DPM++ 2M',
    scheduler: 'Karras',
    steps: 25,
    scale: 7,
    clipSkip: 1,
    qualityPrompt: 'masterpiece, best quality, scenery, no humans, detailed',
    negativePrompt: 'nsfw, person, worst quality, low quality, watermark, text',
  );

  static const _sd1Illustration = ChatModelSettings(
    sizeType: 'SD1_512_768',
    sampler: 'DPM++ 2M',
    scheduler: 'Karras',
    steps: 25,
    scale: 7,
    clipSkip: 2,
    qualityPrompt: 'masterpiece, best quality',
    negativePrompt: 'nsfw, worst quality, low quality, bad anatomy, bad hands, watermark',
  );

  static const illustrationModelNames = ['pieBlueberry_v2', 'visionaryIllustrious_v3', 'oneObsession_15Noobai'];

  static final _representatives = <(List<String>, ChatModelSettings Function(String name))>[
    (illustrationModelNames, (_) => _sdxlIllustrious),
    (['semiRealMM_v5', 'realcartoon3d_v14', 'hotarubreedTypeASemi_v10'], (_) => _sdxlSemiReal),
    (['beretMixReal_v120VAE', 'cyberRealisticXL_v10', 'fudukiMix_v20'], (name) => name.startsWith('beretMixReal_v120VAE') ? _beretMixReal : _sdxlReal),
    (['cheeseDaddysLandscapes_35FP16', 'ChineseLandscapeArt_v10'], (_) => _sd1Background),
  ];

  /// モデルに合うおすすめの設定（代表モデルならその設定、ほかは種類ごとのイラスト向けの設定）
  static ChatModelSettings settingsFor(ImageModel model) {
    for (final (names, settings) in _representatives) {
      if (names.any((n) => model.name.startsWith(n))) return settings(model.name);
    }
    return model.type == 'SDXL' ? _sdxlIllustrious : _sd1Illustration;
  }

  /// 対話で最初に使うモデル（今のモデルが選べるならそのまま、だめならイラストの代表モデル）
  static ImageModel? baseModel(List<ImageModel> models, String? currentModelId) {
    for (final m in models) {
      if (m.id == currentModelId && isSelectable(m)) return m;
    }
    for (final name in illustrationModelNames) {
      for (final m in models) {
        if (m.name.startsWith(name)) return m;
      }
    }
    for (final m in models) {
      if (m.type == 'SDXL' && isSelectable(m)) return m;
    }
    for (final m in models) {
      if (isSelectable(m)) return m;
    }
    return null;
  }

  /// 「今のモデルのまま」のときに使うモデル（設定で選んだモデルを尊重する。提供を終えた FLUX だけは代える）
  static ImageModel? keepModel(List<ImageModel> models, String? currentModelId) {
    for (final m in models) {
      if (m.id == currentModelId && m.type != 'FLUX') return m;
    }
    return baseModel(models, currentModelId);
  }

  static const _sizes = {
    'SD1': {'square': 'SD1_512_512', 'portrait': 'SD1_512_768', 'landscape': 'SD1_768_512'},
    'SDXL': {'square': 'SD3_1024_1024', 'portrait': 'SD3_832_1216', 'landscape': 'SD3_1216_832'},
  };

  /// 画像の縦横比（幅 / 高さ）に近い向き
  static String aspectOf(double ratio) {
    if (ratio < 0.85) return 'portrait';
    if (ratio > 1.18) return 'landscape';
    return 'square';
  }

  static bool _sizeFits(String sizeType, String modelType) => modelType == 'SD1' ? sizeType.startsWith('SD1_') : sizeType.startsWith('SD3_') || sizeType.startsWith('CUSTOM_');

  /// 生成サイズ。元画像を使うときは元画像の向きに合わせる（ずれると絵が伸びる）
  static String sizeType({required String aspect, required String modelType, required String currentSizeType, required String defaultSizeType, required double? sourceAspectRatio}) {
    final family = _sizes[modelType == 'SD1' ? 'SD1' : 'SDXL']!;
    if (sourceAspectRatio != null) return family[aspectOf(sourceAspectRatio)]!;
    if (aspect != 'keep' && family.containsKey(aspect)) return family[aspect]!;
    if (_sizeFits(currentSizeType, modelType)) return currentSizeType;
    return _sizeFits(defaultSizeType, modelType) ? defaultSizeType : family['portrait']!;
  }

  // Web の lib/user-models/lora-compat.ts と同じ
  static const _officialSdxlLoras = {'pictorchan_ilxl20', 'deltamon_beta'};
  static final _sdxlLoraName = RegExp(r'(^|[_\-\s])(sdxl|xl|ilxl|illustrious|noobai?|pony)', caseSensitive: false);

  static String loraFamily(String name) {
    final n = name.replaceAll(RegExp(r'\.safetensors$', caseSensitive: false), '');
    // 公式の Anima 用 LoRA（名前が _anima で終わる）は SD のモデルには掛けない
    if (RegExp(r'_anima$', caseSensitive: false).hasMatch(n)) return 'ANIMA';
    if (_officialSdxlLoras.contains(n) || _sdxlLoraName.hasMatch(n)) return 'SDXL';
    return 'SD1';
  }

  /// モデル側の LoRA の系統（null は LoRA を使えない）
  static String? checkpointLoraFamily(ImageModel model) {
    if (isDit(model.name)) return null;
    if (model.type == 'SD1') return 'SD1';
    if (model.type == 'SDXL') return 'SDXL';
    return null;
  }

  static List<String> _splitTags(String text) => text.split(RegExp(r'[,\n]')).map((t) => t.trim()).where((t) => t.isNotEmpty).toList();

  static String _normalizeTag(String tag) => tag.replaceAll(RegExp(r':[\d.]+\s*\)?'), '').replaceAll(RegExp(r'[()\[\]{}]'), '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

  static List<String> _missingTags(String current, String recommended) {
    final existing = _splitTags(current).map(_normalizeTag).toSet();
    return _splitTags(recommended).where((tag) => existing.add(_normalizeTag(tag))).toList();
  }

  /// 品質タグはプロンプトの先頭に足す（同じタグは足さない）
  static String addQualityPrompt(String current, String quality) {
    if (quality.isEmpty) return current;
    final missing = _missingTags(current, quality);
    if (missing.isEmpty) return current;
    final head = missing.join(', ');
    return current.trim().isEmpty ? head : '$head, ${current.trim()}';
  }

  /// ネガティブプロンプトは後ろに足す
  static String addNegativePrompt(String current, String negative) {
    if (negative.isEmpty) return current;
    final missing = _missingTags(current, negative);
    if (missing.isEmpty) return current;
    final tail = missing.join(', ');
    return current.trim().isEmpty ? tail : '${current.trim().replaceAll(RegExp(r',$'), '')}, $tail';
  }

  static String _join(List<String> parts) => parts.map((p) => p.trim().replaceAll(RegExp(r'^,|,$'), '').trim()).where((p) => p.isNotEmpty).join(', ');

  static const _lineartPrompt = 'lineart, monochrome, greyscale, white background';
  static const _lineartNegative = 'color, colorful, shading, gradient, grey background, photo, painting';

  /// 提案から設定に入れる内容を作る
  static Object build({
    required ChatProposal proposal,
    required List<ImageModel> models,
    required List<LoraModel> loras,
    required String? currentModelId,
    required String currentSizeType,
    required int maxLoras,
    required bool hasSourceImage,
    required double? sourceAspectRatio,
  }) {
    final base = keepModel(models, currentModelId);
    ImageModel? chosen = base;
    if (proposal.modelId != 'keep') {
      for (final m in models) {
        if (m.id == proposal.modelId && isSelectable(m)) chosen = m;
      }
    }
    if (chosen == null) return ChatPlanError.noModel;
    if (isImageMode(proposal.mode) && !hasSourceImage) return ChatPlanError.needsImage;
    final mode = proposal.mode;
    final isControlNetMode = mode == 'lineart_to_image' || mode == 'sketch_to_image' || mode == 'image_to_lineart';
    if (isControlNetMode && !isStableDiffusion(chosen)) return ChatPlanError.controlNetUnsupported;

    ChatReference reference = const ChatReference.none();
    if (mode == 'edit_image') {
      reference = ChatReference.i2i(proposal.strength.clamp(0.2, 0.85).toDouble());
    } else if (isControlNetMode) {
      // 線画は輪郭をそのまま写す canny、ラフは線を清書する scribble
      final module = mode == 'sketch_to_image' ? 'scribble_pidinet' : 'canny';
      final model = GenRules.controlNetModel(module, chosen.type);
      if (model.isEmpty) return ChatPlanError.controlNetUnsupported;
      reference = ChatReference.controlNet(module: module, model: model, weight: mode == 'sketch_to_image' ? 0.85 : (mode == 'image_to_lineart' ? 0.9 : 1));
    }

    final settings = settingsFor(chosen);
    // LoRA はモデルの系統と同じものだけ効く
    final family = checkpointLoraFamily(chosen);
    final known = {for (final l in loras) l.name: l};
    final picked = <({String name, double weight})>[];
    final dropped = <String>[];
    final limit = maxLoras.clamp(0, 3);
    for (final item in proposal.loras) {
      final lora = known[item.name];
      if (lora == null || family == null || loraFamily(lora.name) != family || picked.length >= limit || picked.any((p) => p.name == lora.name)) {
        dropped.add(item.name);
        continue;
      }
      picked.add((name: lora.name, weight: (item.weight.clamp(0.1, 1) * 100).round() / 100));
    }

    final triggerWords = picked.map((p) => known[p.name]?.triggerWord ?? '').where((w) => w.trim().isNotEmpty).toList();
    final subject = mode == 'image_to_lineart' ? addQualityPrompt(proposal.prompt, _lineartPrompt) : proposal.prompt;
    final prompt = addQualityPrompt(_join([subject, ...triggerWords]), settings.qualityPrompt);
    final negativeBase = addNegativePrompt(settings.negativePrompt, proposal.negativePrompt);
    final negative = mode == 'image_to_lineart' ? addNegativePrompt(negativeBase, _lineartNegative) : negativeBase;

    return ChatPlan(
      model: chosen,
      isModelChanged: chosen.id != currentModelId,
      settings: settings,
      sizeType: sizeType(
        aspect: proposal.aspect,
        modelType: chosen.type,
        currentSizeType: currentSizeType,
        defaultSizeType: settings.sizeType,
        sourceAspectRatio: mode == 'text' || mode == 'variation' ? null : sourceAspectRatio,
      ),
      prompt: prompt,
      negativePrompt: negative,
      loras: picked,
      droppedLoras: dropped,
      reference: reference,
      mode: mode,
    );
  }
}
