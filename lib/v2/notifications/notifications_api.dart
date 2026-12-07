import 'package:aipictors/v2/albums/album_api.dart' show allowedThumbnail;
import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/content_translate.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:flutter/foundation.dart';

/// 通知の種類（Web の NotificationPanelKind）
enum NotificationKind { liked, comment, reply, follow, award, coin, request }

/// LoRA の学習の通知（aipictors-api src/lib/lora-training）。有料リクエストと同じ種別で入り、
/// 「LoRA「…」」で始まり、文末に開く画面（/models/u/:id か /models/train）が付く（Web の LORA_TRAINING_NOTIFICATION）
final _loraTrainingNotification = RegExp(r'^LoRA「[\s\S]*?(\/models\/[A-Za-z0-9/_-]+)$');

/// LoRA の学習の通知の文末の画面の場所（学習の通知でなければ null）
String? loraTrainingNotificationPath(String? message) => message == null ? null : _loraTrainingNotification.firstMatch(message)?.group(1);

/// リクエストの通知を押したときの行き先。[appPath] はアプリの画面、[webUrl] はアプリに画面が無いので Web で開く
typedef RequestNotificationTarget = ({String? appPath, String? webUrl});

/// リクエストの通知の行き先（Web の toRowHref）。学習の通知は文末の画面、公開リクエスト（ID が - 始まり）は Web、
/// ID が無い・0 のときは依頼の管理（/requests/0 のような開けない画面へ行かない）
RequestNotificationTarget requestNotificationTarget(String? message, String? requestId) {
  final lora = loraTrainingNotificationPath(message);
  if (lora != null) {
    // アプリにあるのは学習した LoRA のページだけ。学習の画面（/models/train）などは Web で開く
    return RegExp(r'^/models/u/[A-Za-z0-9_-]+$').hasMatch(lora) ? (appPath: lora, webUrl: null) : (appPath: null, webUrl: 'https://www.aipictors.com$lora');
  }
  final id = requestId?.trim() ?? '';
  if (id.startsWith('-') && id.length > 1) return (appPath: null, webUrl: 'https://www.aipictors.com/requests/open/${id.substring(1)}');
  if (id.isEmpty || id == '0' || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) return (appPath: '/requests', webUrl: null);
  return (appPath: '/requests/$id', webUrl: null);
}

/// 通知に出す文。学習の通知は文末の画面の場所を除く（場所は押したときの行き先に使う）
String? notificationBodyText(String? message) {
  final lora = loraTrainingNotificationPath(message);
  return lora == null ? message : message!.substring(0, message.length - lora.length).trim();
}

/// 未読の数（種類ごと）
class UnreadCounts {
  const UnreadCounts({this.liked = 0, this.comment = 0, this.reply = 0, this.follow = 0, this.award = 0, this.message = 0, this.moderation = 0, this.request = 0});

  final int liked;
  final int comment;
  final int reply;
  final int follow;
  final int award;
  final int message;
  final int moderation;

  /// 有料リクエストの通知（リクエストの画面を開くと確認済み）
  final int request;

  /// 「すべて」のタブに入る種類の合計
  int get activity => liked + comment + reply + follow + award + request;

  int get total => activity + message + moderation;

  factory UnreadCounts.fromJson(Map<String, dynamic>? j) => j == null
      ? const UnreadCounts()
      : UnreadCounts(
          liked: j.integer('liked'),
          comment: j.integer('comment'),
          reply: j.integer('reply'),
          follow: j.integer('follow'),
          award: j.integer('award'),
          message: j.integer('message'),
          moderation: j.integer('moderation'),
          request: j.integer('request'),
        );
}

class NotificationWork {
  const NotificationWork({required this.id, required this.title, required this.thumbnailUrl, required this.isAdult});

  final String id;
  final String title;
  final String? thumbnailUrl;

  /// R18 はアプリでは出さない（サムネイルも開く先も）
  final bool isAdult;
}

