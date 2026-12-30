import 'dart:convert';

import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/post/post_event.dart';
import 'package:aipictors/v2/post/upload.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Web の config.post.maxImageCount と同じ
const maxPostImages = 200;
const maxPostTags = 20;
const maxTitleLength = 120;
/// Web の CAPTION_MAX_LENGTH と同じ（API 側に上限はない）。英語のキャプション欄はアプリにない
const maxCaptionLength = 10000;

Map<String, String> get accessTypeLabels => {
  'PUBLIC': tr('公開', 'Public'),
  'SILENT': tr('新着に出さない', 'Hide from new'),
  'LIMITED': tr('リンクを知っている人だけ', 'Anyone with the link'),
  'PRIVATE': tr('非公開', 'Private'),
  'DRAFT': tr('下書き', 'Draft'),
};

Map<String, String> get imageStyleLabels => {'ILLUSTRATION': tr('イラスト', 'Illustration'), 'SEMI_REAL': tr('セミリアル', 'Semi-real'), 'REAL': tr('リアル', 'Real')};

/// 投稿フォームの 1 枚。新しく選んだ画像か、投稿済みの画像の URL
/// 投稿フォームへ引き継ぐ生成結果
class GenerationPrefill {
  const GenerationPrefill({
    required this.imageUrl,
    required this.prompt,
    required this.negativePrompt,
    required this.seed,
    required this.steps,
    required this.sampler,
    required this.modelName,
    this.postModelId,
  });

  final String imageUrl;
  final String prompt;
  final String negativePrompt;
  final String seed;
  final String steps;
  final String sampler;
  final String modelName;

  /// 投稿の「使用AI」に対応するモデルの ID（サーバーが紐づけ・名前で探したもの）
  final String? postModelId;
}

class PostImage {
  PostImage.local(EncodedImage this.encoded, {this.generationNanoid}) : url = null;

  PostImage.remote(String this.url)
      : encoded = null,
        generationNanoid = null;

  final EncodedImage? encoded;
  final String? url;

  /// 生成履歴から選んだ画像の nanoid（投稿したら作品とつなぐ）
  final String? generationNanoid;

  /// 並べ替えの目印
  late final Object key = Object();
}

class ThemeOption {
  const ThemeOption(this.id, this.title, this.dateText);

  final String id;
  final String title;
  final String dateText;
}

class NamedOption {
  const NamedOption(this.id, this.name);

  final String id;
  final String name;
}

/// 比べるためにモデル名を整える（Web の toComparableModelName と同じ規則。
/// 「Krea2」で「Krea 2」が見つかるように、大文字小文字・全角半角・空白・記号の違いを無視する）
String comparableModelName(String text) {
  final half = text.replaceAllMapped(RegExp('[\uFF01-\uFF5E]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0)).replaceAll('\u3000', ' ');
  return half.toLowerCase().replaceAll(RegExp(r'[\s\-_.・()（）]'), '');
}

/// モデルを名前順に並べ、検索語で絞り込む（Web の filterAiModels）
List<NamedOption> filterAiModels(List<NamedOption> models, String term) {
  final t = comparableModelName(term);
  return [...models]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()))
    ..retainWhere((m) => comparableModelName(m.name).contains(t));
}

/// 入れた名前を新しいモデルとして足せるか（空でなく、表記ゆれを除いて同じ名前のモデルが一覧にない。Web の canAddAiModel）
bool canAddAiModel(List<NamedOption> models, String name) {
  final t = comparableModelName(name.trim());
  if (t.isEmpty) return false;
  return !models.any((m) => comparableModelName(m.name) == t);
}

class PostOptions {
  const PostOptions({required this.albums, required this.models, required this.themes, required this.recentTags, this.events = const []});

  final List<NamedOption> albums;
  final List<NamedOption> models;
  final List<ThemeOption> themes;
  final List<String> recentTags;

