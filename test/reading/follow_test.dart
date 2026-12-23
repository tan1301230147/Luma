import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:luma_agent/domain/conversation/conversation.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  testWidgets('跨轮上翻前已解析相邻长文，进入视口后复用解析树', (w) async {
    final thread = Thread('demo')
      ..turns.addAll(List.generate(3, (i) => Turn('问题$i', 'demo')));
    thread.anchor = ReadingAnchor(turnId: thread.turns[1].id, offset: 400);
    final key = GlobalKey<FollowChatState>();
    final source = List.generate(
      32,
      (i) =>
          '## 第$i节\n\n${'含有**重点**和行内代码 `value` 的长段落。' * 5}\n\n'
          '|列名|数值|\n|---|---|\n|示例|$i|\n\n',
    ).join();
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FollowChat.turns(
            key: key,
            thread: thread,
            onPosition: (anchor) => thread.anchor = anchor,
            itemBuilder: (_, i) => i == 0
                ? Reply(source)
                : const SizedBox(height: 1400, child: Text('本轮')),
          ),
        ),
      ),
    );
    final parsed = find.byWidgetPredicate(
      (widget) =>
          widget is MarkdownView &&
          widget.fallback == source &&
          widget.root != null,
      skipOffstage: false,
    );
    for (var i = 0; i < 80 && parsed.evaluate().isEmpty; i++) {
      await w.pump(const Duration(milliseconds: 16));
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await w.pumpAndSettle();
    final previous = w.element(parsed);
    final root = w.widget<MarkdownView>(parsed).root!;
    expect(root.children.length, greaterThanOrEqualTo(32));
    expect(w.getBottomLeft(parsed).dy, closeTo(-400, 1));
    final scroll = key.currentState!.scroll;
    scroll.jumpTo(scroll.offset - 600);
    await w.pumpAndSettle();
    // Lazy table layout can change the reply height as it enters the viewport.
    expect(
      w.getBottomLeft(parsed).dy,
      inExclusiveRange(0, scroll.position.viewportDimension),
    );
    expect(w.element(parsed), same(previous));
    expect(w.widget<MarkdownView>(parsed).root, same(root));
  });

  testWidgets('前一轮排版缩短触发回弹时保留目标轮次，主动拖动后让出定位', (w) async {
    final thread = Thread('demo')
      ..turns.addAll(List.generate(3, (i) => Turn('问题$i', 'demo')));
    final id = thread.turns[1].id;
    thread.anchor = ReadingAnchor(turnId: id, offset: 400);
    Widget frame(double height) => MaterialApp(
      home: Scaffold(
        body: FollowChat.turns(
          thread: thread,
          onPosition: (value) => thread.anchor = value,
          itemBuilder: (_, i) =>
              SizedBox(height: i == 0 ? height : 1400, child: Text('问题$i')),
        ),
      ),
    );

    await w.pumpWidget(frame(6400));
    // The parser finishes after the first measured jump, before settling.
    await w.pump();
    await w.pumpWidget(frame(2400));
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('问题1')).dy, closeTo(-400, 1));
    expect(thread.anchor?.turnId, id);
    await w.drag(find.byType(CustomScrollView), const Offset(0, 140));
    await w.pumpAndSettle();
    final top = w.getTopLeft(find.text('问题1')).dy;
    expect(top, greaterThan(-400));
    await w.pumpWidget(frame(2400));
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('问题1')).dy, closeTo(top, 1));
    expect(thread.anchor?.offset, closeTo(-top, 1));
  });

  testWidgets('跨轮上翻时提前一屏准备相邻回答，远处轮次仍按需创建', (w) async {
    final thread = Thread('demo')
      ..turns.addAll(List.generate(5, (i) => Turn('问题$i', 'demo')));
    thread.anchor = ReadingAnchor(turnId: thread.turns[2].id, offset: 400);
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FollowChat.turns(
            thread: thread,
            onPosition: (anchor) => thread.anchor = anchor,
            itemBuilder: (_, i) => SizedBox(height: 1400, child: Text('问题$i')),
          ),
        ),
      ),
    );
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('问题2')).dy, -400);
    expect(find.text('问题1', skipOffstage: false), findsOneWidget);
    expect(find.text('问题3', skipOffstage: false), findsOneWidget);
    expect(find.text('问题0', skipOffstage: false), findsNothing);
    expect(find.text('问题4', skipOffstage: false), findsNothing);
  });

  testWidgets('快速上翻后排版定位到底不应重新追底', (w) async {
    final key = GlobalKey<FollowChatState>();
    Future<void> frame(double height) async {
      await w.pumpWidget(
        MaterialApp(
          home: FollowChat(
            (c) => ListView(
              controller: c,
              children: [SizedBox(height: height)],
            ),
            key: key,
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    await frame(18000);
    await w.fling(find.byType(ListView), const Offset(0, 420), 9000);
    await w.pumpAndSettle();
    final c = key.currentState!.scroll;
    expect(c.position.extentAfter, greaterThan(1000));
    c.jumpTo(c.position.maxScrollExtent);
    await w.pumpAndSettle();
    final paused = c.offset;
    await frame(22000);
    expect(c.offset, paused);
  });

  testWidgets('分栏重排后仍能读到原段落，继续上翻后关闭也停在新位置', (w) async {
    final thread = Thread('demo')..turns.add(Turn('计划', 'demo'));
    final state = GlobalKey<FollowChatState>();
    const block = ValueKey('html');
    const paragraph = ValueKey('paragraph');
    final content = '沿着河堤向东走，在桥边的树荫下停留。' * 180;
    Future<void> frame(double width) async {
      await w.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: FollowChat.turns(
                key: state,
                thread: thread,
                onPosition: (anchor) => thread.anchor = anchor,
                itemBuilder: (_, _) => Column(
                  children: [
                    Text(content, key: paragraph),
                    const Text('预览 HTML', key: block),
                    Text(content),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    await frame(800);
    final scroll = state.currentState!.scroll;
    double blockTop() => w.getTopLeft(find.byKey(block)).dy;
    scroll.jumpTo(scroll.offset + blockTop() - 170);
    await w.pumpAndSettle();
    expect(blockTop(), closeTo(170, 1));
    await frame(520);
    expect(blockTop(), inInclusiveRange(80, 260));
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    scroll.jumpTo(scroll.offset - 600);
    await w.pumpAndSettle();
    final text = w.renderObject<RenderParagraph>(find.byKey(paragraph));
    final point = text.getPositionForOffset(
      text.globalToLocal(const Offset(2, 40)),
    );
    await frame(800);
    final y = text.localToGlobal(text.getOffsetForCaret(point, Rect.zero)).dy;
    expect(y, closeTo(40, 35));
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    await w.tap(find.byTooltip('回到最新消息'));
    await w.pumpAndSettle();
    expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
  });

  for (final (label, count, tailHeight, start) in [
    ('单轮长回答', 1, 7200.0, null),
    ('多轮长回答', 40, 7200.0, null),
    ('从较早的轮次返回短回答', 40, 150.0, 15),
  ]) {
    for (final phase in ['拖动', '惯性', '停稳']) {
      testWidgets('$label 上翻$phase时回到最新消息，首帧到停稳不反跳', (w) async {
        if (start != null) {
          w.useViewport(Viewports.desktop);
        }
        final thread = Thread('demo')
          ..turns.addAll(List.generate(count, (i) => Turn('问题$i', 'demo')));
        if (start != null) {
          thread.anchor = ReadingAnchor(turnId: thread.turns[start].id);
        }
        final state = GlobalKey<FollowChatState>();
        final list = find.byType(CustomScrollView);
        final button = find.byTooltip('回到最新消息');
        await w.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FollowChat.turns(
                key: state,
                thread: thread,
                onPosition: (anchor) => thread.anchor = anchor,
                itemBuilder: (_, i) => SizedBox(
                  key: ValueKey(i),
                  height: i == count - 1 ? tailHeight : 150 + (i % 4) * 180,
                ),
              ),
            ),
          ),
        );
        await w.pumpAndSettle();
        final scroll = state.currentState!.scroll;
        if (start == null) {
          expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
        } else {
          expect(find.byKey(ValueKey(count - 1)), findsNothing);
        }
        await w.drag(list, const Offset(0, 110));
        await w.pumpAndSettle();
        expect(thread.anchor, isNotNull);

        TestGesture? finger;
        if (phase == '拖动') {
          finger = await w.startGesture(w.getCenter(list));
          await finger.moveBy(const Offset(0, 35));
          await finger.moveBy(const Offset(0, 100));
          await w.pump();
        } else if (phase == '惯性') {
          await w.fling(list, const Offset(0, 160), 1800);
          await w.pump(const Duration(milliseconds: 16));
        }
        expect(scroll.position.isScrollingNotifier.value, phase != '停稳');
        expect(scroll.position.extentAfter, greaterThan(1));
        await w.tap(button);

        // Read painted geometry too. A post-frame jump can update pixels
        // while the frame still shows the first turn at offset zero.
        final frames = <String>[];
        final viewport = w.getRect(list);
        var atEnd = true;
        do {
          await w.pump(const Duration(milliseconds: 16));
          final visible = <int, double>{};
          for (var i = 0; i < count; i++) {
            final turn = find.byKey(ValueKey(i));
            if (turn.evaluate().isEmpty) continue;
            final rect = w.getRect(turn);
            if (viewport.overlaps(rect)) visible[i] = rect.top - viewport.top;
          }
          final after = scroll.position.extentAfter;
          frames.add('$visible, after=$after');
          atEnd &=
              after <= 1 && visible[count - 1] == viewport.height - tailHeight;
          if (frames.length == 1 && finger != null) {
            await finger.moveBy(const Offset(0, 60));
            await finger.up();
          }
        } while (w.binding.hasScheduledFrame && frames.length < 60);
        expect(w.binding.hasScheduledFrame, isFalse);
        expect(atEnd, isTrue, reason: frames.join('\n'));
        expect(button, findsNothing);
        expect(thread.anchor, isNull);
      });
    }
  }
  testWidgets('连点回底后跟随分片、键盘收起和排版，再上翻暂停，手动到底恢复', (w) async {
    final thread = Thread('demo')..turns.add(Turn('问题', 'demo'));
    final state = GlobalKey<FollowChatState>();
    final list = find.byType(CustomScrollView);
    final button = find.byTooltip('回到最新消息');
    w.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(w.view.resetViewInsets);
    Future<void> frame(double height) async {
      await w.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: FollowChat.turns(
              key: state,
              thread: thread,
              onPosition: (anchor) => thread.anchor = anchor,
              itemBuilder: (_, _) => SizedBox(height: height),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
    }

    await frame(2200);
    final scroll = state.currentState!.scroll;
    void expectEnd() {
      expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
      expect(button, findsNothing);
      expect(thread.anchor, isNull);
    }

    await w.fling(list, const Offset(0, 140), 1800);
    await w.pump(const Duration(milliseconds: 16));
    expect(scroll.position.isScrollingNotifier.value, isTrue);
    await w.tap(button);
    await w.tap(button);
    await frame(2450);
    expectEnd();
    final keyboardHeight = scroll.position.viewportDimension;
    w.view.resetViewInsets();
    await frame(2450);
    expect(scroll.position.viewportDimension, greaterThan(keyboardHeight));
    expectEnd();
    await frame(2600);
    expectEnd();

    final finger = await w.startGesture(w.getCenter(list));
    await finger.moveBy(const Offset(0, 40));
    await finger.moveBy(const Offset(0, 54));
    await w.pump();
    final held = scroll.offset;
    await frame(2720);
    expect(scroll.offset, held);
    await finger.up();
    await frame(2950);
    expect(scroll.offset, held);
    expect(thread.anchor?.offset, closeTo(held, .5));
    expect(button, findsOneWidget);
    await w.drag(list, const Offset(0, -510));
    await w.pumpAndSettle();
    await frame(3200);
    expectEnd();
  });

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
    expect(
      top(119) + 800 + extra,
      state.currentState!.scroll.position.viewportDimension,
    );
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
