import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/provider/vault.dart';
import '../agent/problem.dart';
import 'mcp_client.dart';
import 'mcp_server.dart';

export 'mcp_server.dart';

class McpApproval {
  final String serverName, url, toolName, arguments;
  final Future<void> cancelled;
  const McpApproval(
    this.serverName,
    this.url,
    this.toolName,
    this.arguments,
    this.cancelled,
  );
}

typedef McpConsent = Future<bool> Function(McpApproval request);

class McpService extends ChangeNotifier {
  static final instance = McpService();
  Vault? _vault;
  List<McpServer> _servers = const [];
  List<McpServer> get servers => _servers;
  bool _busy = false;
  bool get busy => _busy;
  bool _loadFailed = false;
  bool get loadFailed => _loadFailed;
  String? _revoking;
  bool _permitted(McpServer server) =>
      server.id != _revoking && servers.contains(server);

  Future<void> load(Vault vault) async {
    _vault = vault;
    _servers = const [];
    _busy = true;
    notifyListeners();
    try {
      final raw = await vault.read('mcp');
      if (!identical(_vault, vault)) return;
      if (raw != null) {
        if (raw['version'] != 1) throw const FormatException();
        _servers = _checked([
          for (final entry in raw['servers']) McpServer.fromJson(entry),
        ]);
      }
      _loadFailed = false;
    } catch (_) {
      if (identical(_vault, vault)) _loadFailed = true;
    } finally {
      if (identical(_vault, vault)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> retry() => load(_vault!);

  List<McpServer> _checked(List<McpServer> next) {
    final ids = <String>{};
    for (final server in next) {
      server.validate();
      if (!ids.add(server.id) || server.tools.any((t) => !ids.add(t.id))) {
        throw const FormatException('MCP 标识重复');
      }
    }
    return List.unmodifiable(next);
  }

  Future<void> put(McpServer item) => _save(item.id, [
    for (final s in servers)
      if (s.id != item.id) s else item,
    if (!servers.any((s) => s.id == item.id)) item,
  ]);

  Future<void> remove(String id) => _save(id, [
    for (final server in servers)
      if (server.id != id) server,
  ]);

  Future<void> _save(String id, List<McpServer> next) async {
    if (_busy || _vault == null || _loadFailed) {
      throw const Problem('请先重新载入 MCP 配置', code: 'mcp');
    }
    final vault = _vault!;
    final checked = _checked(next);
    _busy = true;
    _revoking = id;
    notifyListeners();
    try {
      await vault.save('mcp', {
        'version': 1,
        'servers': checked.map((s) => s.toJson()).toList(),
      });
      if (identical(vault, _vault)) _servers = checked;
    } catch (_) {
      throw const Problem('无法保存 MCP 配置，原设置未变更', code: 'mcp');
    } finally {
      if (identical(vault, _vault)) {
        _revoking = null;
        _busy = false;
        notifyListeners();
      }
    }
  }

  McpSession forChat({
    required List<String> serverIds,
    required List<String> toolIds,
    required McpConsent onApproval,
  }) {
    return McpSession._(this, onApproval, {
      for (final server in servers)
        if (server.enabled &&
            _permitted(server) &&
            serverIds.contains(server.id))
          for (final tool in server.tools)
            if (!tool.blocked && toolIds.contains(tool.id))
              tool.alias: (server, tool),
    });
  }
}

// The display name is user input. Keep only short names, never an endpoint,
// local path, auth header or credential used as the display name.
String _serviceLabel(McpServer server) {
  final name = server.name.trim();
  if (!RegExp(r'^[\p{L}\p{N} _-]{1,24}$', unicode: true).hasMatch(name) ||
      [
        server.token,
        ...server.headers.values,
      ].any((value) => value.isNotEmpty && name.contains(value))) {
    return 'MCP';
  }
  return name;
}

class McpSession {
  final McpService _service;
  final McpConsent _consent;
  final Map<String, (McpServer, McpTool)> _allowed;
  final _stopped = Completer<void>();
  McpClient? _active;
  bool _pending = false;

  McpSession._(this._service, this._consent, this._allowed);

  bool stillAuthorized(List<String> serverIds, List<String> toolIds) =>
      !_stopped.isCompleted &&
      _allowed.values.every(
        (entry) =>
            _service._permitted(entry.$1) &&
            serverIds.contains(entry.$1.id) &&
            toolIds.contains(entry.$2.id),
      );

  // Only shorten descriptions in schema positions. Property names and
  // literal data (including enum, default and const) must remain opaque.
  static String _brief(String value, int limit) {
    if (value.length <= limit) return value;
    final prefix = value.runes.take(limit + 1).toList();
    return prefix.length <= limit
        ? value
        : '${String.fromCharCodes(prefix.take(limit))}…';
  }

  static Json _schema(Json schema) {
    final result = Json.of(schema);
    for (final entry in schema.entries) {
      final value = entry.value;
      switch (entry.key) {
        case 'description' when value is String:
          result[entry.key] = _brief(value, 120);
        case 'properties' ||
                'patternProperties' ||
                r'$defs' ||
                'definitions' ||
                'dependentSchemas'
            when value is Json:
          result[entry.key] = value.map(
            (name, child) =>
                MapEntry(name, child is Json ? _schema(child) : child),
          );
        case 'items' ||
                'additionalProperties' ||
                'not' ||
                'if' ||
                'then' ||
                'else' ||
                'contains'
            when value is Json:
          result[entry.key] = _schema(value);
        case 'allOf' || 'anyOf' || 'oneOf' || 'prefixItems' || 'items'
            when value is List:
          result[entry.key] = [
            for (final child in value) child is Json ? _schema(child) : child,
          ];
      }
    }
    return result;
  }

  List<Json> get mcpTools => [
    if (!_stopped.isCompleted)
      for (final (server, tool)
          in (_allowed.values.toList()
            ..sort((a, b) => a.$2.alias.compareTo(b.$2.alias))))
        if (_service._permitted(server))
          {
            'type': 'function',
            'name': tool.alias,
            'description': [
              _serviceLabel(server),
              tool.name,
              if (tool.description.isNotEmpty) _brief(tool.description, 240),
            ].join(' · '),
            'inputSchema': _schema(tool.inputSchema),
          },
  ];

  void stop({bool notify = true}) {
    if (!_stopped.isCompleted) _stopped.complete();
    _active?.cancel(notify: notify);
  }

  Future<String> callMcp(String name, Json args) async {
    final pair = _allowed[name];
    if (_stopped.isCompleted) throw mcpCancelled;
    if (_pending || pair == null || !_service._permitted(pair.$1)) {
      throw const Problem('此助手无权使用该 MCP 工具', code: 'mcp_denied');
    }
    final (server, tool) = pair;
    final input = jsonEncode(args);
    if (input.length > 32768) throw const Problem('MCP 工具参数过长', code: 'mcp');
    void revoke() {
      if (!_service._permitted(server)) stop(notify: false);
    }

    _pending = true;
    _service.addListener(revoke);
    try {
      final allowed = await Future.any([
        _consent(
          McpApproval(
            server.name,
            server.url,
            tool.name,
            input,
            _stopped.future,
          ),
        ),
        _stopped.future.then((_) => false),
      ]);
      if (_stopped.isCompleted || !_service._permitted(server)) {
        throw mcpCancelled;
      }
      if (!allowed) throw const Problem('已拒绝本次 MCP 工具调用', code: 'mcp_denied');
      final client = _active = McpClient(server);
      final output = await client.call(tool, jsonDecode(input));
      if (_stopped.isCompleted || !_service._permitted(server)) {
        throw mcpCancelled;
      }
      return output;
    } finally {
      _service.removeListener(revoke);
      _pending = false;
      _active = null;
    }
  }
}
