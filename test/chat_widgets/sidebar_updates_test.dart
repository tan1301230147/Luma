import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/reply.dart' show Reply;
import 'package:material_ui/material_ui.dart';

import '../chat/session_test.dart' show Memory, g;
import 'input_replay.dart';

final _field = find.byType(TextField);
ChatController _chat(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(_field),
).read(chatProvider.notifier);

Future<void> _start(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 800);
  addTearDown(tester.view.reset);
  final vault = Memory();
  await vault.save('gateway', Book([g]).toJson());
  final thread = Thread(g.url)..turns.add(Turn('已有问题', 'm')..answer = '已有回答');
  await vault.save('history', [thread]);
  await tester.pumpWidget(Luma(vault));
  await tester.pumpAndSettle();
}

class _HistoryThread extends Thread {
  _HistoryThread(int i) : super(g.url) {
    draft = '历史 $i';
    time = DateTime(2020).add(Duration(minutes: i));
  }
  static int sortReads = 0;

  @override
  bool get pinned {
    sortReads++;
    return super.pinned;
  }
}

void main() {
  testWidgets('抽屉和常驻会话栏滚动时，用量统计固定在设置上方', (w) async {
    await _start(w);
    final chat = _chat(w);
    chat.all.addAll(List.generate(32, _HistoryThread.new));
    chat.refresh();
    for (final width in [375.0, 1200.0]) {
      w.view.physicalSize = Size(width, 720);
      await w.pumpAndSettle();
      if (width < 720) {
        await w.tap(find.byTooltip('菜单'));
        await w.pumpAndSettle();
      }
      expect(find.text('模型与供应商'), findsNothing);
      final stats = find.text('用量统计');
      final settings = find.text('设置');
      final before = w.getCenter(stats);
      expect(before.dy, greaterThan(w.getCenter(find.text('临时对话')).dy));
      expect(before.dy, lessThan(w.getCenter(settings).dy));
      await w.drag(find.text('临时对话'), const Offset(0, -480));
      await w.pumpAndSettle();
      expect(find.text('临时对话').hitTestable(), findsNothing);
      expect(w.getCenter(stats.hitTestable()), before);
    }
  });

  testWidgets('已完成的会话及时显示和清除草稿，不重建聊天列表', (w) async {
    await _start(w);
    final chat = _chat(w);
    final thread = chat.all.single;
    chat.open(thread);
    await w.pumpAndSettle();
    final list = w.widget<FollowChat>(find.byType(FollowChat));
    final draft = find.descendant(
      of: find.byKey(ValueKey(thread.id)),
      matching: find.text('草稿'),
    );
    for (final text in ['第一字', '接着输入', '']) {
      await w.enterText(_field, text);
      await w.pump();
      expect(draft, text.isEmpty ? findsNothing : findsOneWidget);
      expect(w.widget<FollowChat>(find.byType(FollowChat)), same(list));
    }
    await w.pump(const Duration(milliseconds: 550));
  });

  testWidgets('新草稿标题更新，清空后从侧栏消失，再次输入重新出现', (w) async {
    await _start(w);
    await w.enterText(_field, '起草');
    await w.pump();
    final chat = _chat(w);
    final row = find.byKey(ValueKey(chat.current!.id));
    expect(row, findsOneWidget);
    await w.enterText(_field, '');
    await w.pump();
    expect(row, findsNothing);
    for (final text in ['重新输入', '重新输入并补充']) {
      await w.enterText(_field, text);
      await w.pump();
      expect(
        find.descendant(of: row, matching: find.text(text)),
        findsOneWidget,
      );
    }
    await w.pump(const Duration(milliseconds: 550));
  });

  testWidgets('连续分片复用两千条历史的排序，置顶与归档后仍重新分组', (w) async {
    final replay = InputReplay(w);
    await replay.start();
    w.view.physicalSize = const Size(1200, 800);
    final chat = _chat(w);
    final history = List.generate(2000, _HistoryThread.new);
    chat.all.addAll(history);
    _HistoryThread.sortReads = 0;
    chat.refresh();
    await w.pump();
    expect(find.text('历史 1999'), findsOneWidget);
    expect(_HistoryThread.sortReads, greaterThan(2000));
    _HistoryThread.sortReads = 0;
    for (var i = 0; i < 8; i++) {
      replay.request.step.emit('字');
      await w.pump(const Duration(milliseconds: 50));
      expect(w.widget<Reply>(find.byType(Reply).last).text, '字' * (i + 1));
    }
    expect(chat.current!.turns.last.answer, '字' * 8);
    expect(_HistoryThread.sortReads, 0);
    history.first.pinned = true;
    chat.refresh();
    await w.pump();
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('历史 0'), findsOneWidget);
    history.first.archived = true;
    chat.refresh();
    await w.pump();
    expect(find.text('置顶'), findsNothing);
    expect(find.text('历史 0'), findsNothing);
    replay.request.finish();
    await w.pumpAndSettle();
    expect(find.text('进行中'), findsNothing);
  });
}
