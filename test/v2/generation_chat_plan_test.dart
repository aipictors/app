import 'dart:typed_data';

import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';
import 'package:flutter_test/flutter_test.dart';

// Web の chat-generation-plan.test.ts と同じ例
ImageModel _model(String id, String name, String displayName, String type) => ImageModel(id: id, name: name, displayName: displayName, category: '', type: type, style: '', thumbnailUrl: null, description: '', isNew: false, prompts: const []);

final _models = [
  _model('788', 'pieBlueberry_v2.safetensors [0c251b4dca]', 'Pie Blueberry v2', 'SDXL'),
  _model('720', 'linenillustrious_v10.safetensors [819e09b7d8]', 'linenillustrious', 'SDXL'),
  _model('1', 'ProfiteroleMix.safetensors [e56958149c]', 'ProfiteroleMix', 'SD1'),
  _model('728', 'GeminiNanoBanana', 'GeminiNanoBanana', 'GEMINI'),
  _model('733', 'moss_image.safetensors', 'MOSS Image', 'SDXL'),
  _model('791', 'unholyDesireMix_v9.safetensors [799831ee75]', 'Unholy Desire Mix v9 (R18)', 'SDXL'),
  _model('706', 'flux.1 schnell', 'flux.1 schnell', 'FLUX'),
];

LoraModel _lora(String name, String? trigger) => LoraModel(id: name, name: name, description: '', genre: '', thumbnailUrl: null, triggerWord: trigger);

final _loras = [_lora('flat1', null), _lora('boldline', 'bold lines'), _lora('pictorchan_ilxl20', 'pictorchan'), _lora('deltamon_beta', null)];

ChatProposal _proposal({String mode = 'text', String modelId = 'keep', String aspect = 'keep', double strength = 0.5, List<({String name, double weight})> loras = const []}) => ChatProposal(
  mode: mode,
  title: '白髪の女の子',
  prompt: '1girl, white hair, red eyes, night city',
  negativePrompt: '',
  modelId: modelId,
  loras: loras,
  aspect: aspect,
  strength: strength,
  changes: const [],
);

Object _build(ChatProposal proposal, {String currentModelId = '720', int maxLoras = 3, bool hasSourceImage = false, double? sourceAspectRatio}) => ChatPlanner.build(
  proposal: proposal,
  models: _models,
  loras: _loras,
  currentModelId: currentModelId,
  currentSizeType: 'SD3_1024_1024',
  maxLoras: maxLoras,
  hasSourceImage: hasSourceImage,
  sourceAspectRatio: sourceAspectRatio,
);

ChatPlan _plan(ChatProposal proposal, {String currentModelId = '720', int maxLoras = 3, bool hasSourceImage = false, double? sourceAspectRatio}) =>
    _build(proposal, currentModelId: currentModelId, maxLoras: maxLoras, hasSourceImage: hasSourceImage, sourceAspectRatio: sourceAspectRatio) as ChatPlan;

