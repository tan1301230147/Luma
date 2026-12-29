import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/features/preview/preview.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/style.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';
import 'package:luma_agent/services/skills/skill_store.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;
import 'package:material_ui/material_ui.dart';

import '../support/fixtures.dart' show Memory, g;
import '../support/viewports.dart';

class _Request extends ModelApi {
  _Request(super.gateway, super.history, super.test);

  final result = Completer<String>();

  @override
  Future<void> send(ModelStep step) async {
    final text = await result.future;
    if (stopped) return;
    if (text == 'skill_python') {
      step.calls.add(
        ToolCall('sample', 'skill_python', {
          'entry': 'demo/scripts/demo.py',
          'args': [],
          'stdin': '',
        }),
      );
    } else {
      step.emit(text);
    }
    step.stream.observe({'type': 'response.completed'});
  }

  @override
  void stop() {
    stopped = true;
    if (!result.isCompleted) result.complete('');
  }

  @override
  Future<void> close() async {}

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) => throw StateError('Unexpected tool request');
}

class _Page {
  _Page(this.w);
  final WidgetTester w;
  final vault = Memory();
  final requests = <_Request>[];
  final field = find.byType(TextField);
  TextEditingController get input => w.widget<TextField>(field).controller!;
  double get offset =>
      w.state<FollowChatState>(find.byType(FollowChat)).scroll.offset;

  Future<void> enableScript() async {
    await vault.save('skills', [
      LumaSkill(
        id: 'demo',
        name: 'demo',
        description: '请求审批 一个工具请求',
        body: '示例',
        source: 'synthetic',
        enabled: true,
        scripts: const {'scripts/demo.py': 'print(1)'},
      ).toJson(),
    ]);
    await vault.save('assistants', {
      'version': 2,
      'selected': 'default',
      'profiles': [
        const AssistantProfile(skillIds: ['demo']).toJson(),
      ],
    });
  }

  Future<void> start({Gateway gateway = g}) async {
    await vault.save('gateway', Book([gateway]).toJson());
    await w.pumpWidget(
      ProviderScope(
        overrides: [
          createAgentProvider.overrideWithValue(
            (ledger) => Agent.withApi((gateway, history, test) {
              final request = _Request(gateway, history, test);
              requests.add(request);
              return request;
            }, ledger),
          ),
        ],
        child: Luma(vault),
      ),
    );
    await w.pumpAndSettle();
  }

  Future<void> tap(Finder f) async {
    await w.ensureVisible(f);
    await w.pump();
    await w.tap(f);
    // An open stream keeps its progress indicator animating.
    await w.pump();
    // The snap sheet measures its child before starting the spring.
    await w.pump(const Duration(milliseconds: 16));
    await w.pump(const Duration(milliseconds: 650));
    await w.pump();
  }

  Future<void> send(String text) async {
    await w.enterText(field, text);
    await tap(find.byTooltip('发送'));
    expect(find.byTooltip('停止生成'), findsOneWidget);
  }

  Future<void> menu() => tap(find.byTooltip('菜单'));
  Finder row(String title) =>
      find.descendant(of: find.byType(Drawer), matching: find.text(title));
}

