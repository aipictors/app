import 'package:aipictors/v2/requests/requests_widgets.dart';
import 'package:aipictors/v2/work/support_sheet.dart';
import 'package:aipictors/v2/achievements/achievement_ui.dart';
import 'package:aipictors/v2/achievements/achievements_api.dart';
import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/debug_boot.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/grid_layout.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/models.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/core/paged.dart';
import 'package:aipictors/v2/frames/frame_widgets.dart';
import 'package:aipictors/v2/user/user_actions.dart';
import 'package:aipictors/v2/settings/pickup_picker_sheet.dart';
import 'package:aipictors/v2/settings/settings_api.dart';
import 'package:aipictors/v2/settings/status_sheet.dart';
import 'package:aipictors/v2/user/user_api.dart';
import 'package:aipictors/v2/user/user_tabs.dart';
import 'package:aipictors/v2/user/user_list_screen.dart';
import 'package:aipictors/v2/user/user_widgets.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:aipictors/v2/widgets/status_balloon.dart';
import 'package:aipictors/v2/widgets/user_avatar.dart';
import 'package:aipictors/v2/widgets/work_grid.dart';
import 'package:aipictors/v2/widgets/official_badge.dart';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// ユーザーのページ（プロフィール・作品・シリーズ・フォロー）
class UserScreen extends StatefulWidget {
  const UserScreen({super.key, required this.userId});

  /// ユーザー ID（数字）。ログイン名が来ることもある
  final String userId;

  @override
  State<UserScreen> createState() => _UserScreenState();
}

enum _Tab { works, models, albums, collections, stickers, badges, events, supporters }

class _UserScreenState extends State<UserScreen> {
  UserProfile? _user;
  String? _error;
  bool _notFound = false;
  String? _viewerId;
  _Tab _tab = _Tab.values.where((t) => t.name == DebugBoot.screenTab).firstOrNull ?? _Tab.works;
  final _scroll = ScrollController();
  bool _collapsed = false;

  /// 公開しているモデルがあるか（あとから分かる）
  bool _hasModels = false;

  /// フォローした直後に「こちらもおすすめ」を出す
  bool _showSuggestions = false;

  /// 引っ張って更新したら、作品以外のタブも読み直す
  int _tabEpoch = 0;
  double _collapseAt = 120;

  // 作品タブ
  String? _kind;
  bool _popular = false;
  PagedController<WorkSummary>? _works;
  PagedController<AlbumSummary>? _albums;

