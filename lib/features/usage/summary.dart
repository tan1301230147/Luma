import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import 'details.dart';
import 'cost_lines.dart';
import '../../meter.dart';
import '../../style.dart';

String _duration(int? ms) => ms == null
    ? '—'
    : ms < 1000
    ? '$ms ms'
    : '${(ms / 1000).toStringAsFixed(1)} s';

String _speed(RecordRow r) =>
    r.speed == null ? '—' : '≈ ${r.speed!.toStringAsFixed(1)} tok/s';

class ReplyUsage extends StatelessWidget {
  final Ledger ledger;
  final String turnId;
  final String? attemptId;
  const ReplyUsage({
    super.key,
    required this.ledger,
    required this.turnId,
    this.attemptId,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ledger,
    builder: (context, _) {
      final rows = ledger.forReply(turnId, attemptId: attemptId);
      if (rows.isEmpty || rows.first.state == '进行中') {
        return const SizedBox.shrink();
      }
      final total = Totals(rows);
      return _SummaryButton(
        rows: rows,
        label: '本次回答用量',
        values: [
          '${total.tokensSummary} Tokens',
          total.costSummary,
          if (total.duration != null) _duration(total.duration),
          if (rows.first.speed != null) _speed(rows.first),
        ],
      );
    },
  );
}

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
          '会话 ${total.tokensSummary} Tokens',
          limit == null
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
              ActionIcon(ActionGlyph.down, size: 16, color: context.secondary),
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
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '${summary.known == 0 ? '—' : digits(summary.tokens)} Tokens',
                    style: context.strong,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '累计输入 ${summary.inputSummary} · 输出 ${summary.outputSummary} · 耗时 ${_duration(summary.duration)}',
                style: context.small,
              ),
              Text(
                '${summary.count} 次请求 · ${summary.costSources}',
                style: context.small,
              ),
              if (summary.known < summary.count)
                Text('仅 ${summary.known} 次请求返回完整用量', style: context.small),
              const SizedBox(height: 16),
              CostLines(summary.breakdown),
              const SizedBox(height: 16),
              Text('最近一次请求', style: context.strong),
              const SizedBox(height: 6),
              Text(
                '上下文 ${digits(used)} / ${digits(window)} · $percent',
                style: context.small,
              ),
              if (ratio != null)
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
              Text(
                '输入 ${digits(latest.input)} · 输出 ${digits(latest.output)} · 缓存命中 ${digits(latest.cache)}',
                style: context.small,
              ),
              Text(
                '首字 ${_duration(latest.firstToken)} · 耗时 ${_duration(latest.duration)} · ${_speed(latest)}',
                style: context.small,
              ),
              const SizedBox(height: 16),
              Text('请求明细', style: context.strong),
            ],
          );
        }
        final row = rows[index - 1];
        final source = row.cost == null
            ? row.costNote
            : row.billed
            ? '供应商实报'
            : '估算 · ${row.data['rateSource'] ?? '原单价'}';
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${row.model} · ${row.state}', style: context.strong),
          subtitle: Text(
            '${digits(row.total)} Tokens · ${Totals([row]).costSummary} · $source',
            style: context.small,
          ),
          trailing: ActionIcon(
            ActionGlyph.next,
            size: 18,
            color: context.secondary,
          ),
          onTap: () => requestDetails(context, row),
        );
      },
    );
  }
}
