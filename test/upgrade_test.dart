import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/reply.dart';

import 'widget_test.dart' show Memory;

void main() {
  test('Migration, model scopes and credentials', () {
    final old = Book.read({
      'url': 'https://old.invalid/v1',
      'model': 'x',
      'key': 'private',
      'prompt': '',
      'tools': true,
      'responses': false,
    });
    expect(old.active.ids, ['x']);
    final a = Book.read(null).active;
    expect(a.model, 'gpt-6.3-astra');
    expect(a.provider, 'OpenAI');
    final b = old.put(1, a.tune('high').choose('gpt-6.2-sol').tune('low'));
    final c = Book.read(jsonDecode(jsonEncode(b)));
    expect(c.active.effort, 'low');
    expect(c.active.choose(defaultModel).effort, 'high');
    expect(c.items.first.key, 'private');
    expect(c.remove(1).active.model, 'x');
  });
  test('Source fields, cache pricing, unknowns, TSV', () {
    const g = Gateway(
      key: 'SECRET',
      rates: {
        defaultModel: [10, 20, 2, 15],
      },
    );
    final m = Meter(g, false)..status = 200;
    m.raw({
      'input_tokens': 4,
      'output_tokens': 4,
      'input_tokens_details': {'cached_tokens': 2, 'cache_write_tokens': 1},
    });
    final row = m.finish('成功');
    expect(row.cost, closeTo(.000109, 1e-10));
    expect(row.data['fresh'], 1);
    expect(row.data['write'], 1);
    final b = Meter(g, true)
      ..raw({'input_tokens': 8, 'output_tokens': 2})
      ..usage({
        'inputTokenDetails': {'cacheReadTokens': 0},
      });
    final missing = b.finish('成功');
    expect(missing.cache, isNull);
    expect(missing.cost, closeTo(.00012, 1e-10));
    expect(missing.costNote, contains('未命中'));
    final failed = Meter(g, false)..status = 401;
    final records = [row, missing, failed.finish('失败')];
    final totals = Totals(records);
    expect(totals.ratio, '50.0%');
    expect(totals.tokens, 18);
    expect(totals.count, 3);
    final csv = usageTable(records);
    expect(csv, contains('401'));
    expect(csv, contains('缓存写入'));
    expect(csv, isNot(contains('SECRET')));
  });
  final hostLib = Platform.isWindows
      ? 'luma_core.dll'
      : Platform.isMacOS
      ? 'libluma_core.dylib'
      : 'libluma_core.so';
  test('Rust Markdown emits table, lists and highlighted code', () {
    final events = parseMessage((
      '## Hi\n\n- [x] **test**\n\n|a|\n|---|\n|b|\n\n```rust\nfn main(){}\n```',
      true,
    ));
    expect(events.toString(), contains('table'));
    expect(events.toString(), contains('strong'));
    expect(events.last[3].length, greaterThan(1));
  }, skip: !File('core/target/debug/$hostLib').existsSync());
  testWidgets(
    'Appearance follows OS, explicit preference persists, drawer and selector',
    (w) async {
      final v = Memory();
      w.view.physicalSize = const Size(390, 844);
      w.view.devicePixelRatio = 1;
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
      w.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(w.platformDispatcher.clearPlatformBrightnessTestValue);
      await w.pumpWidget(Luma(v));
      await w.pumpAndSettle();
      Brightness brightness() =>
          Theme.of(w.element(find.byType(Scaffold).first)).brightness;
      expect(brightness(), Brightness.dark);
      expect(find.text(defaultModel), findsNothing);
      expect(find.text('Agent'), findsNothing);
      expect(find.text('历史记录仅保存在本机'), findsNothing);
      Future<void> tap(Finder f) async {
        await w.tap(f);
        await w.pumpAndSettle();
      }

      await tap(find.byTooltip('菜单'));
      await tap(find.text('设置'));
      await tap(find.text('主题外观'));
      await tap(find.text('浅色'));
      expect(brightness(), Brightness.light);
      expect(v.values['theme']['mode'], 'light');
      await tap(find.text('深色'));
      expect(brightness(), Brightness.dark);
      await tap(find.text('跟随系统'));
      w.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await w.pumpAndSettle();
      expect(brightness(), Brightness.light);
      await w.pageBack();
      await w.pumpAndSettle();
      await tap(find.byTooltip('返回'));
      await w.pumpAndSettle();
      await tap(find.byTooltip('切换模型 · OpenAI · gpt-6.3-astra'));
      await tap(find.text('gpt-6.2-sol'));
      expect(Book.read(v.values['gateway']).active.model, 'gpt-6.2-sol');
    },
  );
}