  /// 今日以降に終わる運営のイベント（Web の投稿フォームの appEvents と同じ）
  final List<PostEvent> events;
}

/// フォームの入力
class PostDraft {
  String title = '';
  String caption = '';
  List<String> tags = [];
  String accessType = 'PUBLIC';
  String imageStyle = 'ILLUSTRATION';

  /// アプリからは全年齢のみ。編集では元の値を変えない
  String rating = 'G';
  String? albumId;
  String? modelId;
  String? themeId;
  String? relatedUrl;
  DateTime? reservedAt;
  bool isCommentEditable = true;
  bool isTagEditable = true;
  bool publishParams = true;
  bool isBotGradingEnabled = true;
  bool isPromotion = false;
  String prompt = '';
  String negativePrompt = '';
  String seed = '';
  String sampler = '';
  String steps = '';
  String modelName = '';
  String modelHash = '';
  String? pngInfo;

  /// 本文（小説・コラム）
  String workType = 'WORK';
  String body = '';
}

/// 編集のときだけ使う元の値
class EditingWork {
  EditingWork(this.json);

  final Map<String, dynamic> json;

  String get id => json.str('id');

  String? get mdUrl => json.strOrNull('mdUrl');

  List<String> get imageUrls => [
        if (json.strOrNull('imageURL') != null) json.str('imageURL'),
        ...json.list('subWorks').map((s) => s.str('imageUrl')).where((u) => u.isNotEmpty),
      ];
}

class PostApi {
  PostApi._();

  /// デバッグの dry run で最後に送るはずだった input
  static Map<String, dynamic>? lastDryRunInput;

  static Future<PostOptions> options() async {
    final now = DateTime.now();
    String day(DateTime d) => d.toIso8601String().split('T').first;
    final data = await Api.query(r'''
query AppPostOptions($startDate: String, $endDate: String) {
  viewer { id albums(offset: 0, limit: 128) { id title } recentlyUsedTags { id name } }
  aiModels(offset: 0, limit: 300, where: {}) { id name workModelId }
  dailyThemes(limit: 8, offset: 0, where: { startDate: $startDate, endDate: $endDate }) { id title dateText }
  appEvents(limit: 8, offset: 0, where: { endAt: $startDate }) { slug title description thumbnailImageUrl headerImageUrl tag startAt endAt }
}''', variables: {'startDate': day(now), 'endDate': day(now.add(const Duration(days: 7)))});
    final viewer = data.obj('viewer');
    return PostOptions(
      albums: (viewer?.list('albums') ?? const []).map((a) => NamedOption(a.str('id'), a.str('title'))).toList(),
      models: data
          .list('aiModels')
          .where((m) => m.strOrNull('workModelId') != null)
          .map((m) => NamedOption(m.str('workModelId'), m.str('name')))
          .toList(),
      themes: data.list('dailyThemes').map((t) => ThemeOption(t.str('id'), t.str('title'), t.str('dateText'))).toList(),
      recentTags: (viewer?.list('recentlyUsedTags') ?? const []).map((t) => t.str('name')).where((n) => n.isNotEmpty).toList(),
      events: data.list('appEvents').map(PostEvent.fromJson).where((e) => e.tag.isNotEmpty).toList(),
    );
  }

