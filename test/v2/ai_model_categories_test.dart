import 'package:aipictors/v2/post/ai_model_categories.dart';
import 'package:aipictors/v2/post/post_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const models = [
    NamedOption('1', 'NovelAI'),
    NamedOption('104', 'Chat GPT'),
    NamedOption('102', 'Grok'),
    NamedOption('130', 'WAI-illustrious-SDXL v17.0'),
    NamedOption('119', 'Pony Diffusion V6 XL'),
    NamedOption('122', 'FLUX.2'),
    NamedOption('146', 'z-image turbo'),
    NamedOption('35', 'AnythingV5'),
    NamedOption('195', 'Kling AI'),
    NamedOption('132', 'Seedance 2.0'),
    NamedOption('137', 'MiniMax H3'),
  ];

  test('名前からまとまりを決める（Web の toAiModelCategory と同じ）', () {
    expect(toAiModelCategory('NovelAI'), AiModelCategory.service);
    expect(toAiModelCategory('GPT Image 2.5 Flare'), AiModelCategory.service);
    expect(toAiModelCategory('WAI-illustrious-SDXL v17.0'), AiModelCategory.sdxl);
    expect(toAiModelCategory('NoobAI-XL'), AiModelCategory.sdxl);
    expect(toAiModelCategory('Flatbread - IL v6.0'), AiModelCategory.sdxl);
    expect(toAiModelCategory('FLUX.2'), AiModelCategory.modern);
    expect(toAiModelCategory('Qwen-Image'), AiModelCategory.modern);
    expect(toAiModelCategory('AnythingV5'), AiModelCategory.other);
    expect(toAiModelCategory('Kling AI'), AiModelCategory.video);
    expect(toAiModelCategory('PixAI Tsubaki Video Flash'), AiModelCategory.video);
    expect(toAiModelCategory('Ｇｒｏｋ'), AiModelCategory.service);
  });

  test('動画の AI に似た文字が入っていても、画像のモデルは動画にしない', () {
    expect(toAiModelCategory('Homochi XL'), AiModelCategory.sdxl);
    expect(toAiModelMedia('P-H3-Image'), AiModelMedia.image);
    expect(toAiModelCategory('WaifuDiffusion'), AiModelCategory.other);
  });

  test('画像も動画もつくれるサービスはどちらの投稿にも出す', () {
    expect(toAiModelMedia('Grok'), isNull);
    expect(toAiModelMedia('Gemini'), isNull);
    expect(toAiModelMedia('GeminiNanoBanana'), AiModelMedia.image);
    expect(toAiModelMedia('その他'), isNull);
    expect(isAiModelForMedia(const NamedOption('102', 'Grok'), AiModelMedia.image), isTrue);
    expect(isAiModelForMedia(const NamedOption('102', 'Grok'), AiModelMedia.video), isTrue);
  });

  test('画像の投稿では動画の AI を出さない', () {
    final groups = groupAiModels(models, AiModelMedia.image, selectedId: null, isSearching: false);
    expect(groups.map((g) => g.category), [AiModelCategory.service, AiModelCategory.sdxl, AiModelCategory.modern, AiModelCategory.other]);
    final ids = groups.expand((g) => g.models).map((m) => m.id);
    expect(ids, isNot(contains('195')));
    expect(ids, contains('102'));
  });

  test('動画の投稿では動画の AI と、どちらもつくれるサービスだけを出す', () {
    final groups = groupAiModels(models, AiModelMedia.video, selectedId: null, isSearching: false);
    expect(groups.map((g) => g.category), [AiModelCategory.video, AiModelCategory.service]);
    expect(groups[1].models.map((m) => m.name), ['Grok']);
  });

  test('検索中と選ばれているモデルは、種類が合わなくても出す', () {
    final selected = groupAiModels(models, AiModelMedia.image, selectedId: '195', isSearching: false);
    expect(selected.last.category, AiModelCategory.video);
    expect(selected.last.models.map((m) => m.id), ['195']);
    final searching = groupAiModels(models, AiModelMedia.image, selectedId: null, isSearching: true);
    expect(searching.expand((g) => g.models).length, models.length);
  });

  test('畳んでいるまとまりの記録は、知らない名前を除いて読み、無い・壊れているときは未設定', () {
    expect(parseCollapsedAiModelCategories(null), isNull);
    expect(parseCollapsedAiModelCategories('{'), isNull);
    expect(parseCollapsedAiModelCategories('["video","x","sdxl"]'), [AiModelCategory.video, AiModelCategory.sdxl]);
  });

  test('はじめは選んでいるモデルのまとまりだけ開く', () {
    expect(effectiveCollapsedCategories(null, AiModelCategory.sdxl), [AiModelCategory.video, AiModelCategory.service, AiModelCategory.modern, AiModelCategory.other]);
    expect(effectiveCollapsedCategories([AiModelCategory.video], AiModelCategory.sdxl), [AiModelCategory.video]);
  });

  test('もう選ばせないモデルは、選ばれている間だけ一覧に残す', () {
    const all = [NamedOption('1', 'NovelAI'), NamedOption('9', 'CustomModel(その他)')];
    expect(selectableAiModels(all, null).map((m) => m.id), ['1']);
    expect(selectableAiModels(all, '9').map((m) => m.id), ['1', '9']);
  });

  group('前回のモデル', () {
    test('画像と動画で別の記録、種類が合わない・一覧にない・もう選ばせないものは入れない', () {
      expect(AiModelPrefs.lastModelKey(AiModelMedia.image), isNot(AiModelPrefs.lastModelKey(AiModelMedia.video)));
      expect(usableLastAiModel(models, '130', AiModelMedia.image)?.id, '130');
      // 以前は動画で選んだモデルが画像の記録に残っていた
      expect(usableLastAiModel(models, '195', AiModelMedia.image), isNull);
      expect(usableLastAiModel(models, '195', AiModelMedia.video)?.id, '195');
      expect(usableLastAiModel(models, '102', AiModelMedia.video)?.id, '102');
      expect(usableLastAiModel(models, '999', AiModelMedia.image), isNull);
      expect(usableLastAiModel(const [NamedOption('9', 'CustomModel(その他)')], '9', AiModelMedia.image), isNull);
    });

    test('端末に画像と動画を別々に覚える', () async {
      SharedPreferences.setMockInitialValues({});
      await AiModelPrefs.saveLastModelId(AiModelMedia.image, '130');
      await AiModelPrefs.saveLastModelId(AiModelMedia.video, '195');
      expect(await AiModelPrefs.loadLastModelId(AiModelMedia.image), '130');
      expect(await AiModelPrefs.loadLastModelId(AiModelMedia.video), '195');
      await AiModelPrefs.saveLastModelId(AiModelMedia.video, null);
      expect(await AiModelPrefs.loadLastModelId(AiModelMedia.video), isNull);
      expect(await AiModelPrefs.loadLastModelId(AiModelMedia.image), '130');
    });

    test('畳んだまとまりも画像と動画で別', () async {
      SharedPreferences.setMockInitialValues({});
      await AiModelPrefs.saveCollapsed(AiModelMedia.video, [AiModelCategory.other]);
      expect(await AiModelPrefs.loadCollapsed(AiModelMedia.video), [AiModelCategory.other]);
      expect(await AiModelPrefs.loadCollapsed(AiModelMedia.image), isNull);
    });
  });
}
