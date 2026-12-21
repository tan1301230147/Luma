// Run with flutter test --no-pub tool/usage_benchmark.dart -r expanded.
// Durations are per batch, not per request. No disk or network I/O.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/domain/usage/breakdown.dart';

void main() {
  test('local accounting benchmark', () {
    const g = Gateway(
      rates: {
        defaultModel: [2, 10, .1, 3],
      },
    );
    const details = {'cached_tokens': 3840, 'cache_write_tokens': 100};
    double sink = 0;
    void bench(String what, int n, double Function(int) f) {
      final times = <int>[];
      final before = ProcessInfo.currentRss;
      final clock = Stopwatch();
      for (var j = 0; j < 38; j++) {
        clock
          ..reset()
          ..start();
        for (var i = 0; i < n; i++) {
          sink += f(i);
        }
        clock.stop();
        if (j >= 8) times.add(clock.elapsedMicroseconds);
      }
      times.sort();
      debugPrintSynchronously(
        '$what n=$n median=${times[15]}us p95=${times[28]}us '
        'RSSChangeBytes=${ProcessInfo.currentRss - before} processPeakBytes=${ProcessInfo.maxRss}',
      );
    }

    final cold = Stopwatch()..start();
    RecordRow create(int i) =>
        (Meter(g, false)
              ..raw({'input_tokens': 9208 + i, 'input_tokens_details': details})
              ..raw({'output_tokens': 299}))
            .finish('成功');
    final first = create(0);
    cold.stop();
    expect(first.cost, closeTo(.01421, 1e-12));
    debugPrintSynchronously('cold=${cold.elapsedMicroseconds}us ${first.cost}');
    bench(
      'charges',
      10000,
      (i) => ReferenceCharges(
        inputTokens: 9208 + i,
        outputTokens: 299,
        cached: 3840,
        written: 100,
        uncached: null,
        conflict: false,
        rates: g.rates[defaultModel],
      ).estimate!,
    );
    bench('meter', 1000, (i) => create(i).cost!);
    final rows = List.generate(1000, create);
    bench('totals', 10, (i) => Totals(rows).amount);
    final decoded =
        jsonDecode(jsonEncode(rows.map((r) => r.data).toList())) as List;
    bench(
      'restore+stats',
      2,
      (i) => Totals(decoded.map((r) => RecordRow.restore(r)!)).amount,
    );
    debugPrintSynchronously('checksum $sink');
  });
}