  bool get _isSelf => _user != null && _viewerId != null && _viewerId == _user!.id;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final c = _scroll.hasClients && _scroll.offset > _collapseAt;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _works?.dispose();
    _albums?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _notFound = false;
    });
    try {
      final results = await Future.wait([UserApi.profile(widget.userId), UserApi.viewerId()]);
      if (!mounted) return;
      final u = results[0] as UserProfile?;
      setState(() {
        _viewerId = results[1] as String?;
        _user = u;
        _notFound = u == null;
        if (u != null) {
          _loadHasModels(u.id);
          _works?.dispose();
          _works = _makeWorks(u.id);
          _albums?.dispose();
          _albums = PagedController(pageSize: 20, idOf: (a) => a.id, fetch: (o, l) => UserApi.albums(u.id, o, l));
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '読み込みに失敗しました');
    }
  }

  Future<void> _loadHasModels(String id) async {
    final has = await UserTabsApi.hasModels(id);
    if (mounted && _user?.id == id) setState(() => _hasModels = has);
  }

  PagedController<WorkSummary> _makeWorks(String id) {
    final kind = _kind;
    final popular = _popular;
    return PagedController(
      pageSize: 30,
      idOf: (w) => w.id,
      fetch: (o, l) => UserApi.works(id, workType: kind, orderBy: popular ? 'LIKES_COUNT' : 'DATE_CREATED', offset: o, limit: l),
    );
  }

  void _setWorksFilter({String? kind, bool? popular, bool clearKind = false}) {
    final u = _user;
    if (u == null) return;
    final old = _works;
    setState(() {
      if (clearKind) _kind = null;
      if (kind != null) _kind = kind;
      if (popular != null) _popular = popular;
      _works = _makeWorks(u.id);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  /// ピックアップをその場で選び直して保存する
  Future<void> _editPickups(UserProfile u) async {
    final current = u.featured.map((w) => PickupWork(id: w.id, title: w.title, thumbnailUrl: w.imageUrl)).toList();
    final picked = await showPickupPickerSheet(context, userId: u.id, selected: current);
    if (picked == null || !mounted) return;
    try {
      await SettingsApi.updatePickups(picked.map((w) => w.id).toList());
      if (!mounted) return;
      context.toast('ピックアップを保存しました');
      await _refresh();
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message, error: true);
    } catch (_) {
      if (mounted) context.toast('保存できませんでした', error: true);
    }
  }

  /// ユーザー ID を変える画面を開き、戻ったら読み直す
  Future<void> _editLogin() async {
    await context.push('/settings/account/login');
    if (mounted) await _refresh();
  }

  Future<void> _refresh() async {
    final u = _user;
    if (u == null) return _load();
    try {
      final fresh = await UserApi.profile(u.id);
      if (mounted && fresh != null) {
        setState(() {
          _user = fresh;
          _tabEpoch++;
        });
      }
    } catch (_) {}
    await Future.wait([
      if (_works != null) _works!.refresh(),
      if (_albums != null && _tab == _Tab.albums) _albums!.refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final u = _user;
    if (u == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error != null
            ? Center(child: StateView.error(_error!, onRetry: _load))
            : _notFound
                ? const Center(
                    child: StateView(icon: Icons.person_off_rounded, title: 'ユーザーが見つかりませんでした', message: '退会したか、IDが変わった可能性があります'),
                  )
                : const _ProfileSkeleton(),
      );
    }
    return Scaffold(
      body: RefreshIndicator.adaptive(
        edgeOffset: MediaQuery.paddingOf(context).top + kToolbarHeight,
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            _appBar(context, u),
            SliverToBoxAdapter(child: _profile(context, u)),
            if (u.featured.isNotEmpty && !u.isBlocked)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Stack(children: [
                      const SectionHeader('ピックアップ', icon: Icons.push_pin_rounded),
                      // 自分なら見出しの右からその場で選び直せる
                      if (_isSelf) Positioned(right: 12, top: 14, child: _EditPill(label: '編集', onTap: () => _editPickups(u))),
                    ]),
                    WorkStrip(works: u.featured, height: 190),
                  ]),
                ),
              )
            else if (_isSelf)
              SliverToBoxAdapter(child: _PickupEmptyCard(onTap: () => _editPickups(u))),
            if (!u.isBlocked) SliverToBoxAdapter(child: UserRequestPlansStrip(key: ValueKey('plans-${u.id}'), userId: u.id, isOwner: _isSelf)),
            if (u.isBlocked)
              SliverToBoxAdapter(child: _blockedNotice(context, u))
            else ...[
              SliverPersistentHeader(pinned: true, delegate: _TabsHeader(child: _tabs(context, u))),
              ..._tabContent(context, u),
            ],
          ],
        ),
      ),
    );
  }

  Widget _appBar(BuildContext context, UserProfile u) {
    final width = MediaQuery.sizeOf(context).width;
    final h = (width / 3).clamp(130.0, 260.0);
    final wide = width >= 700;
    final avatar = wide ? 104.0 : 84.0;
    const strip = 56.0;
    final side = width > 852 ? (width - 820) / 2 + 16 : 16.0;
    // 装飾（王冠・翼など）はアイコンの外まで出るので、下で切れないように持ち上げ、画面の端に付かないよう少し内側に置く
    final deco = UserAvatar.hasDecoration(u.avatarFrame) ? avatar * UserAvatar.decorationOverflowRatio - 4 : 0.0;
    final avatarLeft = side + (deco > 0 ? 6 : 0);
    _collapseAt = h + strip - kToolbarHeight - MediaQuery.paddingOf(context).top - 8;
    return SliverAppBar(
      pinned: true,
      stretch: true,
      expandedHeight: h + strip,
      foregroundColor: Colors.white,
      backgroundColor: _collapsed ? Theme.of(context).colorScheme.surface : Colors.black,
      surfaceTintColor: Colors.transparent,
      iconTheme: IconThemeData(color: _collapsed ? context.cs.onSurface : Colors.white),
      actionsIconTheme: IconThemeData(color: _collapsed ? context.cs.onSurface : Colors.white),
      leading: Navigator.of(context).canPop() ? _CircleIcon(icon: Icons.arrow_back_rounded, plain: _collapsed, onTap: () => Navigator.of(context).maybePop()) : null,
      title: AnimatedOpacity(
        duration: Ds.fast,
        opacity: _collapsed ? 1 : 0,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          UserAvatar(url: u.iconUrl, frame: u.avatarFrame, size: 28),
          const SizedBox(width: 8),
          Flexible(child: Text(u.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.cs.onSurface))),
          if (u.isOfficial || u.isModerator) ...[const SizedBox(width: 4), OfficialBadge(isOfficial: u.isOfficial, isModerator: u.isModerator)],
        ]),
      ),
      actions: [
        _CircleIcon(icon: Icons.ios_share_rounded, plain: _collapsed, onTap: () => Share.share('${u.name}（@${u.login}）さんの作品 https://www.aipictors.com/users/${u.login}')),
        const SizedBox(width: 6),
        _CircleIcon(icon: Icons.more_horiz_rounded, plain: _collapsed, onTap: () => _openMenu(u)),
        const SizedBox(width: 8),
      ],
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.parallax,
        stretchModes: const [StretchMode.zoomBackground],
        background: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              bottom: strip,
              child: Stack(fit: StackFit.expand, children: [
                // ヘッダー画像がない・読めない人は、アイコンの色をぼかして広げる（Web と同じ）
                if (u.headerImageUrl != null)
                  AppImage(u.headerImageUrl, memCacheWidth: 1200, fallback: _headerFallback(u))
                else
                  _headerFallback(u),
                if (u.headerFrameSlug != null) HeaderFrameOverlay(slug: u.headerFrameSlug!),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x55000000), Color(0x00000000)], stops: [0, 0.5]),
                  ),
                ),
              ]),
            ),
            Positioned(
              left: avatarLeft,
              bottom: 2 + deco,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 4),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 12)],
                ),
                child: UserAvatar(url: u.iconUrl, frame: u.avatarFrame, size: avatar, animateDecoration: true, decorationOverflow: true),
              ),
            ),
            Positioned(right: side, bottom: 4, child: _mainButton(context, u)),
            // アイコンの横の吹き出し。アプリは右に推す・フォローのボタンがあるので、その上に置く
            if (u.statusText != null || _isSelf)
              Positioned(
                left: avatarLeft + avatar + 8 + 4,
                bottom: strip - 4,
                child: StatusBalloon(
                  u.statusText ?? 'ステータスを設定',
                  maxWidth: width - side - avatarLeft - avatar - 12,
                  onTap: _isSelf ? _editStatus : null,
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openMenu(UserProfile u) async {
    final changed = await showUserActionsSheet(context, user: u, isSelf: _isSelf);
    if (changed == true && mounted) {
      setState(() {});
      if (!u.isBlocked && _works != null && _works!.items.isEmpty) _works!.refresh();
    }
  }

  Future<void> _editStatus() async {
    if (await showStatusSheet(context)) _refresh();
  }

  Widget _mainButton(BuildContext context, UserProfile u) {
    if (_isSelf) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 42),
          shape: RoundedRectangleBorder(borderRadius: Ds.br(21)),
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        ),
        onPressed: () async {
          await context.push('/settings/profile');
          _refresh();
        },
        icon: const Icon(Icons.edit_rounded, size: 18),
        label: const Text('プロフィールを編集', style: TextStyle(fontWeight: FontWeight.w800)),
      );
    }
    if (u.isBlocked) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Pressable(
        onTap: () => showSupportSheet(context, userId: u.id, userName: u.name, iconUrl: u.iconUrl, frame: u.avatarFrame),
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(gradient: Ds.goldGradient, borderRadius: Ds.br(21)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.volunteer_activism_rounded, color: Colors.white, size: 18),
            SizedBox(width: 4),
            Text('推す', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      FollowButton(
        userId: u.id,
        isFollowing: u.isFollowee,
        isFollower: u.isFollower,
        onChanged: (v) => setState(() {
          if (u.isFollowee != v) u.followersCount += v ? 1 : -1;
          u.isFollowee = v;
          _showSuggestions = v;
        }),
      ),
    ]);
  }

  Widget _profile(BuildContext context, UserProfile u) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(u.name, style: context.tt.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.4)),
                  ),
                  if (u.isOfficial || u.isModerator) ...[const SizedBox(width: 6), OfficialBadge(size: 20, isOfficial: u.isOfficial, isModerator: u.isModerator)],
                  if (u.passType != null) ...[
                    const SizedBox(width: 6),
                    Tooltip(message: 'Aipictors+ 会員', child: ShaderMask(shaderCallback: (r) => Ds.goldGradient.createShader(r), child: const Icon(Icons.verified_rounded, color: Colors.white, size: 20))),
                  ],
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  if (_isSelf)
                    // 自分なら @ID の横の鉛筆から ID を変えられる（以前は設定の奥にしかなく、変えられるか聞かれていた）
                    Pressable(
                      onTap: _editLogin,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text('@${u.login.replaceFirst(RegExp(r'^@+'), '')}', style: context.tt.bodyMedium?.copyWith(color: context.muted)),
                          const SizedBox(width: 4),
                          Icon(Icons.edit_rounded, size: 15, color: context.muted),
                        ]),
                      ),
                    )
                  else
                    Text('@${u.login.replaceFirst(RegExp(r'^@+'), '')}', style: context.tt.bodyMedium?.copyWith(color: context.muted)),
                  if (u.isFollower && !_isSelf) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(6)),
                      child: Text('フォローされています', style: context.tt.labelSmall?.copyWith(color: context.muted, fontWeight: FontWeight.w700)),
                    ),
                  ],
                  if (u.isMuted) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.volume_off_rounded, size: 16, color: context.muted),
                  ],
                ]),
                if (u.biographyFor(english: !L10n.isJa).isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _Bio(text: u.biographyFor(english: !L10n.isJa)),
                ],
                _AchievementShowcase(key: ValueKey('showcase/${u.id}/$_tabEpoch'), userId: u.id, isSelf: _isSelf),
                if (u.twitter != null || u.instagram != null || u.github != null || u.siteUrl != null || u.mailAddress != null || u.createdAt > 0) ...[
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (u.twitter != null) _LinkChip(icon: Icons.alternate_email_rounded, label: 'X', url: 'https://x.com/${u.twitter}'),
                    if (u.instagram != null) _LinkChip(icon: Icons.camera_alt_rounded, label: 'Instagram', url: 'https://instagram.com/${u.instagram}'),
                    if (u.github != null) _LinkChip(icon: Icons.code_rounded, label: 'GitHub', url: 'https://github.com/${u.github}'),
                    if (u.siteUrl != null) _LinkChip(icon: Icons.link_rounded, label: Uri.tryParse(u.siteUrl!)?.host ?? 'サイト', url: u.siteUrl!),
                    if (u.mailAddress != null) _LinkChip(icon: Icons.mail_outline_rounded, label: tr('メール', 'Mail'), url: 'mailto:${u.mailAddress}'),
                    // いつから使っているか（Web の「2023/04 開始」）
                    if (u.createdAt > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(tr('${startedMonthLabel(u.createdAt)} 開始', 'Started ${startedMonthLabel(u.createdAt)}'), style: context.tt.labelSmall?.copyWith(color: context.muted)),
                      ),
                  ]),
                ],
                const SizedBox(height: 16),
                _stats(context, u),
                if (_showSuggestions && !_isSelf)
                  FollowSuggestions(key: ValueKey('suggest/${u.id}'), userId: u.id, userName: u.name, onClose: () => setState(() => _showSuggestions = false)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _stats(BuildContext context, UserProfile u) {
    Widget cell(String label, int value, {VoidCallback? onTap}) {
      return Expanded(
        child: Pressable(
          onTap: onTap,
          child: Column(children: [
            Text(compactCount(value), style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.5)),
            const SizedBox(height: 2),
            Text(label, style: context.tt.labelSmall?.copyWith(color: context.muted, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
    }

    void openList(int index) => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => UserListScreen(userId: u.id, name: u.name, initialIndex: index, followCount: u.followCount, followersCount: u.followersCount),
        ));

    // 閲覧・入賞も Web のプロフィールと同じく出す（2 段に分けて詰まらないようにする）
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(color: context.surfaceCard, borderRadius: Ds.br(18), border: Border.all(color: context.hairline)),
      child: Column(children: [
        Row(children: [
          cell(tr('フォロー', 'Following'), u.followCount, onTap: () => openList(0)),
          _divider(context),
          cell(tr('フォロワー', 'Followers'), u.followersCount, onTap: () => openList(1)),
          _divider(context),
          cell(tr('作品', 'Works'), u.safeWorksCount),
        ]),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Container(height: 1, color: context.hairline)),
        Row(children: [
          cell(tr('いいねされた', 'Likes'), u.receivedLikesCount),
          _divider(context),
          cell(tr('閲覧', 'Views'), u.receivedViewsCount),
          _divider(context),
          cell(tr('入賞', 'Awards'), u.awardsCount),
        ]),
      ]),
    );
  }

  Widget _divider(BuildContext context) => Container(width: 1, height: 28, color: context.hairline);

  Widget _blockedNotice(BuildContext context, UserProfile u) {
    return StateView(
      icon: Icons.block_rounded,
      title: 'このユーザーをブロックしています',
      message: 'ブロック中は作品が表示されず、相手はあなたをフォローしたりコメントしたりできません',
      actionLabel: 'ブロックを解除',
      onAction: () async {
        final ok = await UserActions.setBlocked(context, u, false);
        if (ok && mounted) setState(() {});
      },
    );
  }

  Widget _tabs(BuildContext context, UserProfile u) {
    final tabs = <(_Tab, String)>[
      (_Tab.works, '作品 ${compactCount(u.safeWorksCount)}'),
      if (_hasModels && StorePolicy.allowsGeneration) (_Tab.models, 'モデル'),
      if (u.albumCount > 0) (_Tab.albums, 'シリーズ ${u.albumCount}'),
      if (u.hasFolders) (_Tab.collections, 'コレクション'),
      if (u.hasEvents) (_Tab.events, 'イベント'),
      if (u.hasStickers) (_Tab.stickers, 'スタンプ'),
      if (u.hasBadges) (_Tab.badges, 'バッジ'),
      (_Tab.supporters, '応援'),
    ];
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(children: [
        SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final t in tabs)
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width / tabs.length.clamp(1, 4)),
                child: InkWell(
                  onTap: () {
                    if (_tab == t.$1) return;
                    Ds.tap();
                    setState(() => _tab = t.$1);
                  },
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Padding(padding: const EdgeInsets.symmetric(horizontal: Ds.s12), child: Text(t.$2, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: _tab == t.$1 ? context.cs.onSurface : context.muted))),
                    const SizedBox(height: 10),
                    AnimatedContainer(
                      duration: Ds.normal,
                      height: 3,
                      width: _tab == t.$1 ? 44 : 0,
                      decoration: BoxDecoration(gradient: Ds.brandGradient, borderRadius: Ds.br(2)),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
        Container(height: 1, color: context.hairline),
      ]),
    );
  }

  List<Widget> _tabContent(BuildContext context, UserProfile u) {
    if (_tab == _Tab.albums && _albums != null) {
      return [_albumsGrid(context, u, _albums!)];
    }
    final key = ValueKey('$_tabEpoch/${u.id}');
    switch (_tab) {
      case _Tab.models:
        return [UserModelsTab(key: key, userId: u.id)];
      case _Tab.collections:
        return [UserFoldersTab(key: key, userId: u.id)];
      case _Tab.stickers:
        return [UserStickersTab(key: key, userId: u.id)];
      case _Tab.badges:
        return [UserBadgesTab(key: key, userId: u.id)];
      case _Tab.events:
        return [UserEventsTab(key: key, userId: u.id)];
      case _Tab.supporters:
        return [UserSupportersTab(key: key, userId: u.id)];
      case _Tab.works:
      case _Tab.albums:
        break;
    }
    final kinds = <(String?, String)>[
      (null, 'すべて'),
      if ((u.counts['WORK'] ?? 0) > 0) ('WORK', 'イラスト ${compactCount(u.counts['WORK']!)}'),
      if ((u.counts['NOVEL'] ?? 0) > 0) ('NOVEL', '小説 ${compactCount(u.counts['NOVEL']!)}'),
      if ((u.counts['VIDEO'] ?? 0) > 0) ('VIDEO', '動画 ${compactCount(u.counts['VIDEO']!)}'),
      if ((u.counts['COLUMN'] ?? 0) > 0) ('COLUMN', 'コラム ${compactCount(u.counts['COLUMN']!)}'),
    ];
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(children: [
            Expanded(
              child: kinds.length <= 2
                  ? const SizedBox(height: 38)
                  : PillTabs(
                      labels: kinds.map((k) => k.$2).toList(),
                      index: kinds.indexWhere((k) => k.$1 == _kind).clamp(0, kinds.length - 1),
                      onChanged: (i) => i == 0 ? _setWorksFilter(clearKind: true) : _setWorksFilter(kind: kinds[i].$1),
                    ),
            ),
            // 正方形／元の比率の切り替え（ホームのヘッダーと同じ設定。Web のマイページの切り替えと同じ）
            ValueListenableBuilder<bool>(
              valueListenable: GridLayout.square,
              builder: (context, square, _) => IconButton(
                tooltip: square ? tr('元の比率で並べる', 'Show original ratio') : tr('正方形にそろえる', 'Align as squares'),
                visualDensity: VisualDensity.compact,
                onPressed: () => GridLayout.toggle(),
                icon: Icon(square ? Icons.dashboard_rounded : Icons.grid_view_rounded, size: 22),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact, textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                segments: const [ButtonSegment(value: false, label: Text('新着')), ButtonSegment(value: true, label: Text('人気'))],
                selected: {_popular},
                onSelectionChanged: (s) => _setWorksFilter(popular: s.first),
              ),
            ),
          ]),
        ),
      ),
      if (_works != null)
        SliverPagedWorks(
          key: ObjectKey(_works),
          controller: _works!,
          showUser: false,
          emptyTitle: _isSelf ? 'まだ作品がありません' : '公開されている作品はありません',
          emptyMessage: _isSelf ? '作品を投稿すると、ここに並びます' : null,
        ),
    ];
  }

  Widget _albumsGrid(BuildContext context, UserProfile u, PagedController<AlbumSummary> c) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        const delegate = SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 260, mainAxisSpacing: 14, crossAxisSpacing: 12, childAspectRatio: 0.82);
        if (c.items.isEmpty && c.hasMore && c.error == null) {
          if (!c.isLoading) WidgetsBinding.instance.addPostFrameCallback((_) => c.loadMore());
          return SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverGrid.builder(gridDelegate: delegate, itemCount: 4, itemBuilder: (_, __) => const Skeleton(radius: 16)),
          );
        }
        if (c.items.isEmpty && c.error != null) return SliverToBoxAdapter(child: StateView.error(c.error!, onRetry: c.refresh));
        if (c.items.isEmpty) return const SliverToBoxAdapter(child: StateView(icon: Icons.collections_bookmark_outlined, title: 'シリーズはありません'));
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
          sliver: SliverGrid.builder(
            gridDelegate: delegate,
            itemCount: c.items.length,
            itemBuilder: (context, i) {
              if (i >= c.items.length - 4 && c.hasMore && !c.isLoading) WidgetsBinding.instance.addPostFrameCallback((_) => c.loadMore());
              final a = c.items[i];
              return Pressable(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumScreen(album: a, userName: u.name))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Stack(fit: StackFit.expand, children: [
                      AppImage(a.thumbnailUrl, radius: 16, memCacheWidth: 500),
                      Positioned(right: 6, bottom: 6, child: Badge2('${a.worksCount}', icon: Icons.collections_rounded)),
                    ]),
                  ),
                  const SizedBox(height: 6),
                  Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.tt.bodyMedium?.copyWith(fontWeight: FontWeight.w800)),
                ]),
              );
            },
          ),
        );
      },
    );
  }
}

