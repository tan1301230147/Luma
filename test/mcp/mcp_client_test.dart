import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/provider/vault.dart';
import 'package:luma_agent/services/agent/problem.dart';
import 'package:luma_agent/services/mcp/mcp_client.dart';
import 'package:luma_agent/services/mcp/mcp_service.dart';

import 'mcp_service_test.dart' show Memory;

void main() {
  late HttpServer endpoint;
  late McpServer server;

  setUp(() async {
    endpoint = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => endpoint.close(force: true));
    server = McpServer(
      name: '测试',
      url: 'http://127.0.0.1:${endpoint.port}/mcp',
      token: 'synthetic-token',
      headers: {'X-Tenant': 'test-project'},
      startupTimeoutSeconds: 1,
    );
  });

  test(
    'JSON initialization, paged SSE discovery and approved call use one endpoint',
    () async {
      final seen = <String>[];
      final sessions = <String>[];
      final params = <Json>[];
      final headers = <HttpHeaders>[];
      endpoint.listen((req) async {
        final res = req.response;
        if (req.method == 'DELETE') {
          sessions.add(req.headers.value('Mcp-Session-Id')!);
          res.statusCode = 204;
          await res.close();
          return;
        }
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        final String method = body['method'];
        seen.add(method);
        params.add(body['params']);
        headers.add(req.headers);
        void reply(Json result, {bool sse = false}) {
          final json = jsonEncode({
            'jsonrpc': '2.0',
            'id': body['id'],
            'result': result,
          });
          if (sse) {
            res.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            res.write(': heartbeat\nid: 5\ndata:\n\n');
            res.write(
              'data: {"jsonrpc":"2.0","method":"notifications/progress"}\n\n',
            );
            res.write('event: message\ndata: $json\n\n');
          } else {
            res.headers.contentType = ContentType.json;
            res.write(json);
          }
        }

        switch (method) {
          case 'initialize':
            res.headers.set('Mcp-Session-Id', 'test-session');
            reply({
              'protocolVersion': '2025-06-18',
              'capabilities': {'tools': {}},
            });
          case 'notifications/initialized':
            res.statusCode = 202;
          case 'tools/list':
            final next = body['params']['cursor'] == 'page2';
            reply({
              'tools': [
                {
                  'name': next ? 'calendar.write' : 'calendar.read',
                  'description': '日历',
                  'inputSchema': {'type': 'object'},
                },
              ],
              if (!next) 'nextCursor': 'page2',
            }, sse: true);
          case 'tools/call':
            reply({
              'content': [
                {'type': 'text', 'text': '日程摘要'},
                {
                  'type': 'text',
                  'text': 'synthetic-token test-project test-session',
                },
              ],
              'structuredContent': {'count': 5},
            });
        }
        await res.close();
      });
      final tools = await McpClient(server).discover();
      expect(tools.map((t) => t.name), ['calendar.read', 'calendar.write']);
      final service = McpService();
      await service.load(Memory());
      await service.put(server.copyWith(enabled: true, tools: tools));
      final approved = Completer<bool>();
      final chat = service.forChat(
        serverIds: [server.id],
        toolIds: [tools.first.id],
        onApproval: (request) => approved.future,
      );
      final args = {'day': '今天'};
      final pending = chat.callMcp(chat.mcpTools.single['name'], args);
      expect(seen, hasLength(4));
      args['day'] = '非批准参数';
      approved.complete(true);
      final output = await pending;
      expect(output, contains('日程摘要'));
      expect(output, contains('"count":5'));
      for (final secret in [
        'synthetic-token',
        'test-project',
        'test-session',
      ]) {
        expect(output, isNot(contains(secret)));
      }
      expect(seen, [
        'initialize',
        'notifications/initialized',
        'tools/list',
        'tools/list',
        'initialize',
        'notifications/initialized',
        'tools/call',
      ]);
      expect(params.last, {
        'name': 'calendar.read',
        'arguments': {'day': '今天'},
      });
      for (var i = 0; i < seen.length; i++) {
        final h = headers[i];
        expect(h.value('Accept'), contains('text/event-stream'));
        expect(h.value('Authorization'), 'Bearer synthetic-token');
        expect(h.value('X-Tenant'), 'test-project');
        if (seen[i] == 'initialize') {
          expect(h.value('Mcp-Session-Id'), isNull);
        } else {
          expect(h.value('Mcp-Session-Id'), 'test-session');
          expect(h.value('Mcp-Protocol-Version'), '2025-06-18');
        }
      }
      expect(sessions, ['test-session', 'test-session']);
    },
  );

  test(
    'MCP refuses redirection and does not surface remote error bodies',
    () async {
      final destinations = <String>[];
      endpoint.listen((req) async {
        destinations.add(req.uri.path);
        await req.drain<void>();
        final res = req.response;
        res.statusCode = 307;
        res.headers.set('location', '/elsewhere');
        res.write('synthetic-token');
        await res.close();
      });
      await expectLater(
        McpClient(server).discover(),
        throwsA(
          isA<Problem>().having(
            (p) => p.message,
            'message',
            allOf(contains('307'), isNot(contains('synthetic-token'))),
          ),
        ),
      );
      expect(destinations, ['/mcp']);
    },
  );

  test('Stalled initialize respects the total startup timeout', () async {
    endpoint.listen((req) => req.drain<void>());
    await expectLater(
      McpClient(server).discover(),
      throwsA(isA<Problem>().having((p) => p.code, 'code', 'mcp_timeout')),
    );
  });

  test('Stop interrupts the active socket before tool execution', () async {
    final received = Completer<void>();
    endpoint.listen((req) async {
      await req.drain<void>();
      received.complete();
    });
    final service = McpService();
    await service.load(Memory());
    final tool = McpTool(name: 'read', inputSchema: {'type': 'object'});
    await service.put(server.copyWith(enabled: true, tools: [tool]));
    final chat = service.forChat(
      serverIds: [server.id],
      toolIds: [tool.id],
      onApproval: (_) async => true,
    );
    final pending = expectLater(
      chat.callMcp(tool.alias, {}),
      throwsA(isA<Problem>().having((p) => p.code, 'code', 'mcp_cancelled')),
    );
    await received.future;
    chat.stop();
    await pending;
  });

  test('A user stop requests cancellation of this tool ID only', () async {
    final sent = Completer<int>();
    final cancelled = Completer<Json>();
    endpoint.listen((req) async {
      final body = jsonDecode(await utf8.decoder.bind(req).join());
      final res = req.response;
      switch (body['method']) {
        case 'initialize':
          res.headers.set('Mcp-Session-Id', 'synthetic-session');
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': body['id'],
              'result': {
                'protocolVersion': '2025-11-25',
                'capabilities': {'tools': {}},
              },
            }),
          );
        case 'tools/call':
          sent.complete(body['id']);
          return;
        case 'notifications/cancelled':
          cancelled.complete(body);
          res.statusCode = 202;
        default:
          res.statusCode = 202;
      }
      await res.close();
    });
    final client = McpClient(server);
    final pending = expectLater(
      client.call(McpTool(name: 'read', inputSchema: {'type': 'object'}), {
        'day': 'private-query',
      }),
      throwsA(isA<Problem>().having((p) => p.code, 'code', 'mcp_cancelled')),
    );
    final id = await sent.future;
    client.cancel();
    await pending;
    expect(await cancelled.future.timeout(const Duration(seconds: 1)), {
      'jsonrpc': '2.0',
      'method': 'notifications/cancelled',
      'params': {'requestId': id},
    });
  });
}
