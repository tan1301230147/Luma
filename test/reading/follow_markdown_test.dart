import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/conversation/conversation.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  testWidgets('追底时上一帧的占位变短触发回弹，下一分片到达仍然追底', (w) async {
    final thread = Thread('demo')..turns.add(Turn('问题', 'demo'));
    final key = GlobalKey<FollowChatState>();
    Future<void> show(double height) => w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: FollowChat.turns(
            key: key,
            thread: thread,
            onPosition: (anchor) => thread.anchor = anchor,
            itemBuilder: (_, _) => SizedBox(height: height),
          ),
        ),
      ),
    );
    await show(1800);
    await w.pumpAndSettle();
    await show(3600);
    await show(3552);
    final scroll = key.currentState!.scroll;
    expect(scroll.position.outOfRange, isTrue);
    await w.pump(const Duration(milliseconds: 16));
    await show(3660);
    await w.pumpAndSettle();
    expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
    expect(thread.anchor, isNull);
    expect(find.byTooltip('回到最新消息'), findsNothing);
  });
  for (final remount in [true, false]) {
    testWidgets('相邻回答${remount ? "重新挂载时" : "重排后"}缩短仍可连续拖动，停稳后工具和尾部变化保持同一行', (
      w,
    ) async {
      final thread = Thread('demo')
        ..turns.addAll([Turn('第一轮', 'demo'), Turn('第二轮', 'demo')]);
      final key = GlobalKey<FollowChatState>();
      final list = find.byType(CustomScrollView);
      Future<void> show({
        double first = 6100,
        double tool = 70,
        double tail = 2300,
      }) => w.pumpWidget(
        TestPage(
          home: Scaffold(
            body: FollowChat.turns(
              key: key,
              thread: thread,
              onPosition: (anchor) => thread.anchor = anchor,
              itemBuilder: (_, i) => i == 0
                  ? SizedBox(height: first, child: const Text('第一轮'))
                  : Column(
                      children: [
                        SizedBox(height: tool, child: const Text('工具')),
                        for (var i = 0; i < 24; i++) Text('阅读文字 $i'),
                        SizedBox(height: tail),
                      ],
                    ),
            ),
          ),
        ),
      );
      await show();
      await w.pumpAndSettle();
      final scroll = key.currentState!.scroll;
      expect(find.text('第一轮', skipOffstage: false), findsNothing);
      if (remount) await show(first: 1800);
      final finger = await w.startGesture(w.getCenter(list));
      await finger.moveBy(const Offset(0, 36));
      await w.pump();
      double top() => w.getTopLeft(find.text('阅读文字 12')).dy;
      for (var i = 0; i < 30 && top() < 100; i++) {
        await finger.moveBy(const Offset(0, 120));
        await w.pump();
      }
      expect(find.text('第一轮', skipOffstage: false), findsOneWidget);
      final held = top();
      expect(held, inInclusiveRange(100, 220));
      await show(first: 1800);
      expect(top(), closeTo(held, 1));
      await finger.moveBy(const Offset(0, 64));
      await w.pump();
      expect(top(), closeTo(held + 64, 1));
      await finger.up();
      await w.pumpAndSettle();
      final settled = top();
      await show(first: 1800, tool: 260, tail: 2700);
      await w.pumpAndSettle();
      expect(top(), closeTo(settled, 1));
      expect(scroll.position.extentAfter, greaterThan(1));
      expect(thread.anchor?.turnId, thread.turns.last.id);
      for (var i = 0; i < 24 && scroll.position.extentBefore > 1; i++) {
        final left = scroll.position.extentBefore;
        await w.drag(list, const Offset(0, 240));
        await w.pumpAndSettle();
        expect(scroll.position.extentBefore, lessThan(left));
      }
      expect(w.getTopLeft(find.text('第一轮')).dy, closeTo(0, 1));
    });
  }
  for (final streaming in [true, false]) {
    testWidgets('两轮长文在第二轮${streaming ? "生成中" : "结束后"}上翻时保留手势和惯性', (w) async {
      final thread = Thread('demo')
        ..turns.addAll([Turn('第一轮', 'demo'), Turn('第二轮', 'demo')]);
      final key = GlobalKey<FollowChatState>();
      final roots = List.generate(2, (turn) {
        final source = List.generate(
          120,
          (i) => '第$turn轮第$i段 ${'路过河堤边的**梧桐树**，走到另一个街角。' * 3}',
        ).join('\n\n');
        return Node.tree(parseMessage((source, !streaming || turn == 0)));
      });
      await w.pumpWidget(
        TestPage(
          home: Scaffold(
            body: FollowChat.turns(
              key: key,
              thread: thread,
              onPosition: (anchor) => thread.anchor = anchor,
              itemBuilder: (_, i) => Column(
                key: ValueKey(i),
                children: [
                  Text(thread.turns[i].question),
                  MarkdownView(root: roots[i], streaming: i == 1 && streaming),
                ],
              ),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
      final scroll = key.currentState!.scroll;
      final list = find.byType(CustomScrollView);
      expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
      expect(find.text('第一轮', skipOffstage: false), findsNothing);
      final finger = await w.startGesture(w.getCenter(list));
      await finger.moveBy(const Offset(0, 36));
      await w.pump();
      for (var i = 0; i < 110; i++) {
        if (find.text('第一轮').evaluate().isNotEmpty) break;
        final before = scroll.position.extentAfter;
        await finger.moveBy(const Offset(0, 160));
        await w.pump(const Duration(milliseconds: 16));
        await w.pump(const Duration(milliseconds: 16));
        expect(
          scroll.position.extentAfter,
          closeTo(before + 160, 1),
          reason: '第$i次上翻',
        );
      }
      await finger.up();
      await w.pumpAndSettle();
      expect(find.text('第一轮', skipOffstage: false), findsOneWidget);
      await w.fling(list, const Offset(0, 240), 4200);
      await w.pump(const Duration(milliseconds: 16));
      expect(scroll.position.isScrollingNotifier.value, isTrue);
      double boundary() => w.getBottomLeft(find.byKey(const ValueKey(0))).dy;
      final start = boundary();
      for (var i = 0; i < 16; i++) {
        await w.pump(const Duration(milliseconds: 16));
      }
      expect(boundary(), greaterThan(start));
      await w.pumpAndSettle();
      expect(thread.anchor?.turnId, thread.turns.first.id);
      for (var i = 0; i < 8 && scroll.position.extentBefore > 1; i++) {
        await w.fling(list, const Offset(0, 350), 5200);
        await w.pumpAndSettle();
      }
      expect(w.getTopLeft(find.text('第一轮')).dy, closeTo(0, 1));
    });
  }
}
