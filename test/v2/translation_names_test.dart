import 'package:aipictors/v2/settings/settings_catalog.dart';
import 'package:aipictors/v2/settings/translation_names_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('設定の検索で「翻訳で使う名前」が見つかる（Web の検索語と同じ）', () {
    List<String> ids(String q) => searchSettings(q, (_) => true).map((h) => h.item.id).toList();
    for (final q in ['翻訳', 'キャラ名', '固有名詞', '辞書', 'glossary', 'translation']) {
      expect(ids(q), contains('translationNames'), reason: q);
    }
    final item = settingsCatalog.expand((s) => s.items).firstWhere((i) => i.id == 'translationNames');
    expect(item.path, '/settings/translation-names');
    expect(item.loginOnly, isTrue);
  });

  test('登録の上限は Web と同じ（100 個・名前 40 文字・つづり 60 文字）', () {
    expect(maxTranslationNames, 100);
    expect(maxTranslationSourceLength, 40);
    expect(maxTranslationEnglishLength, 60);
  });
}
