import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/agent/ask.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/features/chat/share_document.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import '../support/fixtures.dart' show Memory;
import '../support/test_page.dart';
import '../support/text_input.dart';
import '../support/viewports.dart';

class _Title {
  int calls = 0;
  late final reply = Completer<String>();
  late Gateway sent;
  late List<Json> messages;
  late bool title;
  bool stopped = false;
  ModelApi create(Gateway g, List<Json> inputs, bool test) {
    sent = g;
    messages = inputs;
    return _TitleApi(g, inputs, test, this);
  }
}

class _TitleApi extends ModelApi {
  _TitleApi(super.gateway, super.history, super.test, this.owner);
  final _Title owner;
  @override
  Future<void> send(ModelStep step) async {
    owner.calls++;
    owner.title = step.meter.askPurpose == AskPurpose.documentTitle;
    step.emit(jsonEncode({'t': await owner.reply.future}));
    step.stream.ended = true;
  }

  @override
  void stop() => owner.stopped = true;
  @override
  Future<void> close() async {}
  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) => fail('标题请求不能续调');
}

void main() {
  setUpMobileViewport();
  const service = Gateway(
    id: 'test',
    model: 'custom',
    key: 'synthetic',
    prompt: 'private role',
    models: ['custom', 'other'],
  );
  final book = Book([service], 0, (providerId: 'test', model: 'other'));
  const answer =
      '```\n# 跳过代码\n```\n# **阅读**测试 / [计划](https://example.org)\n\n正文 😀\n';
  test('文件名清理路径、保留名和重复扩展名', () {
    expect(documentName('../a:b.md.MD'), 'a b');
    expect(documentName('CON'), '_CON');
    expect(documentName('.md'), isEmpty);
    expect(documentName('😀' * 70), '😀' * 40);
  });
  late Thread thread;
  late Turn turn;
  late _Title agent;
  late List<(String, String)> files;
  setUp(() {
    thread = Thread(service.url);
    turn = Turn('不要分享的问题', 'm')
      ..answer = '旧回复'
      ..finish();
    turn.regenerate('m', endpoint: service.url);
    turn
      ..answer = answer
      ..finish();
    thread.turns.add(turn);
    agent = _Title();
    files = [];
  });
  Future<void> open(
    WidgetTester w, {
    bool dark = false,
    bool configured = true,
    bool cancel = false,
    Future<bool> Function()? picker,
  }) async {
    final ledger = Ledger(Memory());
    addTearDown(ledger.dispose);
    await w.pumpWidget(
      TestPage(
        dark: dark,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () {
                showDocumentShare(
                  ctx,
                  thread,
                  turn,
                  configured ? book : Book([service]),
                  ledger,
                  createAsk: () => Ask(ledger, createApi: agent.create),
                  send: (name, bytes) async {
                    files.add((name, utf8.decode(bytes)));
                    if (picker != null) return picker();
                    return !cancel;
                  },
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await w.tap(find.text('打开'));
    await w.pumpAndSettle();
  }

  testWidgets('分享 Markdown 文件名使用普通键盘，支持组字和复制粘贴', (w) async {
    await open(w, configured: false);
    await checkTextEditing(w, find.byType(EditableText));
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
    expect(files.single.$1, '中文.md');
  });

  for (final size in Viewports.all) {
    testWidgets('分享面板底部只有一个通栏保存按钮，键盘打开仍可操作 $size', (w) async {
      w.useViewport(size);
      if (size == Viewports.mobile) {
        w.view.viewInsets = const FakeViewPadding(bottom: 330);
        addTearDown(w.view.resetViewInsets);
      }
      await open(w, dark: size == Viewports.mobile);
      expect(find.text('取消'), findsNothing);
      final confirm = find.text('保存文档');
      final title = find.text('分享文档');
      final name = find.byType(EditableText);
      final generate = find.text('使用模型生成标题');
      expect(w.getCenter(title).dx, closeTo(size.width / 2, 1));
      expect(w.getCenter(name).dy, greaterThan(w.getCenter(title).dy));
      expect(w.getCenter(confirm).dy, greaterThan(w.getCenter(generate).dy));
      final primary = find.widgetWithText(prism.FilledButton, '保存文档');
      expect(primary, findsOneWidget);
      expect(
        w.getSize(primary).width,
        closeTo((size.width > 680 ? 680 : size.width) - 40, 1),
      );
      expect(w.getSize(primary).height, greaterThanOrEqualTo(48));
      expect(
        w.getBottomLeft(primary).dy,
        lessThanOrEqualTo(size.height - w.view.viewInsets.bottom),
      );
      expect(
        w.getCenter(find.text('.md')).dy,
        closeTo(w.getCenter(name).dy, 2),
      );
      expect(w.getCenter(generate).dy, greaterThan(w.getCenter(name).dy));
      expect(
        w.getBottomLeft(generate).dy,
        lessThan(size.height - w.view.viewInsets.bottom),
      );
      expect(generate.hitTestable(), findsOneWidget);
      await w.tapAt(const Offset(8, 100));
      await w.pumpAndSettle();
      expect(title, findsNothing);
      expect(files, isEmpty);
      expect(agent.calls, 0);
    });
    testWidgets('系统保存窗口等待、取消、失败和重试期间始终只有一个保存按钮 $size', (w) async {
      w.useViewport(size);
      var result = Completer<bool>();
      await open(w, configured: false, picker: () => result.future);
      await w.enterText(find.byType(EditableText), '稿件');
      await w.pumpAndSettle();
      final button = find.text('保存文档');
      final mouse = await w.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      Future<void> click() async {
        final at = w.getCenter(button);
        await mouse.moveTo(at);
        await w.pumpAndSettle();
        await mouse.down(at);
        await w.pump();
        await mouse.up();
        await w.pumpAndSettle();
        expect(w.takeException(), isNull);
        expect(button, findsOneWidget);
      }

      await click();
      expect(files, hasLength(1));
      await click();
      expect(files, hasLength(1));
      result.complete(false);
      await w.pumpAndSettle();
      expect(button, findsOneWidget);
      result = Completer<bool>();
      await click();
      result.completeError(StateError('picker'));
      await w.pumpAndSettle();
      expect(find.textContaining('请重试'), findsOneWidget);
      result = Completer<bool>();
      await click();
      result.complete(true);
      await w.pumpAndSettle();
      expect(files, hasLength(3));
      expect(button, findsNothing);
      expect(w.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    testWidgets('改名优先，迟到的生成结果不覆盖，文档只包含当前版本 $size', (w) async {
      w.useViewport(size);
      await open(w);
      expect(agent.calls, 0);
      expect(
        w.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      await w.tap(find.text('使用模型生成标题'));
      await w.pumpAndSettle();
      expect(agent.calls, 1);
      expect(agent.title, isTrue);
      expect(agent.messages, [
        {'role': 'user', 'content': answer},
      ]);
      expect(agent.sent.model, 'other');
      expect(agent.sent.prompt, isNot(contains(service.prompt)));
      expect(agent.sent.enabledTools, isEmpty);
      expect(agent.sent.requestMaxRetries + agent.sent.streamMaxRetries, 0);
      expect(agent.sent.outputBudget, 64);
      final field = find.byType(EditableText);

      await w.enterText(field, '手动.md');
      agent.reply.complete('自动');
      await w.pumpAndSettle();
      expect(agent.stopped, isTrue);
      expect(w.widget<EditableText>(field).controller.text, '手动.md');
      await w.tap(find.text('保存文档'));
      await w.pumpAndSettle();
      expect(files, [('手动.md', answer)]);
      await open(w);
      expect(agent.calls, 1);
      expect(w.widget<EditableText>(field).controller.text, isEmpty);
    });
  }
  testWidgets('大字号下文件名和扩展名不重叠，键盘打开仍能保存', (w) async {
    w.useAccessibility(scale: 2, disableAnimations: true);
    w.view.viewInsets = const FakeViewPadding(bottom: 350);
    addTearDown(w.view.resetViewInsets);
    await open(w);
    await w.enterText(find.byType(EditableText), '测试长文件名' * 12);
    await w.pumpAndSettle();
    expect(w.takeException(), isNull);
    expect(
      w.getTopRight(find.byType(EditableText)).dx,
      lessThan(w.getTopLeft(find.text('.md')).dx),
    );
    expect(find.text('取消'), findsNothing);
    expect(find.text('保存文档').hitTestable(), findsOneWidget);
    expect(find.text('使用模型生成标题').hitTestable(), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(agent.calls, 0);
  });
  testWidgets('未配置或临时对话不联网，文件选择取消后保留输入，空名不可提交', (w) async {
    await open(w, configured: false, cancel: true);
    expect(agent.calls, 0);
    expect(find.text('使用模型生成标题'), findsNothing);
    final field = find.byType(EditableText);
    expect(w.widget<EditableText>(field).controller.text, isEmpty);
    expect(w.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await w.enterText(field, '  ');
    await w.pumpAndSettle();
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
    expect(files, isEmpty);
    await w.enterText(field, '稿件');
    await w.pumpAndSettle();
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
    expect(find.text('稿件'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    thread = Thread(service.url, temporary: true)..turns.add(turn);
    await open(w);
    expect(agent.calls, 0);
    expect(find.text('使用模型生成标题'), findsNothing);
    await w.enterText(field, '临时');
    await w.pumpAndSettle();
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
  });
  testWidgets('打开时聚焦空文件名，主动生成后仍能编辑，重新打开不回填', (w) async {
    await open(w);
    final field = find.byType(EditableText);
    expect(w.widget<EditableText>(field).controller.text, isEmpty);
    expect(w.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    expect(w.testTextInput.isVisible, isTrue);
    expect(agent.calls, 0);
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
    expect(files, isEmpty);
    await w.tap(find.text('使用模型生成标题'));
    await w.pumpAndSettle();
    expect(agent.calls, 1);
    await w.tap(find.text('正在生成标题…'));
    await w.pumpAndSettle();
    expect(agent.calls, 1);
    agent.reply.complete('自动标题.md');
    await w.pumpAndSettle();
    expect(w.widget<EditableText>(field).controller.text, '自动标题');
    await w.enterText(field, '编辑后');
    await w.pumpAndSettle();
    await w.tap(find.text('保存文档'));
    await w.pumpAndSettle();
    expect(files, [('编辑后.md', answer)]);
    await open(w);
    expect(w.widget<EditableText>(field).controller.text, isEmpty);
    expect(agent.calls, 1);
  });
  testWidgets('生成失败保留手动输入并可重试', (w) async {
    await open(w);
    await w.enterText(find.byType(EditableText), '原名');
    await w.pumpAndSettle();
    expect(agent.calls, 0);
    await w.tap(find.text('使用模型生成标题'));
    await w.pumpAndSettle();
    agent.reply.completeError(StateError('failure'));
    await w.pumpAndSettle();
    expect(find.text('原名'), findsOneWidget);
    expect(find.textContaining('未能生成标题'), findsOneWidget);
    expect(find.text('使用模型生成标题').hitTestable(), findsOneWidget);
    agent = _Title();
    await w.tap(find.text('使用模型生成标题'));
    await w.pumpAndSettle();
    agent.reply.complete('重试成功');
    await w.pumpAndSettle();
    expect(find.text('重试成功'), findsOneWidget);
    expect(find.textContaining('未能生成标题'), findsNothing);
  });
  testWidgets('生成时关闭面板取消请求，再次打开不接收上一次的标题', (w) async {
    await open(w);
    await w.tap(find.text('使用模型生成标题'));
    await w.pumpAndSettle();
    final previous = agent;
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(previous.stopped, isTrue);
    agent = _Title();
    await open(w);
    previous.reply.complete('迟到的标题');
    await w.pumpAndSettle();
    expect(
      w.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
    expect(agent.calls, 0);
  });
}
