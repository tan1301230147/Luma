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
  // original request snapshots, including fallback and explicit zero rates.
  Iterable<String> formulas(List<RecordRow> rows) sync* {
    if (this == allInput || this == total) return;
    final groups = <(num, bool), (int, double)>{};
    for (final row in rows) {
      final rates = row.data['rates'] as List?;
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
      final key = (rates[index] as num, measured == null);
      final (previous, cost) = groups[key] ?? (0, 0.0);
      groups[key] = (previous + count, cost + value);
    }
    for (final entry in groups.entries) {
      final (rate, inferred) = entry.key;
      final (count, cost) = entry.value;
      final unit = rate.toString().replaceFirst(RegExp(r'\.0$'), '');
      final note = inferred ? (this == input ? '按未命中估算 ' : '按新增输入反推 ') : '';
      final result = groups.length > 1 ? ' = ${componentAmount(cost)}' : '';
      yield '$note${tokenCount(count)} × \$$unit ÷ 1,000,000 Tokens$result';
    }
  }
}

String paymentFormula(RecordRow row) {
  String factor(double? value) =>
      value.toString().replaceFirst(RegExp(r'\.0$'), '');
  final factors = row.cnyExchangeRate != null && row.paymentMultiplier != null
      ? '${factor(row.cnyExchangeRate)} × ${factor(row.paymentMultiplier)}'
      : '${row.cnyPerUsd}';
  return '${row.billed ? '原始扣费' : '原始估算'} ${exactAmount(row.cost)} × $factors = ${yuan(row.paymentCny!)}';
}

String replyAmount(double? value) {
  if (value == null) return '—';
  if (value > 0 && value < .0001) return exactAmount(value);
  return '\$${value.toStringAsFixed(5)}'.replaceFirst(RegExp(r'0$'), '');
}

String componentAmount(double? value) {
  if (value == null) return '—';
  final precise = exactAmount(value);
  if (precise.contains('e')) return precise;
  final decimal = precise.indexOf('.');
  return decimal < 0 ? precise : precise.padRight(decimal + 7, '0');
}

// Keep at least four places for comparison with the reply, showing the
// precision of the operands before rounding the final sum for display.
String exactAmount(double? value) {
  if (value == null) return '—';
  if (value > 0 && value < 1e-10) return '\$$value';
  final decimal = value
      .toStringAsFixed(12)
      .replaceFirstMapped(RegExp(r'(\.\d{4}\d*?)0+$'), (m) => m[1]!);
  return '\$$decimal';
}
