import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/skills/skills_page.dart';
import 'package:luma_agent/services/skills/skill_store.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

class _Vault extends Vault {
  Object? saved;
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async => saved;
  @override
  Future<void> save(String name, Object data) async => saved = data;
}

void main() {
  testWidgets(
    'preview, cancel, enable, view reference, disable and confirm deletion',
    (tester) async {
      final vault = _Vault();
      final store = SkillStore(vault);
      await store.load();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(Vault.channel, (call) async {
        expect(call.method, 'selectSkillFolder');
        return {
          'SKILL.md': utf8.encode(
            '---\nname: demo\ndescription: 会议纪要\n---\n整理结论',
          ),
          'references/layout.md': utf8.encode('模板内容'),
          'scripts/demo.py': utf8.encode('print(3973)'),
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(Vault.channel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: design(),
          home: SkillsPage(store: store),
        ),
      );
      Future<void> tap(String text) async {
        final item = find.text(text);
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await tap('导入技能');
      await tap('选择目录');
      expect(find.text('技能预览'), findsOneWidget);
      await tap('Python 脚本（1）');
      await tap('scripts/demo.py');
      expect(find.text('print(3973)'), findsOneWidget);
      await back();
      await back();
      expect(vault.saved, isNull);
      await tap('选择目录');
      await tap('导入后启用');
      await tap('确认导入');
      expect(store.promptFor('@demo'), contains('整理结论'));
      await tap('demo');
      await tap('参考资料（1）');
      await tap('references/layout.md');
      expect(find.text('模板内容'), findsOneWidget);
      await back();
      await tap('启用技能');
      expect(store.promptFor('@demo'), isEmpty);
      await tap('删除技能');
      await tap('取消');
      expect(store.items, hasLength(1));
      await tap('删除技能');
      await tap('删除');
      expect(store.items, isEmpty);
    },
  );

  for (final size in [const Size(375, 710), const Size(800, 375)]) {
    testWidgets('scaled skill pages with reduced motion at $size', (
      tester,
    ) async {
      final store = SkillStore(_Vault());
      await store.load();
      await store.install(
        LumaSkill(
          name: 'very-long-name-very-long-name',
          description: '整理会议纪要和摘要。' * 8,
          body: '步骤',
          source: '本机目录',
        ),
      );
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: design(dark: true),
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              textScaler: const TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: SkillsPage(store: store),
        ),
      );
      await tester.tap(find.text('导入技能'));
      await tester.pumpAndSettle();
      final view = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('GitHub 选项'),
        120,
        scrollable: view,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('GitHub 选项'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('预览网络技能'),
        120,
        scrollable: view,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('预览网络技能'));
      await tester.pumpAndSettle();
      expect(store.items, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }
}