  /// 編集する作品を読む
  static Future<EditingWork?> loadForEdit(String id) async {
    final data = await Api.query(r'''
query AppWorkForEdit($id: ID!) {
  viewer { id user { id } }
  work(id: $id) {
    id title description type rating isSensitive isStoreSafe accessType promptAccessType style
    imageURL imageWidth imageHeight mdUrl url streamUid
    largeThumbnailImageURL largeThumbnailImageWidth largeThumbnailImageHeight
    smallThumbnailImageURL smallThumbnailImageWidth smallThumbnailImageHeight
    thumbnailImagePosition ogpThumbnailImageUrl
    enTitle enDescription relatedUrl tagNames createdAt
    workModelId model modelHash isTagEditable isCommentsEditable isPromotion
    isBotGradingPublic isBotGradingRankingEnabled
    prompt negativePrompt seed steps sampler strength noise pngInfo
    album { id } dailyTheme { id } subWorks { id imageUrl }
    moderatorReport { id status }
    user { id }
  }
}''', variables: {'id': id});
    final work = data.obj('work');
    if (work == null) return null;
    final viewerId = data.obj('viewer')?.obj('user')?.str('id');
    if (viewerId == null || work.obj('user')?.str('id') != viewerId) {
      throw ApiException(tr('自分の作品だけ編集できます', 'You can only edit your own works'));
    }
    // 編集画面には画像が出るので、アプリで出せない年齢区分（Android 版は全年齢以外・センシティブ）は開かない
    if (!StorePolicy.allowsRating(work.strOrNull('rating'), showR15: true) || (StorePolicy.strict && work.boolean('isSensitive'))) {
      throw ApiException(tr('この年齢種別の作品はアプリから編集できません', 'Works with this age rating can\'t be edited in the app'));
    }
    // Android 版はサーバーが安全と判定した作品だけ（画像が出るため）
    if (!StorePolicy.isStoreSafeWork(work)) {
      throw ApiException(tr('この作品はアプリから編集できません', 'This work can\'t be edited in the app'));
    }
    return EditingWork(work);
  }

  static PostDraft draftFrom(EditingWork e) {
    final w = e.json;
    final reservedSeconds = w.integer('createdAt');
    final reserved = DateTime.fromMillisecondsSinceEpoch(reservedSeconds * 1000);
    return PostDraft()
      ..title = w.str('title')
      ..caption = w.str('description')
      ..tags = (w['tagNames'] as List? ?? const []).map((t) => t.toString()).toList()
      ..accessType = w.str('accessType', 'PUBLIC')
      ..imageStyle = w.str('style', 'ILLUSTRATION')
      ..rating = w.str('rating', 'G')
      ..albumId = w.obj('album')?.strOrNull('id')
      // モデルなしは 0 で返る。そのまま送ると「モデルが存在しません」になるので null にする
      ..modelId = w.str('workModelId', '0') == '0' ? null : w.str('workModelId')
      ..themeId = w.obj('dailyTheme')?.strOrNull('id')
      ..relatedUrl = w.strOrNull('relatedUrl')
      ..reservedAt = reserved.isAfter(DateTime.now()) ? reserved : null
      ..isCommentEditable = w.boolean('isCommentsEditable', true)
      ..isTagEditable = w.boolean('isTagEditable', true)
      ..publishParams = w.str('promptAccessType', 'PUBLIC') != 'PRIVATE'
      ..isPromotion = w.boolean('isPromotion')
      ..prompt = w.str('prompt')
      ..negativePrompt = w.str('negativePrompt')
      ..seed = w.str('seed')
      ..sampler = w.str('sampler')
      ..steps = w.str('steps')
      ..modelName = w.str('model')
      ..modelHash = w.str('modelHash')
      ..pngInfo = w.strOrNull('pngInfo')
      ..workType = w.str('type', 'WORK');
  }

  /// 自分の生成結果を nanoid で取る（Web の /new/image?generation= と同じ）
  static Future<GenerationPrefill?> generationResult(String nanoid) async {
    final data = await Api.query(r'''
query AppPostGenerationResult($where: ImageGenerationResultsWhereInput) {
  viewer {
    id
    imageGenerationResults(offset: 0, limit: 1, where: $where) {
      id nanoid status imageUrl prompt negativePrompt seed steps sampler
      model { id name }
      postModelId
    }
  }
}''', variables: {
      'where': {
        'nanoids': [nanoid],
      },
    });
    final results = data.obj('viewer')?.list('imageGenerationResults') ?? const [];
    if (results.isEmpty) return null;
    final r = results.first;
    final url = r.strOrNull('imageUrl');
    if (url == null || url.isEmpty) return null;
    final seed = r.number('seed', -1).round();
    return GenerationPrefill(
      imageUrl: url,
      prompt: r.str('prompt'),
      negativePrompt: r.str('negativePrompt'),
      seed: seed < 0 ? '' : '$seed',
      steps: r.integer('steps') > 0 ? '${r.integer('steps')}' : '',
      sampler: r.str('sampler'),
      modelName: r.obj('model')?.str('name') ?? '',
      postModelId: _orNull(r.str('postModelId')),
    );
  }