class _TabsHeader extends SliverPersistentHeaderDelegate {
  _TabsHeader({required this.child});

  final Widget child;

  @override
  double get maxExtent => 47;

  @override
  double get minExtent => 47;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;

  @override
  bool shouldRebuild(covariant _TabsHeader old) => true;
}

/// ヘッダー画像の上に置く丸いボタン
class _CircleIcon extends StatelessWidget {
  const _CircleIcon({required this.icon, required this.onTap, this.plain = false});

  final IconData icon;
  final VoidCallback onTap;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: Ds.fast,
          width: 36,
          height: 36,
          decoration: BoxDecoration(shape: BoxShape.circle, color: plain ? Colors.transparent : Colors.black.withValues(alpha: 0.35)),
          child: Icon(icon, size: 20, color: plain ? context.cs.onSurface : Colors.white),
        ),
      ),
    );
  }
}

class _LinkChip extends StatelessWidget {
  const _LinkChip({required this.icon, required this.label, required this.url});

  final IconData icon;
  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () => openExternalUrl(context, url),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: context.cs.primary),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ]),
      ),
    );
  }
}

Future<void> openExternalUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.startsWith('http') ? url : 'https://$url');
  if (uri == null) return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) context.toast('リンクを開けませんでした', error: true);
}

/// 自己紹介（URL を押せる・長いときは折りたたむ）
class _Bio extends StatefulWidget {
  const _Bio({required this.text});

