import 'dart:math';

import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:aipictors/v2/core/paged.dart';
import 'package:aipictors/v2/core/sensitive_tags.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/explore/video_search_config.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:aipictors/v2/widgets/work_grid.dart';
import 'package:flutter/material.dart';

const _worksQuery = '''
query AppVideoSearchWorks(\$offset: Int!, \$limit: Int!, \$where: WorksWhereInput!) {
  works(offset: \$offset, limit: \$limit, where: \$where) {
    $workCardFields
  }
}''';

/// 入口: 人気の動画のタグ（直近 1 か月の全年齢の動画から拾う）と動画をつくった AI の一覧
const _entryQuery = '''
query AppVideoSearchEntry(\$tagSourceWhere: WorksWhereInput!, \$withModels: Boolean!) {
  tagSource: works(offset: 0, limit: 80, where: \$tagSourceWhere) {
    id
    tagNames
  }
  aiModels(offset: 0, limit: 400, where: {}) @include(if: \$withModels) {
    id
    name
    workModelId
  }
}''';

class _Entry {
  const _Entry({this.tags = const [], this.toolModelIds = const {}});

  final List<String> tags;
  final Map<String, List<String>> toolModelIds;
}

Future<_Entry> _loadEntry() async {
  // Android 版は AI の種類で絞る欄を出さない（生成への誘導にしない）のでモデルの一覧も取らない
  final withModels = StorePolicy.allowsGeneration;
  final data = await Api.query(_entryQuery, variables: {
    'withModels': withModels,
    'tagSourceWhere': {
      'workType': 'VIDEO',
      'ratings': const ['G'],
      'orderBy': 'LIKES_COUNT',
      'sort': 'DESC',
      'createdAtAfter': videoPeriodStartIso(VideoPeriod.month),
    },
  }, cacheFor: const Duration(minutes: 10));
  final tags = collectVideoTags([
    for (final w in data.list('tagSource')) [for (final t in (w['tagNames'] as List? ?? const [])) t.toString()],
  ], limit: 40).where((t) => isAllAgesEntryTag(t) && !SensitiveTags.isBlocked(t)).toList();
  final models = [
    for (final m in data.list('aiModels')) (name: m.str('name'), workModelId: m.strOrNull('workModelId')),
  ];
  return _Entry(tags: tags, toolModelIds: toVideoToolModelIds(models));
}

/// 動画を探す（Web の /videos）。キーワード・人気のタグ・つくった AI・並び順・期間・長さで絞る
class VideoSearchScreen extends StatefulWidget {
  const VideoSearchScreen({super.key, this.query = '', this.tag = '', this.tool, this.sort, this.period, this.length});

  final String query;
  final String tag;
  final String? tool;
  final String? sort;
  final String? period;
  final String? length;

  @override
  State<VideoSearchScreen> createState() => _VideoSearchScreenState();
}

class _VideoSearchScreenState extends State<VideoSearchScreen> {
  late final TextEditingController _text = TextEditingController(text: _clean(widget.query));
  late String _q = _clean(widget.query);
  late String _tag = _clean(widget.tag);
  late String? _tool = StorePolicy.allowsGeneration ? videoToolById(widget.tool)?.id : null;
  late VideoSort _sort = parseVideoSort(widget.sort);
  late VideoPeriod _period = parseVideoPeriod(widget.period);
  late VideoLength _length = parseVideoLength(widget.length);

  late final Future<_Entry> _entryFuture = _loadEntry().catchError((_) => const _Entry());
  _Entry _entry = const _Entry();
  List<String> _shownTags = const [];
  late final Future<void> _ready;
  late PagedController<WorkSummary> _c;

  static String _clean(String v) => v.trim().replaceFirst(RegExp(r'^[#＃]+'), '');

  @override
  void initState() {
    super.initState();
    // AI の絞り込み（URL の tool、検索語が AI の名前だけ）は入口のモデル一覧が要るので、最初の取得だけ入口を待つ
    final needsEntry = _tool != null || (StorePolicy.allowsGeneration && findVideoToolByQuery(_q) != null);
    _ready = _entryFuture.then((e) {
      if (!mounted) return;
      setState(() {
        _entry = e;
        _shuffleTags();
        _resolveToolQuery();
      });
    });
    _c = _make(wait: needsEntry ? _ready : null);
    if (!needsEntry) _ready.catchError((_) {});
  }

  void _shuffleTags() {
    final pool = _entry.tags.where((t) => t != _tag).toList()..shuffle(Random());
    _shownTags = pool.take(12).toList();
  }

  /// 検索欄に AI の名前だけが入っていて、その AI の動画があれば AI の絞り込みにする（Web と同じ）
  void _resolveToolQuery() {
    final byName = StorePolicy.allowsGeneration && _tool == null ? findVideoToolByQuery(_q) : null;
    if (byName != null && _entry.toolModelIds.containsKey(byName.id)) {
      _tool = byName.id;
      _q = '';
      _text.text = '';
    }
  }

