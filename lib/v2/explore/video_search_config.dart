import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/models.dart';

/// 動画を探す画面の条件（Web の app/components/videos/video-search-config.ts と同じ）

/// 1 ページの本数
const videoSearchPerPage = 30;

/// 開ける最後のページ（0 始まり。深いページは API が遅い）
const videoSearchMaxPage = 49;

/// 検索語の長さの上限
const videoQueryMaxLength = 50;

enum VideoSort {
  popular('人気順', 'Most liked', 'LIKES_COUNT'),
  latest('新着順', 'Latest', 'DATE_CREATED'),
  views('閲覧数順', 'Most viewed', 'VIEWS_COUNT'),
  bookmarks('ブックマーク順', 'Most bookmarked', 'BOOKMARKS_COUNT');

  const VideoSort(this._ja, this._en, this.orderBy);

  final String _ja;
  final String _en;
  final String orderBy;

  String get label => tr(_ja, _en);
}

enum VideoPeriod {
  all('すべての期間', 'All time', null),
  day('24時間', '24 hours', 1),
  week('1週間', '1 week', 7),
  month('1か月', '1 month', 30),
  year('1年', '1 year', 365);

  const VideoPeriod(this._ja, this._en, this.days);

  final String _ja;
  final String _en;
  final int? days;

  String get label => tr(_ja, _en);
}

enum VideoLength {
  all('すべての長さ', 'Any length', null, null),
  short('〜10秒', 'Up to 10s', null, 10),
  medium('11〜30秒', '11–30s', 11, 30),
  long('31秒〜1分', '31s–1 min', 31, 60),
  xlong('1分以上', '1 min or more', 61, null);

  const VideoLength(this._ja, this._en, this.min, this.max);

  final String _ja;
  final String _en;

  /// 秒（どちらも含む）
  final int? min;
  final int? max;

  String get label => tr(_ja, _en);
}

/// 動画をつくった AI（投稿のときに選ぶ「使用モデル」）のまとまり。名前の形でまとめる
class VideoTool {
  const VideoTool(this.id, this.label, this.pattern, this.aliases);

  final String id;
  final String label;
  final RegExp pattern;

  /// 検索欄にこの言葉だけを入れたら、この AI の絞り込みにする
  final List<String> aliases;
}

final List<VideoTool> videoTools = [
  VideoTool('minimax', 'MiniMax', RegExp('minimax|hailuo', caseSensitive: false), const ['minimax', 'ミニマックス', 'hailuo', '海螺', 'minimaxh3']),
  VideoTool('seedance', 'Seedance', RegExp('seedance', caseSensitive: false), const ['seedance', 'シーダンス']),
  VideoTool('kling', 'Kling', RegExp('kling', caseSensitive: false), const ['kling', 'klingai', 'クリング', '可灵']),
  VideoTool('grok', 'Grok', RegExp('^grok', caseSensitive: false), const ['grok', 'グロック']),
  VideoTool('veo', 'Gemini / Veo', RegExp(r'^gemini$|veo', caseSensitive: false), const ['veo', 'veo3', 'gemini']),
  VideoTool('vidu', 'Vidu', RegExp('vidu', caseSensitive: false), const ['vidu']),
  VideoTool('pixai', 'PixAI', RegExp('pixai.*video|tsubaki.*video', caseSensitive: false), const ['pixai']),
  VideoTool('sora', 'Sora', RegExp('sora', caseSensitive: false), const ['sora', 'ソラ']),
  VideoTool('wan', 'Wan', RegExp(r'^wan[\s\d.-]|^wan$', caseSensitive: false), const ['wan']),
  VideoTool('runway', 'Runway', RegExp('runway', caseSensitive: false), const ['runway']),
  VideoTool('luma', 'Luma', RegExp('luma', caseSensitive: false), const ['luma', 'lumaai']),
  VideoTool('pika', 'Pika', RegExp('pika', caseSensitive: false), const ['pika', 'pikalabs']),
];

/// モデルの一覧から、AI ごとの「投稿機能のモデル ID」を集める。一致するモデルがない AI は外す
Map<String, List<String>> toVideoToolModelIds(List<({String name, String? workModelId})> models) {
  final result = <String, List<String>>{};
  for (final tool in videoTools) {
    final ids = <String>{
      for (final m in models)
        if (m.workModelId != null && m.workModelId!.isNotEmpty && tool.pattern.hasMatch(m.name)) m.workModelId!,
    };
    if (ids.isNotEmpty) result[tool.id] = ids.toList();
  }
  return result;
}

String _normalizeAlias(String text) => text.toLowerCase().replaceAll(RegExp(r'[\s_\-・.]'), '');

