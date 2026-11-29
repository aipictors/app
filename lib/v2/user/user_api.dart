import 'package:aipictors/v2/achievements/achievements_api.dart';
import 'package:aipictors/v2/albums/album_api.dart' show allowedThumbnail, isAllowedInApp;
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// ユーザーのページで使う GraphQL（Web と同じもの）

class UserProfile {
  UserProfile({
    required this.id,
    required this.login,
    required this.name,
    required this.iconUrl,
    this.avatarFrame,
    this.statusText,
    required this.headerImageUrl,
    this.headerFrameSlug,
    required this.biography,
    this.enBiography = '',
    required this.followCount,
    required this.followersCount,
    required this.worksCount,
    required this.receivedLikesCount,
    this.receivedViewsCount = 0,
    required this.awardsCount,
    required this.albumCount,
    required this.isFollowee,
    required this.isFollower,
    required this.isMuted,
    required this.isBlocked,
    required this.isModerator,
    required this.isOfficial,
    required this.twitter,
    required this.instagram,
    required this.github,
    required this.siteUrl,
    this.mailAddress,
    this.createdAt = 0,
    required this.passType,
    required this.counts,
    required this.featured,
    this.hasFolders = false,
    this.hasEvents = false,
    this.hasStickers = false,
    this.hasBadges = false,
  });

  final String id;
  final String login;
  final String name;
  final String? iconUrl;
  final AvatarFrame? avatarFrame;

  /// 他の人に見えているステータス
  final String? statusText;
  final String? headerImageUrl;

  /// ガチャのヘッダー枠（ヘッダー画像に重ねる）
  final String? headerFrameSlug;
  final String biography;

  /// 英語の自己紹介（英語の表示で使う。空ならいつもの自己紹介）
  final String enBiography;
  final int followCount;
  int followersCount;
  final int worksCount;
  final int receivedLikesCount;
  final int receivedViewsCount;
  final int awardsCount;
  final int albumCount;
  bool isFollowee;
  final bool isFollower;
  bool isMuted;
  bool isBlocked;
  final bool isModerator;
  final bool isOfficial;
  final String? twitter;
  final String? instagram;
  final String? github;
  final String? siteUrl;

  /// 公開している連絡先のメールアドレス
  final String? mailAddress;

  /// 登録した日時（unix 秒）
  final int createdAt;
  final String? passType;

  /// 種類ごとの作品数（全年齢・R15 のみ）
  final Map<String, int> counts;

  /// ピックアップ作品
  final List<WorkSummary> featured;

  final bool hasFolders;
  final bool hasEvents;
  final bool hasStickers;
  final bool hasBadges;

