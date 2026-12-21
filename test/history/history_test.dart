import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/history.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

Thread conversation(String title) => Thread('https://example.org')
  ..turns.add(Turn(title, 'demo')..answer = '查找 FLUTTER 文档')
  ..turns.add(Turn('再说一次', 'demo')..answer = '最新回复');

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('折叠片段前的空行，保留字面符号和匹配内容', (tester) async {
    final t = conversation('前端');
    t.turns.first.answer = '内容\n\n\n\n[重要] 结论';
    await tester.pumpWidget(
      MaterialApp(theme: design(), home: History([t], (_) async => true)),
    );
    await tester.enterText(find.byType(TextField), '[重要]');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('内容 [重要] 结论', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('搜索展示命中轮次的原文，并突出区分匹配词', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: History([conversation('前端')], (_) async => true),
      ),
    );
    await tester.enterText(find.byType(TextField), 'flutter');
    await tester.pumpAndSettle();
    final match = find.textContaining('查找 FLUTTER 文档', findRichText: true);
    expect(match, findsOneWidget);
    final text = tester.widget<RichText>(match).text;
    final highlight = text.getSpanForPosition(const TextPosition(offset: 4));
    expect(highlight!.toPlainText(), 'FLUTTER');
    expect(highlight.style?.backgroundColor, isNotNull);
    expect(find.text('最新回复'), findsNothing);
  });

  testWidgets('批量删除先确认，取消后保留选择，提交只删除选中对话', (tester) async {
    final items = [conversation('甲'), conversation('乙'), conversation('丙')];
    final removed = <Thread>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: History(
          items,
          (batch) async {
            removed.addAll(batch);
            items.removeWhere(batch.contains);
            return true;
          },
          undo: (before) async {
            items
              ..clear()
              ..addAll(before);
            return true;
          },
        ),
      ),
    );
    await tester.longPress(find.text('甲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('丙'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    await tester.tap(find.byTooltip('删除所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(removed.map((t) => t.title), ['甲', '丙']);
    expect(items.single.title, '乙');
    await tap(tester, find.text('撤销'));
    expect(items.map((t) => t.title), ['甲', '乙', '丙']);
  });

  testWidgets('同一对话命中多轮时全选按对话去重，清空提示包含筛选外对话', (tester) async {
    final matched = conversation('目标')..turns.first.answer = '另一个回复';
    final rest = conversation('其他')..turns.last.answer = '忽略此项';
    final items = [matched, rest];
    List<Thread>? request;
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: History(items, (targets) async {
          request = targets;
          return false;
        }),
      ),
    );
    await tester.enterText(find.byType(TextField), '回复');
    await tester.pumpAndSettle();
    expect(find.text('目标'), findsNWidgets(2));
    await tap(tester, find.text('清空'));
    expect(find.textContaining('全部 2 段对话'), findsOneWidget);
    await tap(tester, find.text('取消'));
    expect(request, isNull);
    await tap(tester, find.byTooltip('多选'));
    await tap(tester, find.byTooltip('全选当前结果'));
    await tap(tester, find.byTooltip('删除所选'));
    await tap(tester, find.text('删除'));
    expect(request, [matched]);
    expect(find.text('删除失败，请稍后重试'), findsOneWidget);
    expect(find.text('已选 1'), findsOneWidget);
    expect(items, [matched, rest]);
  });

  testWidgets('搜索与书签向聊天页返回匹配轮次的 ID，普通打开保留阅读位置', (tester) async {
    final thread = conversation('标题')..turns.first.bookmarked = true;
    Thread? opened;
    final jumps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async {
                opened = await Navigator.push<Thread>(
                  c,
                  MaterialPageRoute(
                    builder: (_) => History(
                      [thread],
                      (_) async => false,
                      onJump: jumps.add,
                    ),
                  ),
                );
              },
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('进入'));
    await tap(tester, find.text('标题'));
    expect(opened, thread);
    expect(jumps, isEmpty);
    await tap(tester, find.text('进入'));
    await tap(tester, find.text('书签'));
    await tap(tester, find.text('标题'));
    expect(jumps, [thread.turns.first.id]);
    await tap(tester, find.text('进入'));
    await tester.enterText(find.byType(TextField), '再说一次');
    await tester.pumpAndSettle();
    await tap(tester, find.text('标题'));
    expect(jumps, [thread.turns.first.id, thread.turns.last.id]);
  });

  testWidgets('在对话中查找，前后轮询后定位', (tester) async {
    final thread = conversation('前端')..turns.last.answer = '另一篇文档';
    String? jump;
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async => jump = await searchThread(c, thread),
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('进入'));
    await tester.enterText(find.byType(TextField), '文档');
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('上一个匹配'));
    expect(find.text('第 2 轮'), findsOneWidget);
    await tap(tester, find.byTooltip('下一个匹配'));
    expect(find.text('第 1 轮'), findsOneWidget);
    await tap(tester, find.text('定位'));
    expect(jump, thread.turns.first.id);
  });

  testWidgets('重命名、去重标签与归档，保存失败时回滚', (tester) async {
    final thread = conversation('标题');
    var allow = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: History([thread], (_) async => false, save: (_) async => allow),
      ),
    );
    await tap(tester, find.byTooltip('对话操作'));
    await tap(tester, find.text('重命名'));
    await tester.enterText(find.byType(TextFormField), '不会保存');
    await tap(tester, find.text('保存'));
    expect(thread.customTitle, isEmpty);
    expect(find.text('标题'), findsOneWidget);
    allow = true;
    await tap(tester, find.byTooltip('对话操作'));
    await tap(tester, find.text('编辑标签'));
    await tester.enterText(find.byType(TextFormField), '工作, 读书，工作');
    await tap(tester, find.text('保存'));
    expect(thread.tags, ['工作', '读书']);
    await tap(tester, find.byTooltip('对话操作'));
    await tap(tester, find.text('归档').last);
    expect(thread.archived, isTrue);
  });

  for (final (size, scale, dark) in [
    (const Size(375, 720), 1.0, false),
    (const Size(320, 640), 2.0, true),
    (const Size(812, 375), 1.6, true),
  ]) {
    testWidgets('大字与横屏下的标签、草稿和置顶筛选 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = Thread('https://example.org')
        ..pinned = true
        ..tags = ['阅读']
        ..draft = '读书笔记';
      final items = [conversation('普通'), draft];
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
          home: History(items, (_) async => false, save: (_) async => true),
        ),
      );
      expect(find.textContaining('草稿'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('读书笔记')).dy,
        lessThan(tester.getTopLeft(find.text('普通')).dy),
      );
      await tap(tester, find.text('置顶'));
      expect(find.text('普通'), findsNothing);
      await tap(tester, find.text('全部'));
      await tap(tester, find.text('标签'));
      await tap(tester, find.text('阅读'));
      expect(find.text('普通'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  test('对话归档包含所有问答和工具记录，不输出附件源路径、正文及草稿', () async {
    final thread = Thread('https://private.invalid')
      ..draft = 'private draft'
      ..turns.add(
        Turn(
          '说明内容',
          'demo',
          attachments: [
            {
              'id': 'private id',
              'name': 'private/说明.pdf',
              'data': 'private bytes',
            },
          ],
        )..answer = 'private version',
      );
    final turn = thread.turns.single;
    turn.regenerate('demo', endpoint: 'https://private.invalid');
    turn
      ..answer = '当前答案'
      ..note = 'private note'
      ..error = 'private error'
      ..tools.add({'info': 'private tool call'});
    final root = await Directory.systemTemp.createTemp('history-export-');
    addTearDown(() => root.delete(recursive: true));
    final pack = await TraceStore(FileVault(root)).preview(thread, []);
    final text = pack.files['conversation.json']!;
    expect(text, contains('当前答案'));
    expect(text, contains('private version'));
    expect(text, contains('private tool call'));
    expect(text, contains('说明.pdf'));
    expect(text, isNot(contains('private/')));
    expect(text, isNot(contains('private draft')));
    expect(text, isNot(contains('private bytes')));
  });
}