/// 検索欄に AI の名前だけが入っていたら、その AI（「minimax」→ MiniMax）
VideoTool? findVideoToolByQuery(String query) {
  final normalized = _normalizeAlias(query);
  if (normalized.isEmpty) return null;
  for (final tool in videoTools) {
    if (tool.aliases.any((a) => _normalizeAlias(a) == normalized)) return tool;
  }
  return null;
}

VideoTool? videoToolById(String? id) {
  for (final tool in videoTools) {
    if (tool.id == id) return tool;
  }
  return null;
}

T _byName<T extends Enum>(List<T> values, String? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// URL の ?sort= ?period= ?length=（Web と同じ名前。新着は new）
VideoSort parseVideoSort(String? v) => v == 'new' ? VideoSort.latest : _byName(VideoSort.values, v, VideoSort.popular);
VideoPeriod parseVideoPeriod(String? v) => _byName(VideoPeriod.values, v, VideoPeriod.all);
VideoLength parseVideoLength(String? v) => _byName(VideoLength.values, v, VideoLength.all);

/// 期間の始まり（ISO 8601）。24 時間は 1 時間、それ以外は 1 日単位に丸める（キャッシュのたびに条件が変わらないように）
String? videoPeriodStartIso(VideoPeriod period, {DateTime? now}) {
  final days = period.days;
  if (days == null) return null;
  const hour = 3600 * 1000;
  const day = 24 * hour;
  final unit = period == VideoPeriod.day ? hour : day;
  final ms = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
  return DateTime.fromMillisecondsSinceEpoch(ms ~/ unit * unit - days * day, isUtc: true).toIso8601String();
}

/// 動画の一覧の取得条件（Web の toVideoWorksWhere）。年齢区分は必ず AppContentFilter 経由
Map<String, dynamic> toVideoWorksWhere({
  String q = '',
  String tag = '',
  List<String>? modelIds,
  VideoSort sort = VideoSort.popular,
  VideoPeriod period = VideoPeriod.all,
  VideoLength length = VideoLength.all,
  List<String>? ratings,
  DateTime? now,
}) {
  final createdAtAfter = videoPeriodStartIso(period, now: now);
  return {
    'workType': 'VIDEO',
    'ratings': ratings ?? AppContentFilter.ratings,
    'orderBy': sort.orderBy,
    'sort': 'DESC',
    // 投稿したばかりの動画も出す（無いと 1 日以内の作品を返さない）
    'isNowCreatedAt': true,
    if (q.isNotEmpty) ...{'search': q, 'searchInTags': true, 'searchInDescription': true},
    if (tag.isNotEmpty) 'tagNames': [tag],
    if (modelIds != null && modelIds.isNotEmpty) 'modelPostedIds': modelIds,
    if (createdAtAfter != null) 'createdAtAfter': createdAtAfter,
    if (length.min != null) 'videoDurationSecondsMin': length.min,
    if (length.max != null) 'videoDurationSecondsMax': length.max,
  };
}

/// 自動で付く語や、動画なら当たり前のタグは入口に出さない
const _ignoredTags = {'動画', 'ai動画', 'aiイラスト', 'ai', 'video'};

/// 全年齢の入口に並べないタグの語（部分一致）
const _entryExcludedTerms = [
  '乳', '胸', 'おっぱい', '尻', 'パンツ', 'パンチラ', '下着', 'ランジェリー', 'エロ', 'えっち', 'エッチ', 'セクシー', '谷間', '透け', 'フェチ', '太もも', 'ふともも', '足裏', 'ビキニ', '水着', 'nsfw', 'sexy',
];

bool isAllAgesEntryTag(String tag) {
  final t = tag.toLowerCase();
  return !_entryExcludedTerms.any(t.contains);
}

/// 人気の動画に多いタグ（入口のタグの候補）。2 本以上に付いているものを多い順に
List<String> collectVideoTags(List<List<String>> tagsOfWorks, {int limit = 16}) {
  final counts = <String, ({String name, int count})>{};
  for (final tags in tagsOfWorks) {
    final seen = <String>{};
    for (final raw in tags) {
      final name = raw.trim();
      final key = name.toLowerCase();
      if (name.isEmpty || seen.contains(key) || _ignoredTags.contains(key)) continue;
      // 小文字の英字だけのタグは自動の分かち書きが多い。「Christmas-6f631206」のような番号つきも除く
      if (RegExp(r'^[a-z0-9\s-]+$').hasMatch(name) || RegExp(r'-[0-9a-f]{6,}$', caseSensitive: false).hasMatch(name)) continue;
      seen.add(key);
      final cur = counts[key];
      counts[key] = (name: cur?.name ?? name, count: (cur?.count ?? 0) + 1);
    }
  }
  final list = counts.values.where((t) => t.count >= 2).toList()..sort((a, b) => b.count.compareTo(a.count));
  return list.take(limit).map((t) => t.name).toList();
}
