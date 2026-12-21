import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/style.dart';

void main() {
  testWidgets(
    'A narrow Python approval can scroll to its recipient before declining',
    (tester) async {
      tester.view.physicalSize = const Size(320, 620);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final detail = '参数\n${'资料' * 1800}\n结果会发送给 example.invalid';
      bool? approved;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 620),
              textScaler: TextScaler.linear(1.6),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  approved = await confirm(
                    ctx,
                    '运行本地 Python 脚本？',
                    detail,
                    '允许这一次',
                  );
                },
                child: const Text('脚本'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('脚本'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final content = find.text(detail);
      final scroll = Scrollable.of(tester.element(content)).position;
      expect(scroll.maxScrollExtent, greaterThan(0));
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(content).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('取消')).dy),
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(approved, isFalse);
    },
  );
}
