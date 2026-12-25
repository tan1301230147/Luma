import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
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
  final Widget Function(Widget? duration, VoidCallback? requests)?
  actionsBuilder;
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
        return actionsBuilder?.call(null, null) ?? const SizedBox.shrink();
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
          onDetails: (metric) => panel<void>(
            context,
            _MetricSheet(rows, metric),
            maxHeightFactor: .85,
            fitContent: true,
          ),
          requests: () =>
              panel<void>(context, _Requests(rows, onTrace), fitContent: true),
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

enum _Metric { tokens, cost, speed }

class _MetricSheet extends StatelessWidget {
  const _MetricSheet(this.rows, this.metric);
  final List<RecordRow> rows;
  final _Metric metric;

  @override
  Widget build(BuildContext context) {
    final t = Totals(rows);
    final color = switch (metric) {
      _Metric.tokens => Color(context.dark ? 0xff99caff : 0xff255b9d),
      _Metric.cost => context.accent,
      _Metric.speed => Color(context.dark ? 0xffcbb1ff : 0xff6946a3),
    };
    final small = context.small.copyWith(fontFeatures: _figures, fontSize: 14);
    final strong = context.strong.copyWith(fontFeatures: _figures);
    String partial(int n) => n > 0 && n < rows.length ? '（部分）' : '';
    Widget line(String name, String value, {bool sub = false}) => Padding(
      padding: EdgeInsets.only(left: sub ? 14 : 0, top: 7, bottom: 7),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(name, style: sub ? small : strong),
          _quantity(
            value,
            sub ? small.copyWith(color: context.ink, fontSize: 15) : strong,
          ),
        ],
      ),
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: small),
    );
    Widget divider() => Divider(height: 26, color: context.line);
    Widget ratio(String a, String b, int left, int total) {
      final pct = (100 * left / total).round();
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: left / total,
              minHeight: 6,
              color: color,
              backgroundColor: color.withValues(alpha: .23),
              borderRadius: BorderRadius.circular(4),
              semanticsLabel: '$a占比',
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Text('$a $pct%', style: small.copyWith(color: color)),
                Text('$b ${100 - pct}%', style: small),
              ],
            ),
          ],
        ),
      );
    }

    Iterable<Widget> tokens() sync* {
      int? sum(int? Function(RecordRow) value) {
        var result = 0;
        for (final r in rows) {
          final n = value(r);
          if (n == null) return null;
          result += n;
        }
        return result;
      }

      String count(int? Function(RecordRow) value) {
        final values = rows.map(value).whereType<int>().toList();
        return values.isEmpty
            ? '—'
            : '${tokenCount(values.reduce((a, b) => a + b))}${partial(values.length)}';
      }

      final total = t.input + t.output;
      if (total > 0 &&
          t.measuredInputs == t.count &&
          t.measuredOutputs == t.count &&
          t.tokens == total) {
        yield ratio('输入', '输出', t.input, total);
      }
      yield line('输入', count((r) => r.input));
      for (final part in [CostPart.input, CostPart.cache, CostPart.write]) {
        yield line(
          part.title.replaceFirst('金额', ''),
          count(part.tokens),
          sub: true,
        );
      }
      yield divider();
      yield line('输出', count((r) => r.output));
      final reasoning = sum((r) => r.reasoningTokens);
      yield line('推理', count((r) => r.reasoningTokens), sub: true);
      yield line(
        '其他输出',
        tokenCount(
          reasoning != null && t.measuredOutputs == t.count
              ? t.output - reasoning
              : null,
        ),
        sub: true,
      );
      final tools = sum((r) => r.toolInput);
      if (tools != null && t.measuredInputs == t.count) {
        yield divider();
        yield Text('输入用途', style: strong);
        yield line('工具定义', tokenCount(tools), sub: true);
        yield line('其他输入', tokenCount(t.input - tools), sub: true);
      }
      final instructions = sum((r) => r.freshParts?.instructions);
      final freshTools = sum((r) => r.freshParts?.tools);
      final remaining = sum((r) => r.freshParts?.other);
      if (instructions != null && freshTools != null && remaining != null) {
        yield divider();
        yield Text('新增输入分布', style: strong);
        yield line('供应商指令', tokenCount(instructions), sub: true);
        yield line('工具定义', tokenCount(freshTools), sub: true);
        yield line('其他新增', tokenCount(remaining), sub: true);
      }
    }

    Iterable<Widget> cost() sync* {
      for (final part in [
        CostPart.input,
        CostPart.cache,
        CostPart.write,
        CostPart.output,
      ]) {
        final values = rows.map(part.amount).whereType<double>().toList();
        final amount = values.isEmpty ? null : values.reduce((a, b) => a + b);
        yield line(
          part.title.replaceFirst('金额', ''),
          '${componentAmount(amount)}${partial(values.length)}',
        );
        for (final formula in part.formulas(rows)) {
          yield note(formula);
        }
      }
      yield divider();
      final amounts = rows.map((r) => r.cost).whereType<double>().toList();
      yield line(
        t.reported == 1 && t.count == 1 ? '实报合计（美元）' : '美元合计',
        '${exactAmount(t.breakdown.total)}${partial(t.priced)}',
      );
      if (t.count > 1 && (t.reported > 0 || t.priced < t.count)) {
        yield note(t.costSources);
      }
      if (amounts.length > 1 && amounts.length <= 4) {
        yield note(
          '${amounts.map(exactAmount).join(' + ')} = ${exactAmount(t.amount)}',
        );
      } else if (rows.length == 1 &&
          !rows.single.billed &&
          rows.single.reference.estimate != null) {
        final row = rows.single;
        yield note(
          '${exactAmount(CostPart.allInput.amount(row))} + ${exactAmount(row.reference.output)} = ${exactAmount(row.reference.estimate)}',
        );
      }
      final groups = <(double, double), List<RecordRow>>{};
      for (final r in rows) {
        if (r.paymentCny != null) {
          (groups[(r.cnyExchangeRate!, r.paymentMultiplier!)] ??= []).add(r);
        }
      }
      for (final group in groups.entries) {
        final (rate, multiplier) = group.key;
        final subtotal = Totals(group.value);
        yield line('汇率', factorText(rate), sub: true);
        yield line('折扣倍率', factorText(multiplier), sub: true);
        yield note(
          group.value.length == 1
              ? paymentFormula(group.value.single)
              : '${exactAmount(subtotal.amount)} × ${factorText(rate)} × ${factorText(multiplier)} = ${yuan(subtotal.cny.total!)}',
        );
      }
      if (t.mixed) yield line('未换算', exactAmount(t.unconverted.total));
    }

    String seconds(int? ms) => ms == null ? '—' : '${ms / 1000} s';
    Iterable<Widget> speed() sync* {
      final timed = rows
          .where((r) => r.generationMs != null && r.output != null)
          .toList();
      final ms = timed.fold<int>(0, (n, r) => n + r.generationMs!);
      final output = timed.fold<int>(0, (n, r) => n + r.output!);
      final complete = rows.every((r) => r.generationMs != null);
      final wait = complete
          ? rows.fold<int>(0, (n, r) => n + r.firstToken!)
          : rows.singleOrNull?.firstToken;
      if (complete) yield ratio('等待', '生成', wait!, t.elapsed);
      yield line('总用时', _duration(t.duration));
      yield line('首字等待', seconds(wait));
      yield line('首字后用时', seconds(complete ? t.elapsed - wait! : null));
      yield line(
        '输出量',
        '${tokenCount(t.measuredOutputs == 0 ? null : t.output)}${partial(t.measuredOutputs)}',
      );
      if (ms > 0) {
        yield divider();
        if (timed.length < t.count) yield note('仅计入 ${timed.length} 次有完整计时的请求');
        final measured = (output * 1000 / ms).toStringAsFixed(1);
        if (measured == replySpeed(rows)?.toStringAsFixed(1)) {
          yield note(
            '${tokenCount(output)} ÷ ${seconds(ms)} = $measured Tokens/s',
          );
        }
      }
    }

    final headline = switch (metric) {
      _Metric.tokens =>
        '${tokenCount(t.known == 0 ? null : t.tokens)}${partial(t.known)}',
      _Metric.cost => '${t.payment(exactAmount)}${partial(t.priced)}',
      _Metric.speed =>
        "${replySpeed(rows)?.toStringAsFixed(1) ?? '—'} Tokens/s",
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: context.secondary.withValues(alpha: .38),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 24),
          _quantity(
            headline,
            strong.copyWith(fontSize: 32, color: color),
            align: TextAlign.center,
          ),
          const SizedBox(height: 24),
          ...switch (metric) {
            _Metric.tokens => tokens(),
            _Metric.cost => cost(),
            _Metric.speed => speed(),
          },
        ],
      ),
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
                Icon(LumaIcons.next, size: 18, color: context.secondary),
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
  final ValueChanged<_Metric>? onDetails;
  final VoidCallback? requests;
  final Widget Function(Widget? duration, VoidCallback? requests)?
  actionsBuilder;
  const _Equation(
    this.rows, {
    required this.style,
    this.onDetails,
    this.requests,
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
    final money = t.payment(exactAmount);
    final amount = '$money${partial(t.priced)}';
    final duration = _duration(t.duration);
    final speed = replySpeed(rows)?.toStringAsFixed(1);
    if (footer) {
      final dark = context.dark;
      Widget tag(
        _Metric metric,
        String text,
        String hint,
        int lightInk,
        int darkInk,
      ) {
        final ink = Color(dark ? darkInk : lightInk);
        return prism.Tooltip(
          message: hint,
          child: TextButton(
            onPressed: () => onDetails!(metric),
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
        _Metric.tokens,
        tokens.toLowerCase(),
        '本次回答的总用量',
        0xff255b9d,
        0xff99caff,
      );
      final cost = tag(_Metric.cost, amount, '查看计价算式', 0xff006957, 0xff76dfbf);
      final time = prism.Tooltip(
        message: '请求总用时，包含等待首字的时间',
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: () => onDetails!(_Metric.speed),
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
        _Metric.speed,
        '${speed ?? '—'} tok/s',
        '每秒输出的 Tokens 数，按可计时请求的首字至结束时间计算',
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
        children: [actions(time, requests), tags],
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
              Text('·', style: style),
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
              message: '每秒输出的 Tokens 数，按可计时请求的首字至结束时间计算',
              child: Text('输出 ${speed ?? '—'} Tokens/s', style: context.small),
            ),
          ],
        ),
      ],
    );
  }
}