  static String? _orNull(String s) => s.trim().isEmpty ? null : s.trim();

  /// 画像・動画で共通の input（動画は video_post.dart で上書きする）
  static Map<String, dynamic> commonInput(PostDraft d) => _commonInput(d);

  static Map<String, dynamic> _commonInput(PostDraft d) => {
        'title': d.title.trim(),
        'entitle': '',
        'explanation': d.caption.trim(),
        'enExplanation': '',
        'rating': d.rating,
        'prompt': _orNull(d.prompt),
        'negativePrompt': _orNull(d.negativePrompt),
        'seed': _orNull(d.seed),
        'sampler': _orNull(d.sampler),
        'steps': _orNull(d.steps),
        'modelName': _orNull(d.modelName),
        'modelHash': _orNull(d.modelHash),
        'pngInfo': d.pngInfo,
        'imageStyle': d.imageStyle,
        'relatedUrl': d.relatedUrl ?? '',
        'tags': d.tags,
        'isTagEditable': d.isTagEditable,
        'isCommentEditable': d.isCommentEditable,
        'thumbnailPosition': 0,
        'modelId': d.modelId,
        'type': d.workType,
        'subjectId': d.themeId,
        'albumId': d.albumId,
        'isPromotion': d.isPromotion,
        // Web の toPostReservedAt はブラウザの時刻に 9 時間足した値を送る。サーバーが JST として読むので合わせる
        'reservedAt': d.reservedAt == null ? null : d.reservedAt!.millisecondsSinceEpoch + 3600000 * 9,
        'accessType': d.accessType,
        'accessGenerationType': d.publishParams ? 'PUBLIC' : 'PRIVATE',
        'videoUrl': null,
      };

  static List<String>? _validate(PostDraft d, List<PostImage> images) {
    if (d.title.trim().isEmpty) return [tr('タイトルを入力してください', 'Enter a title')];
    if (d.title.length > maxTitleLength) return [tr('タイトルは$maxTitleLength文字以内で入力してください', 'Title must be up to $maxTitleLength characters')];
    if (d.caption.length > maxCaptionLength) return [tr('キャプションは$maxCaptionLength文字以内で入力してください', 'Caption must be up to $maxCaptionLength characters')];
    if (images.isEmpty) return [d.workType == 'WORK' ? tr('画像を選択してください', 'Select an image') : tr('表紙の画像を選択してください', 'Select a cover image')];
    if (d.workType != 'WORK' && d.body.trim().isEmpty) return [tr('本文を入力してください', 'Enter the text')];
    if (d.rating == 'R18' || d.rating == 'R18G') return [tr('この年齢種別の作品はアプリから編集できません', 'Works with this age rating can\'t be edited in the app')];
    return null;
  }

  static String? validate(PostDraft d, List<PostImage> images) => _validate(d, images)?.first;

  static Future<Uint8List> _bytesOf(PostImage image) async {
    if (image.encoded != null) return image.encoded!.bytes;
    final res = await http.get(Uri.parse(image.url!)).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw ApiException(tr('画像を取得できませんでした', 'Couldn\'t load the image'));
    return res.bodyBytes;
  }

