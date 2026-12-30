import 'package:firebase_auth/firebase_auth.dart';

/// 書きかけのコメント・返信。アプリを使っている間だけ覚える（端末には残さない）
class CommentDrafts {
  CommentDrafts._();

  static final _drafts = <String, String>{};

  static String keyFor({required String workId, String? replyToId, String? userId}) =>
      '${userId ?? _uid}:${replyToId == null ? 'work:$workId' : 'reply:$replyToId'}';

  /// 別のアカウントに切り替えたときに、前の人の下書きを出さない
  static String get _uid {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  static String read(String key) => _drafts[key] ?? '';

  static void write(String key, String text) {
    if (text.isEmpty) {
      _drafts.remove(key);
    } else {
      _drafts[key] = text;
    }
  }
}
