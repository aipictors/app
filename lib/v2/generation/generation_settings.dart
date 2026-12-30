import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:aipictors/v2/generation/generation_reference.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Web と同じ決まりごと（app/config.ts の generationFeature）
class GenRules {
  GenRules._();

  static const defaultModelId = '1';
  static const defaultPrompt = 'masterpiece, best quality, extremely detailed, anime, girl, skirt';
  static const minSteps = 4;
  static const maxSteps = 50;

  /// 今までの値段のままで使えるステップ数（サーバーの standardImageGenerationSteps と同じ）
  static const standardSteps = 30;

  /// Flux のステップ数の上限（サーバーの Flux の依頼は 30 まで）
  static const fluxMaxSteps = 30;
  static const minScale = 1.0;
  static const maxScale = 15.0;

  /// CFG の刻み（0.1）
  static const scaleStep = 0.1;

  /// 0.1 刻みにそろえて範囲に収める（7.30000000000001 のような誤差を残さない）
  static double normalizeScale(num value) => ((value / scaleStep).round() / 10).clamp(minScale, maxScale).toDouble();

  /// 画面に出す CFG（整数なら小数点なし）
  static String scaleLabel(double value) => value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(1);

  /// 保存データ・API の CFG（int でも double でも読む）
  static double? parseScale(Object? value) => value is num ? normalizeScale(value) : null;

  /// 送るステップ数（範囲外は上限に戻す。Flux は 30 まで）
  static int sendSteps(int steps, {required bool isFlux}) {
    final normal = (steps > maxSteps || steps < minSteps) ? maxSteps : steps;
    return isFlux ? math.min(fluxMaxSteps, normal) : normal;
  }

  /// ステップ数の倍率（サーバーの getGenerationStepsCoinMultiplier と同じ）。
  /// 30 までは 1 倍、超えた分は生成時間に合わせて増やす（40 段 = 4/3 倍、50 段 = 5/3 倍）。
  /// 生成サーバーが決まった段数で回すモデルは 1 倍、公式の MOSS Image は 40 段まで
  static double stepsCoinMultiplier({required String modelName, required int steps, bool isUserCheckpoint = false}) {
    var s = math.min(maxSteps, math.max(1, steps));
    if (!isUserCheckpoint) {
      final name = _coinModelBaseName(modelName);
      if (_fixedStepsModel.hasMatch(name)) return 1;
      if (RegExp(r'^moss[_-]image$', caseSensitive: false).hasMatch(name)) s = math.min(40, s);
    }
    return math.max(1, s / standardSteps);
  }

  static final _fixedStepsModel = RegExp(r'^(z[_-]?image[_-]?turbo|cyberrealistic[_-]zit.*|krea2.*|moss[_-]jibmix.*|anima[_-]turbo)$', caseSensitive: false);

  static String _coinModelBaseName(String modelName) {
    final last = modelName.trim().split('/').last;
    return last.replaceAll(RegExp(r'\s*\[[0-9a-f]{8,64}\]$', caseSensitive: false), '').replaceAll(RegExp(r'\.(safetensors|ckpt)$', caseSensitive: false), '');
  }

  /// 1 枚のコインにステップ数の倍率を掛ける（サーバーと同じく小さい桁で丸めてから切り上げ）
  static int applyStepsCoin(int coin, double multiplier) => (((coin * multiplier) * 1000).round() / 1000).ceil();
  static const maxPromptLength = 20000;

  static const defaultSampler = 'DPM++ 2M';

  // Web の lib/generation-sampler.ts と同じ
  static const samplers = ['DPM++ 2M', 'Euler a', 'DPM++ 2M SDE', 'ER SDE', 'Euler', 'DPM++ SDE', 'DPM++ 2S a', 'DDIM', 'Heun', 'LMS', 'DPM2', 'DPM2 a'];

  /// Schedule type（null は自動）
  static const schedulers = ['Karras', 'Exponential', 'SGM Uniform', 'Simple', 'Normal', 'Beta'];

