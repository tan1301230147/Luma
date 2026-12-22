import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/chat.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/agent/activity.dart';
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
  testWidgets('网页步骤跟随已有正文并显示完整地址', (w) async {
    final t = Turn('问题', '模型')
      ..answer = '先核实。已查证。'
      ..tools.add({
        'id': 'open',
        'type': 'web_search',
        'label': '打开网页',
        'action': 'open_page',
        'status': 'completed',
        'offset': 4,
        'sources': [
          {'url': 'https://example.org/news?q=1'},
        ],
      })
      ..finish();
    await w.pumpWidget(screen(Exchange(Turn.from(t.toJson()), false, null)));
    expect(
      w.getTopLeft(find.text('先核实。')).dy,
      lessThan(w.getTopLeft(find.text('打开网页')).dy),
    );
    expect(
      w.getTopLeft(find.text('已查证。')).dy,
      greaterThan(w.getTopLeft(find.text('打开网页')).dy),
    );
    await tap(w, find.text('打开网页'));
    expect(find.text('https://example.org/news?q=1'), findsOneWidget);
  });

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

  testWidgets('继续生成只对有正文的中断回答开放，且需提供续写操作', (tester) async {
    final turn = Turn('测试', '模型', status: AnswerStatus.interrupted)
      ..answer = '部分回复';
    var requests = 0;
    Widget message() =>
        screen(Exchange(turn, false, null, onContinue: () => requests++));
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    expect(find.text('继续生成'), findsNothing);
    await tester.pumpWidget(message());
    expect(find.text('继续生成'), findsOneWidget);
    await tap(tester, find.text('继续生成'));
    expect(requests, 1);
    turn
      ..answer = '   '
      ..finish(stopped: true);
    await tester.pumpWidget(message());
    expect(find.text('继续生成'), findsNothing);
  });

  testWidgets('续写较早版本再次停止后，提示和跳转指向续写的版本', (tester) async {
    final turn = Turn('测试', '模型')
      ..answer = '部分回复'
      ..finish(stopped: true)
      ..regenerate('新模型', endpoint: 'https://example.org')
      ..answer = '新版本'
      ..finish()
      ..selectVersion(0)
      ..beginContinuation()
      ..answer += '续写'
      ..finish(stopped: true)
      ..selectVersion(1);
    await tester.pumpWidget(
      screen(Exchange(turn, false, null, onContinue: () {})),
    );
    expect(find.text('继续生成'), findsNothing);
    expect(find.text('第 1 版已停止，查看详情'), findsOneWidget);
    await tap(tester, find.text('第 1 版已停止，查看详情'));
    expect(turn.versionIndex, 0);
    expect(find.text('部分回复续写'), findsOneWidget);
    expect(find.text('继续生成'), findsOneWidget);
    expect(find.text('第 1 版已停止，查看详情'), findsNothing);
  });

  testWidgets('撤销本次续写需确认，取消保留正文，确认后可重新续写', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final turn = Turn('测试', '模型')
      ..answer = '原文'
      ..finish(stopped: true)
      ..beginContinuation()
      ..answer += '续写'
      ..finish();
    Widget message() => screen(
      Exchange(
        turn,
        false,
        null,
        onContinue: () {},
        onUndoContinuation: turn.undoContinuation,
      ),
    );
    await tester.pumpWidget(message());
    await tap(tester, find.byTooltip('更多操作'));
    expect(find.text('撤销本次续写'), findsOneWidget);
    await tap(tester, find.text('撤销本次续写'));
    expect(find.textContaining('用量和费用不变'), findsOneWidget);
    await tap(tester, find.text('取消'));
    expect(turn.answer, '原文续写');
    tester.view.physicalSize = const Size(812, 375);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('更多操作'));
    await tap(tester, find.text('撤销本次续写'));
    await tap(tester, find.text('撤销'));
    await tester.pumpWidget(message());
    expect(find.text('原文'), findsOneWidget);
    expect(find.text('继续生成'), findsOneWidget);
    await tap(tester, find.byTooltip('更多操作'));
    expect(find.text('撤销本次续写'), findsNothing);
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

  testWidgets('仅续写正文时旧工具仍显示已中断', (tester) async {
    final turn = Turn('测试', '模型')
      ..tools.add({
        'id': 'test',
        'type': 'web_search',
        'label': '联网搜索',
        'status': 'running',
        'sources': [],
      })
      ..answer = '前文'
      ..finish(stopped: true)
      ..beginContinuation();
    await tester.pumpWidget(screen(Exchange(turn, true, null)));
    expect(find.text('已中断'), findsOneWidget);
    expect(find.text('进行中'), findsNothing);
  });

  testWidgets('搜索完成收起有效网页标题，同名链接分别确认，取消不跳转', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final turn = Turn('测试', '模型')
      ..tools.add({
        'id': 'test',
        'type': 'web_search',
        'label': '联网搜索',
        'status': 'completed',
        'query': '关键词',
        'sources': [
          {'title': '来源标题', 'url': 'https://example.org/docs'},
          {'title': '来源标题', 'url': 'https://example.org/news'},
          {'title': '来源标题', 'url': 'https://example.org/docs'},
          {'title': 'example.org', 'url': 'https://example.org/docs'},
          {'title': 'example.org', 'url': 'https://example.org/old'},
          {'url': 'https://example.org/missing'},
          {'title': '无效来源', 'url': 'file:///tmp/test'},
          {'title': '无效来源', 'url': 'http://example.org'},
          {'title': '无效来源', 'url': 'https://u@example.org'},
        ],
      })
      ..answer = '回答正文'
      ..finish();
    await tester.pumpWidget(
      screen(Exchange(Turn.from(turn.toJson()), false, null)),
    );
    expect(find.text('回答正文'), findsOneWidget);
    expect(find.text('来源标题'), findsNothing);
    await tap(tester, find.text('联网搜索'));
    expect(find.text('来源标题'), findsNWidgets(2));
    expect(find.text('无效来源'), findsNothing);
    expect(find.text('https://example.org/missing'), findsOneWidget);
    await tap(tester, find.text('来源标题').first);
    expect(find.text('打开外部链接？'), findsOneWidget);
    expect(find.text('https://example.org/docs'), findsNWidgets(2));
    await tap(tester, find.text('取消'));
    expect(opened, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('来源标题').last);
    expect(find.text('https://example.org/news'), findsNWidgets(2));
    await tap(tester, find.text('在浏览器中打开'));
    expect(opened, ['https://example.org/news']);
  });

  testWidgets('同一回答多次搜索按网址去重，后到引用更新原位标题并保留各次记录', (tester) async {
    const url = 'https://example.org/docs';
    final turn = Turn('测试', '模型');
    final activity = ToolActivity((_) {}, (item) {
      final index = turn.tools.indexWhere((t) => t['id'] == item['id']);
      if (index < 0) {
        turn.tools.add(item);
      } else {
        turn.tools[index] = item;
      }
    });
    activity.update(
      'a',
      'web_search',
      'completed',
      sources: [
        {'url': url, 'title': '旧标题'},
        {'url': 'https://example.org/other', 'title': '另一网页'},
      ],
    );
    activity.update('b', 'calculate', 'completed', label: '计算器');
    activity.update(
      'c',
      'web_search',
      'completed',
      action: 'search',
      sources: [
        {'url': url, 'title': '旧标题'},
        {'url': 'https://EXAMPLE.org:443/other'},
        {'url': 'https://example.org/news', 'title': '独立标题'},
      ],
    );
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    await tap(tester, find.text('联网搜索').first);
    await tap(tester, find.text('联网搜索').last);
    expect(find.text('旧标题'), findsOneWidget);
    activity.citations([
      {'url': url, 'title': '新标题'},
      {'url': 'https://EXAMPLE.org:443/other', 'title': '另一网页'},
    ], 'citations');
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    expect(find.text('旧标题'), findsNothing);
    expect(find.text('新标题'), findsOneWidget);
    expect(find.text('另一网页'), findsOneWidget);
    expect(find.text('独立标题'), findsOneWidget);
    final calculator = tester.getTopLeft(find.text('计算器')).dy;
    expect(tester.getTopLeft(find.text('新标题')).dy, lessThan(calculator));
    expect(tester.getTopLeft(find.text('独立标题')).dy, greaterThan(calculator));
    expect(turn.tools, hasLength(3));
    expect(turn.tools.first['sources'].first['title'], '旧标题');
    expect(turn.tools.last['sources'].first['title'], '新标题');
    await tap(tester, find.text('新标题'));
    expect(find.text(url), findsNWidgets(2));
    await tap(tester, find.text('取消'));
  });

  testWidgets('无标题搜索仅显示网址，后续引用原位补齐', (tester) async {
    const url = 'https://example.org/info';
    final turn = Turn('测试', '模型');
    final search = <String, dynamic>{
      'id': 'search',
      'type': 'web_search',
      'action': 'search',
      'label': '联网搜索',
      'status': 'running',
      'sources': [
        {'url': url},
      ],
    };
    Future<void> frame() =>
        tester.pumpWidget(screen(Exchange(turn, true, null)));
    await frame();
    final progress = find.byType(LinearProgressIndicator);
    final initial = tester.getTopLeft(progress);
    turn.tools.add(search);
    await frame();
    expect(find.textContaining('进行中'), findsOneWidget);
    search['status'] = 'completed';
    await frame();
    expect(find.text('联网搜索'), findsOneWidget);
    expect(tester.getTopLeft(progress).dy, greaterThan(initial.dy));
    await tester.tap(find.text('联网搜索'));
    await tester.pump();
    search['sources'] = [
      {'url': url, 'title': '补齐标题'},
    ];
    await frame();
    expect(find.text('补齐标题'), findsOneWidget);
    expect(find.text('example.org'), findsNothing);
  });

  testWidgets('搜索失败和打开网页保留原工具详情', (tester) async {
    final turn = Turn('测试', '模型')
      ..tools.addAll([
        {
          'id': 'search',
          'type': 'web_search',
          'label': '联网搜索',
          'status': 'failed',
          'error': '搜索失败',
        },
        {
          'id': 'open',
          'type': 'web_search',
          'action': 'open_page',
          'label': '打开网页',
          'status': 'completed',
          'sources': [
            {'url': 'https://example.org'},
          ],
        },
      ]);
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    expect(find.text('失败'), findsOneWidget);
    await tap(tester, find.text('联网搜索'));
    expect(find.text('搜索失败'), findsOneWidget);
    expect(find.textContaining('1 个来源'), findsOneWidget);
    await tap(tester, find.text('打开网页'));
    expect(find.text('https://example.org'), findsOneWidget);
  });

  testWidgets('18 条搜索标题在窄屏大字下可重复展开和收起，无重复链接', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final titles = ['合成长标题' * 18, for (var i = 2; i <= 18; i++) '网页 $i'];
    final turn = Turn('测试', '模型')
      ..tools.add({
        'id': 'search',
        'type': 'web_search',
        'status': 'completed',
        'sources': [
          for (final (index, title) in titles.indexed)
            {'title': title, 'url': 'https://example.invalid/$index'},
          {'title': '网页 18', 'url': 'https://example.invalid/17'},
        ],
      });
    await tester.pumpWidget(screen(Exchange(turn, false, null)));
    for (var i = 0; i < 2; i++) {
      expect(find.text(titles.first), findsNothing);
      await tap(tester, find.text('联网搜索'));
      for (final title in titles) {
        expect(find.text(title), findsOneWidget);
        expect(tester.widget<Text>(find.text(title)).maxLines, 1);
      }
      await tap(tester, find.text('联网搜索'));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('生成期间允许复制旧版本，版本、书签和继续生成均不可变更', (tester) async {
    final turn = makeTurn()
      ..finish(error: '中断')
      ..beginContinuation()
      ..answer += '续写'
      ..finish(error: '再次中断');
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
          onUndoContinuation: () => actions++,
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
    expect(find.text('撤销本次续写'), findsNothing);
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
