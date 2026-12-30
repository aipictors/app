import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:aipictors/v2/community/app_markdown.dart';
import 'package:aipictors/v2/community/messages_screen.dart' show mockSend;
import 'package:aipictors/v2/community/web_links.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/core/nav.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// お問い合わせの API（Web と同じ。AI で解決できないものは運営に引き継ぎ、運営がこのチャットで返事する）
class _SupportApi {
  static const _guestKey = 'v2.supportGuestId';

  /// ログインしていない人の目印（この端末だけの 32 桁のランダムな ID。続きを開くのに使う。Web の getGuestId）
  static Future<String> _guestId() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_guestKey);
    if (saved != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(saved)) return saved;
    final random = Random.secure();
    final id = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await prefs.setString(_guestKey, id);
    return id;
  }

  static Future<Map<String, dynamic>> call(String op, Map<String, dynamic> body) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    final res = await http
        .post(
          Uri.parse('https://www.aipictors.com/api/support/$op'),
          headers: {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'},
          body: jsonEncode({...body, if (token == null) 'guestId': await _guestId()}),
        )
        .timeout(const Duration(seconds: 90));
    final json = jsonDecode(utf8.decode(res.bodyBytes));
    final data = json is Map ? json['data'] : null;
    if (res.statusCode != 200 || data is! Map) {
      final error = json is Map ? json['error'] : null;
      throw ApiException(error is String ? error : '通信に失敗しました');
    }
    return Map<String, dynamic>.from(data);
  }
}

