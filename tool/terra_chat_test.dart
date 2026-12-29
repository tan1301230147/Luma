// Explicit, billable manual check. Never discovered by the default test suite.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

const model = 'gpt-6.1-terra';

void main() {
  final original = HttpOverrides.current;
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = original;
  final mode = Platform.environment['LUMA_TERRA_CHECK'];
  test(
    'Terra real chat and disk readback',
    () async {
      final root = Directory('docs/测试规范/Terra/profile/Luma/v2').absolute;
      final vault = FileVault(root);
      if (mode == 'replay') {
        final sessions = await ConversationStore(vault).load();
        final rows = await vault.loadRows();
        var count = 0, complete = 0, linked = 0;
        for (final session in sessions) {
          final traces = await TraceStore.from(vault)!.read(session.id);
          for (final turn in session.turns) {
            if (turn.current.model != model) continue;
            count++;
            final bills = rows
                .where(
                  (r) =>
                      r['turnId'] == turn.id &&
                      r['attemptId'] == turn.current.id,
                )
                .toList();
            final details = traces
                .where(
                  (t) =>
                      t['attemptId'] == turn.current.id &&
                      t['incomplete'] == false,
                )
                .toList();
            if (details.isNotEmpty) complete++;
            if (bills.isNotEmpty) linked++;
            stdout.writeln(
              'Terra replay #$count status=${turn.status.name} chars=${turn.answer.length} steps=${turn.tools.length} bills=${bills.length} traces=${details.length}',
            );
          }
        }
        stdout.writeln(
          'Terra restored turns=$count linked=$linked withDiagnostics=$complete',
        );
        expect(count, greaterThan(0));
        return;
      }
      final config = Book.read(await vault.read('gateway')).active;
      if (config.model != model ||
          !config.responses ||
          !config.url.startsWith('https://') ||
          config.key.trim().isEmpty) {
        fail('请检查 Terra 本机配置、HTTPS 地址和 Responses 协议');
      }
      final scope = ProviderContainer(
        overrides: [vaultProvider.overrideWithValue(vault)],
      );
      addTearDown(scope.dispose);
      final loaded = Completer<void>();
      scope.listen(chatProvider, (_, s) {
        if (s.phase == ChatPhase.failed && !loaded.isCompleted) {
          loaded.completeError(StateError('Terra initialization failed'));
        }
        if (s.phase == ChatPhase.ready && !loaded.isCompleted) {
          loaded.complete();
        }
      }, fireImmediately: true);
      await loaded.future.timeout(const Duration(seconds: 15));
      final c = scope.read(chatProvider.notifier);
      stdout.writeln(
        'Terra before request sessions=${c.all.length} damaged=${c.store.damagedCount}',
      );
      expect(c.store.damagedCount, 0);
      c.newChat();
      if (c.gateway.model != model || c.gateway.url != config.url) {
        fail('模型或供应商不匹配');
      }
      final web = mode == 'web';
      c.book = c.book.put(
        c.book.index,
        c.book.active.withTools(web ? ['web_search'] : []),
      );
      if (mode == 'cache') {
        final traces = TraceStore.from(vault)!;
        for (final text in [
          '用中文介绍如何在 Flutter 中阅读长篇 Markdown。分成 6 个二级标题，每节约 120 字，包含一张表格、一个 Dart 代码块和一个列表。结尾写“阅读测试完成”。',
          '请只回复“收到”。',
        ]) {
          await c
              .submit(
                text: text,
                approve: (_) async => false,
                approveScript: (_, _) async => false,
                confirmTransfer: (_) async => false,
                onSubmitted: () {},
              )
              .timeout(const Duration(seconds: 75));
          final thread = c.current!;
          final turn = thread.turns.last;
          await traces.flush();
          final rows = (await vault.loadRows())
              .where((r) => r['turnId'] == turn.id)
              .toList();
          final records = await traces.read(thread.id);
          expect(rows, hasLength(1));
          final row = rows.single;
          final trace = records.singleWhere((r) => r['id'] == row['id']);
          final reported = trace['cache']?['reported'];
          stdout.writeln(
            'Terra cache turn=${thread.turns.length} input=${row["in"]} reported=$reported cache=${row["cache"]} fresh=${row["fresh"]} output=${row["out"]} total=${row["total"]} keySent=${trace["contextReuse"]?["requestKeySent"]}',
          );
          expect(turn.status, AnswerStatus.success);
          expect(row['returned'], model);
          expect(trace['declaredTools'], isEmpty);
          if (reported != null) expect(row['cache'], reported);
          if (row['cache'] != null && row['in'] != null) {
            expect(
              row['fresh'],
              row['in'] - row['cache'] - (row['write'] ?? 0),
            );
          }
        }
        return;
      }
      await c
          .submit(
            text: web
                ? '请联网检索并打开 Flutter 官方文档中关于 ListView 的页面，说明 ListView.builder 的用途，给出两条官方来源链接，中文回答，限 250 字。'
                : '用中文介绍如何在 Flutter 中阅读长篇 Markdown。分成 6 个二级标题，每节约 120 字，包含一张表格、一个 Dart 代码块和一个列表。结尾写“阅读测试完成”。',
            approve: (_) async => false,
            approveScript: (_, _) async => false,
            confirmTransfer: (_) async => false,
            onSubmitted: () {},
          )
          .timeout(const Duration(seconds: 150));
      final thread = c.current!;
      final traces = TraceStore.from(vault)!;
      await traces.flush();
      final records = await traces.read(thread.id);
      if (records.isEmpty) fail('未保存诊断，请核对当前会话设置。');
      final trace = records.single;
      expect(trace['incomplete'], false);
      expect(trace['model'] == model, true);
      if (thread.turns.single.status == AnswerStatus.success) {
        expect(
          (await vault.loadRows()).singleWhere(
                (r) => r['id'] == trace['id'],
              )['returned'] ==
              model,
          true,
          reason: '供应商未返回指定的 Terra 模型',
        );
      }
      final specs = (trace['declaredTools'] as List?) ?? [];
      if (web) {
        expect(specs.single['type'], 'web_search');
        expect(specs.single['search_context_size'], 'low');
      } else {
        expect(specs.isEmpty, true);
      }
      stdout.writeln('Terra trace verified, declared tools=${specs.length}');
      final restored = (await ConversationStore(
        FileVault(root),
      ).load()).singleWhere((t) => t.id == thread.id);
      final events = await vault.log.read(thread.id);
      final messages = events
          .where((e) => e['payload']['type'] == 'message')
          .toList();
      expect(
        messages.where((e) => e['payload']['role'] == 'user'),
        hasLength(1),
      );
      expect(
        messages.where((e) => e['payload']['role'] == 'assistant'),
        hasLength(1),
      );
      final turn = restored.turns.single;
      final rows = (await vault.loadRows())
          .where((r) => r['turnId'] == turn.id)
          .toList();
      final status = turn.status.name;
      final tools = turn.tools
          .map(
            (v) => [
              v['type'],
              v['action'],
              v['status'],
              v['offset'],
              (v['sources'] as List?)?.length,
            ],
          )
          .toList();
      stdout.writeln(
        'Terra check $mode status=$status chars=${turn.answer.length} tools=$tools',
      );
      for (final row in rows) {
        stdout.writeln(
          'Tokens input=${row["in"]} output=${row["out"]} total=${row["total"]} tools=${row["toolInput"]} reasoning=${row["reasoningTokens"]} ms=${row["ms"]}',
        );
      }
      if (turn.status != AnswerStatus.success) {
        final code = RegExp(r'\b[45]\d\d\b').firstMatch(turn.error)?.group(0);
        fail(
          'Terra request failed, HTTP=${code ?? "unknown"}. Inspect local diagnostics.',
        );
      }
      expect(turn.current.model, model);
      expect(turn.answer.isNotEmpty, true);
      expect(turn.answer == thread.turns.single.answer, true);
      expect(rows.isNotEmpty, true);
      if (web) {
        expect(
          turn.tools.any(
            (a) => a['type'] == 'web_search' && a['status'] == 'completed',
          ),
          true,
        );
      } else {
        expect(
          RegExp(r'^## ', multiLine: true).allMatches(turn.answer).length,
          6,
        );
        expect(turn.answer.contains('|') && turn.answer.contains('```'), true);
        expect(turn.answer.contains('阅读测试完成'), true);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: !const {'read', 'web', 'replay', 'cache'}.contains(mode),
  );
}
