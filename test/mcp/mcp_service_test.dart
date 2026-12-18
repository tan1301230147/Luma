import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/provider/vault.dart';
import 'package:luma_agent/services/agent/problem.dart';
import 'package:luma_agent/services/mcp/mcp_service.dart';

class Memory extends Vault {
  Object? saved;
  bool fail = false;
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async => jsonDecode(jsonEncode(saved));
  @override
  Future<void> save(String name, Object data) async {
    if (fail) throw const FormatException('synthetic-token');
    saved = data;
  }
}

void main() {
  late Memory vault;
  late McpService service;
  late McpTool tool;
  late McpServer server;
  McpSession session(McpConsent approval) => service.forChat(
    serverIds: [server.id],
    toolIds: [tool.id],
    onApproval: approval,
  );

  setUp(() async {
    vault = Memory();
    service = McpService();
    await service.load(vault);
    tool = McpTool(name: 'read', inputSchema: {'type': 'object'});
    server = McpServer(
      name: '日历',
      url: 'http://127.0.0.1:1/mcp',
      token: 'synthetic-token',
      headers: {'X-Project': 'synthetic-header'},
      enabled: true,
      tools: [
        tool,
        McpTool(name: 'write', inputSchema: {'type': 'object'}, blocked: true),
      ],
    );
    await service.put(server);
  });

  test(
    'Requires server, tool, global permission and per-call approval',
    () async {
      await service.load(vault);
      expect(session((_) async => true).mcpTools.single['name'], tool.alias);
      expect(
        service
            .forChat(
              serverIds: [],
              toolIds: [tool.id],
              onApproval: (_) async => true,
            )
            .mcpTools,
        isEmpty,
      );
      expect(
        service
            .forChat(
              serverIds: [server.id],
              toolIds: [],
              onApproval: (_) async => true,
            )
            .mcpTools,
        isEmpty,
      );
      final seen = <McpApproval>[];
      final chat = service.forChat(
        serverIds: [server.id],
        toolIds: server.tools.map((t) => t.id).toList(),
        onApproval: (request) async {
          seen.add(request);
          return false;
        },
      );
      expect(jsonEncode(chat.mcpTools), isNot(contains('synthetic-')));
      final denied = throwsA(
        isA<Problem>().having((p) => p.code, 'code', 'mcp_denied'),
      );
      await expectLater(chat.callMcp(server.tools.last.alias, {}), denied);
      expect(seen, isEmpty);
      await expectLater(chat.callMcp(tool.alias, {'query': '明天'}), denied);
      expect(seen.single.url, server.url);
      expect(seen.single.toolName, 'read');
      expect(jsonDecode(seen.single.arguments), {'query': '明天'});
      await service.put(server.copyWith(enabled: false));
      expect(session((_) async => true).mcpTools, isEmpty);
      expect(chat.mcpTools, isEmpty);
      expect(jsonEncode(vault.saved), isNot(contains('明天')));
    },
  );

  for (final action in ['stop', 'revoke', 'remove']) {
    test('Withdraws pending approval immediately on $action', () async {
      final consent = Completer<bool>();
      final asked = Completer<void>();
      final chat = session((request) {
        asked.complete();
        return consent.future;
      });
      final result = chat.callMcp(tool.alias, {});
      final checked = expectLater(
        result.timeout(const Duration(milliseconds: 500)),
        throwsA(isA<Problem>().having((p) => p.code, 'code', 'mcp_cancelled')),
      );
      await asked.future;
      switch (action) {
        case 'stop':
          chat.stop();
        case 'revoke':
          await service.put(server.copyWith(enabled: false));
        case 'remove':
          await service.remove(server.id);
      }
      await checked;
      consent.complete(true);
      expect(chat.mcpTools, isEmpty);
    });
  }

  test(
    'Corrupt files and failed writes preserve the last persisted state',
    () async {
      final saved = vault.saved;
      vault.fail = true;
      await expectLater(service.remove(server.id), throwsA(isA<Problem>()));
      expect(vault.saved, same(saved));
      expect(service.servers.single.id, server.id);
      vault.saved = {'version': 10};
      vault.fail = false;
      await service.load(vault);
      expect(service.loadFailed, isTrue);
      expect(service.servers, isEmpty);
      await expectLater(service.put(server), throwsA(isA<Problem>()));
      expect(vault.saved, {'version': 10});
    },
  );
}
