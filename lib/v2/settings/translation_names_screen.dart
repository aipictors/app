import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/nav.dart';
import 'package:aipictors/v2/settings/settings_widgets.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:flutter/material.dart';

/// 登録できる数・文字数（Web の translation-names-form と aipictors-system の translation-terms と同じ）
const maxTranslationNames = 100;
const maxTranslationSourceLength = 40;
const maxTranslationEnglishLength = 60;

class TranslationTerm {
  const TranslationTerm({required this.source, required this.english});

  final String source;
  final String english;
}

class TranslationNamesApi {
  TranslationNamesApi._();

  static Future<List<TranslationTerm>> list() async {
    final data = await Api.query(r'''
query AppViewerTranslationTerms {
  viewer { id translationTerms { source english } }
}''');
    return [
      for (final t in data.obj('viewer')?.list('translationTerms') ?? const <Map<String, dynamic>>[]) TranslationTerm(source: t.str('source'), english: t.str('english')),
    ];
  }

  /// 登録する。同じ名前があれば英語のつづりを変える。返すのは、この名前を含むので訳し直す作品の数
  static Future<int> save(String source, String english) async {
    final data = await Api.mutate(r'''
mutation AppSaveTranslationTerm($input: SaveTranslationTermInput!) {
  saveTranslationTerm(input: $input) { retranslatingCount term { source english } }
}''', variables: {
      'input': {'source': source, 'english': english},
    });
    return data.obj('saveTranslationTerm')?.integer('retranslatingCount') ?? 0;
  }

  static Future<void> delete(String source) async {
    await Api.mutate(r'''
mutation AppDeleteTranslationTerm($source: String!) {
  deleteTranslationTerm(source: $source)
}''', variables: {'source': source});
  }
}

/// 翻訳で使う名前（Web の /settings/translation-names）。
/// キャラ名などと英語のつづりを登録すると、作品の自動翻訳で意味で訳されず名前として扱われる
class TranslationNamesScreen extends StatefulWidget {
  const TranslationNamesScreen({super.key});

  @override
  State<TranslationNamesScreen> createState() => _TranslationNamesScreenState();
}

class _TranslationNamesScreenState extends State<TranslationNamesScreen> {
  final _source = TextEditingController();
  final _english = TextEditingController();
  final _englishFocus = FocusNode();
  List<TranslationTerm>? _terms;
  String? _error;
  bool _saving = false;

  /// つづりを直している名前（新しく足すときは null）
  String? _editing;

  @override
  void initState() {
    super.initState();
    _source.addListener(() => setState(() {}));
    if (Nav.isLoggedIn) {
      _load();
    } else {
      _terms = const [];
    }
  }

