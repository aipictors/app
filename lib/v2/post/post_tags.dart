import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// よく使うタグを保存するキー（Web の localStorage と同じ名前）
const savedPostTagsKey = 'post-form-saved-tags';

/// よく使うタグは 50 個まで
const maxSavedPostTags = 50;

/// タグ 1 つの長さの上限（投稿のタグと同じ）
const _maxSavedTagLength = 160;

/// タグの並びで [from] 番目を [to] 番目へ動かした新しい並びを返す（範囲の外や同じ位置は元のまま）
List<T> moveTag<T>(List<T> tags, int from, int to) {
  if (from == to ||
      from < 0 ||
      to < 0 ||
      from >= tags.length ||
      to >= tags.length) {
    return tags;
  }
  final next = [...tags];
  final moved = next.removeAt(from);
  next.insert(to, moved);
  return next;
}

/// 保存されている値を、よく使うタグの並びに直す（空・重なり・長すぎ・上限を超えた分は捨てる）
List<String> normalizeSavedPostTags(Iterable<Object?>? value) {
  final seen = <String>{};
  final tags = <String>[];
  for (final item in value ?? const <Object?>[]) {
    if (item is! String) continue;
    final text = item.trim();
    if (text.isEmpty || text.length > _maxSavedTagLength || !seen.add(text)) {
      continue;
    }
    tags.add(text);
    if (tags.length >= maxSavedPostTags) break;
  }
  return tags;
}

/// よく使うタグに足す（すでにあるタグはそのまま。上限を超える分は足さない）
List<String> addSavedPostTags(List<String> saved, List<String> texts) =>
    normalizeSavedPostTags([...saved, ...texts]);

/// よく使うタグから外す
List<String> removeSavedPostTag(List<String> saved, String text) =>
    saved.where((t) => t != text).toList();

/// よく使うタグをこの端末に保存する
class SavedPostTagsStore {
  static Future<List<String>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return normalizeSavedPostTags(prefs.getStringList(savedPostTagsKey));
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(List<String> tags) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(savedPostTagsKey, tags);
    } catch (_) {}
  }
}

/// 付けたタグの並び。長押ししてドラッグすると並び替えられ、× で外せる
class ReorderableTagWrap extends StatelessWidget {
  const ReorderableTagWrap({
    super.key,
    required this.tags,
    required this.onMove,
    required this.onRemove,
  });

  final List<String> tags;
  final void Function(int from, int to) onMove;
  final void Function(String tag) onRemove;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Ds.s6,
      runSpacing: Ds.s6,
      children: [
        for (var i = 0; i < tags.length; i++)
          DragTarget<int>(
            onWillAcceptWithDetails: (d) => d.data != i,
            onAcceptWithDetails: (d) => onMove(d.data, i),
            builder: (context, candidates, _) {
              final chip = Opacity(
                opacity: candidates.isEmpty ? 1 : 0.5,
                child: InputChip(
                  label: Text('#${tags[i]}'),
                  visualDensity: VisualDensity.compact,
                  onDeleted: () => onRemove(tags[i]),
                ),
              );
              return LongPressDraggable<int>(
                data: i,
                feedback: Material(
                  color: Colors.transparent,
                  child: InputChip(
                    label: Text('#${tags[i]}'),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () {},
                  ),
                ),
                childWhenDragging: Opacity(opacity: 0.3, child: chip),
                child: chip,
              );
            },
          ),
      ],
    );
  }
}

/// よく使うタグ。登録しておいたタグを押すと 1 つずつ付けられる（マイキャラの名前など）
/// - 付けたタグはチェックを出して押せなくする
/// - 「編集」で登録・削除。今付けているタグをまとめて登録できる
class SavedPostTags extends StatefulWidget {
  const SavedPostTags({
    super.key,
    required this.tags,
    required this.isFull,
    required this.onAddTag,
  });

  /// 今付けているタグ
  final List<String> tags;

  /// タグをこれ以上付けられないとき
  final bool isFull;
  final void Function(String tag) onAddTag;

  @override
  State<SavedPostTags> createState() => _SavedPostTagsState();
}