  /// 新規投稿。順にサムネイル → 本体をアップロードしてから作品を作る（Web の use-post-image-submit）
  static Future<String> create(
    PostDraft d,
    List<PostImage> images, {
    required void Function(double progress) onProgress,
    Future<void> Function(Duration wait)? delay,
  }) async {
    final token = await Uploader.token();
    final main = images.first.encoded!;
    onProgress(0.05);
    final small = await ImageTools.thumbnail(main.bytes, 400, 1200);
    final large = await ImageTools.thumbnail(main.bytes, 600, 1600);
    onProgress(0.15);
    final smallUrl = await Uploader.image(small.bytes, small.mime, token);
    final largeUrl = await Uploader.image(large.bytes, large.mime, token);
    onProgress(0.25);
    String? botImageUrl;
    if (d.isBotGradingEnabled) {
      final bot = await ImageTools.resizeJpeg(main.bytes, 400);
      botImageUrl = await Uploader.image(bot.bytes, bot.mime, token);
    }
    final imageUrls = <String>[];
    for (var i = 0; i < images.length; i++) {
      final e = images[i].encoded!;
      imageUrls.add(await Uploader.image(e.bytes, e.mime, token));
      onProgress(0.3 + 0.5 * (i + 1) / images.length);
    }
    String? mdUrl;
    if (d.workType != 'WORK') mdUrl = await Uploader.text(d.body, 'md', token);

    final hash = ImageTools.sha256OfDataUrl(main.bytes, main.mime);
    final input = {
      ..._commonInput(d),
      'mainImageSha256': hash,
      'imageUrls': imageUrls,
      'imageWidth': main.width,
      'imageHeight': main.height,
      'smallThumbnailImageURL': smallUrl,
      'smallThumbnailImageWidth': small.width,
      'smallThumbnailImageHeight': small.height,
      'largeThumbnailImageURL': largeUrl,
      'largeThumbnailImageWidth': large.width,
      'largeThumbnailImageHeight': large.height,
      'ogpImageUrl': null,
      if (mdUrl != null) 'mdUrl': mdUrl,
      'isBotGradingEnabled': d.isBotGradingEnabled,
      'isBotGradingPublic': d.isBotGradingEnabled,
      'isBotGradingRankingEnabled': d.isBotGradingEnabled,
      'botPersonality': 'pictor_chan',
      'botGradingType': 'COMMENT_AND_SCORE',
      if (botImageUrl != null) 'botGradingImageUrl': botImageUrl,
    };
    onProgress(0.85);
    if (postDryRun) {
      lastDryRunInput = input;
      if (kDebugMode) debugPrint('[post dry run] ${jsonEncode(input)}');
      onProgress(1);
      return 'dry-run';
    }
    final wait = delay ?? Future<void>.delayed;
    final id = await _createWithRetry(input, hash, wait, onProgress);
    await linkWorkToGenerations(id, [for (final image in images) if (image.generationNanoid != null) image.generationNanoid!]);
    return id;
  }

  /// 投稿した作品と生成画像をつなぐ（生成履歴の「投稿済み」の印。Web の linkWorkToGenerations と同じ）。
  /// 失敗しても投稿には関係ないので、何もしない
  static Future<void> linkWorkToGenerations(String workId, List<String> generationNanoids) async {
    if (generationNanoids.isEmpty || workId == 'dry-run') return;
    try {
      await Api.mutate(
        r'mutation AppLinkWorkToGenerations($workId: ID!, $generationNanoids: [String!]!) { linkWorkToGenerations(workId: $workId, generationNanoids: $generationNanoids) }',
        variables: {'workId': workId, 'generationNanoids': generationNanoids},
      );
    } on ApiException {
      // 印が付かないだけ
    }
  }

  static Future<String> createWithRetry(Map<String, dynamic> input, String hash, Future<void> Function(Duration) wait, void Function(double) onProgress) =>
      _createWithRetry(input, hash, wait, onProgress);

