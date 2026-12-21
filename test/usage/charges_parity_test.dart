import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/usage/breakdown.dart';
import 'package:luma_agent/domain/usage/record.dart';

const _rates = [8, 40, .4, 10];

// Hand-calculated expectations for the original Dart implementation.
// Each row gives fresh tokens, hits, then input, cache, output and total in µUSD.
void _check(
  (int?, int?, int?, int?, int?, int?) expected, {
  int? input = 10,
  int? output = 3,
  int? cached,
  int written = 2,
  int? uncached,
  bool conflict = false,
  List<num>? rates = _rates,
}) {
  final charges = ReferenceCharges(
    inputTokens: input,
    outputTokens: output,
    cached: cached,
    written: written,
    uncached: uncached,
    conflict: conflict,
    rates: rates,
  );
  final (fresh, hit, inputFee, cacheFee, outputFee, total) = expected;
  expect((charges.fresh, charges.hit, charges.written), (fresh, hit, written));
  Matcher usd(int? value) => value == null
      ? isNull
      : value == 0
      ? equals(0)
      : closeTo(value / 1000000, 1e-15);
  expect(charges.input, usd(inputFee));
  expect(charges.cache, usd(cacheFee));
  expect(charges.output, usd(outputFee));
  expect(charges.estimate, usd(total));
}

void main() {
  test('Unknown counters and prices preserve independently known parts', () {
    _check((8, null, 84, null, 120, 204));
    _check((8, 0, 84, 0, 120, 204), cached: 0);
    _check((null, 5, null, 2, 120, null), input: null, cached: 5);
    _check((3, 5, 44, 2, null, null), output: null, cached: 5);
    _check((3, 5, null, null, null, null), rates: null, cached: 5);
    _check((0, 0, 0, 0, 0, 0), input: 0, output: 0, cached: 0, written: 0);
  });

  test('Inferred hits exclude writes and a zero write rate stays zero', () {
    _check((3, 5, 44, 2, 120, 166), uncached: 3);
    _check((3, 5, 40, 2, 120, 162), uncached: 3, rates: [8, 40, .4]);
    _check((3, 5, 24, 2, 120, 146), uncached: 3, rates: [8, 40, .4, 0]);
  });

  test('Invalid cache evidence never discards known output', () {
    const invalid = (null, null, null, null, 120, null);
    _check(invalid, conflict: true, cached: 5, uncached: 3);
    _check(invalid, cached: 5, uncached: 2);
    _check(invalid, cached: -1);
    _check(invalid, uncached: -1);
    _check(invalid, written: -1);
    _check(invalid, written: 11);
  });

  test('Large counters stay exact and overflowing amounts stay unknown', () {
    const max = 0x7fffffffffffffff;
    _check(
      (1, max - 3, 28, 0, 120, 148),
      input: max,
      cached: max - 3,
      rates: [8, 40, 0, 10],
    );
    _check(
      (3, 5, null, 2, 120, null),
      cached: 5,
      rates: [double.maxFinite, 40, .4, 10],
    );
    _check(
      (3, 5, 44, null, null, null),
      cached: 5,
      rates: [8, double.maxFinite, double.maxFinite, 10],
    );
  });

  const history = {
    'id': '1',
    'time': 0,
    'model': 'sample',
    'provider': 'test',
    'state': '成功',
    'in': 94,
    'out': 157,
    'rates': _rates,
  };

  test('Backfill preserves the snapshot and the missing hit after restore', () {
    final row = RecordRow.restore(history)!;
    expect(row.estimate(historical: true), isTrue);
    expect(row.cost, closeTo(.007032, 1e-15));
    expect(row.data['fresh'], 94);
    final restored = RecordRow.restore(row.data)!;
    expect(restored.estimate(historical: true), isFalse);
    expect(restored.data['rates'], _rates);
    expect(restored.breakdown.cache, isNull);
    expect(restored.breakdown.total, row.cost);
  });

  test('A reported zero survives backfill with nonzero reference fees', () {
    final row = RecordRow.restore({...history, 'billed': true, 'cost': 0})!;
    expect(row.estimate(historical: true), isFalse);
    final fees = row.breakdown;
    expect(fees.input, .000752);
    expect(fees.output, .00628);
    expect(fees.total, 0);
    expect(fees.hasReported, isTrue);
    expect(fees.hasEstimates, isFalse);
  });
  test('Legacy zero-input estimates retain missing hit evidence', () {
    final old = {
      ...history,
      'in': 0,
      'fresh': 0,
      'cost': .00628,
      'billed': false,
    };
    expect(RecordRow.restore(old)!.breakdown.cache, isNull);
    expect(RecordRow.restore({...old, 'inferredHit': 0})!.breakdown.cache, 0);
  });

  test(
    'Zero input does not turn an unknown cache hit into a reported zero',
    () {
      for (final cached in [null, 0]) {
        final row = RecordRow.restore({...history, 'in': 0, 'cache': cached})!;
        expect(row.estimate(historical: true), isTrue);
        final restored = RecordRow.restore(row.data)!;
        expect(restored.estimate(historical: true), isFalse);
        expect(restored.breakdown.cache, cached == null ? null : 0);
        expect(restored.breakdown.cacheCount, row.breakdown.cacheCount);
        expect(restored.data['cache'], cached);
      }
    },
  );
}