  /// 昔の「DPM++ 2M Karras」を、サンプラーと Schedule type に分ける
  static (String, String?) splitSampler(String value) {
    var name = value.trim();
    String? scheduler;
    for (final suffix in schedulers) {
      if (name.toLowerCase().endsWith(' ${suffix.toLowerCase()}')) {
        name = name.substring(0, name.length - suffix.length - 1).trim();
        scheduler = suffix;
        break;
      }
    }
    for (final option in samplers) {
      if (option.toLowerCase() == name.toLowerCase()) return (option, scheduler);
    }
    return (defaultSampler, scheduler);
  }

  static const vaes = ['kl-f8-anime2', 'clearvae_v23', 'sdxl_vae', 'vae-ft-mse-840000-ema-pruned', 'None'];

  // 1 枚あたりのコイン（Web の generation-submit-view.tsx と同じ）
  static const standardCoin = 10;
  static const imageEditCoin = 50;
  static const geminiCoin = 50;
  static const gemini2Coin = 100;
  static const fluxSchnellCoin = 30;
  static const fluxProCoin = 50;

  // 幅・高さの指定（サーバーの lib/image-generation-size.ts と同じ）
  static const customSizeMin = 512;
  static const customSizeMax = 2500;
  static const customSizeStep = 8;

  /// サブスクでない人の上限（高解像度の拡大後を含む）
  static const freeMaxPixels = 2048 * 2048;

  /// 1 枚ずつになり、コインが増えていく面積の単位
  static const pixelsPerCoinUnit = 1600000;

  static const sizesByType = <String, List<String>>{
    'SD1': ['SD1_384_960', 'SD1_512_768', 'SD1_512_512', 'SD1_768_512', 'SD1_960_384'],
    'SD2': ['SD2_768_1200', 'SD2_768_768', 'SD2_1200_768'],
    'SDXL': [
      'SD3_640_1536',
      'CUSTOM_768_1344',
      'SD3_832_1216',
      'SD3_896_1152',
      'SD3_1024_1024',
      'SD3_1152_896',
      'SD3_1216_832',
      'CUSTOM_1344_768',
      'SD3_1536_640',
    ],
    'FLUX': ['SD4_896_1152', 'SD4_896_896', 'SD4_1152_896'],
    'SD5': ['SD3_832_1216', 'SD3_1024_1024', 'SD3_1216_832'],
    'GEMINI': ['SD3_832_1216', 'SD3_1024_1024', 'SD3_1216_832'],
  };

  static List<GenSize> sizes(String modelType) => (sizesByType[modelType] ?? sizesByType['SDXL']!).map(GenSize.parse).toList();

  /// 幅・高さを指定できるモデル（FLUX と Gemini は決まったサイズのみ）
  static bool canCustomSize(String modelType) => modelType == 'SD1' || modelType == 'SD2' || modelType == 'SDXL';

  static bool isCustomSize(String sizeType) => sizeType.startsWith('CUSTOM_');

  static String toCustomSize(int width, int height) => 'CUSTOM_${width}_$height';

  /// 8 の倍数にそろえて範囲に収める
  static int normalizeSide(num value) {
    final stepped = (value / customSizeStep).round() * customSizeStep;
    final top = (customSizeMax ~/ customSizeStep) * customSizeStep;
    return stepped.clamp(customSizeMin, top);
  }

  /// 依頼に載せるサイズ（幅・高さの指定か、サイズの種類か）
  static Map<String, dynamic> sizeInput(String sizeType) {
    if (!isCustomSize(sizeType)) return {'sizeType': sizeType};
    final size = GenSize.parse(sizeType);
    return {'width': size.width, 'height': size.height};
  }

  /// 大きいサイズの倍率（1.6 メガピクセルごとに 1 倍）。SD1 の 1.5 倍の補助は含めない
  static int sizeMultiplier(String sizeType) {
    final parts = sizeType.split('_');
    if (parts.length < 3) return 1;
    final w = int.tryParse(parts[1]);
    final h = int.tryParse(parts[2]);
    if (w == null || h == null) return 1;
    return math.max(1, (w * h / pixelsPerCoinUnit).ceil());
  }

  /// サブスクでない人の出力の上限を超えるか
  static bool isOverFreeLimit(String sizeType, {required bool highRes}) {
    if (!isCustomSize(sizeType) && !highRes) return false;
    final size = GenSize.parse(sizeType);
    final scale = highRes ? 2 : 1;
    return size.width * scale * size.height * scale > freeMaxPixels;
  }

