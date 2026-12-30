import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/core/design.dart';
import 'package:aipictors/v2/core/l10n.dart';
import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:aipictors/v2/generation/generation_controller.dart';
import 'package:aipictors/v2/generation/generation_debug.dart';
import 'package:aipictors/v2/generation/generation_sheets.dart';
import 'package:aipictors/v2/generation/result_viewer.dart';
import 'package:aipictors/v2/widgets/common.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 発言・提案に使う元の画像（添付した画像か、会話の中の生成結果）
class _ChatSource {
  const _ChatSource({required this.kind, this.bytes, this.imageUrl, this.nanoid, this.prompt = '', this.aspectRatio});

  /// lineart / sketch / image / result
  final String kind;
  final Uint8List? bytes;
  final String? imageUrl;
  final String? nanoid;
  final String prompt;
  final double? aspectRatio;
}

/// 送っている途中・送れなかった発言
class _Pending {
  const _Pending({required this.clientId, required this.body, this.source, this.error});

  final String clientId;
  final String body;
  final _ChatSource? source;
  final String? error;
}

/// 対話で作る（Web の /generation/chat と同じ）。AI と話しながら生成する。
/// 返事の提案はそのまま生成し（Web と同じ）、生成は今までの生成ボタンの処理（規約・コイン・プランの確認）で頼む
class GenerationChatView extends StatefulWidget {
  const GenerationChatView({super.key, required this.controller, required this.loggedIn, required this.onGenerate, required this.onOpenAdvanced, required this.onReuse, required this.onLogin});

  final GenController controller;
  final bool loggedIn;

  /// 今の設定で生成を頼む（生成画面の生成ボタンと同じ処理）。始められたら true
  final Future<bool> Function() onGenerate;

  /// 設定して作る画面を開く
  final VoidCallback onOpenAdvanced;

  /// 結果の設定を設定して作る画面に読み込む
  final ValueChanged<GenResult> onReuse;
  final VoidCallback onLogin;

  @override
  State<GenerationChatView> createState() => _GenerationChatViewState();
}

