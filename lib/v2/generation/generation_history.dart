import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/nav.dart';
import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_controller.dart';
import 'package:aipictors/v2/generation/generation_retention.dart';
import 'package:aipictors/v2/generation/result_viewer.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:aipictors/v2/notifications/push.dart';

/// 生成履歴（生成中のカード＋結果の一覧）
class GenerationHistory extends StatefulWidget {
  const GenerationHistory({super.key, required this.controller, required this.onReuse, this.bottomPadding = 24});

  final GenController controller;

  /// 「この設定で再生成」
  final ValueChanged<GenResult> onReuse;
  final double bottomPadding;

  @override
  State<GenerationHistory> createState() => _GenerationHistoryState();
}

class _GenerationHistoryState extends State<GenerationHistory> {
  final _scroll = ScrollController();

  GenController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 800) c.loadMoreHistory();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final width = constraints.maxWidth;
          final columns = width >= 1000
              ? 5
              : width >= 700
              ? 4
              : width >= 480
              ? 3
              : 2;
          final busy = [for (var i = 0; i < c.sendingCount; i++) null, ...c.running];
          final isEmpty = busy.isEmpty && c.results.isEmpty;
          return RefreshIndicator.adaptive(
            onRefresh: c.refreshAll,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _HistoryFilterBar(controller: c)),
                // 生成中は「アプリを閉じても続く・終わったら通知」を出す（待たずに閉じてよいと分かるように）
                if (busy.isNotEmpty) const SliverToBoxAdapter(child: _KeepsRunningHint()),
                if (c.historyOldestFirst)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      child: Text(tr('古い順に表示しています（生成中の分は新しい順に戻すと出ます）', 'Showing oldest first (running images appear in newest-first order)'), style: TextStyle(color: context.muted, fontSize: 11.5)),
                    ),
                  ),
                if (c.historyLoading && isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.all(12),
                    sliver: SliverMasonryGrid.count(
                      crossAxisCount: columns,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childCount: 8,
                      itemBuilder: (_, i) => Skeleton(height: i.isEven ? 220 : 170, radius: 16),
                    ),
                  )
                else if (c.historyError != null && isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: StateView.error(c.historyError!, onRetry: c.refreshHistory))
                else if (isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: c.hasHistoryFilter
                        ? StateView(icon: Icons.filter_alt_off_rounded, title: tr('条件に合う画像はありません', 'No matching images'), message: tr('絞り込みを変えてみてください', 'Try changing the filters'))
                        : StateView(icon: Icons.photo_library_outlined, title: tr('まだ生成した画像はありません', 'No generated images yet'), message: tr('「つくる」からプロンプトを書いて、最初の 1 枚を生成してみましょう', 'Write a prompt in “Create” and generate your first image')),
                  )
                else ...[
                  if (busy.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      sliver: SliverMasonryGrid.count(
                        crossAxisCount: columns,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childCount: busy.length,
                        itemBuilder: (context, i) {
                          final t = busy[i];
                          if (t == null) return const GeneratingCard(task: null, progress: null);
                          if (t.isError) return _ErrorCard(task: t, onReuse: () => widget.onReuse(t));
                          return GeneratingCard(task: t, progress: t.nanoid == null ? null : c.progress[t.nanoid]);
                        },
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    sliver: SliverMasonryGrid.count(
                      crossAxisCount: columns,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childCount: c.results.length,
                      itemBuilder: (context, i) {
                        final r = c.results[i];
                        return ResultTile(
                          result: r,
                          postedWorkId: c.postedWorks[r.nanoid],
                          // プランが読めてから出す（読み込み前に有料の人へ「あと◯日」を出さない）
                          retentionPlan: c.viewer == null ? null : GenRetention.toPlan(c.viewer!.passType),
                          onTap: () => openResultViewer(context, controller: c, initialIndex: i, onReuse: widget.onReuse),
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(top: 16, bottom: widget.bottomPadding),
                      child: Center(
                        child: c.historyLoadingMore
                            ? const CircularProgressIndicator.adaptive()
                            : c.historyError != null
                            ? TextButton.icon(onPressed: c.loadMoreHistory, icon: const Icon(Icons.refresh_rounded), label: Text(tr('続きを読み込む', 'Load more')))
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 生成済みの画像のタイル
/// 履歴の絞り込み（お気に入り度・保護中・日付）
class _KeepsRunningHint extends StatefulWidget {
  const _KeepsRunningHint();

  @override
  State<_KeepsRunningHint> createState() => _KeepsRunningHintState();
}

class _KeepsRunningHintState extends State<_KeepsRunningHint> {
  bool? _pushOn;

  @override
  void initState() {
    super.initState();
    Push.isEnabled().then((v) {
      if (mounted) setState(() => _pushOn = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final on = _pushOn ?? true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: context.cs.primary.withValues(alpha: context.isDark ? 0.14 : 0.07), borderRadius: Ds.br(12)),
        child: Row(children: [
          Icon(on ? Icons.notifications_active_outlined : Icons.phone_iphone_rounded, size: 18, color: context.cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              on
                  ? tr('アプリを閉じても生成は続きます。終わったら通知でお知らせします', 'Generation keeps running even if you close the app. We will notify you when it is done.')
                  : tr('アプリを閉じても生成は続きます', 'Generation keeps running even if you close the app'),
              style: const TextStyle(fontSize: 12, height: 1.4),
            ),
          ),
          if (_pushOn == false)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () async {
                final ok = await Push.enableWithFeedback(context);
                if (mounted) setState(() => _pushOn = ok);
              },
              child: Text(tr('終わったら通知', 'Notify me'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ),
        ]),
      ),
    );
  }
}

class _HistoryFilterBar extends StatelessWidget {
  const _HistoryFilterBar({required this.controller});

  final GenController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final date = c.historyDate;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        children: [
          FilterChip(
            label: Text(c.historyMinRating > 0 ? tr('★${c.historyMinRating} 以上', '★${c.historyMinRating}+') : tr('お気に入り', 'Favorites')),
            selected: c.historyMinRating > 0,
            onSelected: (_) => c.setHistoryFilter(minRating: c.historyMinRating >= 5 ? 0 : c.historyMinRating + 1),
          ),
          const SizedBox(width: 8),
          FilterChip(
            avatar: const Icon(Icons.arrow_upward_rounded, size: 16),
            label: Text(tr('古い順', 'Oldest first')),
            selected: c.historyOldestFirst,
            onSelected: (v) => c.setHistoryFilter(oldestFirst: v),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: Text(tr('保護中', 'Protected')),
            selected: c.historyProtectedOnly,
            onSelected: (v) => c.setHistoryFilter(protectedOnly: v),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: Text(date ?? tr('日付', 'Date')),
            selected: date != null,
            onSelected: (_) async {
              if (date != null) {
                c.setHistoryFilter(clearDate: true);
                return;
              }
              final now = DateTime.now();
              final picked = await showDatePicker(context: context, firstDate: DateTime(2023), lastDate: now, initialDate: now);
              if (picked == null) return;
              String two(int v) => v.toString().padLeft(2, '0');
              c.setHistoryFilter(date: '${picked.year}-${two(picked.month)}-${two(picked.day)}');
            },
          ),
        ],
      ),
    );
  }
}

class ResultTile extends StatelessWidget {
  const ResultTile({super.key, required this.result, required this.onTap, this.height, this.hero = true, this.retentionPlan, this.postedWorkId});

  final GenResult result;
  final VoidCallback onTap;
  final double? height;

  /// 同じ結果が 1 画面に 2 つ出る場所（生成タブの最近の結果）では false にする
  final bool hero;

  /// 保存期限の印を出すときの今のプラン（FREE / LITE / STANDARD / PREMIUM）。null は出さない
  final String? retentionPlan;

  /// 投稿済みの作品の ID（あれば「投稿済み」の印を出す。押すと作品を開く）
  final String? postedWorkId;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final plan = retentionPlan;
    final retention = plan == null || !r.isDone
        ? const RetentionState(RetentionKind.kept)
        : GenRetention.state(completedAt: r.completedAt, isProtected: r.isProtected, plan: plan, nowSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000);
    void openRetention() => showRetentionSheet(context, completedAt: r.completedAt, currentPlan: plan, restorePlan: retention.restorePlan);
    // 画像は消えたが生成情報は残っている
    if (retention.kind == RetentionKind.deleted && (r.imageUrl == null || r.imageUrl!.isEmpty)) {
      final card = RetentionInfoOnlyCard(onTap: openRetention);
      return height != null ? SizedBox(height: height, child: card) : AspectRatio(aspectRatio: 1, child: card);
    }
    final thumbnail = AppImage(r.thumbnailUrl ?? r.imageUrl, memCacheWidth: 500);
    Widget picture = hero ? Hero(tag: 'gen-${r.id}', child: thumbnail) : thumbnail;
    if (retention.isExpired) {
      // 期限切れはグレーにして、押しても開かない（プランの案内を重ねる）
      picture = Opacity(
        opacity: 0.7,
        child: ColorFiltered(colorFilter: const ColorFilter.matrix(<double>[0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]), child: picture),
      );
    }
    final image = Stack(
      fit: StackFit.expand,
      children: [
        picture,
        Positioned(
          left: 6,
          top: 6,
          child: Wrap(
            spacing: 4,
            children: [
              if (r.isHighRes) Badge2(tr('高解像度', 'High-res'), color: const Color(0xCCE2A21B)),
              if (r.isProtected) Badge2(tr('保護', 'Protected'), icon: Icons.shield_rounded),
            ],
          ),
        ),
        if (r.rating > 0) Positioned(right: 6, bottom: 6, child: Badge2('${r.rating}', icon: Icons.star_rounded)),
        if (postedWorkId != null)
          Positioned(
            left: 6,
            bottom: 6,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Nav.work(context, postedWorkId!),
              child: Badge2(tr('投稿済み', 'Posted'), icon: Icons.check_circle_rounded, color: const Color(0xE6059669)),
            ),
          ),
        if (retention.isExpired) RetentionExpiredOverlay(daysLeft: retention.kind == RetentionKind.expired ? retention.daysLeft : 0, restorePlan: retention.restorePlan, onTap: openRetention),
        if (retention.kind == RetentionKind.expiring) Positioned(right: 6, top: 6, child: RetentionExpiringChip(daysLeft: retention.daysLeft, onTap: openRetention)),
      ],
    );
    return Pressable(
      // 上のプランで戻せるものは押してもプランの案内だけ。戻せないもの（最上位のプラン）は開いて保護できる
      onTap: retention.lockedByPlan ? openRetention : onTap,
      scale: 0.97,
      child: ClipRRect(
        borderRadius: Ds.br(16),
        child: height != null ? SizedBox(height: height, child: image) : AspectRatio(aspectRatio: r.aspect.clamp(0.4, 2.5), child: image),
      ),
    );
  }
}

/// 生成中のカード（虹色の枠・途中経過の画像・進み具合）
class GeneratingCard extends StatefulWidget {
  const GeneratingCard({super.key, required this.task, required this.progress, this.height});

  /// null は送信中
  final GenResult? task;
  final GenProgress? progress;
  final double? height;

  @override
  State<GeneratingCard> createState() => _GeneratingCardState();
}

class _GeneratingCardState extends State<GeneratingCard> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
  final DateTime _started = DateTime.now();
  String? _previewSrc;
  Uint8List? _previewBytes;

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  Uint8List? _decodePreview(String? src) {
    if (src == null) return _previewBytes;
    if (src == _previewSrc) return _previewBytes;
    final comma = src.indexOf(',');
    if (comma < 0) return _previewBytes;
    try {
      _previewBytes = base64Decode(src.substring(comma + 1));
      _previewSrc = src;
    } catch (_) {}
    return _previewBytes;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final p = widget.progress;
    final aspect = (t?.aspect ?? 2 / 3).clamp(0.4, 2.5);
    final preview = _decodePreview(p?.preview);

    // 途中経過が取れないときは予想秒数から目安を出す
    double? value;
    String label;
    if (t == null) {
      value = 0.04;
      label = tr('送信中…', 'Sending…');
    } else if (t.status == 'RESERVED') {
      value = 0.02;
      label = tr('予約済み・順番を待っています', 'Queued, waiting for its turn');
    } else if (p != null && p.state == 'active') {
      value = math.max(0.05, p.progress);
      label = tr('生成中 ${(value * 100).round()}%', 'Generating ${(value * 100).round()}%');
    } else if (p != null && p.state == 'completed') {
      value = 1;
      label = tr('仕上げ中…', 'Finishing…');
    } else if (p != null && p.state == 'queued') {
      value = 0.03;
      label = p.queuePosition != null ? tr('順番待ち（${p.queuePosition}番目）', 'In queue (#${p.queuePosition})') : tr('順番待ち', 'In queue');
    } else if (t.status == 'PENDING') {
      // まだ GPU に届いていない（混み具合の待ち）
      value = null;
      label = tr('順番を待っています', 'Waiting for its turn');
    } else {
      final est = (t.estimatedSeconds ?? 0) > 0 ? t.estimatedSeconds! : 25;
      final elapsed = DateTime.now().difference(_started).inSeconds;
      value = (elapsed / est).clamp(0.03, 0.9);
      label = tr('生成を準備しています', 'Preparing');
    }
    final count = t?.count ?? 1;

    final card = AnimatedBuilder(
      animation: _spin,
      builder: (context, child) => Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          borderRadius: Ds.br(18),
          gradient: SweepGradient(
            transform: GradientRotation(_spin.value * 2 * math.pi),
            colors: const [Color(0xFF0170C8), Color(0xFF6D5DF6), Color(0xFFFF5C8A), Color(0xFFE2A21B), Color(0xFF3BA7F5), Color(0xFF0170C8)],
          ),
        ),
        child: child,
      ),
      child: ClipRRect(
        borderRadius: Ds.br(15.5),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: context.skeleton),
            if (preview != null) Image.memory(preview, fit: BoxFit.cover, gaplessPlayback: true) else const Skeleton(radius: 0),
            // 下に向かって暗く
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.transparent, Color(0x99000000)],
                ),
              ),
            ),
            Center(
              child: preview == null
                  ? ShaderMask(
                      shaderCallback: (r) => Ds.brandGradient.createShader(r),
                      child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 36),
                    )
                  : const SizedBox.shrink(),
            ),
            if (count > 1) Positioned(right: 8, top: 8, child: Badge2('×$count', icon: Icons.burst_mode_rounded)),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: Ds.br(4),
                    child: value == null
                        ? LinearProgressIndicator(
                            minHeight: 5,
                            backgroundColor: Colors.white.withValues(alpha: 0.25),
                            valueColor: const AlwaysStoppedAnimation(Colors.white),
                          )
                        : TweenAnimationBuilder<double>(
                            tween: Tween(end: value),
                            duration: const Duration(milliseconds: 900),
                            curve: Curves.easeOut,
                            builder: (context, v, _) => LinearProgressIndicator(
                              value: v,
                              minHeight: 5,
                              backgroundColor: Colors.white.withValues(alpha: 0.25),
                              valueColor: const AlwaysStoppedAnimation(Colors.white),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (widget.height != null) return SizedBox(height: widget.height, child: card);
    return AspectRatio(aspectRatio: aspect, child: card);
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.task, required this.onReuse});

  final GenResult task;
  final VoidCallback onReuse;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: task.aspect.clamp(0.6, 1.6),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.cs.error.withValues(alpha: 0.08),
          borderRadius: Ds.br(16),
          border: Border.all(color: context.cs.error.withValues(alpha: 0.3)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline_rounded, color: context.cs.error),
            const SizedBox(height: 6),
            Text(
              task.status == 'CANCELED' ? tr('キャンセルされました', 'Canceled') : tr('生成に失敗しました', 'Generation failed'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: onReuse, child: Text(tr('設定を使う', 'Use settings'))),
          ],
        ),
      ),
    );
  }
}