  /// 端末とサーバーの時計のずれの許容（秒）
  static const clockSkewSeconds = 120;

  /// 再試行で同じ画像の作品が見つかったとき、それを今回の投稿とみなしてよいか（Web の use-post-image-submit と同じ）。
  /// 他人の作品は今回の投稿ではない。自分の作品でも、投稿を始める前からある作品（コラムの表紙に同じ画像を使った等）は今回の投稿ではない
  static bool isThisPostsWork({required String? existingUserId, required String? viewerId, required int createdAt, required int startedAt}) =>
      existingUserId != null && existingUserId == viewerId && createdAt >= startedAt - clockSkewSeconds;

  /// 作品の作成だけやり直す。前回の要求が届いていたときは二重に作らない（Web と同じ）
  static Future<String> _createWithRetry(
    Map<String, dynamic> input,
    String hash,
    Future<void> Function(Duration) wait,
    void Function(double) onProgress,
  ) async {
    const maxRetries = 3;
    // 投稿を始めた時刻（秒）。再試行で見つかった作品が今回の投稿かを見分ける
    final startedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    ApiException? last;
    for (var retry = 0; retry <= maxRetries; retry++) {
      try {
        if (retry > 0) {
          await wait(Duration(seconds: 1 << (retry - 1)));
          final data = await Api.query(r'''
query AppWorkByImageHash($imageHash: String!) {
  viewer { id user { id } }
  workByImageHash(imageHash: $imageHash) { id createdAt user { id } }
}''', variables: {'imageHash': hash});
          final existing = data.obj('workByImageHash');
          final viewerId = data.obj('viewer')?.obj('user')?.str('id');
          if (existing != null && isThisPostsWork(existingUserId: existing.obj('user')?.str('id'), viewerId: viewerId, createdAt: existing.integer('createdAt'), startedAt: startedAt)) return existing.str('id');
        }
        final data = await Api.mutate(
          r'mutation AppCreateWork($input: CreateWorkInput!) { createWork(input: $input) { id } }',
          variables: {'input': input},
        );
        onProgress(1);
        return data.obj('createWork')!.str('id');
      } on ApiException catch (e) {
        last = e;
      }
    }
    throw last!;
  }

