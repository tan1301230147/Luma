import 'package:material_ui/material_ui.dart';
import '../../meter.dart';
import '../../style.dart';
import 'cost_formula.dart';

String usd(double? v) => v == null
    ? '—'
    : v > 0 && v < .00000001
    ? r'<$0.00000001'
    : '\$${v.toStringAsFixed(v > 0 && v < .0001
          ? 8
          : v > 0 && v < .01
          ? 6
          : 4)}';

class PaymentLines extends StatelessWidget {
  final Totals totals;
  const PaymentLines(this.totals, {super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (totals.hasCny) CostLines(totals.cny, cny: true),
      if (totals.mixed) Text('未换算的请求', style: context.small),
      if (!totals.hasCny || totals.mixed) CostLines(totals.unconverted),
    ],
  );
}

/// A provider's bill is independent of the rate-card breakdown.
class CostLines extends StatelessWidget {
  const CostLines(this.amounts, {super.key, this.request, this.cny = false});
  final bool cny;
  final CostBreakdown amounts;
  final RecordRow? request;

  @override
  Widget build(BuildContext context) {
    final b = amounts;
    final input = request?.inputAmounts;
    Widget line(CostPart part, double? amount, int count) {
      final total = part == CostPart.total;
      final partial = count > 0 && count < b.count;
      final estimate = amount != null && (!total || b.hasEstimates);
      final label = Text(
        part.title,
        style: total ? context.strong : context.small,
      );
      final formatted = switch (amount) {
        null => '—',
        _ when cny => yuan(amount),
        _ when request?.cnyPerUsd != null => exactAmount(amount),
        _ => usd(amount),
      };
      final value = '${estimate ? '≈ ' : ''}$formatted${partial ? '（部分）' : ''}';
      final number = Text(
        value,
        textAlign: TextAlign.end,
        style: context.strong.copyWith(
          fontSize: total ? 18 : 15,
          fontWeight: total ? FontWeight.w700 : FontWeight.w500,
          color: total ? context.accent : context.ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      final content = Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 3,
        children: [label, number],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            content,
            if (request case final row?)
              for (final formula in part.formulas([row]))
                Text(formula, style: context.small),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line(
          CostPart.input,
          input == null ? b.input : input.fresh,
          b.inputCount,
        ),
        line(CostPart.cache, b.cache, b.cacheCount),
        if (input != null)
          line(CostPart.write, input.write, input.write == null ? 0 : 1),
        line(CostPart.output, b.output, b.outputCount),
        Divider(height: 14, color: context.line),
        line(CostPart.total, b.total, b.totalCount),
        if (input == null && b.hasWrites)
          Text('新增输入金额含缓存写入费用。', style: context.small),
        if (b.hasReported)
          Text(
            b.hasEstimates ? '总金额优先采用实报，缺失时按单价估算。' : '总金额采用供应商实报，分项按单价估算。',
            style: context.small,
          ),
      ],
    );
  }
}
