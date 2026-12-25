import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/settings.dart';
import 'package:luma_agent/details.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/stats.dart';
import 'package:luma_agent/pricing.dart';
import 'package:luma_agent/period.dart';
import 'package:luma_agent/preferences.dart';
import 'package:luma_agent/theme_page.dart';

import 'support/viewports.dart';
import 'support/test_page.dart';
import 'support/fixtures.dart' show Memory;

class Source extends Prices {
  final calls = <String>[];
  bool fail = false;
  @override
  Future<Catalog> fetch(String url) async {
    calls.add(url);
    if (fail || url == mirror) throw const FormatException();
    return {
      ...values,
      'test': [1, 2, 3, 4],
    };
  }
}

void main() {
  setUpMobileViewport();
  final table = Prices.decode(
    jsonDecode(File('assets/prices.json').readAsStringSync()),
  );
  test('Bundled CC Switch prices and exact sample', () {
    Prices.instance.values = table;
    expect(table.length, 253);
    expect(Prices.instance.find('openai/gpt-6.3-astra'), [8, 40, .4, 10]);
    expect(table['gpt-6.2-sol'], [2, 10, .1, 2.5]);
    final m = Meter(const Gateway(), false)
      ..raw({
        'input_tokens': 218865,
        'output_tokens': 3914,
        'input_tokens_details': {
          'cached_tokens': 199167,
          'cache_write_tokens': 0,
        },
      });
    final row = m.finish('成功');
    expect(row.data['fresh'], 19698);
    expect(usd(row.cost), '\$0.3938108');
    final b = row.breakdown;
    expect([b.input, b.cache, b.output, b.total].map(usd).toList(), [
      '\$0.157584',
      '\$0.0796668',
      '\$0.15656',
      '\$0.3938108',
    ]);
    expect(
      Prices.normalize('https://example.org/github'),
      'https://example.org/github/',
    );
    expect(Prices.normalize('http://test'), isNull);
    expect(() => Prices.parse('let pricing_data = [];'), throwsFormatException);
    final mock =
        'let pricing_data = [\n// fake\n${table.entries.map((e) => '("${e.key}","Name (alias)","${e.value.join('","')}",),').join('\n')}\n];';
    expect(Prices.parse(mock), table);
    if (File('.lab/remote.rs').existsSync()) {
      expect(Prices.parse(File('.lab/remote.rs').readAsStringSync()), table);
    }
  });
  test(
    'Proxy fallback, failed update leaves last table, overrides win',
    () async {
      final p = Source()..values = table;
      final v = Memory();
      await p.sync(v.save);
      expect(p.calls, [p.mirror, Prices.raw]);
      expect(p.find('test'), [1, 2, 3, 4]);
      p.fail = true;
      await expectLater(p.sync(v.save), throwsFormatException);
      expect(p.find('test'), [1, 2, 3, 4]);
      Prices.instance.values = table;
      final m = Meter(
        const Gateway(
          rates: {
            defaultModel: [1, 1, 1, 1],
          },
        ),
        false,
      )..raw({'input_tokens': 1000000, 'output_tokens': 0});
      expect(m.finish('成功').cost, 1);
    },
  );
  test(
    'Calendar bounds distinguish trailing hours and local calendar dates',
    () {
      final now = DateTime(2026, 12, 18, 14, 27), first = DateTime(2025);
      expect(
        const Period(-1).bounds(now, first).$1,
        DateTime(2026, 12, 17, 14, 27),
      );
      expect(const Period(14).bounds(now, first).$1, DateTime(2026, 12, 5));
      expect(
        Period(-2, first, now, false).bounds(DateTime(2027), first).$2,
        now,
      );
    },
  );
  for (final shape in Viewports.all) {
    testWidgets('Adaptive UI, reduced motion, text size and keyboard $shape', (
      w,
    ) async {
      w.useViewport(shape);
      final v = Memory();
      final a = Ledger(v)
        ..rows.add(
          RecordRow({
            'time': DateTime.now().millisecondsSinceEpoch,
            'provider': 'OpenAI',
            'model': defaultModel,
            'state': '成功',
            'total': 119999999,
            'in': 100000000,
            'out': 19999999,
            'name': 'a',
            'test': false,
            'ms': 10,
            'cost': 127.0,
          }),
        );
      final b = Book.read(null);
      w.useAccessibility(
        scale: shape == Viewports.mobile ? 2 : 1.3,
        disableAnimations: true,
      );
      for (final page in <Widget>[
        Stats(a),
        RequestPage(a.rows.first),
        PeriodPicker(const Period(), DateTime(2025)),
        const ThemePage(),
        Preferences(() => b, (_) async {}, (_) async {}, v),
        Settings(b.active, a),
        AssistantPage(() => b, AssistantStore(v)),
        PricingPage(() => b, (_) async {}, v),
        const EffortPanel(Gateway()),
      ]) {
        await w.pumpWidget(TestPage(dark: true, home: Scaffold(body: page)));
        await w.pumpAndSettle();
        expect(w.takeException(), isNull, reason: page.runtimeType.toString());
        final context = w.element(find.byWidget(page));
        expect(MediaQuery.sizeOf(context), shape);
        expect(
          MediaQuery.textScalerOf(context).scale(16),
          closeTo(shape == Viewports.mobile ? 32 : 20.8, .01),
        );
        expect(MediaQuery.disableAnimationsOf(context), isTrue);
        expect(
          context.getInheritedWidgetOfExactType<prism.ViewScope>()?.isMobile,
          shape.width < 600,
        );
      }
      Prices.instance.values = table;
      await w.pumpWidget(Luma(v));
      await w.pumpAndSettle();
      w.view.viewInsets = FakeViewPadding(
        bottom: shape.width > 500 ? 235 : 325,
      );
      await w.pumpAndSettle();
      expect(w.takeException(), isNull);
      expect(find.byTooltip('发送'), findsOneWidget);
      w.view.resetViewInsets();
    });
  }
}
