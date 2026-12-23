import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';

abstract final class Viewports {
  static const mobile = Size(402, 874);
  static const desktop = Size(1280, 800);
  static const all = [mobile, desktop];
}

/// Override Flutter's implicit 800 x 600 surface for widget suites only.
void setUpMobileViewport() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    view.devicePixelRatio = 1;
    view.physicalSize = Viewports.mobile;
    addTearDown(view.reset);
  });
}

extension TestViewport on WidgetTester {
  void useViewport(Size size) {
    if (!Viewports.all.contains(size)) throw ArgumentError.value(size, 'size');
    view.physicalSize = size;
  }

  // Inject system settings above the app. Routes and overlays must see them too.
  void useAccessibility({
    required double scale,
    bool disableAnimations = false,
  }) {
    platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(platformDispatcher.clearTextScaleFactorTestValue);
    if (disableAnimations) {
      platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
  }
}