  factory UserProfile.fromJson(Map<String, dynamic> u, Map<String, dynamic> data) {
    String? clean(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    return UserProfile(
      id: u.str('id'),
      login: u.str('login'),
      name: u.str('name').isEmpty ? u.str('login') : u.str('name'),
      iconUrl: clean(u.strOrNull('iconUrl')),
      avatarFrame: AvatarFrame.fromJson(u.obj('avatarFrame')),
      statusText: clean(u.strOrNull('statusText')),
      // Android 版はヘッダー画像を出さない（作品の画像が使われることが多く、作品の安全判定の外）
      headerImageUrl: StorePolicy.allowsUserHeaderImage ? clean(u.strOrNull('headerImageUrl')) : null,
      headerFrameSlug: clean(u.obj('headerFrame')?.strOrNull('slug')),
      biography: u.str('biography').trim(),
      enBiography: u.str('enBiography').trim(),
      followCount: u.integer('followCount').clamp(0, 1 << 31),
      followersCount: u.integer('followersCount').clamp(0, 1 << 31),
      worksCount: u.integer('worksCount'),
      receivedLikesCount: u.integer('receivedLikesCount'),
      receivedViewsCount: u.integer('receivedViewsCount'),
      awardsCount: u.integer('awardsCount'),
      albumCount: u.integer('albumCount'),
      isFollowee: u.boolean('isFollowee'),
      isFollower: u.boolean('isFollower'),
      isMuted: u.boolean('isMuted'),
      isBlocked: u.boolean('isBlocked'),
      isModerator: u.boolean('isModerator'),
      isOfficial: u.boolean('isOfficial'),
      twitter: clean(u.strOrNull('twitterAccountId')),
      instagram: clean(u.strOrNull('instagramAccountId')),
      github: clean(u.strOrNull('githubAccountId')),
      siteUrl: clean(u.strOrNull('siteURL')),
      mailAddress: clean(u.strOrNull('mailAddress')),
      createdAt: u.integer('createdAt'),
      passType: u.obj('pass')?.strOrNull('type'),
      counts: {
        'WORK': data.integer('imageWorksCount'),
        'NOVEL': data.integer('novelWorksCount'),
        'VIDEO': data.integer('videoWorksCount'),
        'COLUMN': data.integer('columnWorksCount'),
      },
      featured: WorkSummary.listFrom(u.list('featuredWorks')),
      hasFolders: u.boolean('hasFolders'),
      hasEvents: u.boolean('hasUserEvents'),
      hasStickers: u.boolean('hasPublicStickers'),
      hasBadges: u.boolean('hasBadges'),
    );
  }

  int get safeWorksCount => counts.values.fold(0, (a, b) => a + b);

  /// 表示の言語に合わせた自己紹介（Web と同じく、英語の表示で英語の紹介があればそちら）
  String biographyFor({required bool english}) => english && enBiography.isNotEmpty ? enBiography : biography;
}

/// 登録した年月（日本時間）。Web のプロフィールの「2023/04 開始」と同じ
String startedMonthLabel(int createdAt) {
  if (createdAt <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(createdAt * 1000, isUtc: true).add(const Duration(hours: 9));
  return '${d.year}/${d.month.toString().padLeft(2, '0')}';
}

class AlbumSummary {
  const AlbumSummary({required this.id, required this.title, required this.thumbnailUrl, required this.worksCount});

  final String id;
  final String title;
  final String? thumbnailUrl;
  final int worksCount;
}

/// フォロー一覧などの 1 行
class UserRowData {
  UserRowData({
    required this.id,
    required this.login,
    required this.name,
    required this.iconUrl,
    required this.biography,
    required this.isFollowee,
    required this.works,
    this.isFollower = false,
    this.isOfficial = false,
    this.isModerator = false,
    this.avatarFrame,
    this.finalPostedAt,
  });

  final String id;
  final String login;
  final String name;
  final String? iconUrl;
  final String biography;
  bool isFollowee;
  final List<WorkSummary> works;

  /// 相手が自分をフォローしているか（相互・フォローバックの表示）
  final bool isFollower;
  final bool isOfficial;
  final bool isModerator;
  final AvatarFrame? avatarFrame;

  /// 最後に投稿した日時（unix 秒）。予約投稿で未来のときは null
  final int? finalPostedAt;

  factory UserRowData.fromJson(Map<String, dynamic> u) => UserRowData(
        id: u.str('id'),
        login: u.str('login'),
        name: u.str('name').isEmpty ? u.str('login') : u.str('name'),
        iconUrl: u.strOrNull('iconUrl'),
        biography: u.str('biography').replaceAll(RegExp(r'\s+'), ' ').trim(),
        isFollowee: u.boolean('isFollowee'),
        works: WorkSummary.listFrom(u.list('works')),
        isFollower: u.boolean('isFollower'),
        isOfficial: u.boolean('isOfficial'),
        isModerator: u.boolean('isModerator'),
        avatarFrame: AvatarFrame.fromJson(u.obj('avatarFrame')),
        finalPostedAt: _postedAt(u.integer('finalPostedAt')),
      );

  /// finalPostedAt は日本時間を UTC として数えた値（作品の createdAt より 9 時間進む）なので戻す
  static int? _postedAt(int t) {
    if (t <= 0) return null;
    final s = t - 9 * 3600;
    return s * 1000 <= DateTime.now().millisecondsSinceEpoch ? s : null;
  }
}

enum ReportReasonItem {
  unauthorizedRepost('UNAUTHORIZED_REPOST', '無断転載している'),
  privacy('PRIVACY_VIOLATION', 'プライバシーまたは肖像権を侵害している'),
  commercial('COMMERCIAL_CONTENT', '広告・宣伝・勧誘を目的としている'),
  illegal('ILLEGAL_CONTENT', '禁止されているコンテンツへ誘導している'),
  ageMismatch('AGE_MISMATCH', '対象年齢が異なる（過度な性的表現など）'),
  gore('EXCESSIVE_GORE', '過度なグロテスク表現がある'),
  other('OTHER', 'その他（迷惑行為・なりすましなど）');

  const ReportReasonItem(this.value, this.label);

  final String value;
  final String label;
}

class UserApi {
  UserApi._();

  static const _userRowFields = '''
    $userSummaryFields
    biography
    isFollowee
    isFollower
    finalPostedAt
''';

  static const _user = '''
query User(\$userId: ID!) {
  user(id: \$userId) {
    id
    login
    name
    iconUrl
    $avatarFrameFields
    statusText
    headerImageUrl
    headerFrame { slug }
    biography
    enBiography
    createdAt
    receivedViewsCount
    mailAddress
    isModerator
    isOfficial
    isFollowee
    isFollower
    isMuted
    isBlocked
    followCount
    followersCount
    worksCount
    receivedLikesCount
    awardsCount
    albumCount(where: { isSensitive: false })
    twitterAccountId
    instagramAccountId
    githubAccountId
    siteURL
    pass {
      id
      type
    }
    hasFolders
    hasUserEvents
    hasPublicStickers
    hasBadges
    featuredWorks {
      $workCardFields
    }
  }
}''';

  // 数もアプリで出せる年齢区分だけ（Android 版は全年齢だけ）
  static String get _counts => '''
query UserWorksCounts(\$userId: ID!) {
  imageWorksCount: worksCount(where: { userId: \$userId, workType: WORK, ratings: $_ratingsArg })
  novelWorksCount: worksCount(where: { userId: \$userId, workType: NOVEL, ratings: $_ratingsArg })
  videoWorksCount: worksCount(where: { userId: \$userId, workType: VIDEO, ratings: $_ratingsArg })
  columnWorksCount: worksCount(where: { userId: \$userId, workType: COLUMN, ratings: $_ratingsArg })
}''';

  /// GraphQL にそのまま書く年齢区分（[G, R15] の形）
  static String get _ratingsArg => '[${appRatings.join(', ')}]';

  /// [idOrLogin] は数字の ID でもログイン名でもよい
  static Future<UserProfile?> profile(String idOrLogin) async {
    final data = await Api.query(_user, variables: {'userId': idOrLogin});
    final u = data.obj('user');
    if (u == null) return null;
    final counts = await Api.query(_counts, variables: {'userId': u.str('id')}, cacheFor: const Duration(minutes: 2));
    return UserProfile.fromJson(u, counts);
  }

  static const _works = '''
query UserWorks(\$offset: Int!, \$limit: Int!, \$where: WorksWhereInput) {
  works(offset: \$offset, limit: \$limit, where: \$where) {
    $workCardFields
  }
}''';

  static Future<List<WorkSummary>> works(String userId, {String? workType, String orderBy = 'DATE_CREATED', required int offset, required int limit}) async {
    final data = await Api.query(_works, variables: {
      'offset': offset,
      'limit': limit,
      'where': {
        'userId': userId,
        'ratings': appRatings,
        'orderBy': orderBy,
        'sort': 'DESC',
        if (workType != null) 'workType': workType,
      },
    });
    return WorkSummary.listFrom(data.list('works'));
  }

  static const _albums = r'''
query UserAlbums($userId: ID!, $offset: Int!, $limit: Int!) {
  user(id: $userId) {
    id
    albums(offset: $offset, limit: $limit, where: { isSensitive: false }) {
      id
      title
      rating
      isSensitive
      thumbnailImageURL
      worksCount
    }
  }
}''';

  static Future<List<AlbumSummary>> albums(String userId, int offset, int limit) async {
    final data = await Api.query(_albums, variables: {'userId': userId, 'offset': offset, 'limit': limit});
    return (data.obj('user')?.list('albums') ?? const [])
        .where(isAllowedInApp)
        .map((a) => AlbumSummary(
              id: a.str('id'),
              title: a.str('title'),
              thumbnailUrl: allowedThumbnail(a, 'thumbnailImageURL'),
              worksCount: a.integer('worksCount'),
            ))
        .toList();
  }

  static const _albumWorks = '''
query AlbumWorks(\$albumId: ID!, \$offset: Int!, \$limit: Int!) {
  album(id: \$albumId) {
    id
    works(offset: \$offset, limit: \$limit) {
      $workCardFields
    }
  }
}''';

  static Future<List<WorkSummary>> albumWorks(String albumId, int offset, int limit) async {
    final data = await Api.query(_albumWorks, variables: {'albumId': albumId, 'offset': offset, 'limit': limit});
    return WorkSummary.listFrom(data.obj('album')?.list('works') ?? const []);
  }

  static String get _followees => '''
query UserFollowees(\$userId: ID!, \$offset: Int!, \$limit: Int!, \$where: FolloweesWhereInput) {
  user(id: \$userId) {
    id
    followees(offset: \$offset, limit: \$limit, where: \$where) {
      $_userRowFields
      works(offset: 0, limit: 4, where: { ratings: $_ratingsArg }) {
        $workCardFields
      }
    }
  }
}''';

  static String get _followers => '''
query UserFollowers(\$userId: ID!, \$offset: Int!, \$limit: Int!) {
  user(id: \$userId) {
    id
    followers(offset: \$offset, limit: \$limit) {
      $_userRowFields
      works(offset: 0, limit: 4, where: { ratings: $_ratingsArg }) {
        $workCardFields
      }
    }
  }
}''';

  /// フォロー一覧の見出し（名前と人数）
  static Future<({String name, int followCount, int followersCount})> followHeader(String userId) async {
    final data = await Api.query(r'''
query UserFollowHeader($userId: ID!) {
  user(id: $userId) {
    id
    name
    followCount
    followersCount
  }
}''', variables: {'userId': userId}, cacheFor: const Duration(minutes: 1));
    final u = data.obj('user');
    return (name: u?.str('name') ?? '', followCount: u?.integer('followCount') ?? 0, followersCount: u?.integer('followersCount') ?? 0);
  }

  static Future<List<UserRowData>> followees(String userId, int offset, int limit, {FolloweeOrder order = FolloweeOrder.followed}) async {
    final data = await Api.query(_followees, variables: {
      'userId': userId,
      'offset': offset,
      'limit': limit,
      'where': {'orderBy': order.orderBy, 'sort': 'DESC'},
    });
    return (data.obj('user')?.list('followees') ?? const []).map(UserRowData.fromJson).toList();
  }

  static Future<List<UserRowData>> followers(String userId, int offset, int limit) async {
    final data = await Api.query(_followers, variables: {'userId': userId, 'offset': offset, 'limit': limit});
    return (data.obj('user')?.list('followers') ?? const []).map(UserRowData.fromJson).toList();
  }

  static String get _searchUsers => '''
query SearchUsers(\$offset: Int!, \$limit: Int!, \$where: UsersWhereInput) {
  users(offset: \$offset, limit: \$limit, where: \$where) {
    $_userRowFields
    works(offset: 0, limit: 4, where: { ratings: $_ratingsArg }) {
      $workCardFields
    }
  }
}''';

  static Future<List<UserRowData>> search(String text, int offset, int limit) async {
    final data = await Api.query(_searchUsers, variables: {
      'offset': offset,
      'limit': limit,
      'where': {'search': text},
    });
    return data.list('users').map(UserRowData.fromJson).toList();
  }

  static Future<void> follow(String userId, bool follow) async {
    if (follow) {
      await Api.mutate(r'''
mutation FollowUser($input: FollowUserInput!) {
  followUser(input: $input) {
    id
    isFollowee
  }
}''', variables: {
        'input': {'userId': userId},
      });
      AchievementsApi.requestCheck();
    } else {
      await Api.mutate(r'''
mutation UnfollowUser($input: UnfollowUserInput!) {
  unfollowUser(input: $input) {
    id
    isFollowee
  }
}''', variables: {
        'input': {'userId': userId},
      });
    }
  }

  static Future<void> mute(String userId, bool mute) async {
    await Api.mutate(
      mute
          ? r'''
mutation MuteUser($input: MuteUserInput!) {
  muteUser(input: $input) {
    id
    isMuted
  }
}'''
          : r'''
mutation UnmuteUser($input: UnmuteUserInput!) {
  unmuteUser(input: $input) {
    id
    isMuted
  }
}''',
      variables: {
        'input': {'userId': userId},
      },
    );
  }

  static Future<void> block(String userId, bool block) async {
    await Api.mutate(
      block
          ? r'''
mutation BlockUser($input: BlockUserInput!) {
  blockUser(input: $input) {
    id
    isBlocked
  }
}'''
          : r'''
mutation UnblockUser($input: UnblockUserInput!) {
  unblockUser(input: $input) {
    id
    isBlocked
  }
}''',
      variables: {
        'input': {'userId': userId},
      },
    );
  }

  static Future<void> report(String userId, ReportReasonItem reason) async {
    await Api.mutate(r'''
mutation ReportUser($input: ReportUserInput!) {
  reportUser(input: $input)
}''', variables: {
      'input': {'userId': userId, 'reason': reason.value},
    });
  }

  /// フォローした直後に出すおすすめ（Web の FollowSuggestions と同じ。この人をフォローしている人がよくフォローしている人）
  static Future<List<SuggestedUser>> suggestedFollowUsers(String userId, {int limit = 6}) async {
    final data = await Api.query(r'''
query SuggestedFollowUsers($userId: ID, $limit: Int) {
  suggestedFollowUsers(userId: $userId, limit: $limit) {
    id
    login
    name
    iconUrl
    isFollowee
    isFollower
    works(offset: 0, limit: 3, where: { ratings: [G] }) {
      id
      rating
      isSensitive
      isStoreSafe
      smallThumbnailImageURL
    }
  }
}''', variables: {'userId': userId, 'limit': limit});
    return data.list('suggestedFollowUsers').map(SuggestedUser.fromJson).where((u) => u.id != userId).toList();
  }

  static String? _viewerId;
  static String? _viewerUid;

  /// ログイン中のユーザーの ID（数字）。ログインしていなければ null
  static Future<String?> viewerId() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    if (_viewerUid == uid && _viewerId != null) return _viewerId;
    try {
      final data = await Api.query(r'''
query ViewerUserId {
  viewer {
    id
    user {
      id
    }
  }
}''');
      _viewerId = data.obj('viewer')?.obj('user')?.strOrNull('id');
      _viewerUid = uid;
    } catch (_) {
      return null;
    }
    return _viewerId;
  }
}

/// フォロー中の一覧の並び順（Web の /following と同じ値）
enum FolloweeOrder {
  /// 最近フォローした順
  followed('DATE_FOLLOWED'),

  /// 最近投稿した順（予約投稿は公開されてから上がる）
  posted('DATE_POSTED');

  const FolloweeOrder(this.orderBy);

  final String orderBy;

  /// URL の ?order= から読む（知らない値は最近フォローした順）
  static FolloweeOrder fromQuery(String? value) => value == 'posted' ? FolloweeOrder.posted : FolloweeOrder.followed;
}

/// フォローのおすすめの 1 人
class SuggestedUser {
  SuggestedUser({required this.id, required this.name, required this.iconUrl, required this.isFollowee, required this.isFollower, required this.thumbnails});

  final String id;
  final String name;
  final String? iconUrl;
  bool isFollowee;
  final bool isFollower;
  final List<String> thumbnails;

  factory SuggestedUser.fromJson(Map<String, dynamic> u) => SuggestedUser(
        id: u.str('id'),
        name: u.str('name').isEmpty ? u.str('login') : u.str('name'),
        iconUrl: u.strOrNull('iconUrl'),
        isFollowee: u.boolean('isFollowee'),
        isFollower: u.boolean('isFollower'),
        thumbnails: u.list('works').map((w) => allowedThumbnail(w, 'smallThumbnailImageURL')).whereType<String>().toList(),
      );
}