  PagedController<WorkSummary> _make({Future<void>? wait}) {
    return PagedController(
      pageSize: videoSearchPerPage,
      idOf: (w) => w.id,
      fetch: (offset, limit) async {
        if (wait != null) await wait;
        if (offset >= (videoSearchMaxPage + 1) * videoSearchPerPage) return const [];
        final tool = _tool;
        final modelIds = tool == null ? null : _entry.toolModelIds[tool];
        // 選んだ AI に合うモデルがまだなければ 0 本
        if (tool != null && modelIds == null) return const [];
        final where = toVideoWorksWhere(q: _q, tag: _tag, modelIds: modelIds, sort: _sort, period: _period, length: _length);
        final data = await Api.query(_worksQuery, variables: {'offset': offset, 'limit': limit, 'where': where}, cacheFor: const Duration(minutes: 3));
        return WorkSummary.listFrom(data.list('works'));
      },
    );
  }

  void _reload() {
    setState(() {
      _c.dispose();
      _c = _make();
    });
  }

  Future<void> _applyQuery(String raw) async {
    var q = _clean(raw);
    if (q.length > videoQueryMaxLength) q = q.substring(0, videoQueryMaxLength);
    _q = q;
    if (StorePolicy.allowsGeneration && _tool == null && findVideoToolByQuery(q) != null) await _ready;
    if (!mounted) return;
    _resolveToolQuery();
    _reload();
  }

  void _set({String? tag, bool clearTag = false, String? tool, bool clearTool = false, VideoSort? sort, VideoPeriod? period, VideoLength? length}) {
    _tag = clearTag ? '' : (tag ?? _tag);
    _tool = clearTool ? null : (tool ?? _tool);
    _sort = sort ?? _sort;
    _period = period ?? _period;
    _length = length ?? _length;
    _shuffleTags();
    _reload();
  }

  @override
  void dispose() {
    _text.dispose();
    _c.dispose();
    super.dispose();
  }

  Widget _row(List<Widget> chips) => SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Ds.s16),
          itemCount: chips.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (_, i) => Center(child: chips[i]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tools = StorePolicy.allowsGeneration ? [for (final t in videoTools) if (_entry.toolModelIds.containsKey(t.id)) t] : const <VideoTool>[];
    return Scaffold(
      appBar: AppBar(title: Text(tr('動画を探す', 'Find videos'), style: const TextStyle(fontWeight: FontWeight.w800))),
      body: AppRefresh(
        onRefresh: _c.refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Ds.s16, Ds.s8, Ds.s16, Ds.s8),
                child: ContentWidth(
                  child: TextField(
                    controller: _text,
                    textInputAction: TextInputAction.search,
                    maxLength: videoQueryMaxLength,
                    buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                    decoration: InputDecoration(
                      hintText: tr('題名・タグ・説明で探す', 'Search titles, tags and descriptions'),
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _text.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _text.clear();
                                _applyQuery('');
                              },
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _applyQuery,
                  ),
                ),
              ),
            ),
            if (_tag.isNotEmpty || _shownTags.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Ds.s8),
                  child: _row([
                    if (_tag.isNotEmpty) AppChip('#$_tag', selected: true, icon: Icons.close_rounded, onTap: () => _set(clearTag: true)),
                    for (final t in _shownTags) AppChip('#$t', onTap: () => _set(tag: t)),
                    if (_shownTags.length > 1) AppChip(tr('入れ替え', 'Shuffle'), icon: Icons.shuffle_rounded, onTap: () => setState(_shuffleTags)),
                  ]),
                ),
              ),
            if (tools.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Ds.s8),
                  child: _row([
                    AppChip(tr('すべての AI', 'Any AI'), selected: _tool == null, onTap: () => _set(clearTool: true)),
                    for (final t in tools) AppChip(t.label, selected: _tool == t.id, onTap: () => _set(tool: t.id)),
                  ]),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Ds.s8),
                child: _row([for (final s in VideoSort.values) AppChip(s.label, selected: _sort == s, onTap: () => _set(sort: s))]),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Ds.s8),
                child: _row([for (final p in VideoPeriod.values) AppChip(p.label, selected: _period == p, onTap: () => _set(period: p))]),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Ds.s8),
                child: _row([for (final l in VideoLength.values) AppChip(l.label, selected: _length == l, onTap: () => _set(length: l))]),
              ),
            ),
            SliverPagedWorks(
              key: ObjectKey(_c),
              controller: _c,
              emptyTitle: tr('条件に合う動画がありません', 'No videos match'),
              emptyMessage: tr('キーワードや条件をゆるめてみてください', 'Try loosening the keyword or filters'),
              emptyIcon: Icons.play_circle_outline_rounded,
            ),
            const SliverToBoxAdapter(child: SizedBox(height: Ds.s32)),
          ],
        ),
      ),
    );
  }
}