/// お問い合わせ（AI）
class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  // アプリの中で解決できる相談だけを置く（カードや解約は Web の決済の話になるので出さない）
  static const _topics = [
    '感謝コインや継続ボーナスが届いていません',
    '画像の生成が失敗する・終わらない',
    '作品を投稿できません',
    'ログインできない・アカウントが別になった',
    '退会（アカウント削除）したい',
    '不快な作品を通報したい',
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  Map<String, dynamic>? _ticket;
  List<Map<String, dynamic>> _messages = [];

  /// 相談の一覧（thread が返す tickets。新しい相談を始めると画面から消えるので、ここから開き直す）
  List<Map<String, dynamic>> _tickets = [];
  bool _loading = true;
  bool _sending = false;
  String? _pending;
  String? _error;

  Timer? _timer;

  bool get _resolved => _ticket?.str('status') == 'resolved';

  /// 運営に引き継いで返事を待っている
  bool get _waitingStaff => _ticket?.str('status') == 'waiting_staff';

  /// いま開いている相談のほかの相談
  List<Map<String, dynamic>> get _pastTickets => _tickets.where((t) => t.str('id') != _ticket?.str('id')).toList();

  @override
  void initState() {
    super.initState();
    _load();
    // 運営が確認中は、返事が来ていないかときどき確かめる（Web と同じ 1 分ごと。開いているときだけ）
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _checkReply());
  }

  Future<void> _checkReply() async {
    final id = _ticket?.str('id');
    if (!_waitingStaff || _sending || _loading || id == null) return;
    if (WidgetsBinding.instance.lifecycleState case final state? when state != AppLifecycleState.resumed) return;
    try {
      final data = await _SupportApi.call('thread', {'ticketId': id});
      if (!mounted || _sending || _ticket?.str('id') != id) return;
      final messages = _toMessages(data['messages']);
      final isNew = messages.length != _messages.length;
      setState(() {
        _ticket = data.obj('ticket') ?? _ticket;
        _messages = messages;
      });
      if (isNew) _toBottom();
    } catch (_) {
      // 次の回でまた確かめる
    }
  }

  /// AI で解決しないときは運営に引き継ぐ
  Future<void> _escalate() async {
    final id = _ticket?.str('id');
    if (id == null || _sending) return;
    setState(() => _sending = true);
    try {
      if (mockSend) {
        setState(() => _ticket = {..._ticket!, 'status': 'waiting_staff'});
        return;
      }
      final data = await _SupportApi.call('escalate', {'ticketId': id});
      if (!mounted) return;
      setState(() {
        _ticket = data.obj('ticket') ?? _ticket;
        _messages = [..._messages, ..._toMessages(data['messages'])];
      });
      _toBottom();
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message, error: true);
    } catch (_) {
      if (mounted) context.toast(tr('通信に失敗しました', 'Connection failed'), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 今の相談は「以前の相談」に残したまま、新しい相談を始める
  void _startNew() {
    final current = _ticket;
    setState(() {
      if (current != null && _tickets.every((t) => t.str('id') != current.str('id'))) _tickets = [current, ..._tickets];
      _ticket = null;
      _messages = [];
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _toMessages(dynamic v) => v is List ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : [];

  /// [ticketId] を渡すとその相談を開く（以前の相談）
  Future<void> _load({String? ticketId}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _SupportApi.call('thread', {if (ticketId != null) 'ticketId': ticketId});
      if (!mounted) return;
      setState(() {
        _ticket = data.obj('ticket');
        _messages = _toMessages(data['messages']);
        if (data['tickets'] is List) _tickets = _toMessages(data['tickets']);
        _loading = false;
      });
      _toBottom();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '通信に失敗しました';
        });
      }
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _send(String text) async {
    final body = text.trim();
    if (body.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _pending = body;
    });
    _input.clear();
    _toBottom();
    try {
      if (mockSend) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        setState(() {
          _messages = [
            ..._messages,
            {'id': 'u$now', 'role': 'user', 'body': body, 'createdAt': now},
            {'id': 'a$now', 'role': 'ai', 'body': 'デバッグ中なので送信していません。**本番では AI の回答**がここに出ます。\n\n- [プラン](https://www.aipictors.com/plus)\n- [ヘルプ](https://www.aipictors.com/help)', 'createdAt': now},
          ];
        });
      } else {
        final data = await _SupportApi.call('messages', {
          'body': body,
          if (_ticket != null && !_resolved) 'ticketId': _ticket!.str('id'),
          'newTicket': _ticket == null || _resolved,
        });
        final same = _ticket?.str('id') == data.obj('ticket')?.str('id');
        setState(() {
          _ticket = data.obj('ticket');
          _messages = [if (same) ..._messages, ..._toMessages(data['messages'])];
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        context.toast(e.message, error: true);
        _input.text = body;
      }
    } catch (_) {
      if (mounted) {
        context.toast('通信に失敗しました', error: true);
        _input.text = body;
      }
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _pending = null;
        });
        _toBottom();
      }
    }
  }

  Future<void> _resolve() async {
    final id = _ticket?.str('id');
    if (id == null) return;
    try {
      if (mockSend) {
        setState(() => _ticket = {..._ticket!, 'status': 'resolved'});
        return;
      }
      final data = await _SupportApi.call('resolve', {'ticketId': id});
      if (mounted) setState(() => _ticket = data.obj('ticket') ?? _ticket);
    } on ApiException catch (e) {
      if (mounted) context.toast(e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showWelcome = !_loading && _error == null && (_messages.isEmpty || _resolved);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('お問い合わせ', 'Contact us'), style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (_ticket != null) TextButton(onPressed: _sending ? null : _startNew, child: Text(tr('新しい相談', 'New'))),
        ],
      ),
      body: Column(children: [
        if (_pastTickets.isNotEmpty) SupportPastTickets(tickets: _pastTickets, busy: _loading || _sending, onOpen: (id) => _load(ticketId: id)),
        Expanded(
          child: _loading
              ? const SkeletonList(count: 5)
              : _error != null
                  ? StateView.error(_error!, onRetry: _load)
                  : ListView(controller: _scroll, padding: const EdgeInsets.all(Ds.s12), children: [
                      for (final m in _messages) _SupportBubble(message: m),
                      if (_pending != null) ...[
                        _SupportBubble(message: {'role': 'user', 'body': _pending}),
                        const Padding(padding: EdgeInsets.all(Ds.s12), child: Align(alignment: Alignment.centerLeft, child: CircularProgressIndicator.adaptive())),
                      ],
                      if (showWelcome) ...[
                        const SizedBox(height: Ds.s8),
                        Text(tr('AI がお答えします。', 'Our AI will help you.'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(height: Ds.s4),
                        Text(
                          tr('返金や不具合の調査など AI で解決できないものは、運営が調べてこのチャットでお返事します。', "If AI can't solve it (refunds, bug investigations), our team will look into it and reply in this chat."),
                          style: TextStyle(color: context.muted, height: 1.5),
                        ),
                        if (!Nav.isLoggedIn) ...[
                          const SizedBox(height: Ds.s8),
                          Text(
                            tr('ログインしなくても相談できます。お返事はこの端末のこの画面に届きます。', 'You can ask without logging in. Replies appear on this screen on this device.'),
                            style: TextStyle(color: context.muted, height: 1.5),
                          ),
                          Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => Nav.login(context), child: Text(tr('ログインする', 'Log in')))),
                        ],
                        const SizedBox(height: Ds.s12),
                        // Android 版には生成が無いので生成の相談は出さない
                        for (final t in _topics.where((t) => StorePolicy.allowsGeneration || !t.contains('生成')))
                          Padding(
                            padding: const EdgeInsets.only(bottom: Ds.s8),
                            child: SecondaryButton(label: t, onPressed: () => _send(t)),
                          ),
                      ],
                      const SizedBox(height: Ds.s8),
                      Center(
                        child: TextButton.icon(
                          onPressed: () => WebLinks.open(context, WebLinks.discordInvite),
                          icon: const Icon(Icons.forum_outlined, size: 18),
                          label: const Text('Discord で相談する'),
                        ),
                      ),
                    ]),
        ),
        if (_ticket != null && !_resolved && _messages.isNotEmpty)
          SupportTicketActions(waitingStaff: _waitingStaff, busy: _sending, onEscalate: _escalate, onResolve: _resolve),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(Ds.s12, Ds.s8, Ds.s8, Ds.s8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: context.hairline))),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 4000,
                  buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                  decoration: const InputDecoration(hintText: '相談したいことを入力', border: InputBorder.none, isDense: true),
                ),
              ),
              IconButton(
                tooltip: '送信',
                onPressed: _sending ? null : () => _send(_input.text),
                icon: Icon(Icons.send_rounded, color: context.cs.primary),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _SupportBubble extends StatelessWidget {
  const _SupportBubble({required this.message});

  final Map<String, dynamic> message;

  @override
  Widget build(BuildContext context) {
    final role = message.str('role');
    if (role == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Ds.s8),
        child: Center(child: Text(message.str('body'), textAlign: TextAlign.center, style: TextStyle(color: context.muted, fontSize: 12))),
      );
    }
    final mine = role == 'user';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.84),
        margin: const EdgeInsets.symmetric(vertical: Ds.s4),
        padding: const EdgeInsets.symmetric(horizontal: Ds.s12, vertical: Ds.s8),
        decoration: BoxDecoration(
          color: mine ? context.cs.primary : context.surfaceCard,
          borderRadius: Ds.br(16),
          border: mine ? null : Border.all(color: context.hairline),
        ),
        child: mine
            ? SelectableText(message.str('body'), style: TextStyle(color: context.cs.onPrimary, height: 1.45))
            : role == 'staff'
                // 運営の返事は、AI の返事と見分けられるようにする
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('運営', 'Aipictors team'), style: TextStyle(color: context.cs.primary, fontSize: 12, fontWeight: FontWeight.w800)),
                    AppMarkdown(message.str('body')),
                  ])
                : AppMarkdown(message.str('body')),
      ),
    );
  }
}