  /// 作った依頼のサイズを設定の値に戻す（幅・高さの指定は sizeType と合わない）
  static String taskSizeType(String sizeType, int width, int height) {
    if (width <= 0 || height <= 0) return sizeType;
    final parts = sizeType.split('_');
    if (parts.length >= 3 && int.tryParse(parts[1]) == width && int.tryParse(parts[2]) == height) return sizeType;
    return toCustomSize(width, height);
  }

  /// 一番近い比率の選択肢
  static String nearestSize(String modelType, GenSize size) {
    final ratio = math.log(size.width / math.max(1, size.height));
    final options = sizes(modelType);
    var best = options.first;
    for (final o in options) {
      if ((math.log(o.width / o.height) - ratio).abs() < (math.log(best.width / best.height) - ratio).abs()) best = o;
    }
    return best.type;
  }

  static String defaultSize(String modelType) {
    if (modelType == 'SD1') return 'SD1_512_768';
    if (modelType == 'SD2') return 'SD2_768_768';
    if (modelType == 'FLUX') return 'SD4_896_896';
    return 'SD3_1024_1024';
  }

  /// モデルを変えたとき、今の向き（縦・横・正方形）に近いサイズへ寄せる
  static String convertSize(String sizeType, String modelType) {
    final options = sizes(modelType);
    if (options.any((s) => s.type == sizeType)) return sizeType;
    if (isCustomSize(sizeType) && canCustomSize(modelType)) return sizeType;
    return nearestSize(modelType, GenSize.parse(sizeType));
  }

  static String defaultVae(String modelType) => switch (modelType) {
    'SD1' => 'vae-ft-mse-840000-ema-pruned',
    'SD2' => 'kl-f8-anime2',
    'SDXL' || 'FLUX' => 'sdxl_vae',
    'GEMINI' || 'SD5' => '',
    _ => 'vae-ft-mse-840000-ema-pruned',
  };

  static const _defaultNegatives = {'', 'EasyNegative', 'Mayng', 'negativeXL_D'};

  /// ネガティブプロンプトが既定値のままなら、モデルの種類に合わせて差し替える
  static String negativeFor(String modelType, String current) {
    if (!_defaultNegatives.contains(current.trim())) return current;
    return switch (modelType) {
      'SD1' => 'EasyNegative',
      'SD2' => 'Mayng',
      'SDXL' || 'FLUX' => 'negativeXL_D',
      'GEMINI' || 'SD5' => '',
      _ => 'EasyNegative',
    };
  }

  /// Gemini に渡すサイズ（Web の convertToGeminiImageSize と同じ）
  static String geminiSize(String sizeType) => switch (sizeType) {
    'SD3_512_512' || 'SD5_512_512' => 'SQUARE_512',
    'SD3_768_768' || 'SD5_768_768' => 'SQUARE_768',
    'SD3_1024_1024' || 'SD5_1024_1024' => 'SQUARE_1024',
    'SD3_1216_832' || 'SD3_1280_720' => 'LANDSCAPE',
    'SD3_832_1216' || 'SD3_720_1280' || 'SD5_720_1280' => 'PORTRAIT',
    _ => 'SQUARE_1024',
  };

  /// ControlNet の種類（Web の generation-config-control-net-dialog-contents と同じ）
  static List<(String, String)> get controlNetModules => [
    ('openpose_full', tr('ポーズを元に生成', 'Pose')),
    ('canny', tr('線画を元に生成', 'Line art')),
    ('depth_midas', tr('奥行きを元に生成', 'Depth')),
    ('softedge_pidinet', tr('やわらかい輪郭を元に生成', 'Soft edges')),
    ('mlsd', tr('直線を元に生成', 'Straight lines')),
    ('scribble_pidinet', tr('らくがきを元に生成', 'Scribble')),
    ('seg_ofade20k', tr('領域分けを元に生成', 'Segmentation')),
    ('reference_only', tr('絵柄を参考に生成', 'Style reference')),
  ];

