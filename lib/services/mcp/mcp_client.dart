import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/provider/vault.dart';
import '../agent/problem.dart';
import 'mcp_server.dart';

const _versions = ['2025-11-25', '2025-06-18', '2025-03-26'];
const mcpCancelled = Problem('MCP 请求已停止', code: 'mcp_cancelled');
const _invalid = Problem('MCP 响应格式错误，请检查服务端协议', code: 'mcp');

/// One connection per discovery or approved call. No redirects or automatic retries.
class McpClient {
  final McpServer server;
  final _http = HttpClient();
  String? _version, _session;
  int _seq = 0;
  int _received = 0;
  int? _pending;
  bool _cancelled = false;

  McpClient(this.server);

  void cancel({bool notify = true}) {
    if (_cancelled) return;
    _cancelled = true;
    _http.close(force: true);
    final id = _pending;
    if (notify && id != null) unawaited(_notifyCancellation(id));
  }

  /// The original socket may be stuck. Only send the outstanding request ID.
  Future<void> _notifyCancellation(int id) async {
    final cleanup = HttpClient();
    Future<void> send() async {
      final request = await cleanup.postUrl(Uri.parse(server.url));
      _configure(request);
      request.add(
        utf8.encode(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'notifications/cancelled',
            'params': {'requestId': id},
          }),
        ),
      );
      await (await request.close()).drain<void>();
    }

    try {
      await send().timeout(const Duration(seconds: 1));
    } catch (_) {
      // An unavailable server cannot acknowledge cancellation.
    } finally {
      cleanup.close(force: true);
    }
  }

  String _redact(String value) {
    for (final credential in [
      server.token,
      ...server.headers.values,
      ?_session,
    ]) {
      if (credential.isNotEmpty) value = value.replaceAll(credential, '[已隐藏]');
    }
    return value;
  }

  Future<List<McpTool>> discover() => _run(() async {
    final items = <McpTool>[];
    final cursors = <String>{};
    String? cursor;
    do {
      final page = await _send('tools/list', {'cursor': ?cursor});
      for (final entry in page['tools'] as List) {
        final tool = McpTool(
          name: entry['name'],
          description: _redact(entry['description'] ?? ''),
          inputSchema: entry['inputSchema'],
        );
        if (_redact(tool.name) != tool.name ||
            _redact(jsonEncode(tool.inputSchema)) !=
                jsonEncode(tool.inputSchema)) {
          throw _invalid;
        }
        items.add(tool);
      }
      cursor = page['nextCursor'];
      if (items.length > 512 ||
          cursors.length >= 32 ||
          (cursor != null && !cursors.add(cursor))) {
        throw const Problem('MCP 工具目录过大或分页重复', code: 'mcp');
      }
    } while (cursor != null);
    server.copyWith(tools: items).validate();
    return items;
  });

  Future<String> call(McpTool tool, Json args) => _run(() async {
    final result = await _send('tools/call', {
      'name': tool.name,
      'arguments': args,
    });
    if (result['isError'] == true) {
      throw const Problem('MCP 工具执行失败，请检查参数和服务权限', code: 'mcp');
    }
    final parts = [
      for (final item in result['content'] ?? const [])
        if (item['type'] == 'text') item['text'] as String,
      if (result['structuredContent'] != null)
        jsonEncode(result['structuredContent']),
    ];
    if (parts.isEmpty) {
      throw const Problem('MCP 未返回文本或结构化结果', code: 'mcp');
    }
    final output = parts.join('\n');
    if (output.length > 32768) {
      throw const Problem('MCP 工具结果过长，请缩小查询范围', code: 'mcp');
    }
    return _redact(output);
  }, isCall: true);

  Future<T> _run<T>(
    Future<T> Function() operation, {
    bool isCall = false,
  }) async {
    try {
      server.validate();
      final startup = Duration(seconds: server.startupTimeoutSeconds);
      final elapsed = Stopwatch()..start();
      await _initialize().timeout(startup);
      if (_cancelled) throw mcpCancelled;
      final limit = isCall
          ? Duration(seconds: server.toolTimeoutSeconds)
          : startup - elapsed.elapsed;
      if (limit <= Duration.zero) throw TimeoutException('MCP');
      final value = await operation().timeout(limit);
      if (_cancelled) throw mcpCancelled;
      return value;
    } on Problem {
      rethrow;
    } on TimeoutException {
      cancel();
      throw const Problem('MCP 请求超时，请检查连接或调整超时设置', code: 'mcp_timeout');
    } on IOException {
      if (_cancelled) throw mcpCancelled;
      throw const Problem('无法连接 MCP 服务器，请检查地址、网络与证书', code: 'mcp');
    } catch (_) {
      if (_cancelled) throw mcpCancelled;
      throw _invalid;
    } finally {
      if (_session != null && !_cancelled) {
        try {
          await _endSession().timeout(const Duration(seconds: 1));
        } on Exception {
          // Servers may not support DELETE. Do not replay an approved operation.
        }
      }
      _http.close(force: true);
    }
  }

  Future<void> _initialize() async {
    final result = await _send('initialize', {
      'protocolVersion': _versions.first,
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'Luma', 'version': '1.0'},
    });
    if (!_versions.contains(result['protocolVersion']) ||
        result['capabilities']?['tools'] is! Json) {
      throw const Problem('服务器未提供兼容的 MCP 工具', code: 'mcp');
    }
    _version = result['protocolVersion'];
    await _send('notifications/initialized', {}, notify: true);
  }

  Future<HttpClientRequest> _open(String verb) async {
    if (_cancelled) throw mcpCancelled;
    final request = await _http.openUrl(verb, Uri.parse(server.url));
    if (_cancelled) throw mcpCancelled;
    _configure(request);
    return request;
  }

  void _configure(HttpClientRequest request) {
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set('Accept', 'application/json, text/event-stream');
    server.headers.forEach(request.headers.set);
    if (server.token.isNotEmpty) {
      request.headers.set('Authorization', 'Bearer ${server.token}');
    }
    if (_session != null) request.headers.set('Mcp-Session-Id', _session!);
    if (_version != null) {
      request.headers.set('MCP-Protocol-Version', _version!);
    }
  }

  Future<void> _endSession() async {
    final request = await _open('DELETE');
    final response = await request.close();
    await response.drain<void>();
  }

  Future<Json> _send(String method, Json params, {bool notify = false}) async {
    final id = ++_seq;
    final request = await _open('POST');
    request.add(
      utf8.encode(
        jsonEncode({
          'jsonrpc': '2.0',
          if (!notify) 'id': id,
          'method': method,
          'params': params,
        }),
      ),
    );
    if (!notify && method != 'initialize') _pending = id;
    final response = await request.close();
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      _pending = null;
      final reason = switch (status) {
        401 || 403 => '请检查 MCP 访问令牌和权限',
        404 => '请检查 MCP 地址或重新连接',
        429 => '请求受限，请稍后重试',
        >= 300 && < 400 => '已阻止重定向，请直接填写目标地址',
        _ => 'MCP 服务器拒绝请求',
      };
      throw Problem('HTTP $status · $reason', code: 'mcp');
    }
    if (method == 'initialize') {
      _session = response.headers.value('Mcp-Session-Id');
      if (_session != null && !RegExp(r'^[\x21-\x7e]+$').hasMatch(_session!)) {
        throw _invalid;
      }
    }
    final body = response.map((chunk) {
      _received += chunk.length;
      if (_received > 2 * 1024 * 1024) throw _invalid;
      return chunk;
    });
    if (notify) {
      await body.drain<void>();
      return {};
    }
    final text = utf8.decoder.bind(body);
    final data = response.headers.contentType?.mimeType == 'text/event-stream'
        ? await _event(text, id)
        : jsonDecode(await text.join());
    _pending = null;
    if (data is! Json || data['jsonrpc'] != '2.0' || data['id'] != id) {
      throw _invalid;
    }
    if (data['error'] != null) {
      throw const Problem('MCP 服务执行出错，请检查权限与参数', code: 'mcp');
    }
    return data['result'] as Json;
  }

  Future<Json> _event(Stream<String> text, int id) async {
    final lines = <String>[];
    await for (final line in const LineSplitter().bind(text)) {
      if (line.startsWith('data:')) {
        lines.add(line.substring(5).trimLeft());
      } else if (line.isEmpty) {
        final event = lines.join('\n');
        lines.clear();
        if (event.isEmpty) continue;
        final data = jsonDecode(event);
        if (data is Json && data['id'] == id && !data.containsKey('method')) {
          return data;
        }
      }
    }
    throw _invalid;
  }
}