/// 開いている相談の操作（運営に引き継ぐ・解決した）
class SupportTicketActions extends StatelessWidget {
  const SupportTicketActions({super.key, required this.waitingStaff, required this.busy, required this.onEscalate, required this.onResolve});

  final bool waitingStaff;
  final bool busy;
  final VoidCallback onEscalate;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Ds.s12),
        child: Row(children: [
          Expanded(
            child: waitingStaff
                ? Text(tr('運営が確認中です（このチャットでお返事します）', 'Our team is checking (we will reply in this chat)'), style: TextStyle(color: context.muted, fontSize: 12.5))
                : Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: busy ? null : onEscalate,
                      icon: const Icon(Icons.support_agent_rounded, size: 18),
                      label: Text(tr('運営に確認してもらう', 'Ask our team')),
                    ),
                  ),
          ),
          TextButton(onPressed: busy ? null : onResolve, child: Text(tr('解決した', 'Resolved'))),
        ]),
      );
}

/// 以前の相談（新しい相談を始めても、運営の返事を含めてここから開き直せる）
class SupportPastTickets extends StatelessWidget {
  const SupportPastTickets({super.key, required this.tickets, required this.busy, required this.onOpen});

  final List<Map<String, dynamic>> tickets;
  final bool busy;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.hairline))),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: Ds.s16),
          title: Text(
            tr('以前の相談を見る（${tickets.length}件）', 'Past conversations (${tickets.length})'),
            style: TextStyle(color: context.muted, fontSize: 13.5),
          ),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(shrinkWrap: true, children: [
                for (final t in tickets)
                  ListTile(
                    dense: true,
                    enabled: !busy,
                    contentPadding: const EdgeInsets.symmetric(horizontal: Ds.s16),
                    title: Text(t.strOrNull('summary') ?? tr('お問い合わせ', 'Support request'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text(
                      '${t.str('status') == 'resolved' ? tr('解決済み・', 'Resolved · ') : ''}${formatDateL10n(t['updatedAt'])}',
                      style: TextStyle(color: context.muted, fontSize: 12),
                    ),
                    onTap: () => onOpen(t.str('id')),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
