import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/luma_icons.dart';
import 'package:luma_agent/features/providers/chooser.dart';
import 'package:luma_agent/features/settings/effort_panel.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

const gateway = Gateway(models: [defaultModel, 'second']);

Future<void> open(WidgetTester t, void Function(BuildContext) show) async {
  await t.pumpWidget(
    TestPage(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => show(context),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('打开'));
  await t.pumpAndSettle();
}

void main() {
  setUpMobileViewport();
  final platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.windows,
  });

  testWidgets('推理面板的滑条贴近底部安全区', (t) async {
    t.view.padding = const FakeViewPadding(bottom: 24);
    await open(t, (ctx) => panel<void>(ctx, const EffortPanel(gateway)));
    final gap =
        Viewports.mobile.height - t.getBottomLeft(find.byType(LumaSlider)).dy;
    expect(gap, inInclusiveRange(44, 72));
    expect(find.text('恢复设置'), findsNothing);
  }, variant: platforms);

  testWidgets('拖动滑条即时生效，只展示当前档位', (t) async {
    ChatOptions? result;
    await open(
      t,
      (ctx) =>
          panel<void>(ctx, EffortPanel(gateway, onChanged: (v) => result = v)),
    );
    final slider = find.byType(LumaSlider);
    expect(find.text('默认'), findsNothing);
    expect(find.text('中'), findsOneWidget);
    final heading = t.getRect(find.text('推理强度'));
    final current = t.getRect(find.text('中'));
    expect(
      t.getCenter(find.byIcon(LumaIcons.effortOrbit)).dy,
      closeTo((heading.top + current.bottom) / 2, 1),
    );
    expect(heading.left, closeTo(current.left, 1));
    expect(find.text('持续'), findsNothing);
    final rect = t.getRect(slider);
    await t.dragFrom(rect.center, Offset(rect.width / 2, 0));
    await t.pumpAndSettle();
    expect(result?.effort, 'persistent');
    expect(find.text('持续'), findsOneWidget);
    await t.tapAt(rect.centerLeft + Offset(18 + (rect.width - 36) / 5, 0));
    await t.pumpAndSettle();
    expect(result?.effort, gateway.effort);
  }, variant: platforms);

  testWidgets('七档使用同一滑条，不并排显示选项', (t) async {
    const g = Gateway(model: 'gpt-5');
    expect(g.choices(g.model), hasLength(7));
    final changes = <String>[];
    await open(
      t,
      (ctx) => panel<void>(
        ctx,
        EffortPanel(g, onChanged: (value) => changes.add(value.effort)),
      ),
    );
    final rect = t.getRect(find.byType(LumaSlider));
    for (var i = 0; i < 7; i++) {
      await t.tapAt(
        rect.centerLeft + Offset(18 + (rect.width - 36) * i / 6, 0),
      );
      await t.pumpAndSettle();
      expect(find.text(efforts[g.choices(g.model)[i]]!), findsOneWidget);
    }
    expect(changes, g.choices(g.model));
    expect(find.text('默认'), findsNothing);
  });
  testWidgets('大字号推理面板可直接选择持续模式，费用说明可见', (t) async {
    t.useAccessibility(scale: 2);
    ChatOptions? result;
    await open(
      t,
      (ctx) =>
          panel<void>(ctx, EffortPanel(gateway, onChanged: (v) => result = v)),
    );
    await t.ensureVisible(find.byType(LumaSlider));
    await t.tapAt(
      t.getRect(find.byType(LumaSlider)).centerRight - const Offset(10, 0),
    );
    await t.pumpAndSettle();
    expect(result?.effort, 'persistent');
    final warning = find.textContaining('可能产生较高费用');
    await t.ensureVisible(warning);
    await t.pumpAndSettle();
    expect(warning.hitTestable(), findsOneWidget);
    expect(find.textContaining('应用 ·'), findsNothing);
  });

  testWidgets('切换模型和空收藏按内容收起', (t) async {
    await open(
      t,
      (ctx) => snapPanel<(int, String)>(
        ctx,
        (c) => Chooser(Book([gateway]), scrollController: c),
      ),
    );
    expect(
      t.getBottomLeft(find.text('second')).dy,
      greaterThan(Viewports.mobile.height - 64),
    );
    expect(find.text('收藏'), findsNothing);
    expect(find.byType(EditableText), findsOneWidget);
    await t.fling(find.text('second'), const Offset(0, 155), 1300);
    await t.pumpAndSettle();
    expect(find.byType(Chooser), findsNothing);
  }, variant: platforms);

  testWidgets('共用单选面板不占满屏幕并返回选中值', (t) async {
    String? result;
    await open(t, (ctx) async {
      result = await pickOne(ctx, '行距', ['标准', '宽松'], '标准');
    });
    expect(
      t.getBottomLeft(find.text('宽松')).dy,
      greaterThan(Viewports.mobile.height - 64),
    );
    await t.tap(find.text('宽松'));
    await t.pumpAndSettle();
    expect(result, '宽松');
  });

  testWidgets('长模型列表可向上展开、滚动和选择末项', (t) async {
    final book = Book([Gateway(models: List.generate(30, (i) => 'item-$i'))]);
    (int, String)? result;
    await open(t, (ctx) async {
      result = await snapPanel<(int, String)>(
        ctx,
        (c) => Chooser(book, scrollController: c),
      );
    });
    final list = find.descendant(
      of: find.byType(Chooser),
      matching: find.byType(CustomScrollView),
    );
    final height = t.getSize(list).height;
    await t.drag(list, const Offset(0, -270));
    await t.pumpAndSettle();
    expect(t.getSize(list).height, greaterThan(height + 180));
    await t.drag(list, const Offset(0, -1500));
    await t.pumpAndSettle();
    await t.tap(find.text('item-29'));
    await t.pumpAndSettle();
    expect(result, (0, 'model:item-29'));
  });

  testWidgets('助手搜索只避让一次键盘，清空结果后可以关闭', (t) async {
    t.useAccessibility(scale: 1.3);
    await open(
      t,
      (ctx) => snapPanel<(int, String)>(
        ctx,
        (c) => Chooser(
          Book([gateway]),
          scrollController: c,
          assistantDefault: ('', ''),
        ),
      ),
    );
    await t.enterText(find.byType(EditableText), 'unknown');
    t.view.viewInsets = const FakeViewPadding(bottom: 310);
    await t.pumpAndSettle();
    final bottom = t.getBottomLeft(find.text('未找到匹配的模型')).dy;
    final keyboardTop = Viewports.mobile.height - t.view.viewInsets.bottom;
    expect(bottom, inInclusiveRange(keyboardTop - 64, keyboardTop));
    await t.tapAt(const Offset(100, 100));
    await t.pumpAndSettle();
    expect(find.byType(Chooser), findsNothing);
  });

  testWidgets('宽窗保留模型侧栏和选择返回值', (t) async {
    t.useViewport(Viewports.desktop);
    (int, String)? result;
    await open(t, (ctx) async {
      result = await snapPanel<(int, String)>(
        ctx,
        (c) => Chooser(Book([gateway]), scrollController: c),
      );
    });
    expect(
      t.getCenter(find.text('second')).dx,
      greaterThan(Viewports.desktop.width / 2),
    );
    await t.tap(find.text('second'));
    await t.pumpAndSettle();
    expect(result, (0, 'model:second'));
  });
}