  final String text;

  @override
  State<_Bio> createState() => _BioState();
}

class _BioState extends State<_Bio> {
  bool _expanded = false;
  final _recognizers = <TapGestureRecognizer>[];

  static final _url = RegExp(r'https?://[^\s　）)」』]+');

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _url.allMatches(widget.text)) {
      if (m.start > last) spans.add(TextSpan(text: widget.text.substring(last, m.start)));
      final url = m.group(0)!;
      final r = TapGestureRecognizer()..onTap = () => openExternalUrl(context, url);
      _recognizers.add(r);
      spans.add(TextSpan(text: url, style: TextStyle(color: context.cs.primary, fontWeight: FontWeight.w600), recognizer: r));
      last = m.end;
    }
    if (last < widget.text.length) spans.add(TextSpan(text: widget.text.substring(last)));
    final style = context.tt.bodyMedium?.copyWith(height: 1.6);
    return LayoutBuilder(builder: (context, constraints) {
      final tp = TextPainter(text: TextSpan(text: widget.text, style: style), maxLines: 4, textDirection: TextDirection.ltr)..layout(maxWidth: constraints.maxWidth);
      final overflow = tp.didExceedMaxLines;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedSize(
          duration: Ds.normal,
          curve: Ds.curve,
          alignment: Alignment.topCenter,
          child: Text.rich(TextSpan(children: spans), style: style, maxLines: _expanded ? null : 4, overflow: _expanded ? null : TextOverflow.ellipsis),
        ),
        if (overflow)
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_expanded ? '閉じる' : 'もっと見る', style: TextStyle(color: context.cs.primary, fontWeight: FontWeight.w800)),
            ),
          ),
      ]);
    });
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: const [
      Row(children: [Skeleton(width: 84, height: 84, radius: 42), Spacer(), Skeleton(width: 120, height: 42, radius: 21)]),
      SizedBox(height: 16),
      Skeleton(width: 180, height: 22, radius: 8),
      SizedBox(height: 8),
      Skeleton(width: 110, height: 14, radius: 6),
      SizedBox(height: 16),
      Skeleton(height: 60, radius: 12),
      SizedBox(height: 16),
      Skeleton(height: 70, radius: 18),
      SizedBox(height: 24),
      Row(children: [
        Expanded(child: Skeleton(height: 220, radius: 14)),
        SizedBox(width: 10),
        Expanded(child: Skeleton(height: 180, radius: 14)),
      ]),
    ]);
  }
}