void main() {
  group('対話で選べるモデル', () {
    test('SD1.5・SDXL のふつうのモデルだけ（Gemini・DiT・R18・FLUX は外す）', () {
      expect(_models.where(ChatPlanner.isSelectable).map((m) => m.id), ['788', '720', '1']);
    });

    test('今のモデルのまま: 設定で選んだモデルを使う。FLUX だけはイラストの代表モデルに代える', () {
      expect(ChatPlanner.keepModel(_models, '728')?.id, '728');
      expect(ChatPlanner.keepModel(_models, '706')?.id, '788');
      expect(ChatPlanner.keepModel(_models, 'nope')?.id, '788');
    });
  });

  group('提案を設定にする', () {
    test('今のモデルのまま・品質タグを先頭に・サイズはそのまま', () {
      final plan = _plan(_proposal());
      expect(plan.model.id, '720');
      expect(plan.isModelChanged, false);
      expect(plan.sizeType, 'SD3_1024_1024');
      expect(plan.prompt.startsWith('masterpiece, best quality'), true);
      expect(plan.prompt, contains('1girl, white hair, red eyes, night city'));
      expect(plan.negativePrompt, contains('worst quality'));
      expect(plan.reference.kind, 'none');
    });

    test('モデルを変えるときはそのモデルのおすすめの設定。知らない・選べないモデルは使わない', () {
      var plan = _plan(_proposal(modelId: '1', aspect: 'portrait'));
      expect(plan.model.id, '1');
      expect(plan.isModelChanged, true);
      expect(plan.sizeType, 'SD1_512_768');
      expect(plan.settings.steps, 25);
      plan = _plan(_proposal(modelId: '728'));
      expect(plan.model.id, '720');
    });

    test('LoRA はモデルの系統に合うものだけ・上限まで。トリガーワードを足す', () {
      final plan = _plan(
        _proposal(loras: [(name: 'flat1', weight: 0.6), (name: 'pictorchan_ilxl20', weight: 3), (name: 'deltamon_beta', weight: 0.5), (name: 'unknown', weight: 0.5)]),
        maxLoras: 1,
      );
      expect(plan.loras.map((l) => (l.name, l.weight)), [('pictorchan_ilxl20', 1.0)]);
      expect(plan.droppedLoras, ['flat1', 'deltamon_beta', 'unknown']);
      expect(plan.prompt, contains('pictorchan'));
      expect(plan.promptText.endsWith('<lora:pictorchan_ilxl20:1>'), true);
    });

    test('Gemini のモデルでは LoRA を使わない', () {
      final plan = _plan(_proposal(loras: [(name: 'deltamon_beta', weight: 0.5)]), currentModelId: '728');
      expect(plan.loras, isEmpty);
    });

    test('線画から: ControlNet（canny）、サイズは元画像の向きに合わせる', () {
      final plan = _plan(_proposal(mode: 'lineart_to_image'), hasSourceImage: true, sourceAspectRatio: 1216 / 832);
      expect(plan.reference.kind, 'controlnet');
      expect(plan.reference.module, 'canny');
      expect(plan.reference.model, 'diffusers_xl_canny_mid [112a778d]');
      expect(plan.reference.weight, 1);
      expect(plan.sizeType, 'SD3_1216_832');
    });

    test('ラフから: scribble。絵から線画: 線画のタグと色を消すネガティブ', () {
      var plan = _plan(_proposal(mode: 'sketch_to_image'), hasSourceImage: true);
      expect(plan.reference.module, 'scribble_pidinet');
      plan = _plan(_proposal(mode: 'image_to_lineart'), hasSourceImage: true);
      expect(plan.prompt, contains('lineart, monochrome'));
      expect(plan.negativePrompt, contains('colorful'));
    });

    test('元の絵を元に: img2img（変える強さは 0.2〜0.85）', () {
      final plan = _plan(_proposal(mode: 'edit_image', strength: 0.99), hasSourceImage: true);
      expect(plan.reference.kind, 'i2i');
      expect(plan.reference.strength, 0.85);
    });

    test('画像が要るモードで画像が無ければ作らない。Gemini では線画から作れない', () {
      expect(_build(_proposal(mode: 'lineart_to_image')), ChatPlanError.needsImage);
      expect(_build(_proposal(mode: 'lineart_to_image'), currentModelId: '728', hasSourceImage: true), ChatPlanError.controlNetUnsupported);
    });

    test('向き', () {
      expect(ChatPlanner.aspectOf(0.6), 'portrait');
      expect(ChatPlanner.aspectOf(1), 'square');
      expect(ChatPlanner.aspectOf(1.5), 'landscape');
    });
  });

  group('設定に入れる', () {
    final catalog = GenCatalog(models: _models, loras: _loras, promptCategories: const [], negativePromptCategories: const []);

    test('モデルを変える提案: みんなのモデルを外し、おすすめの設定・LoRA・Seed ランダムにする', () {
      final s = GenSettings()
        ..modelId = '720'
        ..modelType = 'SDXL'
        ..seed = 123
        ..japanesePrompt = true
        ..userCheckpoint = const UserCheckpointPick(id: 'x', name: 'x', modelType: 'SDXL');
      final plan = _plan(_proposal(modelId: '788', loras: [(name: 'pictorchan_ilxl20', weight: 0.8)]));
      s.applyChatPlanFields(plan, null, catalog);
      expect(s.userCheckpoint, isNull);
      expect(s.modelId, '788');
      expect(s.sampler, 'Euler a');
      expect(s.steps, 28);
      expect(s.scale, 5);
      expect(s.seed, -1);
      expect(s.japanesePrompt, false);
      expect(s.loras.map((l) => l.name), ['pictorchan_ilxl20']);
      expect(s.composePrompt(s.prompt), startsWith('<lora:pictorchan_ilxl20:0.8>, masterpiece'));
      expect(s.i2iImage, isNull);
      expect(s.controlNetImage, isNull);
    });

    test('線画から: ControlNet の画像・種類を入れて 1 回ずつ。次の文章からの提案で外す', () {
      final s = GenSettings()
        ..modelId = '720'
        ..modelType = 'SDXL'
        ..generationCount = 3;
      final image = Uint8List.fromList([1, 2, 3]);
      s.applyChatPlanFields(_plan(_proposal(mode: 'lineart_to_image'), hasSourceImage: true), image, catalog);
      expect(s.controlNetImage, image);
      expect(s.controlNetModule, 'canny');
      expect(s.generationCount, 1);
      s.applyChatPlanFields(_plan(_proposal()), null, catalog);
      expect(s.controlNetImage, isNull);
      expect(s.controlNetModule, isNull);
    });

    test('コインの見込み用の写しは元の設定を変えない', () {
      final s = GenSettings()
        ..modelId = '720'
        ..modelType = 'SDXL'
        ..sizeType = 'SD3_1024_1024';
      final copy = s.copy()..applyChatPlanFields(_plan(_proposal(modelId: '1')), null, catalog);
      expect(copy.modelId, '1');
      expect(s.modelId, '720');
      expect(s.sizeType, 'SD3_1024_1024');
    });
  });
}