  static String controlNetModel(String module, String modelType) {
    if (modelType == 'SDXL') {
      return switch (module) {
        'openpose_full' || 'openpose' => 'diffusion_pytorch_model_twins [590eff90]',
        'canny' => 'diffusers_xl_canny_mid [112a778d]',
        'depth_midas' => 'diffusers_xl_depth_mid [39c49e13]',
        'softedge_pidinet' => 'sargezt_xl_softedge [b6f7415b]',
        'mlsd' => 'bdsqlsz_controlllite_xl_mlsd_V2 [9fb65e46]',
        'scribble_pidinet' => 'kohya_controllllite_xl_scribble_anime [d39b679a]',
        'seg_ofade20k' => 'bdsqlsz_controlllite_xl_segment_animeface_V2 [bb3b9e5e]',
        _ => '',
      };
    }
    return switch (module) {
      'dw_openpose_full' || 'openpose_full' || 'openpose' => 'control_openpose-fp16 [9ca67cc5]',
      'canny' => 'control_v11p_sd15_canny [d14c016b]',
      'depth_midas' => 'control_v11f1p_sd15_depth [cfd03158]',
      'mlsd' => 'control_v11p_sd15_mlsd [aca30ff0]',
      'scribble_pidinet' => 'control_v11p_sd15_scribble [d4ba51ff]',
      'seg_ofade20k' => 'control_v11p_sd15_seg [e1f51eb9]',
      _ => '',
    };
  }

  static const randomPrompts = [
    'masterpiece, best quality, extremely',
    'girl,school uniform,long hair,beauty,black hair,blunt bangs,woman,slimbody,hiah quality,streight hair, slender',
    'girl,school uniform,bob cut,black hair,blunt bangs,beauty,woman,slim body,slender,high quality',
    'the cut up figs, a cool boy, good-looking guy, handsome man, shorthair, long sleeve, silver hair, white hair, red eyes, ikemen',
    'Gaogaigar,giant robot,giant mecha,golden body,golden lion,golden wings,golden drill,green crystal,giant golden hammer,masterpiece, best quality, extremely detailed, anime,orange eyes,golden tornado,golden storm',
  ];
}

/// 選んだ LoRA
class LoraPick {
  LoraPick({required this.name, required this.weight, this.label, this.thumbnailUrl, this.family});

  /// <lora:NAME:w> の NAME（みんなのモデルは user_xxx）
  final String name;
  double weight;
  final String? label;
  final String? thumbnailUrl;

  /// みんなのモデルの LoRA の系統（SD1 / SDXL / ZIMAGE / ANIMA。分からなければ null。公式は名前から決めるので持たない）
  final String? family;

  bool get isUserModel => name.startsWith('user_');

  Map<String, dynamic> toJson() => {'name': name, 'weight': weight, 'label': label, 'thumb': thumbnailUrl, if (family != null) 'family': family};

  static LoraPick? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name']?.toString() ?? '';
    if (name.isEmpty) return null;
    final w = j['weight'];
    return LoraPick(name: name, weight: w is num ? w.toDouble() : 1, label: j['label']?.toString(), thumbnailUrl: j['thumb']?.toString(), family: j['family']?.toString());
  }
}

/// 選んだみんなのモデル（チェックポイント）
class UserCheckpointPick {
  const UserCheckpointPick({required this.id, required this.name, required this.modelType, this.thumbnailUrl});

  final String id;
  final String name;
  final String modelType;
  final String? thumbnailUrl;

  String get checkpointName => 'user/$id.safetensors';

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': modelType, 'thumb': thumbnailUrl};

  static UserCheckpointPick? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return UserCheckpointPick(
      id: id,
      name: j['name']?.toString() ?? tr('みんなのモデル', 'Community model'),
      modelType: j['type']?.toString() ?? 'SDXL',
      thumbnailUrl: j['thumb']?.toString(),
    );
  }
}

/// 生成の設定（端末に保存して次回も使う）
class GenSettings extends ChangeNotifier {
  static const _storageKey = 'v2.generation.settings';

  String modelId = GenRules.defaultModelId;
  String modelType = 'SD1';
  UserCheckpointPick? userCheckpoint;
  String prompt = GenRules.defaultPrompt;
  String negativePrompt = 'EasyNegative';
  String sizeType = 'SD1_512_768';
  int steps = 20;
  double scale = 7;
  String sampler = GenRules.defaultSampler;