class NotificationReply {
  const NotificationReply({required this.text, this.stickerUrl});

  final String text;
  final String? stickerUrl;
}

/// 通知の 1 行
class NotificationItem {
  NotificationItem({
    required this.id,
    required this.kind,
    required this.createdAt,
    required this.work,
    required this.user,
    required this.message,
    required this.stickerUrl,
    required this.replyTargetCommentId,
    this.requestId,
    required this.myReplies,
    required this.parentText,
    required this.parentStickerUrl,
    required this.parentUserName,
    required this.isAnonymous,
    this.isFollowingBack = false,
  });

  final String id;
  final NotificationKind kind;
  final int createdAt;
  final NotificationWork? work;
  final UserSummary? user;
  final String? message;
  final String? stickerUrl;
  final String? replyTargetCommentId;

  /// 有料リクエストの通知の依頼 ID（/requests/:id）
  final String? requestId;
  final List<NotificationReply> myReplies;
  final String? parentText;
  final String? parentStickerUrl;
  final String? parentUserName;
  final bool isAnonymous;

  /// フォローの通知で、こちらもその人をフォローしている（Web と同じくフォローを返すボタンの出し分けに使う）
  bool isFollowingBack;

  bool get canReply => kind == NotificationKind.comment || kind == NotificationKind.reply;

  bool get isNotReplied => kind == NotificationKind.comment && myReplies.isEmpty;

  static const _kinds = {
    'LikedWorkNotificationNode': NotificationKind.liked,
    'WorkCommentNotificationNode': NotificationKind.comment,
    'WorkCommentReplyNotificationNode': NotificationKind.reply,
    'FollowNotificationNode': NotificationKind.follow,
    'WorkAwardNotificationNode': NotificationKind.award,
    'LikedWorksSummaryNotificationNode': NotificationKind.coin,
    'RequestNotificationNode': NotificationKind.request,
  };

  static NotificationItem? fromJson(Map<String, dynamic> j) {
    var kind = _kinds[j.str('__typename')];
    if (kind == null) return null;
    final workJson = j.obj('work');
    // コインのお知らせは作品のない入賞のノードで返ってくる
    if (kind == NotificationKind.award && workJson == null) kind = NotificationKind.coin;
    if (kind == NotificationKind.liked && workJson == null) return null;
    if (kind == NotificationKind.follow && j.obj('user') == null) return null;
    final rating = workJson?.str('rating') ?? '';
    final parent = j.obj('comment');
    return NotificationItem(
      id: j.str('id'),
      kind: kind,
      createdAt: j.integer('createdAt'),
      work: workJson == null
          ? null
          : NotificationWork(
              id: workJson.str('id'),
              title: localizedContent(workJson.str('title'), workJson.strOrNull('enTitle')),
              // 出せない年齢区分（Android 版は全年齢以外・センシティブ）は通知は残して絵だけ隠す
              thumbnailUrl: allowedThumbnail(workJson, 'smallThumbnailImageURL'),
              isAdult: rating == 'R18' || rating == 'R18G',
            ),
      user: j.obj('user') == null ? null : UserSummary.fromJson(j.obj('user')!),
      message: j.strOrNull('message'),
      stickerUrl: j.obj('sticker')?.strOrNull('imageUrl'),
      replyTargetCommentId: j.strOrNull('replyTargetCommentId'),
      requestId: j.strOrNull('requestId'),
      myReplies: j
          .list('myReplies')
          .map((r) => NotificationReply(text: r.str('text'), stickerUrl: r.obj('sticker')?.strOrNull('imageUrl')))
          .toList(),
      parentText: parent?.strOrNull('text'),
      parentStickerUrl: parent?.obj('sticker')?.strOrNull('imageUrl'),
      parentUserName: parent?.obj('user')?.strOrNull('name'),
      isAnonymous: j.boolean('isAnonymous'),
      isFollowingBack: j.obj('user')?.boolean('isFollowee') ?? false,
    );
  }
}

