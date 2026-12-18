import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/domain/conversation/conversation.dart';

void main() {
  testWidgets(
    'switching threads drops stale callbacks and restores the matching turn',
    (w) async {
      final first = Thread('first')
        ..turns.addAll(List.generate(12, (i) => Turn('题$i', 'a')));
      final second = Thread('second')
        ..turns.addAll(List.generate(20, (i) => Turn('问$i', 'b')));
      second.anchor = ReadingAnchor(turnId: second.turns[9].id, offset: 75);
      final key = GlobalKey<FollowChatState>();
      Future<void> show(Thread t) async {
        await w.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FollowChat.turns(
                key: key,
                thread: t,
                onPosition: (v) => t.anchor = v,
                itemBuilder: (_, i) =>
                    SizedBox(height: 360, child: Text(t.turns[i].question)),
              ),
            ),
          ),
        );
        await w.pumpAndSettle();
      }

      await show(first);
      expect(key.currentState!.scroll.position.extentAfter, 0);
      key.currentState!.scroll.jumpTo(key.currentState!.scroll.offset - 300);
      await show(second);
      expect(w.getTopLeft(find.text('问9')).dy, -75);
      expect(second.anchor?.turnId, second.turns[9].id);
      await show(first);
      expect(key.currentState!.scroll.position.extentAfter, 0);
      await show(second);
      expect(w.getTopLeft(find.text('问9')).dy, -75);
      second.turns.removeRange(2, second.turns.length);
      await show(second);
      expect(key.currentState!.scroll.position.extentAfter, 0);
    },
  );
  testWidgets('a shorter layout at the tail is not a manual resume', (w) async {
    late ScrollController scroll;
    Future<void> frame(double height) async {
      await w.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FollowChat((s) {
              scroll = s;
              return ListView(
                controller: s,
                children: [SizedBox(height: height)],
              );
            }),
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    await frame(1300);
    await w.drag(find.byType(ListView), const Offset(0, 120));
    await w.pumpAndSettle();
    expect(scroll.position.extentAfter, greaterThan(1));
    await frame(scroll.offset + scroll.position.viewportDimension);
    final held = scroll.offset;
    await frame(1900);
    expect(scroll.offset, held);
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
  });
  testWidgets('restore a lazy turn, save movement, jump across turns, resume', (
    w,
  ) async {
    final thread = Thread('test')
      ..turns.addAll(List.generate(120, (i) => Turn('问题$i', 'demo')));
    thread.anchor = ReadingAnchor(turnId: thread.turns[23].id, offset: 128);
    final state = GlobalKey<FollowChatState>();
    double extra = 0;
    Future<void> frame() async {
      await w.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FollowChat.turns(
              key: state,
              thread: thread,
              onPosition: (anchor) => thread.anchor = anchor,
              itemBuilder: (_, i) => SizedBox(
                height: 800 + (i == 119 ? extra : 0),
                child: Text('问题$i'),
              ),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    double top(int i) => w.getTopLeft(find.text('问题$i')).dy;
    await frame();
    expect(top(23), -128);
    await w.drag(find.byType(CustomScrollView), const Offset(0, -90));
    await w.pumpAndSettle();
    expect(thread.anchor?.turnId, thread.turns[23].id);
    expect(thread.anchor?.offset, greaterThan(180));
    expect(thread.anchor?.offset, closeTo(-top(23), .5));
    state.currentState!.jumpToTurn(thread.turns[110].id);
    await w.pumpAndSettle();
    expect(top(110), 0);
    state.currentState!.jumpToTurn(thread.turns[118].id, offset: 288);
    await w.pumpAndSettle();
    expect(top(118), -288);
    extra = 500;
    await frame();
    expect(top(118), -288);
    await w.tap(find.byTooltip('回到最新消息'));
    await w.pumpAndSettle();
    expect(top(119), -700);
    expect(thread.anchor, isNull);
    state.currentState!.jumpToTurn(thread.turns[117].id);
    await w.pumpAndSettle();
    expect(top(117), 0);
    final scroll = state.currentState!.scroll;
    scroll.jumpTo(scroll.offset - 1650);
    await w.pumpAndSettle();
    expect(thread.anchor?.turnId, thread.turns[114].id);
    expect(thread.anchor?.offset, 750);
    expect(top(114), -750);
  });
}
