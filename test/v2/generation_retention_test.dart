import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/generation/generation_retention.dart';
import 'package:flutter_test/flutter_test.dart';

// Web の generation-retention.test.ts と同じ例
const day = 86400;
final now = GenRetention.enforceFrom + 400 * day;

RetentionState state(int ageDays, {String? plan, bool isProtected = false}) => GenRetention.state(completedAt: now - ageDays * day, isProtected: isProtected, plan: plan, nowSeconds: now);

void main() {
  setUp(() => L10n.override = 'ja');
  tearDown(() => L10n.override = null);

  group('state', () {
    test('期限まで余裕があるものと保護したものはそのまま', () {
      expect(state(10), const RetentionState(RetentionKind.kept));
      expect(state(1000, isProtected: true), const RetentionState(RetentionKind.kept));
    });

    test('無料は 90 日の 14 日前から残りの日数を出す', () {
      expect(state(80), const RetentionState(RetentionKind.expiring, daysLeft: 10, restorePlan: 'LITE'));
    });

    test('期限を過ぎて 30 日はグレー（戻せるプラン付き）、そのあとは生成情報だけ', () {
      expect(state(100, plan: 'FREE'), const RetentionState(RetentionKind.expired, daysLeft: 20, restorePlan: 'LITE'));
      expect(state(200, plan: 'LITE'), const RetentionState(RetentionKind.expired, daysLeft: 10, restorePlan: 'STANDARD'));
      expect(state(121), const RetentionState(RetentionKind.deleted, restorePlan: 'LITE'));
    });

    test('上のプランなら期限内', () {
      expect(state(100, plan: 'LITE'), const RetentionState(RetentionKind.kept));
    });

    test('最上位のプランは戻せるプランがない', () {
      expect(state(760, plan: 'PREMIUM').restorePlan, isNull);
      expect(state(760, plan: 'PREMIUM').lockedByPlan, false);
    });

    test('生成日時がないものは対象にしない', () {
      expect(GenRetention.state(completedAt: 0, isProtected: false, plan: null, nowSeconds: now).kind, RetentionKind.kept);
    });
  });

  group('restorePlan', () {
    test('入ってもすぐ期限が来るプランは、ほかにないときだけ勧める', () {
      // 170 日: ライトは 180 日で残り 10 日しかない（14 日未満）ので、スタンダードを勧める
      expect(GenRetention.restorePlan(170 * day, null), 'STANDARD');
      // 400 日: スタンダード（365）では足りない
      expect(GenRetention.restorePlan(400 * day, 'LITE'), 'PREMIUM');
      // 725 日: プレミアムでもすぐ期限だが、ほかにないので勧める
      expect(GenRetention.restorePlan(725 * day, null), 'PREMIUM');
      expect(GenRetention.restorePlan(800 * day, null), isNull);
    });
  });

  group('expiresAt', () {
    test('消し始める日より前に期限が来るものは、その日にそろえる', () {
      expect(GenRetention.expiresAt(GenRetention.enforceFrom - 500 * day, null), GenRetention.enforceFrom);
      expect(GenRetention.expiresAt(GenRetention.enforceFrom + 10 * day, 'LITE'), GenRetention.enforceFrom + 190 * day);
    });

    test('2026 年のうちは期限切れにならない', () {
      final dec30 = DateTime.utc(2026, 12, 30).millisecondsSinceEpoch ~/ 1000;
      expect(GenRetention.state(completedAt: dec30 - 1000 * day, isProtected: false, plan: null, nowSeconds: dec30).kind, isNot(RetentionKind.deleted));
    });
  });

  test('保存期間の書き方', () {
    expect(GenRetention.periodLabel('FREE'), '3か月');
    expect(GenRetention.periodLabel('LITE'), '6か月');
    expect(GenRetention.periodLabel('STANDARD'), '1年');
    expect(GenRetention.periodLabel('PREMIUM'), '2年');
    L10n.override = 'en';
    expect(GenRetention.periodLabel('STANDARD'), '1 year');
    expect(GenRetention.periodLabel('PREMIUM'), '2 years');
    expect(GenRetention.periodLabel('FREE'), '3 months');
  });
}
