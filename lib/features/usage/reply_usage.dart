import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../meter.dart';
import '../../style.dart';
import 'cost_popup.dart';
import 'details.dart';

class ReplyUsage extends StatelessWidget {
  final Ledger ledger;
  final String turnId;
  final String? sessionId;
  final String? attemptId;
  final ValueChanged<String>? onTrace;
  const ReplyUsage({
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
        return const SizedBox.shrink();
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
        child: Semantics(
          button: true,
          label: '本次回答用量',
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => panel<void>(context, _ReplyPanel(rows, onTrace)),
            child: _Equation(
              rows,
              footer: true,
              style: context.small.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ReplyPanel extends StatelessWidget {
  final List<RecordRow> rows;
  final ValueChanged<String>? onTrace;
  const _ReplyPanel(this.rows, this.onTrace);

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
    children: [
      Text('本次回答用量', style: context.strong.copyWith(fontSize: 18)),
      const SizedBox(height: 8),
      _Equation(rows, style: context.strong.copyWith(fontSize: 20)),
      const SizedBox(height: 4),
      _TokenBreakdown(rows),
      Divider(height: 16, color: context.line),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('查看请求明细（${rows.length} 次）'),
        trailing: ActionIcon(
          ActionGlyph.next,
          size: 18,
          color: context.secondary,
        ),
        onTap: () => panel<void>(context, _Requests(rows, onTrace)),
      ),
    ],
  );
}

class _TokenBreakdown extends StatelessWidget {
  final List<RecordRow> rows;
  const _TokenBreakdown(this.rows);

  @override
  Widget build(BuildContext context) {
    Widget line(CostPart part, {bool nested = false}) {
      final counts = rows.map(part.tokens).whereType<int>().toList();
      final amounts = rows
          .map(part.measuredAmount)
          .whereType<double>()
          .toList();
      String partial(int n) => n < rows.length ? '（部分）' : '';
      final count = counts.isEmpty
          ? '—'
          : '${digits(counts.reduce((a, b) => a + b))}${partial(counts.length)}';
      final name = '${part.title.replaceFirst('金额', '')} $count';
      final amount = amounts.isEmpty ? null : amounts.reduce((a, b) => a + b);
      final money = componentAmount(amount);
      final price = amounts.isEmpty
          ? money
          : '$money${partial(amounts.length)}';
      final style = (nested ? context.small : context.strong).copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      return CostButton(
        rows: rows,
        part: part,
        measured: true,
        label: '$name，金额 $price',
        child: Padding(
          padding: EdgeInsets.only(left: nested ? 16 : 0),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: style),
                    if (counts.isNotEmpty) Text('= $price', style: style),
                  ],
                ),
              ),
              ActionIcon(ActionGlyph.next, size: 16, color: context.secondary),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line(CostPart.allInput),
        line(CostPart.input, nested: true),
        line(CostPart.cache, nested: true),
        if (rows.any((r) => r.data['write'] != null))
          line(CostPart.write, nested: true),
        line(CostPart.output),
        if (rows.any((r) => r.billed && r.cost != null) &&
            rows.any(
              (r) =>
                  r.reference.input != null ||
                  r.reference.output != null ||
                  r.reference.cache != null ||
                  r.inputAmounts.write != null,
            ))
          Text('总金额优先采用供应商实报，分项按单价估算。', style: context.small),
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
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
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
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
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
                      _Equation([row], style: context.small, request: index),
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
  final int? request;
  final bool footer;
  const _Equation(
    this.rows, {
    required this.style,
    this.request,
    this.footer = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Totals(rows);
    String partial(int count) => count > 0 && count < t.count ? '（部分）' : '';
    final count = t.known == 0
        ? '—'
        : footer
        ? compact(t.tokens)
        : digits(t.tokens);
    final tokens = '$count Tokens${partial(t.known)}';
    final amount = '${replyAmount(t.breakdown.total)}${partial(t.priced)}';
    final duration = switch (t.duration) {
      null => '— s',
      > 0 && < 100 => '<0.1 s',
      final ms => '${(ms / 1000).toStringAsFixed(1)} s',
    };
    final speed = replySpeed(rows)?.toStringAsFixed(1);
    final timingStyle = footer ? style : context.small;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: footer ? 10 : 8,
      children: [
        Text(tokens, style: style),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (t.priced > 0) ...[
              Text(footer ? '≈' : '=', style: style),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: CostButton(
                compact: footer && context.compactDesktopControls,
                rows: rows,
                label:
                    '${request == null ? '总金额' : '第 $request 次请求金额'} $amount',
                child: Text(
                  amount,
                  style: footer
                      ? style
                      : style.copyWith(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                ),
              ),
            ),
          ],
        ),
        // Keep the timing pair together when the footer wraps. The disclosure
        // icon follows the speed even at large text scales.
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            Tooltip(
              message: '请求总用时，包含等待首字的时间',
              child: Text(
                footer ? duration : '用时 $duration',
                style: timingStyle,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Tooltip(
                    message: '每秒输出的 Tokens 数，按可计时请求的首字至结束时间估算',
                    child: Text(
                      footer
                          ? (speed == null ? '— tok/s' : '≈ $speed tok/s')
                          : '输出 ${speed ?? '—'} Tokens/s',
                      style: timingStyle,
                    ),
                  ),
                ),
                if (footer) ...[
                  const SizedBox(width: 4),
                  ActionIcon(
                    ActionGlyph.down,
                    size: 16,
                    color: context.secondary,
                  ),
                ],
              ],
            ),
          ],
        ),
      ],
    );
  }
}