class _GenerationChatViewState extends State<GenerationChatView> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  ChatUsage? _usage;
  List<ChatSession> _sessions = [];
  int? _nextBefore;
  bool _sessionsLoading = false;

  String? _sessionId;
  String _sessionTitle = '';
  List<ChatMessage> _messages = [];
  List<ChatTask> _tasks = [];
  ChatProposal? _lastProposal;
  bool _sessionLoading = false;
  String? _sessionError;

  _Pending? _pending;
  bool _sending = false;

  /// 送ったらすぐ生成する（オフなら提案の「この内容で生成」を押すまで作らない。端末ごとに覚える）
  bool _autoGenerate = true;
  static const _autoGenerateKey = 'v2.generation.chat.autoGenerate';
  _ChatSource? _source;
  final Map<int, _ChatSource> _messageSources = {};
  int? _generatingMessageId;

  /// 生成履歴にまだ無い結果（nanoid で読んだもの）
  final Map<String, GenResult> _fetched = {};
  Timer? _poll;
  bool _fetching = false;

  /// 結果を待つ長さ（これより古い依頼は取り直さない）
  static const _waitMs = 8 * 60 * 1000;

  GenController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onController);
    unawaited(_loadAutoGenerate());
    if (widget.loggedIn) _start();
    if (kDebugMode) WidgetsBinding.instance.addPostFrameCallback((_) => _runDebugAction());
  }

  @override
  void didUpdateWidget(covariant GenerationChatView old) {
    super.didUpdateWidget(old);
    if (widget.loggedIn && !old.loggedIn) _start();
    if (!widget.loggedIn && old.loggedIn) _reset();
  }

  @override
  void dispose() {
    _c.removeListener(_onController);
    _poll?.cancel();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadAutoGenerate() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getBool(_autoGenerateKey);
      if (saved != null && mounted) setState(() => _autoGenerate = saved);
    } catch (_) {
      // 読めなくてもオン（今までの動き）で使える
    }
  }

  Future<void> _setAutoGenerate(bool value) async {
    setState(() => _autoGenerate = value);
    try {
      await (await SharedPreferences.getInstance()).setBool(_autoGenerateKey, value);
    } catch (_) {
      // 保存できなくても、この画面の間は切り替わる
    }
  }

  void _start() {
    unawaited(_loadUsage());
    unawaited(_loadSessions());
  }

  void _reset() {
    _poll?.cancel();
    setState(() {
      _usage = null;
      _sessions = [];
      _sessionId = null;
      _sessionTitle = '';
      _messages = [];
      _tasks = [];
      _lastProposal = null;
      _pending = null;
      _source = null;
      _fetched.clear();
    });
  }

  void _onController() {
    _findSiblings();
    _syncPoll();
    _runDebugAction();
  }

  bool _debugDone = false;

  /// 開発用: debug_main.dart の genDebug=chat:<文> で、読み込みが終わったら 1 回だけ送る（画面に触れずに確かめる）
  void _runDebugAction() {
    final action = GenDebug.action;
    if (!kDebugMode || _debugDone || action == null) return;
    if (action == 'chat-latest') {
      // 開発用: 一番新しい会話を開く
      if (_sessions.isEmpty) {
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) _runDebugAction();
        });
        return;
      }
      _debugDone = true;
      unawaited(_openSession(_sessions.first.id));
      return;
    }
    if (!action.startsWith('chat:')) return;
    if (_c.catalog == null || _c.viewer == null || !widget.loggedIn) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) _runDebugAction();
      });
      return;
    }
    _debugDone = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _send(action.substring(5), useSource: false);
    });
  }

  // ---------------------------------------------------------------------------
  // 会話
  // ---------------------------------------------------------------------------

  Future<void> _loadUsage() async {
    final usage = await ChatApi.usage();
    if (mounted && usage != null) setState(() => _usage = usage);
  }

  Future<void> _loadSessions({int? before}) async {
    setState(() => _sessionsLoading = true);
    final r = await ChatApi.sessions(before: before);
    if (!mounted) return;
    setState(() {
      _sessionsLoading = false;
      final data = r.data;
      if (data == null) return;
      _sessions = before == null ? data.sessions : [..._sessions, ...data.sessions];
      _nextBefore = data.nextBefore;
    });
  }

  Future<void> _openSession(String? id) async {
    _poll?.cancel();
    setState(() {
      _sessionId = id;
      _pending = null;
      _sessionError = null;
      _source = null;
      _messageSources.clear();
      _messages = [];
      _tasks = [];
      _lastProposal = null;
      _sessionTitle = id == null ? '' : (_sessions.where((s) => s.id == id).firstOrNull?.title ?? '');
      _sessionLoading = id != null;
    });
    if (id == null) return;
    final r = await ChatApi.session(id);
    if (!mounted || _sessionId != id) return;
    final data = r.data;
    setState(() {
      _sessionLoading = false;
      if (data == null) {
        _sessionError = r.code;
        return;
      }
      _messages = data.messages;
      _tasks = data.tasks;
      _lastProposal = data.lastProposal;
      if (data.session.title.isNotEmpty) _sessionTitle = data.session.title;
    });
    _scrollToBottom(animate: false);
    unawaited(_fetchResults(all: true));
  }

  String _aspectOf(String sizeType) {
    final size = GenSize.parse(sizeType);
    if (size.width <= 0 || size.height <= 0) return 'keep';
    return ChatPlanner.aspectOf(size.width / size.height);
  }

  int get _maxLoras => (_c.viewer?.loraLimit ?? 0).clamp(0, 3);

  Future<bool> _send(String raw, {_ChatSource? sourceOverride, bool useSource = true, String? retryClientId}) async {
    final text = raw.trim();
    if (text.isEmpty || _sending) return false;
    if (!widget.loggedIn) {
      context.toast(tr('ログイン（無料の登録）をすると、AI に話しかけられます', 'Log in (free sign-up) to chat with the AI'), icon: Icons.login_rounded);
      widget.onLogin();
      return false;
    }
    final catalog = _c.catalog;
    final source = sourceOverride ?? (useSource ? _source : null);
    final clientId = retryClientId ?? ChatApi.newClientId();
    final keep = catalog == null ? null : ChatPlanner.keepModel(catalog.models, _c.settings.modelId);
    final lastAssistantId = _lastAssistant?.id;
    final autoGenerate = _autoGenerate;
    setState(() {
      _sending = true;
      _pending = _Pending(clientId: clientId, body: text, source: source);
    });
    _scrollToBottom();
    final r = await ChatApi.send(
      sessionId: _sessionId,
      text: text,
      clientId: clientId,
      current: {
        'modelId': _c.settings.modelId,
        'modelName': keep?.displayName ?? '',
        'prompt': _lastProposal?.prompt ?? '',
        'loras': _c.settings.loras.map((l) => l.name).toList(),
        'aspect': _aspectOf(_c.settings.sizeType),
      },
      source: source == null ? {'kind': 'none', 'prompt': ''} : {'kind': source.kind, 'prompt': source.prompt, 'nanoid': source.nanoid ?? ''},
      maxLoras: _maxLoras,
      canImageToImage: _c.isPaid,
      canControlNet: keep != null && ChatPlanner.isStableDiffusion(keep),
      autoGenerate: autoGenerate,
    );
    if (!mounted) return false;
    final data = r.data;
    if (data == null) {
      setState(() {
        _sending = false;
        if (r.usage != null) _usage = _usage?.merge(r.usage!) ?? r.usage;
        _pending = _Pending(clientId: clientId, body: text, source: source, error: r.code);
      });
      return false;
    }
    final attachment = source == null ? null : ChatAttachment(kind: source.kind, nanoid: source.nanoid);
    setState(() {
      _sending = false;
      _pending = null;
      if (data.usage != null) _usage = _usage?.merge(data.usage!) ?? data.usage;
      _messages = [
        ..._messages.where((m) => m.id != data.userMessage.id && m.id != data.reply.id),
        data.userMessage.withAttachment(attachment),
        data.reply,
      ];
      if (data.reply.proposal != null) _lastProposal = data.reply.proposal;
      if (source != null) _messageSources[data.reply.id] = source;
      _source = null;
      if (_sessionId == null) {
        _sessionId = data.session.id;
        _sessionTitle = data.session.title;
        _sessions = [ChatSession(id: data.session.id, title: data.session.title, updatedAt: data.reply.createdAt), ..._sessions.where((s) => s.id != data.session.id)];
      }
    });
    _input.clear();
    _scrollToBottom();
    // 返事に提案があれば、そのまま生成する（指示されたら一旦そのまま作って結果を出す。Web と同じ）。「送ったらすぐ生成」がオフなら押すまで作らない
    final reply = data.reply;
    if (ChatPlanner.shouldAutoGenerate(autoGenerate: autoGenerate, previousAssistantId: lastAssistantId, replyId: reply.id, replyIntent: reply.intent, hasProposal: reply.proposal != null)) {
      unawaited(_generate(reply, reply.proposal!, sourceOverride: source));
    }
    return true;
  }

  Future<void> _retry() async {
    final p = _pending;
    if (p == null) return;
    await _send(p.body, sourceOverride: p.source, useSource: false, retryClientId: p.clientId);
  }

  ChatMessage? get _lastAssistant {
    for (final m in _messages.reversed) {
      if (!m.isUser) return m;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 生成
  // ---------------------------------------------------------------------------

  /// 提案に使う元の画像（送ったときの画像、なければ発言に残した生成結果）
  _ChatSource? _findMessageSource(ChatMessage message) {
    final known = _messageSources[message.id];
    if (known != null) return known;
    final index = _messages.indexWhere((m) => m.id == message.id);
    final user = index > 0 ? _messages[index - 1] : null;
    final nanoid = user?.attachment?.nanoid;
    if (user?.attachment?.kind == 'result' && nanoid != null && nanoid.isNotEmpty) {
      final result = _resultFor(nanoid);
      if (result?.imageUrl != null) return _toResultSource(result!);
    }
    return null;
  }

  _ChatSource _toResultSource(GenResult r) => _ChatSource(kind: 'result', imageUrl: r.imageUrl, nanoid: r.nanoid, prompt: r.prompt, aspectRatio: r.width > 0 && r.height > 0 ? r.width / r.height : null);

  Object? _planFor(ChatMessage message, ChatProposal proposal, {_ChatSource? source}) {
    final catalog = _c.catalog;
    if (catalog == null) return null;
    final s = source ?? _findMessageSource(message);
    return ChatPlanner.build(
      proposal: proposal,
      models: catalog.models,
      loras: catalog.loras,
      currentModelId: _c.settings.modelId,
      currentSizeType: _c.settings.sizeType,
      maxLoras: _maxLoras,
      hasSourceImage: s != null,
      sourceAspectRatio: s?.aspectRatio,
    );
  }

  Future<void> _generate(ChatMessage message, ChatProposal proposal, {_ChatSource? sourceOverride}) async {
    if (_generatingMessageId != null) return;
    final catalog = _c.catalog;
    if (catalog == null || _c.viewer == null) {
      context.toast(tr('読み込み中です。少し待ってからお試しください', 'Loading. Please wait a moment and try again.'), error: true);
      return;
    }
    final source = sourceOverride ?? _findMessageSource(message);
    final plan = _planFor(message, proposal, source: source);
    if (plan is! ChatPlan) {
      context.toast(
        plan == ChatPlanError.needsImage ? tr('元の画像が見つかりません。もう一度添付してから送ってください', 'The source image was not found. Please attach it again and send.') : tr('この内容では生成できません。設定を確かめてください', 'This cannot be generated. Please check the settings.'),
        error: true,
      );
      return;
    }
    setState(() => _generatingMessageId = message.id);
    try {
      Uint8List? image;
      if (plan.reference.kind != 'none' && source != null) {
        image = source.bytes ?? await _download(source.imageUrl);
        if (image == null) {
          if (mounted) context.toast(tr('元の画像を読み込めませんでした。もう一度お試しください', 'Could not load the source image. Please try again.'), error: true);
          return;
        }
      }
      if (!mounted) return;
      _c.settings.applyChatPlan(plan, image, catalog);
      final ok = await widget.onGenerate();
      final nanoids = _c.lastNanoids;
      final sessionId = _sessionId;
      if (!ok || !mounted || sessionId == null || nanoids.isEmpty) return;
      _attach(sessionId, nanoids, messageId: message.id, kind: plan.mode, settings: {
        'mode': plan.mode,
        'modelId': plan.model.id,
        'modelName': plan.model.name,
        'sizeType': plan.sizeType,
        'prompt': plan.promptText,
        'negativePrompt': plan.negativePrompt,
        'loras': plan.loras.map((l) => {'name': l.name, 'weight': l.weight}).toList(),
        'reference': plan.reference.toJson(),
        'sourceNanoid': source?.nanoid,
      });
    } finally {
      if (mounted) setState(() => _generatingMessageId = null);
    }
  }

  void _attach(String sessionId, List<String> nanoids, {required int? messageId, required String kind, Map<String, dynamic> settings = const {}}) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final known = _tasks.map((t) => t.nanoid).toSet();
    final fresh = nanoids.where(known.add).toList();
    if (fresh.isEmpty) return;
    setState(() => _tasks = [..._tasks, ...fresh.map((n) => ChatTask(nanoid: n, messageId: messageId, kind: kind, createdAt: now))]);
    unawaited(ChatApi.attachTasks(sessionId: sessionId, nanoids: fresh, messageId: messageId, kind: kind, settings: settings));
    _syncPoll();
    _scrollToBottom();
  }

  static Future<Uint8List?> _download(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (response.statusCode >= 200 && response.statusCode < 300 && response.bodyBytes.isNotEmpty) return response.bodyBytes;
    } catch (_) {}
    return null;
  }

  /// 提案のまま生成したときのコインの見込み（実際の確認は生成ボタンの処理でする）
  ({int total, int images})? _estimate(ChatPlan plan) {
    final catalog = _c.catalog;
    if (catalog == null) return null;
    final s = _c.settings.copy()..applyChatPlanFields(plan, plan.reference.kind == 'none' ? null : Uint8List(1), catalog);
    final model = catalog.model(s.modelId);
    return (total: s.requestCost(model, isPaid: _c.isPaid), images: s.imagesFor(model, isPaid: _c.isPaid));
  }

  // ---------------------------------------------------------------------------
  // 結果（生成履歴の画像をそのまま使う。画像は会話に保存しない）
  // ---------------------------------------------------------------------------

  GenResult? _resultFor(String nanoid) {
    for (final r in _c.results) {
      if (r.nanoid == nanoid) return r;
    }
    final fetched = _fetched[nanoid];
    if (fetched != null) return fetched;
    for (final r in _c.running) {
      if (r.nanoid == nanoid) return r;
    }
    return null;
  }

  bool _isWaiting(ChatTask t) {
    final r = _resultFor(t.nanoid);
    if (r != null && (r.isDone || r.isError)) return false;
    return DateTime.now().millisecondsSinceEpoch - t.createdAt * 1000 <= _waitMs;
  }

  void _syncPoll() {
    if (!mounted) return;
    final needs = widget.loggedIn && _tasks.any(_isWaiting);
    if (needs) {
      _poll ??= Timer.periodic(const Duration(seconds: 4), (_) => _fetchResults());
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  Future<void> _fetchResults({bool all = false}) async {
    if (_fetching || !widget.loggedIn) return;
    final targets = _tasks.where((t) {
      final r = _resultFor(t.nanoid);
      if (r != null && (r.isDone || r.isError) && !r.isTask) return false;
      return all || _isWaiting(t);
    }).map((t) => t.nanoid).take(40).toList();
    if (targets.isEmpty) {
      _syncPoll();
      return;
    }
    _fetching = true;
    try {
      final data = await Api.query(GenApi.resultsQuery, variables: {
        'offset': 0,
        'limit': 40,
        'where': {'nanoids': targets},
      });
      final list = data.obj('viewer')?.list('imageGenerationResults') ?? const [];
      if (!mounted) return;
      setState(() {
        for (final j in list) {
          final r = GenResult.fromJson(j);
          if (r.nanoid != null) _fetched[r.nanoid!] = r;
        }
      });
      _findSiblings();
    } catch (_) {
      // 次の回で取り直す
    } finally {
      _fetching = false;
      _syncPoll();
    }
  }

  /// 1 回の依頼で何枚も作ると、2 枚目からは別の nanoid になる（Seed は 1 枚目 +1, +2, …）。
  /// 最近の結果から、同じプロンプト・同じモデルで Seed が続いているものを同じ依頼の分として結び付ける
  void _findSiblings() {
    final sessionId = _sessionId;
    if (sessionId == null || !mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final known = _tasks.map((t) => t.nanoid).toSet();
    for (final task in List.of(_tasks)) {
      if (now - task.createdAt * 1000 > _waitMs) continue;
      final main = _resultFor(task.nanoid);
      if (main == null || !main.isDone || main.isTask) continue;
      final siblings = _c.results
          .where((r) => r.nanoid != null && r.nanoid!.isNotEmpty && !known.contains(r.nanoid) && r.prompt == main.prompt && r.modelId == main.modelId && r.seed > main.seed && r.seed < main.seed + 8)
          .toList()
        ..sort((a, b) => a.seed.compareTo(b.seed));
      if (siblings.isEmpty) continue;
      final ids = siblings.map((r) => r.nanoid!).toList();
      known.addAll(ids);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sessionId == sessionId) _attach(sessionId, ids, messageId: task.messageId, kind: task.kind);
      });
    }
  }

  // ---------------------------------------------------------------------------
  // 画像を添える
  // ---------------------------------------------------------------------------

  Future<void> _pickAttachment() async {
    FocusScope.of(context).unfocus();
    final kind = await showGenSheet<String>(
      context,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('画像を添える', 'Attach an image'), style: sheet.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (final (k, icon, label, caption) in [
                ('lineart', Icons.draw_outlined, tr('線画に色を塗る', 'Color line art'), tr('線をそのまま残して色を塗ります', 'Keeps your lines and adds color')),
                ('sketch', Icons.gesture_rounded, tr('ラフを仕上げる', 'Finish a rough sketch'), tr('ラフの構図で、きれいに描き直します', 'Redraws neatly following your sketch')),
                ('image', Icons.image_outlined, tr('画像を元にする', 'Use an image as a base'), _c.isPaid ? tr('雰囲気や構図を残して描き変えます', 'Repaints while keeping the mood and layout') : tr('ライト以上のプランで使えます', 'Requires the Lite plan or higher')),
              ])
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(icon, color: sheet.cs.primary),
                  title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(caption, style: TextStyle(color: sheet.muted, fontSize: 12.5)),
                  onTap: () => Navigator.of(sheet).pop(k),
                ),
            ],
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 92);
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final ratio = frame.image.width / frame.image.height;
      frame.image.dispose();
      if (!mounted) return;
      setState(() => _source = _ChatSource(kind: kind, bytes: bytes, aspectRatio: ratio));
      if (_input.text.trim().isEmpty) {
        _input.text = switch (kind) {
          'lineart' => tr('この線画に色を塗って', 'Color this line art'),
          'sketch' => tr('このラフをきれいに仕上げて', 'Finish this rough sketch'),
          _ => tr('この絵を元に', 'Based on this image, '),
        };
      }
      _focus.requestFocus();
    } catch (_) {
      if (mounted) context.toast(tr('画像を読み込めませんでした', 'Could not load the image'), error: true);
    }
  }

  String _sourceLabel(String kind) => switch (kind) {
    'lineart' => tr('線画（色を塗ります）', 'Line art (will be colored)'),
    'sketch' => tr('ラフ（仕上げます）', 'Rough sketch (will be finished)'),
    'image' => tr('添付した画像', 'Attached image'),
    _ => tr('生成した絵（これを元にします）', 'Generated image (used as a base)'),
  };

  // ---------------------------------------------------------------------------
  // 会話の一覧
  // ---------------------------------------------------------------------------

  Future<void> _showSessions() async {
    FocusScope.of(context).unfocus();
    if (_sessions.isEmpty && !_sessionsLoading) unawaited(_loadSessions());
    await showGenSheet<void>(
      context,
      expand: true,
      initialSize: 0.7,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          Future<void> refresh(Future<void> Function() action) async {
            await action();
            if (sheet.mounted) setSheet(() {});
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(children: [
                  Expanded(child: Text(tr('会話の履歴', 'Conversations'), style: sheet.tt.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      _newSession();
                    },
                    icon: const Icon(Icons.add_comment_outlined, size: 18),
                    label: Text(tr('新しい会話', 'New chat')),
                  ),
                ]),
              ),
              Expanded(
                child: _sessions.isEmpty
                    ? Center(
                        child: _sessionsLoading
                            ? const CircularProgressIndicator()
                            : Text(tr('まだ会話はありません', 'No conversations yet'), style: TextStyle(color: sheet.muted)),
                      )
                    : ListView.builder(
                        itemCount: _sessions.length + (_nextBefore != null ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (i >= _sessions.length) {
                            return Padding(
                              padding: const EdgeInsets.all(12),
                              child: Center(
                                child: _sessionsLoading
                                    ? const CircularProgressIndicator()
                                    : TextButton(onPressed: () => refresh(() => _loadSessions(before: _nextBefore)), child: Text(tr('もっと見る', 'Load more'))),
                              ),
                            );
                          }
                          final s = _sessions[i];
                          final selected = s.id == _sessionId;
                          return ListTile(
                            selected: selected,
                            leading: Icon(Icons.chat_bubble_outline_rounded, color: selected ? sheet.cs.primary : sheet.muted),
                            title: Text(s.title.isEmpty ? tr('無題の会話', 'Untitled') : s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: s.updatedAt > 0 ? Text(_dateLabel(s.updatedAt), style: TextStyle(color: sheet.muted, fontSize: 12)) : null,
                            onTap: () {
                              Navigator.of(sheet).pop();
                              _openSession(s.id);
                            },
                            trailing: PopupMenuButton<String>(
                              icon: const Icon(Icons.more_horiz_rounded),
                              onSelected: (v) async {
                                if (v == 'rename') await refresh(() => _rename(s));
                                if (v == 'delete') await refresh(() => _delete(s));
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(value: 'rename', child: Text(tr('名前を変える', 'Rename'))),
                                PopupMenuItem(value: 'delete', child: Text(tr('会話を消す', 'Delete'), style: TextStyle(color: sheet.cs.error))),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _dateLabel(int seconds) {
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    final now = DateTime.now();
    final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return hm;
    return '${d.month}/${d.day} $hm';
  }

  Future<void> _rename(ChatSession s) async {
    final controller = TextEditingController(text: s.title);
    final title = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('会話の名前', 'Conversation name')),
        content: TextField(controller: controller, autofocus: true, maxLength: 60),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(tr('キャンセル', 'Cancel'))),
          TextButton(onPressed: () => Navigator.of(dialog).pop(controller.text.trim()), child: Text(tr('保存', 'Save'))),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.isEmpty || !mounted) return;
    final ok = await ChatApi.rename(s.id, title);
    if (!mounted) return;
    if (!ok) {
      context.toast(tr('名前を変えられませんでした', 'Could not rename'), error: true);
      return;
    }
    setState(() {
      _sessions = _sessions.map((x) => x.id == s.id ? ChatSession(id: x.id, title: title, updatedAt: x.updatedAt) : x).toList();
      if (_sessionId == s.id) _sessionTitle = title;
    });
  }

  Future<void> _delete(ChatSession s) async {
    final ok = await showConfirmSheet(context, title: tr('この会話を消しますか？', 'Delete this conversation?'), message: tr('作った絵は生成履歴に残ります', 'Generated images stay in your history'), confirmLabel: tr('消す', 'Delete'), destructive: true);
    if (!ok || !mounted) return;
    final deleted = await ChatApi.delete(s.id);
    if (!mounted) return;
    if (!deleted) {
      context.toast(tr('消せませんでした', 'Could not delete'), error: true);
      return;
    }
    setState(() => _sessions = _sessions.where((x) => x.id != s.id).toList());
    if (_sessionId == s.id) await _openSession(null);
  }

  void _newSession() {
    _openSession(null);
    _input.clear();
  }

  // ---------------------------------------------------------------------------
  // 表示
  // ---------------------------------------------------------------------------

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(target, duration: Ds.normal, curve: Ds.curve);
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  String _errorText(String code) => switch (code) {
    'login' => tr('ログインすると話しかけられます', 'Log in to chat'),
    'limit' => tr('今日の会話の回数の上限です。明日また話しかけてください（設定して作る画面はいつも通り使えます）', 'You reached today\'s chat limit. Try again tomorrow (the settings screen works as usual).'),
    'site_limit' => tr('今日は対話で作るが混み合っています。明日また話しかけてください（設定して作る画面はいつも通り使えます）', 'Chat is busy today. Try again tomorrow (the settings screen works as usual).'),
    'too_fast' => tr('少し待ってから送ってください', 'Please wait a moment before sending'),
    'disabled' => tr('対話で作るは、いまお休みしています。設定して作る画面をお使いください', 'Chat creation is paused right now. Please use the settings screen.'),
    'too_long' => tr('文が長すぎます', 'The message is too long'),
    'session_full' => tr('この会話はいっぱいです。新しい会話を始めてください', 'This conversation is full. Please start a new one.'),
    'not_found' => tr('会話が見つかりません', 'Conversation not found'),
    'offline' => tr('通信できませんでした。電波の良いところでもう一度お試しください', 'Could not connect. Please try again with a better connection.'),
    _ => tr('うまく返事ができませんでした。もう一度送ってください', 'Could not reply. Please send again.'),
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final disabled = _usage?.enabled == false;
        return Column(
          children: [
            _topBar(),
            Expanded(
              child: GestureDetector(
                onTap: () => FocusScope.of(context).unfocus(),
                child: _sessionLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _sessionError != null
                        ? StateView(icon: Icons.chat_bubble_outline_rounded, title: _errorText(_sessionError!), actionLabel: tr('新しい会話', 'New chat'), onAction: _newSession)
                        : (_messages.isEmpty && _pending == null)
                            ? _empty()
                            : _list(),
              ),
            ),
            if (disabled)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(_errorText('disabled'), textAlign: TextAlign.center, style: TextStyle(color: context.muted, fontSize: 12.5)),
              ),
            _composer(disabled: disabled),
          ],
        );
      },
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
      child: Row(children: [
        IconButton(
          tooltip: tr('会話の履歴', 'Conversations'),
          onPressed: widget.loggedIn ? _showSessions : widget.onLogin,
          icon: const Icon(Icons.menu_rounded),
        ),
        Expanded(
          child: Text(
            _sessionId == null ? tr('新しい会話', 'New chat') : (_sessionTitle.isEmpty ? tr('会話', 'Chat') : _sessionTitle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
        ),
        if (_sessionId != null)
          IconButton(tooltip: tr('新しい会話', 'New chat'), onPressed: _newSession, icon: const Icon(Icons.add_comment_outlined)),
      ]),
    );
  }

  Widget _empty() {
    final examples = [
      tr('白髪で赤い目の女の子。夜の街、アニメ風', 'A girl with white hair and red eyes, night city, anime style'),
      tr('猫耳のメイドさんが紅茶をいれているところ', 'A cat-eared maid pouring tea'),
      tr('夕焼けの海辺で振り返る女の子、やさしい雰囲気', 'A girl looking back on a beach at sunset, gentle mood'),
      tr('桜並木の下を歩く制服の男の子', 'A boy in uniform walking under cherry trees'),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
      children: [
        const Center(child: _Avatar(size: 56)),
        const SizedBox(height: 14),
        Text(tr('どんな絵を作りたいですか？', 'What would you like to create?'), textAlign: TextAlign.center, style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        Text(
          tr('日本語で話しかけるだけで、AI が内容・モデル・サイズを考えて生成します。\n結果を見ながら「もっと明るく」「髪を長く」のように直せます。', 'Just describe it — the AI picks the content, model and size and generates it.\nThen refine it like "brighter" or "longer hair".'),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.muted, height: 1.55, fontSize: 13.5),
        ),
        const SizedBox(height: 20),
        for (final e in examples)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Pressable(
              onTap: () => _send(e, useSource: false),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: context.surfaceCard, borderRadius: Ds.br(14), border: Border.all(color: context.hairline)),
                child: Row(children: [
                  Icon(Icons.auto_awesome_outlined, size: 17, color: context.cs.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(e, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                ]),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(tr('コインは生成するときだけ使います（話しかけるだけなら無料）', 'Coins are used only when generating (chatting is free)'), textAlign: TextAlign.center, style: TextStyle(color: context.muted, fontSize: 12)),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: widget.onOpenAdvanced,
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: Text(tr('自分で設定して作る', 'Set it up yourself')),
          ),
        ),
      ],
    );
  }

  Widget _list() {
    final tasksByMessage = <int?, List<ChatTask>>{};
    for (final t in _tasks) {
      (tasksByMessage[t.messageId] ??= []).add(t);
    }
    final children = <Widget>[];
    for (final m in _messages) {
      children.add(m.isUser ? _userBubble(m.body, m.attachment?.kind) : _assistantBubble(m));
      final tasks = tasksByMessage[m.id];
      if (tasks != null && tasks.isNotEmpty) children.add(_results(tasks));
    }
    final orphan = tasksByMessage[null];
    if (orphan != null && orphan.isNotEmpty) children.add(_results(orphan));
    final p = _pending;
    if (p != null) {
      children.add(_userBubble(p.body, p.source?.kind));
      if (p.error == null) {
        children.add(const _Typing());
      } else {
        children.add(_errorBubble(p.error!));
      }
    }
    return ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(12, 8, 12, 12), children: children);
  }

  Widget _userBubble(String body, String? attachmentKind) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(left: 48, bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: context.cs.primary, borderRadius: const BorderRadius.only(topLeft: Ds.r16, topRight: Ds.r16, bottomLeft: Ds.r16, bottomRight: Radius.circular(4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (attachmentKind != null) ...[
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.image_outlined, size: 14, color: context.cs.onPrimary.withValues(alpha: 0.85)),
              const SizedBox(width: 4),
              Flexible(child: Text(_sourceLabel(attachmentKind), style: TextStyle(color: context.cs.onPrimary.withValues(alpha: 0.85), fontSize: 11.5, fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 4),
          ],
          SelectableText(body, style: TextStyle(color: context.cs.onPrimary, fontSize: 14.5, height: 1.45)),
        ]),
      ),
    );
  }

  Widget _assistantBubble(ChatMessage m) {
    final proposal = m.proposal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, right: 24),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Avatar(size: 30),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m.body.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: context.skeleton, borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), topRight: Ds.r16, bottomLeft: Ds.r16, bottomRight: Ds.r16)),
                child: SelectableText(m.body, style: const TextStyle(fontSize: 14.5, height: 1.5)),
              ),
            if (proposal != null) ...[
              const SizedBox(height: 8),
              _proposalCard(m, proposal),
            ],
          ]),
        ),
      ]),
    );
  }

  Widget _errorBubble(String code) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, right: 24),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Avatar(size: 30),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
            decoration: BoxDecoration(color: context.cs.errorContainer.withValues(alpha: 0.5), borderRadius: Ds.br(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_errorText(code), style: const TextStyle(fontSize: 13.5, height: 1.45)),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => setState(() => _pending = null), child: Text(tr('閉じる', 'Dismiss'))),
                if (code != 'limit' && code != 'site_limit' && code != 'disabled' && code != 'session_full') TextButton(onPressed: _retry, child: Text(tr('もう一度送る', 'Send again'))),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  String _sizeLabel(String sizeType) {
    final s = GenSize.parse(sizeType);
    final shape = switch (ChatPlanner.aspectOf(s.width / (s.height == 0 ? 1 : s.height))) {
      'portrait' => tr('縦長', 'Portrait'),
      'landscape' => tr('横長', 'Landscape'),
      _ => tr('正方形', 'Square'),
    };
    return '$shape ${s.width}×${s.height}';
  }

  String _modeLabel(String mode) => switch (mode) {
    'variation' => tr('バリエーション', 'Variation'),
    'edit_image' => tr('画像を元に描き変え', 'Repaint from image'),
    'lineart_to_image' => tr('線画に色を塗る', 'Color line art'),
    'sketch_to_image' => tr('ラフを仕上げる', 'Finish sketch'),
    'image_to_lineart' => tr('線画にする', 'Make line art'),
    _ => tr('文章から生成', 'Text to image'),
  };

  Widget _proposalCard(ChatMessage m, ChatProposal proposal) {
    final plan = _planFor(m, proposal);
    final generating = _generatingMessageId == m.id;
    final busy = _generatingMessageId != null || _c.submitting;
    final estimate = plan is ChatPlan ? _estimate(plan) : null;
    Widget row(IconData icon, String label, String value, {bool highlight = false}) => Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 15, color: context.muted),
        const SizedBox(width: 6),
        SizedBox(width: 56, child: Text(label, style: TextStyle(color: context.muted, fontSize: 12.5))),
        Expanded(child: Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: highlight ? context.cs.primary : null))),
      ]),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: context.surfaceCard, borderRadius: Ds.br(16), border: Border.all(color: context.cs.primary.withValues(alpha: 0.35))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.auto_awesome_rounded, size: 17, color: context.cs.primary),
          const SizedBox(width: 6),
          Expanded(child: Text(proposal.title.isEmpty ? tr('この内容で作ります', 'Proposed settings') : proposal.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5))),
        ]),
        if (proposal.changes.isNotEmpty) ...[
          const SizedBox(height: 6),
          for (final c in proposal.changes.take(5))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('・$c', style: const TextStyle(fontSize: 13, height: 1.4)),
            ),
        ],
        const SizedBox(height: 4),
        if (plan is ChatPlan) ...[
          if (plan.mode != 'text') row(Icons.layers_outlined, tr('作り方', 'Mode'), _modeLabel(plan.mode)),
          row(Icons.palette_outlined, tr('モデル', 'Model'), plan.model.displayName, highlight: plan.isModelChanged),
          row(Icons.crop_rounded, tr('サイズ', 'Size'), _sizeLabel(plan.sizeType)),
          if (plan.loras.isNotEmpty) row(Icons.extension_outlined, 'LoRA', plan.loras.map((l) => _c.catalog?.lora(l.name)?.name ?? l.name).join('、')),
          if (plan.droppedLoras.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tr('モデルに合わない・数を超えた LoRA は外しました', 'Some LoRAs were removed (not compatible or over the limit)'), style: TextStyle(color: context.muted, fontSize: 11.5)),
            ),
          if (estimate != null) row(Icons.toll_rounded, tr('コイン', 'Coins'), tr('${estimate.total} コイン（${estimate.images} 枚）', '${estimate.total} coins (${estimate.images} images)')),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              plan == ChatPlanError.needsImage ? tr('元の画像を添えて送ると生成できます', 'Attach the source image and send to generate') : tr('この内容は生成できません', 'This cannot be generated'),
              style: TextStyle(color: context.muted, fontSize: 12.5),
            ),
          ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: GradientButton(
              label: generating ? tr('準備中…', 'Preparing…') : tr('この内容で生成', 'Generate this'),
              icon: Icons.auto_awesome_rounded,
              loading: generating,
              height: 42,
              onPressed: plan is ChatPlan && !busy ? () => _generate(m, proposal) : null,
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: tr('設定を開いて調整', 'Adjust in settings'),
            onPressed: plan is ChatPlan && !busy ? () => _openInSettings(m, plan) : null,
            icon: const Icon(Icons.tune_rounded),
          ),
        ]),
      ]),
    );
  }

  Future<void> _openInSettings(ChatMessage m, ChatPlan plan) async {
    final catalog = _c.catalog;
    if (catalog == null) return;
    Uint8List? image;
    if (plan.reference.kind != 'none') {
      final source = _findMessageSource(m);
      image = source?.bytes ?? await _download(source?.imageUrl);
    }
    if (!mounted) return;
    _c.settings.applyChatPlan(plan, image, catalog);
    widget.onOpenAdvanced();
    context.toast(tr('提案の内容を設定に入れました', 'Loaded the proposal into settings'), icon: Icons.tune_rounded);
  }

  Widget _results(List<ChatTask> tasks) {
    return Padding(
      padding: const EdgeInsets.only(left: 38, bottom: 12),
      child: LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth > 520 ? 3 : 2;
        final size = (box.maxWidth - (cols - 1) * 6) / cols;
        return Wrap(spacing: 6, runSpacing: 6, children: [
          for (final t in tasks) SizedBox(width: size, child: _resultTile(t)),
        ]);
      }),
    );
  }

  Widget _resultTile(ChatTask t) {
    final r = _resultFor(t.nanoid);
    if (r != null && r.isDone && !r.isTask && r.imageUrl != null) {
      return Pressable(
        onTap: () => _showResult(r),
        child: AspectRatio(
          aspectRatio: r.aspect.clamp(0.5, 2.0),
          child: AppImage(r.thumbnailUrl ?? r.imageUrl, radius: 12, memCacheWidth: 600),
        ),
      );
    }
    final expired = DateTime.now().millisecondsSinceEpoch - t.createdAt * 1000 > _waitMs;
    final failed = r != null && r.isError;
    final progress = _c.progress[t.nanoid];
    Widget body;
    if (failed || (expired && r == null)) {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(failed ? Icons.error_outline_rounded : Icons.image_not_supported_outlined, color: context.muted),
        const SizedBox(height: 4),
        Text(failed ? tr('生成できませんでした', 'Generation failed') : tr('見つかりませんでした', 'Not found'), style: TextStyle(color: context.muted, fontSize: 11.5)),
      ]);
    } else {
      final percent = progress == null ? null : (progress.progress * 100).round();
      final preview = progress?.preview;
      body = Stack(fit: StackFit.expand, children: [
        if (preview != null && preview.contains(','))
          Opacity(opacity: 0.85, child: ClipRRect(borderRadius: Ds.br(12), child: Image.memory(base64Decode(preview.split(',').last), fit: BoxFit.cover, gaplessPlayback: true))),
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, value: percent == null || percent <= 0 ? null : percent / 100)),
            const SizedBox(height: 6),
            Text(
              progress?.queuePosition != null && progress!.queuePosition! > 0
                  ? tr('順番待ち ${progress.queuePosition}', 'Queue ${progress.queuePosition}')
                  : percent != null && percent > 0
                      ? '$percent%'
                      : tr('生成中…', 'Generating…'),
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: context.cs.onSurface.withValues(alpha: 0.75)),
            ),
          ]),
        ),
      ]);
    }
    return AspectRatio(
      aspectRatio: r?.aspect.clamp(0.5, 2.0) ?? 0.75,
      child: Container(decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(12)), alignment: Alignment.center, child: body),
    );
  }

  Future<void> _showResult(GenResult r) async {
    final action = await showGenSheet<String>(
      context,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ConstrainedBox(constraints: const BoxConstraints(maxHeight: 260), child: AppImage(r.thumbnailUrl ?? r.imageUrl, fit: BoxFit.contain, radius: 12)),
            const SizedBox(height: 8),
            for (final (k, icon, label) in [
              ('view', Icons.open_in_full_rounded, tr('大きく見る・保存', 'View / save')),
              ('source', Icons.edit_outlined, tr('この絵を元に直す', 'Refine this image')),
              ('lineart', Icons.draw_outlined, tr('この絵を線画にする', 'Turn into line art')),
              ('reuse', Icons.tune_rounded, tr('この設定を設定して作る画面で開く', 'Open these settings')),
            ])
              ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 4), leading: Icon(icon, color: sheet.cs.primary), title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)), onTap: () => Navigator.of(sheet).pop(k)),
          ]),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'view':
        final index = _c.results.indexWhere((x) => x.nanoid == r.nanoid);
        if (index >= 0) {
          await openResultViewer(context, controller: _c, initialIndex: index, onReuse: widget.onReuse);
        } else {
          await _openImage(r.imageUrl);
        }
      case 'source':
        setState(() => _source = _toResultSource(r));
        if (_input.text.trim().isEmpty) _input.text = tr('この絵の', 'In this image, ');
        _focus.requestFocus();
        context.toast(tr('この絵を元にします。どう変えたいか送ってください', 'This image will be used. Tell me how to change it.'), icon: Icons.edit_outlined);
      case 'lineart':
        await _send(tr('この絵を線画にして', 'Turn this image into line art'), sourceOverride: _toResultSource(r));
      case 'reuse':
        widget.onReuse(r);
        widget.onOpenAdvanced();
    }
  }

  Future<void> _openImage(String? url) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (dialog) => GestureDetector(
        onTap: () => Navigator.of(dialog).pop(),
        child: InteractiveViewer(child: Center(child: AppImage(url, fit: BoxFit.contain))),
      ),
    );
  }

  Widget _composer({required bool disabled}) {
    final last = _lastAssistant;
    final quick = !_sending && _pending == null && last != null ? last.quickReplies : const <String>[];
    final source = _source;
    final usage = _usage;
    final maxText = usage?.maxText ?? 500;
    return Container(
      decoration: BoxDecoration(color: context.cs.surface, border: Border(top: BorderSide(color: context.hairline))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (quick.isNotEmpty)
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: quick.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) => AppChip(quick[i], onTap: disabled ? null : () => _send(quick[i])),
                ),
              ),
            if (quick.isNotEmpty) const SizedBox(height: 6),
            if (source != null)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
                decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(12)),
                child: Row(children: [
                  ClipRRect(
                    borderRadius: Ds.br(8),
                    child: SizedBox(width: 40, height: 40, child: source.bytes != null ? Image.memory(source.bytes!, fit: BoxFit.cover) : AppImage(source.imageUrl)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_sourceLabel(source.kind), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
                  IconButton(onPressed: () => setState(() => _source = null), icon: const Icon(Icons.close_rounded, size: 18)),
                ]),
              ),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                tooltip: tr('画像を添える', 'Attach an image'),
                onPressed: disabled || _sending ? null : (widget.loggedIn ? _pickAttachment : widget.onLogin),
                icon: const Icon(Icons.add_photo_alternate_outlined),
              ),
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  enabled: !disabled,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: maxText,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: _messages.isEmpty ? tr('作りたい絵を送ってください', 'Describe the image you want') : tr('どう直したいか送ってください', 'Tell me what to change'),
                    counterText: '',
                    isDense: true,
                    filled: true,
                    fillColor: context.skeleton,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    border: OutlineInputBorder(borderRadius: Ds.br(22), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              ListenableBuilder(
                listenable: _input,
                builder: (context, _) {
                  final can = !disabled && !_sending && _input.text.trim().isNotEmpty;
                  return IconButton.filled(
                    tooltip: tr('送る', 'Send'),
                    onPressed: can ? () => _send(_input.text) : null,
                    icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)) : const Icon(Icons.arrow_upward_rounded),
                  );
                },
              ),
            ]),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(children: [
                Switch(value: _autoGenerate, onChanged: _setAutoGenerate, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                const SizedBox(width: 4),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _setAutoGenerate(!_autoGenerate),
                    child: Text(
                      _autoGenerate
                          ? tr('送ったらすぐ生成（提案をそのまま生成してコインを使います）', 'Generate right away (uses coins on each proposal)')
                          : tr('押すまで生成しない（「この内容で生成」でコインを使います）', 'Wait for me (coins are used when you tap “Generate this”)'),
                      style: TextStyle(color: context.muted, fontSize: 11.5),
                    ),
                  ),
                ),
              ]),
            ),
            if (usage != null && widget.loggedIn && usage.limit > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('今日あと ${usage.remaining} 回話しかけられます', '${usage.remaining} messages left today'), textAlign: TextAlign.center, style: TextStyle(color: context.muted, fontSize: 11)),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(gradient: Ds.brandGradient, shape: BoxShape.circle),
      child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: size * 0.55),
    );
  }
}

/// 返事を考えている間の「…」
class _Typing extends StatefulWidget {
  const _Typing();

  @override
  State<_Typing> createState() => _TypingState();
}

class _TypingState extends State<_Typing> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        const _Avatar(size: 30),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: context.skeleton, borderRadius: Ds.br(16)),
          child: AnimatedBuilder(
            animation: _anim,
            builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: context.cs.onSurface.withValues(alpha: 0.25 + 0.55 * (((_anim.value * 3 - i) % 3) < 1 ? 1 : 0)),
                    shape: BoxShape.circle,
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        Text(tr('考えています…', 'Thinking…'), style: TextStyle(color: context.muted, fontSize: 12)),
      ]),
    );
  }
}