void main() {
  setUpMobileViewport();
  testWidgets('首条提问发送后才显示新对话，切到空会话后再次隐藏', (w) async {
    final page = _Page(w);
    await page.start();
    final action = find.byTooltip('新对话');
    expect(action, findsNothing);
    await w.enterText(page.field, '草稿');
    await w.pumpAndSettle();
    expect(action, findsNothing);
    await page.send('第一问');
    expect(action.hitTestable(), findsOneWidget);
    await page.tap(action);
    expect(action, findsNothing);
    expect(page.input.text, isEmpty);
    page.requests.single.result.complete('回答');
    await w.pumpAndSettle();
    expect(action, findsNothing);
  });
  testWidgets('生成中可用对话选项，预选模型和强度只改变下一轮', (w) async {
    final page = _Page(w);
    await page.start(gateway: const Gateway(url: 'https://example.invalid/v1'));
    await page.send('第一轮');
    await w.enterText(page.field, '下一轮草稿');
    await page.tap(find.byTooltip('对话选项'));
    expect(find.text('保留早期摘录'), findsNothing);
    expect(find.text('本机调试记录'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pump(const Duration(milliseconds: 400));
    await page.tap(find.byTooltip('切换模型 · OpenAI · $defaultModel'));
    await page.tap(find.text('gpt-6.2-sol'));
    await page.tap(find.text('中'));
    await w.tapAt(w.getCenter(find.byType(LumaSlider)));
    await w.pump();
    await page.tap(find.text('联网搜索'));
    await w.binding.handlePopRoute();
    await w.pump();
    await w.pump(const Duration(milliseconds: 650));
    expect(find.text('高'), findsOneWidget);
    expect(page.input.text, '下一轮草稿');
    expect(find.byTooltip('停止生成'), findsOneWidget);
    final original = page.requests.single;
    expect(original.stopped, isFalse);
    expect(original.gateway.model, defaultModel);
    expect(original.gateway.effort, 'medium');
    expect(original.gateway.uses('web_search'), isTrue);
    original.result.complete('第一轮回答');
    await w.pumpAndSettle();
    await page.tap(find.byTooltip('发送'));
    expect(page.requests, hasLength(2));
    final next = page.requests.last;
    expect(next.gateway.model, 'gpt-6.2-sol');
    expect(next.gateway.effort, 'high');
    expect(next.gateway.uses('web_search'), isFalse);
    await page.tap(find.byTooltip('停止生成'));
    expect(next.stopped, isTrue);
    await w.pumpAndSettle();
  });

  for (final drawer in [true, false]) {
    testWidgets(drawer ? '打开抽屉后拉宽窗口可恢复审批和系统返回' : '全屏预览时挂起审批，关闭后再确认', (w) async {
      final page = _Page(w);
      await page.enableScript();
      await page.start();
      await page.send('请求审批');
      if (drawer) {
        await page.menu();
      } else {
        await openBlockPreview(
          w.element(find.byType(PreviewTarget).first),
          language: 'html',
          source: '<p>示例</p>',
          index: 0,
        );
        await w.pump();
        expect(find.byTooltip('关闭预览'), findsOneWidget);
      }
      page.requests.single.result.complete('skill_python');
      await w.pump();
      await w.pump(const Duration(milliseconds: 400));
      expect(find.text('允许这一次'), findsNothing);
      if (drawer) {
        w.useViewport(Viewports.desktop);
      } else {
        expect(await w.binding.handlePopRoute(), isTrue);
      }
      for (var i = 0; i < 4; i++) {
        await w.pump(const Duration(milliseconds: 400));
      }
      expect(find.text('允许这一次'), findsOneWidget);
      await page.tap(find.text('取消'));
      await w.pumpAndSettle();
      expect(
        ModalRoute.of(w.element(page.field))!.popDisposition,
        RoutePopDisposition.bubble,
      );
      w.useViewport(Viewports.mobile);
      await w.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.byTooltip('菜单'), findsOneWidget);
    });
  }

  testWidgets('系统返回先关闭抽屉，当前任务仍可停止', (w) async {
    final page = _Page(w);
    await page.start();
    await page.send('仍在等待');
    await page.menu();
    expect(page.row('生成中'), findsOneWidget);
    expect(await w.binding.handlePopRoute(), isTrue);
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(page.row('生成中'), findsNothing);
    expect(page.requests.single.stopped, isFalse);
    await page.tap(find.byTooltip('停止生成'));
    expect(page.requests.single.stopped, isTrue);
  });

  testWidgets('等待临时会话时新建、发送和切回，只停止当前请求', (w) async {
    final page = _Page(w);
    await page.start();
    await page.menu();
    await page.tap(page.row('临时对话'));
    expect(find.byTooltip('新对话'), findsNothing);
    await page.send('临时提问');
    expect(page.requests, hasLength(1));
    await page.tap(find.byTooltip('新对话'));
    expect(find.byTooltip('发送'), findsOneWidget);
    await page.send('普通提问');
    expect(page.requests, hasLength(2));
    await page.menu();
    expect(page.row('生成中'), findsNWidgets(2));
    await page.tap(page.row('临时提问'));
    await page.tap(find.byTooltip('停止生成'));
    expect(page.requests.first.stopped, isTrue);
    expect(page.requests.last.stopped, isFalse);
    page.requests.last.result.complete('普通回答');
    await w.pumpAndSettle();
    expect(find.text('普通回答'), findsNothing);
    await page.menu();
    expect(page.row('已停止'), findsOneWidget);
    expect(page.row('已完成'), findsOneWidget);
    await page.tap(page.row('普通提问'));
    expect(find.text('普通回答'), findsOneWidget);
    expect(jsonEncode(page.vault.values), isNot(contains('临时提问')));
  });

  testWidgets('从抽屉切回草稿时恢复原选区', (w) async {
    final page = _Page(w);
    await page.start();
    await w.enterText(page.field, '第一份草稿');
    const selected = TextSelection(baseOffset: 1, extentOffset: 3);
    page.input.selection = selected;
    await page.menu();
    await page.tap(page.row('新对话'));
    await w.enterText(page.field, '别的内容');
    await page.menu();
    await page.tap(page.row('第一份草稿'));
    expect(page.input.text, '第一份草稿');
    expect(page.input.selection, selected);
    await w.pumpAndSettle();
  });

  testWidgets('连续点击只发一次，侧滑抽屉切换时附件草稿互相独立', (w) async {
    final page = _Page(w);
    await page.vault.save('theme', {'mode': 'dark', 'zoom': 130});
    await page.vault.seedThreads([
      Thread(g.url)
        ..draft = '附有文档'
        ..draftAttachments = [
          {'name': '例子.txt', 'kind': 'text', 'size': 12},
        ],
    ]);
    await page.start();
    await w.enterText(page.field, '等待首字');
    await w.tap(find.byTooltip('发送'));
    await w.tap(find.byTooltip('发送'));
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(page.requests, hasLength(1));
    await w.dragFrom(const Offset(2, 200), const Offset(320, 0));
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(page.row('生成中'), findsOneWidget);
    await page.tap(page.row('附有文档'));
    expect(find.byTooltip('移除附件 例子.txt'), findsOneWidget);
    expect(page.input.text, '附有文档');
    await page.menu();
    await page.tap(page.row('等待首字'));
    expect(find.byTooltip('移除附件 例子.txt'), findsNothing);
    expect(page.input.text, isEmpty);
    await page.tap(find.byTooltip('停止生成'));
    await w.pumpAndSettle();
  });

  testWidgets('生成中可从设置维护供应商，原请求仍使用提交时的配置', (w) async {
    final page = _Page(w);
    await page.start();
    await page.send('等待配置修改');
    await page.menu();
    await page.tap(page.row('设置'));
    await w.pumpAndSettle();
    await page.tap(find.text('供应商'));
    await w.pumpAndSettle();
    await page.tap(find.text(g.name));
    await w.pumpAndSettle();
    expect(find.byTooltip('显示密钥'), findsOneWidget);
    await w.enterText(find.byType(LumaField).first, '新的名称');
    await w.pump(const Duration(seconds: 1));
    expect(find.text('保存配置'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(parseConfig(page.vault.values['gateway']).active.label, '新的名称');
    expect(page.requests.single.gateway.name, g.name);
    expect(page.requests.single.stopped, isFalse);
    page.requests.single.result.complete('原请求返回');
    await w.pumpAndSettle();
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await page.tap(find.byTooltip('沉浸阅读'));
    await w.pumpAndSettle();
    expect(find.text('原请求返回'), findsOneWidget);
  });

  testWidgets('历史页与其他会话不弹出原会话审批，回到原会话可拒绝', (w) async {
    final page = _Page(w);
    await page.vault.seedThreads([Thread(g.url)..draft = '另一草稿']);
    await page.enableScript();
    await page.start();
    await page.send('请求审批');
    await page.menu();
    await page.tap(page.row('聊天历史'));
    page.requests.single.result.complete('skill_python');
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(find.text('允许这一次'), findsNothing);
    await page.tap(find.text('另一草稿').first);
    await w.pumpAndSettle();
    expect(page.input.text, '另一草稿');
    expect(find.text('允许这一次'), findsNothing);
    await page.menu();
    expect(page.row('待确认'), findsOneWidget);
    await page.tap(page.row('请求审批'));
    expect(find.text('允许这一次'), findsOneWidget);
    await page.tap(find.text('取消'));
    await w.pumpAndSettle();
    expect(page.requests, hasLength(1));
    await page.menu();
    expect(page.row('失败'), findsOneWidget);
  });

  testWidgets('打开抽屉时收到审批，仍能新建对话并继续工作', (w) async {
    final page = _Page(w);
    await page.enableScript();
    await page.start();
    await page.send('一个工具请求');
    await page.menu();
    page.requests.single.result.complete('skill_python');
    await w.pump();
    await w.pump(const Duration(milliseconds: 400));
    expect(page.row('待确认'), findsOneWidget);
    expect(find.text('允许这一次'), findsNothing);
    await page.tap(page.row('新对话'));
    expect(find.text('允许这一次'), findsNothing);
    await page.send('独立请求');
    page.requests.last.result.complete('独立回答');
    await w.pumpAndSettle();
    await page.menu();
    expect(page.row('待确认'), findsOneWidget);
    expect(page.row('已完成'), findsOneWidget);
    await page.tap(page.row('一个工具请求'));
    expect(find.text('允许这一次'), findsOneWidget);
    await page.tap(find.text('取消'));
    await w.pumpAndSettle();
  });

  testWidgets('后台回复结束不改变阅读位置与输入焦点，返回长文仍停在原处', (w) async {
    final page = _Page(w);
    await page.vault.seedThreads([
      Thread(g.url)..turns.add(Turn('长文', 'm')..answer = '示例内容\n\n' * 45),
    ]);
    await page.start();
    await page.send('等待中的问题');
    await page.menu();
    await page.tap(page.row('长文'));
    await w.pumpAndSettle();
    await w.drag(find.byType(FollowChat), const Offset(0, 145));
    await w.pumpAndSettle();
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    await w.enterText(page.field, '继续阅读');
    await w.pumpAndSettle();
    final before = page.offset;
    page.requests.single.result.complete('后台回答');
    await w.pumpAndSettle();
    expect(page.offset, closeTo(before, 1));
    expect(page.input.text, '继续阅读');
    expect(w.widget<TextField>(page.field).focusNode!.hasFocus, isTrue);
    await page.menu();
    await page.tap(page.row('等待中的问题'));
    expect(find.text('后台回答'), findsOneWidget);
    await page.menu();
    await page.tap(page.row('长文'));
    await w.pumpAndSettle();
    expect(page.offset, closeTo(before, 1));
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    await page.send('阅读后再问');
    page.requests.last.result.complete('新的回答\n\n' * 30);
    await w.pumpAndSettle();
    final follow = w.state<FollowChatState>(find.byType(FollowChat));
    expect(follow.scroll.position.extentAfter, lessThanOrEqualTo(1));
    expect(follow.widget.thread!.anchor, isNull);
    expect(find.byTooltip('回到最新消息'), findsNothing);
  });
}