class _SavedPostTagsState extends State<SavedPostTags> {
  List<String> _saved = const [];
  bool _editing = false;
  final _draft = TextEditingController();

  @override
  void initState() {
    super.initState();
    SavedPostTagsStore.load().then((v) {
      if (mounted) setState(() => _saved = v);
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  void _update(List<String> next) {
    setState(() => _saved = next);
    SavedPostTagsStore.save(next);
  }

  void _submitDraft() {
    final text = _draft.text.trim().replaceFirst(RegExp('^[#＃]'), '');
    if (text.isEmpty) return;
    _update(addSavedPostTags(_saved, [text]));
    _draft.clear();
  }

  @override
  Widget build(BuildContext context) {
    final attached = widget.tags.toSet();
    final unsaved = widget.tags.where((t) => !_saved.contains(t)).toList();
    final full = _saved.length >= maxSavedPostTags;
    final saveAttached = unsaved.isEmpty
        ? null
        : TextButton.icon(
            onPressed: full
                ? null
                : () => _update(addSavedPostTags(_saved, unsaved)),
            icon: const Icon(Icons.star_border_rounded, size: 16),
            label: Text(
              tr(
                '今付けているタグを登録（${unsaved.length}）',
                'Save current tags (${unsaved.length})',
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.star_rounded, size: 15, color: Colors.amber),
            const SizedBox(width: Ds.s4),
            Text(
              _saved.isEmpty
                  ? tr('よく使うタグ', 'Saved tags')
                  : '${tr('よく使うタグ', 'Saved tags')} ${_saved.length}/$maxSavedPostTags',
              style: TextStyle(fontSize: 12, color: context.muted),
            ),
            const Spacer(),
            if (_saved.isNotEmpty || _editing)
              TextButton(
                onPressed: () => setState(() => _editing = !_editing),
                child: Text(_editing ? tr('完了', 'Done') : tr('編集', 'Edit')),
              ),
          ],
        ),
        if (_saved.isEmpty && !_editing) ...[
          Text(
            tr(
              'マイキャラの名前など、よく使うタグを登録しておくと、次からここを押すだけで追加できます',
              'Save tags you use often, such as your character names, and add them with one tap next time',
            ),
            style: TextStyle(fontSize: 11.5, color: context.muted),
          ),
          Wrap(
            children: [
              if (saveAttached != null) saveAttached,
              TextButton.icon(
                onPressed: () => setState(() => _editing = true),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(tr('タグを入力して登録', 'Type a tag to save')),
              ),
            ],
          ),
        ] else
          Wrap(
            spacing: Ds.s6,
            runSpacing: Ds.s6,
            children: [
              for (final t in _saved)
                if (_editing)
                  InputChip(
                    label: Text(t),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => _update(removeSavedPostTag(_saved, t)),
                  )
                else
                  AppChip(
                    t,
                    selected: attached.contains(t),
                    icon: attached.contains(t)
                        ? Icons.check_rounded
                        : Icons.add_rounded,
                    onTap: attached.contains(t) || widget.isFull
                        ? null
                        : () => widget.onAddTag(t),
                  ),
            ],
          ),
        if (_editing) ...[
          const SizedBox(height: Ds.s8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _draft,
                  enabled: !full,
                  maxLength: _maxSavedTagLength,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitDraft(),
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    hintText: full
                        ? tr(
                            'よく使うタグは$maxSavedPostTags個までです',
                            'Up to $maxSavedPostTags saved tags',
                          )
                        : tr('登録するタグを入力', 'Type a tag to save'),
                  ),
                ),
              ),
              const SizedBox(width: Ds.s8),
              FilledButton(
                onPressed: full ? null : _submitDraft,
                child: Text(tr('登録', 'Save')),
              ),
            ],
          ),
          if (saveAttached != null) saveAttached,
          Text(
            tr('よく使うタグはこの端末に保存されます', 'Saved tags are stored on this device'),
            style: TextStyle(fontSize: 11.5, color: context.muted),
          ),
        ],
      ],
    );
  }
}
