import 'package:aipictors/providers/home_tab_index_provider.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/notifications/notifications_api.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 下のタブ（ホーム・探す・生成・通知・マイページ）
class HomeNavigationBar extends HookConsumerWidget {
  const HomeNavigationBar({super.key});

  static List<(IconData, IconData, String)> get items => [
    (Icons.home_outlined, Icons.home_rounded, tr('ホーム', 'Home')),
    (Icons.search_rounded, Icons.manage_search_rounded, tr('探す', 'Explore')),
    (Icons.auto_awesome_outlined, Icons.auto_awesome_rounded, tr('生成', 'Create')),
    (Icons.notifications_none_rounded, Icons.notifications_rounded, tr('通知', 'Alerts')),
    (Icons.person_outline_rounded, Icons.person_rounded, tr('マイページ', 'My page')),
  ];

  /// 並べるタブの位置（items の番号）。Android 版は生成のタブを出さない
  static List<int> get shown => [
    for (var i = 0; i < items.length; i++)
      if (StorePolicy.allowsGeneration || i != HomeTabIndex.generationTab) i,
  ];

  /// タブの位置 → 並びの何番目か
  static int slotOf(int tab) {
    final i = shown.indexOf(tab);
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(context, ref) {
    final tabs = shown;
    final pageIndex = slotOf(ref.watch(homeTabIndexProvider).clamp(0, items.length - 1));
    return NavigationBar(
      selectedIndex: pageIndex,
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: [
        for (final i in tabs)
          i == 2
              ? NavigationDestination(
                  icon: Container(
                    width: 46,
                    height: 32,
                    decoration: BoxDecoration(gradient: Ds.brandGradient, borderRadius: Ds.br(16)),
                    child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 20),
                  ),
                  label: items[i].$3,
                )
              : NavigationDestination(
                  icon: i == 3 ? const _UnreadBadge(child: Icon(Icons.notifications_none_rounded)) : Icon(items[i].$1),
                  selectedIcon: i == 3 ? const _UnreadBadge(child: Icon(Icons.notifications_rounded)) : Icon(items[i].$2),
                  label: items[i].$3,
                ),
      ],
      onDestinationSelected: (index) {
        Ds.tap();
        ref.read(homeTabIndexProvider.notifier).update(tabs[index]);
      },
    );
  }
}

/// 通知タブの未読の数
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: NotificationsApi.unread,
      builder: (context, count, _) => Badge(
        isLabelVisible: count > 0,
        label: Text(count > 99 ? '99+' : '$count'),
        child: child,
      ),
    );
  }
}
