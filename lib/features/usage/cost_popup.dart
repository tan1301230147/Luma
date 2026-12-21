import 'package:material_ui/material_ui.dart';

import '../../meter.dart';
import '../../popover.dart';
import '../../style.dart';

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

  // Do not present assumed misses as measured usage in a reply.
  double? measuredAmount(RecordRow row) =>
      tokens(row) == null ? null : amount(row);
}

String replyAmount(double? value) {
  if (value == null) return '—';
  if (value > 0 && value < .0001) return _amount(value);
  return '\$${value.toStringAsFixed(4)}';
}

String componentAmount(double? value) {
  if (value == null) return '—';
  final precise = _amount(value);
  if (precise.contains('e')) return precise;
  final decimal = precise.indexOf('.');
  return decimal < 0 ? precise : precise.padRight(decimal + 7, '0');
}

// Keep at least four places for comparison with the reply, showing the
// precision of the operands before rounding the final sum for display.
String _amount(double? value) {
  if (value == null) return '—';
  if (value > 0 && value < 1e-10) return '\$$value';
  final decimal = value
      .toStringAsFixed(12)
      .replaceFirstMapped(RegExp(r'(\.\d{4}\d*?)0+$'), (m) => m[1]!);
  return '\$$decimal';
}

class CostButton extends StatelessWidget {
  final List<RecordRow> rows;
  final CostPart part;
  final String label;
  final Widget child;
  final bool compact;
  final bool measured;
  const CostButton({
    super.key,
    required this.rows,
    required this.label,
    required this.child,
    this.compact = false,
    this.measured = false,
    this.part = CostPart.total,
  });

  @override
  Widget build(BuildContext context) {
    void open() =>
        popover<void>(context, _CostPopup(rows, part, measured), width: 400);
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: '$label，查看计算过程',
      onTap: open,
      child: InkWell(
        onTap: open,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 48,
            minHeight: compact ? 26 : 48,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _CostPopup extends StatelessWidget {
  final List<RecordRow> rows;
  final CostPart part;
  final bool measured;
  const _CostPopup(this.rows, this.part, this.measured);

  @override
  Widget build(BuildContext context) {
    final values = rows
        .map(measured ? part.measuredAmount : part.amount)
        .whereType<double>()
        .toList();
    final amount = values.isEmpty ? null : values.reduce((a, b) => a + b);
    final suffix = switch (part) {
      _ when amount == null => '',
      _ when values.length < rows.length => '（部分）',
      CostPart.total when rows.length == 1 && rows.single.billed => '（供应商实报）',
      CostPart.total => '',
      _ => '（估算）',
    };
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '${part.title} · ${_amount(amount)}$suffix',
          style: context.strong.copyWith(fontSize: 16),
        ),
        if (rows.length == 1)
          ..._single(context, rows.single)
        else if (part != CostPart.total)
          for (final (i, row) in rows.indexed) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('第 ${i + 1} 次 · ${row.model}', style: context.strong),
            ),
            ..._single(context, row),
          ]
        else
          for (final (i, row) in rows.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '第 ${i + 1} 次 · ${row.cost == null
                    ? '未计价'
                    : row.billed
                    ? '供应商实报'
                    : '估算'}  ${_amount(row.cost)}',
              ),
            ),
        if (values.length > 1) ...[
          Divider(color: context.line, height: 20),
          Text(
            '${values.map(_amount).join(' + ')} = ${_amount(amount)}',
            style: context.strong,
          ),
        ],
      ],
    );
  }

  List<Widget> _single(BuildContext context, RecordRow row) {
    if (measured && part.tokens(row) == null) return [const Text('—')];
    final showAll = part == CostPart.total;
    final showInput = showAll || part == CostPart.allInput;
    final rates = row.data['rates'] as List?;
    final c = row.reference;
    Widget formula(String title, int? count, int index, double? value) {
      final rate = count == null || value == null
          ? null
          : rates?[index].toString().replaceFirst(RegExp(r'\.0$'), '');
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: context.small),
            Text(
              rate == null
                  ? '—'
                  : '${digits(count)} × \$$rate ÷ 1,000,000 = ${_amount(value)}',
            ),
          ],
        ),
      );
    }

    final input = row.inputAmounts;
    final estimate = showAll ? c.estimate : CostPart.allInput.amount(row);
    final terms = [
      input.fresh,
      c.cache,
      input.write,
      if (showAll) c.output,
    ].whereType<double>();
    return [
      if (showInput || part == CostPart.input)
        formula('新增输入', c.fresh, 0, input.fresh),
      if (showInput || part == CostPart.cache)
        formula('缓存命中', c.hit, 2, c.cache),
      if (part == CostPart.write || showInput && row.data['write'] != null)
        formula(
          '缓存写入',
          row.data['write'] as int?,
          rates?.length == 4 ? 3 : 0,
          input.write,
        ),
      if (showAll || part == CostPart.output)
        formula('输出', row.output, 1, c.output),
      if (showInput && estimate != null && terms.length > 1) ...[
        Divider(color: context.line, height: 20),
        Text(
          '估算  ${terms.map(_amount).join(' + ')} = ${_amount(estimate)}',
          style: context.strong,
        ),
      ],
    ];
  }
}