  /// Schedule type（null は自動）
  String? scheduler;
  int seed = -1;
  int clipSkip = 2;
  String vae = 'vae-ft-mse-840000-ema-pruned';
  bool highRes = false;

  /// 日本語で書いたプロンプトを英語にして生成する（Web の「日本語で入力」）
  bool japanesePrompt = false;

  /// 1 回で作る枚数（null はまとめて＝上限）
  int? imagesPerRequest;

  /// Seed を決めているときの枚数（別に覚える。既定は 1 枚）
  int fixedSeedImages = 1;

  /// 続けて依頼する回数（スタンダード以上。上限を超えた分は予約生成になる）
  int generationCount = 1;

  // 画像から生成（端末には保存しない）
  Uint8List? i2iImage;
  double i2iStrength = 0.5;

  // ControlNet（端末には保存しない）
  Uint8List? controlNetImage;
  String? controlNetModule;
  String? controlNetModel;
  double controlNetWeight = 1;
  List<LoraPick> loras = [];

  /// 前回の生成条件（Seed 固定で同じ条件の連続生成を防ぐ）
  String? lastRequestKey;

  Timer? _saveTimer;

  /// 実際にモデル種別として使う値（みんなのモデルを選んでいればその系統）
  String get effectiveType => userCheckpoint?.modelType ?? modelType;

  bool get isGemini => effectiveType == 'GEMINI' || effectiveType == 'SD5';

  bool get isFlux => effectiveType == 'FLUX';

  bool get hasControlNet => controlNetImage != null;

  /// 生成の種類（無料プランは Gemini だけ画像から生成できる）
  String generationType({required bool isPaid}) => i2iImage != null && (isPaid || effectiveType == 'GEMINI') ? 'IMAGE_TO_IMAGE' : 'TEXT_TO_IMAGE';

  void update(void Function(GenSettings s) change) {
    change(this);
    notifyListeners();
    _scheduleSave();
  }

  void selectModel(ImageModel model) {
    update((s) {
      s.userCheckpoint = null;
      s._applyModelType(model.id, model.type);
    });
  }

  void selectUserCheckpoint(UserModel model, GenCatalog catalog) {
    update((s) {
      // サイズ・コイン計算のため、同じ系統の公式モデルを裏で選んでおく（Web と同じ）
      final current = catalog.model(s.modelId);
      final anchor = (current != null && current.type == model.modelType)
          ? current
          : catalog.models.firstWhere((m) => m.type == model.modelType, orElse: () => current ?? catalog.models.first);
      s._applyModelType(anchor.id, anchor.type);
      s.userCheckpoint = UserCheckpointPick(id: model.id, name: model.name, modelType: model.modelType, thumbnailUrl: model.thumbnailUrl);
    });
  }

  void _applyModelType(String id, String type) {
    final typeChanged = type != modelType;
    modelId = id;
    modelType = type;
    sizeType = GenRules.convertSize(sizeType, type);
    if (typeChanged) vae = GenRules.defaultVae(type);
    negativePrompt = GenRules.negativeFor(type, negativePrompt);
    if (type == 'GEMINI' || type == 'SD5' || type == 'FLUX') {
      highRes = false;
      loras = [];
      controlNetImage = null;
      controlNetModule = null;
      controlNetModel = null;
    }
    if (type == 'FLUX') i2iImage = null;
  }