  /// 更新。投稿済みの画像はそのまま使い、新しい画像だけアップロードする（Web の use-edit-image-submit）
  static Future<String> update(
    EditingWork e,
    PostDraft d,
    List<PostImage> images, {
    required void Function(double progress) onProgress,
  }) async {
    final w = e.json;
    final token = await Uploader.token();
    final mainUnchanged = images.first.url != null && images.first.url == w.strOrNull('imageURL');
    var smallUrl = w.str('smallThumbnailImageURL');
    var smallW = w.integer('smallThumbnailImageWidth');
    var smallH = w.integer('smallThumbnailImageHeight');
    var largeUrl = w.str('largeThumbnailImageURL');
    var largeW = w.integer('largeThumbnailImageWidth');
    var largeH = w.integer('largeThumbnailImageHeight');
    var imageW = w.integer('imageWidth');
    var imageH = w.integer('imageHeight');
    String hash;
    onProgress(0.1);
    if (mainUnchanged) {
      hash = ImageTools.sha256OfText(images.first.url!);
    } else {
      final bytes = await _bytesOf(images.first);
      final small = await ImageTools.thumbnail(bytes, 400, 1200);
      final large = await ImageTools.thumbnail(bytes, 600, 1600);
      smallUrl = await Uploader.image(small.bytes, small.mime, token);
      largeUrl = await Uploader.image(large.bytes, large.mime, token);
      smallW = small.width;
      smallH = small.height;
      largeW = large.width;
      largeH = large.height;
      (imageW, imageH) = await ImageTools.sizeOf(bytes);
      hash = images.first.encoded != null ? ImageTools.sha256OfDataUrl(bytes, images.first.encoded!.mime) : ImageTools.sha256OfText(images.first.url!);
    }
    onProgress(0.3);
    final urls = <String>[];
    for (var i = 0; i < images.length; i++) {
      final image = images[i];
      urls.add(image.url ?? await Uploader.image(image.encoded!.bytes, image.encoded!.mime, token));
      onProgress(0.3 + 0.5 * (i + 1) / images.length);
    }
    if (d.workType != 'WORK' && d.body.trim().isNotEmpty) {
      await Uploader.text(d.body, 'md', token, existingUrl: e.mdUrl);
    }
    final input = {
      ..._commonInput(d),
      'id': e.id,
      'entitle': w.str('enTitle'),
      'enExplanation': w.str('enDescription'),
      'mainImageSha256': hash,
      'imageUrls': urls,
      'imageWidth': imageW,
      'imageHeight': imageH,
      'smallThumbnailImageURL': smallUrl,
      'smallThumbnailImageWidth': smallW,
      'smallThumbnailImageHeight': smallH,
      'largeThumbnailImageURL': largeUrl,
      'largeThumbnailImageWidth': largeW,
      'largeThumbnailImageHeight': largeH,
      'thumbnailPosition': mainUnchanged ? w.number('thumbnailImagePosition') : 0,
      'ogpImageUrl': w.strOrNull('ogpThumbnailImageUrl'),
      'isBotGradingPublic': w.boolean('isBotGradingPublic'),
      'isBotGradingRankingEnabled': w.boolean('isBotGradingRankingEnabled'),
      // 修正依頼が来ている作品は、保存すると運営に修正完了が伝わる（Web と同じ）
      if (w.obj('moderatorReport')?.str('status') == 'UNHANDLED') 'correctionMessage': 'アプリから修正しました',
    };
    onProgress(0.85);
    if (postDryRun) {
      lastDryRunInput = input;
      if (kDebugMode) debugPrint('[post dry run] ${jsonEncode(input)}');
      onProgress(1);
      return e.id;
    }
    final data = await Api.mutate(
      r'mutation AppUpdateWork($input: UpdateWorkInput!) { updateWork(input: $input) { id } }',
      variables: {'input': input},
    );
    onProgress(1);
    return data.obj('updateWork')!.str('id');
  }

  /// プロンプトからのおすすめタグ（Web の投稿フォームの recommendedTagsFromPrompts）
  static Future<List<String>> recommendedTags(String prompts) async {
    if (prompts.trim().isEmpty) return const [];
    final data = await Api.query(
      r'query AppRecommendedTagsFromPrompts($prompts: String!) { recommendedTagsFromPrompts(prompts: $prompts) { id name } }',
      variables: {'prompts': prompts},
      cacheFor: const Duration(minutes: 10),
    );
    return data.list('recommendedTagsFromPrompts').map((t) => t.str('name')).where((n) => n.isNotEmpty).toList();
  }

  /// 一覧にないモデルを足す（Web の post-form-item-model の createAiModel。同じ名前のモデルがあればそれが返る）
  static Future<NamedOption> createAiModel(String name) async {
    if (postDryRun) return NamedOption('dry-run-$name', name);
    final data = await Api.mutate(
      r'mutation AppCreateAiModel($input: CreateAiModelInput!) { createAiModel(input: $input) { id name workModelId } }',
      variables: {
        'input': {'name': name},
      },
    );
    final m = data.obj('createAiModel');
    final id = m?.strOrNull('workModelId');
    if (m == null || id == null) throw ApiException(tr('モデルを追加できませんでした', 'Could not add the model'));
    return NamedOption(id, m.str('name'));
  }

  static Future<void> delete(String id) async {
    await Api.mutate(
      r'mutation AppDeleteWork($input: DeleteWorkInput!) { deleteWork(input: $input) { id } }',
      variables: {
        'input': {'workId': id},
      },
    );
  }
}
