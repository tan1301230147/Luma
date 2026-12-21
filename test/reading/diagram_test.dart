import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/conversation/conversation.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import 'package:luma_agent/features/preview/diagram.dart';
import 'package:luma_agent/features/preview/preview.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

const _flow = 'flowchart LR\n  A[准备] --> B[完成]\n';
const _message = '```mermaid\n$_flow```';

Widget _page(Widget child) => MaterialApp(
  theme: design(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

Widget _markdown(String message) =>
    MarkdownView(root: Node.tree(parseMessage((message, true))));

void main() {
  testWidgets('the streaming reply cannot open a premature reader snapshot', (
    w,
  ) async {
    final turn = Turn('图表', 'demo')..answer = _message;
    await w.pumpWidget(_page(Exchange(turn, true, null)));
    expect(find.byTooltip('沉浸阅读'), findsNothing);
    expect(w.widget<Reply>(find.byType(Reply)).streaming, isTrue);
    expect(find.byType(DiagramView), findsNothing);
    await w.pumpWidget(_page(Exchange(turn, false, null)));
    expect(find.byTooltip('沉浸阅读'), findsOneWidget);
  });

  testWidgets(
    'completed visible diagrams replace streaming source and copy verbatim',
    (w) async {
      String? copied;
      final messenger = w.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      Future<void> load(bool streaming) async {
        await w.pumpWidget(_page(Reply(_message, streaming: streaming)));
        await w.pump(const Duration(milliseconds: 90));
        for (var i = 0; i < 50; i++) {
          await w.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await w.pump(const Duration(milliseconds: 20));
          if ((streaming ? find.byTooltip('复制代码') : find.byType(DiagramView))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        await w.pumpAndSettle();
      }

      await load(true);
      expect(find.byTooltip('复制代码'), findsOneWidget);
      expect(find.byType(DiagramView), findsNothing);
      await load(false);
      expect(find.byType(DiagramView), findsOneWidget);
      await w.tap(find.byTooltip('复制源码'));
      await w.pumpAndSettle();
      expect(copied, _flow);
      await w.tap(find.text('源码'));
      await w.pumpAndSettle();
      expect(find.byType(DiagramView), findsNothing);
      expect(find.byTooltip('自动换行'), findsOneWidget);
      await w.tap(find.text('图表'));
      await w.pumpAndSettle();
      expect(find.byType(DiagramView), findsOneWidget);
    },
  );

  testWidgets('bad, oversized and unfinished Mermaid blocks stay readable', (
    w,
  ) async {
    for (final (message, hint) in [
      ('```mermaid\n$_flow', '代码块未闭合'),
      ('```mermaid\nbad diagram\n```', '无法绘制此图表'),
      ('```mermaid\nflowchart LR\nA[错误 --> B\n```', '无法绘制此图表'),
      ('```mermaid\n$_flow${'A --> B\n' * 1200}```', '图表过大'),
      ('```mermaid\npacket\n0-6000: "头部"\n```', '图表过大'),
      ('```mermaid\nblock-beta\ncolumns 6000\nA\n```', '图表过大'),
      ('```mermaid\n%%{init: {}}%%\n$_flow```', '不支持图表指令'),
      (
        '```mermaid\n${_flow}click A "https://example.invalid/"\n```',
        '不支持图表指令',
      ),
      ('```mermaid\n---\nconfig:\n  theme: dark\n---\n$_flow```', '不支持图表指令'),
    ]) {
      await w.pumpWidget(_page(_markdown(message)));
      await w.pumpAndSettle();
      expect(find.textContaining(hint), findsOneWidget);
      expect(find.byTooltip('自动换行'), findsOneWidget);
      expect(find.byTooltip('查看图表'), findsNothing);
    }
  });

  testWidgets('only completed HTML code offers a preview', (w) async {
    BlockPreview? target;
    await w.pumpWidget(
      _page(
        PreviewTarget(
          open: (block) => target = block,
          child: _markdown(
            '<p>段落</p>\n\n```js\nalert(1)\n```\n\n> ~~~html\n> <p>完整</p>\n> ~~~\n\n```html\n<p>未完成',
          ),
        ),
      ),
    );
    await w.pumpAndSettle();
    expect(find.text('预览'), findsOneWidget);
    expect(find.byTooltip('全屏查看代码'), findsNWidgets(3));
    expect(target, isNull);
    await w.tap(find.text('预览'));
    expect(target, (index: 1, language: 'html', source: '<p>完整</p>\n'));
  });

  testWidgets(
    'dragging an inline diagram scrolls the document and loads the second diagram',
    (w) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final longFlow = 'graph TD\n  A[${'长中文节点' * 16}] --> B[核对]\n';
      BlockPreview? target;
      await w.pumpWidget(
        MaterialApp(
          theme: design(dark: true),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(1.8),
                disableAnimations: true,
              ),
              child: SingleChildScrollView(
                controller: controller,
                child: SizedBox(
                  width: 320,
                  child: PreviewTarget(
                    open: (block) => target = block,
                    child: _markdown(
                      '$_message\n\n${'间隔段落\n\n' * 30}```mermaid\n$longFlow```',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
      final diagram = find.byType(DiagramView);
      expect(w.widget<DiagramView>(diagram).source, _flow);
      await w.drag(diagram, const Offset(0, -100));
      await w.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      controller.jumpTo(controller.position.maxScrollExtent);
      await w.pumpAndSettle();
      expect(w.widget<DiagramView>(diagram).source, longFlow);
      expect(w.getSize(diagram).width, lessThanOrEqualTo(320));
      await w.tap(find.byTooltip('查看图表').last);
      expect(target, (index: 1, language: 'mermaid', source: longFlow));
      controller.jumpTo(0);
      await w.pumpAndSettle();
      expect(w.widget<DiagramView>(diagram).source, _flow);
      expect(w.takeException(), isNull);
    },
  );

  testWidgets(
    'expanded diagram zooms, pans and resets without using the package popup',
    (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = const Size(375, 680);
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
      await w.pumpWidget(_page(_markdown(_message)));
      await w.pumpAndSettle();
      await w.tap(find.byTooltip('查看图表'));
      await w.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      final transform = w
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      await w.tap(find.byTooltip('放大图表'));
      await w.pumpAndSettle();
      final before = transform.value.clone();
      expect(before.getMaxScaleOnAxis(), greaterThan(1));
      await w.drag(viewer, const Offset(-40, 30));
      await w.pumpAndSettle();
      expect(transform.value, isNot(before));
      await w.tap(find.byTooltip('复位图表'));
      await w.pumpAndSettle();
      expect(transform.value, Matrix4.identity());
      await w.tap(find.byTooltip('关闭预览'));
      await w.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(find.byType(DiagramView), findsOneWidget);
      expect(w.takeException(), isNull);
    },
  );

  testWidgets('completing a visible diagram leaves a paused reader in place', (
    w,
  ) async {
    final state = GlobalKey<FollowChatState>();
    final thread = Thread('demo')..turns.add(Turn('流程图', 'demo'));
    final message = '${'正文前段\n\n' * 24}$_message\n\n${'正文后段\n\n' * 8}';
    final root = Node.tree(parseMessage((message, true)));
    Future<void> display(bool streaming) async {
      await w.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FollowChat.turns(
              key: state,
              thread: thread,
              onPosition: (a) => thread.anchor = a,
              itemBuilder: (_, _) =>
                  MarkdownView(root: root, streaming: streaming),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    await display(true);
    await w.drag(find.byType(CustomScrollView), const Offset(0, 120));
    await w.pumpAndSettle();
    final scroll = state.currentState!.scroll;
    final held = scroll.offset;
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    await display(false);
    expect(find.byType(DiagramView), findsOneWidget);
    expect(scroll.offset, held);
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    expect(w.takeException(), isNull);
  });
}
