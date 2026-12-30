import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';
import 'package:flutter_test/flutter_test.dart';

ImageModel _model(String id, String name) => ImageModel(id: id, name: name, displayName: name, category: '', type: 'SDXL', style: '', thumbnailUrl: null, description: '', isNew: false, prompts: const []);

void main() {
  group('送ったらすぐ生成の分岐', () {
    bool decide({bool auto = true, int? prev = 1, int reply = 3, String? intent = 'propose', bool proposal = true}) =>
        ChatPlanner.shouldAutoGenerate(autoGenerate: auto, previousAssistantId: prev, replyId: reply, replyIntent: intent, hasProposal: proposal);

    test('オン: 新しい返事に提案があれば生成する（今までの動き）', () => expect(decide(), true));
    test('オフ: 提案があっても生成しない', () => expect(decide(auto: false), false));
    test('送る前と同じ返事・提案のない返事では生成しない', () {
      expect(decide(reply: 1), false);
      expect(decide(intent: 'ask'), false);
      expect(decide(proposal: false), false);
    });
    test('最初の返事（前の返事なし）でも生成できる', () => expect(decide(prev: null), true));
  });

  group('みんなのモデルを選んだまま提案を入れる', () {
    test('提案が今のモデルと同じでも、みんなのモデルを外して公式モデルで作る', () {
      expect(ChatPlanner.shouldResetModel(isModelChanged: false, hasUserCheckpoint: true), true);
      expect(ChatPlanner.shouldResetModel(isModelChanged: true, hasUserCheckpoint: false), true);
      expect(ChatPlanner.shouldResetModel(isModelChanged: false, hasUserCheckpoint: false), false);
    });

    test('applyChatPlanFields: モデルが変わらない提案でも userCheckpoint が外れる', () {
      final models = [_model('720', 'linenillustrious_v10.safetensors')];
      final catalog = GenCatalog(models: models, loras: const [], promptCategories: const [], negativePromptCategories: const []);
      final s = GenSettings()
        ..modelId = '720'
        ..modelType = 'SDXL'
        ..userCheckpoint = const UserCheckpointPick(id: 'x', name: 'x', modelType: 'SDXL');
      final plan = ChatPlanner.build(
        proposal: const ChatProposal(mode: 'text', title: 't', prompt: '1girl', negativePrompt: '', modelId: 'keep', loras: [], aspect: 'keep', strength: 0.5, changes: []),
        models: models,
        loras: const [],
        currentModelId: '720',
        currentSizeType: 'SD3_1024_1024',
        maxLoras: 3,
        hasSourceImage: false,
        sourceAspectRatio: null,
      ) as ChatPlan;
      expect(plan.isModelChanged, false);
      s.applyChatPlanFields(plan, null, catalog);
      expect(s.userCheckpoint, isNull);
      expect(s.modelId, '720');
    });
  });
}
