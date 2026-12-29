import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import 'details.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import '../../meter.dart';
import '../../style.dart';

export 'reply_usage.dart' show ReplyUsage;

Future<void> showSessionUsage(
  BuildContext context,
  Ledger ledger,
  String sessionId,
) async {
  final rows = ledger.forSession(sessionId);
  if (rows.isNotEmpty) await panel<void>(context, _SummaryPanel(rows, '会话用量'));
}

class SessionUsage extends StatelessWidget {
  final Ledger ledger;
  final String sessionId;
  const SessionUsage({
    super.key,
    required this.ledger,
    required this.sessionId,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ledger,
    builder: (context, _) {
      final rows = ledger.forSession(sessionId);
      if (rows.isEmpty) return const SizedBox.shrink();
      final total = Totals(rows);
      final limit = ledger.budget.session;
      return _SummaryButton(
        rows: rows,
        label: '会话用量',
        values: [
          if (total.known > 0) '会话 ${total.tokensSummary} Tokens',
          if (total.known == 0 && total.priced == 0) '${total.count} 次请求',
          if (total.priced > 0)
            limit == null || total.hasCny
                ? total.costSummary
                : '${total.costSummary} / ${money(limit)}',
        ],
      );
    },
  );
}

class _SummaryButton extends StatelessWidget {
  final List<RecordRow> rows;
  final String label;
  final List<String> values;
  const _SummaryButton({
    required this.rows,
    required this.label,
    required this.values,
  });

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => panel<void>(context, _SummaryPanel(rows, label)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final text in values) Text(text, style: context.small),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(LumaIcons.down, size: 16, color: context.secondary),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SummaryPanel extends StatelessWidget {
  final List<RecordRow> rows;
  final String label;
  const _SummaryPanel(this.rows, this.label);

  @override
  Widget build(BuildContext context) {
    final summary = Totals(rows);
    final latest = rows.first;
    final window = latest.window;
    final used = latest.total;
    final ratio = window == null || window <= 0 || used == null
        ? null
        : used / window;
    final percent = ratio == null
        ? '—'
        : ratio > 0 && ratio < .001
        ? '<0.1%'
        : '${(ratio * 100).toStringAsFixed(1)}%';
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label, style: context.strong.copyWith(fontSize: 18)),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (summary.known > 0)
                    Text(
                      '${digits(summary.tokens)} Tokens',
                      style: context.strong.copyWith(fontSize: 24),
                    ),
                  if (summary.priced > 0)
                    Text(
                      summary.cost,
                      style: context.strong.copyWith(fontSize: 20),
                    ),
                ],
              ),
              if (summary.hasDistribution)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: prism.ProportionBar(
                    segments: [
                      (value: summary.input, color: context.accent),
                      (
                        value: summary.output,
                        color: context.accent.withValues(alpha: .34),
                      ),
                    ],
                  ),
                ),
              if (summary.measuredInputs > 0 || summary.measuredOutputs > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
                    spacing: 14,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      if (summary.measuredInputs > 0)
                        Text(
                          '输入 ${summary.inputSummary}',
                          style: context.small.copyWith(color: context.accent),
                        ),
                      if (summary.measuredOutputs > 0)
                        Text(
                          '输出 ${summary.outputSummary}',
                          style: context.small,
                        ),
                    ],
                  ),
                ),
              if (ratio != null) ...[
                const Divider(height: 32),
                Text('最近一次请求', style: context.strong),
                const SizedBox(height: 10),
                Text(
                  '上下文 ${digits(used)} / ${digits(window)} · $percent',
                  style: context.small,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(
                    semanticsLabel: '上下文已用',
                    semanticsValue: percent,
                    value: ratio.clamp(0, 1),
                    color: context.accent,
                    backgroundColor: context.line,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
              const Divider(height: 32),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text('请求明细', style: context.strong),
                  Text('${rows.length} 次', style: context.small),
                ],
              ),
            ],
          );
        }
        final row = rows[index - 1];
        final values = [
          if (row.total != null) '${digits(row.total)} Tokens',
          if (row.cost != null) Totals([row]).cost,
        ];
        return LumaRow(
          contentPadding: EdgeInsets.zero,
          title: Text(
            "${row.isTitle ? '标题生成 · ' : ''}${row.model} · ${row.state}",
            style: context.strong,
          ),
          subtitle: values.isEmpty
              ? null
              : Text(values.join(' · '), style: context.small),
          trailing: Icon(LumaIcons.next, size: 18, color: context.secondary),
          onTap: () => requestDetails(context, row),
        );
      },
    );
  }
}