/// 運営からのメッセージ
class SupportMessage {
  const SupportMessage({required this.id, required this.text, required this.createdAt, required this.isFromTeam});

  final String id;
  final String text;
  final int createdAt;
  final bool isFromTeam;
}

class NotificationsApi {
  NotificationsApi._();

  /// タブのバッジ。アプリのどこからでも読む
  static final unread = ValueNotifier<int>(0);

  static const _work = 'work { id title enTitle rating isSensitive isStoreSafe smallThumbnailImageURL }';
  static const _user = 'user { $userSummaryFields }';

  static const _list = '''
query AppNotifications(\$offset: Int!, \$limit: Int!, \$where: NotificationsWhereInput) {
  viewer {
    id
    notifications(offset: \$offset, limit: \$limit, where: \$where) {
      __typename
      ... on LikedWorkNotificationNode { id createdAt isAnonymous $_work $_user }
      ... on WorkCommentNotificationNode {
        id createdAt message replyTargetCommentId $_work $_user
        sticker { id imageUrl }
        myReplies { id text sticker { id imageUrl } }
      }
      ... on WorkCommentReplyNotificationNode {
        id createdAt message replyTargetCommentId $_work $_user
        sticker { id imageUrl }
        comment { id text sticker { id imageUrl } user { id name } }
      }
      ... on FollowNotificationNode { id createdAt user { $userSummaryFields isFollowee } }
      ... on WorkAwardNotificationNode { id createdAt message $_work }
      ... on LikedWorksSummaryNotificationNode { id createdAt message }
      ... on RequestNotificationNode { id createdAt message requestId user { $userSummaryFields } }
    }
  }
}''';

  static Future<List<NotificationItem>> list(Map<String, dynamic> where, int offset, int limit) async {
    final data = await Api.query(_list, variables: {'offset': offset, 'limit': limit, 'where': where});
    final items = (data.obj('viewer')?.list('notifications') ?? const <Map<String, dynamic>>[])
        .map(NotificationItem.fromJson)
        .whereType<NotificationItem>()
        .toList();
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  static Future<UnreadCounts> unreadCounts() async {
    final data = await Api.query(r'''
query AppUnreadNotificationCounts {
  viewer {
    id
    unreadNotificationCounts { liked comment reply follow award message moderation request }
  }
}''');
    final counts = UnreadCounts.fromJson(data.obj('viewer')?.obj('unreadNotificationCounts'));
    unread.value = counts.total;
    return counts;
  }

  static Future<void> markAsRead() async {
    await Api.mutate(r'''
mutation AppMarkNotificationsAsRead {
  markNotificationsAsRead
}''');
    unread.value = 0;
  }

  static Future<void> hide(String id) async {
    await Api.mutate(r'''
mutation AppHideNotification($id: ID!) {
  hideNotification(id: $id)
}''', variables: {'id': id});
  }

  static Future<void> reply(String commentId, String text) async {
    await Api.mutate(r'''
mutation AppNotificationReply($input: CreateResponseCommentInput!) {
  createResponseComment(input: $input) { id }
}''', variables: {
      'input': {'commentId': commentId, 'text': text},
    });
  }

  static Future<List<SupportMessage>> messages(int offset, int limit) async {
    final data = await Api.query(r'''
query AppSupportMessages($offset: Int!, $limit: Int!) {
  viewer {
    id
    user { id }
    supportMessages(offset: $offset, limit: $limit) {
      id
      text
      createdAt
      user { id }
    }
  }
}''', variables: {'offset': offset, 'limit': limit});
    final viewer = data.obj('viewer');
    final me = viewer?.obj('user')?.str('id');
    return (viewer?.list('supportMessages') ?? const <Map<String, dynamic>>[])
        .map((m) => SupportMessage(
              id: m.str('id'),
              text: m.str('text'),
              createdAt: m.integer('createdAt'),
              isFromTeam: m.obj('user')?.str('id') != me,
            ))
        .toList();
  }
}
