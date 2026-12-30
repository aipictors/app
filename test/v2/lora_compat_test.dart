import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';
import 'package:aipictors/v2/generation/lora_compat.dart';
import 'package:flutter_test/flutter_test.dart';

// Web の lora-compat.test.ts と同じ例
ImageModel _model(String name, String type) => ImageModel(id: name, name: name, displayName: name, category: '', type: type, style: '', thumbnailUrl: null, description: '', isNew: false, prompts: const []);

String ja(String a, String b) => a;

void main() {
  group('公式 LoRA の系統', () {
    test('名前が _anima で終わるものは Anima、animagine などは SDXL のまま', () {
      expect(LoraCompat.officialLoraFamily('turbo_anima'), 'ANIMA');
      expect(LoraCompat.officialLoraFamily('anime_in_real_anima.safetensors'), 'ANIMA');
      expect(LoraCompat.officialLoraFamily('Turbo_Anima'), 'ANIMA');
      expect(LoraCompat.officialLoraFamily('animagine_xl'), 'SDXL');
      expect(LoraCompat.officialLoraFamily('anima_style'), 'SD1');
    });

    test('従来の分け方はそのまま', () {
      expect(LoraCompat.officialLoraFamily('flat1'), 'SD1');
      expect(LoraCompat.officialLoraFamily('pictorchan_sd15'), 'SD1');
      expect(LoraCompat.officialLoraFamily('pictorchan_ilxl20'), 'SDXL');
      expect(LoraCompat.officialLoraFamily('deltamon_beta'), 'SDXL');
    });

    test('チャットの提案でも Anima 用 LoRA は SD のモデルに掛けない', () {
      expect(ChatPlanner.loraFamily('turbo_anima'), 'ANIMA');
      expect(ChatPlanner.loraFamily('pictorchan_ilxl20'), 'SDXL');
    });
  });

  group('みんなのモデルの LoRA の系統', () {
    test('ベースモデルで決まり、その他は分からない', () {
      expect(LoraCompat.userLoraFamily('SD1.5'), 'SD1');
      for (final b in ['SDXL', 'PONY', 'ILLUSTRIOUS', 'NOOBAI']) {
        expect(LoraCompat.userLoraFamily(b), 'SDXL');
      }
      expect(LoraCompat.userLoraFamily('ANIMA'), 'ANIMA');
      expect(LoraCompat.userLoraFamily('ZIMAGE'), 'ZIMAGE');
      expect(LoraCompat.userLoraFamily('OTHER'), isNull);
      expect(LoraCompat.userLoraFamily('MOSS'), isNull);
    });
  });

  group('モデルの系統', () {
    test('Anima・Anima Turbo は Anima、Z-Image Turbo は Z-Image、MOSS は LoRA 非対応', () {
      expect(LoraCompat.officialCheckpointFamily(name: 'anima.safetensors', type: 'SDXL'), 'ANIMA');
      expect(LoraCompat.officialCheckpointFamily(name: 'anima_turbo', type: 'SDXL'), 'ANIMA');
      expect(LoraCompat.officialCheckpointFamily(name: 'z_image_turbo', type: 'SDXL'), 'ZIMAGE');
      expect(LoraCompat.officialCheckpointFamily(name: 'moss_image', type: 'SDXL'), 'NONE');
    });

    test('animagine・animaPencil などの SDXL モデルは Anima にしない', () {
      expect(LoraCompat.officialCheckpointFamily(name: 'animagine_xl_v3.safetensors [abcdef0123]', type: 'SDXL'), 'SDXL');
      expect(LoraCompat.officialCheckpointFamily(name: 'animaPencil_v10', type: 'SDXL'), 'SDXL');
    });

    test('SD1.5・SDXL・Gemini・FLUX', () {
      expect(LoraCompat.officialCheckpointFamily(name: 'x', type: 'SD1'), 'SD1');
      expect(LoraCompat.officialCheckpointFamily(name: 'x', type: 'SDXL'), 'SDXL');
      expect(LoraCompat.officialCheckpointFamily(name: 'x', type: 'GEMINI'), 'NONE');
      expect(LoraCompat.officialCheckpointFamily(name: 'x', type: 'FLUX'), 'NONE');
      expect(LoraCompat.officialCheckpointFamily(name: 'x', type: 'OTHER'), isNull);
    });

    test('みんなのモデルのチェックポイントを選んでいるときはその系統', () {
      final s = GenSettings()..userCheckpoint = const UserCheckpointPick(id: 'x', name: 'x', modelType: 'SD1');
      expect(LoraCompat.currentFamily(s, _model('anima', 'SDXL')), 'SD1');
    });
  });

  group('合うか・出すか・警告', () {
    test('同じ系統だけ効く。分からないときは警告しない', () {
      expect(LoraCompat.isUsableWith('ANIMA', 'ANIMA'), true);
      expect(LoraCompat.isUsableWith('ANIMA', 'SDXL'), false);
      expect(LoraCompat.isUsableWith('SDXL', 'ANIMA'), false);
      expect(LoraCompat.isUsableWith(null, 'SDXL'), isNull);
      expect(LoraCompat.isUsableWith('SDXL', null), isNull);
    });

    test('公式の LoRA の一覧: Anima 用は Anima のモデルだけ、Anima のモデルでは Anima 用だけ', () {
      expect(LoraCompat.showsOfficial('turbo_anima', 'ANIMA'), true);
      expect(LoraCompat.showsOfficial('turbo_anima', 'SDXL'), false);
      expect(LoraCompat.showsOfficial('turbo_anima', null), true);
      expect(LoraCompat.showsOfficial('flat1', 'ANIMA'), false);
      expect(LoraCompat.showsOfficial('flat1', 'SDXL'), true);
      expect(LoraCompat.showsOfficial('pictorchan_ilxl20', 'SD1'), true);
    });

    test('警告の文', () {
      expect(LoraCompat.warning('ANIMA', 'SDXL', ja), contains('Anima'));
      expect(LoraCompat.warning('ANIMA', 'ANIMA', ja), isNull);
      expect(LoraCompat.warning('SDXL', 'NONE', ja), contains('使えません'));
      expect(LoraCompat.warning(null, 'SDXL', ja), isNull);
    });

    test('選んだ LoRA の系統: みんなのものは覚えた系統、公式は名前から', () {
      expect(LoraCompat.pickFamily(LoraPick(name: 'user_abc', weight: 1, family: 'ANIMA')), 'ANIMA');
      expect(LoraCompat.pickFamily(LoraPick(name: 'user_abc', weight: 1)), isNull);
      expect(LoraCompat.pickFamily(LoraPick(name: 'turbo_anima', weight: 1)), 'ANIMA');
    });

    test('LoraPick の系統は保存して戻せる', () {
      final back = LoraPick.fromJson(LoraPick(name: 'user_abc', weight: 0.8, family: 'ANIMA').toJson())!;
      expect(back.family, 'ANIMA');
      expect(LoraPick.fromJson(LoraPick(name: 'flat1', weight: 1).toJson())!.family, isNull);
    });
  });
}
