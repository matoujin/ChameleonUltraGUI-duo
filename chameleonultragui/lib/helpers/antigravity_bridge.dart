import 'dart:convert';

import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';
import 'package:http/http.dart' as http;

const String defaultAntigravityBridgeRepo = 'matoujin/duo-agent-bridge';

class BridgeIssueSummary {
  final int number;
  final String title;
  final String state;
  final String body;
  final String htmlUrl;
  final int commentsCount;
  final List<String> labels;
  final String updatedAt;

  const BridgeIssueSummary({
    required this.number,
    required this.title,
    required this.state,
    required this.body,
    required this.htmlUrl,
    required this.commentsCount,
    required this.labels,
    required this.updatedAt,
  });

  factory BridgeIssueSummary.fromJson(Map<String, dynamic> json) {
    final rawLabels = (json['labels'] as List<dynamic>? ?? const []);
    return BridgeIssueSummary(
      number: json['number'] as int,
      title: (json['title'] as String? ?? '').trim(),
      state: json['state'] as String? ?? 'open',
      body: json['body'] as String? ?? '',
      htmlUrl: json['html_url'] as String? ?? '',
      commentsCount: json['comments'] as int? ?? 0,
      labels: rawLabels
          .whereType<Map<String, dynamic>>()
          .map((e) => e['name'] as String? ?? '')
          .where((s) => s.isNotEmpty)
          .toList(),
      updatedAt: (json['updated_at'] as String? ?? '').split('T').first,
    );
  }
}

class BridgeIssueComment {
  final int id;
  final String author;
  final String body;
  final String createdAt;

  const BridgeIssueComment({
    required this.id,
    required this.author,
    required this.body,
    required this.createdAt,
  });

  factory BridgeIssueComment.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>?;
    return BridgeIssueComment(
      id: json['id'] as int? ?? 0,
      author: user?['login'] as String? ?? 'unknown',
      body: json['body'] as String? ?? '',
      createdAt: json['created_at'] as String? ?? '',
    );
  }
}

class AntigravityBridgeClient {
  final String repo;
  final String token;

  const AntigravityBridgeClient({
    required this.repo,
    required this.token,
  });

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'ChameleonUltraGUI-duo/1.4.0',
        'Content-Type': 'application/json',
      };

  Uri _uri(String path) => Uri.parse('https://api.github.com/repos/$repo/$path');

  Future<String> testConnection() async {
    final resp = await http
        .get(Uri.parse('https://api.github.com/repos/$repo'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('GitHub API ${resp.statusCode}: ${_extractError(resp.body)}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final fullName = data['full_name'] as String? ?? repo;
    final isPrivate = data['private'] == true ? 'private' : 'public';
    return '$fullName ($isPrivate)';
  }

  Future<List<BridgeIssueSummary>> listIssues({String state = 'open'}) async {
    final resp = await http
        .get(_uri('issues?state=$state&per_page=20'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('GitHub API ${resp.statusCode}: ${_extractError(resp.body)}');
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .where((item) => !item.containsKey('pull_request'))
        .map(BridgeIssueSummary.fromJson)
        .toList();
  }

  Future<List<BridgeIssueComment>> listComments(int issueNumber) async {
    final resp = await http
        .get(_uri('issues/$issueNumber/comments?per_page=50'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('GitHub API ${resp.statusCode}: ${_extractError(resp.body)}');
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(BridgeIssueComment.fromJson)
        .toList();
  }

  Future<BridgeIssueSummary> createIssue({
    required String title,
    required String body,
    required List<String> labels,
  }) async {
    final resp = await http
        .post(
          _uri('issues'),
          headers: _headers,
          body: jsonEncode({
            'title': title,
            'body': body,
            'labels': labels,
          }),
        )
        .timeout(const Duration(seconds: 25));
    if (resp.statusCode != 201) {
      throw Exception('GitHub API ${resp.statusCode}: ${_extractError(resp.body)}');
    }
    return BridgeIssueSummary.fromJson(
      jsonDecode(resp.body) as Map<String, dynamic>,
    );
  }

  Future<BridgeIssueComment> postComment({
    required int issueNumber,
    required String body,
  }) async {
    final resp = await http
        .post(
          _uri('issues/$issueNumber/comments'),
          headers: _headers,
          body: jsonEncode({'body': body}),
        )
        .timeout(const Duration(seconds: 25));
    if (resp.statusCode != 201) {
      throw Exception('GitHub API ${resp.statusCode}: ${_extractError(resp.body)}');
    }
    return BridgeIssueComment.fromJson(
      jsonDecode(resp.body) as Map<String, dynamic>,
    );
  }

  static String formatCardsReport({
    required List<CardSave> cards,
    required String note,
    List<String> debugLogs = const [],
  }) {
    final buffer = StringBuffer();
    buffer.writeln('**Source**: `ChameleonUltraGUI-duo` (iPhone Duo)');
    buffer.writeln('**Time (UTC)**: `${DateTime.now().toUtc().toIso8601String()}`');
    if (note.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('### 说明 / 需求');
      buffer.writeln(note.trim());
    }
    if (cards.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('### 卡片摘要 (${cards.length} 张)');
      buffer.writeln('| 名称 | 类型 | UID | SAK | ATQA | 数据块数 |');
      buffer.writeln('| --- | --- | --- | --- | --- | --- |');
      for (final card in cards) {
        final sakHex = card.sak.toRadixString(16).padLeft(2, '0').toUpperCase();
        final atqaHex = bytesToHex(card.atqa).toUpperCase();
        buffer.writeln(
          '| ${card.name.replaceAll('|', '/')} | `${card.tag.name}` | `${card.uid}` | `0x$sakHex` | `${atqaHex.isEmpty ? "-" : atqaHex}` | ${card.data.length} |',
        );
      }
      final rawDump = const JsonEncoder.withIndent('  ').convert(
        cards.map((c) => jsonDecode(c.toJson())).toList(),
      );
      const maxLen = 45000;
      final clipped = rawDump.length > maxLen
          ? '${rawDump.substring(0, maxLen)}\n... (truncated)'
          : rawDump;
      buffer.writeln();
      buffer.writeln('<details><summary>完整卡片 JSON Dump</summary>');
      buffer.writeln();
      buffer.writeln('```json');
      buffer.writeln(clipped);
      buffer.writeln('```');
      buffer.writeln('</details>');
    }
    if (debugLogs.isNotEmpty) {
      final tail = debugLogs.length > 100
          ? debugLogs.sublist(debugLogs.length - 100)
          : debugLogs;
      buffer.writeln();
      buffer.writeln('<details><summary>最近调试日志 (${tail.length} 行)</summary>');
      buffer.writeln();
      buffer.writeln('```text');
      buffer.writeln(tail.join('\n'));
      buffer.writeln('```');
      buffer.writeln('</details>');
    }
    return buffer.toString();
  }

  static String _extractError(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic> && parsed['message'] != null) {
        return parsed['message'].toString();
      }
    } catch (_) {}
    return body.length > 160 ? body.substring(0, 160) : body;
  }
}
