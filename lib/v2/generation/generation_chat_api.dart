import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:aipictors/v2/generation/generation_api.dart';
import 'package:aipictors/v2/generation/generation_chat_plan.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// 対話で作る（Web の /generation/chat）の API（www.aipictors.com の /api/generation/chat/*）。
/// AI の返事・回数の上限・会話の保存はサーバー側。会話を送っても生成はしない
/// （生成は「この内容で生成」から今までの生成の仕組みで頼む）
class ChatApi {
  ChatApi._();

  static final _client = http.Client();

  static Future<Map<String, String>> _headers({bool json = false}) async {
    String? token;
    try {
      token = await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {}
    return {
      'accept': 'application/json',
      if (json) 'content-type': 'application/json',
      if (token != null) 'authorization': 'Bearer $token',
    };
  }

  static Future<ChatResult<Map<String, dynamic>>> _request(String op, {Map<String, dynamic>? body, String query = ''}) async {
    try {
      final uri = Uri.parse('${GenApi.webOrigin}/api/generation/chat/$op${query.isEmpty ? '' : '?$query'}');
      final headers = await _headers(json: body != null);
      final response = await (body == null ? _client.get(uri, headers: headers) : _client.post(uri, headers: headers, body: jsonEncode(body))).timeout(const Duration(seconds: 40));
      Map<String, dynamic>? json;
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {}
      final data = json?['data'];
      if (response.statusCode >= 200 && response.statusCode < 300 && data is Map<String, dynamic>) return ChatResult.ok(data);
      final code = response.statusCode == 401 ? 'login' : (json?['code']?.toString() ?? (response.statusCode == 429 ? 'limit' : 'failed'));
      final usage = data is Map<String, dynamic> && data['usage'] is Map<String, dynamic> ? ChatUsage.fromJson(data['usage'] as Map<String, dynamic>) : null;
      return ChatResult.error(code, usage: usage);
    } on SocketException {
      return const ChatResult.error('offline');
    } catch (_) {
      return const ChatResult.error('failed');
    }
  }

  /// 入口を出すか（未ログインでも答える）と、今日の残り回数
  static Future<ChatUsage?> usage() async {
    final r = await _request('usage');
    final data = r.data;
    return data == null ? null : ChatUsage.fromJson(data);
  }

  static Future<ChatResult<({List<ChatSession> sessions, int? nextBefore})>> sessions({int? before}) async {
    final r = await _request('sessions', query: before == null ? '' : 'before=$before');
    final data = r.data;
    if (data == null) return ChatResult.error(r.code ?? 'failed');
    final list = data['sessions'];
    final next = data['nextBefore'];
    return ChatResult.ok((
      sessions: list is List ? list.whereType<Map<String, dynamic>>().map(ChatSession.fromJson).toList() : <ChatSession>[],
      nextBefore: next is num ? next.toInt() : null,
    ));
  }

  static Future<ChatResult<ChatSessionDetail>> session(String id) async {
    final r = await _request('session', query: 'id=${Uri.encodeQueryComponent(id)}');
    final data = r.data;
    if (data == null) return ChatResult.error(r.code ?? 'failed');
    return ChatResult.ok(ChatSessionDetail.fromJson(data));
  }

  static Future<ChatResult<ChatSendResult>> send({
    required String? sessionId,
    required String text,
    required String clientId,
    required Map<String, dynamic> current,
    required Map<String, dynamic> source,
    required int maxLoras,
    required bool canImageToImage,
    required bool canControlNet,
    bool autoGenerate = true,
  }) async {
    final r = await _request('message', body: {
      if (sessionId != null) 'sessionId': sessionId,
      'text': text,
      'clientId': clientId,
      'current': current,
      'source': source,
      'maxLoras': maxLoras,
      'canImageToImage': canImageToImage,
      'canControlNet': canControlNet,
      // 返事の言い方が変わる（すぐ生成しないときは「この内容で生成」を押してもらう言い方）
      'autoGenerate': autoGenerate,
    });
    final data = r.data;
    if (data == null) return ChatResult.error(r.code ?? 'failed', usage: r.usage);
    return ChatResult.ok(ChatSendResult.fromJson(data));
  }

  /// 会話から頼んだ生成を結び付ける（同じ nanoid は 1 回だけ）
  static Future<void> attachTasks({required String sessionId, required List<String> nanoids, required int? messageId, required String kind, required Map<String, dynamic> settings}) async {
    await _request('tasks', body: {'sessionId': sessionId, 'nanoids': nanoids, 'messageId': messageId, 'kind': kind, 'settings': settings});
  }

  static Future<bool> rename(String sessionId, String title) async => (await _request('rename', body: {'sessionId': sessionId, 'title': title})).data != null;

  static Future<bool> delete(String sessionId) async => (await _request('delete', body: {'sessionId': sessionId})).data != null;

  /// 送り直しで同じ発言を 2 回処理しないための id
  static String newClientId() {
    final r = math.Random();
    return 'c${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${List.generate(8, (_) => r.nextInt(36).toRadixString(36)).join()}';
  }
}

class ChatResult<T> {
  const ChatResult.ok(T this.data) : code = null, usage = null;

  const ChatResult.error(String this.code, {this.usage}) : data = null;

  final T? data;