  /// 履歴の設定をそのまま使う（「この設定で再生成」）
  void applyResult(GenResult r, GenCatalog catalog) {
    update((s) {
      final official = catalog.model(r.modelId) ?? catalog.modelByName(r.modelName);
      final userMatch = RegExp(r'^user/([A-Za-z0-9_-]+)\.safetensors$').firstMatch(r.modelName);
      if (official != null) {
        s.userCheckpoint = null;
        s._applyModelType(official.id, official.type);
      } else if (userMatch != null) {
        s.userCheckpoint = UserCheckpointPick(id: userMatch.group(1)!, name: tr('みんなのモデル', 'Community model'), modelType: r.modelType == 'SD1' ? 'SD1' : 'SDXL');
      }
      final parsed = extractLoras(r.prompt);
      s.prompt = parsed.$1;
      s.loras = parsed.$2.map((l) {
        final known = catalog.lora(l.name);
        return LoraPick(name: l.name, weight: l.weight, label: known?.name, thumbnailUrl: known?.thumbnailUrl);
      }).toList();
      s.negativePrompt = r.negativePrompt;
      s.sizeType = GenRules.convertSize(GenRules.taskSizeType(r.sizeType, r.width, r.height), s.effectiveType);
      s.steps = r.steps.clamp(GenRules.minSteps, GenRules.maxSteps);
      s.scale = GenRules.normalizeScale(r.scale);
      final sampler = GenRules.splitSampler(r.sampler);
      s.sampler = sampler.$1;
      s.scheduler = r.scheduler ?? sampler.$2;
      s.seed = r.seed;
      s.clipSkip = r.clipSkip.clamp(1, 12);
      if (r.vae != null && GenRules.vaes.contains(r.vae)) s.vae = r.vae!;
      s.highRes = r.isHighRes;
    });
  }

  /// 作品をもとに生成（Web の GenerationConfigRestoration の ?work=）。選んだ項目だけ入れる
  void applyReference(ReferencePatch p) {
    update((s) {
      final model = p.model;
      if (model != null) {
        s.userCheckpoint = null;
        s._applyModelType(model.id, model.type);
      }
      if (p.prompt != null) s.prompt = p.prompt!;
      if (p.loras != null) s.loras = p.loras!;
      if (p.negativePrompt != null) s.negativePrompt = p.negativePrompt!;
      if (p.size != null) s.sizeType = GenRules.nearestSize(s.effectiveType, p.size!);
      if (p.steps != null) s.steps = p.steps!;
      if (p.scale != null) s.scale = p.scale!;
      if (p.sampler != null) {
        s.sampler = p.sampler!;
        s.scheduler = p.scheduler;
      }
      if (p.clipSkip != null) s.clipSkip = p.clipSkip!;
      if (p.vae != null) s.vae = p.vae!;
      if (p.seed != null) s.seed = p.seed!;
    });
  }

  /// 対話の提案を設定に入れる（Web の useApplyChatPlan と同じ）。
  /// [sourceImage] は元の画像（画像から生成・ControlNet のとき）。生成は今までの生成ボタンと同じ処理で確かめて送る
  void applyChatPlan(ChatPlan plan, Uint8List? sourceImage, GenCatalog catalog) => update((s) => s.applyChatPlanFields(plan, sourceImage, catalog));

  /// [applyChatPlan] の中身（保存・通知はしない。コインの見込みを出すときにも使う）
  void applyChatPlanFields(ChatPlan plan, Uint8List? sourceImage, GenCatalog catalog) {
    if (ChatPlanner.shouldResetModel(isModelChanged: plan.isModelChanged, hasUserCheckpoint: userCheckpoint != null)) {
      // みんなのモデル（チェックポイント）を選んでいたら外す（提案のカードに出した公式モデルで作る）
      userCheckpoint = null;
      _applyModelType(plan.model.id, plan.model.type);
      vae = GenRules.defaultVae(plan.model.type);
      sampler = plan.settings.sampler;
      scheduler = plan.settings.scheduler;
      steps = plan.settings.steps;
      scale = GenRules.normalizeScale(plan.settings.scale);
      clipSkip = plan.settings.clipSkip;
    }
    sizeType = plan.sizeType;
    prompt = plan.prompt;
    negativePrompt = plan.negativePrompt;
    loras = plan.loras.map((l) {
      final known = catalog.lora(l.name);
      return LoraPick(name: l.name, weight: l.weight, label: known?.name, thumbnailUrl: known?.thumbnailUrl);
    }).toList();
    // 英語のタグで作るので「日本語で入力」は使わない。同じ内容でもう一度作れるように Seed は毎回ランダム
    japanesePrompt = false;
    seed = -1;
    final ref = plan.reference;
    if (ref.kind == 'i2i' && sourceImage != null) {
      controlNetImage = null;
      controlNetModule = null;
      controlNetModel = null;
      i2iImage = sourceImage;
      i2iStrength = ref.strength;
      return;
    }
    i2iImage = null;
    if (ref.kind == 'controlnet' && sourceImage != null) {
      // ControlNet は 1 回ずつ（生成画面と同じ決まり）
      generationCount = 1;
      highRes = false;
      controlNetImage = sourceImage;
      controlNetModule = ref.module;
      controlNetModel = ref.model;
      controlNetWeight = ref.weight;
      return;
    }
    controlNetImage = null;
    controlNetModule = null;
    controlNetModel = null;
  }

