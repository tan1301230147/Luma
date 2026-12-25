import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../meter.dart';
import '../../style.dart';
import 'cost_formula.dart';
import 'details.dart';

class ReplyUsage extends StatelessWidget {
  final Ledger ledger;
  final String turnId;
  final String? sessionId;
  final String? attemptId;
  final ValueChanged<String>? onTrace;
  final Widget Function(Widget? duration)? actionsBuilder;
  const ReplyUsage({
    this.actionsBuilder,
    super.key,
    required this.ledger,
    required this.turnId,
    this.sessionId,
    this.attemptId,
    this.onTrace,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ledger,
    builder: (context, _) {
      final records = ledger.forReply(
        turnId,
        sessionId: sessionId,
        attemptId: attemptId,
      );
      if (records.isEmpty || records.first.state == '进行中') {
        return actionsBuilder?.call(null) ?? const SizedBox.shrink();
      }
      // The ledger replaces each local ID on completion. Order by the
      // increasing numeric ID, not completion time or file enumeration.
      final rows = records.toList()
        ..sort((a, b) {
          final length = a.id.length.compareTo(b.id.length);
          return length != 0 ? length : a.id.compareTo(b.id);
        });
      return Align(
        alignment: Alignment.centerLeft,
        child: _Equation(
          rows,
          actionsBuilder: actionsBuilder,
          onDetails: () => panel<void>(
            context,
            _ReplyPanel(rows, onTrace),
            maxHeightFactor: .96,
            fitContent: true,
          ),
          style: context.small.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    },
  );
}

class _ReplyPanel extends StatefulWidget {
  final List<RecordRow> rows;
  final ValueChanged<String>? onTrace;
  const _ReplyPanel(this.rows, this.onTrace);

  @override
  State<_ReplyPanel> createState() => _ReplyPanelState();
}

class _ReplyPanelState extends State<_ReplyPanel> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final totals = Totals(rows);
    Widget arrow(ActionGlyph glyph) =>
        ActionIcon(glyph, size: 18, color: context.secondary);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(
          '本次回答用量',
          textAlign: TextAlign.center,
          style: context.strong.copyWith(fontSize: 17),
        ),
        const SizedBox(height: 22),
        _Overview(rows, totals),
        const SizedBox(height: 16),
        Semantics(
          expanded: expanded,
          child: LumaRow(
            contentPadding: EdgeInsets.zero,
            title: const Text('用量明细'),
            trailing: RotatedBox(
              quarterTurns: expanded ? 2 : 0,
              child: arrow(ActionGlyph.down),
            ),
            onTap: () => setState(() => expanded = !expanded),
          ),
        ),
        if (expanded) ...[
          _UsageDetails(rows, totals),
          const SizedBox(height: 16),
        ],
        Divider(height: 1, color: context.line),
        LumaRow(
          contentPadding: EdgeInsets.zero,
          title: const Text('请求明细'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${rows.length} 次',
                style: context.small.copyWith(fontSize: 15),
              ),
              const SizedBox(width: 8),
              arrow(ActionGlyph.next),
            ],
          ),
          onTap: () => panel<void>(
            context,
            _Requests(rows, widget.onTrace),
            fitContent: true,
          ),
        ),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: MediaQuery.disableAnimationsOf(context)
          ? content
          : AnimatedSize(
              alignment: Alignment.topCenter,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: content,
            ),
    );
  }
}

String _duration(int? value) => switch (value) {
  null => '— s',
  > 0 && < 100 => '<0.1 s',
  final ms => '${(ms / 1000).toStringAsFixed(1)} s',
};

const _figures = [FontFeature.tabularFigures()];

// Keep units in the text and accessibility label without giving them the
// same visual weight as the quantity.
Widget _quantity(String value, TextStyle style, {TextAlign? align}) {
  final unit = value.indexOf(' Tokens');
  if (unit < 0) return Text(value, style: style, textAlign: align);
  return Text.rich(
    TextSpan(
      text: value.substring(0, unit),
      children: [
        TextSpan(
          text: value.substring(unit),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
        ),
      ],
    ),
    style: style,
    textAlign: align,
  );
}

class _Overview extends StatelessWidget {
  final List<RecordRow> rows;
  final Totals totals;
  const _Overview(this.rows, this.totals);

