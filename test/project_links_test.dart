import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/project_links.dart';
import 'package:luma_agent/preferences.dart';
import 'package:yaml/yaml.dart';

import 'support/test_page.dart';
import 'support/viewports.dart';

void main() {
  setUpMobileViewport();
  testWidgets('关于 Luma 展示当前发布版本', (w) async {
    final spec = loadYaml(File('pubspec.yaml').readAsStringSync());
    final version = (spec['version'] as String).split('+').first;
    await w.pumpWidget(const TestPage(home: AboutLuma()));
    expect(find.textContaining(version), findsOneWidget);
  });

  for (final size in Viewports.all) {
    testWidgets('关于页仅在介绍末尾提供开源许可入口 $size', (w) async {
      w.useViewport(size);
      await w.pumpWidget(const TestPage(home: AboutLuma()));
      expect(find.textContaining('作者 ·'), findsNothing);
      expect(find.text('在 GitHub 上点个 Star'), findsNothing);
      final license = find.text('开源许可');
      await w.ensureVisible(license);
      await w.pumpAndSettle();
      expect(
        w.getTopLeft(license).dy,
        greaterThan(w.getBottomLeft(find.textContaining('参考价来自')).dy),
      );
      await w.tap(license);
      await w.pumpAndSettle();
      expect(find.textContaining('Luma 自有代码采用 MIT'), findsOneWidget);
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(license.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('Project links are fixed and failed launches offer a copy', (
    w,
  ) async {
    const repo = 'https://github.com/tan1301230147/Luma';
    expect(ProjectLink.values.map((value) => value.url), [
      repo,
      '$repo/issues',
      '$repo/releases/latest',
    ]);
    final messenger = w.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await w.pumpWidget(const TestPage(home: AboutLuma()));
    for (final link in ProjectLink.values) {
      expect(find.text(link.label), findsOneWidget);
    }
    final operation = openProject(
      w.element(find.byType(AboutLuma)),
      ProjectLink.issues,
      launch: (_) async => false,
    );
    await w.pumpAndSettle();
    expect(find.text('$repo/issues'), findsOneWidget);
    expect(copied, isNull);
    await w.tap(find.text('复制链接'));
    await w.pumpAndSettle();
    await operation;
    expect(copied, '$repo/issues');
  });
}
