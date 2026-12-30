import 'package:aipictors/v2/community/web_links.dart';
import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 作者コメントの最大文字数（API の WORK_CREATOR_NOTE_MAX_LENGTH と同じ）
const workCreatorNoteMaxLength = 1000;

/// 作者コメント（キャプションとは別の制作の裏話・補足。Web の WorkCreatorNote）。
/// 書いてあるときだけ出し、作者はこの場で書く・直す・消す（空で保存すると消える）
class WorkCreatorNote extends StatefulWidget {
  const WorkCreatorNote({super.key, required this.workId, required this.note, required this.isOwner});

  final String workId;
  final String? note;
  final bool isOwner;

  @override
  State<WorkCreatorNote> createState() => _WorkCreatorNoteState();
}

class _WorkCreatorNoteState extends State<WorkCreatorNote> {
  late String _note = widget.note ?? '';
  final _text = TextEditingController();
  bool _editing = false;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant WorkCreatorNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note != widget.note) _note = widget.note ?? '';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit() => setState(() {
        _text.text = _note;
        _editing = true;
      });

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final data = await Api.mutate(
        r'mutation AppUpdateWorkCreatorNote($input: UpdateWorkCreatorNoteInput!) { updateWorkCreatorNote(input: $input) { id creatorNote } }',
        variables: {
          'input': {'workId': widget.workId, 'note': _text.text},
        },
      );
      if (!mounted) return;
      setState(() {
        _note = data.obj('updateWorkCreatorNote')?.strOrNull('creatorNote') ?? '';
        _editing = false;
      });
      context.toast(tr('作者コメントを保存しました', "Creator's note saved"));
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _note.trim().isEmpty;
    if (!_editing && empty) {
      if (!widget.isOwner) return const SizedBox.shrink();
      // 作者にだけ、控えめに書くボタンを出す
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _edit,
          style: TextButton.styleFrom(foregroundColor: context.muted, padding: EdgeInsets.zero),
          icon: const Icon(Icons.rate_review_outlined, size: 18),
          label: Text(tr('作者コメントを書く', "Write a creator's note")),
        ),
      );
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(Ds.s12),
      decoration: BoxDecoration(borderRadius: Ds.br(12), border: Border.all(color: context.hairline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.rate_review_outlined, size: 16, color: context.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(tr('作者コメント', "Creator's note"), style: TextStyle(color: context.muted, fontSize: 13, fontWeight: FontWeight.w700))),
          if (widget.isOwner && !_editing)
            TextButton(
              onPressed: _edit,
              style: TextButton.styleFrom(foregroundColor: context.muted, visualDensity: VisualDensity.compact),
              child: Text(tr('編集', 'Edit')),
            ),
        ]),
        const SizedBox(height: 4),
        if (_editing) ...[
          TextField(
            controller: _text,
            minLines: 4,
            maxLines: 10,
            maxLength: workCreatorNoteMaxLength,
            decoration: InputDecoration(
              hintText: tr('制作の裏話や補足など、キャプションとは別に書けます（空で保存すると消えます）', 'Share behind-the-scenes notes separate from the caption (save empty to remove)'),
              hintMaxLines: 3,
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: _saving ? null : () => setState(() => _editing = false), child: Text(tr('キャンセル', 'Cancel'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: _saving ? null : _save, child: Text(tr('保存', 'Save'))),
          ]),
        ] else
          _LinkedText(_note),
      ]),
    );
  }
}

/// URL を押せる本文
class _LinkedText extends StatefulWidget {
  const _LinkedText(this.text);

  final String text;

  @override
  State<_LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<_LinkedText> {
  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in RegExp(r"https?://[\w\-./?%&=~#:+,;@!$'*]+").allMatches(widget.text)) {
      if (m.start > at) spans.add(TextSpan(text: widget.text.substring(at, m.start)));
      final url = m[0]!;
      final tap = TapGestureRecognizer()..onTap = () => WebLinks.open(context, url);
      _taps.add(tap);
      spans.add(TextSpan(text: url, style: TextStyle(color: context.cs.primary), recognizer: tap));
      at = m.end;
    }
    if (at < widget.text.length) spans.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(TextSpan(children: spans), style: const TextStyle(height: 1.6));
  }
}