  @override
  Widget build(BuildContext context) {
    final t = totals;
    String partial(int count) => count > 0 && count < t.count ? '（部分）' : '';
    final fee = t.priced == 0
        ? '费用'
        : t.reported == t.priced
        ? '实报费用'
        : t.reported == 0
        ? '预估费用'
        : '合计费用（含估算）';
    // Rows are in request order. Follow-up calls do not restart the user's wait.
    final first = rows.first.firstToken;
    final metrics = [
      ('总用时', _duration(t.duration)),
      ('首字等待', first == null ? '— s' : '${first / 1000} s'),
      ('输出速度', "${replySpeed(rows)?.toStringAsFixed(1) ?? '—'} Tokens/s"),
    ];
    final number = context.strong.copyWith(fontFeatures: _figures);
    final feeLabel = t.mixed
        ? '费用（分币种）'
        : t.hasCny
        ? (t.breakdown.hasEstimates ? null : '实报费用换算')
        : '$fee · USD';
    final label = context.small.copyWith(fontSize: 15);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (feeLabel != null) ...[
          Text(feeLabel, style: label, textAlign: TextAlign.center),
          const SizedBox(height: 4),
        ],
        for (final amount in [
          if (t.cny.total case final value?) yuan(value),
          if (t.unconverted.total case final value?) exactAmount(value),
          if (t.priced == 0) '—',
        ])
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$amount${partial(t.priced)}',
              style: number.copyWith(fontSize: 34, color: context.accent),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('总用量${partial(t.known)}', style: label),
            _quantity(
              tokenCount(t.known == 0 ? null : t.tokens),
              number.copyWith(fontSize: 20),
              align: TextAlign.center,
            ),
          ],
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: context.paper,
            borderRadius: BorderRadius.circular(15),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final style = number.copyWith(
                fontSize: constraints.maxWidth < 310 ? 16 : 18,
              );
              final vertical =
                  constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(16) * 20 ||
                  metrics.any((m) => m.$2.length > 16);
              if (vertical) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (name, value) in metrics)
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          children: [
                            Text(name, style: label),
                            _quantity(value, style, align: TextAlign.end),
                          ],
                        ),
                      ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (name, value) in metrics) ...[
                    if (name != '总用时')
                      Container(
                        margin: const EdgeInsets.only(top: 7),
                        width: 1,
                        height: 32,
                        color: context.line,
                      ),
                    Expanded(
                      flex: name == '输出速度' ? 13 : 10,
                      child: Column(
                        children: [
                          Text(name, style: label),
                          const SizedBox(height: 4),
                          _quantity(value, style, align: TextAlign.center),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _UsageDetails extends StatefulWidget {
  final List<RecordRow> rows;
  final Totals totals;
  const _UsageDetails(this.rows, this.totals);

  @override
  State<_UsageDetails> createState() => _UsageDetailsState();
}

class _UsageDetailsState extends State<_UsageDetails> {
  bool showFormulas = false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final totals = widget.totals;
    final small = context.small.copyWith(fontSize: 15, fontFeatures: _figures);
    String partial(int n) => n < rows.length ? '（部分）' : '';

    final columnThreshold =
        MediaQuery.textScalerOf(context).scale(16) * 330 / 16;
    const priceFraction = .44;

    Widget line(CostPart part, {bool nested = false}) {
      final counts = rows.map(part.tokens).whereType<int>().toList();
      double? cny, usd;
      var priced = 0;
      for (final row in rows) {
        final amount = part.amount(row);
        if (amount == null) continue;
        priced++;
        if (row.cnyPerUsd case final rate?) {
          cny = (cny ?? 0) + amount * rate;
        } else {
          usd = (usd ?? 0) + amount;
        }
      }
      final amounts = [
        if (cny != null) yuan(cny),
        if (usd != null) componentAmount(usd),
      ].join(' · ');
      final count = counts.isEmpty
          ? '—'
          : '${tokenCount(counts.reduce((a, b) => a + b))}${partial(counts.length)}';
      final name = part.title.replaceFirst('金额', '');
      final style = context.strong.copyWith(
        fontSize: nested ? 16 : 17,
        fontWeight: nested ? FontWeight.w400 : FontWeight.w600,
        fontFeatures: _figures,
      );
      final price = amounts.isEmpty
          ? '—'
          : "${counts.length < priced ? '≈ ' : ''}$amounts${partial(priced)}";
      return Padding(
        padding: EdgeInsets.only(top: nested ? 9 : 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final label = Padding(
                  padding: EdgeInsets.only(left: nested ? 12 : 0),
                  child: Text(name, style: style),
                );
                final quantity = _quantity(count, style, align: TextAlign.end);
                final money = Text(
                  price,
                  style: style,
                  textAlign: TextAlign.end,
                );
                if (constraints.maxWidth < columnThreshold ||
                    count.length > 14 ||
                    price.length > 13) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        children: [label, quantity],
                      ),
                      money,
                    ],
                  );
                }
                return Row(
                  children: [
                    label,
                    const SizedBox(width: 4),
                    Expanded(child: quantity),
                    SizedBox(
                      width: constraints.maxWidth * priceFraction,
                      child: money,
                    ),
                  ],
                );
              },
            ),
            if (showFormulas)
              for (final formula in part.formulas(rows))
                Padding(
                  padding: EdgeInsets.only(top: 3, left: nested ? 12 : 0),
                  child: Text(formula, style: small),
                ),
          ],
        ),
      );
    }

    int? completeSum(int? Function(RecordRow) value) {
      var sum = 0;
      for (final row in rows) {
        final n = value(row);
        if (n == null) return null;
        sum += n;
      }
      return sum;
    }

    final tools = completeSum((r) => r.toolInput);
    final instructions = completeSum((r) => r.freshParts?.instructions);
    final freshTools = completeSum((r) => r.freshParts?.tools);
    final remaining = completeSum((r) => r.freshParts?.other);
    final reasoning = completeSum((r) => r.reasoningTokens);
    final hasRates = rows.any((r) => r.rates != null);
    final request = rows.singleOrNull;
    final estimate = request?.reference.estimate;
    final showSum =
        rows.length > 1 && rows.length <= 4 && totals.priced == rows.length;
    final hasConversion = rows.any(
      (row) => row.cnyPerUsd != null && row.cost != null,
    );
    final canExplain =
        showSum ||
        hasConversion ||
        estimate != null ||
        (hasRates &&
            [
              CostPart.input,
              CostPart.cache,
              CostPart.write,
              CostPart.output,
            ].any((part) => part.formulas(rows).isNotEmpty));
    Widget detail(String name, String value) => LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= columnThreshold && value.length <= 14;
        return Padding(
          padding: EdgeInsets.only(
            left: 12,
            top: 8,
            right: columns ? box.maxWidth * priceFraction : 0,
          ),
          child: Wrap(
            spacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(name, style: small),
              _quantity(
                value,
                small.copyWith(color: context.ink, fontSize: 16),
              ),
            ],
          ),
        );
      },
    );
    Widget note(String value) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(value, style: small),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canExplain)
          LumaSwitchRow(
            contentPadding: EdgeInsets.zero,
            title: const Text('计价算式'),
            value: showFormulas,
            onChanged: (value) => setState(() => showFormulas = value),
          ),
        if (totals.reported > 0 && hasRates) Text('分项估算', style: small),
        line(CostPart.allInput),
        line(CostPart.input, nested: true),
        line(CostPart.cache, nested: true),
        if (rows.any((r) => r.data['write'] != null) &&
            (showFormulas || completeSum(CostPart.write.tokens) != 0))
          line(CostPart.write, nested: true),
        Divider(height: 24, color: context.line),
        line(CostPart.output),
        if (reasoning != null) ...[
          detail('推理', tokenCount(reasoning)),
          detail('其他输出', tokenCount(totals.output - reasoning)),
        ],
        if (request?.generationMs != null)
          detail('首字后用时', '${request!.generationMs! / 1000} s'),
        if (tools != null) ...[
          Divider(height: 24, color: context.line),
          Text('输入用途', style: context.strong),
          detail('工具定义', tokenCount(tools)),
          detail('其他输入', tokenCount(totals.input - tools)),
        ],
        if (instructions != null &&
            freshTools != null &&
            remaining != null) ...[
          Divider(height: 24, color: context.line),
          Text('新增输入分布', style: context.strong),
          detail('供应商指令', tokenCount(instructions)),
          detail('工具定义', tokenCount(freshTools)),
          detail('其他新增', tokenCount(remaining)),
        ],
        if (showFormulas && hasConversion) const SizedBox(height: 12),
        if (showFormulas && hasConversion)
          for (final row in rows)
            if (row.cnyPerUsd != null && row.cost != null)
              note(paymentFormula(row)),
        if (showFormulas && request != null && estimate != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '估算合计  ${exactAmount(CostPart.allInput.amount(request))} + '
              '${exactAmount(request.reference.output)} = ${exactAmount(estimate)}',
              style: small,
            ),
          ),
        if (rows.length > 1) ...[
          if (showFormulas && showSum)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${rows.map((r) => exactAmount(r.cost)).join(' + ')} = ${exactAmount(totals.amount)}',
                style: small,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(totals.costSources, style: small),
          ),
        ],
      ],
    );
  }
}

