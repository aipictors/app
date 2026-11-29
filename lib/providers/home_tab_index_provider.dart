import 'package:aipictors/repositories/config_repository.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'home_tab_index_provider.g.dart';

@riverpod
class HomeTabIndex extends _$HomeTabIndex {
  /// 生成のタブの位置（Android 版にはこのタブが無い）
  static const generationTab = 2;

  /// Android 版で生成のタブを指したらホームにする
  static int allowed(int n) => !StorePolicy.allowsGeneration && n == generationTab ? 0 : n;

  @override
  int build() {
    return allowed(const ConfigRepository().homeTabIndex);
  }

  void update(int n) {
    n = allowed(n);
    const ConfigRepository().setHomeTabIndex(n);
    state = n;
  }

  void toLoginTab() {
    update(4);
  }
}