  /// 今の設定の写し（保存しない。対話の提案のコインの見込みに使う）
  GenSettings copy() {
    final c = GenSettings().._load(toJson());
    c.generationCount = generationCount;
    c.i2iImage = i2iImage;
    c.controlNetImage = controlNetImage;
    c.controlNetModule = controlNetModule;
    c.controlNetModel = controlNetModel;
    return c;
  }

  /// プロンプトから <lora:name:w> を取り出す
  static (String, List<LoraPick>) extractLoras(String text) {
    final picks = <LoraPick>[];
    final re = RegExp(r'<lora:([^:>]+)(?::([-\d.]+))?>\s*,?\s*');
    final rest = text.replaceAllMapped(re, (m) {
      picks.add(LoraPick(name: m.group(1)!.trim(), weight: double.tryParse(m.group(2) ?? '') ?? 1));
      return '';
    }).trim();
    return (rest.replaceAll(RegExp(r'^,\s*|,\s*$'), ''), picks);
  }

  /// 送る直前のプロンプト（LoRA を Web と同じ書き方で足す）
  String composePrompt(String base) {
    if (loras.isEmpty) return base;
    final tags = loras.map((l) => '<lora:${l.name}:${_fmt(l.weight)}>').join(' ');
    return base.isEmpty ? tags : '$tags, $base';
  }

  static String _fmt(double w) {
    final r = (w * 10).round() / 10;
    return r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
  }

  // ---------------------------------------------------------------------------
  // コイン・枚数
  // ---------------------------------------------------------------------------

  /// 1 回で作れる枚数の上限（サーバーと同じ決まり。実際の枚数はサーバーが上限に収める）
  int maxImagesPerRequest(ImageModel? model, {required bool isPaid}) {
    final key = (userCheckpoint?.checkpointName ?? model?.name ?? '').toLowerCase();
    if (key.startsWith('flux') || key.contains('gemini') || isGemini || isFlux) return 1;
    if (generationType(isPaid: isPaid) != 'TEXT_TO_IMAGE') return 1;
    if (highRes || hasControlNet) return 1;
    if (GenRules.sizeMultiplier(sizeType) > 1) return 1;
    return isPaid ? 4 : 2;
  }

  int imagesFor(ImageModel? model, {required bool isPaid}) {
    final max = maxImagesPerRequest(model, isPaid: isPaid);
    final selected = seed != -1 ? fixedSeedImages : imagesPerRequest;
    if (selected == null) return max;
    return selected.clamp(1, max);
  }

  /// 1 枚あたりのコイン（Web の calcGenerationModelCoinCost と同じ）
  int coinPerImage(ImageModel? model, {required bool isPaid}) {
    final key = (model?.name ?? modelId).toLowerCase();
    if (userCheckpoint == null) {
      if (key == 'flux.1 pro') return GenRules.fluxProCoin;
      if (key == 'flux.1 schnell') return GenRules.fluxSchnellCoin;
      if (isGemini || key.contains('gemini')) {
        final is31 = key.contains('gemini-3.1') || key.contains('gemininanobanana2');
        return is31 ? GenRules.gemini2Coin : GenRules.geminiCoin;
      }
    }
    final multiplier = GenRules.sizeMultiplier(sizeType);
    final stepsMultiplier = GenRules.stepsCoinMultiplier(modelName: userCheckpoint?.checkpointName ?? key, steps: steps, isUserCheckpoint: userCheckpoint != null);
    if (generationType(isPaid: isPaid) == 'IMAGE_TO_IMAGE') return GenRules.applyStepsCoin(GenRules.imageEditCoin * multiplier, stepsMultiplier);
    return GenRules.applyStepsCoin(GenRules.standardCoin * (highRes ? 2 : 1) * multiplier, stepsMultiplier);
  }

