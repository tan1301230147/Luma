import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/chat.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

Widget screen(Widget body) => MaterialApp(
  theme: design(),
  home: Scaffold(body: ListView(children: [body])),
);

Turn makeTurn() {
  final turn = Turn('测试', '首个模型')..answer = '原始回答';
  turn.regenerate('第二个模型', endpoint: 'https://example.org');
  return turn
    ..answer = '新的回答'
    ..finish();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('从更多操作直接查看较早的回答版本', (tester) async {
    final turn = makeTurn();
    turn.regenerate('第三个模型', endpoint: 'https://example.org');
    turn
      ..answer = '另一回答'
      ..finish();
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    await tap(tester, find.byTooltip('更多操作'));
    await tap(tester, find.text('查看其他版本'));
    await tap(tester, find.textContaining('首个模型'));
    expect(find.text('原始回答'), findsOneWidget);
  });

  testWidgets('重新生成出错后保留原回答，并允许主动查看中断版本', (tester) async {
    final turn = makeTurn();
    turn.regenerate('第三个模型', endpoint: 'https://example.org');
    turn
      ..answer = '部分回复'
      ..finish(error: '连接失败');
    await tester.pumpWidget(
      screen(Exchange(turn, false, null, onContinue: () {})),
    );
    expect(find.text('新的回答'), findsOneWidget);
    expect(turn.versionIndex, 1);
    await tap(tester, find.text('第 3 版生成失败，查看详情'));
    expect(turn.versionIndex, 2);
    expect(find.text('部分回复'), findsOneWidget);
    expect(find.text('连接失败'), findsOneWidget);
    expect(find.text('继续生成'), findsOneWidget);
  });

  testWidgets('选择上一版切换本轮回答，比较界面保留两个版本', (tester) async {
    final turn = makeTurn();
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    await tap(tester, find.byTooltip('上一版'));
    expect(turn.versionIndex, 0);
    expect(turn.answer, '原始回答');
    await tap(tester, find.byTooltip('对比回答版本'));
    expect(find.text('对比回答版本'), findsOneWidget);
    expect(find.text('原始回答'), findsOneWidget);
    expect(find.text('新的回答'), findsOneWidget);
    expect(turn.versionIndex, 0);
  });

  testWidgets('工具来源需主动展开，打开前确认完整地址，过滤非法链接', (tester) async {
    final turn = Turn('测试', '模型')
      ..tools.add({
        'id': 'test',
        'type': 'web_search',
        'label': '联网搜索',
        'status': 'completed',
        'query': '关键词',
        'sources': [
          {'title': '来源标题', 'url': 'https://example.org/docs'},
          {'title': '无效来源', 'url': 'file:///tmp/test'},
        ],
      });
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    expect(find.text('来源标题'), findsNothing);
    await tap(tester, find.text('联网搜索'));
    expect(find.text('关键词'), findsOneWidget);
    expect(find.text('无效来源'), findsNothing);
    await tap(tester, find.text('来源标题'));
    expect(find.text('打开外部链接？'), findsOneWidget);
    expect(find.text('https://example.org/docs'), findsOneWidget);
    await tap(tester, find.text('取消'));
  });

  testWidgets('生成期间允许复制旧版本，版本、书签和继续生成均不可变更', (tester) async {
    final turn = makeTurn()..error = '中断';
    int actions = 0;
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      screen(
        Exchange(
          turn,
          false,
          () => actions++,
          busy: true,
          onContinue: () => actions++,
          onBookmark: () => actions++,
          onChanged: () => actions++,
          onBranch: () => actions++,
        ),
      ),
    );
    await tap(tester, find.byTooltip('上一版'));
    await tap(tester, find.byTooltip('添加书签'));
    await tap(tester, find.text('继续生成'));
    await tap(tester, find.byTooltip('重试'));
    await tap(tester, find.byTooltip('复制回复'));
    expect(actions, 0);
    expect(copied, turn.answer);
    expect(turn.versionIndex, 1);
    await tap(tester, find.byTooltip('更多操作'));
    expect(find.text('从此处分支'), findsNothing);
  });

  for (final (size, dark, scale) in [
    (const Size(375, 720), false, 1.2),
    (const Size(812, 375), true, 1.8),
    (const Size(320, 640), true, 2.0),
  ]) {
    testWidgets('对比采用后同步会话，沉浸阅读行距保留在当前会话 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final thread = Thread('https://example.org')..turns.add(makeTurn());
      var persisted = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: design(dark: dark),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                Exchange(
                  thread.turns.first,
                  false,
                  () {},
                  thread: thread,
                  onChanged: () => persisted++,
                ),
              ],
            ),
          ),
        ),
      );
      await tap(tester, find.byTooltip('对比回答版本'));
      await tap(tester, find.text('采用此版'));
      expect(persisted, 1);
      expect(thread.turns.first.versionIndex, 0);
      await tap(tester, find.byTooltip('沉浸阅读'));
      await tap(tester, find.byTooltip('行距'));
      await tap(tester, find.text('1.85'));
      expect(thread.lineHeight, 1.85);
      expect(persisted, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
