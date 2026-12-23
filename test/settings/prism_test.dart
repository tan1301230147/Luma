import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:luma_agent/style.dart';
import 'package:luma_agent/main.dart';
import '../widget_test.dart' show Memory;

void main() {
  testWidgets('窄屏大字号进入设置与主题，返回后保持原来的显示比例', (w) async {
    w.view.physicalSize = const Size(320, 640);
    w.view.devicePixelRatio = 1;
    addTearDown(w.view.reset);
    final vault = Memory();
    await vault.save('theme', {'mode': 'light', 'zoom': 130});
    await w.pumpWidget(Luma(vault));
    await w.pumpAndSettle();
    Future<void> open(Finder f) async {
      await w.ensureVisible(f);
      await w.tap(f);
      await w.pumpAndSettle();
      expect(w.takeException(), isNull);
    }

    await open(find.byTooltip('菜单'));
    await open(find.text('设置'));
    await open(find.text('主题外观'));
    await w.scrollUntilVisible(
      find.text('130%'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await w.pumpAndSettle();
    expect(find.text('130%'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text('模型与服务'), findsOneWidget);
    expect(Appearance.of(w.element(find.text('模型与服务'))).look.zoom, 130);
    await open(find.text('供应商'));
    expect(find.byType(prism.PrismScaffold), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text('模型与服务'), findsOneWidget);
    expect(Appearance.of(w.element(find.text('模型与服务'))).look.zoom, 130);
  });

  testWidgets('Prism 中文、深浅色、字号和辅助功能沿用应用设置', (w) async {
    w.view.physicalSize = const Size(360, 800);
    w.view.devicePixelRatio = 1;
    addTearDown(w.view.reset);
    final vault = Memory();
    await vault.save('theme', {
      'mode': 'dark',
      'black': true,
      'tone': 3,
      'zoom': 130,
    });
    await w.pumpWidget(Luma(vault));
    await w.pumpAndSettle();
    final c = w.element(find.byType(LumaGlass).first);
    expect(prism.UiLocalizations.of(c).clearSearch, '清空搜索');
    expect(prism.Theme.of(c).colorScheme.primary, c.accent);
    expect(prism.Theme.of(c).brightness, Brightness.dark);
    expect(c.paper, Colors.black);
    expect(MediaQuery.textScalerOf(c).scale(16), closeTo(20.8, .01));
    expect(
      find.descendant(
        of: find.byType(LumaGlass),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsNothing,
    );
    await Appearance.of(c).change(initialLook);
    await w.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(LumaGlass),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsNWidgets(2),
    );
  });
  testWidgets('点整行与直接点开关都只切换一次，禁用时不触发', (w) async {
    var count = 0;
    var enabled = true;
    late StateSetter refresh;
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) {
              refresh = update;
              return LumaSwitchRow(
                title: const Text('启用'),
                value: count.isOdd,
                onChanged: enabled ? (v) => update(() => count++) : null,
              );
            },
          ),
        ),
      ),
    );
    await w.tap(find.text('启用'));
    await w.pumpAndSettle();
    expect(count, 1);
    await w.tap(find.byType(prism.Switch));
    await w.pumpAndSettle();
    expect(count, 2);
    refresh(() => enabled = false);
    await w.pumpAndSettle();
    await w.tap(find.text('启用'));
    await w.pumpAndSettle();
    expect(count, 2);
  });
  testWidgets('减少动画和高对比度时玻璃控件回退到实体背景', (w) async {
    for (final data in [
      const MediaQueryData(disableAnimations: true),
      const MediaQueryData(highContrast: true),
    ]) {
      await w.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: data,
            child: const prism.LiquidGlassScope(
              enabled: true,
              child: LumaGlass(radius: 20, child: Text('发送')),
            ),
          ),
        ),
      );
      expect(find.byType(prism.LiquidGlass), findsNothing);
      expect(find.text('发送'), findsOneWidget);
    }
  });
}
