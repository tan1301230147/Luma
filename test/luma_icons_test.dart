import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/luma_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'support/test_page.dart';

void main() {
  test('通用图标只能在 LumaIcons 中选择，业务页面不直接引用图标库', () {
    final bypass = RegExp(
      r'\b(?:Icons|CupertinoIcons|ActionGlyph|LucideIcons)\s*\.|'
      r'\bIconData\s*\(|package:flutter_lucide/',
    );
    final violations = <String>[];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('.dart') ||
          file.uri.path == 'lib/luma_icons.dart') {
        continue;
      }
      for (final (i, line) in file.readAsLinesSync().indexed) {
        if (bypass.hasMatch(line)) violations.add('${file.path}:${i + 1}');
      }
    }
    expect(
      violations,
      isEmpty,
      reason: '请在 lib/luma_icons.dart 定义 Lucide 图标并复用 LumaIcons。',
    );
  });

  testWidgets('导航按钮使用项目图标，应用资源包含 Lucide 字体和许可', (w) async {
    await w.pumpWidget(
      const TestPage(
        home: Scaffold(
          body: Column(
            children: [
              BackButton(),
              CloseButton(),
              DrawerButton(),
              EndDrawerButton(),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(LumaIcons.back), findsOneWidget);
    expect(find.byIcon(LumaIcons.close), findsOneWidget);
    expect(find.byIcon(LumaIcons.menu), findsNWidgets(2));
    final heart = await rootBundle.load(LumaIcons.favorited.assetName);
    expect(heart.lengthInBytes, greaterThan(0));
    expect(LumaIcons.copy.fontPackage, 'flutter_lucide');
    expect(LumaIcons.copy.fontFamily, LumaIcons.fullscreen.fontFamily);
    final fonts =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    final lucide = fonts.singleWhere(
      (f) => f['family'] == 'packages/flutter_lucide/lucide',
    );
    final asset = lucide['fonts'].single['asset'] as String;
    expect((await rootBundle.load(asset)).lengthInBytes, greaterThan(0));
    expect(
      await rootBundle.loadString('notices/lucide.txt'),
      contains('ISC License'),
    );
  });
}