/// プロフィールの実績（レベルと、見せたい実績）。非公開の人には出ない
class _AchievementShowcase extends StatefulWidget {
  const _AchievementShowcase({super.key, required this.userId, required this.isSelf});

  final String userId;
  final bool isSelf;

  @override
  State<_AchievementShowcase> createState() => _AchievementShowcaseState();
}

class _AchievementShowcaseState extends State<_AchievementShowcase> {
  AchievementSummary? _summary;

  @override
  void initState() {
    super.initState();
    AchievementsApi.showcase(widget.userId).then((s) {
      if (mounted) setState(() => _summary = s);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    if (s == null || s.unlockedCount == 0) return const SizedBox.shrink();
    // Web のプロフィールと同じ（Lv の虹色のチップ・自慢のバッジを重ねて 5 個まで・実績の数）
    final badges = s.featured.take(5).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Pressable(
          onTap: () => context.push(widget.isSelf ? '/achievements' : '/achievements?user=${widget.userId}'),
          child: Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
            decoration: BoxDecoration(color: context.surfaceCard.withValues(alpha: 0.8), borderRadius: Ds.br(99), border: Border.all(color: context.hairline)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AchievementLevelChip(s.level),
              if (badges.isNotEmpty) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 30 + (badges.length - 1) * 24,
                  height: 30,
                  child: Stack(children: [
                    for (var i = 0; i < badges.length; i++)
                      Positioned(
                        left: i * 24,
                        child: AchievementBadge(achievementKey: badges[i].key, tier: badges[i].tier, isHidden: badges[i].isHidden, isUnlocked: true, size: 30),
                      ),
                  ]),
                ),
              ],
              const SizedBox(width: 6),
              Text(tr('実績 ${s.unlockedCount}', '${s.unlockedCount} achievements'), style: TextStyle(color: context.muted, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 見出しの右の小さな「編集」ボタン
class _EditPill extends StatelessWidget {
  const _EditPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.edit_rounded, size: 14, color: context.cs.onSurface),
          const SizedBox(width: 4),
          Text(label, style: context.tt.labelMedium?.copyWith(fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }
}

/// 自分のプロフィールでピックアップが空のとき。ここから選べることを伝える
class _PickupEmptyCard extends StatelessWidget {
  const _PickupEmptyCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: Ds.br(18),
            border: Border.all(color: context.muted.withValues(alpha: 0.35), width: 1.5),
          ),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: context.cs.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(Icons.push_pin_rounded, color: context.cs.primary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('ピックアップを選ぶ', style: context.tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text('見てほしい作品を $pickupLimit つまで、プロフィールの上に大きく出せます', style: TextStyle(color: context.muted, fontSize: 12, height: 1.4)),
              ]),
            ),
            Icon(Icons.add_rounded, color: context.muted),
          ]),
        ),
      ),
    );
  }
}


/// ヘッダー画像の代わり: アイコンをぼかして広げる。アイコンもなければブランドの色
Widget _headerFallback(UserProfile u) {
  if (u.iconUrl == null) return const DecoratedBox(decoration: BoxDecoration(gradient: Ds.brandGradient));
  return ClipRect(
    child: ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.mirror),
      child: Transform.scale(
        scale: 1.25,
        child: Opacity(opacity: 0.85, child: AppImage(u.iconUrl, memCacheWidth: 96, fallback: const DecoratedBox(decoration: BoxDecoration(gradient: Ds.brandGradient)))),
      ),
    ),
  );
}