  int requestCost(ImageModel? model, {required bool isPaid}) => coinPerImage(model, isPaid: isPaid) * imagesFor(model, isPaid: isPaid) * math.max(1, generationCount);

  // ---------------------------------------------------------------------------
  // 保存
  // ---------------------------------------------------------------------------

  Map<String, dynamic> toJson() => {
    'modelId': modelId,
    'modelType': modelType,
    'userCheckpoint': userCheckpoint?.toJson(),
    'prompt': prompt,
    'negativePrompt': negativePrompt,
    'sizeType': sizeType,
    'steps': steps,
    'scale': scale,
    'sampler': sampler,
    'scheduler': scheduler,
    'seed': seed,
    'clipSkip': clipSkip,
    'vae': vae,
    'highRes': highRes,
    'japanesePrompt': japanesePrompt,
    'imagesPerRequest': imagesPerRequest,
    'fixedSeedImages': fixedSeedImages,
    'i2iStrength': i2iStrength,
    'loras': loras.map((l) => l.toJson()).toList(),
  };

  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null) return;
      final j = jsonDecode(raw);
      if (j is! Map<String, dynamic>) return;
      _load(j);
      notifyListeners();
    } catch (_) {
      // 壊れた保存データは無視して既定値で始める
    }
  }

  /// toJson() で取っておいた設定に戻す（参照生成の「元に戻す」）
  void loadJson(Map<String, dynamic> j) {
    try {
      update((s) => s._load(j));
    } catch (_) {}
  }

  void _load(Map<String, dynamic> j) {
    modelId = j['modelId']?.toString() ?? modelId;
    modelType = j['modelType']?.toString() ?? modelType;
    userCheckpoint = UserCheckpointPick.fromJson(j['userCheckpoint']);
    prompt = j['prompt']?.toString() ?? prompt;
    negativePrompt = j['negativePrompt']?.toString() ?? negativePrompt;
    sizeType = j['sizeType']?.toString() ?? sizeType;
    steps = (j['steps'] is int ? j['steps'] as int : steps).clamp(GenRules.minSteps, GenRules.maxSteps);
    // 昔の保存は整数。小数でも壊れないように num で読む
    scale = GenRules.parseScale(j['scale']) ?? scale;
    final savedSampler = GenRules.splitSampler(j['sampler']?.toString() ?? sampler);
    sampler = savedSampler.$1;
    final savedScheduler = j['scheduler']?.toString();
    scheduler = GenRules.schedulers.contains(savedScheduler) ? savedScheduler : savedSampler.$2;
    seed = j['seed'] is int ? j['seed'] as int : seed;
    clipSkip = (j['clipSkip'] is int ? j['clipSkip'] as int : clipSkip).clamp(1, 12);
    vae = j['vae']?.toString() ?? vae;
    highRes = j['highRes'] == true;
    japanesePrompt = j['japanesePrompt'] == true;
    imagesPerRequest = j['imagesPerRequest'] is int ? j['imagesPerRequest'] as int : null;
    fixedSeedImages = j['fixedSeedImages'] is int ? j['fixedSeedImages'] as int : 1;
    if (j['i2iStrength'] is num) i2iStrength = (j['i2iStrength'] as num).toDouble().clamp(0.1, 1);
    loras = (j['loras'] is List ? j['loras'] as List : const []).map(LoraPick.fromJson).whereType<LoraPick>().toList();
  }

  /// 存在しないモデルを指していたら既定に戻す
  void validate(GenCatalog catalog) {
    final model = catalog.model(modelId);
    if (model == null) {
      final fallback = catalog.model(GenRules.defaultModelId) ?? (catalog.models.isEmpty ? null : catalog.models.first);
      if (fallback != null) {
        _applyModelType(fallback.id, fallback.type);
      }
    } else if (model.type != modelType) {
      _applyModelType(model.id, model.type);
    }
    sizeType = GenRules.convertSize(sizeType, effectiveType);
    if (!GenRules.samplers.contains(sampler)) sampler = GenRules.defaultSampler;
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), save);
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(toJson()));
    } catch (_) {}
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
