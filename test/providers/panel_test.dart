import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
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

  testWidgets('推理面板的操作贴近底部安全区', (t) async {
    t.view.padding = const FakeViewPadding(bottom: 24);
    await open(t, (ctx) => panel<ChatOptions>(ctx, const EffortPanel(gateway)));
    final gap = Viewports.mobile.height - t.getBottomLeft(find.text('恢复设置')).dy;
    expect(gap, inInclusiveRange(44, 72));
  }, variant: platforms);

  testWidgets('大字号推理面板内容增长后仍能滚动到应用按钮', (t) async {
    t.useAccessibility(scale: 2);
    ChatOptions? result;
    await open(t, (ctx) async {
      result = await panel<ChatOptions>(ctx, const EffortPanel(gateway));
    });
    await t.ensureVisible(find.text('持续'));
    await t.tap(find.text('持续'));
    await t.pumpAndSettle();
    final apply = find.text('应用 · 持续');
    await t.ensureVisible(apply);
    await t.pumpAndSettle();
    expect(apply.hitTestable(), findsOneWidget);
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(result?.effort, 'persistent');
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
    await t.tap(find.text('收藏'));
    await t.pumpAndSettle();
    expect(
      t.getBottomLeft(find.text('点模型右侧的星标即可收藏')).dy,
      greaterThan(Viewports.mobile.height - 64),
    );
    await t.fling(find.text('切换模型'), const Offset(0, 155), 1300);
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
      matching: find.byType(ListView),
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