  @override
  void dispose() {
    _source.dispose();
    _english.dispose();
    _englishFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final terms = await TranslationNamesApi.list();
      if (mounted) {
        setState(() {
          _terms = terms;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _reset() {
    _source.clear();
    _english.clear();
    setState(() => _editing = null);
  }

  bool get _isFull => _editing == null && (_terms?.length ?? 0) >= maxTranslationNames;

  Future<void> _save() async {
    final name = _source.text.trim();
    if (name.isEmpty || _saving || _isFull) return;
    if (!Nav.requireLogin(context)) return;
    setState(() => _saving = true);
    try {
      final count = await TranslationNamesApi.save(name, _english.text.trim());
      if (!mounted) return;
      Ds.success();
      context.toast(count > 0
          ? tr('「$name」を登録しました。この名前を含む作品 $count 件を、しばらくすると新しい翻訳に差し替えます', 'Saved "$name". $count works with this name will be re-translated shortly.')
          : tr('「$name」を登録しました', 'Saved "$name"'));
      _reset();
      await _load();
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message.isEmpty ? tr('登録できませんでした', 'Couldn\'t save') : e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove(TranslationTerm term) async {
    try {
      await TranslationNamesApi.delete(term.source);
      if (!mounted) return;
      if (_editing == term.source) _reset();
      context.toast(tr('「${term.source}」の登録を消しました', 'Removed "${term.source}"'));
      await _load();
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message.isEmpty ? tr('消せませんでした', 'Couldn\'t remove') : e.message, error: true);
    }
  }

  void _edit(TranslationTerm term) {
    setState(() => _editing = term.source);
    _source.text = term.source;
    _english.text = term.english;
    _englishFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final terms = _terms;
    return Scaffold(
      appBar: AppBar(title: Text(tr('翻訳で使う名前', 'Names for translation'), style: const TextStyle(fontWeight: FontWeight.w800))),
      body: !Nav.isLoggedIn
          ? StateView.empty(tr('ログインすると名前を登録できます', 'Log in to register names'), icon: Icons.translate_rounded)
          : terms == null
              ? (_error != null
                  ? Center(child: StateView.error(_error!, onRetry: _load))
                  : const Padding(padding: EdgeInsets.all(Ds.s16), child: Column(children: [Skeleton(height: 190, radius: 18), SizedBox(height: Ds.s16), Skeleton(height: 60, radius: 14)])))
              : AppRefresh(
                  onRefresh: _load,
                  child: ContentWidth(
                    child: ListView(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(Ds.s16, Ds.s8, Ds.s16, 60),
                      children: [
                        _form(context),
                        const SizedBox(height: Ds.s24),
                        if (terms.isNotEmpty) ...[
                          Row(children: [
                            Expanded(child: Text(tr('登録した名前', 'Registered names'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                            Text('${terms.length} / $maxTranslationNames', style: TextStyle(color: context.muted, fontSize: 12)),
                          ]),
                          const SizedBox(height: Ds.s8),
                          Container(
                            decoration: BoxDecoration(color: context.surfaceCard, borderRadius: Ds.br(16), border: Border.all(color: context.hairline)),
                            child: Column(children: [
                              for (var i = 0; i < terms.length; i++) ...[
                                if (i > 0) Divider(height: 1, color: context.hairline),
                                _row(context, terms[i]),
                              ],
                            ]),
                          ),
                        ] else
                          StateView.empty(tr('まだ名前を登録していません', 'No names registered yet'), icon: Icons.translate_rounded),
                        const SizedBox(height: Ds.s16),
                        Text(
                          tr('自分で入力した英語のタイトル・説明は変わりません。登録を消しても、今ある翻訳はそのまま残ります。', 'English titles and descriptions you wrote yourself are not changed. Removing a name keeps existing translations as they are.'),
                          style: TextStyle(color: context.muted, fontSize: 12, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _form(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Ds.s16),
      decoration: BoxDecoration(color: context.surfaceCard, borderRadius: Ds.br(18), border: Border.all(color: context.hairline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          tr('キャラ名などを登録すると、作品のタイトルと説明を自動で翻訳するときに、意味で訳さず名前として扱います。登録すると、その名前を含む自分の作品も訳し直します。',
              'Register character names and similar terms so that automatic translation of titles and descriptions treats them as names instead of translating their meaning. Your works that contain the name are re-translated after you register it.'),
          style: TextStyle(color: context.muted, fontSize: 12.5, height: 1.5),
        ),
        const SizedBox(height: Ds.s16),
        TextField(
          controller: _source,
          enabled: _editing == null,
          maxLength: maxTranslationSourceLength,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _englishFocus.requestFocus(),
          decoration: settingsField(context, tr('名前', 'Name'), hint: 'ぴくたーちゃん').copyWith(
            counterText: '',
            helperText: tr('「さん」などの呼び方まで含めて名前なら、そのまま登録してください', 'If a title like "-san" is part of the name, register it as is'),
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: Ds.s12),
        TextField(
          controller: _english,
          focusNode: _englishFocus,
          maxLength: maxTranslationEnglishLength,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: settingsField(context, tr('英語のつづり（任意）', 'English spelling (optional)'), hint: 'Pictor-chan').copyWith(
            counterText: '',
            helperText: tr('空欄なら、読みをローマ字にします', 'If empty, the reading is romanized'),
          ),
        ),
        const SizedBox(height: Ds.s12),
        if (_isFull)
          Padding(
            padding: const EdgeInsets.only(bottom: Ds.s8),
            child: Text(tr('登録できるのは $maxTranslationNames 個までです', 'You can register up to $maxTranslationNames names'), style: TextStyle(color: context.cs.error, fontSize: 12.5)),
          ),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          if (_editing != null) TextButton(onPressed: _reset, child: Text(tr('キャンセル', 'Cancel'))),
          const SizedBox(width: Ds.s8),
          FilledButton(
            onPressed: _saving || _source.text.trim().isEmpty || _isFull ? null : _save,
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_editing == null ? tr('追加', 'Add') : tr('変更を保存', 'Save changes')),
          ),
        ]),
      ]),
    );
  }

  Widget _row(BuildContext context, TranslationTerm term) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.s16, Ds.s8, Ds.s4, Ds.s8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(term.source, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 2),
            Text(term.english.isEmpty ? tr('読みをローマ字に', 'Romanize the reading') : term.english, style: TextStyle(color: context.muted, fontSize: 12.5)),
          ]),
        ),
        IconButton(tooltip: tr('「${term.source}」を編集', 'Edit "${term.source}"'), onPressed: () => _edit(term), icon: const Icon(Icons.edit_outlined, size: 20)),
        IconButton(tooltip: tr('「${term.source}」の登録を消す', 'Remove "${term.source}"'), onPressed: () => _remove(term), icon: const Icon(Icons.delete_outline_rounded, size: 20)),
      ]),
    );
  }
}
