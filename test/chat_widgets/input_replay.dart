import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/features/chat/chat_page.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/session_test.dart' show Memory, g;

/// Only the supplier is simulated. The controller, parser and list are real.
class ReplayRequest extends ModelApi {
  ReplayRequest(super.gateway, super.history, super.test);

  late ModelStep step;
  final _done = Completer<void>();

  @override
  Future<void> send(ModelStep step) {
    this.step = step;
    return _done.future;
  }

  void finish() {
    step.stream.observe({'type': 'response.completed'});
    _done.complete();
  }

  @override
  void stop() {
    stopped = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> close() async {}

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) => throw StateError('No tools in input replay');
}

class InputReplay {
  InputReplay(this.w);
  final WidgetTester w;
  late ReplayRequest request;
  late FollowChatState follow;
  late TextField field;

  static const draft = TextEditingValue(
    text: '待发送',
    selection: TextSelection.collapsed(offset: 3),
  );
  static const composing = TextEditingValue(
    text: '待发送zhong',
    selection: TextSelection.collapsed(offset: 8),
    composing: TextRange(start: 3, end: 8),
  );

  Future<void> start() async {
    w.view.devicePixelRatio = 1;
    w.view.physicalSize = const Size(390, 800);
    addTearDown(w.view.resetDevicePixelRatio);
    addTearDown(w.view.resetPhysicalSize);
    addTearDown(w.view.resetViewInsets);
    final vault = Memory();
    await vault.save('gateway', Book([g]).toJson());
    await w.pumpWidget(
      ProviderScope(
        overrides: [
          createAgentProvider.overrideWithValue(
            (ledger) => Agent.withApi((gateway, history, test) {
              return request = ReplayRequest(gateway, history, test);
            }, ledger),
          ),
        ],
        child: Luma(vault),
      ),
    );
    await w.pumpAndSettle();
    // A short reply must also have room to scroll up.
    final container = ProviderScope.containerOf(
      w.element(find.byType(ChatPage)),
    );
    final thread = Thread(g.url)
      ..turns.add(Turn('上一个问题', 'm')..answer = '合成上下文。\n\n' * 20);
    container.read(chatProvider.notifier).open(thread);
    await w.pump();
    await parsed(thread.turns.single.answer);
    await w.enterText(find.byType(TextField), '请继续');
    await w.tap(find.byTooltip('发送'));
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('停止生成'), findsOneWidget);
    follow = w.state(find.byType(FollowChat));
    field = w.widget(find.byType(TextField));
  }

  MarkdownView get body => w.widget<MarkdownView>(
    find
        .descendant(
          of: find.byType(Reply).last,
          matching: find.byType(MarkdownView),
        )
        .first,
  );

  Future<void> parsed(String text) async {
    // Isolate replies run on wall time. Do not measure the fallback text.
    for (var i = 0; i < 100; i++) {
      await w.pump(const Duration(milliseconds: 50));
      if (find.byType(Reply).evaluate().isNotEmpty &&
          body.root != null &&
          body.fallback == text) {
        await w.pump(const Duration(milliseconds: 400));
        await w.pump();
        return;
      }
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    fail('Timed out waiting for the native Markdown document');
  }

  Future<void> pause() async {
    await w.drag(find.byType(FollowChat), const Offset(0, 72));
    await w.pump(const Duration(milliseconds: 400));
    await w.pump();
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
  }
}
