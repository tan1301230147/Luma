import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/features/mcp/mcp_page.dart';
import 'package:luma_agent/features/mcp/mcp_scope_picker.dart';
import 'package:luma_agent/services/mcp/mcp_service.dart';
import 'package:luma_agent/style.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';
import 'mcp_service_test.dart' show Memory;

void main() {
  setUpMobileViewport();
  final service = McpService.instance;
  setUp(() async => service.load(Memory()));

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    bool dark = false,
  }) async {
    tester.useAccessibility(scale: 1.3);
    await tester.pumpWidget(TestPage(dark: dark, home: home));
    await tester.pumpAndSettle();
  }

  testWidgets('Changing destination clears credentials before saving', (
    tester,
  ) async {
    final server = McpServer(
      name: '日历',
      url: 'https://calendar.invalid/mcp',
      token: 'test-token',
      headers: {'X-Tenant': 'test-tenant'},
      enabled: true,
      tools: [
        McpTool(name: 'read', inputSchema: {'type': 'object'}),
      ],
    );
    await service.put(server);
    await show(tester, const McpPage());
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    final fields = find.byType(LumaField);
    final token = find.descendant(
      of: fields.at(2),
      matching: find.byType(EditableText),
    );
    final editor = tester.widget<EditableText>(token);
    expect(editor.obscureText, isFalse);
    expect(editor.enableSuggestions, isTrue);
    expect(editor.enableIMEPersonalizedLearning, isFalse);
    expect(
      tester.state<EditableTextState>(token).renderEditable.text!.toPlainText(),
      '•' * 'test-token'.length,
    );
    await tester.enterText(fields.at(1), 'https://other.invalid/mcp');
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(2), 'second-token');
    await tester.enterText(fields.at(1), 'https://third.invalid/mcp');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final result = service.servers.single;
    expect(result.url, 'https://third.invalid/mcp');
    expect(result.enabled, isFalse);
    expect(result.token, isEmpty);
    expect(result.headers, isEmpty);
    expect(result.tools, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Assistant selection includes only explicitly checked tools', (
    tester,
  ) async {
    final tool = McpTool(
      name: 'calendar.read',
      inputSchema: {'type': 'object'},
    );
    final server = McpServer(
      name: '日历',
      url: 'https://example.invalid/mcp',
      enabled: true,
      tools: [
        tool,
        McpTool(name: 'write', inputSchema: {'type': 'object'}, blocked: true),
      ],
    );
    await service.put(server);
    List<String>? servers, tools;
    await show(
      tester,
      Scaffold(
        body: McpScopePicker(
          serverIds: const [],
          toolIds: const [],
          onChanged: (s, t) {
            servers = s;
            tools = t;
          },
        ),
      ),
      dark: true,
    );
    await tester.tap(find.text('MCP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('calendar.read'));
    await tester.tap(find.text('write'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('完成选择'));
    await tester.tap(find.text('完成选择'));
    await tester.pumpAndSettle();
    expect(servers, [server.id]);
    expect(tools, [tool.id]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Stopping while approval is visible dismisses only its dialog', (
    tester,
  ) async {
    final cancelled = Completer<void>();
    final request = McpApproval(
      '日历',
      'https://example.invalid/mcp',
      'calendar.read',
      '{"query":"明天的日历"}',
      cancelled.future,
    );
    bool? approved;
    await show(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              approved = await askMcpApproval(context, request);
            },
            child: const Text('请求授权'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('请求授权'));
    await tester.pumpAndSettle();
    expect(find.text('允许这一次'), findsOneWidget);
    expect(find.text(request.url), findsOneWidget);
    cancelled.complete();
    await tester.pumpAndSettle();
    expect(approved, isFalse);
    expect(find.text('允许这一次'), findsNothing);
    expect(find.text('请求授权'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
