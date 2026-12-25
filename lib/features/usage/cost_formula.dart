import '../../meter.dart';

String tokenCount(int? count) =>
    count == null ? '—' : '${digits(count)} Tokens';

enum CostPart {
  allInput('输入金额'),
  input('新增输入金额'),
  cache('缓存命中金额'),
  write('缓存写入金额'),
  output('输出金额'),
  total('总金额');

  const CostPart(this.title);
  final String title;

  int? tokens(RecordRow row) => switch (this) {
    allInput => row.input,
    input => row.measuredFresh,
    cache => row.cacheConsistent ? row.cache : null,
    write => row.cacheConsistent ? row.data['write'] as int? : null,
    output => row.output,
    total => row.total,
  };

  double? amount(RecordRow row) {
    final c = row.reference;
    return switch (this) {
      allInput =>
        c.input == null || (c.hit != null && c.cache == null)
            ? null
            : c.input! + (c.cache ?? 0),
      input => row.inputAmounts.fresh,
      cache => c.cache,
      write => row.inputAmounts.write,
      output => c.output,
      total => row.cost,
    };
  }

  // Aggregate only identical rates. The amounts themselves come from the
  // current price calculations, including fallback and explicit zero rates.
  Iterable<String> formulas(List<RecordRow> rows) sync* {
    if (this == allInput || this == total) return;
    final groups = <(num, bool), (int, double)>{};
    for (final row in rows) {
      final rates = row.rates;
      if (rates == null) continue;
      final value = amount(row);
      final measured = tokens(row);
      final count = switch (this) {
        input => row.reference.fresh,
        cache => row.reference.hit,
        _ => measured,
      };
      if (value == null || count == null) continue;
      final index = switch (this) {
        output => 1,
        cache => 2,
        write when rates.length == 4 => 3,
        _ => 0,
      };
      final key = (rates[index], measured == null);
      final (previous, cost) = groups[key] ?? (0, 0.0);
      groups[key] = (previous + count, cost + value);
    }
    for (final entry in groups.entries) {
      final (rate, inferred) = entry.key;
      final (count, cost) = entry.value;
      final unit = rate.toString().replaceFirst(RegExp(r'\.0$'), '');
      final note = inferred ? (this == input ? '按未命中计 ' : '按新增输入反推 ') : '';
      final result = groups.length > 1 ? ' = ${componentAmount(cost)}' : '';
      yield '$note${tokenCount(count)} × \$$unit ÷ 1,000,000 Tokens$result';
    }
  }
}

String factorText(double? value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
String paymentFormula(RecordRow row) {
  final factors = row.cnyExchangeRate != null && row.paymentMultiplier != null
      ? '${factorText(row.cnyExchangeRate)} × ${factorText(row.paymentMultiplier)}'
      : '${row.cnyPerUsd}';
  return '${row.billed ? '原始扣费' : '原始金额'} ${exactAmount(row.cost)} × $factors = ${yuan(row.paymentCny!)}';
}

String componentAmount(double? value) =>
    value == null ? '—' : dollars(value, places: 6);
String exactAmount(double? value) => value == null ? '—' : dollars(value);