  /// login / limit / site_limit / too_fast / disabled / too_long / empty / session_full / not_found / failed / offline
  final String? code;
  final ChatUsage? usage;
}

class ChatUsage {
  const ChatUsage({required this.enabled, required this.limit, required this.used, required this.remaining, required this.maxText});

  final bool enabled;
  final int limit;
  final int used;
  final int remaining;
  final int maxText;

  factory ChatUsage.fromJson(Map<String, dynamic> j) => ChatUsage(
    enabled: j['enabled'] != false,
    limit: _int(j['limit']),
    used: _int(j['used']),
    remaining: _int(j['remaining']),
    maxText: _int(j['maxText'], 500),
  );

  ChatUsage merge(ChatUsage other) => ChatUsage(enabled: enabled, limit: other.limit, used: other.used, remaining: other.remaining, maxText: other.maxText);
}

class ChatSession {
  const ChatSession({required this.id, required this.title, required this.updatedAt});

  final String id;
  final String title;
  final int updatedAt;

  factory ChatSession.fromJson(Map<String, dynamic> j) => ChatSession(id: j['id']?.toString() ?? '', title: j['title']?.toString() ?? '', updatedAt: _int(j['updatedAt']));
}

/// 発言に添えた画像の種類（中身はサーバーに残さない）
class ChatAttachment {
  const ChatAttachment({required this.kind, this.nanoid});

  /// lineart / sketch / image / result
  final String kind;
  final String? nanoid;

  static ChatAttachment? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind']?.toString() ?? 'none';
    if (kind == 'none') return null;
    return ChatAttachment(kind: kind, nanoid: j['nanoid']?.toString());
  }
}

class ChatMessage {
  const ChatMessage({required this.id, required this.role, required this.body, required this.intent, required this.quickReplies, required this.proposal, required this.attachment, required this.createdAt});

  final int id;

  /// user / assistant
  final String role;
  final String body;

  /// chat / ask / propose
  final String? intent;
  final List<String> quickReplies;
  final ChatProposal? proposal;
  final ChatAttachment? attachment;
  final int createdAt;

  bool get isUser => role == 'user';

  ChatMessage withAttachment(ChatAttachment? a) => ChatMessage(id: id, role: role, body: body, intent: intent, quickReplies: quickReplies, proposal: proposal, attachment: a ?? attachment, createdAt: createdAt);

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final quick = j['quickReplies'];
    return ChatMessage(
      id: _int(j['id']),
      role: j['role']?.toString() ?? 'assistant',
      body: j['body']?.toString() ?? '',
      intent: j['intent']?.toString(),
      quickReplies: quick is List ? quick.map((q) => q.toString()).where((q) => q.isNotEmpty).toList() : const [],
      proposal: ChatProposal.fromJson(j['proposal']),
      attachment: ChatAttachment.fromJson(j['attachment']),
      createdAt: _int(j['createdAt']),
    );
  }
}

class ChatTask {
  const ChatTask({required this.nanoid, required this.messageId, required this.kind, required this.createdAt});

  final String nanoid;
  final int? messageId;
  final String kind;

  /// 秒
  final int createdAt;

  factory ChatTask.fromJson(Map<String, dynamic> j) => ChatTask(
    nanoid: j['nanoid']?.toString() ?? '',
    messageId: j['messageId'] is num ? (j['messageId'] as num).toInt() : null,
    kind: j['kind']?.toString() ?? 'text',
    createdAt: _int(j['createdAt']),
  );
}

class ChatSessionDetail {
  const ChatSessionDetail({required this.session, required this.messages, required this.tasks, required this.lastProposal});

  final ChatSession session;
  final List<ChatMessage> messages;
  final List<ChatTask> tasks;
  final ChatProposal? lastProposal;

  factory ChatSessionDetail.fromJson(Map<String, dynamic> j) {
    final session = j['session'] is Map<String, dynamic> ? j['session'] as Map<String, dynamic> : const <String, dynamic>{};
    final messages = j['messages'];
    final tasks = j['tasks'];
    return ChatSessionDetail(
      session: ChatSession.fromJson(session),
      messages: messages is List ? messages.whereType<Map<String, dynamic>>().map(ChatMessage.fromJson).toList() : const [],
      tasks: tasks is List ? tasks.whereType<Map<String, dynamic>>().map(ChatTask.fromJson).where((t) => t.nanoid.isNotEmpty).toList() : const [],
      lastProposal: ChatProposal.fromJson(session['lastProposal']),
    );
  }
}

class ChatSendResult {
  const ChatSendResult({required this.session, required this.userMessage, required this.reply, required this.usage});

  final ChatSession session;
  final ChatMessage userMessage;
  final ChatMessage reply;
  final ChatUsage? usage;

  factory ChatSendResult.fromJson(Map<String, dynamic> j) => ChatSendResult(
    session: ChatSession.fromJson(j['session'] is Map<String, dynamic> ? j['session'] as Map<String, dynamic> : const {}),
    userMessage: ChatMessage.fromJson(j['userMessage'] is Map<String, dynamic> ? j['userMessage'] as Map<String, dynamic> : const {}),
    reply: ChatMessage.fromJson(j['reply'] is Map<String, dynamic> ? j['reply'] as Map<String, dynamic> : const {}),
    usage: j['usage'] is Map<String, dynamic> ? ChatUsage.fromJson(j['usage'] as Map<String, dynamic>) : null,
  );
}

int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : (int.tryParse(v?.toString() ?? '') ?? fallback);
