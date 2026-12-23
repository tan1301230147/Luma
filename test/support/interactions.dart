import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

extension PageInteractions on WidgetTester {
  Future<void> tapVisible(Finder target) async {
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(element(target), alignment: .5);
      await pumpAndSettle();
    }
    expect(target.hitTestable(), findsOneWidget);
    await tap(target.hitTestable());
    await pumpAndSettle();
    expect(takeException(), isNull);
  }
}
