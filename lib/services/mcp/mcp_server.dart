import 'dart:convert';
import 'dart:math';

import '../../domain/provider/vault.dart';

String _newId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
}

final _idPattern = RegExp(r'^[\w-]{16}$');
final _printable = RegExp(r'^[\x20-\x7e]+$');
final _headerName = RegExp(r'^[A-Za-z0-9_-]+$');
const _reserved = {
  'host',
  'accept',
  'content-type',
  'content-length',
  'content-encoding',
  'transfer-encoding',
  'connection',
  'trailer',
  'upgrade',
  'origin',
  'mcp-session-id',
  'mcp-protocol-version',
  'proxy-authorization',
};

String? checkMcpUrl(String? value) {
  final uri = Uri.tryParse(value ?? '');
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.host.contains('%') ||
      uri.port < 1 ||
      uri.port > 65535 ||
      (uri.scheme != 'https' &&
          (uri.scheme != 'http' ||
              !const ['127.0.0.1', 'localhost', '::1'].contains(uri.host)))) {
    return '请输入 HTTPS 地址，勿附带凭据、参数或片段。本机回环地址可用 HTTP';
  }
  return null;
}

void validateMcpHeaders(String token, Map<String, String> headers) {
  final used = {..._reserved, if (token.isNotEmpty) 'authorization'};
  if (token.isNotEmpty && !RegExp(r'^[\x21-\x7e]+$').hasMatch(token)) {
    throw const FormatException('令牌不可包含空白或非 ASCII 字符');
  }
  for (final entry in headers.entries) {
    if (!_headerName.hasMatch(entry.key) ||
        !_printable.hasMatch(entry.value) ||
        !used.add(entry.key.toLowerCase())) {
      throw const FormatException('请求头重复、格式错误或与协议保留字段冲突');
    }
  }
}

class McpTool {
  final String id;
  final String name;
  final String description;
  final Json inputSchema;
  final bool blocked;

  String get alias {
    final clean = name.replaceAll('.', '_');
    return 'mcp_${id}_${clean.substring(0, min(clean.length, 43))}';
  }

  McpTool({
    String? id,
    required this.name,
    required this.inputSchema,
    this.description = '',
    this.blocked = false,
  }) : id = id ?? _newId();

  factory McpTool.fromJson(Json raw) => McpTool(
    id: raw['id'] as String,
    name: raw['name'],
    description: raw['description'],
    inputSchema: raw['inputSchema'],
    blocked: raw['blocked'] as bool,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    'blocked': blocked,
  };

  McpTool withBlock(bool blocked) =>
      McpTool.fromJson({...toJson(), 'blocked': blocked});
}

class McpServer {
  final String id;
  final String name;
  final String url;
  final String token;
  final Map<String, String> headers;
  final int startupTimeoutSeconds;
  final int toolTimeoutSeconds;
  final bool enabled;
  final List<McpTool> tools;

  McpServer({
    String? id,
    required this.name,
    required this.url,
    this.token = '',
    this.headers = const {},
    this.startupTimeoutSeconds = 10,
    this.toolTimeoutSeconds = 60,
    this.enabled = false,
    this.tools = const [],
  }) : id = id ?? _newId();

  factory McpServer.fromJson(Json raw) => McpServer(
    id: raw['id'] as String,
    name: raw['name'],
    url: raw['url'],
    token: raw['token'],
    headers: Map<String, String>.from(raw['headers']),
    startupTimeoutSeconds: raw['startupTimeoutSeconds'],
    toolTimeoutSeconds: raw['toolTimeoutSeconds'],
    enabled: raw['enabled'],
    tools: [for (final tool in raw['tools']) McpTool.fromJson(tool)],
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'token': token,
    'headers': headers,
    'startupTimeoutSeconds': startupTimeoutSeconds,
    'toolTimeoutSeconds': toolTimeoutSeconds,
    'enabled': enabled,
    'tools': tools.map((t) => t.toJson()).toList(),
  };

  McpServer copyWith({bool? enabled, List<McpTool>? tools}) => McpServer(
    id: id,
    name: name,
    url: url,
    token: token,
    headers: headers,
    startupTimeoutSeconds: startupTimeoutSeconds,
    toolTimeoutSeconds: toolTimeoutSeconds,
    enabled: enabled ?? this.enabled,
    tools: tools ?? this.tools,
  );

  /// Existing assistant permissions apply only to an unchanged tool definition.
  List<McpTool> mergeTools(List<McpTool> discovered) {
    final byName = {for (final t in tools) t.name: t};
    return discovered.map((tool) {
      final old = byName[tool.name];
      if (old == null) return tool;
      if (old.description == tool.description &&
          jsonEncode(old.inputSchema) == jsonEncode(tool.inputSchema)) {
        return old;
      }
      return tool.withBlock(old.blocked);
    }).toList();
  }

  void validate() {
    if (!_idPattern.hasMatch(id) ||
        name.trim().isEmpty ||
        checkMcpUrl(url) != null ||
        [
          startupTimeoutSeconds,
          toolTimeoutSeconds,
        ].any((t) => t < 1 || t > 300)) {
      throw const FormatException('请检查 MCP 名称、地址和超时时间');
    }
    validateMcpHeaders(token, headers);
    final names = <String>{};
    for (final tool in tools) {
      if (!_idPattern.hasMatch(tool.id) ||
          !names.add(tool.name) ||
          !RegExp(r'^[\w.-]{1,128}$').hasMatch(tool.name) ||
          tool.inputSchema['type'] != 'object') {
        throw const FormatException('工具名称或参数定义无效');
      }
    }
  }
}
