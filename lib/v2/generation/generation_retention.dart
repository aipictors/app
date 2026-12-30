import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/nav.dart';
import 'package:aipictors/v2/generation/generation_sheets.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:flutter/material.dart';

/// 生成画像の保存期間（Web の generation-retention.ts・aipictors-api の generation-retention.ts と同じ値と計算）。
///
/// 期限を過ぎた画像はすぐには消さず、[graceDays] のあいだ残す（履歴ではグレーにして、プランで戻せると案内する）。
/// そのあと画像だけを消し、生成情報（プロンプトや設定）は履歴に残す。
/// 期限は今のプランで決まるので、上のプランに入ればその期間の画像は戻る。保護した画像は消えない
class GenRetention {
  GenRetention._();

  /// プランごとの保存期間（日）
  static const days = {'FREE': 90, 'LITE': 180, 'STANDARD': 365, 'PREMIUM': 730};

  /// 期限を過ぎてから画像を消すまで
  static const graceDays = 30;

  /// 期限が近いことを知らせ始める日数
  static const warnDays = 14;

  /// 保存期間で消し始める日（2027/01/01 00:00 JST、秒）。これより前は期限切れにしない
  static final enforceFrom = DateTime.utc(2026, 12, 31, 15).millisecondsSinceEpoch ~/ 1000;

  static const _daySeconds = 86400;
  static const _plans = ['FREE', 'LITE', 'STANDARD', 'PREMIUM'];

  static String toPlan(String? plan) => _plans.contains(plan) ? plan! : 'FREE';

  /// この画像を期限内に戻せるいちばん安いプラン（今より上のものだけ）。
  /// 入ってもすぐまた期限が来るプランは、ほかにないときだけ返す（入ったのに「あと◯日」が残ってしまう）
  static String? restorePlan(int ageSeconds, String? plan) {
    final current = _plans.indexOf(toPlan(plan));
    final candidates = _plans.skip(current + 1).where((p) => p != 'FREE' && days[p]! * _daySeconds > ageSeconds).toList();
    for (final p in candidates) {
      if ((days[p]! - warnDays) * _daySeconds >= ageSeconds) return p;
    }
    return candidates.isEmpty ? null : candidates.first;
  }

  /// そのプランでの、この画像の保存期限（秒）。消し始める日より前に期限が来るものは、その日を期限にする
  static int expiresAt(int completedAt, String? plan) {
    final at = completedAt + days[toPlan(plan)]! * _daySeconds;
    return at > enforceFrom ? at : enforceFrom;
  }

  static RetentionState state({required int completedAt, required bool isProtected, required String? plan, required int nowSeconds}) {
    if (isProtected || completedAt <= 0) return const RetentionState(RetentionKind.kept);
    final p = toPlan(plan);
    final expires = expiresAt(completedAt, p);
    final deleteAt = expires + graceDays * _daySeconds;
    final restore = restorePlan(nowSeconds - completedAt, p);
    if (nowSeconds >= deleteAt) return RetentionState(RetentionKind.deleted, restorePlan: restore);
    if (nowSeconds >= expires) {
      final left = ((deleteAt - nowSeconds) / _daySeconds).ceil();
      return RetentionState(RetentionKind.expired, daysLeft: left < 1 ? 1 : left, restorePlan: restore);
    }
    final left = ((expires - nowSeconds) / _daySeconds).ceil();
    if (left <= warnDays) {
      return RetentionState(RetentionKind.expiring, daysLeft: left, restorePlan: restorePlan(nowSeconds - completedAt + left * _daySeconds, p));
    }
    return const RetentionState(RetentionKind.kept);
  }

  /// 保存期間の書き方（3 か月・1 年など）
  static String periodLabel(String plan) {
    final months = (days[toPlan(plan)]! / 30.4).round();
    if (months % 12 == 0) {
      final years = months ~/ 12;
      return tr('$years年', years == 1 ? '1 year' : '$years years');
    }
    return tr('$monthsか月', '$months months');
  }

  static String planLabel(String plan) => switch (plan) {
    'LITE' => tr('ライト', 'Lite'),
    'STANDARD' => tr('スタンダード', 'Standard'),
    'PREMIUM' => tr('プレミアム', 'Premium'),
    _ => tr('無料', 'Free'),
  };
}

enum RetentionKind {
  /// まだ余裕がある（保護したものもここ）
  kept,

  /// もうすぐ期限
  expiring,

  /// 期限切れ。画像はまだ残っていて、プランで戻せる
  expired,

  /// 画像を消す時期を過ぎた（生成情報だけ残る。片付けが済むまでは画像がまだ見えることがある）
  deleted,
}

class RetentionState {
  const RetentionState(this.kind, {this.daysLeft = 0, this.restorePlan});

  final RetentionKind kind;

  /// expiring: 期限まで / expired: 画像を消すまで
  final int daysLeft;

  /// 戻せるいちばん安いプラン（null はどのプランでも延びない）
  final String? restorePlan;

  bool get isExpired => kind == RetentionKind.expired || kind == RetentionKind.deleted;

  /// 上のプランで戻せるので、押しても画像は開かず案内だけ出すもの
  bool get lockedByPlan => isExpired && restorePlan != null;

  @override
  bool operator ==(Object other) => other is RetentionState && other.kind == kind && other.daysLeft == daysLeft && other.restorePlan == restorePlan;

