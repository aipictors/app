import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/generation/generation_settings.dart';
import 'package:flutter_test/flutter_test.dart';

int _cost(GenSettings s) => s.coinPerImage(null, isPaid: true);

void main() {
  group('ステップ数のコイン（Web の generation-submit-coin と同じ）', () {
    test('30 まではそのまま、31〜50 は 1 枚のコイン × 段数 / 30 を切り上げ', () {
      final s = GenSettings()..modelId = 'animagine_xl';
      s.steps = 30;
      expect(_cost(s), 10);
      s.steps = 40;
      expect(_cost(s), 14);
      s.steps = 50;
      expect(_cost(s), 17);
    });

    test('決まった段数で回すモデルは 1 倍、MOSS Image は 40 段まで', () {
      expect(
        GenRules.stepsCoinMultiplier(modelName: 'z_image_turbo', steps: 50),
        1,
      );
      expect(
        GenRules.stepsCoinMultiplier(modelName: 'moss_jibmix_v3', steps: 50),
        1,
      );
      expect(
        GenRules.stepsCoinMultiplier(modelName: 'moss_image', steps: 50),
        closeTo(40 / 30, 1e-9),
      );
      expect(
        GenRules.stepsCoinMultiplier(
          modelName: 'user/abc.safetensors',
          steps: 50,
          isUserCheckpoint: true,
        ),
        closeTo(50 / 30, 1e-9),
      );
    });

    test('Flux は 30 まで送る', () {
      expect(GenRules.sendSteps(50, isFlux: true), 30);
      expect(GenRules.sendSteps(50, isFlux: false), 50);
      expect(GenRules.sendSteps(2, isFlux: false), GenRules.maxSteps);
    });
  });

  group('CFG の小数', () {
    test('0.1 刻みにそろえて範囲に収める', () {
      expect(GenRules.normalizeScale(7.30000000000001), 7.3);
      expect(GenRules.normalizeScale(0), 1);
      expect(GenRules.normalizeScale(99), 15);
      expect(GenRules.scaleLabel(7), '7');
      expect(GenRules.scaleLabel(4.3), '4.3');
    });

    test('保存済みの設定は int でも double でも読める', () {
      final s = GenSettings();
      s.loadJson({'scale': 8});
      expect(s.scale, 8);
      s.loadJson({'scale': 5.5});
      expect(s.scale, 5.5);
      s.loadJson({'scale': 'broken'});
      expect(s.scale, 5.5);
      expect(s.toJson()['scale'], 5.5);
    });
  });

  test('Android（strict）の生成まわりの決まりは変わらない', () {
    StorePolicy.debugStrict = true;
    addTearDown(() => StorePolicy.debugStrict = null);
    expect(StorePolicy.allowsGeneration, isFalse);
    expect(StorePolicy.isBlockedPath('/generation'), isTrue);
  });
}
