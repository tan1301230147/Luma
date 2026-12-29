import 'package:material_ui/material_ui.dart';
import '../../meter.dart';
import '../../style.dart';
import 'cost_formula.dart';

String usd(double? v) => v == null
    ? '—'
    : dollars(
        v,
        places: v > 0 && v < .0001
            ? 8
            : v > 0 && v < .01
            ? 6
            : 4,
      );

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
    Widget line(CostPart part, double? amount) {
      final total = part == CostPart.total;
      if (amount == null) return const SizedBox.shrink();
      final label = Text(
        part.title,
        style: total ? context.strong : context.small,
      );
      final value = switch (amount) {
        _ when cny => yuan(amount),
        _ when request?.cnyPerUsd != null => exactAmount(amount),
        _ => usd(amount),
      };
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
        line(CostPart.input, input == null ? b.input : input.fresh),
        line(CostPart.cache, b.cache),
        if (input != null) line(CostPart.write, input.write),
        line(CostPart.output, b.output),
        if (b.total != null &&
            (b.input != null || b.output != null || b.cache != null))
          Divider(height: 14, color: context.line),
        line(CostPart.total, b.total),
      ],
    );
  }
}