  @override
  int get hashCode => Object.hash(kind, daysLeft, restorePlan);

  @override
  String toString() => 'RetentionState($kind, daysLeft: $daysLeft, restorePlan: $restorePlan)';
}

/// 保存期限の印を押したとき、この画像を残せるプランだけを並べて案内する。
/// アプリのプランはアプリ内課金なので、ここでは購入せずアプリのプラン画面へ移すだけにする（Web の購入ページへは誘導しない）
Future<void> showRetentionSheet(BuildContext context, {required int completedAt, required String? currentPlan, required String? restorePlan}) async {
  if (restorePlan == null) {
    context.toast(tr('保護すると消えません', 'Protect it and it will not be deleted'), icon: Icons.shield_rounded);
    return;
  }
  final plans = ['LITE', 'STANDARD', 'PREMIUM'].skipWhile((p) => p != restorePlan).toList();
  String until(String plan) => formatDateL10n(GenRetention.expiresAt(completedAt, plan));
  final go = await showGenSheet<bool>(
    context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            tr('この画像を残すには${GenRetention.planLabel(restorePlan)}プランが必要です', 'Keeping this image needs the ${GenRetention.planLabel(restorePlan)} plan'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.35),
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              '保存期限は${until(currentPlan ?? 'FREE')}です。過ぎても${GenRetention.graceDays}日間はグレーで残り、そのあいだに必要なプランに入れば戻ります。「保護」した画像は、今のプランのままでも消えません。',
              'It is kept until ${until(currentPlan ?? 'FREE')}. After that it stays greyed out for ${GenRetention.graceDays} days, and joining the needed plan in that time brings it back. Protected images are never deleted, even on your current plan.',
            ),
            style: TextStyle(color: sheet.muted, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 12),
          for (final p in plans)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(color: sheet.skeleton, borderRadius: Ds.br(14), border: p == restorePlan ? Border.all(color: sheet.cs.primary.withValues(alpha: 0.5)) : null),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Text(GenRetention.planLabel(p), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                      if (p == restorePlan) ...[const SizedBox(width: 8), Badge2(tr('これで残せます', 'This keeps it'), color: sheet.cs.primary)],
                    ]),
                    const SizedBox(height: 3),
                    Text(tr('この画像は${until(p)}まで残ります', 'This image is kept until ${until(p)}'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    Text(tr('生成画像の保存期間 ${GenRetention.periodLabel(p)}（無料は${GenRetention.periodLabel('FREE')}）', 'Images are kept for ${GenRetention.periodLabel(p)} (Free: ${GenRetention.periodLabel('FREE')})'), style: TextStyle(color: sheet.muted, fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          const SizedBox(height: 4),
          GradientButton(label: tr('プランを見る', 'See plans'), icon: Icons.workspace_premium_rounded, height: 46, onPressed: () => Navigator.of(sheet).pop(true)),
        ]),
      ),
    ),
  );
  if (go == true && context.mounted) Nav.plans(context);
}

/// 保存期限が近い画像の右上に出す「あと◯日」
class RetentionExpiringChip extends StatelessWidget {
  const RetentionExpiringChip({super.key, required this.daysLeft, required this.onTap});

  final int daysLeft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(onTap: onTap, scale: 0.94, child: Badge2(tr('あと$daysLeft日', '$daysLeft d left'), icon: Icons.schedule_rounded, color: const Color(0xE6F59E0B)));
  }
}

/// 保存期限を過ぎた画像に重ねる表示。画像はグレーにして、プランで戻せることを案内する
class RetentionExpiredOverlay extends StatelessWidget {
  const RetentionExpiredOverlay({super.key, required this.daysLeft, required this.restorePlan, required this.onTap});

  /// 画像を消すまでの日数（0 はもう消す時期を過ぎている）
  final int daysLeft;
  final String? restorePlan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final plan = restorePlan;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: const BoxDecoration(color: Color(0x73000000)),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 120;
              return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.lock_outline_rounded, color: Colors.white, size: 18),
                Text(tr('保存期限切れ', 'Expired'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                if (!narrow)
                  Text(
                    daysLeft > 0 ? tr('あと$daysLeft日で画像を削除', 'Deleted in $daysLeft d') : tr('まもなく画像を削除', 'Deleted soon'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 10),
                  ),
                if (plan != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(gradient: Ds.brandGradient, borderRadius: Ds.br(20)),
                      child: Text(narrow ? tr('復活', 'Restore') : tr('${GenRetention.planLabel(plan)}で復活', 'Restore with ${GenRetention.planLabel(plan)}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                    ),
                  )
                else if (!narrow)
                  Text(tr('保護すると消えません', 'Protect it to keep it'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 10)),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

/// 画像は消えたが生成情報は残っている履歴のカード（押すと保存期間の案内）
class RetentionInfoOnlyCard extends StatelessWidget {
  const RetentionInfoOnlyCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.97,
      child: Container(
        decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(16)),
        padding: const EdgeInsets.all(8),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.hide_image_outlined, color: context.muted, size: 24),
          const SizedBox(height: 4),
          Text(tr('画像は保存期間を過ぎて削除されました', 'Image deleted after its retention period'), textAlign: TextAlign.center, style: TextStyle(color: context.muted, fontSize: 11, height: 1.35)),
        ]),
      ),
    );
  }
}
