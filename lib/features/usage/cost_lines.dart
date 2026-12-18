import 'package:material_ui/material_ui.dart';
import '../../meter.dart';
import '../../style.dart';

String usd(double? v) => v == null
    ? '—'
    : v > 0 && v < .00000001
    ? r'<$0.00000001'
    : '\$${v.toStringAsFixed(v > 0 && v < .0001
          ? 8
          : v > 0 && v < .01
          ? 6
          : 4)}';

/// A provider's bill is independent of the rate-card breakdown.
class CostLines extends StatelessWidget {
  const CostLines(this.amounts, {super.key});
  final CostBreakdown amounts;

  @override
  Widget build(BuildContext context) {
    final b = amounts;
    Widget line(String name, double? amount, int count, {bool total = false}) {
      final partial = count > 0 && count < b.count;
      final estimate = amount != null && (!total || b.hasEstimates);
      final label = Text(name, style: total ? context.strong : context.small);
      final number = Text(
        '${estimate ? '≈ ' : ''}${usd(amount)}${partial ? '（部分）' : ''}',
        textAlign: TextAlign.end,
        style: context.strong.copyWith(
          fontSize: total ? 18 : 15,
          fontWeight: total ? FontWeight.w700 : FontWeight.w500,
          color: total ? context.accent : context.ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 3,
          children: [label, number],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line('新增输入金额', b.input, b.inputCount),
        line('缓存命中金额', b.cache, b.cacheCount),
        line('输出金额', b.output, b.outputCount),
        Divider(height: 14, color: context.line),
        line('总金额', b.total, b.totalCount, total: true),
        if (b.hasWrites) Text('新增输入金额含缓存写入费用。', style: context.small),
        if (b.hasReported)
          Text(
            b.hasEstimates ? '总金额优先采用实报，缺失时按单价估算。' : '总金额采用供应商实报，分项按单价估算。',
            style: context.small,
          ),
      ],
    );
  }
}