class _Requests extends StatelessWidget {
  final List<RecordRow> rows;
  final ValueChanged<String>? onTrace;
  const _Requests(this.rows, this.onTrace);

  @override
  Widget build(BuildContext context) => ListView.builder(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
    itemCount: rows.length + 1,
    itemBuilder: (context, index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('请求明细', style: context.strong.copyWith(fontSize: 18)),
        );
      }
      final row = rows[index - 1];
      return Semantics(
        button: true,
        hint: '查看第 $index 次请求详情',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => requestDetails(context, row, onTrace: onTrace),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$index · ${row.model} · ${row.state}',
                        style: context.strong,
                      ),
                      _Equation([row], style: context.small),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ActionIcon(
                  ActionGlyph.next,
                  size: 18,
                  color: context.secondary,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Equation extends StatelessWidget {
  final List<RecordRow> rows;
  final TextStyle style;
  final VoidCallback? onDetails;
  final Widget Function(Widget? duration)? actionsBuilder;
  const _Equation(
    this.rows, {
    required this.style,
    this.onDetails,
    this.actionsBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final footer = onDetails != null;
    final t = Totals(rows);
    String partial(int count) => count > 0 && count < t.count ? '（部分）' : '';
    final count = t.known == 0
        ? '—'
        : footer
        ? compact(t.tokens)
        : digits(t.tokens);
    final tokens = '$count Tokens${partial(t.known)}';
    final money = t.payment(footer ? replyAmount : exactAmount);
    final amount = '$money${partial(t.priced)}';
    final duration = _duration(t.duration);
    final speed = replySpeed(rows)?.toStringAsFixed(1);
    if (footer) {
      final dark = context.dark;
      Widget tag(String text, String hint, int lightInk, int darkInk) {
        final ink = Color(dark ? darkInk : lightInk);
        return prism.Tooltip(
          message: hint,
          child: TextButton(
            onPressed: onDetails,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 26),
              tapTargetSize: context.compactDesktopControls
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
              foregroundColor: ink,
              backgroundColor: ink.withValues(alpha: dark ? .13 : .085),
              textStyle: style.copyWith(height: 1.25),
            ),
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        );
      }

      final usage = tag(
        tokens.toLowerCase(),
        '本次回答的总用量',
        0xff255b9d,
        0xff99caff,
      );
      final cost = tag(amount, '回答费用，点按查看精确金额与估算依据', 0xff006957, 0xff76dfbf);
      final time = prism.Tooltip(
        message: '请求总用时，包含等待首字的时间',
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onDetails,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: context.compactDesktopControls ? 0 : 48,
                minHeight: context.compactDesktopControls ? 30 : 48,
              ),
              child: Align(
                widthFactor: 1,
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: Text(
                  duration,
                  style: context.timestampStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      );
      final rate = tag(
        '${speed ?? '—'} tok/s',
        '每秒输出的 Tokens 数，按可计时请求的首字至结束时间估算',
        0xff6946a3,
        0xffcbb1ff,
      );
      final actions = actionsBuilder;
      final tags = Wrap(
        spacing: 6,
        runSpacing: context.compactDesktopControls ? 5 : 0,
        children: [usage, cost, if (actions == null) time, rate],
      );
      if (actions == null) return tags;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [actions(time), tags],
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(tokens, style: style),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (t.priced > 0) ...[
              Text(t.breakdown.hasEstimates ? '≈' : '=', style: style),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                amount,
                style: style.copyWith(
                  color: context.accent,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            prism.Tooltip(
              message: '请求总用时，包含等待首字的时间',
              child: Text('用时 $duration', style: context.small),
            ),
            prism.Tooltip(
              message: '每秒输出的 Tokens 数，按可计时请求的首字至结束时间估算',
              child: Text('输出 ${speed ?? '—'} Tokens/s', style: context.small),
            ),
          ],
        ),
      ],
    );
  }
}
